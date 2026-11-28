import { spawnSync } from "node:child_process";
import * as path from "node:path";
import { CfnOutput, DockerImage, Duration, RemovalPolicy, Stack, type StackProps } from "aws-cdk-lib";
import * as apigwv2 from "aws-cdk-lib/aws-apigatewayv2";
import { HttpLambdaIntegration } from "aws-cdk-lib/aws-apigatewayv2-integrations";
import * as bedrock from "aws-cdk-lib/aws-bedrock";
import * as iam from "aws-cdk-lib/aws-iam";
import * as lambda from "aws-cdk-lib/aws-lambda";
import * as logs from "aws-cdk-lib/aws-logs";
import * as s3 from "aws-cdk-lib/aws-s3";
import * as s3vectors from "aws-cdk-lib/aws-s3vectors";
import type { Construct } from "constructs";

// Cross-compiles a Go package into outputDir/bootstrap for the Lambda arm64 runtime,
// using the Go toolchain on this machine.
function buildGoLambda(moduleDir: string, pkg: string, outputDir: string): void {
  const version = spawnSync("go", ["version"], { encoding: "utf8" });
  if (version.error || version.status !== 0) {
    throw new Error("Go is required to build the Lambda but was not found on PATH. Install Go (see backend/go.mod for the version).");
  }

  const build = spawnSync(
    "go",
    ["-C", moduleDir, "build", "-tags", "lambda.norpc", "-o", path.join(outputDir, "bootstrap"), pkg],
    { stdio: "inherit", env: { ...process.env, GOOS: "linux", GOARCH: "arm64", CGO_ENABLED: "0" } },
  );
  if (build.error || build.status !== 0) {
    throw new Error(`go build of ${pkg} failed (exit status ${build.status})`);
  }
}

export class DocQaRagStack extends Stack {
  constructor(scope: Construct, id: string, props?: StackProps) {
    super(scope, id, props);

    // Source documents for the knowledge base. Private, and removed with the stack.
    const docsBucket = new s3.Bucket(this, "DocsBucket", {
      blockPublicAccess: s3.BlockPublicAccess.BLOCK_ALL,
      enforceSSL: true,
      removalPolicy: RemovalPolicy.DESTROY,
      autoDeleteObjects: true,
    });

    // Vector store for the knowledge base.
    const vectorBucket = new s3vectors.CfnVectorBucket(this, "VectorBucket");
    vectorBucket.applyRemovalPolicy(RemovalPolicy.DESTROY);

    const vectorIndex = new s3vectors.CfnIndex(this, "VectorIndex", {
      vectorBucketArn: vectorBucket.attrVectorBucketArn,
      dataType: "float32",
      // Must match the embedding model output (Titan Text Embeddings V2: 256, 512 or 1024).
      dimension: 512,
      distanceMetric: "cosine",
      metadataConfiguration: {
        // Bedrock stores chunk text and metadata here; keep them non-filterable
        // so they don't count against the small filterable-metadata size limit.
        nonFilterableMetadataKeys: ["AMAZON_BEDROCK_TEXT", "AMAZON_BEDROCK_METADATA"],
      },
    });
    vectorIndex.applyRemovalPolicy(RemovalPolicy.DESTROY);

    const embeddingModelArn = `arn:${this.partition}:bedrock:${this.region}::foundation-model/amazon.titan-embed-text-v2:0`;

    // Role the knowledge base assumes to read documents, embed them, and write vectors.
    // Policies are inline so they exist before the knowledge base is created.
    const kbRole = new iam.Role(this, "KnowledgeBaseRole", {
      assumedBy: new iam.ServicePrincipal("bedrock.amazonaws.com", {
        conditions: {
          StringEquals: { "aws:SourceAccount": this.account },
          ArnLike: { "aws:SourceArn": `arn:${this.partition}:bedrock:${this.region}:${this.account}:knowledge-base/*` },
        },
      }),
      inlinePolicies: {
        KnowledgeBase: new iam.PolicyDocument({
          statements: [
            new iam.PolicyStatement({
              actions: ["bedrock:InvokeModel"],
              resources: [embeddingModelArn],
            }),
            new iam.PolicyStatement({
              actions: ["s3:ListBucket"],
              resources: [docsBucket.bucketArn],
            }),
            new iam.PolicyStatement({
              actions: ["s3:GetObject"],
              resources: [docsBucket.arnForObjects("*")],
            }),
            new iam.PolicyStatement({
              actions: [
                "s3vectors:GetIndex",
                "s3vectors:PutVectors",
                "s3vectors:GetVectors",
                "s3vectors:DeleteVectors",
                "s3vectors:QueryVectors",
              ],
              resources: [vectorIndex.attrIndexArn],
            }),
          ],
        }),
      },
    });

    const knowledgeBase = new bedrock.CfnKnowledgeBase(this, "KnowledgeBase", {
      name: "doc-qa-rag",
      roleArn: kbRole.roleArn,
      knowledgeBaseConfiguration: {
        type: "VECTOR",
        vectorKnowledgeBaseConfiguration: {
          embeddingModelArn,
          embeddingModelConfiguration: {
            bedrockEmbeddingModelConfiguration: {
              dimensions: 512,
              embeddingDataType: "FLOAT32",
            },
          },
        },
      },
      storageConfiguration: {
        type: "S3_VECTORS",
        s3VectorsConfiguration: {
          indexArn: vectorIndex.attrIndexArn,
        },
      },
    });
    knowledgeBase.applyRemovalPolicy(RemovalPolicy.DESTROY);

    // Chunking: none. scripts/split-articles.sh splits each document into one file per article
    // before upload, so one file becomes one chunk. (The previous setting was the Bedrock
    // default, FIXED_SIZE with 300 tokens and 20% overlap.)
    const dataSource = new bedrock.CfnDataSource(this, "DocsDataSource", {
      // Changing the chunking replaces the data source, and the new one is created before the
      // old one is deleted, so the name must change with the settings to avoid a name clash.
      name: "docs-article",
      knowledgeBaseId: knowledgeBase.attrKnowledgeBaseId,
      dataSourceConfiguration: {
        type: "S3",
        s3Configuration: { bucketArn: docsBucket.bucketArn },
      },
      // Remove vectors from the index when the data source is deleted.
      dataDeletionPolicy: "DELETE",
      vectorIngestionConfiguration: {
        chunkingConfiguration: { chunkingStrategy: "NONE" },
      },
    });
    dataSource.applyRemovalPolicy(RemovalPolicy.DESTROY);

    // Answer generation: Claude Haiku 4.5 through the Japan cross-Region inference profile,
    // which routes requests to Tokyo or Osaka only.
    const generationModelId = "anthropic.claude-haiku-4-5-20251001-v1:0";
    const inferenceProfileArn = `arn:${this.partition}:bedrock:${this.region}:${this.account}:inference-profile/jp.${generationModelId}`;
    const generationRegions = ["ap-northeast-1", "ap-northeast-3"];

    const chatLogGroup = new logs.LogGroup(this, "ChatFunctionLogs", {
      retention: logs.RetentionDays.ONE_WEEK,
      removalPolicy: RemovalPolicy.DESTROY,
    });

    const backendDir = path.join(__dirname, "..", "..", "backend");
    const chatFunction = new lambda.Function(this, "ChatFunction", {
      runtime: lambda.Runtime.PROVIDED_AL2023,
      architecture: lambda.Architecture.ARM_64,
      handler: "bootstrap",
      code: lambda.Code.fromAsset(backendDir, {
        bundling: {
          // Required by the API but never used: tryBundle always builds locally
          // (or throws), so Docker is not needed.
          image: DockerImage.fromRegistry("golang:1.26"),
          local: {
            tryBundle(outputDir: string): boolean {
              buildGoLambda(backendDir, "./cmd/chat", outputDir);
              return true;
            },
          },
        },
      }),
      timeout: Duration.seconds(30),
      memorySize: 256,
      logGroup: chatLogGroup,
      environment: {
        KNOWLEDGE_BASE_ID: knowledgeBase.attrKnowledgeBaseId,
        MODEL_ARN: inferenceProfileArn,
      },
    });

    chatFunction.addToRolePolicy(
      new iam.PolicyStatement({
        actions: ["bedrock:RetrieveAndGenerate", "bedrock:Retrieve"],
        resources: [knowledgeBase.attrKnowledgeBaseArn],
      }),
    );
    chatFunction.addToRolePolicy(
      new iam.PolicyStatement({
        actions: ["bedrock:InvokeModel", "bedrock:GetInferenceProfile"],
        resources: [
          inferenceProfileArn,
          ...generationRegions.map((r) => `arn:${this.partition}:bedrock:${r}::foundation-model/${generationModelId}`),
        ],
      }),
    );

    const api = new apigwv2.HttpApi(this, "ChatApi", {
      createDefaultStage: true,
      // The frontend on the Vite dev server (frontend/, `npm run dev`) calls the API from the browser.
      corsPreflight: {
        allowOrigins: ["http://localhost:5173"],
        allowMethods: [apigwv2.CorsHttpMethod.POST],
        allowHeaders: ["content-type"],
      },
    });
    api.addRoutes({
      path: "/chat",
      methods: [apigwv2.HttpMethod.POST],
      integration: new HttpLambdaIntegration("ChatIntegration", chatFunction),
    });
    // The API has no auth, so keep a low request rate to cap model costs.
    const defaultStage = api.defaultStage?.node.defaultChild as apigwv2.CfnStage;
    defaultStage.defaultRouteSettings = { throttlingRateLimit: 1, throttlingBurstLimit: 5 };

    new CfnOutput(this, "ChatUrl", { value: `${api.apiEndpoint}/chat` });
    new CfnOutput(this, "KnowledgeBaseId", { value: knowledgeBase.attrKnowledgeBaseId });
    new CfnOutput(this, "DataSourceId", { value: dataSource.attrDataSourceId });
    new CfnOutput(this, "DocsBucketName", { value: docsBucket.bucketName });
    new CfnOutput(this, "VectorBucketArn", { value: vectorBucket.attrVectorBucketArn });
    new CfnOutput(this, "VectorIndexArn", { value: vectorIndex.attrIndexArn });
  }
}

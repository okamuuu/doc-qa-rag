import { CfnOutput, RemovalPolicy, Stack, type StackProps } from "aws-cdk-lib";
import * as bedrock from "aws-cdk-lib/aws-bedrock";
import * as iam from "aws-cdk-lib/aws-iam";
import * as s3 from "aws-cdk-lib/aws-s3";
import * as s3vectors from "aws-cdk-lib/aws-s3vectors";
import type { Construct } from "constructs";

export class DocQaStack extends Stack {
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

    const dataSource = new bedrock.CfnDataSource(this, "DocsDataSource", {
      name: "docs",
      knowledgeBaseId: knowledgeBase.attrKnowledgeBaseId,
      dataSourceConfiguration: {
        type: "S3",
        s3Configuration: { bucketArn: docsBucket.bucketArn },
      },
      // Remove vectors from the index when the data source is deleted.
      dataDeletionPolicy: "DELETE",
    });
    dataSource.applyRemovalPolicy(RemovalPolicy.DESTROY);

    new CfnOutput(this, "KnowledgeBaseId", { value: knowledgeBase.attrKnowledgeBaseId });
    new CfnOutput(this, "DataSourceId", { value: dataSource.attrDataSourceId });
    new CfnOutput(this, "DocsBucketName", { value: docsBucket.bucketName });
    new CfnOutput(this, "VectorBucketArn", { value: vectorBucket.attrVectorBucketArn });
    new CfnOutput(this, "VectorIndexArn", { value: vectorIndex.attrIndexArn });
  }
}

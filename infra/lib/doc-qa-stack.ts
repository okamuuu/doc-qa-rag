import { CfnOutput, RemovalPolicy, Stack, type StackProps } from "aws-cdk-lib";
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

    new CfnOutput(this, "DocsBucketName", { value: docsBucket.bucketName });
    new CfnOutput(this, "VectorBucketArn", { value: vectorBucket.attrVectorBucketArn });
    new CfnOutput(this, "VectorIndexArn", { value: vectorIndex.attrIndexArn });
  }
}

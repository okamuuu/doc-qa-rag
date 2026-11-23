import * as cdk from 'aws-cdk-lib/core';
import { Template } from 'aws-cdk-lib/assertions';
import { DocQaRagStack } from '../lib/doc-qa-rag-stack';

const template = Template.fromStack(
  new DocQaRagStack(new cdk.App(), 'TestStack', { env: { region: 'ap-northeast-1' } }),
);

test('vector index and knowledge base use the same embedding dimension', () => {
  template.hasResourceProperties('AWS::S3Vectors::Index', { Dimension: 512 });
  template.hasResourceProperties('AWS::Bedrock::KnowledgeBase', {
    StorageConfiguration: { Type: 'S3_VECTORS' },
    KnowledgeBaseConfiguration: {
      VectorKnowledgeBaseConfiguration: {
        EmbeddingModelConfiguration: { BedrockEmbeddingModelConfiguration: { Dimensions: 512 } },
      },
    },
  });
});

test('POST /chat is routed to the Lambda', () => {
  template.hasResourceProperties('AWS::ApiGatewayV2::Route', { RouteKey: 'POST /chat' });
  template.hasResourceProperties('AWS::Lambda::Function', {
    Runtime: 'provided.al2023',
    Architectures: ['arm64'],
  });
});

test('stateful resources are deleted with the stack', () => {
  for (const type of [
    'AWS::S3::Bucket',
    'AWS::S3Vectors::VectorBucket',
    'AWS::S3Vectors::Index',
    'AWS::Bedrock::KnowledgeBase',
    'AWS::Bedrock::DataSource',
    'AWS::Logs::LogGroup',
  ]) {
    for (const resource of Object.values(template.findResources(type))) {
      expect(resource.DeletionPolicy).toBe('Delete');
    }
  }
});

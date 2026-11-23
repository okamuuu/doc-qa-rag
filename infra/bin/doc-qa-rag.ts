#!/usr/bin/env node
import * as cdk from 'aws-cdk-lib/core';
import { DocQaRagStack } from '../lib/doc-qa-rag-stack';

const app = new cdk.App();
// The stack name stays "DocQaRag" to keep the already deployed stack.
new DocQaRagStack(app, 'DocQaRag', {
  env: { region: 'ap-northeast-1' },
});

import { App } from "aws-cdk-lib";
import { DocQaStack } from "../lib/doc-qa-stack.ts";

const app = new App();

new DocQaStack(app, "DocQaRag", {
  env: { region: "ap-northeast-1" },
});

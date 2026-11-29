import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

export default defineConfig({
  plugins: [react()],
  // src/docs.ts reads the rule documents from ../infra/sample-docs, and src/questions.ts the
  // questions from ../experiments/questions.json, both outside this directory.
  server: { fs: { allow: [".", "../infra/sample-docs", "../experiments/questions.json"] } },
});

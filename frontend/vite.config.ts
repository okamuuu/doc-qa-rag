import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

export default defineConfig({
  plugins: [react()],
  // src/docs.ts reads the rule documents from ../infra/sample-docs, outside this directory.
  server: { fs: { allow: [".", "../infra/sample-docs"] } },
});

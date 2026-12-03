import { defineConfig } from "vite";
import { resolve } from "node:path";

const root = import.meta.dirname;

export default defineConfig({
  base: "/terra/",
  root,
  publicDir: "public",
  build: {
    outDir: "dist",
    emptyOutDir: true,
    rollupOptions: {
      input: {
        main: resolve(root, "index.html"),
        learn: resolve(root, "learn/index.html"),
        install: resolve(root, "learn/install.html"),
        "first-app": resolve(root, "learn/first-app.html"),
        "the-loop": resolve(root, "learn/the-loop.html"),
        "building-tuis": resolve(root, "learn/building-tuis.html"),
        "chat-shaped": resolve(root, "learn/chat-shaped.html"),
        testing: resolve(root, "learn/testing.html"),
      },
    },
  },
});

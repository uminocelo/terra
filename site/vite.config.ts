import { defineConfig } from "vite";
import { relative, resolve } from "node:path";

const root = import.meta.dirname;
const base = "/terra/";
const site = new URL(base, "https://uminocelo.github.io");
const preview = new URL("social.png", site).href;
const alt = "Terra, terminal UI for Elixir. A lime-green cube with a brown terminal prompt.";

export default defineConfig({
  base,
  plugins: [{
    name: "terra-page-metadata",
    transformIndexHtml(html, { filename }) {
      const title = html.match(/<title>([^<]+)<\/title>/)?.[1];
      const description = html.match(/<meta\s+name="description"\s+content="([^"]+)"/)?.[1];
      if (!title || !description) throw new Error(`Missing page metadata in ${filename}`);

      const path = relative(root, filename).replaceAll("\\", "/").replace(/index\.html$/, "");
      const url = new URL(path, site).href;
      const metadata = {
        "og:site_name": "Terra",
        "og:type": "website",
        "og:title": title,
        "og:description": description,
        "og:url": url,
        "og:image": preview,
        "og:image:type": "image/png",
        "og:image:width": "1200",
        "og:image:height": "630",
        "og:image:alt": alt,
        "twitter:card": "summary_large_image",
        "twitter:title": title,
        "twitter:description": description,
        "twitter:image": preview,
        "twitter:image:alt": alt,
      };
      return [
        { tag: "link", attrs: { rel: "canonical", href: url } },
        { tag: "link", attrs: { rel: "icon", sizes: "32x32", href: base + "icon-32.png" } },
        { tag: "link", attrs: { rel: "icon", type: "image/svg+xml", href: base + "terra.svg" } },
        { tag: "link", attrs: { rel: "apple-touch-icon", sizes: "180x180", href: base + "icon-180.png" } },
        ...Object.entries(metadata).map(([key, content]) => ({
          tag: "meta",
          attrs: { [key.startsWith("og:") ? "property" : "name"]: key, content },
        })),
      ];
    },
  }],
  root,
  publicDir: "public",
  build: {
    outDir: "dist",
    emptyOutDir: true,
    rollupOptions: {
      input: {
        main: resolve(root, "index.html"),
        components: resolve(root, "components/index.html"),
        compare: resolve(root, "compare/index.html"),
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

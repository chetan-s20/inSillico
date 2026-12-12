import type { NextConfig } from "next";
import path from "node:path";

const nextConfig: NextConfig = {
  turbopack: { root: path.resolve(__dirname) },
  // ── Performance Optimizations ──
  experimental: {
    // Tree-shake heavy packages — only import what's actually used
    optimizePackageImports: [
      "lucide-react",
      "framer-motion",
      "recharts",
      "three",
    ],
  },

  // ── Image Optimization ──
  images: {
    formats: ["image/avif", "image/webp"],
  },

  // ── Faster builds on Vercel ──
  reactStrictMode: true,
  poweredByHeader: false,
};

export default nextConfig;

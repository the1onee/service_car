import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  serverExternalPackages: ["better-sqlite3"],
  // Personal local studio — bind guidance is in README (127.0.0.1)
};

export default nextConfig;

import fs from "fs";
import path from "path";

export const ROOT = process.cwd();
export const DATA_DIR = path.join(ROOT, "data");
export const DB_PATH = path.join(DATA_DIR, "studio.sqlite");
export const RAW_DIR = path.join(DATA_DIR, "videos", "raw");
export const ASSETS_DIR = path.join(DATA_DIR, "videos", "assets");
export const UPLOADS_DIR = path.join(DATA_DIR, "uploads");

export function ensureDataDirs() {
  for (const d of [DATA_DIR, RAW_DIR, ASSETS_DIR, UPLOADS_DIR]) {
    fs.mkdirSync(d, { recursive: true });
  }
}

import fs from "fs";
import path from "path";
import { ensureDataDirs, RAW_DIR, UPLOADS_DIR } from "./paths";

export async function downloadVideoToLocal(
  url: string,
  jobId: string
): Promise<string> {
  ensureDataDirs();
  const res = await fetch(url);
  if (!res.ok) {
    throw new Error(`Download failed (${res.status}) from result URL`);
  }
  const buf = Buffer.from(await res.arrayBuffer());
  const dest = path.join(RAW_DIR, `${jobId}.mp4`);
  fs.writeFileSync(dest, buf);
  return dest;
}

export function saveUpload(
  filename: string,
  data: Buffer
): string {
  ensureDataDirs();
  const safe = filename.replace(/[^a-zA-Z0-9._-]/g, "_");
  const dest = path.join(UPLOADS_DIR, `${Date.now()}-${safe}`);
  fs.writeFileSync(dest, data);
  return dest;
}

export function localFileToDataUrl(filePath: string): string | null {
  if (!filePath || !fs.existsSync(filePath)) return null;
  const buf = fs.readFileSync(filePath);
  const ext = path.extname(filePath).toLowerCase();
  const mime =
    ext === ".png"
      ? "image/png"
      : ext === ".webp"
        ? "image/webp"
        : ext === ".gif"
          ? "image/gif"
          : "image/jpeg";
  return `data:${mime};base64,${buf.toString("base64")}`;
}

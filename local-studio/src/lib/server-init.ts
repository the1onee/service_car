import { ensureWorker } from "./queue/worker";
import { ensureDataDirs } from "./paths";
import { getDb } from "./db";

let ready = false;

/** Idempotent boot for API routes (SQLite + background worker). */
export function ensureServerReady() {
  if (ready) return;
  ensureDataDirs();
  getDb();
  ensureWorker();
  ready = true;
}

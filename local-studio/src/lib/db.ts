import Database from "better-sqlite3";
import { ensureDataDirs, DB_PATH } from "./paths";
import type { AuthHeaderStyle, JobMode, ProviderConfig } from "./providers/types";

export type JobStatus =
  | "queued"
  | "submitting"
  | "polling"
  | "downloading"
  | "completed"
  | "failed"
  | "blocked";

export interface JobRow {
  id: string;
  provider_id: string;
  model_id: string;
  mode: JobMode;
  prompt: string;
  image_path: string | null;
  resolution: string;
  duration_sec: number;
  ratio: string;
  status: JobStatus;
  external_task_id: string | null;
  local_video_path: string | null;
  result_url: string | null;
  error_message: string | null;
  estimated_cost_usd: number;
  created_at: string;
  updated_at: string;
  completed_at: string | null;
}

export interface SettingsRow {
  monthly_budget_usd: number;
  max_jobs_per_month: number;
  default_resolution: string;
  default_duration_sec: number;
  poll_interval_sec: number;
  warn_at_percent: number;
}

let _db: Database.Database | null = null;

export function getDb(): Database.Database {
  if (_db) return _db;
  ensureDataDirs();
  _db = new Database(DB_PATH);
  _db.pragma("journal_mode = WAL");
  migrate(_db);
  return _db;
}

function migrate(db: Database.Database) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS providers (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      adapter TEXT NOT NULL,
      base_url TEXT NOT NULL DEFAULT '',
      auth_header_style TEXT NOT NULL DEFAULT 'bearer',
      api_key TEXT NOT NULL DEFAULT '',
      default_model_id TEXT NOT NULL DEFAULT '',
      create_path TEXT,
      poll_path_template TEXT,
      extra_headers_json TEXT,
      workspace_id TEXT,
      region TEXT,
      enabled INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS jobs (
      id TEXT PRIMARY KEY,
      provider_id TEXT NOT NULL,
      model_id TEXT NOT NULL,
      mode TEXT NOT NULL,
      prompt TEXT NOT NULL,
      image_path TEXT,
      resolution TEXT NOT NULL,
      duration_sec INTEGER NOT NULL,
      ratio TEXT NOT NULL DEFAULT '16:9',
      status TEXT NOT NULL,
      external_task_id TEXT,
      local_video_path TEXT,
      result_url TEXT,
      error_message TEXT,
      estimated_cost_usd REAL NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      completed_at TEXT,
      FOREIGN KEY (provider_id) REFERENCES providers(id)
    );

    CREATE TABLE IF NOT EXISTS settings (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      monthly_budget_usd REAL NOT NULL DEFAULT 10,
      max_jobs_per_month INTEGER NOT NULL DEFAULT 40,
      default_resolution TEXT NOT NULL DEFAULT '720P',
      default_duration_sec INTEGER NOT NULL DEFAULT 5,
      poll_interval_sec INTEGER NOT NULL DEFAULT 15,
      warn_at_percent REAL NOT NULL DEFAULT 80
    );

    CREATE TABLE IF NOT EXISTS spend_ledger (
      id TEXT PRIMARY KEY,
      job_id TEXT NOT NULL,
      year_month TEXT NOT NULL,
      estimated_usd REAL NOT NULL,
      created_at TEXT NOT NULL
    );
  `);

  const settings = db.prepare("SELECT id FROM settings WHERE id = 1").get();
  if (!settings) {
    db.prepare(
      `INSERT INTO settings (id, monthly_budget_usd, max_jobs_per_month, default_resolution, default_duration_sec, poll_interval_sec, warn_at_percent)
       VALUES (1, 10, 40, '720P', 5, 15, 80)`
    ).run();
  }
}

export function rowToProvider(row: Record<string, unknown>): ProviderConfig {
  return {
    id: String(row.id),
    name: String(row.name),
    adapter: row.adapter as ProviderConfig["adapter"],
    baseUrl: String(row.base_url ?? ""),
    authHeaderStyle: (row.auth_header_style as AuthHeaderStyle) || "bearer",
    apiKey: String(row.api_key ?? ""),
    defaultModelId: String(row.default_model_id ?? ""),
    createPath: row.create_path ? String(row.create_path) : undefined,
    pollPathTemplate: row.poll_path_template
      ? String(row.poll_path_template)
      : undefined,
    extraHeadersJson: row.extra_headers_json
      ? String(row.extra_headers_json)
      : undefined,
    workspaceId: row.workspace_id ? String(row.workspace_id) : undefined,
    region: row.region ? String(row.region) : undefined,
    enabled: Boolean(row.enabled),
    createdAt: String(row.created_at),
    updatedAt: String(row.updated_at),
  };
}

export function listProviders(): ProviderConfig[] {
  const db = getDb();
  const rows = db.prepare("SELECT * FROM providers ORDER BY created_at DESC").all();
  return rows.map((r) => rowToProvider(r as Record<string, unknown>));
}

export function getProvider(id: string): ProviderConfig | null {
  const db = getDb();
  const row = db.prepare("SELECT * FROM providers WHERE id = ?").get(id);
  return row ? rowToProvider(row as Record<string, unknown>) : null;
}

export function upsertProvider(p: ProviderConfig): void {
  const db = getDb();
  db.prepare(
    `INSERT INTO providers (
      id, name, adapter, base_url, auth_header_style, api_key, default_model_id,
      create_path, poll_path_template, extra_headers_json, workspace_id, region,
      enabled, created_at, updated_at
    ) VALUES (
      @id, @name, @adapter, @baseUrl, @authHeaderStyle, @apiKey, @defaultModelId,
      @createPath, @pollPathTemplate, @extraHeadersJson, @workspaceId, @region,
      @enabled, @createdAt, @updatedAt
    )
    ON CONFLICT(id) DO UPDATE SET
      name=excluded.name,
      adapter=excluded.adapter,
      base_url=excluded.base_url,
      auth_header_style=excluded.auth_header_style,
      api_key=CASE WHEN excluded.api_key = '' THEN providers.api_key ELSE excluded.api_key END,
      default_model_id=excluded.default_model_id,
      create_path=excluded.create_path,
      poll_path_template=excluded.poll_path_template,
      extra_headers_json=excluded.extra_headers_json,
      workspace_id=excluded.workspace_id,
      region=excluded.region,
      enabled=excluded.enabled,
      updated_at=excluded.updated_at`
  ).run({
    id: p.id,
    name: p.name,
    adapter: p.adapter,
    baseUrl: p.baseUrl,
    authHeaderStyle: p.authHeaderStyle,
    apiKey: p.apiKey,
    defaultModelId: p.defaultModelId,
    createPath: p.createPath ?? null,
    pollPathTemplate: p.pollPathTemplate ?? null,
    extraHeadersJson: p.extraHeadersJson ?? null,
    workspaceId: p.workspaceId ?? null,
    region: p.region ?? null,
    enabled: p.enabled ? 1 : 0,
    createdAt: p.createdAt,
    updatedAt: p.updatedAt,
  });
}

export function deleteProvider(id: string): void {
  getDb().prepare("DELETE FROM providers WHERE id = ?").run(id);
}

export function listJobs(limit = 100): JobRow[] {
  return getDb()
    .prepare("SELECT * FROM jobs ORDER BY created_at DESC LIMIT ?")
    .all(limit) as JobRow[];
}

export function getJob(id: string): JobRow | null {
  return (getDb().prepare("SELECT * FROM jobs WHERE id = ?").get(id) as JobRow) || null;
}

export function insertJob(job: JobRow): void {
  getDb()
    .prepare(
      `INSERT INTO jobs (
        id, provider_id, model_id, mode, prompt, image_path, resolution, duration_sec,
        ratio, status, external_task_id, local_video_path, result_url, error_message,
        estimated_cost_usd, created_at, updated_at, completed_at
      ) VALUES (
        @id, @provider_id, @model_id, @mode, @prompt, @image_path, @resolution, @duration_sec,
        @ratio, @status, @external_task_id, @local_video_path, @result_url, @error_message,
        @estimated_cost_usd, @created_at, @updated_at, @completed_at
      )`
    )
    .run(job);
}

export function updateJob(
  id: string,
  patch: Partial<
    Pick<
      JobRow,
      | "status"
      | "external_task_id"
      | "local_video_path"
      | "result_url"
      | "error_message"
      | "completed_at"
      | "updated_at"
    >
  >
): void {
  const current = getJob(id);
  if (!current) return;
  const next = { ...current, ...patch, updated_at: patch.updated_at || new Date().toISOString() };
  getDb()
    .prepare(
      `UPDATE jobs SET
        status=@status,
        external_task_id=@external_task_id,
        local_video_path=@local_video_path,
        result_url=@result_url,
        error_message=@error_message,
        completed_at=@completed_at,
        updated_at=@updated_at
       WHERE id=@id`
    )
    .run(next);
}

export function getSettings(): SettingsRow {
  return getDb().prepare("SELECT * FROM settings WHERE id = 1").get() as SettingsRow;
}

export function updateSettings(patch: Partial<SettingsRow>): SettingsRow {
  const cur = getSettings();
  const next = { ...cur, ...patch };
  getDb()
    .prepare(
      `UPDATE settings SET
        monthly_budget_usd=@monthly_budget_usd,
        max_jobs_per_month=@max_jobs_per_month,
        default_resolution=@default_resolution,
        default_duration_sec=@default_duration_sec,
        poll_interval_sec=@poll_interval_sec,
        warn_at_percent=@warn_at_percent
       WHERE id=1`
    )
    .run(next);
  return getSettings();
}

export function currentYearMonth(d = new Date()): string {
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, "0")}`;
}

export function monthSpendUsd(yearMonth = currentYearMonth()): number {
  const row = getDb()
    .prepare(
      `SELECT COALESCE(SUM(estimated_usd), 0) AS total FROM spend_ledger WHERE year_month = ?`
    )
    .get(yearMonth) as { total: number };
  return Number(row.total) || 0;
}

export function monthJobCount(yearMonth = currentYearMonth()): number {
  const row = getDb()
    .prepare(
      `SELECT COUNT(*) AS c FROM jobs
       WHERE substr(created_at, 1, 7) = ?
       AND status NOT IN ('blocked', 'failed')`
    )
    .get(yearMonth) as { c: number };
  return Number(row.c) || 0;
}

export function recordSpend(jobId: string, estimatedUsd: number): void {
  getDb()
    .prepare(
      `INSERT INTO spend_ledger (id, job_id, year_month, estimated_usd, created_at)
       VALUES (?, ?, ?, ?, ?)`
    )
    .run(
      `${jobId}-spend`,
      jobId,
      currentYearMonth(),
      estimatedUsd,
      new Date().toISOString()
    );
}

export function claimNextQueuedJob(): JobRow | null {
  const db = getDb();
  const job = db
    .prepare(
      `SELECT * FROM jobs WHERE status = 'queued' ORDER BY created_at ASC LIMIT 1`
    )
    .get() as JobRow | undefined;
  if (!job) return null;
  const now = new Date().toISOString();
  const result = db
    .prepare(
      `UPDATE jobs SET status = 'submitting', updated_at = ? WHERE id = ? AND status = 'queued'`
    )
    .run(now, job.id);
  if (result.changes === 0) return null;
  return getJob(job.id);
}

/** Pluggable video API provider contract — vendor-agnostic. */

export type AuthHeaderStyle =
  | "bearer"
  | "api-key"
  | "x-api-key"
  | "dashscope-bearer";

export type JobMode = "t2v" | "i2v";

export interface CreateJobInput {
  modelId: string;
  prompt: string;
  mode: JobMode;
  /** Absolute or public URL / local path for I2V first frame */
  imageUrl?: string;
  resolution: string;
  durationSec: number;
  ratio?: string;
  extra?: Record<string, unknown>;
}

export interface CreateJobResult {
  externalTaskId: string;
  raw?: unknown;
}

export type PollStatus =
  | "pending"
  | "running"
  | "succeeded"
  | "failed"
  | "unknown";

export interface PollJobResult {
  status: PollStatus;
  progress?: number;
  videoUrl?: string;
  errorMessage?: string;
  raw?: unknown;
}

export interface ProviderConfig {
  id: string;
  name: string;
  adapter: "generic" | "happywan";
  baseUrl: string;
  authHeaderStyle: AuthHeaderStyle;
  /** Server-only — never send full value to the browser */
  apiKey: string;
  defaultModelId: string;
  createPath?: string;
  pollPathTemplate?: string;
  /** Extra headers as JSON object string */
  extraHeadersJson?: string;
  workspaceId?: string;
  region?: string;
  enabled: boolean;
  createdAt: string;
  updatedAt: string;
}

export interface VideoProvider {
  readonly name: string;
  readonly adapterId: "generic" | "happywan";
  createJob(config: ProviderConfig, input: CreateJobInput): Promise<CreateJobResult>;
  pollJob(config: ProviderConfig, externalTaskId: string): Promise<PollJobResult>;
  /** Optional: normalize result URL after success */
  resolveResultUrl?(
    config: ProviderConfig,
    poll: PollJobResult
  ): Promise<string | undefined>;
}

export interface PublicProvider {
  id: string;
  name: string;
  adapter: "generic" | "happywan";
  baseUrl: string;
  authHeaderStyle: AuthHeaderStyle;
  /** Masked key for UI */
  apiKeyMasked: string;
  hasApiKey: boolean;
  defaultModelId: string;
  createPath?: string;
  pollPathTemplate?: string;
  extraHeadersJson?: string;
  workspaceId?: string;
  region?: string;
  enabled: boolean;
  createdAt: string;
  updatedAt: string;
}

export function maskApiKey(key: string): string {
  if (!key) return "";
  if (key.length <= 8) return "••••";
  return `${key.slice(0, 4)}…${key.slice(-4)}`;
}

export function toPublicProvider(p: ProviderConfig): PublicProvider {
  return {
    id: p.id,
    name: p.name,
    adapter: p.adapter,
    baseUrl: p.baseUrl,
    authHeaderStyle: p.authHeaderStyle,
    apiKeyMasked: maskApiKey(p.apiKey),
    hasApiKey: Boolean(p.apiKey),
    defaultModelId: p.defaultModelId,
    createPath: p.createPath,
    pollPathTemplate: p.pollPathTemplate,
    extraHeadersJson: p.extraHeadersJson,
    workspaceId: p.workspaceId,
    region: p.region,
    enabled: p.enabled,
    createdAt: p.createdAt,
    updatedAt: p.updatedAt,
  };
}

export function buildAuthHeaders(
  style: AuthHeaderStyle,
  apiKey: string
): Record<string, string> {
  switch (style) {
    case "api-key":
      return { Authorization: `Api-Key ${apiKey}` };
    case "x-api-key":
      return { "X-API-Key": apiKey };
    case "dashscope-bearer":
    case "bearer":
    default:
      return { Authorization: `Bearer ${apiKey}` };
  }
}

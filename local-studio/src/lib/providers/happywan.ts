import {
  buildAuthHeaders,
  CreateJobInput,
  CreateJobResult,
  PollJobResult,
  ProviderConfig,
  VideoProvider,
} from "./types";

/**
 * HappyWan / Alibaba Model Studio adapter.
 * Async: POST video-synthesis + poll GET /tasks/{task_id}
 * Docs: workspace-specific host {WorkspaceId}.{region}.maas.aliyuncs.com
 */
export const happywanProvider: VideoProvider = {
  name: "HappyWan (Alibaba Model Studio)",
  adapterId: "happywan",

  async createJob(
    config: ProviderConfig,
    input: CreateJobInput
  ): Promise<CreateJobResult> {
    const base = resolveHappyWanBase(config);
    const path =
      config.createPath ||
      "/api/v1/services/aigc/video-generation/video-synthesis";
    const url = joinUrl(base, path);

    const media: Array<{ type: string; url: string }> = [];
    if (input.imageUrl) {
      media.push({ type: "first_frame", url: input.imageUrl });
    }

    const body = {
      model: input.modelId || "happywan",
      input: {
        prompt: input.prompt,
        ...(media.length ? { media } : {}),
      },
      parameters: {
        reference_task_type: "auto",
        resolution: normalizeResolution(input.resolution),
        ratio: input.ratio || "16:9",
        duration: input.durationSec,
        audio: true,
        watermark: false,
        ...input.extra,
      },
    };

    const headers: Record<string, string> = {
      "Content-Type": "application/json",
      "X-DashScope-Async": "enable",
      ...buildAuthHeaders(
        config.authHeaderStyle === "bearer"
          ? "dashscope-bearer"
          : config.authHeaderStyle,
        config.apiKey
      ),
    };

    const res = await fetch(url, {
      method: "POST",
      headers,
      body: JSON.stringify(body),
    });
    const raw = await safeJson(res);
    if (!res.ok) {
      throw new Error(
        `HappyWan create failed (${res.status}): ${summarizeError(raw)}`
      );
    }

    const externalTaskId =
      pickNested(raw, ["output", "task_id"]) ||
      pickString(raw, ["task_id", "taskId", "id"]);

    if (!externalTaskId) {
      throw new Error("HappyWan: missing task_id in create response");
    }
    return { externalTaskId, raw };
  },

  async pollJob(
    config: ProviderConfig,
    externalTaskId: string
  ): Promise<PollJobResult> {
    const base = resolveHappyWanBase(config);
    const template = config.pollPathTemplate || "/api/v1/tasks/{task_id}";
    const path = template.replace("{task_id}", encodeURIComponent(externalTaskId));
    const url = joinUrl(base, path);

    const headers: Record<string, string> = {
      ...buildAuthHeaders(
        config.authHeaderStyle === "bearer"
          ? "dashscope-bearer"
          : config.authHeaderStyle,
        config.apiKey
      ),
    };

    const res = await fetch(url, { method: "GET", headers });
    const raw = await safeJson(res);
    if (!res.ok) {
      return {
        status: "failed",
        errorMessage: `HappyWan poll failed (${res.status}): ${summarizeError(raw)}`,
        raw,
      };
    }

    const statusRaw = String(
      pickNested(raw, ["output", "task_status"]) ||
        pickString(raw, ["task_status", "status"]) ||
        "UNKNOWN"
    ).toUpperCase();

    let status: PollJobResult["status"] = "unknown";
    if (["PENDING", "QUEUED"].includes(statusRaw)) status = "pending";
    else if (["RUNNING", "PROCESSING"].includes(statusRaw)) status = "running";
    else if (statusRaw === "SUCCEEDED") status = "succeeded";
    else if (["FAILED", "CANCELED", "CANCELLED"].includes(statusRaw))
      status = "failed";


    const videoUrl =
      pickNested(raw, ["output", "video_url"]) ||
      pickNested(raw, ["output", "results", "video_url"]) ||
      pickString(raw, ["video_url"]);

    const errorMessage =
      pickNested(raw, ["output", "message"]) ||
      pickString(raw, ["message", "code"]);

    return {
      status,
      videoUrl: videoUrl || undefined,
      errorMessage:
        status === "failed"
          ? errorMessage || `HappyWan task ${statusRaw}`
          : undefined,
      raw,
    };
  },
};

export function resolveHappyWanBase(config: ProviderConfig): string {
  if (config.baseUrl?.trim()) {
    return config.baseUrl.replace(/\/+$/, "");
  }
  const workspace = config.workspaceId?.trim();
  const region = (config.region || "ap-southeast-1").trim();
  if (!workspace) {
    throw new Error(
      "HappyWan requires baseUrl or workspaceId + region (e.g. {WorkspaceId}.ap-southeast-1.maas.aliyuncs.com)"
    );
  }
  return `https://${workspace}.${region}.maas.aliyuncs.com`;
}

function normalizeResolution(r: string): string {
  const u = r.toUpperCase().replace(/\s/g, "");
  if (u.includes("480")) return "480P";
  if (u.includes("720")) return "720P";
  if (u.includes("1080")) return "1080P";
  return u || "720P";
}

function joinUrl(base: string, path: string): string {
  const b = base.replace(/\/+$/, "");
  const p = path.startsWith("/") ? path : `/${path}`;
  return `${b}${p}`;
}

async function safeJson(res: Response): Promise<unknown> {
  const text = await res.text();
  try {
    return JSON.parse(text);
  } catch {
    return { raw: text };
  }
}

function summarizeError(raw: unknown): string {
  if (typeof raw === "string") return raw.slice(0, 400);
  if (raw && typeof raw === "object") {
    return JSON.stringify(raw).slice(0, 400);
  }
  return "unknown error";
}

function pickString(raw: unknown, keys: string[]): string | undefined {
  if (!raw || typeof raw !== "object") return undefined;
  const o = raw as Record<string, unknown>;
  for (const k of keys) {
    const v = o[k];
    if (typeof v === "string" && v) return v;
  }
  return undefined;
}

function pickNested(raw: unknown, path: string[]): string | undefined {
  let cur: unknown = raw;
  for (const p of path) {
    if (!cur || typeof cur !== "object") return undefined;
    cur = (cur as Record<string, unknown>)[p];
  }
  if (typeof cur === "string" && cur) return cur;
  return undefined;
}

import { NextRequest, NextResponse } from "next/server";
import { randomUUID } from "crypto";
import {
  deleteProvider,
  getProvider,
  listProviders,
  upsertProvider,
} from "@/lib/db";
import { ensureServerReady } from "@/lib/server-init";
import { ADAPTER_META } from "@/lib/providers/registry";
import {
  AuthHeaderStyle,
  ProviderConfig,
  toPublicProvider,
} from "@/lib/providers/types";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function GET() {
  ensureServerReady();
  const providers = listProviders().map(toPublicProvider);
  return NextResponse.json({ providers, adapters: ADAPTER_META });
}

export async function POST(req: NextRequest) {
  ensureServerReady();
  const body = await req.json();
  const now = new Date().toISOString();
  const id = body.id || randomUUID();
  const existing = getProvider(id);

  const adapter = (body.adapter || "generic") as ProviderConfig["adapter"];
  const meta = ADAPTER_META.find((a) => a.id === adapter);

  const provider: ProviderConfig = {
    id,
    name: String(body.name || meta?.label || "Provider"),
    adapter,
    baseUrl: String(body.baseUrl || ""),
    authHeaderStyle: (body.authHeaderStyle ||
      meta?.defaultAuth ||
      "bearer") as AuthHeaderStyle,
    // Empty string means "keep existing" on update (handled in upsert)
    apiKey: body.apiKey != null ? String(body.apiKey) : "",
    defaultModelId: String(
      body.defaultModelId || meta?.defaultModel || ""
    ),
    createPath:
      body.createPath != null
        ? String(body.createPath)
        : meta?.defaultCreatePath,
    pollPathTemplate:
      body.pollPathTemplate != null
        ? String(body.pollPathTemplate)
        : meta?.defaultPollPath,
    extraHeadersJson:
      body.extraHeadersJson != null ? String(body.extraHeadersJson) : undefined,
    workspaceId:
      body.workspaceId != null ? String(body.workspaceId) : undefined,
    region: body.region != null ? String(body.region) : undefined,
    enabled: body.enabled !== false,
    createdAt: existing?.createdAt || now,
    updatedAt: now,
  };

  upsertProvider(provider);
  const saved = getProvider(id)!;
  return NextResponse.json({ provider: toPublicProvider(saved) });
}

export async function DELETE(req: NextRequest) {
  ensureServerReady();
  const { searchParams } = new URL(req.url);
  const id = searchParams.get("id");
  if (!id) {
    return NextResponse.json({ error: "id required" }, { status: 400 });
  }
  deleteProvider(id);
  return NextResponse.json({ ok: true });
}

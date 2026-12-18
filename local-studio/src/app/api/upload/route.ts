import { NextRequest, NextResponse } from "next/server";
import { saveUpload } from "@/lib/storage";
import { ensureServerReady } from "@/lib/server-init";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function POST(req: NextRequest) {
  ensureServerReady();
  const form = await req.formData();
  const file = form.get("file");
  if (!file || !(file instanceof File)) {
    return NextResponse.json({ error: "file required" }, { status: 400 });
  }
  const buf = Buffer.from(await file.arrayBuffer());
  const path = saveUpload(file.name || "image.jpg", buf);
  return NextResponse.json({ path, name: file.name, size: buf.length });
}

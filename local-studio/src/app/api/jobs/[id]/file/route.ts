import { NextRequest, NextResponse } from "next/server";
import fs from "fs";
import { getJob } from "@/lib/db";
import { ensureServerReady } from "@/lib/server-init";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function GET(
  _req: NextRequest,
  ctx: { params: Promise<{ id: string }> }
) {
  ensureServerReady();
  const { id } = await ctx.params;
  const job = getJob(id);
  if (!job?.local_video_path || !fs.existsSync(job.local_video_path)) {
    return NextResponse.json({ error: "Video not found" }, { status: 404 });
  }
  const buf = fs.readFileSync(job.local_video_path);
  return new NextResponse(buf, {
    headers: {
      "Content-Type": "video/mp4",
      "Content-Disposition": `inline; filename="${id}.mp4"`,
      "Cache-Control": "private, max-age=3600",
    },
  });
}

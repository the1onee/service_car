import { genericProvider } from "./generic";
import { happywanProvider } from "./happywan";
import { ProviderConfig, VideoProvider } from "./types";

const adapters: Record<ProviderConfig["adapter"], VideoProvider> = {
  generic: genericProvider,
  happywan: happywanProvider,
};

export function getAdapter(adapter: ProviderConfig["adapter"]): VideoProvider {
  const a = adapters[adapter];
  if (!a) throw new Error(`Unknown adapter: ${adapter}`);
  return a;
}

export const ADAPTER_META = [
  {
    id: "generic" as const,
    label: "Generic HTTP / OpenAI-compatible",
    description:
      "Template for any HTTP video API with create + poll endpoints. Customize paths and auth.",
    defaultCreatePath: "/v1/videos/generations",
    defaultPollPath: "/v1/videos/generations/{task_id}",
    defaultAuth: "bearer" as const,
    defaultModel: "video-model",
  },
  {
    id: "happywan" as const,
    label: "HappyWan / Alibaba Model Studio",
    description:
      "Async video-synthesis + task poll. Use workspace host + DASHSCOPE API key.",
    defaultCreatePath:
      "/api/v1/services/aigc/video-generation/video-synthesis",
    defaultPollPath: "/api/v1/tasks/{task_id}",
    defaultAuth: "dashscope-bearer" as const,
    defaultModel: "happywan",
  },
];

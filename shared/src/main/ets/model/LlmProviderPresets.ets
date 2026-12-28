import {
  COMMAND_CODE_BASE_URL, GLM_CHAT_BASE_URL, OPENAI_DEFAULT_BASE_URL, OPENCODE_GO_BASE_URL,
} from '../network/OpenAiEndpoint'

export interface LlmProviderPreset {
  id: string
  name: string
  baseUrl: string
  responses: boolean
  imageInput: boolean
  gateway?: boolean
  modelCatalog: boolean
}

// Preset flags describe the gateway, not every model. Check LlmModelRoutes
// before sending. DeepSeek and Command Code document /responses directly.
// Use documented tenant endpoints. Never infer that an existing custom service
// belongs to a preset, even when its URL matches one.
export const LLM_PROVIDER_PRESETS: LlmProviderPreset[] = [
  { id: 'openai', name: 'OpenAI', baseUrl: OPENAI_DEFAULT_BASE_URL, responses: true, imageInput: true,
    modelCatalog: true },
  { id: 'deepseek', name: 'DeepSeek', baseUrl: 'https://api.deepseek.com', responses: true, imageInput: true,
    modelCatalog: true },
  { id: 'glm-cn', name: 'GLM', baseUrl: GLM_CHAT_BASE_URL, responses: false, imageInput: true,
    modelCatalog: true },
  { id: 'zai', name: 'Z.ai', baseUrl: 'https://api.z.ai/api/paas/v4', responses: false, imageInput: true,
    modelCatalog: true },
  { id: 'kimi', name: 'Kimi', baseUrl: 'https://api.moonshot.cn/v1', responses: false, imageInput: true,
    modelCatalog: true },
  { id: 'gemini', name: 'Gemini', baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai', responses: false,
    imageInput: true, modelCatalog: true },
  { id: 'command-code', gateway: true, name: 'Command Code', baseUrl: COMMAND_CODE_BASE_URL, responses: true, imageInput: true,
    modelCatalog: true },
  { id: 'opencode-go', gateway: true, name: 'OpenCode Go', baseUrl: OPENCODE_GO_BASE_URL, responses: true, imageInput: true,
    modelCatalog: true },
  { id: 'openrouter', gateway: true, name: 'OpenRouter', baseUrl: 'https://openrouter.ai/api/v1', responses: true, imageInput: true,
    modelCatalog: true },
  { id: 'siliconflow', gateway: true, name: 'SiliconFlow', baseUrl: 'https://api.siliconflow.cn/v1', responses: false, imageInput: true,
    modelCatalog: true },
]

export function findLlmProviderPreset(id: string): LlmProviderPreset | undefined {
  return LLM_PROVIDER_PRESETS.find((preset: LlmProviderPreset): boolean => preset.id === id)
}

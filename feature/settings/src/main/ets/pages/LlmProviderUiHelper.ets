import {
  AppStrings,
  CheckReceipt,
  LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL,
  LlmProviderPreset,
  LlmSourceConnection,
  LlmSourceProfile,
  findLlmProviderPreset,
} from 'shared'

export class LlmSourceDetailRouteParams {
  sourceProfileId: string = ''
}

export class LlmSourceModelsRouteParams {
  connection: LlmSourceConnection = new LlmSourceConnection()
  cachedModels: string[] | undefined = undefined
  receipts: CheckReceipt[] = []
  onRememberModels: (models: string[]) => void = () => {}
  onRememberCheck: (receipt: CheckReceipt) => void = () => {}
  onUpdateDisabled: (ids: string[]) => void = () => {}
}

export class LlmModelPickerRouteParams {
  sourceProfileId: string = ''
  selectedModelId: string = ''
  requireImage: boolean = false
  onSelect: (modelId: string, profile: LlmSourceProfile) => Promise<boolean> = async () => false
}

export function llmProviderName(preset: LlmProviderPreset): string {
  if (preset.id === 'glm-cn') {
    return AppStrings.get('llm_provider_glm_cn')
  }
  if (preset.id === 'zai') {
    return AppStrings.get('llm_provider_zai')
  }
  return preset.name
}

export function llmProfileProviderName(profile: LlmSourceProfile): string {
  if (profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) {
    return AppStrings.get('llm_source_type_codex')
  }
  const preset: LlmProviderPreset | undefined = findLlmProviderPreset(profile.providerPresetId)
  return preset !== undefined ? llmProviderName(preset) : ''
}

export function llmProviderIcon(id: string): Resource | undefined {
  if (id === 'openai') {
    return $r('app.media.llm_openai')
  }
  if (id === 'deepseek') {
    return $r('app.media.llm_deepseek')
  }
  if (id === 'glm-cn') {
    return $r('app.media.llm_glm_cn')
  }
  if (id === 'zai') {
    return $r('app.media.llm_zai')
  }
  if (id === 'kimi') {
    return $r('app.media.llm_kimi')
  }
  if (id === 'gemini') {
    return $r('app.media.llm_gemini')
  }
  if (id === 'command-code') {
    return $r('app.media.llm_command_code')
  }
  if (id === 'opencode-go') {
    return $r('app.media.llm_opencode_go')
  }
  if (id === 'openrouter') {
    return $r('app.media.llm_openrouter')
  }
  if (id === 'siliconflow') {
    return $r('app.media.llm_siliconflow')
  }
  if (id === 'codex') {
    return $r('app.media.llm_codex')
  }
  return undefined
}

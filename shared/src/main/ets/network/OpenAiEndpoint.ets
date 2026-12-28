export const GLM_CHAT_BASE_URL: string = 'https://open.bigmodel.cn/api/paas/v4'
export const GLM_RESPONSES_BASE_URL: string = 'https://open.bigmodel.cn/api/v1'
export const OPENAI_DEFAULT_BASE_URL: string = 'https://api.openai.com/v1'
export const COMMAND_CODE_BASE_URL: string = 'https://api.commandcode.ai/provider/v1'
export const OPENCODE_GO_BASE_URL: string = 'https://opencode.ai/inference/go/openai/v1'
const OPENCODE_GO_MODELS_URL: string = 'https://opencode.ai/inference/go/v1/models'

type OpenAiOperation = '/chat/completions' | '/responses' | '/models'

const OPENAI_OPERATIONS: OpenAiOperation[] = ['/chat/completions', '/responses', '/models']

export function configuredOpenAiOperation(baseUrl: string): OpenAiOperation | undefined {
  const path: string = baseUrl.trim().split('?')[0].replace(/\/+$/, '')
  return OPENAI_OPERATIONS.find((operation: OpenAiOperation): boolean => path.endsWith(operation))
}

export function useResponses(baseUrl: string, responses: boolean): boolean {
  const operation = configuredOpenAiOperation(baseUrl)
  return responses && operation !== '/chat/completions' && operation !== '/models'
}

/** The configured path owns its version. A models request may use the sibling
 * of an explicitly configured generation endpoint. Keep its query parameters. */
export function resolveOpenAiEndpoint(baseUrl: string, operation: OpenAiOperation): string {
  const configured = baseUrl.trim()
  const parts = /^(https?:\/\/[^@/?#\s\\]+)(\/[^?#\s]*)?(\?[^#\s]*)?$/i.exec(configured)
  if (parts === null || /[\u0000-\u001f\u007f\\]/.test(configured)) {
    throw new Error('Invalid HTTP or HTTPS provider URL')
  }

  const origin = parts[1]
  const path = (parts[2] ?? '').replace(/\/+$/, '')
  const query = parts[3] ?? ''
  if (path.endsWith(operation)) return configured

  let basePath = path
  const endpoint = configuredOpenAiOperation(path)
  if (endpoint !== undefined) {
    if (operation !== '/models') throw new Error('Provider URL does not match the configured API')
    basePath = path.slice(0, path.length - endpoint.length)
  }
  // Go exposes its model catalog outside the OpenAI-compatible route prefix.
  if (operation === '/models' && origin + basePath === OPENCODE_GO_BASE_URL) {
    return OPENCODE_GO_MODELS_URL + query
  }
  // Only a preset may supply a version. Hostname alone never changes a custom path.
  return origin + basePath + operation + query
}

/** These gateways use a session per conversation. The caller owns its lifetime. */
export function applyOpenAiSessionHeader(
  endpoint: string,
  headers: Record<string, string>,
  sessionId: () => string,
): void {
  if (endpoint.startsWith(COMMAND_CODE_BASE_URL + '/')) {
    headers['CommandCode-Session-Id'] = sessionId()
  } else if (endpoint.startsWith(OPENCODE_GO_BASE_URL + '/')) {
    headers['x-opencode-session'] = 'ses_' + sessionId()
  }
}

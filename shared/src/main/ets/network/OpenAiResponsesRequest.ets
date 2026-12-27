export interface ResponsesInputText {
  type: string
  text: string
}

export interface ResponsesInputImage {
  type: string
  image_url: string
  detail: string
}

export type ResponsesInputContent = ResponsesInputText | ResponsesInputImage

export class ResponsesInputMessage {
  role: string = 'user'
  content: ResponsesInputContent[] = []
}

interface PublicResponsesRequest {
  model: string
  input: ResponsesInputMessage[]
  stream: boolean
  store: boolean
  instructions?: string
  reasoning?: ResponsesReasoning
}

interface ResponsesReasoning {
  effort: string
}

// Formal translation leaves output length to the selected model. Bounded probes own their separate payload.
export function buildPublicResponsesRequest(
  model: string,
  message: ResponsesInputMessage,
  stream: boolean,
  reasoningEffort: string,
  instructions: string = '',
): string {
  const body: PublicResponsesRequest = { model: model, input: [message], stream: stream, store: false }
  if (instructions.length > 0) body.instructions = instructions
  if (reasoningEffort.length > 0) body.reasoning = { effort: reasoningEffort }
  return JSON.stringify(body)
}

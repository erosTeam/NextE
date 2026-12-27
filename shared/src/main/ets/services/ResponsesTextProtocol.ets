export const MAX_OPENAI_TRANSLATION_RESPONSE_BYTES: number = 8 * 1024 * 1024

export class OpenAiTextOutputError extends Error {
  readonly kind: string

  constructor(kind: string) {
    super('Model output: ' + kind)
    this.kind = kind
  }
}

function parseOutput<T>(value: string): T {
  try {
    return JSON.parse(value) as T
  } catch (_) {
    // The platform's JSON error can contain model output. Report only a fixed diagnostic category.
    throw new OpenAiTextOutputError('invalid_json')
  }
}

interface ChatText {
  content?: string
  refusal?: string | null
}

interface ChatChoice {
  finish_reason?: string | null
  message?: ChatText
}

interface ChatEnvelope {
  choices?: ChatChoice[]
  error?: Object | null
}

export class ChatCompletionsTextProtocol {
  static extract(body: string): string {
    if (body.length === 0 || body.length > MAX_OPENAI_TRANSLATION_RESPONSE_BYTES) {
      throw new OpenAiTextOutputError('response_size')
    }
    const data: ChatEnvelope = parseOutput<ChatEnvelope>(body)
    const reply: ChatChoice | undefined = Array.isArray(data?.choices) ? data.choices[0] : undefined
    if (data?.error || !reply) throw new OpenAiTextOutputError('failed')
    if (reply.finish_reason === 'length') throw new OpenAiTextOutputError('output_budget')
    if (reply.message?.refusal) throw new OpenAiTextOutputError('refused')
    // Some compatibility endpoints omit the marker. A supplied non-stop marker is authoritative.
    if (reply.finish_reason !== undefined && reply.finish_reason !== 'stop') throw new OpenAiTextOutputError('incomplete')
    const text: string = typeof reply.message?.content === 'string' ? reply.message.content.trim() : ''
    if (!text) throw new OpenAiTextOutputError('empty_output')
    return text
  }
}

interface RawResponsesContentPart {
  type: string
  text?: string
}

interface RawResponsesOutputItem {
  type: string
  role?: string
  phase?: string
  content?: RawResponsesContentPart[]
}

interface RawResponsesIncomplete {
  reason?: string
}

interface RawResponsesEnvelope {
  output?: RawResponsesOutputItem[]
  status?: string
  error?: Object | null
  incomplete_details?: RawResponsesIncomplete | null
}

interface RawResponsesStreamEvent {
  type: string
  delta?: string
  output_index?: number
  item?: RawResponsesOutputItem
  response?: RawResponsesEnvelope
}

/** Extracts completed assistant text without treating an individual text part as whole-response success. */
export class ResponsesTextProtocol {
  static extract(body: string, eventStream: boolean): string {
    if (body.length === 0 || body.length > MAX_OPENAI_TRANSLATION_RESPONSE_BYTES) {
      throw new OpenAiTextOutputError('response_size')
    }
    const stream: boolean = eventStream || /^\s*(?:data:|event:)/m.test(body)
    const text: string = stream
      ? ResponsesTextProtocol.extractEventStreamText(body)
      : ResponsesTextProtocol.envelopeText(parseOutput<RawResponsesEnvelope>(body))
    const normalized: string = text.trim()
    if (!normalized) throw new OpenAiTextOutputError('empty_output')
    return normalized
  }

  private static checkStatus(envelope: RawResponsesEnvelope): void {
    if (envelope.incomplete_details?.reason === 'max_output_tokens') {
      throw new OpenAiTextOutputError('output_budget')
    }
    if (envelope.error || envelope.status === 'failed') throw new OpenAiTextOutputError('failed')
    if (envelope.incomplete_details || (envelope.status !== undefined && envelope.status !== 'completed')) {
      throw new OpenAiTextOutputError('incomplete')
    }
  }

  private static envelopeText(envelope: RawResponsesEnvelope): string {
    if (!envelope) throw new OpenAiTextOutputError('failed')
    ResponsesTextProtocol.checkStatus(envelope)
    let text: string = ''
    if (Array.isArray(envelope.output)) {
      for (const item of envelope.output) {
        const candidate: string = ResponsesTextProtocol.outputItemText(item)
        if (candidate) text = candidate
      }
    }
    return text
  }

  private static extractEventStreamText(body: string): string {
    const deltas: Map<number, string[]> = new Map()
    const completedItems: Map<number, RawResponsesOutputItem> = new Map()
    let lastFinal: string = ''
    let complete: boolean = false
    let finalEnvelope: RawResponsesEnvelope | undefined = undefined
    // SSE joins multiple data lines in one event. A complete frame is still subject to terminal status.
    for (const frame of body.split(/\r?\n\r?\n/)) {
      const payload: string = frame.split(/\r?\n/).filter((line: string): boolean => line.startsWith('data:'))
        .map((line: string): string => line.substring(5).trim()).join('\n')
      if (!payload) continue
      if (payload === '[DONE]') {
        complete = true // Some OpenAI-compatible gateways use this stream terminator.
        continue
      }
      // Older gateways send one data record per line without blank event separators.
      let records: string[] = [payload]
      if (payload.includes('\n')) {
        try {
          JSON.parse(payload)
        } catch (_) {
          records = payload.split('\n')
        }
      }
      for (const record of records) {
        if (record === '[DONE]') {
          complete = true
          continue
        }
        const event: RawResponsesStreamEvent = parseOutput<RawResponsesStreamEvent>(record)
        if (event.type === 'error' || event.type === 'response.failed') throw new OpenAiTextOutputError('failed')
        if (event.type === 'response.incomplete') {
          if (event.response) ResponsesTextProtocol.checkStatus(event.response)
          throw new OpenAiTextOutputError('incomplete')
        }
        if (event.type === 'response.completed') {
          if (event.response) ResponsesTextProtocol.checkStatus(event.response)
          finalEnvelope = event.response
          complete = true
        }
        const index: number = event.output_index ?? 0
        if (event.type === 'response.output_text.delta' && typeof event.delta === 'string') {
          const parts: string[] = deltas.get(index) ?? []
          parts.push(event.delta)
          deltas.set(index, parts)
        }
        if (event.type === 'response.output_item.done' && event.item) {
          completedItems.set(index, event.item)
          const candidate: string = ResponsesTextProtocol.outputItemText(event.item)
          if (candidate) lastFinal = candidate
        }
      }
    }
    if (!complete) throw new OpenAiTextOutputError('incomplete')
    if (finalEnvelope && Array.isArray(finalEnvelope.output)) return ResponsesTextProtocol.envelopeText(finalEnvelope)
    if (lastFinal) return lastFinal
    let text: string = ''
    deltas.forEach((parts: string[], index: number): void => {
      if (!completedItems.has(index)) text = parts.join('')
    })
    return text
  }

  private static outputItemText(item: RawResponsesOutputItem): string {
    if (item?.type !== 'message' || (item.role && item.role !== 'assistant') ||
      item.phase?.toLowerCase() === 'analysis' || item.phase?.toLowerCase() === 'commentary' || !Array.isArray(item.content)) {
      return ''
    }
    const parts: string[] = []
    for (const part of item.content) {
      if (part?.type === 'refusal') throw new OpenAiTextOutputError('refused')
      if (part?.type === 'output_text' && typeof part.text === 'string') parts.push(part.text)
    }
    return parts.join('')
  }
}

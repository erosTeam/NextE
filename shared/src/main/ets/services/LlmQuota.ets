import { EhConstants } from '../constants/EhConstants'
import { findLlmProviderPreset, LlmProviderPreset } from '../model/LlmProviderPresets'
import { LLM_SOURCE_TYPE_OPENAI_COMPATIBLE, LlmSourceConnection } from '../model/LlmSourceProfile'
import { NetworkProbe, ProbeResponse, ProbeTransport, probeHttpError } from './LlmProbeTransport'

interface Balance {
  currency?: string
  total_balance?: string
  granted_balance?: string
  topped_up_balance?: string
}

interface Wallet {
  balance?: number
  giftBalance?: number
  voucherBalance?: number
}

interface Credits {
  monthlyCredits?: number
  purchasedCredits?: number
  freeCredits?: number
}

interface Meter {
  type?: string
  unit?: number
  number?: number
  percentage?: number
  percent?: number
  nextResetTime?: number
  resetsAt?: string
  resetAt?: number | string
  cap?: number
  used?: number
  currentValue?: number
  usage?: number
}

interface Windows {
  rolling?: Meter
  fiveHour?: Meter
  weekly?: Meter
  monthly?: Meter
}

interface Details {
  totalBalance?: string | number
  limits?: Meter[]
  available_balance?: number
  total_credits?: number
  total_usage?: number
  limit_remaining?: number
  limit?: number
  limit_reset?: string
  usage?: number
  balanceInfo?: Wallet
  windowLimits?: Windows
  credits?: Credits
}

export interface AccountStatus {
  success?: boolean
  code?: number | string
  error?: Object
}

interface Result extends AccountStatus {
  data?: Details
  balance_infos?: Balance[]
  balanceInfo?: Wallet
  usage?: Windows
  windowLimits?: Windows
  credits?: Credits
}

export interface QuotaLine {
  label: string
  value: string
  reset: number
  cachedAt?: number
}

function numeric(value: string | number | undefined): number | undefined {
  if (typeof value === 'string' && !/^-?\d+(\.\d+)?$/.test(value)) {
    return undefined
  }
  if (typeof value !== 'string' && typeof value !== 'number') {
    return undefined
  }
  const parsed: number = Number(value)
  return Number.isFinite(parsed) ? parsed : undefined
}

// Stored snapshots contain remaining percentages. Project every provider and
// Codex through the same used-value conversion exactly once.
export function quotaUsedPercent(line: QuotaLine): number | undefined {
  if (!line.value.endsWith('%')) {
    return undefined
  }
  const remaining: number | undefined = numeric(line.value.slice(0, -1))
  if (remaining === undefined || remaining < 0 || remaining > 100) {
    return undefined
  }
  return Math.round((100 - remaining) * 100) / 100
}

// Only the selected preset's own host may receive its key. A custom URL is never matched by hostname.
export function credentialPath(id: string): string {
  switch (id) {
    case 'deepseek':
      return '/user/balance'
    case 'kimi':
      return '/v1/users/me/balance'
    case 'glm-cn':
      return '/api/paas/v4/users/me/balance'
    case 'zai':
      return '/api/monitor/usage/quota/limit'
    case 'opencode-go':
      return '/inference/go/v1/usage'
    case 'command-code':
      return '/alpha/billing/credits'
    case 'openrouter':
      return '/api/v1/key'
    default:
      return ''
  }
}

function paths(id: string): string[] {
  const path: string = credentialPath(id)
  if (id === 'glm-cn') {
    return [path, '/api/monitor/usage/quota/limit']
  }
  if (id === 'openrouter') {
    return ['/api/v1/credits', path]
  }
  // The legacy wallet endpoint must never be used as proof of access.
  if (id === 'siliconflow') {
    return ['/v1/user/info']
  }
  return path.length > 0 ? [path] : []
}

// Both GLM platforms can report an auth failure in an HTTP 200 envelope.
export function accountError(id: string, result: AccountStatus): string {
  if (!result || typeof result !== 'object' || Array.isArray(result)) {
    return 'unexpected'
  }
  const nested: AccountStatus | undefined = result.error as AccountStatus | undefined
  const providerCode: number | string | undefined = nested?.code ?? result.code
  if ((id === 'zai' || id === 'glm-cn') && providerCode !== undefined) {
    const code: string = String(providerCode)
    if (code === '1000' || code === '1001' || code === '1003' || code === '1005' || code === '401') {
      return 'auth'
    }
    if (code === '403') {
      return 'denied'
    }
    if (code === '429') {
      return 'rate'
    }
    if (code !== '200' && code !== '0') {
      return 'rejected'
    }
  }
  return result.error !== undefined || result.success === false ? 'rejected' : ''
}

export function parseQuota(id: string, raw: string): QuotaLine[] {
  const r: Result = JSON.parse(raw) as Result
  const lines: QuotaLine[] = []
  if (accountError(id, r).length > 0) {
    return lines
  }
  const add = (
    label: string,
    amount: number | string | undefined,
    unit: string = '',
    reset: number = 0,
  ): void => {
    const n: number | undefined = numeric(amount)
    if (n !== undefined) {
      lines.push({ label: label, value: Number(n.toFixed(8)).toString() + unit, reset: reset })
    }
  }
  const meter = (label: string, m?: Meter): void => {
    if (!m) {
      return
    }
    let used: number | undefined = numeric(m.percent ?? m.percentage)
    const cap: number | undefined = numeric(m.cap ?? m.usage)
    const amount: number | undefined = numeric(m.used ?? m.currentValue)
    if (used === undefined && cap !== undefined && cap > 0 && amount !== undefined) {
      used = amount / cap * 100
    }
    if (used === undefined || used < 0 || !Number.isFinite(used)) {
      return
    }
    // Overage still represents an authenticated window with zero remaining.
    used = Math.min(100, used)
    const time: number | string | undefined = m.resetsAt ?? m.nextResetTime ?? m.resetAt
    let reset: number = numeric(time) ?? Date.parse(String(time))
    if (reset < 1e11) {
      reset *= 1000
    }
    add(label, Math.round((100 - used) * 100) / 100, '%', reset > 0 && reset < 1e14 ? reset : 0)
  }
  const d: Details | undefined = r.data
  if (id === 'deepseek' && Array.isArray(r.balance_infos)) {
    for (let i: number = 0; i < r.balance_infos.length; i++) {
      const item: Balance = r.balance_infos[i]
      if (item.currency !== 'CNY' && item.currency !== 'USD') {
        continue
      }
      const unit: string = ' ' + item.currency
      add('balance', item.total_balance, unit)
      add('cash', item.topped_up_balance, unit)
      add('gift', item.granted_balance, unit)
    }
  } else if (id === 'siliconflow') {
    add('balance', d?.totalBalance, ' CNY')
  } else if (id === 'kimi') {
    add('balance', d?.available_balance, ' CNY')
  } else if (id === 'openrouter') {
    const credits: number | undefined = numeric(d?.total_credits)
    const spent: number | undefined = numeric(d?.total_usage)
    if (credits !== undefined && spent !== undefined) {
      add('balance', credits - spent, ' USD')
    }
    add('key', d?.limit_remaining, ' USD')
    add('spent', d?.usage, ' USD')
  } else if (id === 'glm-cn' || id === 'zai') {
    if (id === 'glm-cn') {
      const wallet: Wallet | undefined = r.balanceInfo ?? d?.balanceInfo
      add('cash', wallet?.balance, ' CNY')
      add('gift', wallet?.giftBalance, ' CNY')
      add('voucher', wallet?.voucherBalance, ' CNY')
    }
    const limits: Meter[] | undefined = d?.limits
    if (Array.isArray(limits)) {
      for (let i: number = 0; i < limits.length; i++) {
        const m: Meter = limits[i]
        if (m.type === 'TIME_LIMIT') {
          meter('mcp', m)
        } else if (m.type === 'TOKENS_LIMIT' || m.type === 'CREDIT_LIMIT') {
          if (m.unit === 3 && m.number === 5) {
            meter('5h', m)
          } else if (m.unit === 6 && m.number === 1) {
            meter('week', m)
          } else {
            meter('plan', m)
          }
        }
      }
    }
  } else if (id === 'opencode-go' || id === 'command-code') {
    const w: Windows | undefined = id === 'opencode-go' ? r.usage : (r.windowLimits ?? d?.windowLimits)
    meter('5h', w?.rolling ?? w?.fiveHour)
    meter('week', w?.weekly)
    meter('month', w?.monthly)
    if (id === 'command-code') {
      const c: Credits | undefined = r.credits ?? d?.credits
      add('monthly', c?.monthlyCredits)
      add('purchased', c?.purchasedCredits)
      add('free', c?.freeCredits)
    }
  }
  return lines
}

function quotaErrorRank(reason: string): number {
  if (reason === 'auth') {
    return 3
  }
  if (reason === 'rate') {
    return 2
  }
  if (reason === 'denied') {
    return 1
  }
  return 0
}

export class LlmQuota {
  private network: NetworkProbe = new NetworkProbe()
  private stopped: boolean = false
  private failed: Set<string> = new Set<string>()

  static supported(id: string): boolean {
    return paths(id).length > 0
  }

  cancel(): void {
    this.stopped = true
    this.network.cancel()
  }

  async query(
    source: LlmSourceConnection,
    transport: ProbeTransport = this.network,
  ): Promise<QuotaLine[]> {
    this.failed.clear()
    const p = source.profile
    const preset: LlmProviderPreset | undefined = findLlmProviderPreset(p.providerPresetId)
    if (!preset || preset.baseUrl !== p.baseUrl || p.sourceType !== LLM_SOURCE_TYPE_OPENAI_COMPATIBLE ||
      source.apiKey.trim().length === 0 || /[\r\n\u0000]/.test(source.apiKey)) {
      throw new Error('invalid')
    }
    const origin: string = preset.baseUrl.split('/').slice(0, 3).join('/')
    const lines: QuotaLine[] = []
    let error: string = 'unavailable'
    const routePaths: string[] = paths(preset.id)
    for (let i: number = 0; i < routePaths.length; i++) {
      const path: string = routePaths[i]
      if (this.stopped) {
        break
      }
      this.failed.add(path)
      try {
        const headers: Record<string, string> = {
          'Authorization': 'Bearer ' + source.apiKey.trim(),
          'User-Agent': EhConstants.USER_AGENT,
          'Accept': 'application/json',
        }
        const reply = await transport.send({
          url: origin + path,
          headers: headers,
          body: '',
          accountId: p.sourceProfileId,
        })
        const reason: string = probeHttpError(reply.statusCode) ||
          accountError(preset.id, JSON.parse(reply.body) as Result)
        if (reason.length === 0) {
          const parsed: QuotaLine[] = parseQuota(preset.id, reply.body)
          if (parsed.length > 0) {
            this.failed.delete(path)
            for (let j: number = 0; j < parsed.length; j++) {
              lines.push(parsed[j])
            }
          }
        } else if (quotaErrorRank(reason) > quotaErrorRank(error) ||
          (quotaErrorRank(reason) === 0 && error === 'unavailable')) {
          error = reason
        }
      } catch (_) {
        /* Keep independent wallet and plan results even if one endpoint fails. */
      }
    }
    if (lines.length === 0 || this.stopped) {
      throw new Error(error)
    }
    return lines
  }

  // Wallet and plan/key endpoints are independent. Only carry the failed part
  // forward, retaining its original timestamp even after repeated failures.
  combine(id: string, fresh: QuotaLine[], previous: QuotaLine[], at: number): QuotaLine[] {
    const routes: string[] = paths(id)
    if (this.failed.size === 0 || routes.length !== 2) {
      return fresh
    }
    const carried: QuotaLine[] = []
    for (let i: number = 0; i < previous.length; i++) {
      const line: QuotaLine = previous[i]
      const wallet: boolean = id === 'glm-cn'
        ? (line.label === 'cash' || line.label === 'gift' || line.label === 'voucher')
        : line.label === 'balance'
      if (this.failed.has(routes[wallet ? 0 : 1])) {
        carried.push({
          label: line.label,
          value: line.value,
          reset: line.reset,
          cachedAt: line.cachedAt ?? at,
        })
      }
    }
    return this.failed.has(routes[0]) ? carried.concat(fresh) : fresh.concat(carried)
  }
}

import { cryptoFramework } from '@kit.CryptoArchitectureKit'

export function digestHex(bytes: Uint8Array): string {
  const parts: string[] = []
  for (let i: number = 0; i < bytes.length; i++) {
    parts.push(bytes[i].toString(16).padStart(2, '0'))
  }
  return parts.join('')
}

/**
 * Full lowercase hex SHA-256 over the supplied byte range.
 * Empty inputs finalize the initial digest state without calling updateSync with 0 bytes.
 */
export function sha256Hex(bytes: Uint8Array): string {
  const md: cryptoFramework.Md = cryptoFramework.createMd('SHA256')
  if (bytes.byteLength > 0) {
    md.updateSync({ data: bytes })
  }
  const result: Uint8Array = md.digestSync().data
  if (result.length !== 32) {
    throw new Error('invalid_digest_length')
  }
  return digestHex(result)
}

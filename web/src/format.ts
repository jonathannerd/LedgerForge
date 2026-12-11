const digits = new Intl.NumberFormat('en-US')
const time = new Intl.DateTimeFormat('en-US', { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' })
const date = new Intl.DateTimeFormat('en-US', { month: 'short', day: 'numeric', timeZone: 'UTC' })

export function money(raw: string | bigint): string {
  const amount = BigInt(raw)
  const absolute = amount < 0n ? -amount : amount
  return `${amount < 0n ? '−' : ''}$${digits.format(absolute / 100n)}.${String(absolute % 100n).padStart(2, '0')}`
}

export const integer = (value: number) => digits.format(value)
export const timestamp = (value: string | null) => value ? time.format(new Date(value)) : 'Untimed'
export const dayLabel = (value: string) => date.format(new Date(value))
export const percent = (value: number | null) => value === null ? '—' : `${(value * 100).toFixed(1)}%`
export const latency = (value: number | null) => value === null ? '—' : `${value.toFixed(3)} ms`
export const errorText = (error: unknown) => error instanceof Error ? error.message : 'The request failed.'
export const label = (value: string) => value.split('-').map(part => part.charAt(0).toUpperCase() + part.slice(1)).join(' ')
export const identifier = (prefix: string) => `${prefix}-${crypto.randomUUID()}`

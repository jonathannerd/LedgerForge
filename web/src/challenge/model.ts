export type Payment = { transactionId: string; sender: string; recipient: string; amount: string }
export type Reason = 'conflict' | 'amount' | 'same-wallet' | 'unknown-wallet' | 'funds' | 'invalid-key'
export type Posting = { wallet: string; side: 'Debit' | 'Credit'; amount: string }
type Receipt = { payment: Payment; number: number }

export interface Observation {
  outcome: 'posted' | 'retry' | 'rejected'
  reason: Reason | null
  receipt: number | null
  balances: Record<string, string>
  postings: Posting[]
}

export interface SampleLedger {
  balances: Record<string, string>
  receipts: ReadonlyMap<string, Receipt>
}

export const makeLedger = (balances: Record<string, string>): SampleLedger => ({ balances, receipts: new Map() })
export const total = (balances: Record<string, string>) =>
  Object.values(balances).reduce((sum, value) => sum + BigInt(value), 0n)

export function decimalMinor(input: string): string | null {
  const match = /^(-?)(\d{1,8})(?:\.(\d{1,2}))?$/.exec(input.trim())
  if (!match) return null
  const value = BigInt(match[2]!) * 100n + BigInt((match[3] ?? '').padEnd(2, '0'))
  return String(match[1] === '-' ? -value : value)
}

// This small educational model mirrors the order of production transfer checks.
// Its fixture contract is ordinary transfers between already opened wallets.
export function submit(ledger: SampleLedger, command: Payment): { ledger: SampleLedger; observation: Observation } {
  const { transactionId, sender, recipient, amount } = command
  const rejected = (reason: Reason) => ({ ledger, observation: {
    outcome: 'rejected' as const, reason, receipt: null, balances: ledger.balances, postings: [],
  } })
  const existing = ledger.receipts.get(transactionId)
  if (existing) {
    if (existing.payment.sender !== sender || existing.payment.recipient !== recipient || existing.payment.amount !== amount)
      return rejected('conflict')
    return { ledger, observation: { outcome: 'retry', reason: null, receipt: existing.number, balances: ledger.balances, postings: [] } }
  }
  if (!/^[A-Za-z0-9_-]{1,64}$/.test(transactionId)) return rejected('invalid-key')
  const value = BigInt(amount)
  if (value <= 0n) return rejected('amount')
  if (sender === recipient) return rejected('same-wallet')
  const from = ledger.balances[sender]
  const to = ledger.balances[recipient]
  if (!Object.hasOwn(ledger.balances, sender) || !Object.hasOwn(ledger.balances, recipient) || from === undefined || to === undefined)
    return rejected('unknown-wallet')
  if (BigInt(from) < value) return rejected('funds')
  const balances = { ...ledger.balances, [sender]: String(BigInt(from) - value), [recipient]: String(BigInt(to) + value) }
  const receipts = new Map(ledger.receipts)
  const receipt = receipts.size + 1
  receipts.set(transactionId, { payment: command, number: receipt })
  return { ledger: { balances, receipts }, observation: {
    outcome: 'posted', reason: null, receipt, balances,
    postings: [{ wallet: recipient, side: 'Debit', amount }, { wallet: sender, side: 'Credit', amount }],
  } }
}

export function history(starting: Record<string, string>, commands: Payment[]) {
  let ledger = makeLedger(starting)
  return commands.map(command => {
    const result = submit(ledger, command)
    ledger = result.ledger
    return result.observation
  })
}

export const descriptions: Record<Reason, string> = {
  'conflict': 'That key already belongs to a different payment.',
  'amount': 'A payment must be greater than zero.',
  'same-wallet': 'Choose two different wallets.',
  'unknown-wallet': 'Both wallets must exist before a transfer can post.',
  'funds': 'The sender has insufficient funds at the point of posting.',
  'invalid-key': 'The payment key uses an unsupported format.',
}

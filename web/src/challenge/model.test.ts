import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { decimalMinor, history, type Observation, type Payment } from './model'
import { changeAmount, verifyChain, type JournalRecord } from './journalCrypto'

interface References {
  cases: { title: string; starting: Record<string, string>; commands: Payment[]; observations: Observation[] }[]
  journal: { records: JournalRecord[]; checkpoint: { sequenceChecked: number; digestChecked: string } }
}

describe('educational transfer model', () => {
  it('parses decimal cents without floating point and rejects unsupported formats', () => {
    expect(['80', '0.05', '001.2', '-1.25', '1.005', '1e5'].map(decimalMinor)).toEqual(['8000', '5', '120', '-125', null, null])
  })

  it('posts only one of two affordable-in-isolation requests', () => {
    const initial = { shared: '10000', A: '0', B: '0' }
    const rows = history(initial, ['A', 'B'].map(wallet => ({
      transactionId: wallet, sender: 'shared', recipient: wallet, amount: '8000',
    })))
    expect(rows.map(row => row.outcome)).toEqual(['posted', 'rejected'])
    expect(rows[1]?.balances.shared).toBe('2000')
    expect(initial.shared).toBe('10000')
  })

  it('returns the same receipt for a retry and rejects a different value under the same key', () => {
    const payment = { transactionId: 'p', sender: 'oak', recipient: 'river', amount: '3500' }
    const rows = history({ oak: '4000', river: '0' }, [payment, payment, { ...payment, amount: '3600' }])
    expect(rows.map(row => row.outcome)).toEqual(['posted', 'retry', 'rejected'])
    expect(rows.map(row => row.receipt)).toEqual([1, 1, null])
    expect(rows[2]?.reason).toBe('conflict')
  })
})

describe.skipIf(process.env.LEDGERFORGE_VERIFY_REFERENCES !== '1')('fresh Haskell reference output', () => {
  const read = () => JSON.parse(readFileSync(new URL('../../public/challenge-cases.json', import.meta.url), 'utf8')) as References

  it('matches every generated outcome, receipt, balance, and posting', () => {
    const { cases } = read()
    expect(cases).toHaveLength(45)
    expect(cases.reduce((sum, entry) => sum + entry.commands.length, 0)).toBeGreaterThan(1000)
    for (const entry of cases)
      expect(history(entry.starting, entry.commands), entry.title).toEqual(entry.observations)
  })

  it('accepts the original hashes and identifies a real amount edit, broken sequence, or truncated head', async () => {
    const { records, checkpoint } = read().journal
    expect(await verifyChain(records, checkpoint)).toEqual({ accepted: true, verifiedRows: 5 })
    const changed = records.map(row => row.position === 4 ? changeAmount(row, '4800') : row)
    expect(await verifyChain(changed, checkpoint)).toMatchObject({ accepted: false, index: 3, verifiedRows: 3 })
    expect(await verifyChain(records.slice(0, -1), checkpoint)).toMatchObject({ accepted: false, index: null, verifiedRows: 4 })
    expect(await verifyChain([records[1]!, records[0]!, ...records.slice(2)], checkpoint)).toMatchObject({ accepted: false, index: 0 })
    expect(await verifyChain([records[0]!, ...records], checkpoint)).toMatchObject({ accepted: false, index: 1 })
  })
})

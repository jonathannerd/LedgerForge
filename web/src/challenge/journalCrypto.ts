export interface JournalRecord {
  position: number
  parentDigest: string
  digestHex: string
  payloadHex: string
}

export type ChainCheck =
  | { accepted: true; verifiedRows: number }
  | { accepted: false; verifiedRows: number; index: number | null; explanation: string }

const text = new TextEncoder()
export const asHex = (values: Uint8Array) => Array.from(values, x => x.toString(16).padStart(2, '0')).join('')

export function fromHex(value: string) {
  if (!/^(?:[0-9a-f]{2})*$/i.test(value)) throw new Error('The record does not contain valid hexadecimal data.')
  return Uint8Array.from(value.match(/../g) ?? [], pair => Number.parseInt(pair, 16))
}

export async function verifyChain(rows: JournalRecord[], head: { sequenceChecked: number; digestChecked: string }): Promise<ChainCheck> {
  let parent = '0'.repeat(64)
  for (const [index, row] of rows.entries()) {
    const fail = (explanation: string): ChainCheck => ({ accepted: false, index, verifiedRows: index, explanation })
    const position = index + 1
    if (row.position !== position) return fail(`Slot ${position} expects record #${position}, but contains #${row.position}.`)
    if (row.parentDigest !== parent) return fail(`Record #${position} points to a different predecessor.`)
    const prefix = text.encode(`ledgerforge/event/v1\n${row.position}\n${parent}\n`)
    const payload = fromHex(row.payloadHex)
    const bytes = new Uint8Array(prefix.length + payload.length)
    bytes.set(prefix)
    bytes.set(payload, prefix.length)
    const digest = asHex(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)))
    if (digest !== row.digestHex) return fail(`Record #${position} has a different SHA-256 fingerprint from its stored digest.`)
    parent = digest
  }
  if (rows.length !== head.sequenceChecked || parent !== head.digestChecked)
    return { accepted: false, verifiedRows: rows.length, index: null, explanation: 'The surviving prefix is valid, but its head differs from the retained checkpoint.' }
  return { accepted: true, verifiedRows: rows.length }
}

type TimedPayload = { tag: 'TimedTransferPosted'; contents: [string, { transfer: { amount: string } }] }

export function changeAmount(record: JournalRecord, newMinor: string): JournalRecord {
  const posted = JSON.parse(new TextDecoder().decode(fromHex(record.payloadHex))) as TimedPayload
  if (posted.tag !== 'TimedTransferPosted') throw new Error('Select a recorded payment to change its amount.')
  posted.contents[1].transfer.amount = newMinor
  return { ...record, payloadHex: asHex(text.encode(JSON.stringify(posted))) }
}

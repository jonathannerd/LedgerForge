import type { Assurance, BalanceMark, Entry, EvaluationSuite, Graph, Investigation, Metrics, Overview,
  Replay, Run, TamperResult, Transaction, Workload } from './api'

interface JournalRecord {
  position: number
  parentDigest: string
  digestHex: string
  payloadHex: string
}

export interface Frame {
  summary: Run
  live: Transaction[]
  flow: Graph
  sequence: number
  balanceTrace: BalanceMark[]
}

export interface Scenario {
  id: string
  workload: Workload
  frames: Frame[]
  replay: Replay[]
}

interface Fixture {
  overview: Overview
  graph: Graph
  transactions: Transaction[]
  replay: Replay[]
  journal: Entry[]
  records: JournalRecord[]
  assurance: Assurance
  evaluation: EvaluationSuite
  reference: Metrics
  scenarioIds: string[]
  investigations: { id: string; report: Investigation }[]
}

let pending: Promise<Fixture> | undefined

export function loadFixture() {
  pending ??= fetch(new URL(`${import.meta.env.BASE_URL}fixture.json`, document.baseURI))
    .then(response => {
      if (!response.ok) throw new Error('The Haskell demo fixture could not be loaded.')
      return response.json() as Promise<Fixture>
    }).catch(error => { pending = undefined; throw error })
  return pending
}

export async function loadScenario(id: string): Promise<Scenario> {
  const fixture = await loadFixture()
  if (!fixture.scenarioIds.includes(id)) throw new Error('This recorded scenario is unavailable.')
  const response = await fetch(new URL(`${import.meta.env.BASE_URL}scenario-${id}.json`, document.baseURI))
  if (!response.ok) throw new Error('The recorded workload could not be loaded.')
  return response.json() as Promise<Scenario>
}

function page<T>(values: T[], params: URLSearchParams, sequence: (value: T) => number) {
  const before = Number(params.get('before') ?? Number.MAX_SAFE_INTEGER)
  const size = Number(params.get('limit') ?? 30)
  const eligible = values.filter(value => sequence(value) < before).reverse()
  const items = eligible.slice(0, size)
  return { items, nextBefore: eligible.length > size ? sequence(items[size - 1]!) : null }
}

const text = new TextEncoder()
const hex = (values: Uint8Array) => Array.from(values, x => x.toString(16).padStart(2, '0')).join('')

async function checkCopy(data: Fixture, alteration: string): Promise<TamperResult> {
  const rows = data.records.map(row => ({ ...row }))
  if (alteration === 'modify') rows[0]!.payloadHex += '20'
  if (alteration === 'remove') rows.shift()
  if (alteration === 'duplicate') rows.unshift(rows[0]!)
  if (alteration === 'reorder') [rows[0], rows[1]] = [rows[1]!, rows[0]!]
  let parent = '0'.repeat(64)
  let explanation = ''
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i]!
    if (row.position !== i + 1 || row.parentDigest !== parent) {
      explanation = `Record ${i + 1} breaks the sequence or parent link.`
      break
    }
    const prefix = text.encode(`ledgerforge/event/v1\n${row.position}\n${parent}\n`)
    const bytes = new Uint8Array(prefix.length + row.payloadHex.length / 2)
    bytes.set(prefix)
    row.payloadHex.match(/../g)?.forEach((pair, offset) => { bytes[prefix.length + offset] = Number.parseInt(pair, 16) })
    const digest = hex(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)))
    if (digest !== row.digestHex) {
      explanation = `Record ${i + 1} fails the SHA-256 comparison against its stored digest.`
      break
    }
    parent = digest
  }
  if (!explanation && (parent !== data.assurance.digestChecked || rows.length !== data.assurance.sequenceChecked))
    explanation = 'The copy differs from the retained Haskell checkpoint.'
  return { alteration, chainAccepted: !explanation, originalRows: data.records.length,
    alteredRows: rows.length, explanation: explanation || 'Web Crypto verified every record against the exported checkpoint.' }
}

export async function demoRequest<T>(path: string, init?: RequestInit): Promise<T> {
  if (init?.method && init.method !== 'GET') throw new Error('Posting commands are available in the PostgreSQL workspace.')
  const fixture = await loadFixture()
  const url = new URL(path, 'https://demo.invalid')
  const { pathname, searchParams } = url
  let result: unknown
  if (pathname === '/overview') result = fixture.overview
  else if (pathname === '/accounts') result = fixture.overview.accountBalances
  else if (pathname === '/schedules') result = []
  else if (pathname === '/graph') result = fixture.graph
  else if (pathname === '/evaluation') result = fixture.evaluation
  else if (pathname === '/assurance') result = fixture.assurance
  else if (pathname === '/integrity') result = {
    verified: fixture.assurance.checks.every(check => check.passed),
    checkedSequence: fixture.assurance.sequenceChecked,
    message: 'The exported Haskell snapshot reconciled.',
  }
  else if (pathname.startsWith('/assurance/tamper/')) result = await checkCopy(fixture, pathname.split('/').at(-1)!)
  else if (pathname.startsWith('/investigations/')) result = fixture.investigations.find(row => row.id === decodeURIComponent(pathname.split('/').at(-1)!))?.report
  else if (pathname === '/journal') result = page(fixture.journal, searchParams, event => event.eventSequence)
  else if (/^\/journal\/\d+\/replay$/.test(pathname)) result = fixture.replay[Number(pathname.split('/')[2])]
  else if (pathname === '/lab') result = { evaluation: fixture.reference }
  else if (pathname === '/transactions') {
    const query = searchParams.get('q')?.toLowerCase()
    const wallet = searchParams.get('account')
    const risk = searchParams.get('risk')
    result = page(fixture.transactions.filter(tx => {
      const route = [tx.paymentId, tx.fromAccount, tx.toAccount]
      return (!query || route.some(item => item.toLowerCase().includes(query)))
        && (!wallet || tx.fromAccount === wallet || tx.toAccount === wallet)
        && (!risk || (risk === 'FLAGGED' ? tx.score >= 30 : tx.level === risk))
    }), searchParams, tx => tx.sequenceId)
  } else if (pathname.startsWith('/transactions/'))
    result = fixture.transactions.find(tx => tx.paymentId === decodeURIComponent(pathname.split('/').at(-1)!))
  if (result === undefined) throw new Error('This record is unavailable in the public demo.')
  return result as T
}

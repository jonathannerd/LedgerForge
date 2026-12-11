import type { Assurance, BalanceMark, Entry, EvaluationSuite, Graph, Investigation, Metrics, Overview,
  Replay, Run, TamperResult, Transaction, Workload } from './api'

import { verifyChain, type JournalRecord } from './challenge/journalCrypto'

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

export async function loadAsset<T>(name: string): Promise<T> {
  const response = await fetch(new URL(`${import.meta.env.BASE_URL}${name}.json`, document.baseURI))
  if (!response.ok) throw new Error('The Haskell demo data could not be loaded.')
  return response.json() as Promise<T>
}

let pending: Promise<Fixture> | undefined

export function loadFixture() {
  pending ??= loadAsset<Fixture>('fixture').catch(error => { pending = undefined; throw error })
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

async function checkCopy(data: Fixture, alteration: string): Promise<TamperResult> {
  const rows = data.records.map(row => ({ ...row }))
  if (alteration === 'modify') rows[0]!.payloadHex += '20'
  if (alteration === 'remove') rows.shift()
  if (alteration === 'duplicate') rows.unshift(rows[0]!)
  if (alteration === 'reorder') [rows[0], rows[1]] = [rows[1]!, rows[0]!]
  const check = await verifyChain(rows, data.assurance)
  return { alteration, chainAccepted: check.accepted, originalRows: data.records.length, alteredRows: rows.length,
    explanation: check.accepted ? 'Web Crypto verified every record against the exported checkpoint.' : check.explanation }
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

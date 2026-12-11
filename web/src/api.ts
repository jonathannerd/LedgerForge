import { demoRequest } from './demo'

export interface Account {
  account: string
  balanceMinor: string
}

export interface RiskFactor {
  signal: string
  label: string
  detail: string
  weight: number
}

export interface Transaction {
  sequenceId: number
  paymentId: string
  fromAccount: string
  toAccount: string
  amountMinor: string
  occurredAt: string | null
  score: number
  level: 'LOW' | 'REVIEW' | 'HIGH'
  factors: RiskFactor[]
  reverses: string | null
  reversedBy: string | null
}

export interface BalancePoint {
  day: string
  walletMinor: string
  flaggedCount: number
}

export interface Overview {
  customerBalanceMinor: string
  systemBalanceMinor: string
  transferVolumeMinor: string
  activeAccounts: number
  transferCount: number
  reviewCount: number
  highCount: number
  headSequence: number
  headHash: string
  balanceSeries: BalancePoint[]
  accountBalances: Account[]
  recent: Transaction[]
}

export interface Page<T> {
  items: T[]
  nextBefore: number | null
}

export interface Entry {
  eventSequence: number
  eventKind: string
  at: string | null
  hash: string
  parentHash: string
  subject: string
  postings: { postingWallet: string; side: 'Debit' | 'Credit'; quantityMinor: string }[]
}

export interface Integrity {
  verified: boolean
  checkedSequence: number
  message: string
}

export interface Replay {
  replaySequence: number
  replayAccounts: Account[]
  replayEntry: Entry | null
  replayIntegrity: Integrity
}

export interface Edge {
  source: string
  target: string
  volumeMinor: string
  count: number
  maximumRisk: number
}

export interface Graph {
  nodes: Account[]
  edges: Edge[]
}

export interface NewPayment {
  idempotencyKey: string
  from: string
  to: string
  dollars: string
}

export interface Schedule {
  due: string
  status: 'pending' | 'paid' | 'rejected'
  failure: string | null
  planned: { transactionId: string; sender: string; recipient: string; amount: string }
}

export interface Workload {
  payments: number
  accountCount: number
  workers: number
  rate: number
  duplicateEvery: number
  overdraftEvery: number
  patternType: 'Routine' | 'Cycles' | 'Outliers' | 'Mixed' | 'Contention'
  seed: number
}

export interface Metrics {
  truePositive: number
  falsePositive: number
  trueNegative: number
  falseNegative: number
  precision: number | null
  recall: number | null
  f1: number | null
  falsePositiveRate: number | null
}

export interface Run {
  runId: number
  workload: Workload
  phase: 'running' | 'complete' | 'failed'
  attempts: number
  posted: number
  duplicates: number
  rejected: number
  alerts: number
  elapsedSeconds: number
  throughput: number
  p50Ms: number | null
  p95Ms: number | null
  verification: string | null
  metrics: Metrics
  recentAttempts: Attempt[]
}

export interface Lab {
  current: Run | null
  previous: Run[]
  live: Transaction[]
  flow: Graph | null
  balanceTrace: BalanceMark[]
  lastSequence: number
  evaluation: Metrics
}

export const browserDemo = import.meta.env.VITE_LEDGERFORGE_DEMO === '1'

export async function request<T>(path: string, init?: RequestInit): Promise<T> {
  if (browserDemo) return demoRequest<T>(path, init)
  const res = await fetch(`/api${path}`, { ...init, headers: { 'Content-Type': 'application/json', ...init?.headers } })
  if (!res.ok) {
    const text = await res.text()
    let message = text || `Request failed (${res.status})`
    try { message = (JSON.parse(text) as { error?: string }).error ?? message } catch { /* Plain-text HTTP errors. */ }
    throw new Error(message)
  }
  return res.json() as Promise<T>
}

export function post<T>(path: string, input: unknown): Promise<T> {
  return request(path, { method: 'POST', body: JSON.stringify(input) })
}

export function query(params: Record<string, string | number | null | undefined>) {
  const search = new URLSearchParams()
  for (const [key, value] of Object.entries(params)) {
    if (value !== undefined && value !== null && value !== '') search.set(key, String(value))
  }
  return search.size ? `?${search}` : ''
}

export interface Assurance {
  sequenceChecked: number
  digestChecked: string
  checks: { checkName: string; passed: boolean; evidence: string }[]
}

export interface TamperResult {
  alteration: string
  chainAccepted: boolean
  explanation: string
  originalRows: number
  alteredRows: number
}

export interface FlowStep {
  flowPayment: string
  flowFrom: string
  flowTo: string
  flowAmount: string
  flowAt: string
  flowRisk: number
}

export interface Investigation {
  incomingPaths: FlowStep[][]
  outgoingPaths: FlowStep[][]
  relatedCluster: string[]
  counterpartyCount: number
  concentration: number | null
  observedTransfers: number
}

export interface EvaluationSuite {
  developmentSeeds: number[]
  evaluationSeeds: number[]
  testedPayments: number
  thresholdResults: { cutoff: number; aggregate: Metrics }[]
}

export interface Attempt {
  worker: number
  attemptId: string
  attemptFrom: string
  attemptTo: string
  attemptOutcome: 'posted' | 'rejected' | 'duplicate'
}

export interface BalanceMark {
  traceSequence: number
  traceBalanceMinor: string
}

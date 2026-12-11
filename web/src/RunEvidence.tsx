import type { Attempt, BalanceMark } from './api'
import { money } from './format'
import { Empty } from './ui'

export function RunLanes({ attempts }: { attempts: Attempt[] }) {
  const workers = [...new Set(attempts.map(a => a.worker))].sort((a, b) => a - b)
  return <section className="panel"><div className="panel-head table-head"><div><h2>Recent command outcomes</h2>
    <p>Accepted payments, idempotent retries, and rejections in recorded completion order.</p></div></div>
    {workers.length ? <div className="run-lanes">{workers.map(worker => <div key={worker}>
      <strong>{worker ? `Worker ${worker}` : 'Recorded sequence'}</strong>
      <ol>{[...attempts].reverse().map((attempt, index) => attempt.worker === worker && <li
        key={`${attempt.attemptId}-${index}`} className={attempt.attemptOutcome}
        title={`${attempt.attemptId} · ${attempt.attemptOutcome}`}>
        <span className="sr-only">{attempt.attemptId} {attempt.attemptOutcome}</span>
      </li>)}</ol>
    </div>)}</div> : <Empty text="Run a workload to record command outcomes." />}
    <div className="lane-legend"><span>Posted</span><span>Retry</span><span>Rejected</span></div>
  </section>
}

export function WalletTrace({ points }: { points: BalanceMark[] }) {
  const last = points.at(-1)
  if (!last) return null
  const values = points.map(p => Number(p.traceBalanceMinor))
  const max = Math.max(1, ...values)
  const ends = Math.max(1, last.traceSequence)
  const path = points.map((point, i) => `${i ? 'L' : 'M'} ${8 + 584 * point.traceSequence / ends} ${88 - 74 * (values[i] ?? 0) / max}`).join(' ')
  return <section className="panel wallet-trace"><div className="panel-head table-head"><div><h2>Wallet balance evolution</h2>
    <p>Lab 0 · posted balance by journal sequence</p></div><strong>{money(last.traceBalanceMinor)}</strong></div>
    <svg viewBox="0 0 600 95" role="img" aria-label={`Lab wallet balance reached ${money(last.traceBalanceMinor)} at sequence ${last.traceSequence}`}>
      <path d="M8 88 H592" className="chart-grid" /><path d={path} className="chart-line" />
    </svg>
  </section>
}

import { useState } from 'react'
import { ArrowDownLeft, ArrowRight, ArrowUpRight, CircleDollarSign, Hash, Plus, ScanLine, ShieldCheck, Wallet } from 'lucide-react'
import type { Integrity, Overview as OverviewData, Transaction } from './api'
import { integer, money } from './format'
import { useRemote } from './state'
import { BalanceChart } from './Charts'
import { Heading, Loading, Notice, TransactionsTable } from './ui'

export function Overview({ revision, showPayment, newPayment }: {
  revision: number; showPayment: (tx: Transaction) => void; newPayment?: () => void
}) {
  const { data, error } = useRemote<OverviewData>('/overview', revision)
  const integrity = useRemote<Integrity>('/integrity', revision)
  const [days, setDays] = useState(30)
  if (!data) return <><Heading title="Overview" description="Balances, payments, and ledger integrity." /><Notice error={error} />{!error && <Loading />}</>
  const points = data.balanceSeries.slice(-days)
  const change = BigInt(data.customerBalanceMinor) - BigInt(points[0]?.walletMinor ?? data.customerBalanceMinor)
  const percentChange = points[0] && BigInt(points[0].walletMinor) !== 0n
    ? Number(change * 10000n / BigInt(points[0].walletMinor)) / 100 : null
  const GainIcon = change < 0n ? ArrowDownLeft : ArrowUpRight
  return <>
    <Heading title="Overview" description="Balances, payments, and ledger integrity."
      action={<><a className="button secondary" href="#lab">Open simulation lab <ArrowUpRight size={16} /></a>
        {newPayment && <button className="button primary" onClick={newPayment}><Plus size={17} /> New payment</button>}</>} />
    <Notice error={error} />
    <div className="overview-grid">
      <section className="panel balance-panel">
        <div className="panel-head">
          <div><div className="metric-label"><Wallet size={16} /> Customer wallet balance</div>
            <p className="hero-number">{money(data.customerBalanceMinor)}</p></div>
          <div className="segments" aria-label="Balance history period">{[7, 30, 90].map(n =>
            <button onClick={() => setDays(n)} key={n} aria-pressed={days === n}>{n}D</button>)}</div>
        </div>
        <div className="balance-change">
          <span className={change >= 0n ? 'gain' : 'loss'}><GainIcon size={15} />{percentChange === null ? money(change) : `${percentChange >= 0 ? '+' : ''}${percentChange.toFixed(1)}%`}</span>
          <span>over the last {days} days</span>
        </div>
        <BalanceChart points={points} />
      </section>
      <section className="integrity-panel">
        <div className="integrity-decoration" aria-hidden><div /><div /><div /></div>
        <div className="shield-tile"><ShieldCheck size={23} aria-hidden /></div>
        <h2>Journal integrity</h2>
        <p>Event replay, balanced postings, and a verifiable SHA-256 chain.</p>
        <div className="integrity-status" aria-live="polite">
          <span className={integrity.data?.verified ? 'status-light verified' : 'status-light'} />
          {integrity.error ? 'Check unavailable' : integrity.data ? (integrity.data.verified && integrity.data.checkedSequence === data.headSequence ? 'All checks passed' : integrity.data.verified ? 'Checking latest events' : 'Verification failed') : 'Checking journal'}
        </div>
        <dl><div><dt>Checkpoint</dt><dd>#{integer(data.headSequence)}</dd></div>
          <div><dt>Chain head</dt><dd className="mono">{data.headHash.slice(0, 12)}…</dd></div></dl>
        <a className="integrity-link" href="#journal">Explore journal <ArrowRight size={16} /></a>
      </section>
    </div>
    <section className="metric-strip" aria-label="Ledger totals">
      <div><span className="metric-icon purple"><CircleDollarSign size={18} /></span><div><span>Payment volume</span><strong>{money(data.transferVolumeMinor)}</strong></div></div>
      <div><span className="metric-icon green"><Hash size={18} /></span><div><span>Posted payments</span><strong>{integer(data.transferCount)}</strong></div></div>
      <div><span className="metric-icon orange"><ScanLine size={18} /></span><div><span>Flagged for review</span><strong>{integer(data.reviewCount)} <small>{data.highCount} high risk</small></strong></div></div>
    </section>
    <section className="panel">
      <div className="panel-head table-head"><div><h2>Recent payments</h2><p>Latest activity in the committed ledger.</p></div><a className="button secondary compact" href="#transactions">View all <ArrowRight size={15} /></a></div>
      <TransactionsTable rows={data.recent} onSelect={showPayment} />
    </section>
  </>
}

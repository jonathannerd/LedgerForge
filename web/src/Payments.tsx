import { useState, type FormEvent } from 'react'
import { ArrowLeft, ArrowRight, CalendarClock, Plus, RotateCcw, Search } from 'lucide-react'
import { post, query, type Account, type NewPayment, type Page, type Schedule, type Transaction } from './api'
import { errorText, identifier, label, money, timestamp } from './format'
import { useRemote } from './state'
import { FlowInvestigation } from './Investigation'
import { Badge, Dialog, Empty, Heading, Loading, Notice, Route, TransactionsTable } from './ui'

export function PaymentForm({ revision, close, saved }: {
  revision: number; close: () => void; saved: (tx?: Transaction) => void
}) {
  const accounts = useRemote<Account[]>('/accounts', revision)
  const [data, setData] = useState<NewPayment>(() => ({ from: '', to: '', dollars: '', idempotencyKey: identifier('pay') }))
  const [due, setDue] = useState('')
  const [scheduled, setScheduled] = useState(false)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const set = (key: keyof NewPayment, value: string) => setData(previous => ({ ...previous, [key]: value }))
  async function submit(event: FormEvent) {
    event.preventDefault()
    setError('')
    setBusy(true)
    try {
      if (scheduled) {
        await post<Schedule>('/schedules', { payment: data, executeAt: new Date(due).toISOString() })
        saved()
      } else saved(await post<Transaction>('/transactions', data))
    } catch (problem) { setError(errorText(problem)) }
    finally { setBusy(false) }
  }
  return <Dialog title="New payment" onClose={close}>
    <form onSubmit={submit} className="form">
      <Notice error={error || accounts.error} />
      <div className="form-columns">
        <label>From account<select required value={data.from} onChange={e => set('from', e.target.value)}>
          <option value="">Choose account</option>{accounts.data?.map(a => <option value={a.account} key={a.account}>{label(a.account)}</option>)}
        </select></label>
        <label>To account<select required value={data.to} onChange={e => set('to', e.target.value)}>
          <option value="">Choose account</option>{accounts.data?.filter(a => a.account !== data.from).map(a => <option key={a.account} value={a.account}>{label(a.account)}</option>)}
        </select></label>
      </div>
      <label>Amount (USD)<input required placeholder="0.00" inputMode="decimal" pattern="[0-9]+(\.[0-9]{1,2})?" maxLength={20} value={data.dollars} onChange={e => set('dollars', e.target.value)} /></label>
      <label>Idempotency key<input required className="mono" pattern="[A-Za-z0-9_\-]{1,64}" maxLength={64}
        value={data.idempotencyKey} onChange={e => set('idempotencyKey', e.target.value)} /></label>
      <label className="checkbox"><input type="checkbox" checked={scheduled} onChange={e => setScheduled(e.target.checked)} /> Schedule for later</label>
      {scheduled && <label>Run at local time<input type="datetime-local" required value={due} onChange={e => setDue(e.target.value)} /></label>}
      <div className="form-actions"><button type="button" className="button secondary" onClick={close}>Cancel</button>
        <button className="button primary" disabled={busy || !accounts.data}>{busy ? 'Submitting…' : scheduled ? 'Schedule payment' : 'Post payment'}</button></div>
    </form>
  </Dialog>
}

export function PaymentDetails({ tx, close, update, allowReverse, nativeTrace }: {
  tx: Transaction; close: () => void; update: (tx: Transaction) => void; allowReverse: boolean; nativeTrace: boolean
}) {
  const [reverse, setReverse] = useState(false)
  const [key, setKey] = useState(() => identifier('reversal'))
  const [error, setError] = useState('')
  const [working, setWorking] = useState(false)
  async function submit(event: FormEvent) {
    event.preventDefault()
    setWorking(true)
    setError('')
    try { update(await post<Transaction>(`/transactions/${encodeURIComponent(tx.paymentId)}/reverse`, { reversalKey: key })) }
    catch (problem) { setError(errorText(problem)) }
    finally { setWorking(false) }
  }
  return <Dialog title="Payment details" onClose={close}>
    <div className="detail-body">
      <div className="payment-detail-amount"><strong>{money(tx.amountMinor)}</strong><Badge level={tx.level} /></div>
      <Route from={tx.fromAccount} to={tx.toAccount} />
      <dl className="detail-facts">
        <div><dt>Payment ID</dt><dd className="mono">{tx.paymentId}</dd></div>
        <div><dt>Posted</dt><dd>{timestamp(tx.occurredAt)}</dd></div>
        <div><dt>Journal sequence</dt><dd>#{tx.sequenceId}</dd></div>
        {tx.reverses && <div><dt>Reverses</dt><dd>{tx.reverses}</dd></div>}
        {tx.reversedBy && <div><dt>Reversed by</dt><dd>{tx.reversedBy}</dd></div>}
      </dl>
      <section className="risk-breakdown">
        <div className="section-title"><h3>Risk assessment</h3><strong>{tx.score}<small> / 100</small></strong></div>
        <progress max="100" value={tx.score} aria-label="Risk score" />
        {tx.factors.length ? tx.factors.map(f => <div className="factor" key={f.signal}>
          <div><strong>{f.label}</strong><p>{f.detail}</p></div><span>+{f.weight}</span>
        </div>) : <p className="muted">No risk signals were recorded.</p>}
      </section>
      {nativeTrace && tx.fromAccount !== 'treasury' && tx.toAccount !== 'treasury' && <FlowInvestigation transaction={tx} />}
      <Notice error={error} />
      {allowReverse && !tx.reversedBy && !tx.reverses && (reverse ?
        <form className="form inline-form" onSubmit={submit}>
          <p className="muted">Create a compensating entry. The recipient must have enough funds.</p>
          <label>Reversal idempotency key<input required maxLength={64} value={key} onChange={e => setKey(e.target.value)} /></label>
          <div className="form-actions"><button type="button" className="button secondary" onClick={() => setReverse(false)}>Cancel reversal</button>
            <button className="button primary" disabled={working}>{working ? 'Posting…' : 'Confirm reversal'}</button></div>
        </form> : <button className="button secondary" onClick={() => setReverse(true)}><RotateCcw size={16} /> Reverse payment</button>)}
    </div>
  </Dialog>
}

export function Payments({ revision, select, newPayment, fraud = false }: {
  revision: number; select: (t: Transaction) => void; newPayment?: () => void; fraud?: boolean
}) {
  const [search, setSearch] = useState('')
  const [risk, setRisk] = useState(fraud ? 'FLAGGED' : '')
  const [account, setAccount] = useState('')
  const [before, setBefore] = useState<number[]>([])
  const [tab, setTab] = useState<'history' | 'scheduled'>('history')
  const [term, setTerm] = useState('')
  const accounts = useRemote<Account[]>(fraud ? null : '/accounts', revision)
  const data = useRemote<Page<Transaction>>(tab === 'history' ? `/transactions${query({ q: term.trim(), account, risk, before: before.at(-1) })}` : null, revision)
  const scheduled = useRemote<Schedule[]>(tab === 'scheduled' ? '/schedules' : null, revision)
  const heading = !fraud && <Heading title="Transactions" description="Search payments, inspect receipts, and manage scheduled activity."
    action={newPayment && <button className="button primary" onClick={newPayment}><Plus size={17} /> New payment</button>} />
  return <>{heading}<section className="panel">
    {fraud ? <div className="panel-head table-head"><div><h2>Flagged payments</h2><p>Open a receipt to inspect the contributing risk signals.</p></div></div>
      : <div className="panel-tabs" aria-label="Transaction views">
        <button aria-pressed={tab === 'history'} onClick={() => setTab('history')}>Payment history</button>
        <button aria-pressed={tab === 'scheduled'} onClick={() => setTab('scheduled')}><CalendarClock size={16} /> Scheduled</button>
      </div>}
    {tab === 'history' ? <>
      <div className="filters">
        <form className="search" onSubmit={e => { e.preventDefault(); setTerm(search); setBefore([]) }}>
          <Search size={17} /><input aria-label="Search transactions" placeholder="Search payment or account" value={search}
            onChange={e => { setSearch(e.target.value); if (!e.target.value) { setTerm(''); setBefore([]) } }} />
          <button className="button secondary compact">Search</button>
        </form>
        {!fraud && <select aria-label="Filter by account" value={account} onChange={e => { setAccount(e.target.value); setBefore([]) }}>
          <option value="">All accounts</option>{accounts.data?.map(a => <option value={a.account} key={a.account}>{label(a.account)}</option>)}
        </select>}
        <select aria-label="Filter by risk" value={risk} onChange={e => { setRisk(e.target.value); setBefore([]) }}>
          {!fraud && <option value="">All risk levels</option>}
          <option value="FLAGGED">All flagged</option><option value="HIGH">High risk</option><option value="REVIEW">Review</option>
          {!fraud && <option value="LOW">Low risk</option>}
        </select>
      </div>
      <Notice error={data.error} />
      {data.data ? <TransactionsTable rows={data.data.items} onSelect={select} /> : !data.error && <Loading />}
      <div className="pagination">
        <button className="button secondary compact" disabled={!before.length} onClick={() => setBefore(before.slice(0, -1))}><ArrowLeft size={15} /> Newer</button>
        <span>Page {before.length + 1}</span>
        <button className="button secondary compact" disabled={!data.data?.nextBefore} onClick={() => {
          const cursor = data.data?.nextBefore
          if (cursor) setBefore([...before, cursor])
        }}>Older <ArrowRight size={15} /></button>
      </div>
    </> : <>
      <Notice error={scheduled.error} />
      {scheduled.data ? scheduled.data.length ? <div className="table-scroll"><table>
        <thead><tr><th>Payment ID</th><th>Route</th><th>Due</th><th>Amount</th><th>Status</th></tr></thead>
        <tbody>{scheduled.data.map(s => <tr key={s.planned.transactionId}><td className="mono">{s.planned.transactionId}</td>
          <td><Route from={s.planned.sender} to={s.planned.recipient} /></td><td>{timestamp(s.due)}</td><td>{money(s.planned.amount)}</td>
          <td><Badge level={s.status} />{s.failure && <small>{s.failure}</small>}</td></tr>)}</tbody>
      </table></div> : <Empty text="There are no scheduled payments." /> : !scheduled.error && <Loading />}
    </>}
  </section></>
}

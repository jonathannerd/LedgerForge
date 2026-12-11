import { useState } from 'react'
import { ArrowLeft, ArrowRight, CircleCheck, Fingerprint, ShieldCheck } from 'lucide-react'
import type { Entry, Integrity, Overview, Page, Replay } from './api'
import { query } from './api'
import { integer, label, money, timestamp } from './format'
import { useRemote } from './state'
import { AccountRows, Empty, Heading, Loading, Notice } from './ui'

export function ReplayPanel({ sequence, base = '/journal', revision }: { sequence: number; base?: string; revision: number }) {
  const { data, error } = useRemote<Replay>(`${base}/${sequence}/replay`, revision)
  const entry = data?.replayEntry
  return <section className="panel replay-panel">
    <div className="panel-head table-head"><div><h2>Replay at #{integer(sequence)}</h2><p>Wallet balances reconstructed from the journal prefix.</p></div>
      {data?.replayIntegrity.verified && <span className="pill good"><CircleCheck size={15} /> Reconciled</span>}</div>
    <Notice error={error || (data && !data.replayIntegrity.verified ? data.replayIntegrity.message : '')} />
    {data ? <>
      {entry && <div className="entry-detail"><div><h3>{entry.eventKind}</h3><p>{entry.subject} · {timestamp(entry.at)}</p></div>
        {entry.postings.length > 0 && <div className="posting-pair">{entry.postings.map(p => <div key={p.side}><span>{p.side} · {label(p.postingWallet)}</span><strong>{money(p.quantityMinor)}</strong></div>)}</div>}
        <dl className="detail-facts"><div><dt>Event digest</dt><dd className="mono">{entry.hash}</dd></div>
          <div><dt>Parent digest</dt><dd className="mono">{entry.parentHash}</dd></div></dl>
      </div>}
      <AccountRows rows={data.replayAccounts} />
    </> : !error && <Loading />}
  </section>
}

export function Journal({ revision }: { revision: number }) {
  const [before, setBefore] = useState<number[]>([])
  const [selected, setSelected] = useState<number | null>(null)
  const [check, setCheck] = useState(0)
  const audit = useRemote<Integrity>('/integrity', revision + check)
  const overview = useRemote<Overview>('/overview', revision)
  const journal = useRemote<Page<Entry>>(`/journal${query({ before: before.at(-1) })}`, revision)
  const head = overview.data?.headSequence ?? 0
  return <>
    <Heading title="Event journal" description="Inspect the SHA-256 chain, verify the ledger, and replay a historical checkpoint."
      action={<button className="button primary" onClick={() => setCheck(check + 1)}><ShieldCheck size={17} /> Verify ledger</button>} />
    <Notice error={audit.error || journal.error || overview.error} />
    <section className="panel journal-check">
      <span className="metric-icon purple"><Fingerprint size={24} /></span>
      <div><h2>{audit.data?.verified ? 'Integrity verified' : audit.data ? 'Verification failed' : 'Journal verification'}</h2>
        <p>{audit.data?.message ?? 'Checking replay, the hash chain, and persisted balances.'}</p></div>
      {audit.data && <span className={`pill ${audit.data.verified ? 'good' : 'danger'}`}><span />Seq. {integer(audit.data.checkedSequence)}</span>}
    </section>
    <div className="journal-grid">
      <section className="panel">
        <div className="panel-head table-head"><div><h2>Journal entries</h2><p>Newest first, with hash prefix and sequence.</p></div></div>
        {journal.data ? journal.data.items.length ? <div className="table-scroll"><table>
          <thead><tr><th>Sequence</th><th>Event</th><th>Digest</th></tr></thead>
          <tbody>{journal.data.items.map(e => <tr key={e.eventSequence} className={selected === e.eventSequence ? 'selected-row' : ''}>
            <td><button className="table-link mono" onClick={() => setSelected(e.eventSequence)}>#{e.eventSequence}</button></td>
            <td>{e.eventKind}<small>{e.subject}</small></td><td className="mono muted">{e.hash.slice(0, 10)}…</td>
          </tr>)}</tbody>
        </table></div> : <Empty text="The journal is empty." /> : !journal.error && <Loading />}
        <div className="pagination"><button className="button secondary compact" disabled={!before.length} onClick={() => setBefore(before.slice(0, -1))}><ArrowLeft size={15} /> Newer</button>
          <button className="button secondary compact" disabled={!journal.data?.nextBefore} onClick={() => {
            if (journal.data?.nextBefore) setBefore([...before, journal.data.nextBefore])
          }}>Older <ArrowRight size={15} /></button></div>
      </section>
      <div className="stack">
        <section className="panel range-panel"><label>Replay sequence
          <input type="range" min={0} max={head} value={selected ?? head} onChange={e => setSelected(e.target.valueAsNumber)} />
        </label><div><span>Genesis</span><span>#{integer(head)} latest</span></div></section>
        <ReplayPanel sequence={selected ?? head} revision={revision} />
      </div>
    </div>
  </>
}

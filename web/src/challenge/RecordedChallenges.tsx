import { useEffect, useState, type FormEvent } from 'react'
import { ArrowRight, CircleCheck, CircleX, Fingerprint, Play, Pause } from 'lucide-react'
import type { Assurance, Entry, Graph, Investigation, Transaction, Workload } from '../api'
import { loadAsset, loadFixture, type Frame } from '../demo'
import { label, money, timestamp, integer, errorText } from '../format'
import { FlowEvidence } from '../Investigation'
import { NetworkGraph } from '../Network'
import { WalletTrace } from '../RunEvidence'
import { useRemote } from '../state'
import { Loading, Notice, Route } from '../ui'
import { changeAmount, verifyChain, type JournalRecord, type ChainCheck } from './journalCrypto'
import { decimalMinor } from './model'
import { ExperimentHeading, Prediction, Reset, Wallets } from './MoneyChallenges'

function useAsset<T>(load: () => Promise<T>) {
  const [state, setState] = useState<{ data: T | null; error: string }>({ data: null, error: '' })
  useEffect(() => {
    let active = true
    void load().then(data => { if (active) setState({ data, error: '' }) })
      .catch(err => { if (active) setState({ data: null, error: errorText(err) }) })
    return () => { active = false }
  }, [load])
  return state
}

const caseIds = ['lf-30-a', 'lf-30-b', 'lf-30-c', 'lf-30-d']

function caseGraph(payments: Transaction[], source: Graph): Graph {
  const accounts = new Set(payments.flatMap(t => [t.fromAccount, t.toAccount]))
  return {
    nodes: source.nodes.filter(a => accounts.has(a.account)),
    edges: payments.map(t => ({ source: t.fromAccount, target: t.toAccount,
      volumeMinor: t.amountMinor, count: 1, maximumRisk: t.score })),
  }
}

export function FollowMoney() {
  const dataset = useAsset(loadFixture)
  const [selected, setSelected] = useState(caseIds[0]!)
  const [prediction, setPrediction] = useState('')
  const [revealed, setRevealed] = useState(false)
  const [generation, setGeneration] = useState(0)
  const payments = dataset.data?.transactions.filter(t => caseIds.includes(t.paymentId))
  const payment = payments?.find(t => t.paymentId === selected)
  const evidence = useRemote<Investigation>(payment ? `/investigations/${selected}` : null)
  const decision = revealed && payment && (payment.score >= 30 ? 'Flag for review' : 'Keep monitoring')
  const reset = () => { setSelected(caseIds[0]!); setPrediction(''); setRevealed(false); setGeneration(value => value + 1) }
  if (!dataset.data || !payments) return dataset.error ? <Notice error={dataset.error} /> : <Loading />
  return <div className="challenge-stack">
    <NetworkGraph key={generation} graph={caseGraph(payments, dataset.data.graph)} showRisk={revealed}
      pulse={payment && { worker: 0, attemptId: payment.paymentId, attemptFrom: payment.fromAccount, attemptTo: payment.toAccount, attemptOutcome: 'posted' }} />
    <div className="experiment-grid">
      <section className="experiment-card">
        <ExperimentHeading title="Case timeline">Select a payment to follow its route. The amounts, times, and scoring come from the Haskell fixture.</ExperimentHeading>
        <ol className="case-timeline">{payments.map((t, i) => <li key={t.paymentId}>
          <button type="button" aria-pressed={t.paymentId === selected}
            aria-label={`Payment ${i + 1} from ${label(t.fromAccount)} to ${label(t.toAccount)} for ${money(t.amountMinor)}`}
            onClick={() => { setSelected(t.paymentId); setPrediction(''); setRevealed(false) }}>
            <div><Route from={t.fromAccount} to={t.toAccount} /><small>{timestamp(t.occurredAt)}</small></div>
            <strong>{money(t.amountMinor)}</strong>
          </button>
        </li>)}</ol>
        <Prediction title="What would you do with this payment?" options={['Flag for review', 'Keep monitoring']}
          value={prediction} onChange={setPrediction} />
        <div className="experiment-actions"><button className="button primary" onClick={() => setRevealed(true)} disabled={revealed || !payment}>Reveal engine assessment</button>
          <Reset onClick={reset}>Reset investigation</Reset></div>
        {revealed && payment && <div className="challenge-result" role="status">
          <strong>{decision} · {payment.score} / 100</strong>
          {prediction && <p>{prediction === decision ? 'Your prediction matched the engine’s decision.' : 'Your prediction differed from the engine’s decision.'}</p>}
          {payment.factors.length ? <ul>{payment.factors.map(factor => <li key={factor.signal}><strong>{factor.label} (+{factor.weight})</strong> {factor.detail}</li>)}</ul>
            : <p>The engine recorded no contributing risk factors for this payment.</p>}
          <p>A flag is a reason to review a transaction. It establishes neither fraud nor intent.</p>
        </div>}
      </section>
      <section className="experiment-card flow-investigation">
        <ExperimentHeading title="Follow the payment paths">Explore routes leading up to and away from the selected payment.</ExperimentHeading>
        <Notice error={evidence.error} />
        {evidence.data ? <FlowEvidence evidence={evidence.data} /> : !evidence.error && <Loading />}
      </section>
    </div>
  </div>
}

interface JournalSample { records: JournalRecord[]; events: Entry[]; checkpoint: Assurance }
const loadChallengeJournal = () => loadAsset<{ journal: JournalSample }>('challenge-cases')

type EditedRecord = { record: JournalRecord; id: string; changedAmount?: string }

export function RewriteHistory() {
  const loaded = useAsset(loadChallengeJournal)
  const sample = loaded.data?.journal
  const [edits, setEdits] = useState<EditedRecord[]>()
  const [operation, setOperation] = useState('modify')
  const [target, setTarget] = useState(4)
  const [amount, setAmount] = useState('90')
  const [result, setResult] = useState<ChainCheck>()
  const [error, setError] = useState('')
  const [waiting, setWaiting] = useState(false)
  if (!sample) return loaded.error ? <Notice error={loaded.error} /> : <Loading />

  const original: EditedRecord[] = sample.records.map(record => ({ record, id: `record-${record.position}` }))
  const rows = edits ?? original
  const options = sample.events.filter(event => operation === 'modify' ? event.postings.length > 0
    : operation !== 'reorder' || event.eventSequence !== sample.records.length)
  const chosen = options.find(e => e.eventSequence === target) ?? options[0]
  const minor = decimalMinor(amount)

  function edit(event: FormEvent) {
    event.preventDefault()
    if (!chosen) return
    setError(''); setResult(undefined)
    const source = original[chosen.eventSequence - 1]
    if (!source) return
    const next = original.slice()
    const index = chosen.eventSequence - 1
    if (operation === 'modify' && minor !== null) {
      try { next[index] = { ...source, record: changeAmount(source.record, minor), changedAmount: minor } }
      catch (problem) { setError(errorText(problem)); return }
    } else if (operation === 'remove') next.splice(index, 1)
    else if (operation === 'duplicate') next.splice(index + 1, 0, { ...source, id: `duplicate-${source.id}` })
    else if (operation === 'reorder' && next[index + 1]) [next[index], next[index + 1]] = [next[index + 1]!, source]
    setEdits(next)
  }
  async function verify() {
    if (!sample) return
    setWaiting(true); setResult(undefined); setError('')
    try { setResult(await verifyChain(rows.map(row => row.record), sample.checkpoint)) }
    catch (problem) { setError(errorText(problem)) }
    finally { setWaiting(false) }
  }
  return <div className="experiment-grid">
    <section className="experiment-card">
      <ExperimentHeading title="Change the copy">Choose a record and an edit. The original checkpoint stays fixed.</ExperimentHeading>
      <form className="challenge-form" onSubmit={edit}>
        <label>Journal operation<select value={operation} disabled={waiting} onChange={e => setOperation(e.target.value)}>
          <option value="modify">Modify a payment amount</option><option value="remove">Remove a record</option>
          <option value="duplicate">Duplicate a record</option><option value="reorder">Swap with the next record</option>
        </select></label>
        <label>Target record<select value={chosen?.eventSequence ?? ''} disabled={waiting} onChange={e => setTarget(Number(e.target.value))}>
          {options.map(entry => <option key={entry.eventSequence} value={entry.eventSequence}>#{entry.eventSequence} · {entry.subject}</option>)}
        </select></label>
        {operation === 'modify' && <label>Replacement amount ($)<input inputMode="decimal" value={amount}
          onChange={e => setAmount(e.target.value)} disabled={waiting} required /></label>}
        <div className="experiment-actions"><button className="button primary" disabled={waiting || (operation === 'modify'
          && (minor === null || minor === chosen?.postings[0]?.quantityMinor))}>Apply edit</button>
          <button className="button secondary" type="button" disabled={waiting} onClick={() => { setEdits(undefined); setResult(undefined); setError('') }}>
            Restore original
          </button></div>
      </form>
      <div className="retained-checkpoint"><Fingerprint size={18} /><div><strong>Retained checkpoint #{sample.checkpoint.sequenceChecked}</strong>
        <code title={sample.checkpoint.digestChecked}>{sample.checkpoint.digestChecked.slice(0, 18)}…</code></div></div>
    </section>
    <section className="experiment-card journal-exhibit">
      <ExperimentHeading title="Walk the hash chain">Check each record and the final digest against the original checkpoint.</ExperimentHeading>
      <ol className="challenge-timeline hash-timeline" aria-label="Journal copy">
        {rows.map((row, i) => {
          const event = sample.events[row.record.position - 1]
          const breakHere = result?.accepted === false && i === result.index
          const passed = result && i < result.verifiedRows
          const value = row.changedAmount ?? event?.postings[0]?.quantityMinor
          return <li key={row.id} className={breakHere ? 'hash-break' : ''} style={passed ? { animationDelay: `${i * 55}ms` } : undefined}>
            <span className={`outcome-indicator ${breakHere ? 'rejected' : passed ? 'posted' : ''}`}>
              {breakHere ? <CircleX size={16} /> : passed ? <CircleCheck size={16} /> : i + 1}
            </span>
            <div><strong>#{row.record.position} · {event?.subject}</strong><small>{event?.eventKind}{value ? ` · ${money(value)}` : ''}</small></div>
            <code>{row.record.digestHex.slice(0, 8)}</code>
          </li>
        })}
      </ol>
      <Notice error={error} />
      <button className="button primary" disabled={waiting} onClick={() => void verify()}><Fingerprint size={16} />
        {waiting ? 'Checking hashes…' : 'Verify journal copy'}</button>
      {result && <div className={`challenge-result ${result.accepted ? 'posted' : 'rejected'}`} role="status">
        <strong>{result.accepted ? 'Chain verified' : 'Alteration detected'}</strong>
        <p>{result.accepted ? `${result.verifiedRows} records match the retained checkpoint.` : result.explanation}</p>
      </div>}
    </section>
  </div>
}

const loadStress = () => loadAsset<{ workload: Workload; frames: Frame[] }>('challenge-stress')

export function StressTest() {
  const trace = useAsset(loadStress)
  const [position, setPosition] = useState(0)
  const [playing, setPlaying] = useState(false)
  const [speed, setSpeed] = useState(1)
  const max = (trace.data?.frames.length ?? 1) - 1
  const running = playing && position < max
  useEffect(() => {
    if (!running) return
    const timer = window.setTimeout(() => setPosition(p => Math.min(p + 1, max)), 330 / speed)
    return () => window.clearTimeout(timer)
  }, [position, running, max, speed])
  const frame = trace.data?.frames[position]
  if (!trace.data || !frame) return trace.error ? <Notice error={trace.error} /> : <Loading />
  const run = frame.summary
  const last = trace.data.frames.at(-1)?.summary
  const latestPayment = frame.live.find(t => !t.paymentId.startsWith('lab-fund-'))
  const controls = [
    ['Accepted', run.posted], ['Rejected', run.rejected], ['Duplicate retries', run.duplicates], ['Flagged', run.alerts],
  ] as const
  const seek = (index: number) => { setPlaying(false); setPosition(index) }
  return <div className="challenge-stack">
    <div className="experiment-grid stress-intro">
      <section className="experiment-card">
        <ExperimentHeading title="Replay the workload">Seed {trace.data.workload.seed} · {integer(trace.data.workload.payments)} base payments. The timeline shows sampled outcomes from an actual Haskell run.</ExperimentHeading>
        <div className="experiment-actions"><button className="button primary" onClick={() => {
          if (position === max) { setPosition(0); setPlaying(true) } else setPlaying(!running)
        }}>{running ? <Pause size={16} /> : <Play size={16} />}{running ? 'Pause playback' : position === max ? 'Replay workload' : 'Play recorded workload'}</button>
          <Reset onClick={() => seek(0)}>Reset playback</Reset></div>
        <label className="playback-speed">Playback speed<select value={speed} onChange={e => setSpeed(Number(e.target.value))}>
          <option value={0.5}>0.5×</option><option value={1}>1×</option><option value={2}>2×</option>
        </select></label>
        <div className="experiment-actions"><button className="button secondary" disabled={position === 0} onClick={() => seek(position - 1)}>Previous checkpoint</button>
          <button className="button secondary" disabled={position === max} onClick={() => seek(position + 1)}>Next checkpoint <ArrowRight size={15} /></button></div>
        <label className="challenge-range">Workload checkpoint<input type="range" min={0} max={max} value={position} onChange={e => seek(e.target.valueAsNumber)} />
          <span>{integer(run.attempts)} / {integer(last?.attempts ?? 0)} attempted</span></label>
      </section>
      <section className="experiment-card">
        <ExperimentHeading title="Recorded outcomes">A flagged payment can also be accepted. Counts advance as the recorded ledger commits.</ExperimentHeading>
        <div className="stress-counts">{controls.map(([text, value]) => <div key={text}><span>{text}</span><strong>{integer(value)}</strong></div>)}</div>
        <div className="challenge-result" role={position === max ? 'status' : undefined}>
          <strong>{run.verification === 'verified' ? 'Final journal verified by Haskell' : `Journal at sequence #${frame.sequence}`}</strong>
          <p>{position === max ? `${integer(run.attempts)} attempts recorded in the trace.` : 'Play to the final checkpoint to see the verification result.'}</p>
        </div>
      </section>
    </div>
    <WalletTrace points={frame.balanceTrace} />
    <NetworkGraph graph={frame.flow} pulse={latestPayment && { worker: 0, attemptId: latestPayment.paymentId,
      attemptFrom: latestPayment.fromAccount, attemptTo: latestPayment.toAccount, attemptOutcome: 'posted' }} />
    <section className="experiment-card"><ExperimentHeading title="Wallets at this checkpoint">Balances come from the selected Haskell ledger snapshot.</ExperimentHeading>
      <Wallets balances={Object.fromEntries(frame.flow.nodes.map(node => [node.account, node.balanceMinor]))} />
    </section>
  </div>
}

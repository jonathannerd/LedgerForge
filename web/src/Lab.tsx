import { useEffect, useState, type FormEvent } from 'react'
import { Activity, CirclePlay, FlaskConical, Gauge, GitFork, ShieldCheck } from 'lucide-react'
import { post, type Integrity, type Lab as LabData, type Transaction, type Workload } from './api'
import { errorText, integer, latency, percent } from './format'
import { useRemote } from './state'
import { Evaluation } from './Fraud'
import { NetworkGraph } from './Network'
import { ReplayPanel } from './Journal'
import { RunLanes, WalletTrace } from './RunEvidence'
import { saveJSON, TamperPanel } from './Assurance'
import { scenarioNames } from './DemoLab'
import { Badge, Empty, Heading, Notice, TransactionsTable } from './ui'

const defaults: Workload = {
  payments: 1200, accountCount: 12, workers: 4, rate: 400,
  duplicateEvery: 12, overdraftEvery: 19, patternType: 'Mixed', seed: 41,
}

const fields: { key: Exclude<keyof Workload, 'patternType'>; title: string; min: number; max: number }[] = [
  { key: 'payments', title: 'Base payments', min: 1, max: 10000 },
  { key: 'accountCount', title: 'Accounts', min: 6, max: 100 },
  { key: 'workers', title: 'Workers', min: 1, max: 32 },
  { key: 'rate', title: 'Target attempts / sec', min: 0, max: 20000 },
  { key: 'duplicateEvery', title: 'Retry every N payments', min: 0, max: 10000 },
  { key: 'overdraftEvery', title: 'Overdraft every N payments', min: 0, max: 10000 },
  { key: 'seed', title: 'Seed', min: -2147483648, max: 2147483647 },
]

export function Lab({ select }: { select: (tx: Transaction) => void }) {
  const presets: Record<string, Partial<Workload>> = {
    routine: { patternType: 'Routine', duplicateEvery: 0, overdraftEvery: 0 },
    contention: { patternType: 'Contention', payments: 48, workers: 8, rate: 0, duplicateEvery: 0, overdraftEvery: 0 },
    retries: { patternType: 'Routine', duplicateEvery: 3, overdraftEvery: 0 },
    overdrafts: { patternType: 'Routine', duplicateEvery: 0, overdraftEvery: 4 },
    cycles: { patternType: 'Cycles', duplicateEvery: 0, overdraftEvery: 0 },
  }
  const [preset, setPreset] = useState('')
  const [config, setConfig] = useState<Workload>(defaults)
  const [attempt, setAttempt] = useState(0)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const [sequence, setSequence] = useState<number | null>(null)
  const [checks, setChecks] = useState(0)
  const response = useRemote<LabData>('/lab', attempt)
  const verification = useRemote<Integrity>(checks ? '/lab/integrity' : null, checks)
  const data = response.data
  const run = data?.current
  const running = run?.phase === 'running'
  useEffect(() => {
    if (!running) return
    const timer = window.setInterval(() => setAttempt(value => value + 1), 800)
    return () => window.clearInterval(timer)
  }, [running])
  const totalAttempts = run ? run.workload.payments + (run.workload.duplicateEvery ? Math.floor(run.workload.payments / run.workload.duplicateEvery) : 0)
    + (run.workload.overdraftEvery ? Math.floor(run.workload.payments / run.workload.overdraftEvery) : 0) : 0
  async function start(event: FormEvent) {
    event.preventDefault()
    setBusy(true)
    setError('')
    try {
      await post('/lab', config)
      setChecks(0)
      setSequence(null)
      setAttempt(value => value + 1)
    } catch (problem) { setError(errorText(problem)) }
    finally { setBusy(false) }
  }

  return <>
    <Heading title="Simulation lab" description="Stress-test payment networks, inject fraud patterns, and measure the ledger under load." />
    <Notice error={error || response.error || verification.error} />
    <div className="lab-grid">
      <section className="panel workload-panel">
        <div className="panel-head table-head"><div><h2>Configure workload</h2><p>Each run starts with an isolated, funded ledger.</p></div><FlaskConical className="accent" size={22} /></div>
        <form className="form" onSubmit={start}>
          <label>Curated scenario<select value={preset} onChange={e => {
            const chosen = e.target.value; setPreset(chosen)
            if (presets[chosen]) setConfig({ ...defaults, ...presets[chosen] })
          }}><option value="">Custom workload</option>{Object.entries(scenarioNames).map(([id, scenario]) =>
            <option key={id} value={id}>{scenario.title}</option>)}</select></label>
          {preset && <p className="muted">{scenarioNames[preset]?.description}</p>}

          <div className="form-columns">{fields.map(field => <label key={field.key}>{field.title}<input required type="number"
            min={field.min} max={field.max} value={Number.isNaN(config[field.key]) ? '' : config[field.key]}
            onChange={e => setConfig(previous => ({ ...previous, [field.key]: e.target.valueAsNumber }))} /></label>)}
            <label>Traffic pattern<select value={config.patternType} onChange={e => setConfig(c => ({ ...c, patternType: e.target.value as Workload['patternType'] }))}>
              <option value="Contention">Shared-wallet contention</option><option value="Mixed">Cycles and outliers</option><option value="Cycles">Circular transfers</option><option value="Outliers">Amount outliers</option><option value="Routine">Routine traffic</option>
            </select></label></div>
          <p className="muted form-hint">Use 0 for unlimited rate or to disable a retry or overdraft injection.</p>
          <button className="button primary" disabled={busy || running}><CirclePlay size={18} />{busy ? 'Starting…' : running ? 'Simulation running' : 'Run simulation'}</button>
        </form>
      </section>
      <section className="panel run-panel">
        <div className="panel-head table-head"><div><h2>Run telemetry</h2><p>{run ? `Run #${run.runId} · ${run.workload.workers} workers · seed ${run.workload.seed}` : 'Throughput, latency, and integrity checks.'}</p></div>
          {run ? <Badge level={run.phase} /> : <Activity className="accent" size={22} />}</div>
        {run ? <>
          <div className="run-progress"><div><strong>{integer(run.attempts)} / {integer(totalAttempts)} attempts</strong><span>{run.elapsedSeconds.toFixed(2)} s</span></div>
            <progress max={Math.max(1, totalAttempts)} value={run.attempts} aria-label="Simulation attempts completed" /></div>
          <div className="run-metrics">
            <div><span>Throughput</span><strong>{integer(Math.round(run.throughput))}<small> / sec</small></strong></div>
            <div><span>p50 latency</span><strong>{latency(run.p50Ms)}</strong></div>
            <div><span>p95 latency</span><strong>{latency(run.p95Ms)}</strong></div>
            <div><span>Posted</span><strong>{integer(run.posted)}</strong></div>
            <div><span>Idempotent retries</span><strong>{integer(run.duplicates)}</strong></div>
            <div><span>Rejected</span><strong>{integer(run.rejected)}</strong></div>
            <div><span>Risk alerts</span><strong>{integer(run.alerts)}</strong></div>
            <div><span>Recall</span><strong>{percent(run.metrics.recall)}</strong></div>
          </div>
          <div className="run-verify"><button className="button secondary compact" onClick={() => setChecks(value => value + 1)}><ShieldCheck size={16} /> Verify run</button>
            <span aria-live="polite">{verification.data ? `#${verification.data.checkedSequence} · ${verification.data.message}` : run.verification === 'verified' ? 'Final journal verified' : run.verification}</span></div>
        </> : <div className="run-empty"><span className="metric-icon purple"><Gauge size={24} /></span><Empty text="Start a workload to see its results here." /></div>}
      </section>
    </div>
    {preset === 'tamper' && <TamperPanel />}
    {run && data && <>
      <button className="button secondary export-run" onClick={() => saveJSON(`ledgerforge-run-${run.runId}.json`, data)}>Export run results</button>
      <RunLanes attempts={run.recentAttempts} />
      <WalletTrace points={data.balanceTrace} />
      <div className="lab-grid">
        <Evaluation stats={run.metrics} />
        <section className="panel"><div className="panel-head table-head"><div><h2>Workload comparison</h2><p>Current and recent runs from this server session.</p></div><GitFork size={19} className="accent" /></div>
          <div className="table-scroll"><table><thead><tr><th>Run</th><th>Workers</th><th>Attempts / sec</th><th>p95</th></tr></thead>
            <tbody>{[run, ...data.previous].map(entry => <tr key={entry.runId}><td>#{entry.runId}<small>{integer(entry.attempts)} attempts</small></td>
              <td>{entry.workload.workers}</td><td>{integer(Math.round(entry.throughput))}</td><td>{latency(entry.p95Ms)}</td></tr>)}</tbody></table></div>
        </section>
      </div>
      <section className="panel"><div className="panel-head table-head"><div><h2>Live lab payments</h2><p>Latest posts from the isolated run.</p></div></div>
        <TransactionsTable rows={data.live.filter(tx => !tx.paymentId.startsWith('lab-fund-'))} onSelect={select} />
      </section>
      {data.flow && <NetworkGraph key={run.runId} graph={data.flow} pulse={run.recentAttempts.find(attempt => attempt.attemptOutcome === 'posted')} />}
      <section className="panel range-panel"><label>Simulation replay
        <input type="range" min={0} max={data.lastSequence} value={sequence ?? data.lastSequence} onChange={e => setSequence(e.target.valueAsNumber)} />
      </label><div><span>Genesis</span><span>#{integer(data.lastSequence)} latest</span></div></section>
      <ReplayPanel sequence={sequence ?? data.lastSequence} base="/lab/journal" revision={run.runId} />
    </>}
  </>
}

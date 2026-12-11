import { useEffect, useState } from 'react'
import { CirclePlay, Download, Pause } from 'lucide-react'
import type { Transaction } from './api'
import { loadScenario, type Frame, type Scenario } from './demo'
import { errorText, integer } from './format'
import { AccountRows, Heading, Loading, Notice, TransactionsTable } from './ui'
import { NetworkGraph } from './Network'
import { saveJSON, TamperPanel } from './Assurance'
import { RunLanes, WalletTrace } from './RunEvidence'

export const scenarioNames: Record<string, { title: string; description: string }> = {
  routine: { title: 'Routine payments', description: 'Follow transfers through a funded wallet network.' },
  contention: { title: 'Payment contention', description: 'Many commands compete for one wallet. Only affordable transfers post.' },
  retries: { title: 'Duplicate retries', description: 'Repeated IDs return the original result without adding a posting.' },
  overdrafts: { title: 'Insufficient funds', description: 'Oversized commands fail without changing wallet balances.' },
  cycles: { title: 'Circular payments', description: 'A short directed path can raise a risk signal when a transfer closes the cycle.' },
  tamper: { title: 'Journal tampering', description: 'See which hash or sequence check catches an altered record.' },
}

export function DemoLab({ select }: { select: (tx: Transaction) => void }) {
  const [data, setData] = useState<Scenario>()
  const [error, setError] = useState('')
  const [scenario, setScenario] = useState('routine')
  const [index, setIndex] = useState(0)
  const [playing, setPlaying] = useState(false)
  const [speed, setSpeed] = useState(18)
  const [replay, setReplay] = useState<number>()
  const [previous, setPrevious] = useState<{ id: string; frame: Frame }[]>([])
  const selected = data?.id === scenario ? data : undefined
  const frame = selected?.frames[index]
  const max = (selected?.frames.length ?? 1) - 1
  const ledger = frame && selected?.replay[replay ?? frame.sequence]
  useEffect(() => {
    if (scenario === 'tamper') return
    let current = true
    void loadScenario(scenario).then(loaded => { if (current) setData(loaded) })
      .catch(err => { if (current) setError(errorText(err)) })
    return () => { current = false }
  }, [scenario])
  useEffect(() => {
    if (!playing || index >= max) return
    const timer = setTimeout(() => setIndex(i => Math.min(max, i + 1)), 1000 / speed)
    return () => clearTimeout(timer)
  }, [playing, index, max, speed])
  const setCase = (key: string) => {
    if (frame && index > 0) setPrevious(value => [{ id: scenario, frame }, ...value.filter(item => item.id !== scenario)].slice(0, 3))
    setError(''); setScenario(key); setPlaying(false); setIndex(0); setReplay(undefined)
  }
  return <>
    <Heading title="Simulation lab" description="Play Haskell-generated workloads and inspect every recorded ledger state." />
    <Notice error={error} />
    {!selected && scenario !== 'tamper' && !error && <Loading />}
    <section className="panel showcase-controls">
      <label>Scenario<select value={scenario} onChange={event => setCase(event.target.value)}>
        {Object.entries(scenarioNames).map(([key, info]) => <option key={key} value={key}>{info.title}</option>)}
      </select></label>
      <p>{scenarioNames[scenario]?.description}</p>
      {frame && <div className="play-controls">
        <button className="button primary" onClick={() => {
          if (index >= max) { setIndex(0); setReplay(undefined); setPlaying(true) }
          else setPlaying(!playing)
        }}>{playing && index < max ? <><Pause size={17} /> Pause</> : <><CirclePlay size={17} /> Play scenario</>}</button>
        <label>Playback attempts / sec<select value={speed} onChange={e => setSpeed(Number(e.target.value))}>
          {[6, 18, 40].map(value => <option key={value}>{value}</option>)}
        </select></label>
        <button className="button secondary" onClick={() => saveJSON(`ledgerforge-${scenario}.json`, selected)}><Download size={16} /> Export scenario</button>
      </div>}
      {frame?.summary.verification === "verified" && <p role="status">Recorded journal verified by Haskell.</p>}

      {frame && <label>Playback position<input type="range" min={0} max={max} value={index}
        onChange={e => { setPlaying(false); setIndex(e.target.valueAsNumber); setReplay(undefined) }} /><span>{index} / {max} attempts</span></label>}
    </section>
    {scenario === 'tamper' && <TamperPanel />}
    {frame && <>
      <section className="metric-strip">
        <div><div><span>Accepted</span><strong>{integer(frame.summary.posted)}</strong></div></div>
        <div><div><span>Duplicate / rejected</span><strong>{frame.summary.duplicates} / {frame.summary.rejected}</strong></div></div>
        <div><div><span>Risk alerts</span><strong>{frame.summary.alerts}</strong></div></div>
      </section>
      <NetworkGraph graph={frame.flow} pulse={frame.summary.recentAttempts.find(attempt => attempt.attemptOutcome === 'posted')} />
      <WalletTrace points={frame.balanceTrace} />
      <section className="panel"><div className="panel-head table-head"><h2>Recorded payments</h2></div>
        <TransactionsTable rows={frame.live.filter(t => !t.paymentId.startsWith('lab-fund-'))} onSelect={select} /></section>
      <RunLanes attempts={frame.summary.recentAttempts} />
      {ledger && <section className="panel"><div className="panel-head table-head"><div><h2>Replay at #{ledger.replaySequence}</h2>
        <p>{ledger.replayIntegrity.message}</p></div></div><div className="range-panel"><label>Replay sequence
          <input type="range" min={0} max={frame.sequence} value={ledger.replaySequence} onChange={e => setReplay(e.target.valueAsNumber)} />
        </label></div><AccountRows rows={ledger.replayAccounts} /></section>}
      {previous.length > 0 && <section className="panel"><div className="panel-head table-head"><h2>Scenario comparison</h2></div>
        <div className="table-scroll"><table><thead><tr><th>Scenario</th><th>Posted</th><th>Retries</th><th>Rejected</th></tr></thead>
        <tbody>{[{ id: scenario, frame }, ...previous.filter(row => row.id !== scenario)].map(item => <tr key={item.id}>
          <td>{scenarioNames[item.id]?.title}</td><td>{item.frame.summary.posted}</td><td>{item.frame.summary.duplicates}</td><td>{item.frame.summary.rejected}</td>
        </tr>)}</tbody></table></div></section>}
    </>}
  </>
}

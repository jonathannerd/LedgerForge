import { useEffect, useState, type FormEvent, type ReactNode } from 'react'
import { ArrowDownRight, ArrowLeftRight, ArrowRight, Check, CircleAlert, Radio, RotateCcw, Wallet, Zap } from 'lucide-react'
import { label, money } from '../format'
import { decimalMinor, descriptions, history, makeLedger, submit, total, type Observation, type Payment } from './model'

export function ExperimentHeading({ title, children }: { title: string; children?: ReactNode }) {
  return <div className="experiment-heading"><h2>{title}</h2>{children && <p>{children}</p>}</div>
}

export function Reset({ onClick, children = 'Reset experiment' }: { onClick: () => void; children?: ReactNode }) {
  return <button className="button secondary" type="button" onClick={onClick}><RotateCcw size={16} />{children}</button>
}

export function Prediction({ title, options, value, onChange }: {
  title: string; options: string[]; value: string; onChange: (value: string) => void;
}) {
  return <fieldset className="challenge-prediction">
    <legend>{title}</legend>
    <div>{options.map(option => <label key={option} className={value === option ? 'picked' : ''}>
      <input type="radio" name={title} value={option} checked={value === option} onChange={() => onChange(option)} />{option}
    </label>)}</div>
  </fieldset>
}

export function Wallets({ balances, highlight }: { balances: Record<string, string>; highlight?: string[] }) {
  return <div className="challenge-wallets" role="group" aria-label="Wallet balances">
    {Object.entries(balances).map(([wallet, value]) => <div key={wallet} className={highlight?.includes(wallet) ? 'changed' : ''}>
      <Wallet size={17} aria-hidden /><span>{label(wallet)}</span><strong>{money(value)}</strong>
    </div>)}
  </div>
}

const outcomeText = { posted: 'Accepted', rejected: 'Rejected', retry: 'Same receipt' }

function Attempts({ rows, messages }: { rows: Observation[]; messages?: string[] }) {
  if (!rows.length) return null
  return <ol className="challenge-timeline" aria-label="Payment outcomes">
    {rows.map((row, i) => <li key={i}>
      <span className={`outcome-indicator ${row.outcome}`}>{row.outcome === 'rejected' ? <CircleAlert size={16} /> : row.outcome === 'retry' ? <Radio size={16} /> : <Check size={16} />}</span>
      <div><strong>{messages?.[i] ?? `Request ${String.fromCharCode(65 + i)}`}</strong>
        <small>{row.reason ? descriptions[row.reason] : row.outcome === 'retry' ? `Receipt #${row.receipt} returned. No new posting.` : `Receipt #${row.receipt} recorded.`}</small></div>
      <span className={`challenge-chip ${row.outcome}`}>{outcomeText[row.outcome]}</span>
    </li>)}
  </ol>
}

export function BalanceRace() {
  const [start, setStart] = useState('100')
  const [amount, setAmount] = useState('80')
  const [size, setSize] = useState(2)
  const [first, setFirst] = useState('A')
  const [prediction, setPrediction] = useState('')
  const [trial, setTrial] = useState<{ start: string; rows: Observation[]; order: string[]; guess: string }>()
  const [step, setStep] = useState(0)
  const running = Boolean(trial && step < trial.rows.length)
  useEffect(() => {
    if (!trial || step >= trial.rows.length) return
    const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches
    const timer = window.setTimeout(() => setStep(step + 1), reduced ? 80 : step === 0 ? 460 : 560)
    return () => window.clearTimeout(timer)
  }, [trial, step])
  const initial = decimalMinor(start)
  const value = decimalMinor(amount)
  const valid = initial !== null && BigInt(initial) >= 0n && value !== null && BigInt(value) > 0n
  const names = Array.from({ length: size }, (_, index) => String.fromCharCode(65 + index))
  const visible = trial?.rows.slice(0, step) ?? []
  const remaining = visible.at(-1)?.balances.shared ?? trial?.start ?? initial ?? '0'
  const accepted = visible.filter(row => row.outcome === 'posted').length
  const rejected = visible.length - accepted
  const answer = accepted === 0 ? 'None' : accepted === 1 ? 'One' : 'More than one'
  const reset = () => { setTrial(undefined); setStep(0); setPrediction('') }
  const change = (update: () => void) => { update(); reset() }

  function run(event: FormEvent) {
    event.preventDefault()
    if (!valid) return
    const order = first === 'B' ? ['B', 'A', ...names.slice(2)] : names
    const starting = Object.fromEntries([['shared', initial], ...names.map(name => [name, '0'])])
    setTrial({ start: initial, rows: history(starting, order.map(name => ({
      transactionId: `request-${name}`, sender: 'shared', recipient: name, amount: value,
    }))), order, guess: prediction })
    setStep(0)
  }
  return <div className="experiment-grid">
    <form className="experiment-card" onSubmit={run}>
      <ExperimentHeading title="Set up the race">Choose the available balance and send competing requests for the same amount.</ExperimentHeading>
      <fieldset className="experiment-fields" disabled={running}>
        <div className="challenge-fields-grid">
          <label>Starting balance ($)<input inputMode="decimal" required value={start} onChange={e => change(() => setStart(e.target.value))} /></label>
          <label>Each payment ($)<input inputMode="decimal" required value={amount} onChange={e => change(() => setAmount(e.target.value))} /></label>
          <label>Competing requests<select value={size} onChange={e => change(() => setSize(Number(e.target.value)))}>
            {[2, 3, 4, 5, 6].map(n => <option key={n}>{n}</option>)}</select></label>
          <label>First in commit order<select value={first} onChange={e => change(() => setFirst(e.target.value))}><option>A</option><option>B</option></select></label>
        </div>
      </fieldset>
      <Prediction title="How many requests will succeed?" options={['None', 'One', 'More than one']} value={prediction} onChange={setPrediction} />
      <div className="experiment-actions"><button className="button primary" disabled={running || !valid}><Zap size={16} />
        {running ? 'Checking requests…' : trial ? 'Replay the race' : 'Run competing requests'}</button><Reset onClick={reset} /></div>
    </form>
    <section className="experiment-card race-stage">
      <ExperimentHeading title="Shared wallet">Requests arrive together. The browser shows one possible commit order.</ExperimentHeading>
      <div className="race-requests" role="group" aria-label="Competing requests">
        {names.map(name => {
          const result = trial ? visible[trial.order.indexOf(name)] : undefined
          return <div className={result ? `race-request ${result.outcome}` : 'race-request'} key={name}>
            <span>Request {name}</span><strong>{money(value ?? '0')}</strong>
            <small>{result ? outcomeText[result.outcome] : running ? 'Waiting' : 'Ready'}</small>
          </div>
        })}
      </div>
      <div className="race-connector" aria-hidden><ArrowDownRight size={24} /><ArrowRight size={20} /><ArrowDownRight size={24} /></div>
      <Wallets balances={{ 'shared-wallet': remaining }} highlight={visible.at(-1)?.outcome === 'posted' ? ['shared-wallet'] : undefined} />
      <Attempts rows={visible} messages={trial?.order.map(name => `Request ${name}`)} />
      {trial && !running && <div className="challenge-result" role="status">
        <strong>{accepted} accepted · {rejected} rejected</strong>
        <p>{trial.guess && (trial.guess === answer ? 'Your prediction matched. ' : 'The result differed from your prediction. ')}
          The wallet has {money(remaining)} left.</p>
      </div>}
    </section>
  </div>
}

const repeatWallets = { customer: '10000', merchant: '0' }
const repeatPayment = (amount: string): Payment => ({ transactionId: 'invoice-042', sender: 'customer', recipient: 'merchant', amount })

export function DuplicatePayment() {
  const [amount, setAmount] = useState('35')
  const [changed, setChanged] = useState('36')
  const [saved, setSaved] = useState<string>()
  const [prediction, setPrediction] = useState('')
  const [ledger, setLedger] = useState(() => makeLedger(repeatWallets))
  const [rows, setRows] = useState<{ result: Observation; label: string }[]>([])
  const last = rows.at(-1)?.result
  const amountMinor = decimalMinor(amount)
  const proposed = decimalMinor(changed)

  function send(value: string, name: string) {
    const { ledger: updated, observation } = submit(ledger, repeatPayment(value))
    setLedger(updated)
    setRows(current => [...current.slice(-11), { result: observation, label: name }])
    return observation
  }
  function firstPayment(event: FormEvent) {
    event.preventDefault()
    if (amountMinor === null) return
    if (send(amountMinor, 'Original request · response lost').outcome === 'posted') setSaved(amountMinor)
  }
  const reset = () => {
    setLedger(makeLedger(repeatWallets)); setRows([]); setSaved(undefined); setPrediction('')
  }
  return <div className="experiment-grid">
    <section className="experiment-card">
      <ExperimentHeading title="Lose the payment response">The ledger can post a payment before the client knows how it ended.</ExperimentHeading>
      <div className="challenge-key"><span>Idempotency key</span><code>invoice-042</code></div>
      <form className="challenge-form" onSubmit={firstPayment}>
        <label>Original amount ($)<input inputMode="decimal" required value={amount} disabled={saved !== undefined} onChange={e => setAmount(e.target.value)} /></label>
        <button className="button primary" disabled={saved !== undefined || amountMinor === null || BigInt(amountMinor) <= 0n}><Zap size={16} /> Send and drop the reply</button>
      </form>
      {saved !== undefined && <div className="challenge-form retry-form">
        <Prediction title="What will the exact retry do?" options={['Make another charge', 'Return the same receipt']} value={prediction} onChange={setPrediction} />
        <button className="button primary" onClick={() => send(saved, 'Exact retry')}>Retry the same payment</button>
        <label>Changed amount ($)<input inputMode="decimal" value={changed} onChange={e => setChanged(e.target.value)} /></label>
        <button className="button secondary" disabled={proposed === null || proposed === saved}
          onClick={() => { if (proposed !== null) send(proposed, 'Retry with changed amount') }}>Retry with changed amount</button>
      </div>}
      <div className="experiment-actions"><Reset onClick={reset} /></div>
    </section>
    <section className="experiment-card">
      <ExperimentHeading title="What the ledger recorded">The client response and the posted entry have separate lifecycles.</ExperimentHeading>
      <Wallets balances={ledger.balances} highlight={last?.outcome === 'posted' ? ['customer', 'merchant'] : undefined} />
      <Attempts rows={rows.map(row => row.result)} messages={rows.map(row => row.label)} />
      {last && <div className="challenge-result" role="status"><strong>{ledger.receipts.size} financial {ledger.receipts.size === 1 ? 'posting pair' : 'posting pairs'}</strong>
        <p>{last.outcome === 'retry' && prediction ? (prediction === 'Return the same receipt' ? 'Your prediction matched. ' : 'The retry reused the first receipt. ') : ''}
          {last.reason ? descriptions[last.reason] : last.outcome === 'retry' ? `Receipt #${last.receipt} returned again.` : 'The ledger posted the payment before the connection dropped.'}</p></div>}
    </section>
  </div>
}

const conservationWallets = { ava: '12000', ben: '6500', cam: '1500' }
type ObservedMovement = { before: bigint; result: Observation; amount: string; from: string; to: string }

export function Conservation() {
  const [ledger, setLedger] = useState(() => makeLedger(conservationWallets))
  const [from, setFrom] = useState('ava')
  const [to, setTo] = useState('ben')
  const [amount, setAmount] = useState('15')
  const [last, setLast] = useState<ObservedMovement>()
  const [badFormat, setBadFormat] = useState(false)
  const walletNames = Object.keys(conservationWallets)
  const current = total(ledger.balances)
  const unchanged = current === total(conservationWallets)
  const pairsBalance = !last || last.result.postings.reduce((sum, p) => sum + BigInt(p.amount) * (p.side === 'Debit' ? 1n : -1n), 0n) === 0n
  const results: [string, boolean][] = [
    ['Wallet total conserved', unchanged],
    ['Debits equal credits', pairsBalance],
    ['Every balance is nonnegative', Object.values(ledger.balances).every(value => BigInt(value) >= 0n)],
  ]
  function move(event: FormEvent) {
    event.preventDefault()
    const parsed = decimalMinor(amount)
    if (parsed === null) { setBadFormat(true); return }
    setBadFormat(false)
    const { ledger: updated, observation } = submit(ledger, {
      transactionId: `transfer-${ledger.receipts.size + 1}`, sender: from, recipient: to, amount: parsed,
    })
    setLast({ before: current, result: observation, amount: parsed, from, to })
    setLedger(updated)
  }
  const reset = () => {
    setLedger(makeLedger(conservationWallets)); setLast(undefined); setBadFormat(false)
    setFrom('ava'); setTo('ben'); setAmount('15')
  }
  return <div className="experiment-grid">
    <form className="experiment-card challenge-form" onSubmit={move}>
      <ExperimentHeading title="Move money">Choose an amount and two wallets. Try a larger amount than the sender holds to see a rejection.</ExperimentHeading>
      <div className="challenge-fields-grid">
        <label>From wallet<select value={from} onChange={e => setFrom(e.target.value)}>{walletNames.map(wallet =>
          <option value={wallet} key={wallet}>{label(wallet)}</option>)}</select></label>
        <label>To wallet<select value={to} onChange={e => setTo(e.target.value)}>{walletNames.map(wallet =>
          <option value={wallet} key={wallet}>{label(wallet)}</option>)}</select></label>
      </div>
      <label>Transfer amount ($)<input inputMode="decimal" required value={amount} onChange={e => setAmount(e.target.value)} /></label>
      <div className="experiment-actions"><button className="button primary"><ArrowLeftRight size={16} /> Attempt transfer</button><Reset onClick={reset} /></div>
      {badFormat && <p className="challenge-error" role="alert">Enter a dollar amount with up to two decimal places.</p>}
      <Wallets balances={ledger.balances} highlight={last?.result.outcome === 'posted' ? [last.from, last.to] : undefined} />
    </form>
    <section className="experiment-card">
      <ExperimentHeading title="Verify the accounting">Total funds before and after the most recent attempt.</ExperimentHeading>
      <div className="challenge-equation" role="group" aria-label="Total funds before and after"><div><span>Before</span><strong>{money(last?.before ?? current)}</strong></div>
        <b aria-hidden>{last?.before === undefined || last.before === current ? '=' : '≠'}</b><div><span>After</span><strong>{money(current)}</strong></div></div>
      {last?.result.postings.length ? <div className="challenge-postings" role="group" aria-label="Paired postings">
        {last.result.postings.map(p => <div key={p.side}><span>{p.side} · {label(p.wallet)}</span>
          <strong>{p.side === 'Debit' ? '+' : '−'}{money(p.amount)}</strong></div>)}
      </div> : <p className="experiment-help">{last ? 'This attempt produced no postings.' : 'Submit a transfer to see the two posting legs.'}</p>}
      <ul className="challenge-checks">{results.map(([title, passed]) => <li key={title}>
        {passed ? <Check size={17} /> : <CircleAlert size={17} />}<span>{title}</span><strong>{passed ? 'Pass' : 'Fail'}</strong>
      </li>)}</ul>
      {last && <div className={`challenge-result ${last.result.outcome}`} role="status">
        <strong>{last.result.outcome === 'posted' ? 'Transfer accepted' : 'Transfer rejected'}</strong>
        <p>{last.result.reason ? descriptions[last.result.reason] : `${money(last.amount)} moved from ${label(last.from)} to ${label(last.to)}.`}</p>
      </div>}
    </section>
  </div>
}

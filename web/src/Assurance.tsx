import { useState } from 'react'
import { CircleCheck, CircleX, Download, Fingerprint, ShieldCheck } from 'lucide-react'
import { browserDemo, request, type Assurance as AssuranceData, type TamperResult } from './api'
import { errorText, integer } from './format'
import { useRemote } from './state'
import { Heading, Loading, Notice } from './ui'

export function saveJSON(name: string, value: unknown) {
  const url = URL.createObjectURL(new Blob([JSON.stringify(value, null, 2)], { type: 'application/json' }))
  const a = document.createElement('a')
  a.href = url
  a.download = name
  a.click()
  setTimeout(() => URL.revokeObjectURL(url), 1000)
}

export function Assurance({ revision }: { revision: number }) {
  const [again, setAgain] = useState(0)
  const report = useRemote<AssuranceData>('/assurance', revision + again)
  return <>
    <Heading title="Ledger verification" description="Inspect the accounting checks and test a copy of a synthetic journal."
      action={<button className="button primary" onClick={() => setAgain(x => x + 1)}><ShieldCheck size={17} /> Run checks</button>} />
    <Notice error={report.error} />
    {report.data ? <>
      <section className="panel assurance-banner">
        <Fingerprint size={32} className="accent" />
        <div><h2>Checkpoint #{integer(report.data.sequenceChecked)}</h2><p className="mono">{report.data.digestChecked}</p></div>
        <a className="button secondary" href="#journal">Inspect journal</a>
      </section>
      <section className="panel assurance-checks" aria-label="Accounting and journal checks">
        {report.data.checks.map(check => <div key={check.checkName}>
          {check.passed ? <CircleCheck className="check-good" size={19} /> : <CircleX className="check-bad" size={19} />}
          <div><h3>{check.checkName}</h3><p>{check.evidence}</p></div><span>{check.passed ? 'Passed' : 'Failed'}</span>
        </div>)}
      </section>
    </> : !report.error && <Loading />}
    <TamperPanel />
    {!browserDemo && <CertificateExport />}
  </>
}

export function TamperPanel() {
  const [operation, setOperation] = useState('modify')
  const [result, setResult] = useState<TamperResult>()
  const [issue, setIssue] = useState('')
  const [waiting, setWaiting] = useState(false)
  async function testCopy() {
    setWaiting(true); setIssue(''); setResult(undefined)
    try { setResult(await request<TamperResult>(`/assurance/tamper/${operation}`)) }
    catch (err) { setIssue(errorText(err)) }
    finally { setWaiting(false) }
  }
  return <section className="panel tamper-panel">
    <div className="panel-head table-head"><div><h2>Tampering experiment</h2><p>Alter an isolated synthetic copy. Compare it with the retained checkpoint.</p></div></div>
    <div className="tamper-options">
      <label>Journal operation<select value={operation} onChange={e => { setOperation(e.target.value); setResult(undefined) }}>
        <option value="modify">Modify the first payload</option><option value="remove">Remove the first record</option>
        <option value="duplicate">Duplicate the first record</option><option value="reorder">Exchange the first two records</option>
        <option value="clean">Verify the original copy</option>
      </select></label>
      <button className="button primary" onClick={() => void testCopy()} disabled={waiting}>Verify copy</button>
    </div>
    <Notice error={issue} />
    {result && <div className={`tamper-result ${result.chainAccepted ? 'accepted' : 'detected'}`} role="status">
      <strong>{result.chainAccepted ? 'Chain accepted' : 'Alteration detected'}</strong>
      <p>{result.explanation}</p><p>{integer(result.originalRows)} original records · {integer(result.alteredRows)} in copy</p>
    </div>}
  </section>
}

function CertificateExport() {
  const [issue, setIssue] = useState('')
  const [busy, setBusy] = useState(false)
  async function download() {
    setBusy(true); setIssue('')
    try { saveJSON('ledgerforge-certificate.json', await request<unknown>('/assurance/certificate')) }
    catch (err) { setIssue(errorText(err)) }
    finally { setBusy(false) }
  }
  return <section className="panel"><div className="panel-head table-head"><div><h2>Signed export</h2>
    <p>Export the verified journal and its Ed25519 checkpoint. Verify using a public key obtained separately.</p>
  </div><button className="button secondary" onClick={() => void download()} disabled={busy}><Download size={17} /> Export certificate</button></div><Notice error={issue} /></section>
}

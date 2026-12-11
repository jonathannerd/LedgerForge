import { useState } from 'react'
import { GitFork } from 'lucide-react'
import type { FlowStep, Investigation, Transaction } from './api'
import { label, money, percent, timestamp } from './format'
import { useRemote } from './state'
import { Empty, Loading, Notice, Route } from './ui'

export function FlowInvestigation({ transaction }: { transaction: Transaction }) {
  const [open, setOpen] = useState(false)
  const result = useRemote<Investigation>(open ? `/investigations/${encodeURIComponent(transaction.paymentId)}` : null)
  const evidence = result.data
  return <section className="flow-investigation">
    <button className="button secondary" aria-expanded={open} onClick={() => setOpen(!open)}><GitFork size={17} />{open ? 'Hide fund-flow evidence' : 'Trace related payments'}</button>
    {open && <Notice error={result.error} />}
    {open && !evidence && !result.error && <Loading />}

    {open && evidence && <FlowEvidence evidence={evidence} />}
  </section>
}

export function FlowEvidence({ evidence }: { evidence: Investigation }) {
  return <>
      <div className="flow-context"><span>Transfers in ±24h <strong>{evidence.observedTransfers}</strong></span>
        <span>Prior counterparties <strong>{evidence.counterpartyCount}</strong></span>
        <span>Concentration (HHI) <strong>{percent(evidence.concentration)}</strong></span></div>
      {evidence.relatedCluster.length > 0 && <p>Directed cluster · {evidence.relatedCluster.map(label).join(', ')}</p>}
      <PathGroup title="Incoming routes before this payment" paths={evidence.incomingPaths} />
      <PathGroup title="Outgoing routes after this payment" paths={evidence.outgoingPaths} />
      <p className="muted">Paths show time-ordered relationships between wallets. Funds in a wallet are fungible.</p>
  </>
}

function PathGroup({ title, paths }: { title: string; paths: FlowStep[][] }) {
  return <div><h3>{title}</h3>{paths.length ? paths.map((path, index) => <ol key={index} className="trace-path">
    {path.map(step => <li key={step.flowPayment}><Route from={step.flowFrom} to={step.flowTo} />
      <small>{money(step.flowAmount)} · {timestamp(step.flowAt)} · {step.flowPayment}</small></li>)}
  </ol>) : <Empty text="No matching path in the window." />}</div>
}

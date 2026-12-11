import { useState } from 'react'
import { ArrowRight, Compass } from 'lucide-react'
import { Dialog } from '../ui'

const notes: Record<string, [string, string, string]> = {
  overview: ['Start with the money', 'Change the chart period to see how recorded payments shaped wallet balances.', 'conservation'],
  transactions: ['Read a payment receipt', 'Search a payment or account and open a row to inspect the amount, route, and risk factors.', 'duplicate'],
  accounts: ['Compare available balances', 'Browse customer wallets and the treasury that supplied the synthetic funds.', 'conservation'],
  network: ['Trace a route', 'Select a wallet or arrow to isolate the transfers connecting those accounts.', 'follow'],
  fraud: ['Investigate a flag', 'Open a flagged payment to see its individual signals, then trace related transfers.', 'follow'],
  journal: ['Reconstruct a balance', 'Choose a journal sequence to see the postings and wallet balances at that point in time.', 'rewrite'],
  assurance: ['Check the evidence', 'Inspect accounting checks, then alter a synthetic journal copy and verify it again.', 'rewrite'],
  lab: ['Compare recorded workloads', 'Select a scenario, play it at your pace, and compare posted payments with rejected commands.', 'stress'],
}

const steps = [
  { title: 'Read the flow of funds', text: 'The overview shows the total held by customer wallets. Open a recent payment to see who paid whom and when.', link: 'overview', linkText: 'Open overview' },
  { title: 'Investigate a risk signal', text: 'A risk score is a reason to inspect a payment. The investigation view shows the contributing factors and related routes.', link: 'fraud', linkText: 'Open fraud investigation' },
  { title: 'Rebuild the ledger at a point in time', text: 'The journal shows the events that built current balances. Pick a checkpoint to reconstruct the earlier state.', link: 'journal', linkText: 'Open the journal' },
]

export function DashboardHelp({ page }: { page: string }) {
  const [step, setStep] = useState<number>()
  const note = notes[page]
  const tour = step === undefined ? undefined : steps[step]
  if (!note) return null
  return <>
    <section className="dashboard-help" aria-label="Workspace guide">
      <Compass size={19} aria-hidden /><div><strong>{note[0]}</strong><p>{note[1]}</p></div>
      <a className="text-link" href={`#challenge/${note[2]}`}>Try the challenge <ArrowRight size={15} /></a>
      {page === 'overview' && <button className="button secondary compact" onClick={() => setStep(0)}>Quick tour</button>}
    </section>
    {tour && <Dialog title={`Dashboard tour · ${(step ?? 0) + 1} / ${steps.length}`} onClose={() => setStep(undefined)}>
      <div className="detail-body"><h3>{tour.title}</h3><p>{tour.text}</p>
        <a className="text-link" href={`#${tour.link}`} onClick={() => setStep(undefined)}>{tour.linkText} <ArrowRight size={15} /></a>
        <div className="form-actions"><button className="button secondary" onClick={() => setStep(undefined)}>Skip tour</button>
          {step !== undefined && step < steps.length - 1 && <button className="button primary" onClick={() => setStep(step + 1)}>Next</button>}</div>
      </div>
    </Dialog>}
  </>
}

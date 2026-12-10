import { useEffect, useRef, type ReactNode } from 'react'
import { Activity, ArrowRight, ArrowUpRight, CircleAlert, X } from 'lucide-react'
import type { Account, Transaction } from './api'
import { label, money, timestamp } from './format'

export function Heading({ title, description, action }: { title: string; description: string; action?: ReactNode }) {
  return <header className="page-heading">
    <div><h1>{title}</h1><p>{description}</p></div>
    {action && <div className="heading-actions">{action}</div>}
  </header>
}

export function Empty({ text }: { text: string }) {
  return <p className="empty"><Activity size={17} aria-hidden />{text}</p>
}

export function Notice({ error }: { error: string }) {
  return error ? <div className="notice" role="alert"><CircleAlert size={18} />{error}</div> : null
}

export function Loading() {
  return <div className="loading" role="status"><span /> Loading ledger data</div>
}

export function Badge({ level }: { level: string }) {
  const tone = ({ low: 'neutral', review: 'warn', high: 'danger', pending: 'warn', rejected: 'danger',
    paid: 'good', verified: 'good', running: 'violet', complete: 'good', failed: 'danger' } as Record<string, string>)[level.toLowerCase()] ?? 'neutral'
  return <span className={`pill ${tone}`}><span />{label(level.toLowerCase())}</span>
}

export function AccountIcon({ name }: { name: string }) {
  const palette = ['lilac', 'sage', 'sand', 'blue', 'rose']
  const tone = palette[[...name].reduce((total, letter) => total + letter.charCodeAt(0), 0) % palette.length]
  return <span className={`account-icon ${tone}`} aria-hidden>{name.slice(0, 2).toUpperCase()}</span>
}

export function TransactionsTable({ rows, onSelect }: { rows: Transaction[]; onSelect: (tx: Transaction) => void }) {
  if (!rows.length) return <Empty text="No payments match this view." />
  return <div className="table-scroll"><table>
    <thead><tr><th>Payment</th><th>Recipient</th><th>Posted</th><th className="align-right">Amount</th><th>Risk</th><th><span className="sr-only">Details</span></th></tr></thead>
    <tbody>{rows.map(t => <tr key={t.paymentId}>
      <td><div className="identity"><AccountIcon name={t.fromAccount} /><div><button className="table-link" onClick={() => onSelect(t)}>{label(t.fromAccount)}</button><small>{t.paymentId}</small></div></div></td>
      <td>{label(t.toAccount)}</td><td className="muted nowrap">{timestamp(t.occurredAt)}</td>
      <td className="align-right amount nowrap">{money(t.amountMinor)}</td><td><Badge level={t.level} /></td>
      <td className="align-right"><button className="icon-button table-arrow" onClick={() => onSelect(t)} aria-label={`Inspect ${t.paymentId}`}><ArrowUpRight size={17} /></button></td>
    </tr>)}</tbody>
  </table></div>
}

export function AccountRows({ rows }: { rows: Account[] }) {
  if (!rows.length) return <Empty text="No accounts in this view." />
  return <div className="account-rows">{rows.map(a => <div key={a.account} className="account-row">
    <div className="identity"><AccountIcon name={a.account} /><span>{label(a.account)}<small>{a.account}</small></span></div>
    <strong>{money(a.balanceMinor)}</strong>
  </div>)}</div>
}

export function Route({ from, to }: { from: string; to: string }) {
  return <span className="route"><span>{label(from)}</span><ArrowRight size={13} aria-hidden /><span>{label(to)}</span></span>
}

export function Dialog({ title, onClose, children }: { title: string; onClose: () => void; children: ReactNode }) {
  const element = useRef<HTMLDialogElement>(null)
  useEffect(() => {
    const dialog = element.current
    if (!dialog) return
    dialog.showModal()
    return () => dialog.close()
  }, [])
  return <dialog className="dialog" aria-labelledby="dialog-title" ref={element}
    onCancel={event => { event.preventDefault(); onClose() }}>
    <div className="dialog-header"><h2 id="dialog-title">{title}</h2><button className="icon-button" aria-label="Close dialog" onClick={onClose}><X size={21} /></button></div>
    {children}
  </dialog>
}

import { useState, type FormEvent } from 'react'
import { Plus } from 'lucide-react'
import { browserDemo, post, type Account } from './api'
import { errorText } from './format'
import { useRemote } from './state'
import { AccountRows, Dialog, Heading, Loading, Notice } from './ui'

export function Accounts({ revision, refresh }: { revision: number; refresh: () => void }) {
  const { data, error } = useRemote<Account[]>('/accounts', revision)
  const [open, setOpen] = useState(false)
  const [name, setName] = useState('')
  const [issue, setIssue] = useState('')
  const [working, setWorking] = useState(false)

  async function create(event: FormEvent) {
    event.preventDefault()
    setIssue('')
    setWorking(true)
    try {
      await post<Account>('/accounts', { name })
      setOpen(false)
      refresh()
    } catch (problem) { setIssue(errorText(problem)) }
    finally { setWorking(false) }
  }

  return <>
    <Heading title="Accounts" description="Manage the wallets in your synthetic ledger."
      action={!browserDemo && <button className="button primary" onClick={() => { setOpen(true); setName(''); setIssue('') }}><Plus size={17} /> Open account</button>} />
    <Notice error={error} />
    {data ? <>
      <section className="panel"><div className="panel-head table-head"><div><h2>Customer wallets</h2><p>Current balances in USD.</p></div></div>
        <AccountRows rows={data.filter(a => a.account !== 'treasury')} />
      </section>
      <section className="panel"><div className="panel-head table-head"><div><h2>Funding treasury</h2><p>Source of synthetic funds for the workspace.</p></div></div>
        <AccountRows rows={data.filter(a => a.account === 'treasury')} />
      </section>
    </> : !error && <Loading />}
    {open && <Dialog title="Open an account" onClose={() => setOpen(false)}>
      <form className="form" onSubmit={create}>
        <Notice error={issue} />
        <label>Account ID<input required value={name} maxLength={64} placeholder="e.g. studio-reserve" onChange={e => setName(e.target.value)} /></label>
        <p className="muted">Use letters, numbers, hyphens, or underscores. New accounts begin at $0.00.</p>
        <div className="form-actions"><button className="button secondary" type="button" onClick={() => setOpen(false)}>Cancel</button>
          <button className="button primary" disabled={working}>{working ? 'Opening…' : 'Create account'}</button></div>
      </form>
    </Dialog>}
  </>
}

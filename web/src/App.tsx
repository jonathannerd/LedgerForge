import { useEffect, useRef, useState } from 'react'
import { Activity, ArrowLeftRight, BookOpen, FlaskConical, GitFork, Layers3, LayoutDashboard, Menu, Moon, ScanLine, ShieldCheck, Sun, WalletCards, X } from 'lucide-react'
import { browserDemo, type Transaction } from './api'
import { Assurance } from './Assurance'
import { DemoLab } from './DemoLab'
import { Accounts } from './Accounts'
import { Fraud } from './Fraud'
import { Journal } from './Journal'
import { Lab } from './Lab'
import { Network } from './Network'
import { Overview } from './Overview'
import { PaymentDetails, PaymentForm, Payments } from './Payments'
import { useStream } from './state'
import { Exhibition } from './challenge/Exhibition'
import { challenges, type ChallengeId } from './challenge/data'
import { DashboardHelp } from './challenge/DashboardHelp'

const pages = [
  { id: 'overview', title: 'Overview', icon: LayoutDashboard },
  { id: 'transactions', title: 'Transactions', icon: ArrowLeftRight },
  { id: 'accounts', title: 'Accounts', icon: WalletCards },
  { id: 'network', title: 'Network', icon: GitFork },
  { id: 'fraud', title: 'Fraud investigation', icon: ScanLine },
  { id: 'journal', title: 'Event journal', icon: BookOpen },
  { id: 'assurance', title: 'Ledger verification', icon: ShieldCheck },
  { id: 'lab', title: 'Simulation lab', icon: FlaskConical },
] as const

type PageId = typeof pages[number]['id']
type AppRoute = PageId | 'welcome' | `challenge/${ChallengeId}`

function currentPage(): AppRoute {
  const hash = window.location.hash.slice(1)
  const workspace = pages.find(p => p.id === hash)
  if (workspace) return workspace.id
  if (!browserDemo) return 'overview'
  const challenge = challenges.find(item => hash === `challenge/${item.id}`)
  return challenge ? `challenge/${challenge.id}` : 'welcome'
}

export function App() {
  const [page, setPage] = useState(currentPage)
  const [theme, setTheme] = useState(() => localStorage.getItem('ledgerforge-theme') ?? 'light')
  const [menu, setMenu] = useState(false)
  const menuToggle = useRef<HTMLButtonElement>(null)
  const [form, setForm] = useState(false)
  const [picked, setPicked] = useState<Transaction | null>(null)
  const [revision, setRevision] = useState(0)
  const [toast, setToast] = useState('')
  const { connection, sequence } = useStream()
  const totalRevision = revision + sequence
  const selected = pages.find(item => item.id === page)
  const challenge = challenges.find(item => page === `challenge/${item.id}`)
  const title = selected?.title ?? challenge?.title ?? 'Challenge the Ledger'
  const toggleTheme = () => setTheme(theme === 'dark' ? 'light' : 'dark')
  const refresh = () => setRevision(value => value + 1)
  useEffect(() => {
    const navigate = () => {
      setPage(currentPage())
      setMenu(false)
      setPicked(null)
      setForm(false)
      window.requestAnimationFrame(() => {
        window.scrollTo(0, 0)
        document.getElementById('main-content')?.focus({ preventScroll: true })
      })
    }
    window.addEventListener('hashchange', navigate)
    return () => window.removeEventListener('hashchange', navigate)
  }, [])
  useEffect(() => {
    if (!menu) return
    document.querySelector<HTMLElement>('.sidebar [aria-current="page"]')?.focus()
    const closeOnEscape = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        setMenu(false)
        menuToggle.current?.focus()
      }
    }
    window.addEventListener('keydown', closeOnEscape)
    return () => window.removeEventListener('keydown', closeOnEscape)
  }, [menu])
  useEffect(() => {
    document.documentElement.dataset.theme = theme
    localStorage.setItem('ledgerforge-theme', theme)
  }, [theme])
  useEffect(() => {
    document.title = `${title} · LedgerForge`
  }, [title])
  useEffect(() => {
    if (!toast) return
    const id = window.setTimeout(() => setToast(''), 4000)
    return () => window.clearTimeout(id)
  }, [toast])
  const navigate = (group: typeof pages[number][]) => group.map(({ id, title, icon: Icon }) =>
    <a key={id} href={`#${id}`} onClick={() => setMenu(false)} aria-current={id === page ? 'page' : undefined}
      className={`nav-link ${id === page ? 'active' : ''}`}><Icon size={18} aria-hidden /><span>{title}</span></a>)

  if (!selected) return <Exhibition active={challenge?.id} theme={theme} toggleTheme={toggleTheme} />

  return <div className="app">
    <a className="skip" href="#main-content" onClick={event => { event.preventDefault(); document.getElementById('main-content')?.focus() }}>Skip to content</a>
    {menu && <button className="menu-backdrop" onClick={() => { setMenu(false); menuToggle.current?.focus() }} aria-label="Close navigation" />}
    <aside className={`sidebar ${menu ? 'menu-open' : ''}`} id="navigation-sidebar">
      <a className="brand" href={browserDemo ? "#welcome" : "#overview"}><span className="brand-mark"><Layers3 size={22} strokeWidth={2.2} /></span><span>LedgerForge<small>Financial intelligence</small></span></a>
      <nav aria-label="Workspace navigation">
        <div className="nav-group"><p>Workspace</p>{navigate(pages.slice(0, 4))}</div>
        <div className="nav-group"><p>Intelligence</p>{navigate(pages.slice(4))}</div>
      </nav>
      <div className="sidebar-end">
        {browserDemo && <a className="nav-link" href="#welcome"><FlaskConical size={18} />Challenge the Ledger</a>}
        <button className="nav-link theme-switch" onClick={toggleTheme}>
          {theme === 'dark' ? <Sun size={18} /> : <Moon size={18} />}<span>{theme === 'dark' ? 'Light mode' : 'Dark mode'}</span>
        </button>
        <div className="sandbox-label"><span className="sandbox-icon"><FlaskConical size={17} /></span><span>Sandbox<small>Synthetic funds</small></span></div>
      </div>
    </aside>
    <div className="shell">
      <div className="topbar">
        <div className="breadcrumb">
          <button className="icon-button menu-toggle" ref={menuToggle} onClick={() => setMenu(!menu)} aria-controls="navigation-sidebar" aria-expanded={menu} aria-label="Toggle navigation">{menu ? <X size={21} /> : <Menu size={21} />}</button>
          <span>Workspace</span><span className="slash">/</span><strong>{selected.title}</strong>
        </div>
        <div className={`connection ${connection}`} role="status"><span /><Activity size={15} aria-hidden />
          {browserDemo ? 'Public demo · Haskell fixtures' : connection === 'live' ? 'Live connection' : connection === 'connecting' ? 'Connecting' : 'Reconnecting'}</div>
      </div>
      <main id="main-content" className="content" tabIndex={-1}>
        {browserDemo && <DashboardHelp key={page} page={page} />}
        {page === 'overview' && <Overview revision={totalRevision} showPayment={setPicked} newPayment={browserDemo ? undefined : () => setForm(true)} />}
        {page === 'accounts' && <Accounts revision={totalRevision} refresh={refresh} />}
        {page === 'transactions' && <Payments revision={totalRevision} select={setPicked} newPayment={browserDemo ? undefined : () => setForm(true)} />}
        {page === 'network' && <Network revision={totalRevision} />}
        {page === 'fraud' && <Fraud revision={totalRevision} select={setPicked} />}
        {page === 'journal' && <Journal revision={totalRevision} />}
        {page === 'assurance' && <Assurance revision={totalRevision} />}
        {page === 'lab' && (browserDemo ? <DemoLab select={setPicked} /> : <Lab select={setPicked} />)}
      </main>
    </div>
    {form && <PaymentForm revision={totalRevision} close={() => setForm(false)} saved={receipt => {
      setForm(false)
      refresh()
      if (receipt) setPicked(receipt)
      else setToast('Payment scheduled')
    }} />}
    {picked && <PaymentDetails key={picked.paymentId} tx={picked} close={() => setPicked(null)} allowReverse={!browserDemo && page !== 'lab'} nativeTrace={page !== 'lab'} update={receipt => {
      refresh()
      setPicked(receipt)
    }} />}
    {toast && <div className="toast" role="status">{toast}</div>}
  </div>
}

import { ArrowDown, ArrowLeft, ArrowRight, ArrowUpRight, Code2, Layers3, Moon, Sun, Wallet } from 'lucide-react'
import { challenges, type Challenge, type ChallengeId } from './data'
import { BalanceRace, Conservation, DuplicatePayment } from './MoneyChallenges'
import { FollowMoney, RewriteHistory, StressTest } from './RecordedChallenges'
import './exhibition.css'

const experiments = {
  'double-spend': BalanceRace,
  duplicate: DuplicatePayment,
  conservation: Conservation,
  follow: FollowMoney,
  rewrite: RewriteHistory,
  stress: StressTest,
}

const order = (index: number) => String(index + 1).padStart(2, '0')

export function Exhibition({ active, theme, toggleTheme }: { active?: ChallengeId; theme: string; toggleTheme: () => void }) {
  const index = challenges.findIndex(challenge => challenge.id === active)
  const challenge = challenges[index]
  return <div className="exhibit-shell">
    <a className="skip" href="#main-content" onClick={event => {
      event.preventDefault(); document.getElementById('main-content')?.focus()
    }}>Skip to content</a>
    <header className="exhibit-top">
      <div className="exhibit-wrap exhibit-top-inner">
        <a href="#welcome" className="exhibit-brand"><span className="brand-mark"><Layers3 size={21} /></span>LedgerForge</a>
        <div className="exhibit-top-actions">
          <button className="icon-button" onClick={toggleTheme} aria-label={theme === 'dark' ? 'Switch to light mode' : 'Switch to dark mode'}>
            {theme === 'dark' ? <Sun size={20} /> : <Moon size={20} />}
          </button>
          <a href="#overview" className="button secondary exhibit-header-link">Dashboard <ArrowUpRight size={16} /></a>
        </div>
      </div>
    </header>
    <main id="main-content" tabIndex={-1} className="exhibit-wrap exhibit-main">
      {challenge ? <ChallengeScreen challenge={challenge} index={index} /> : <Landing />}
    </main>
    <footer className="exhibit-wrap exhibit-footer"><span>Synthetic funds · Haskell, React, and PostgreSQL</span>
      <a href="https://github.com/jonathannerd/LedgerForge">View the source <ArrowUpRight size={15} /></a>
    </footer>
  </div>
}

function Landing() {
  return <>
    <section className="exhibit-hero">
      <div className="exhibit-statement">
        <p className="exhibit-kicker"><span /> Challenge the Ledger</p>
        <h1>Think you can<br /><em>break the ledger?</em></h1>
        <p className="exhibit-lead">Challenge a Haskell-powered payment system. Race two withdrawals, retry a lost payment, and rewrite a piece of financial history. See what happens to the money.</p>
        <div className="exhibit-hero-actions">
          <a className="button primary" href="#challenge/double-spend">Challenge the Ledger <ArrowRight size={18} /></a>
          <a className="button secondary" href="#overview">Explore the Dashboard <ArrowUpRight size={17} /></a>
        </div>
        <p className="exhibit-footnote">Browser experiments checked against Haskell. No setup required.</p>
      </div>
      <figure className="hero-ledger" aria-label="Opening experiment: two eighty-dollar payments compete for one hundred dollars">
        <div className="hero-ledger-top"><span><Wallet size={17} /> One wallet</span><span>Opening experiment</span></div>
        <div className="hero-wallet"><span>Available balance</span><strong>$100<span>.00</span></strong></div>
        <div className="hero-wire" aria-hidden><i /><i /><i /></div>
        <div className="hero-requests">
          <div><span>Payment A</span><strong>$80.00</strong></div><div><span>Payment B</span><strong>$80.00</strong></div>
        </div>
        <figcaption><span>Both requests arrive together.</span> Which payments go through?</figcaption>
      </figure>
    </section>
    <section className="exhibit-library" aria-labelledby="challenge-library">
      <div className="exhibit-library-header"><div><p className="exhibit-kicker">The experiments</p>
        <h2 id="challenge-library">Six ways to test a ledger</h2></div>
        <p>Start with the first challenge or jump to the question that interests you.</p></div>
      <div className="exhibit-cards">{challenges.map((challenge, index) => {
        const Icon = challenge.icon
        return <a href={`#challenge/${challenge.id}`} key={challenge.id} className={`exhibit-card ${challenge.tone}`}>
          <div className="exhibit-card-top"><span className="exhibit-icon"><Icon size={20} /></span><span>{order(index)}</span></div>
          <h3>{challenge.title}</h3><p>{challenge.question}</p><ArrowRight size={18} aria-hidden />
        </a>
      })}</div>
    </section>
  </>
}

function ChallengeScreen({ challenge, index }: { challenge: Challenge; index: number }) {
  const Experiment = experiments[challenge.id]
  const Icon = challenge.icon
  const previous = challenges[index - 1]
  const next = challenges[index + 1]
  return <>
    <div className="experiment-navigation"><a className="text-link" href="#welcome"><ArrowLeft size={17} /> All challenges</a>
      <nav aria-label="Challenge steps">{challenges.map((item, n) =>
        <a key={item.id} href={`#challenge/${item.id}`} aria-label={`Challenge ${n + 1}: ${item.title}`}
          title={item.title} aria-current={item.id === challenge.id ? 'step' : undefined}>{n + 1}</a>)}</nav></div>
    <header className={`experiment-title ${challenge.tone}`}>
      <span className="exhibit-icon"><Icon size={23} /></span>
      <div><p className="exhibit-kicker">Challenge {order(index)} / 06</p><h1>{challenge.title}</h1><p>{challenge.intro}</p></div>
    </header>
    <div className="experiment-mode"><span /><p>{challenge.mode}</p></div>
    <Experiment key={challenge.id} />
    <section className="experiment-explanation">
      <div className="exhibit-icon"><Code2 size={21} /></div>
      <div><h2>What happens under the hood?</h2><p>{challenge.why}</p>
        <details><summary>Technical details and Haskell code <ArrowDown size={15} /></summary>
          <p>{challenge.technical}</p>
          <pre tabIndex={0}><code>{challenge.code}</code></pre>
          <a className="text-link" href={challenge.file}>Read the implementation <ArrowUpRight size={15} /></a>
        </details></div>
    </section>
    <div className="experiment-bottom">{previous
      ? <a className="text-link" href={`#challenge/${previous.id}`}><ArrowLeft size={17} />{previous.title}</a>
      : <a className="text-link" href="#welcome"><ArrowLeft size={17} />All challenges</a>}
      <a className="text-link" href={`#${challenge.dashboard}`}>{challenge.destination} <ArrowUpRight size={15} /></a>
      {next ? <a className="button primary" href={`#challenge/${next.id}`}>Next challenge <ArrowRight size={17} /></a>
        : <a className="button primary" href="#overview">Explore the Dashboard <ArrowUpRight size={17} /></a>}</div>
  </>
}

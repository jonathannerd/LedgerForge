import { useId, useState } from 'react'
import type { Attempt, Edge, Graph } from './api'
import { integer, label, money } from './format'
import { useRemote } from './state'
import { AccountIcon, Badge, Empty, Heading, Loading, Notice, Route } from './ui'

const dimensions = { w: 770, h: 440 }

export function NetworkGraph({ graph, pulse, showRisk = true }: { graph: Graph; pulse?: Attempt; showRisk?: boolean }) {
  const marker = useId()
  const [active, setActive] = useState('')
  const [selected, setSelected] = useState<string | null>(null)
  const [highOnly, setHighOnly] = useState(false)
  const visible = graph.edges.filter(e => (!active || active === e.source || active === e.target) && (!showRisk || !highOnly || e.maximumRisk >= 60))
  const key = (e: Edge) => `${e.source}/${e.target}`
  const prominent = new Set<string>(active ? [active] : [])
  for (const edge of visible) {
    const missing = Number(!prominent.has(edge.source)) + Number(!prominent.has(edge.target))
    if (prominent.size + missing > 16) continue
    prominent.add(edge.source)
    prominent.add(edge.target)
  }
  for (const node of graph.nodes) if (prominent.size < Math.min(8, graph.nodes.length)) prominent.add(node.account)
  const nodes = graph.nodes.filter(node => prominent.has(node.account))
  const max = visible.reduce((largest, edge) => Math.max(largest, Number(edge.volumeMinor)), 1)
  const layout = new Map(nodes.map((node, i) => {
    const angle = 2 * Math.PI * i / nodes.length - Math.PI / 2
    return [node.account, { x: dimensions.w / 2 + Math.min(263, 105 + nodes.length * 15) * Math.cos(angle),
      y: dimensions.h / 2 + 151 * Math.sin(angle) }]
  }))
  const chosen = graph.nodes.find(node => node.account === active)
  const path = (edge: Edge) => {
    const a = layout.get(edge.source)
    const b = layout.get(edge.target)
    if (!a || !b) return null
    const distance = Math.hypot(b.x - a.x, b.y - a.y)
    const ux = (b.x - a.x) / distance, uy = (b.y - a.y) / distance
    const curve = 16 + distance * .035
    return `M${a.x + ux * 27},${a.y + uy * 27} Q${(a.x + b.x) / 2 - uy * curve},${(a.y + b.y) / 2 + ux * curve} ${b.x - ux * 32},${b.y - uy * 32}`
  }
  return <section className="panel graph-panel">
    <div className="panel-head table-head"><div><h2>Payment flows</h2>
      <p>{integer(graph.nodes.length)} accounts · {integer(graph.edges.length)} directed routes</p></div>
      <div className="graph-filters"><select aria-label="Focus account" value={active} onChange={e => { setActive(e.target.value); setSelected(null) }}>
        <option value="">All accounts</option>{graph.nodes.map(a => <option key={a.account} value={a.account}>{label(a.account)}</option>)}
      </select>
      {showRisk && <label className="checkbox"><input type="checkbox" checked={highOnly} onChange={e => { setHighOnly(e.target.checked); setSelected(null) }} /> High risk only</label>}</div>
    </div>
    <div className="graph-content">
      <div className="graph-canvas"><svg viewBox={`0 0 ${dimensions.w} ${dimensions.h}`} aria-hidden>
        <defs>
          <marker id={`${marker}-base`} viewBox="0 0 9 8" refX="8" refY="4" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
            <path d="M0,0 L9,4 L0,8 Z" fill="var(--graph-edge)" />
          </marker>
          <marker id={`${marker}-risk`} viewBox="0 0 9 8" refX="8" refY="4" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
            <path d="M0,0 L9,4 L0,8 Z" fill="var(--danger-text)" />
          </marker>
        </defs>
        <ellipse cx="385" cy="220" rx="264" ry="152" className="graph-orbit" />
        <ellipse cx="385" cy="220" rx="214" ry="118" className="graph-orbit inner" />
        {[...visible].reverse().map(edge => {
          const d = path(edge)
          if (!d) return null
          const risk = showRisk && edge.maximumRisk >= 60
          const highlighted = selected === key(edge)
          return <g key={key(edge)}>
            <path d={d} className={`graph-edge ${risk ? 'risk' : ''} ${highlighted ? 'selected' : ''}`}
              strokeWidth={1 + Math.sqrt(Number(edge.volumeMinor) / max) * 3.4}
              markerEnd={`url(#${marker}-${risk ? 'risk' : 'base'})`} />
            {pulse && pulse.attemptOutcome === 'posted' && pulse.attemptFrom === edge.source && pulse.attemptTo === edge.target &&
              <circle key={pulse.attemptId} r="4.5" fill="var(--accent)" className="flow-pulse">
                <animateMotion path={d} dur=".78s" fill="remove" />
              </circle>}
            <path d={d} className="edge-hit" onClick={() => setSelected(highlighted ? null : key(edge))}>
              <title>{label(edge.source)} to {label(edge.target)} · {money(edge.volumeMinor)}</title>
            </path>
          </g>
        })}
        {nodes.map(a => {
          const position = layout.get(a.account)!
          return <g key={a.account} transform={`translate(${position.x}, ${position.y})`}
            onClick={() => { setActive(active === a.account ? '' : a.account); setSelected(null) }} className={`graph-node ${active === a.account ? 'selected' : ''}`}>
            <circle r="24" /><text y="4" textAnchor="middle">{a.account.slice(0, 2).toUpperCase()}</text>
            <text y="43" textAnchor="middle" className="graph-label">{label(a.account)}</text>
          </g>
        })}
      </svg><div className="graph-legend"><span><i /> Payment route</span>{showRisk && <span><i /> High-risk route</span>}</div></div>
      <div className="graph-inspector">
        {chosen ? <div className="identity"><AccountIcon name={chosen.account} /><div><strong>{label(chosen.account)}</strong><small>{money(chosen.balanceMinor)} balance</small></div></div>
          : <h3>Routes</h3>}
        {visible.length ? <ul className="edges">{visible.map(edge => <li key={key(edge)}>
          <button onClick={() => setSelected(selected === key(edge) ? null : key(edge))} aria-pressed={selected === key(edge)}>
            <Route from={edge.source} to={edge.target} />
            <span><strong>{money(edge.volumeMinor)}</strong><small>{integer(edge.count)} payments</small></span>
            {showRisk && selected === key(edge) && <Badge level={edge.maximumRisk >= 60 ? 'HIGH' : edge.maximumRisk >= 30 ? 'REVIEW' : 'LOW'} />}
          </button>
        </li>)}</ul> : <Empty text="No routes for this selection." />}
      </div>
    </div>
  </section>
}

export function Network({ revision }: { revision: number }) {
  const { data, error } = useRemote<Graph>('/graph', revision)
  return <><Heading title="Network" description="Trace payment routes and investigate how funds move between wallets." />
    <Notice error={error} />{data ? <NetworkGraph graph={data} /> : !error && <Loading />}</>
}

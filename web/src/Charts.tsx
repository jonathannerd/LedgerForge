import { useId, useState } from 'react'
import type { BalancePoint } from './api'
import { dayLabel, money } from './format'

const width = 740, height = 238, left = 62, right = 17, top = 16, bottom = 32

function abbreviate(value: number) {
  return new Intl.NumberFormat('en-US', {
    style: 'currency', currency: 'USD', notation: 'compact', maximumFractionDigits: 1,
  }).format(value / 100)
}

export function BalanceChart({ points }: { points: BalancePoint[] }) {
  const gradient = useId()
  const [cursor, setCursor] = useState<number | null>(null)
  if (!points.length) return null
  const values = points.map(point => Number(point.walletMinor))
  const range = Math.max(10000, ...values) - Math.min(...values)
  const rough = Math.max(5000, range / 3.3)
  const d = 10 ** Math.floor(Math.log10(rough))
  const step = ([1, 2, 2.5, 5, 10].find(value => value * d >= rough) ?? 10) * d
  const low = Math.floor(Math.min(...values) / step) * step
  const high = low + step * Math.max(4, Math.ceil((Math.max(...values) - low) / step))
  const graphWidth = width - left - right
  const graphHeight = height - top - bottom
  const x = (position: number) => left + graphWidth * position / Math.max(1, points.length - 1)
  const y = (value: number) => top + graphHeight * (high - value) / (high - low)
  const path = values.map((value, index) => `${index ? 'L' : 'M'}${x(index)},${y(value)}`).join(' ')
  const ticks = Array.from({ length: Math.round((high - low) / step) + 1 }, (_, index) => low + index * step)
  const active = Math.min(cursor ?? points.length - 1, points.length - 1)
  const point = points[active]
  const val = values[active]
  const labels = new Set(Array.from({ length: Math.min(5, points.length) }, (_, i) => Math.round(i * (points.length - 1) / 4)))
  return <figure className="balance-figure" tabIndex={0} aria-label="Daily wallet balance. Use left and right arrow keys to inspect dates."
    onKeyDown={event => {
      if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return
      event.preventDefault()
      setCursor(Math.max(0, Math.min(points.length - 1, active + (event.key === 'ArrowLeft' ? -1 : 1))))
    }}>
    <svg viewBox={`0 0 ${width} ${height}`} aria-hidden onPointerMove={event => {
      const box = event.currentTarget.getBoundingClientRect()
      const relative = (event.clientX - box.left) * width / box.width
      setCursor(Math.max(0, Math.min(points.length - 1, Math.round((relative - left) / graphWidth * (points.length - 1)))))
    }} onPointerLeave={() => setCursor(null)}>
      <defs><linearGradient id={gradient} x1="0" x2="0" y1="0" y2="1" gradientUnits="objectBoundingBox">
        <stop stopColor="var(--accent)" stopOpacity=".17" /><stop offset="100%" stopColor="var(--accent)" stopOpacity=".015" />
      </linearGradient></defs>
      {ticks.map(tick => <g key={tick}><line x1={left} x2={width - right} y1={y(tick)} y2={y(tick)} className="chart-grid" />
        <text x={left - 12} y={y(tick) + 4} textAnchor="end">{abbreviate(tick)}</text></g>)}
      <path d={`${path} L${x(points.length - 1)},${height - bottom} L${left},${height - bottom} Z`} fill={`url(#${gradient})`} />
      <path d={path} className="chart-line" />
      {[...labels].map(index => <text key={index} x={x(index)} y={height - 7} textAnchor={index === 0 ? 'start' : index === points.length - 1 ? 'end' : 'middle'}>{dayLabel(points[index]!.day)}</text>)}
      {point && val !== undefined && <g>
        <line x1={x(active)} x2={x(active)} y1={y(val)} y2={height - bottom} className="chart-cursor" />
        <circle cx={x(active)} cy={y(val)} r="4.5" className="chart-marker" />
      </g>}
    </svg>
    {point && <figcaption className="chart-caption"><span><i /> Wallet balances</span><span>{dayLabel(point.day)} · <strong>{money(point.walletMinor)}</strong></span></figcaption>}
  </figure>
}

export function RiskTrend({ points }: { points: BalancePoint[] }) {
  const highest = Math.max(1, ...points.map(point => point.flaggedCount))
  return <figure className="risk-trend">
    <div className="risk-bars" aria-label="Daily flagged payment count">{points.map(point =>
      <div key={point.day} title={`${dayLabel(point.day)} · ${point.flaggedCount} flagged`}>
        <span style={{ height: `${point.flaggedCount ? 100 * point.flaggedCount / highest : 2}%` }} />
        <span className="sr-only">{dayLabel(point.day)} · {point.flaggedCount}</span>
      </div>)}</div>
    <figcaption className="chart-caption"><span>{points[0] && dayLabel(points[0].day)}</span><span>{points.at(-1) && dayLabel(points.at(-1)!.day)}</span></figcaption>
  </figure>
}

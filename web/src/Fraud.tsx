import { ChartNoAxesCombined, ScanLine } from 'lucide-react'
import type { Lab, Metrics, Overview, Transaction } from './api'
import { integer, percent } from './format'
import { useRemote } from './state'
import { RiskTrend } from './Charts'
import { Heading, Notice } from './ui'
import { Payments } from './Payments'

export function Evaluation({ stats, reference }: { stats: Metrics; reference?: boolean }) {
  return <section className="panel">
    <div className="panel-head table-head"><div><h2>{reference ? 'Synthetic reference evaluation' : 'Run classification'}</h2>
      <p>High-risk threshold 60 / 100 · {integer(stats.truePositive + stats.trueNegative + stats.falsePositive + stats.falseNegative)} labelled posts</p></div><ScanLine className="accent" size={21} /></div>
    <div className="evaluation"><div><span>Precision</span><strong>{percent(stats.precision)}</strong></div>
      <div><span>Recall</span><strong>{percent(stats.recall)}</strong></div>
      <div><span>False positive rate</span><strong>{percent(stats.falsePositiveRate)}</strong></div></div>
    <dl className="confusion"><div><dt>True positives</dt><dd>{stats.truePositive}</dd></div><div><dt>False positives</dt><dd>{stats.falsePositive}</dd></div>
      <div><dt>True negatives</dt><dd>{stats.trueNegative}</dd></div><div><dt>False negatives</dt><dd>{stats.falseNegative}</dd></div></dl>
  </section>
}

export function Fraud({ revision, select }: { revision: number; select: (t: Transaction) => void }) {
  const { data, error } = useRemote<Overview>('/overview', revision)
  const lab = useRemote<Lab>('/lab')
  return <>
    <Heading title="Fraud investigation" description="Investigate flagged payments and the signals that raised their scores." />
    <Notice error={error || lab.error} />
    <div className="fraud-grid">
      <section className="panel"><div className="panel-head table-head"><div><h2>Risk activity</h2><p>Flagged payments per day · last 30 days</p></div><ChartNoAxesCombined className="accent" size={21} /></div>
        {data && <RiskTrend points={data.balanceSeries.slice(-30)} />}
      </section>
      {lab.data && <Evaluation stats={lab.data.evaluation} reference />}
    </div>
    <Payments revision={revision} select={select} fraud />
  </>
}

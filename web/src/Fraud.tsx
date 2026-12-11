import { ChartNoAxesCombined, ScanLine } from 'lucide-react'
import type { EvaluationSuite, Lab, Metrics, Overview, Transaction } from './api'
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
      <div><span>Recall</span><strong>{percent(stats.recall)}</strong></div><div><span>F1</span><strong>{percent(stats.f1)}</strong></div>
      <div><span>False positive rate</span><strong>{percent(stats.falsePositiveRate)}</strong></div></div>
    <dl className="confusion"><div><dt>True positives</dt><dd>{stats.truePositive}</dd></div><div><dt>False positives</dt><dd>{stats.falsePositive}</dd></div>
      <div><dt>True negatives</dt><dd>{stats.trueNegative}</dd></div><div><dt>False negatives</dt><dd>{stats.falseNegative}</dd></div></dl>
  </section>
}

export function Fraud({ revision, select }: { revision: number; select: (t: Transaction) => void }) {
  const { data, error } = useRemote<Overview>('/overview', revision)
  const lab = useRemote<Lab>('/lab')
  const suite = useRemote<EvaluationSuite>('/evaluation')
  return <>
    <Heading title="Fraud investigation" description="Investigate flagged payments and the signals that raised their scores." />
    <Notice error={error || lab.error} />
    <div className="fraud-grid">
      <section className="panel"><div className="panel-head table-head"><div><h2>Risk activity</h2><p>Flagged payments per day · last 30 days</p></div><ChartNoAxesCombined className="accent" size={21} /></div>
        {data && <RiskTrend points={data.balanceSeries.slice(-30)} />}
      </section>
      {lab.data && <Evaluation stats={lab.data.evaluation} reference />}
    </div>
    {suite.data && <section className="panel"><div className="panel-head table-head"><div><h2>Threshold sensitivity</h2>
      <p>{integer(suite.data.testedPayments)} held-out payments · evaluation seeds {suite.data.evaluationSeeds.join(', ')} · development seed {suite.data.developmentSeeds.join(', ')}</p></div></div>
      <div className="table-scroll"><table><thead><tr><th>Score cutoff</th><th>Precision</th><th>Recall</th><th>F1</th><th>False positive rate</th><th>TP / FP / TN / FN</th></tr></thead>
        <tbody>{suite.data.thresholdResults.map(({ cutoff, aggregate: row }) => <tr key={cutoff}><td>{cutoff}</td><td>{percent(row.precision)}</td>
          <td>{percent(row.recall)}</td><td>{percent(row.f1)}</td><td>{percent(row.falsePositiveRate)}</td>
          <td>{row.truePositive} / {row.falsePositive} / {row.trueNegative} / {row.falseNegative}</td></tr>)}</tbody></table></div></section>}
    <Payments revision={revision} select={select} fraud />
  </>
}

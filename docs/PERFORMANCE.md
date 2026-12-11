# Performance experiments

These samples were collected on an Apple M4 with GHC 9.12.4, PostgreSQL 17.12, and two Haskell runtime capabilities. Criterion results are means from its fixed-workload measurements. API and PostgreSQL rates describe single local runs and include the costs listed below.

![Measured replay and verification times by journal size, plus API p95 before and after reusing the committed snapshot](images/performance.png)

## Pure processing and STM

| Workload | Mean |
| --- | ---: |
| Post and seal 1,000 payments | 14.00 ms |
| Replay 298 / 1,048 / 4,048 journal entries | 1.09 / 8.99 / 57.62 ms |
| Verify 298 / 1,048 / 4,048 entries | 2.97 / 16.49 / 92.46 ms |
| Post and seal 1,000 payments through STM, 1 / 4 / 8 workers | 12.55 / 13.39 / 13.88 ms |
| Read 30 latest of 4,048 entries, materialized reverse / lazy suffix | 13.34 / 0.31 µs |

Replay applies the timed domain commands again, including fraud analysis. Full verification additionally recomputes the digests over raw bytes and checks postings. The most recent journal page now traverses a sequence from its tail on demand. Its measured speedup applies to the in-memory page operation. STM shares one ledger variable, so additional writers do not necessarily reduce elapsed time. [Criterion means, confidence intervals and standard deviations](benchmarks/criterion-release.csv)

## PostgreSQL and the HTTP boundary

| Successful commits per run | Independent stores | Commits/s | p95 commit | Full verification |
| ---: | ---: | ---: | ---: | ---: |
| 200 | 1 | 315 | 3.50 ms | 6.24 ms |
| 200 | 4 | 952 | 4.85 ms | 5.69 ms |
| 600 | 1 | 321 | 3.59 ms | 12.21 ms |
| 600 | 4 | 935 | 5.16 ms | 12.73 ms |
| 600 | 8 | 884 | 11.28 ms | 12.28 ms |

Each direct test creates a fresh schema, allocates one store per worker, and includes connection setup and checkpoint contention in commit latency. Full verification occurs after the timed payments. The instrumented GHC process reported a cumulative maximum live heap of about 11.4 MiB at the end of the five direct tests. PostgreSQL, native allocations, and process RSS are outside that heap statistic. [Direct measurements with p50 and p99](benchmarks/postgres-release.json)

| Loopback run, 300 payments | Before p95 | After p95 | Before requests/s | After requests/s |
| --- | ---: | ---: | ---: | ---: |
| 1 client | 6.03 ms | 3.87 ms | 171 | 287 |
| 4 clients | 22.85 ms | 24.00 ms | 188 | 250 |
| 8 clients | 44.10 ms | 115.22 ms | 187 | 163 |

Payment responses previously made a second store read after each write. They now build the receipt view from the snapshot returned after commit. This eliminates one database round trip and makes the response consistent with its chosen commit snapshot. The one-client sample improved, while the eight-client sample had a worse tail and lower throughput. A single process still serializes its store operations, and the measurements include TCP, JSON, connection establishment, and contention. The API tests ran the six workload cases in order on an initially empty instance, so later samples scanned a larger journal. Further load studies should repeat and interleave cohorts on multiple hosts. [Baseline requests](benchmarks/api-release.json) · [Updated requests](benchmarks/api-after.json)

## Reproduce

```bash
cabal bench ledgerforge-bench \
  --benchmark-options='--time-limit 1 --resamples 1000 --csv criterion.csv'
LEDGERFORGE_BENCH_DATABASE=postgresql://127.0.0.1:5432/ledgerforge \
  cabal run ledgerforge-storage-bench -- +RTS -T -RTS
python3 bench/measure_api.py --url http://127.0.0.1:8080
```

Use a separate synthetic ledger for HTTP measurements. The direct PostgreSQL command creates and removes its own schemas. The HTTP script checks receipt amounts and final integrity. Both record timestamps with monotonic clocks. The chart reads the recorded CSV and JSON rather than a separate table of numbers.

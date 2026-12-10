# LedgerForge

**A Haskell payment ledger, fraud investigation workspace, and financial simulation lab.**

LedgerForge is a research sandbox for studying what happens when payments race, clients retry commands, schedules outlive a process, and historical records need to be independently verified. Each accepted payment creates a balanced debit and credit pair. PostgreSQL commits the journal and its projections together, and the React workspace streams the resulting activity.

![LedgerForge overview showing seeded wallet balances, recent payments, and journal verification](docs/images/overview.png)

## Try it

With Docker and the Compose plugin installed:

```bash
docker compose up --build
```

Open [LedgerForge at 127.0.0.1:8080](http://127.0.0.1:8080). The first launch seeds an empty database with a fictional payment network. PostgreSQL stores the workspace in a named volume. Set `LEDGERFORGE_SEED=0` before the first launch for an empty customer workspace with a funded treasury.

- **Post a payment and retry it.** Use the same idempotency key, wallets, and amount to receive the original receipt without creating a second posting. The receipt also supports a compensating reversal.
- **Investigate a transaction.** Open Fraud Investigation to see the contributing signals and the 30-day trend. Use the [payment network](docs/images/network.png) to isolate high-risk routes or inspect a wallet’s counterparties.
- **Check a historical balance.** In Event Journal, select an event or move the replay slider. Inspect both postings and the SHA-256 link, then compare the reconstructed balances.
- **Run a workload.** Open Simulation Lab and try the default 1,200-payment run. It injects 100 retries and 63 oversized requests. Run the same configuration with one and four workers, then compare throughput, p50/p95 latency, and classification outcomes. Set the target rate to zero for an uncapped run.

The browser is served on loopback. The Compose database uses trust authentication on its private network and has no published port. LedgerForge is designed for synthetic funds and trusted local operators.

![LedgerForge simulation lab in dark mode after a verified 1,200-payment run](docs/images/lab.png)

## Architecture

```mermaid
flowchart LR
    Browser["React workspace"] -->|"Commands and queries"| API["Typed Servant API"]
    API -->|"Lock head and apply command"| Store["PostgreSQL transaction"]
    Store --> Core["Pure Haskell transition"]
    Core -->|"Event and balanced postings"| Store
    Store --> Journal["SHA-256 journal and checkpoint"]
    Store --> Views["Accounts, payments, schedules and alerts"]
    Journal -->|"Verified suffix and replay"| Read["Committed STM snapshot"]
    Read -->|"Queries and SSE"| Browser
    API --> Lab["Isolated STM simulation"]
    Lab --> Core
```

| Component | Implementation |
| --- | --- |
| Ledger | Private immutable state, integer USD minor units, typed errors, and balanced entry pairs |
| Durability | PostgreSQL is the authority. The ordered journal reconstructs the ledger, and one transaction advances its checkpoint and updates projections. |
| Scheduler | Selects due commands in timestamp and ID order. Settlement or terminal rejection is committed to the same journal. |
| Integrity | SHA-256 over sequence, parent digest, and stored bytes. Full verification checks replay, postings, conservation, and database projections. |
| Risk | Median and median absolute deviation, rolling velocity, prior counterparties, bounded directed-cycle searches, and inbound consolidation |
| Interface | React, TypeScript, Vite, same-origin REST, resumable SSE, dashboard, payment flows, and light and dark modes |

### Accounting model

Wallets are debit-normal assets in a closed USD ledger. Genesis debits the treasury and credits synthetic issuance equity by $1,000,000. Opening a wallet adds a zero balance. A transfer of positive integer cents $x$ posts a credit of $x$ to the sender and a debit of $x$ to the recipient. Wallet balances remain nonnegative because a successful transfer requires available funds of at least $x$.

A reversal creates a new payment in the opposite direction and leaves the original entry available for audit. Scheduling reserves an ID, while funds are checked at execution. Retries return the recorded outcome when the command and payload match.

The accounting argument is an informal induction on accepted commands. The implementation is checked by unit tests, 300 QuickCheck sequences, the original 1,116-case transfer grid, concurrent STM and PostgreSQL tests, and browser tests. The [Haskell technical guide](docs/TECHNICAL-GUIDE.md) explains the model, boundaries, and test evidence in detail.

### Fraud evaluation

The reference scenario has 240 labelled payments. It includes routine payments, legitimate cycles and large payments, deliberately oversized cyclic exits, and lower-value suspicious outliers. At the high-risk cutoff of 60, the reference produced **8 true positives, 2 false positives, 228 true negatives, and 2 false negatives**. That is **80% precision, 80% recall, and a 0.87% false-positive rate**. At the lower cutoff of 30, the workspace queues a payment for review.

These results characterize this seeded, synthetic scenario. The simulator also reports its own confusion matrix. A fast workload can trigger many velocity alerts, making the effect of timing and concurrency visible. Long workloads can also exhaust wallets through routine traffic, so the total rejection count can exceed deliberate overdraft injections. Scores are additive rule weights capped at 100. They are intended for investigation and never block payments.

## Develop locally

Use GHC **9.12.4**, Cabal, PostgreSQL 17 with its client development library, and Node.js 24. On Debian or Ubuntu, install `libpq-dev` and `pkg-config`. On macOS with Homebrew PostgreSQL, add its `bin` directory to `PATH` and its `lib/pkgconfig` directory to `PKG_CONFIG_PATH`.

Run PostgreSQL locally and create a database named `ledgerforge` for the current user. In one terminal:

```bash
cabal update
DATABASE_URL=postgresql://127.0.0.1:5432/ledgerforge LEDGERFORGE_SEED=1 cabal run ledgerforge-server
```

In another terminal:

```bash
cd web
npm ci
npm run dev
```

Open [the Vite workspace](http://127.0.0.1:5173). To use a different API address, set `LEDGERFORGE_API` before starting Vite.

The original terminal, demo, and standalone report still run:

```bash
cabal run ledgerforge
cabal run ledgerforge -- --empty
cabal run ledgerforge -- --demo
cabal run ledgerforge -- --report
```

### API

All routes use the `/api` prefix. Responses encode minor-unit monetary values as decimal strings so clients can preserve integer precision. New payments accept USD decimal strings and a caller-supplied idempotency key.

| Method | Paths | Use |
| --- | --- | --- |
| GET | `/health`, `/ready` | Process health and PostgreSQL readiness |
| GET, POST | `/accounts` | List wallets or open a zero-balance wallet |
| GET, POST | `/transactions` | Search and page payments, or submit a payment |
| GET, POST | `/transactions/:id`, `/transactions/:id/reverse` | Read a receipt or post a compensating reversal |
| GET, POST | `/schedules` | List scheduled payments or create a schedule with an ISO 8601 execution time |
| GET | `/overview`, `/graph` | Aggregates, balance history, and directed payment flows |
| GET | `/journal`, `/journal/:sequence/replay`, `/integrity` | Read the chain, replay a prefix, and verify persisted state |
| GET, POST | `/lab` | Read telemetry or submit an isolated synthetic workload |
| GET | `/lab/integrity`, `/lab/journal/:sequence/replay` | Verify or replay the current simulation |
| GET | `/stream` | SSE journal batches with sequence IDs and `Last-Event-ID` resumption |

Payment filters are `q`, `account`, and `risk` (`LOW`, `REVIEW`, `HIGH`, or `FLAGGED`). Payment and journal listing use an exclusive `before` sequence and a `limit` from 1 to 100. Financial validation returns structured JSON errors with HTTP 400, 404, 409, or 422.

```bash
curl --fail-with-body http://127.0.0.1:8080/api/transactions \
  -H 'Content-Type: application/json' \
  -d '{"idempotencyKey":"readme-payment-1","from":"treasury","to":"atlas-studio","dollars":"12.50"}'
curl -N http://127.0.0.1:8080/api/stream
```

### Tests and benchmarks

```bash
cabal build all --enable-tests --enable-benchmarks
LEDGERFORGE_TEST_DATABASE=postgresql://127.0.0.1:5432/ledgerforge \
  cabal test all --test-show-details=direct
cabal bench ledgerforge-bench --benchmark-options='--time-limit 1 --resamples 1000'
cd web
npm run lint
npm run typecheck
npm test
npm run build
npx playwright install chromium
LEDGERFORGE_E2E_URL=http://127.0.0.1:8080 npm run test:e2e
```

The PostgreSQL integration test creates and removes an isolated schema. The browser test uses a running seeded workspace, writes synthetic payments, and starts an in-memory simulation. CI builds and tests the engine on PostgreSQL, checks the original CLI, builds Docker Compose, and runs the browser suite against the composed services, including keyboard navigation and automated accessibility checks in both themes.

Criterion measured these in-process workloads on an Apple M4 with GHC 9.12.4, Cabal's default library optimization, and two RTS capabilities. Values are mean times with the reported bootstrap confidence intervals. [Raw Criterion CSV](docs/criterion-m4.csv)

| Workload | Mean | Confidence interval |
| --- | ---: | ---: |
| Sequential posting and hash sealing, 1,000 payments | 14.60 ms | 14.54–14.65 ms |
| Full SHA-256, replay, and accounting verification, 1,048 entries | 17.25 ms | 17.18–17.35 ms |
| STM posting and sealing, 1,000 payments, one worker | 12.92 ms | 12.87–12.98 ms |
| STM posting and sealing, 1,000 payments, four workers | 13.52 ms | 13.48–13.56 ms |

The single shared STM snapshot adds contention as worker count increases. These measurements exclude HTTP and PostgreSQL and describe one local run.

### Scope and follow-on work

The engine models a single closed currency, and the durable write path serializes all commits through one PostgreSQL checkpoint. Audit and historical replay are linear in the applicable journal prefix. The lab keeps run results in process, and the live workspace cache reconstructs from the journal after restart. The graph shows up to 16 accounts at once and exposes additional routes through its filters and inspector.

The SHA-256 chain detects changes against the retained checkpoint. A writer who controls the journal and checkpoint could replace both, so independent anchoring would be required for stronger tamper evidence.

Useful extensions include external checkpoint anchoring, read-model indexing and snapshots for large journals, authenticated operator roles, and evaluation on independently generated or consented datasets.

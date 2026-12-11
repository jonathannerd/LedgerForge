# LedgerForge

**Think you can break the ledger?**

LedgerForge is an interactive financial infrastructure simulator. Race competing payments, retry a lost request, trace funds through a suspicious network, and try to rewrite a cryptographically linked journal. The experiments show how a Haskell payment engine keeps its balances correct when requests collide.

[**Challenge the Ledger → Live Demo**](https://jonathannerd.github.io/LedgerForge/) · [Explore the Dashboard](https://jonathannerd.github.io/LedgerForge/#overview) · [Watch the walkthrough](docs/images/walkthrough.webp)

[![LedgerForge CI](https://github.com/jonathannerd/LedgerForge/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/jonathannerd/LedgerForge/actions/workflows/ci.yml) [![Public demonstration](https://github.com/jonathannerd/LedgerForge/actions/workflows/pages.yml/badge.svg?branch=main)](https://github.com/jonathannerd/LedgerForge/actions/workflows/pages.yml) [![MIT license](https://img.shields.io/badge/license-MIT-6848cb)](LICENSE)

![Challenge the Ledger landing page with two competing $80 payments and one $100 wallet](docs/images/challenge-landing.png)

<details>
<summary>Watch the animated walkthrough</summary>

![Recording of the public app running a payment race, inspecting a fraud case, and verifying a restored journal](docs/images/walkthrough.webp)

</details>

## Six challenges

| Challenge | Experiment |
| --- | --- |
| [Double spending](https://jonathannerd.github.io/LedgerForge/#challenge/double-spend) | Race two $80 requests against $100. Change the balance, payment size, or request count and try a different commit order. |
| [Duplicate payment](https://jonathannerd.github.io/LedgerForge/#challenge/duplicate) | Drop a payment response. Retry with the original key to recover the receipt, then try the same key with a different amount. |
| [Conservation of money](https://jonathannerd.github.io/LedgerForge/#challenge/conservation) | Move funds among three wallets, inspect both posting legs, and see what happens when a transfer fails. |
| [Follow the money](https://jonathannerd.github.io/LedgerForge/#challenge/follow) | Trace time-ordered payments through an account network and compare your judgment with the Haskell risk assessment. |
| [Rewrite history](https://jonathannerd.github.io/LedgerForge/#challenge/rewrite) | Edit, delete, duplicate, or reorder a synthetic journal record. Recompute the SHA-256 links in the browser and restore the original. |
| [Stress test the system](https://jonathannerd.github.io/LedgerForge/#challenge/stress) | Scrub a 1,200-payment Haskell workload and observe retries, rejections, wallet balances, and the final replay check. |

The first three challenges execute a small browser model checked against **1,062 Haskell-generated command observations** across 45 sequences. The fraud and stress challenges replay deterministic Haskell results. Web Crypto verifies the journal experiment against its retained checkpoint. The PostgreSQL workspace adds concurrent workers, durable commands, live SSE, measured latency, and Ed25519 exports. [Deployment and trust model](docs/SECURITY.md)

## Run the full workspace

```bash
docker compose up --build
```

Open [127.0.0.1:8080](http://127.0.0.1:8080). An empty workspace is seeded with fictional wallets and transactions. The database uses a named volume and stays on the private Compose network. Set `LEDGERFORGE_SEED=0` for a genesis-only workspace. Use the full app with synthetic funds and trusted local operators. [Security and deployment model](docs/SECURITY.md)

![LedgerForge simulation lab with live worker outcomes, a wallet balance chart, and verified run telemetry](docs/images/lab.png)

The stack is **Haskell** and Servant for the engine and API, **React** and **TypeScript** for the UI, **PostgreSQL** for durable state, and **Docker Compose** for local deployment. [API](#api-and-testing) · [Performance](docs/PERFORMANCE.md) · [Security](docs/SECURITY.md) · [Haskell guide](docs/TECHNICAL-GUIDE.md)

### Native development and original CLI

Use GHC 9.12.4, Cabal 3.18.2.0, PostgreSQL 17 with `libpq` development headers, and Node.js 24. Point the API at a local database you have created:

```bash
cabal update
DATABASE_URL=postgresql://127.0.0.1:5432/ledgerforge LEDGERFORGE_SEED=1 cabal run ledgerforge-server
```

In another terminal, run `cd web && npm ci && npm run dev`. Vite proxies `/api` to port 8080. Set `LEDGERFORGE_API` for a different address.

```bash
cabal run ledgerforge
cabal run ledgerforge -- --demo
cabal run ledgerforge -- --report
```

## Why Haskell

A payment command returns either a typed failure or a new ledger and receipt. The posting constructor accepts one positive amount and uses it for both legs. STM evaluates an isolated simulation’s command against the same immutable snapshot it publishes. Durable commands apply the same rules after acquiring a PostgreSQL checkpoint lock.

```mermaid
flowchart LR
    Browser["React workbench"] -->|"Typed REST and SSE"| API["Servant"]
    API --> Store["PostgreSQL transaction"]
    Store --> Engine["Pure ledger transition"]
    Engine -->|"Event and posting pair"| Store
    Store --> Journal["SHA-256 journal and projections"]
    Journal -->|"Replay"| Verify["Accounting checks"]
    Verify -->|"Optional Ed25519"| Cert["Portable certificate"]
    Engine --> Lab["STM workloads"]
    Engine --> Fixtures["Haskell reference cases and recorded scenarios"]
    Fixtures -->|"Generated evidence"| Demo["Static browser challenges"]
    Demo -->|"Local transfers and Web Crypto"| Public["Public workbench"]
```

A positive transfer of $x$ minor units produces $B_s'=B_s-x$ and $B_r'=B_r+x$. The sender must hold at least $x$, so the transfer leaves both wallets nonnegative and preserves their combined balance. Genesis posts equal issuance equity and treasury entries.

The test suite compares the engine with an independently implemented integer accounting model across 500 generated command histories. A separate checker searches for a valid serial history for each of 60 concurrent executions. These tests complement 300 QuickCheck sequences, the original 1,116-case transfer grid, PostgreSQL recovery tests, and browser checks. The accounting argument and its scope are documented separately from executable evidence. [Verification guide](docs/TECHNICAL-GUIDE.md)

## Integrity and investigation

The verification view reports independent journal, posting, balance, and projection checks. An operator can export the journal with an Ed25519-signed checkpoint. The verification CLI replays the exact stored bytes and uses a separately obtained public key to verify the signed head. [Signing and verification instructions](docs/SECURITY.md#sign-and-verify-a-checkpoint)

![Ledger verification checks and a rejected altered journal copy](docs/images/verification.png)

Risk scoring uses a rolling median and median absolute deviation, outgoing velocity, amount-matched directed cycles, and concentration signals. The investigation view adds bounded temporal paths, strongly connected account groups, and counterparty HHI. Time-ordered paths show relationships between fungible balances.

The evaluation used **1,200 synthetic payments across five held-out seeds**, separate from development seed 41. The label set includes legitimate unusual payments and suspicious variants designed to evade individual rules.

| Cutoff | Precision | Recall | F1 | False-positive rate | TP / FP / TN / FN |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 30, 45, or 60 | 67.27% | 77.08% | 71.84% | 1.56% | 37 / 18 / 1,134 / 11 |
| 75 | 33.33% | 6.25% | 10.53% | 0.52% | 3 / 6 / 1,146 / 45 |
| 90 | — | 0.00% | 0.00% | 0.00% | 0 / 0 / 1,152 / 48 |

At cutoff 90, precision is undefined because nothing was flagged. Results characterize this synthetic generator. Risk points guide investigation without changing accounting outcomes.

## Measured performance

On an Apple M4, posting and sealing 1,000 in-process payments averaged **14.00 ms**. Full verification of 4,048 entries averaged **92.46 ms**. Reading the latest 30 entries from that same journal took **0.31 µs** with lazy suffix iteration, down from **13.34 µs** for materializing and reversing the journal. That is approximately **43× faster** for the measured in-memory lookup.

In the loopback HTTP experiment, one-client p95 fell from **6.03 ms to 3.87 ms** across 300 payments after removing a second database read from payment responses. The eight-client sample showed worse tail latency, and all worker-count results are published. [Methodology, charts, scripts, and raw results](docs/PERFORMANCE.md)

## API and testing

All routes live under `/api`. Minor units are decimal strings, and new payments accept a USD decimal string with a caller-supplied idempotency key.

| Route | Purpose |
| --- | --- |
| `GET /health`, `GET /ready` | Process and database health |
| `GET /overview`, `GET /graph` | Ledger totals, wallet history, and directed payment routes |
| `GET /accounts`, `POST /accounts` | List and create wallets |
| `GET /transactions`, `POST /transactions` | Search or submit payments |
| `GET /transactions/:id`, `POST /transactions/:id/reverse` | Inspect or reverse a payment |
| `GET /schedules`, `POST /schedules` | Read and schedule payments |
| `GET /journal`, `GET /journal/:sequence/replay` | Journal explorer and historical reconstruction |
| `GET /integrity`, `GET /assurance` | Summary and per-invariant verification |
| `GET /assurance/certificate`, `GET /assurance/tamper/:operation` | Signed export or isolated synthetic experiment |
| `GET /investigations/:id`, `GET /evaluation` | Temporal evidence and held-out results |
| `GET /lab`, `POST /lab` | Workload telemetry, measured execution, and new STM runs |
| `GET /lab/integrity`, `GET /lab/journal/:sequence/replay` | Investigate a simulation journal |
| `GET /stream` | Committed SSE events with sequence IDs and `Last-Event-ID` resumption |

Payment filters include `q`, `account`, and `risk`. List endpoints support an exclusive `before` sequence and a `limit` of 1–100. Schedule requests pair a payment with an ISO 8601 execution time.

```bash
curl --fail-with-body http://127.0.0.1:8080/api/transactions \
  -H 'Content-Type: application/json' \
  -d '{"idempotencyKey":"readme-1","from":"treasury","to":"atlas-studio","dollars":"12.50"}'

cabal build all --enable-tests --enable-benchmarks
LEDGERFORGE_TEST_DATABASE=postgresql://127.0.0.1:5432/ledgerforge \
  cabal test all --test-show-details=direct

cd web
npm run lint && npm run typecheck && npm test
npx playwright install chromium
LEDGERFORGE_E2E_URL=http://127.0.0.1:8080 npm run test:e2e
```

The database integration tests create and remove a scratch schema. The browser suite uses a running seeded sandbox. The Pages workflow builds Haskell fixtures, compares browser results against them, and runs eight browser tests under the repository subpath. The public site has no connection to the PostgreSQL service. [MIT license](LICENSE)

# LedgerForge Haskell technical guide

## Follow a payment from the API to PostgreSQL

1. [API](../server/API.hs) declares HTTP routes using Servant’s type operators. A route specifies its path, captures, query parameters, request schema, and response schema. The handler parses dollars into `Money` and maps expected ledger errors to HTTP responses.
2. [Store](../src/Ledger/Store.hs) enters a PostgreSQL transaction, locks the single checkpoint row, and replays any committed events the process has missed. It obtains the database clock and runs a pure command with that state.
3. [Core](../src/Ledger/Core.hs) checks the payment identity, accounts, positive amount, and available balance. A valid command returns a new ledger and receipt in `Right`. An expected rejection returns `Left LedgerError`.
4. [Journal](../src/Ledger/Journal.hs) seals any newly emitted event. SQL writes the exact event bytes, digest, affected projections, and checkpoint together. After commit, the process publishes the resulting snapshot in STM. Queries and SSE can see the committed sequence.
5. [View](../server/View.hs) builds read models from that snapshot. React formats values, renders charts and routes, and sends typed JSON commands. Financial arithmetic, risk decisions, and integrity verification remain in Haskell.

The original terminal in [Main](../app/Main.hs) also calls the pure ledger. It uses the original untimed event and scoring mode so existing demo receipts and reports replay with their original behavior.

## Types and smart constructors

| Type | What it establishes |
| --- | --- |
| `AccountId`, `TxId` | Distinct identities at compile time. Command boundaries validate their character set and length. |
| `Money` | Integer minor units for exact addition, subtraction, comparison, and USD decimal formatting. |
| `PositiveAmount` | A smart constructor rejects zero or negative posting quantities. |
| `EntryPair` | The private constructor carries two accounts and one positive amount shared by both sides. |
| `Ledger` | Private state built by the transition API. Balances, payment indexes, schedules, and risk profiles are projections of the events. |
| `Event`, `Origin`, `ScheduleStatus`, `LedgerError` | Algebraic data types describe event variants, the command that reserved an ID, a schedule’s lifecycle, and expected failures. |

An inbound `Transfer` remains a request that can contain invalid data. The command validates it before building a posting pair. `Eq` on transfers makes idempotency a comparison of the exact command payload. Operation identity distinguishes direct payments, scheduled IDs, and reversals.

An HTTP amount is validated by `parseMoney`. JSON represents minor units as strings. The frontend uses `bigint` to format them. PostgreSQL constrains projected amounts to integer-valued `numeric` columns.

## Pure transitions and effects

The core operation has this shape:

```haskell
submitTransferAt
  :: UTCTime -> Transfer -> Ledger -> Either LedgerError (Ledger, Receipt)
```

The current time is an explicit argument so a transition can be replayed. `Either` sequences validations with `do` notation and short-circuits at the first failure. Since ledger values are immutable, a partial computation cannot publish a debit without the corresponding credit. The outer `IO` layer owns connections, time, logging, threads, and HTTP. The `STM` layer coordinates the shared simulation snapshot and post-commit notifications.

Replay uses `foldM` to feed an ordered event list through `applyEvent`. It checks the derived event against the recorded event, including risk metadata. A repeated payment event emits no new event under normal idempotency and is rejected as a replay inconsistency.

## Accounting argument and executable checks

Let $B_i$ be the debit-normal balance of wallet $i$. Each internal transfer of $x>0$ integer cents between different wallets $s$ and $r$ yields:

$$
B_s' = B_s-x,\quad B_r' = B_r+x,\quad \sum_i B_i'=\sum_i B_i.
$$

Both wallets exist. $B_s\ge x$ is the affordability precondition. Other wallets are unchanged. The balance of a new wallet is zero. The genesis pair is a treasury debit with a matching issuance equity credit. Across the entire chart of accounts, total debits equal total credits. Across the wallets alone, the balance sum is the genesis float.

The argument extends inductively to a journal prefix. Reversals use the same transition with the legs exchanged and an explicit reference to the original. Scheduling emits no postings until settlement. A rejected scheduled payment emits a terminal event and leaves balances alone.

[Engine tests](../test/Engine.hs) exercise 300 randomized sequences, comparing replay and current state and checking conservation, nonnegative wallets, posting sums, and unchanged state under retries. Unit tests cover schedules, reversals, and corrupted events. The original exhaustive payment grid remains. The accounting argument is mathematical reasoning over the model. The checks are finite executable evidence, with no machine-checked proof attached.

## Concurrency and crash recovery

The lab uses a single STM `TVar Snapshot`. Each worker reads the newest ledger, validates its payment, computes a hash-sealed append, and updates the same variable in one `atomically` block. If another worker has changed the variable, STM retries the original transaction against the newer state. Both a duplicate and a competing spend are resolved against a committed ledger state. Exceptions release async worker resources.

The durable server has an additional cross-process boundary. Every writer locks the PostgreSQL checkpoint row before synchronizing and deciding a command. Its transaction updates the canonical event and dependent projections in one commit. Each process also serializes access to its cache while interacting with PostgreSQL. The cache may lag after a crash or interrupted response. The next read or write verifies the missing suffix, and an exact retry returns the original committed receipt. Startup replays all events and checks projection rows before serving.

The scheduler checks the earliest pending command and executes inside the same write transaction. It makes progress after restart and naturally shares the lock with other writers. A schedule is terminal once paid or rejected. An idempotency key names a command for the lifetime of that journal.

## Journal and verification

The stored byte sequence is intentionally retained. The v1 digest is the hexadecimal SHA-256 of the following UTF-8 prefix followed by the exact stored JSON payload:

```text
ledgerforge/event/v1\n
<base-10 sequence>\n
<64-character previous digest>\n
<stored payload bytes>
```

Here `\n` denotes one line feed. The first stored event points to 64 ASCII zeroes. Immutable genesis postings are reconstructed from the engine’s initial state. PostgreSQL holds an atomic head checkpoint alongside the event and projection changes.

Verification checks continuity, SHA-256 digests, decoded event semantics, and the committed checkpoint. It independently folds the postings to reconcile wallet balances, then compares account, payment, alert, and schedule projections to the replayed state. Modifying the payload or deleting a record breaks this check against a retained checkpoint. External anchoring would protect the checkpoint from an authority capable of rewriting the entire database.

Generic JSON instances describe the current stored schema. Existing digest verification is stable across JSON encoder changes because the stored bytes are hashed. A semantic or schema change requires a version-aware replay path before deployment.

## Explainable risk and simulation

[Fraud](../src/Ledger/Fraud.hs) derives features from prior timed postings. The latest 32 amounts define a median and median absolute deviation (MAD). It uses $1.4826\,\mathrm{MAD}$ as a scale estimate, applies a $25 floor, and flags an amount above the median by more than four scaled deviations after eight observations. The implementation compares scaled integers, including half-cent medians, in the scoring path. The constant is a normal-distribution calibration of MAD, while the rule remains meaningful as a robust descriptive cutoff on non-normal data.

The velocity signal counts the last five outgoing payments within one minute. A bounded breadth-first search follows one to three prior directed edges from recipient to sender. Recent edges must be within half to twice the candidate amount. Closing that path makes a short cycle. Consolidation examines the latest 32 inbound records within an hour and detects a transfer that moves at least half of those funds after four or more distinct sources. The scorer also supplies size, threshold, and new-counterparty signals. Treasury flows and compensating reversals are excluded from timed customer risk profiling.

[Simulation](../src/Ledger/Simulation.hs) produces labelled traffic from a seeded generator. It overlays deliberate cycles and unusual amounts on routine traffic, with benign lookalikes and lower-signal suspicious variants. The reference evaluation applies virtual event times with gaps between groups. A live run uses real commit order and time, so worker scheduling and velocity can change the results even with the same seed. The UI shows the full confusion matrix for a cutoff of 60. An undefined ratio stays undefined when its denominator is zero.

The lab measures transaction latency around the STM submit call and throughput over the workload phase. The measured attempts include rejections and idempotent retries. Final full replay is performed after the workload phase. The most recent runs are available for comparison until the server stops. The Criterion benchmarks use fixed-size workloads to separate in-process costs from HTTP, SQL, and user-configured pacing.

## Interview walkthrough

- **How does the design prevent a double spend?** Both workers validate and apply against one STM snapshot. In PostgreSQL the head lock serializes the transaction that validates and persists the posting.
- **What happens if a client loses the response?** It can retry with the original ID and payload. The recorded outcome is returned, even after a process restart.
- **What does replay guarantee?** Given the same accepted events and rule version, replay reconstructs the same ledger. The integrity endpoint uses that property to check the stored bytes and relational projections.
- **Which properties are enforced by types?** The pair shares one positive quantity. Controlled transitions establish account existence, time ordering, spending limits, uniqueness, and replay consistency.
- **Where are the trade-offs?** The single checkpoint favors simple ordering over durable write parallelism. Full replay costs grow with journal length, the fraud evaluation is synthetic, and the current threat model relies on a trusted checkpoint.

## Checking an independent state machine

[Test model](../test/Model.hs) represents a wallet as a map entry containing an integer. A reference payment calculates the two new balances directly. The model has its own command dispatcher, reservation and reversal identities, schedule status, and expected event count. It imports the public command and error types to compare outcomes, while its transition rules avoid the engine’s posting constructor, replay, and hashes.

Generated test sequences compare each actual command outcome and resulting balances with the reference model. A deliberate prefix exercises an exact retry, conflicting ID, schedule that is due later, reversal, and recovery. Random commands add different lifecycle orderings and failures. At each explicit restart the test rebuilds the snapshot from stored event bytes. The final comparison checks pure replay and journal verification. The actual PostgreSQL restart path is exercised independently in the integration suite.

The bounded concurrency checker records invocation and completion intervals for six competing commands. It searches for a serial ordering whose replies and final state agree with the reference model. An operation that returned before a second began is constrained to occur first. There are at most $6!$ candidate histories per sample. This is a bounded linearizability check of observed histories, with 60 cases in the release suite.

```bash
LEDGERFORGE_QC_SEED=245061 cabal test ledgerforge-tests --test-show-details=direct
```

A failing sequential run prints its campaign seed and the minimized command list. A failing concurrent run also prints the observed invocation/completion history because the same seed repeats the input generation and may produce a different schedule on another execution.

Conservation and the pair’s exact arithmetic follow from the accounting model. The checker exercises implementation conformance and concurrency behavior on finite samples. No proof assistant forms part of the verification pipeline.

## Signing and temporal evidence

[Certificate](../src/Ledger/Certificate.hs) uses the existing SHA-256 journal and Ed25519 from Crypton. The signature authenticates a frame containing the journal sequence and computed head. The public key is supplied separately to the verification command. Only a successful match between the signed head and the fully replayed journal yields a verified certificate. The [trust model](SECURITY.md) covers fresh checkpoints, signer access, and the role of external anchoring.

[Evidence](../src/Ledger/Evidence.hs) groups timed, non-treasury transfers in a ±24-hour window around a selected payment. The flow search follows time-ordered directed edges and bounds both depth and fan-out. Strongly connected components group wallets with mutually reachable routes. Recent outgoing volume defines weights $w_i$ by counterparty, and $\mathrm{HHI}=\sum_i(w_i/\sum_j w_j)^2$ reports concentration in the sender’s prior payments. The risk scorer’s amount-matched graph walk is a different operation and looks for short, similar-sized cycles at the time a command arrives.

The held-out evaluation varies the seed and synthetic case mix across five generators. It compares confusion matrices across five fixed thresholds, includes benign lookalikes, and reports undefined precision as an empty value. The observed scores and thresholds can be inspected in the browser.

### Design questions

- **Why does a valid signature fail to prove that the file is current?** A file may contain an old but valid checkpoint. The verifier needs the expected latest sequence and digest from an independent source to detect rollback.
- **What distinguishes serializability and linearizability here?** A linearizable history has a legal serial explanation that also respects observed real-time precedence. Mere serial equivalence does not impose that precedence.
- **Why can eight HTTP clients increase tail latency in a system that uses STM?** STM powers the isolated simulation. HTTP writes pass through a per-store synchronization gate and a PostgreSQL checkpoint lock, and queueing contributes to observed response latency.
- **What can a transaction path establish?** It identifies a time-ordered series of related transfers. A wallet can receive and spend fungible funds from multiple sources, so tracing does not assign individual cents to a source without a separate accounting convention.


## The public challenge execution boundary

The guided exhibit offers interactive ordinary transfers using a scoped TypeScript model with `bigint` cents. It illustrates an admissible commit order for the race. The native simulator instead executes actual competing workers through STM, and the PostgreSQL transaction controls durable ordering. These modes are labelled independently in the interface.

The [fixture generator](../demo/ChallengeCases.hs) submits each command to the same `submitTransferAt` transition used by the server. The [parity suite](../web/src/challenge/model.test.ts) compares each observed outcome, error category, receipt identity, pair of postings, and resulting balance over 45 sequences. The Pages build generates the cases before running the comparison. The browser model covers ordinary transfers between opened wallets. The native engine owns schedules, reversals, fraud decisions, synchronization, and persistence.

The fraud case shows Haskell-scored events and the supplied temporal evidence. The stress challenge plays a sampled Haskell trace of 1,363 attempts, including retries and deliberately oversized commands. Playback speed governs browser animation. The journal challenge computes SHA-256 live over Haskell-generated bytes and checks the retained head. Native Ed25519 verification and the external anchoring model are described in [Security](SECURITY.md).

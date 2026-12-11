# Integrity, security, and deployment

## Sign and verify a checkpoint

Generate a new key in an operator-owned directory. The command saves the private key in an owner-only file and prints the filename to stderr. Its stdout contains only the public key.

```bash
cabal run ledgerforge-verify -- keygen > trusted-public.hex
DATABASE_URL=postgresql://127.0.0.1:5432/ledgerforge \
  cabal run ledgerforge-verify -- export ./ledgerforge-private.KEY certificate.json
cabal run ledgerforge-verify -- verify trusted-public.hex certificate.json
```

Replace the placeholder private filename with the emitted filename. Share the trusted public key through a separate authenticated channel. Verify using that file on an independent machine. For browser downloads from the local workspace, start the API with `LEDGERFORGE_SIGNING_KEY_FILE` set to the operator’s key file. The export endpoint enables signing only when the process has that file, and it verifies the PostgreSQL projections before export.

The signed message is UTF-8 `ledgerforge/checkpoint/v1\n<sequence>\n<64-character head digest>`, where each `\n` is one line feed. The verifier checks Ed25519 with the separately supplied key, verifies every SHA-256 link over its original bytes, replays each event, reconciles postings, and compares the recovered sequence and digest with the signed checkpoint.

| Layer | What an operator can check |
| --- | --- |
| SHA-256 links | A chain can be checked against a retained head for missing, modified, duplicated, or reordered records. |
| Ed25519 checkpoint | A trusted key authenticates a particular sequence and head. A database writer with no access to the signing key cannot sign a rewritten history. |
| Independent anchoring | An independent party can retain the latest accepted head or publish it to a transparency log. This is the mechanism for detecting rollback to an older signed head or conflicting signed heads. |

Use a separate key per journal. The command checks a supplied certificate at one point in its history. Independent external anchoring and key rotation are operator concerns. A signing process can attest to a rewritten database if the rewrite takes place before signing and survives its local checks.

## Deployment boundary

The GitHub Pages site serves synthetic Haskell-generated fixtures. Three challenges compute ordinary transfers locally with integer cents and ephemeral state. The investigation and workload are recorded Haskell results. In the journal challenge, Web Crypto recomputes SHA-256 over the stored payload bytes and checks the generated checkpoint. The site makes no application API requests and carries no connection string, signing key, or operator data.

The narrow WebAssembly candidate is the pure `Ledger.Core` target and its `Types` and `Fraud` dependencies. The existing Cabal library also links PostgreSQL. A reproducible browser build would need a separate target, a pinned `wasm32-wasi-ghc` toolchain and browser runtime integration. The release uses a small educational transfer model with fixtures that compare each receipt, error, posting pair, and balance against the Haskell implementation. [GHC WebAssembly guide](https://ghc.gitlab.haskell.org/ghc/doc/users_guide/wasm.html)

The local workspace uses same-origin HTTP, loopback publishing, SQL parameters, a body limit, bounded command identities, and integer minor units. Docker Compose’s trust-authenticated database is internal to the project network. Authentication, authorization and operator identity management belong at the boundary of any multi-user deployment.

The API serializes durable writes on the database checkpoint and uses separate transactions for read requests. Journal and projections commit atomically. A signed export or explicit verification re-reads the complete journal and projections. SSE polls the committed head to discover changes from another process. Full history, export size, and verification time grow with the journal. The lab admits one workload per process, with at most 10,000 base commands, 32 workers, and a 15-minute limit on configured pacing. A completed run stays in process and can be exported.

## Dependency and input review

The release scan queried OSV for 170 resolved Hackage packages and compiler libraries. It returned [HSEC-2023-0007](https://osv.dev/vulnerability/HSEC-2023-0007) for GHC’s `base` package. LedgerForge parses payment text as bounded ASCII decimal cents and does not call the affected `Numeric.readFloat` path. JSON configuration is decoded into bounded integers and validated before use. `npm audit` returned zero known vulnerabilities for the installed frontend graph at the time of the review. The build also pins Cabal 3.18.2.0, after checking the fix for [HSEC-2026-0006](https://osv.dev/vulnerability/HSEC-2026-0006). Docker verifies the upstream Cabal archive digest. Advisory results cover known issues in the scanned versions.

The suite covers duplicate IDs, conflicting payloads, atomic overdraft rejection, cross-store contention, downtime around a scheduled payment, restart replay, changed journal bytes, incorrect signing keys, and malformed journal copies. Automated accessibility checks run in both themes. The demo and PostgreSQL browser workflows are separate so accidental public API requests are caught.

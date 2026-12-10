# LedgerForge

**A functional, event-sourced payment ledger and explainable transaction-risk sandbox, written in Haskell.**

LedgerForge simulates a small financial network. Its pure domain model validates payments, posts both sides of each transfer, prevents duplicate charges, and reconstructs state from an ordered event journal. A terminal interface and a standalone HTML report expose the results.

## Quick start

Install GHC and Cabal (for macOS, Linux or Windows, see https://www.haskell.org/ghcup/). Open a terminal in this directory:

```sh
cabal update
cabal build
cabal test --test-show-details=direct
cabal run ledgerforge -- --demo
cabal run ledgerforge -- --report
```

Open `ledger-report.html` in your browser. Start the interactive sandbox with `cabal run ledgerforge`. Use `--empty` to begin with just the fictional funding treasury.

```text
ledger> accounts
ledger> open startup
ledger> send funding-001 treasury startup 20000.00
ledger> send payment-001 startup vendor 9800.00
ledger> send payment-001 startup vendor 9800.00
ledger> send payment-001 startup vendor 9800.01
ledger> send payment-002 startup vendor 999999.00
ledger> risk
ledger> audit
ledger> report
ledger> quit
```

The second identical payment returns the original receipt without debiting twice; the changed payload and overdraft are rejected. The report includes the current session's account balances, transaction log, risk labels, and audit result.

## Architecture

```text
Terminal / HTML report
          |
          v
Pure domain model: Transfer -> Ledger -> Either LedgerError (Ledger, Receipt)
          |
          +--> Exact integer money (minor units)
          +--> Validation and idempotency index
          +--> Paired balance updates
          +--> Deterministic risk rules
          +--> Append-only in-memory event journal
                          |
                          v
                 Replay / integrity audit
```

| Module | Responsibility |
|---|---|
| `Ledger.Core` | Private ledger state, money, transfers, typed errors, risk rules, replay |
| `Ledger.Demo` | Synthetic funding and transactions |
| `Ledger.Report` | Self-contained HTML/CSS dashboard rendered by Haskell |
| `app/Main.hs` | Interactive commands and demo/report entry points |
| `test/Spec.hs` | Assertions and a 1,116-case exhaustive small-input grid |

## Why Haskell?

- `newtype Money`, `AccountId`, and `TxId` separate concepts that might otherwise all be strings or numbers.
- `Either LedgerError` makes expected failures explicit rather than throwing exceptions in business logic.
- Immutable ledger values mean a rejected payment cannot leave a partially updated balance.
- `foldM` reconstructs a ledger by applying events sequentially, stopping on errors.
- `Integer` cents avoid binary floating-point rounding and fixed-width overflow.

For every successful transfer of `x` cents from A to B, the new balances are `A - x` and `B + x`. Their sum is unchanged. Opening an account adds zero. Together these preserve the fixed total of $1,000,000. An audit independently replays the journal and compares reconstructed state to current state, verifies conservation, and checks that balances are nonnegative. This is an internal consistency check, not cryptographic tamper evidence.

## Explainable risk signals

| Signal | Rule | Score |
|---|---|---:|
| LargeTransfer | Amount at least $10,000 | 45 |
| NearThreshold | Amount from $9,000 up to but not including $10,000 | 30 |
| RecentOutgoingActivity | At least three outgoing payments in the previous ten globally posted transfers | 35 |
| NewRecipient | Sender has never paid this recipient before | 20 |

Scores are capped at 100. LOW = 0–29, REVIEW = 30–59, HIGH = 60–100. Treasury funding is excluded from risk scoring. These are arbitrary demonstration rules, not calibrated probabilities, legal thresholds, or validated fraud indicators. High-risk payments are flagged for hypothetical review, not blocked.

## Make it your own

If you are new to Haskell, follow this sequence:

1. Run the demo and tests. Read the `Transfer`, `LedgerError`, and `Ledger` declarations.
2. Trace `submitTransfer` and predict the two account balances after a payment.
3. Add your own risk rule, such as a repeated payment amount to the same recipient, with a corresponding test.
4. Add a `statement ACCOUNT` command that selects payments involving one account using `filter`.
5. Commit your own changes and verify that CI passes. You should be able to explain how the pure core, `Either`, and replay work before describing the project in an interview.

## Limitations

This is a learning prototype, not a bank or production payment processor. State is in-memory and is lost when the session closes. The treasury represents synthetic money; there is no external payment integration, currency conversion, user authentication, database, cryptographic audit trail, concurrent transaction processing, or trained fraud model. The report is a static snapshot. The current source was reviewed but not compiled in its generation environment because GHC/Cabal were unavailable and network installation failed. The included CI workflow is intended to provide compiler and test verification when pushed to GitHub.

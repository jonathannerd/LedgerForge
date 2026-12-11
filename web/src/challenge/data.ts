import { Activity, ArrowLeftRight, Fingerprint, GitFork, Repeat2, Zap } from 'lucide-react'

const source = 'https://github.com/jonathannerd/LedgerForge/blob/main'

export const challenges = [
  {
    id: 'double-spend', title: 'Double spending', icon: Zap, tone: 'lavender', question: 'Can two payments spend the same balance?',
    intro: 'Two requests arrive together. Each asks for $80 from a wallet with $100. Let them compete for the available funds.',
    mode: 'Browser model · checked against Haskell', dashboard: 'lab', destination: 'Simulation lab',
    why: 'If two requests read the same $100 before either writes, each can think it has enough. The first successful commit leaves $20. Every following request must check that new balance.',
    technical: 'The browser steps through a possible serial order. In the Haskell simulator, STM retries a transaction if another worker changes the snapshot it read. PostgreSQL serializes durable writes on the checkpoint row. The bounded tests search for an order that explains the observed outcomes and respects requests that completed before others started.',
    file: source + '/src/Ledger/Journal.hs#L114-L124',
    code: `transact :: Runtime -> (Ledger -> Either e (Ledger, a)) -> STM (Either e a)
transact (Runtime var) command = do
  current <- readTVar var
  case transition command current of
    Left err -> pure (Left err)
    Right (next, result) -> do
      when (snapshotCount next > snapshotCount current) (writeTVar var next)
      pure (Right result)`,
  },
  {
    id: 'duplicate', title: 'Duplicate payment', icon: Repeat2, tone: 'blue', question: 'What happens when the receipt never arrives?',
    intro: 'A payment can succeed even when the connection drops before the client sees the reply. Send one, lose the reply, then retry.',
    mode: 'Browser model · checked against Haskell', dashboard: 'transactions', destination: 'Transaction history',
    why: 'A key identifies one payment intent. Matching requests return the same receipt and create no extra posting. Changing the amount under that key conflicts with the original payment.',
    technical: 'The production ledger indexes receipts by transaction ID and compares the complete transfer payload before accepting an exact retry. This decision uses immutable inputs and applies even after another command changes the available balance.',
    file: source + '/src/Ledger/Core.hs#L226-L236',
    code: `submitWith at t l = case M.lookup tid (indexed l) of
  Just (Direct, r) | transfer r == t -> Right (l, r)
  Just _ -> conflict
  Nothing | M.member tid (schedules l) -> conflict`,
  },
  {
    id: 'conservation', title: 'Conservation of money', icon: ArrowLeftRight, tone: 'green', question: 'Can money move without changing the total?',
    intro: 'Move funds between three wallets. Compare the total before and after each transfer, then try a payment the ledger should refuse.',
    mode: 'Browser model · checked against Haskell', dashboard: 'journal', destination: 'Event journal',
    why: 'Moving $15 takes $15 from one wallet and adds $15 to another. The total stays the same. A rejected transfer leaves both wallets untouched.',
    technical: 'Wallets use exact integer minor units. A successful transfer builds two postings from one positive quantity. The credit subtracts from the sending asset wallet and the matching debit adds to the receiving wallet. The accounting test sums signed postings and checks every wallet stays nonnegative.',
    file: source + '/src/Ledger/Core.hs#L63-L71',
    code: `postings (EntryPair debited credited quantity) =
  [Posting debited Debit value, Posting credited Credit value]
  where value = amountMoney quantity

postingDelta :: Posting -> Integer
postingDelta (Posting _ Debit value) = minorUnits value
postingDelta (Posting _ Credit value) = negate (minorUnits value)`,
  },
  {
    id: 'follow', title: 'Follow the money', icon: GitFork, tone: 'purple', question: 'Which payment would you investigate?',
    intro: 'Four payments connect three businesses. Follow the routes and timestamps, choose a payment, then compare your judgment with the risk engine.',
    mode: 'Recorded Haskell transactions and signals', dashboard: 'fraud', destination: 'Fraud investigation',
    why: 'A loop can make funds move through several businesses and return to where they started. Loops, bursts, and unusually large payments are reasons to review activity. Legitimate transactions can have the same patterns.',
    technical: 'The scorer uses bounded breadth-first search over recent, similarly sized directed edges. It measures velocity in rolling windows and compares amounts with the median and median absolute deviation. Investigation evidence separately reports time-ordered paths and counterparty concentration (HHI).',
    file: source + '/src/Ledger/Fraud.hs#L85-L99',
    code: `closesCycle :: UTCTime -> Integer -> AccountId -> AccountId -> RiskBook -> Bool
closesCycle now value start target book = walk (3 :: Int) (S.singleton start) (S.singleton start)
  where
    walk 0 _ _ = False
    walk depth seen wave
      | S.null wave = False
      | S.member target next = True
      | otherwise = walk (depth - 1) (seen \`S.union\` next) next`,
  },
  {
    id: 'rewrite', title: 'Rewrite history', icon: Fingerprint, tone: 'rose', question: 'Would anyone notice if a past payment changed?',
    intro: 'Edit a copy of a five-record journal. Verify it against the original checkpoint and see which record breaks the chain.',
    mode: 'Live Web Crypto · Haskell-generated journal', dashboard: 'assurance', destination: 'Ledger verification',
    why: 'Each record’s digital fingerprint depends on its exact contents and the previous fingerprint. Editing or moving a record breaks a link. The retained checkpoint also exposes a missing end of the journal.',
    technical: 'The browser recomputes SHA-256 over the same domain-separated byte framing as the Haskell verifier. The full app can additionally sign a checkpoint with Ed25519. A recipient needs a separately trusted public key to authenticate the signer and a separately retained latest head to detect rollback.',
    file: source + '/src/Ledger/Journal.hs#L81-L90',
    code: `  unless (n == snapshotCount s + 1) (Left (prefix ++ "is out of sequence"))
  unless (parent == snapshotHash s) (Left (prefix ++ "has the wrong parent"))
  unless (claimed == digest n parent bytes) (Left (prefix ++ "has an invalid SHA-256 digest"))`,
  },
  {
    id: 'stress', title: 'Stress test the system', icon: Activity, tone: 'orange', question: 'Do the invariants survive a busy payment network?',
    intro: 'Replay a 1,200-payment workload with duplicate requests, oversized payments, and suspicious traffic mixed in.',
    mode: 'Recorded Haskell workload · playback', dashboard: 'lab', destination: 'Simulation lab',
    why: 'The engine gives every request an outcome. Committed payments move money, retries reuse a receipt, and rejections leave balances alone. A final replay checks the recorded ledger.',
    technical: 'This trace contains sampled prefixes of a deterministic Haskell run. The full simulation lab uses concurrent STM workers and separately measures throughput and latency on the host. Throughput counts completed requests per second. Latency measures how long each request took.',
    file: source + '/src/Ledger/Simulation.hs#L289-L295',
    code: `      outcome <- atomically $ transact (runtime run) $ \\ledger -> do
        (next, receipt) <- submitTransferAt (effectiveTime ledger stamp) t ledger
        pure (next, (eventCount next > eventCount ledger, receipt))`,
  },
] as const

export type Challenge = typeof challenges[number]
export type ChallengeId = Challenge['id']

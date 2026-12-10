{-# LANGUAGE OverloadedStrings #-}

module Engine (verifyEngine) where

import Control.Concurrent.Async (mapConcurrently, replicateConcurrently)
import Control.Concurrent.STM (atomically)
import Control.Monad (foldM, unless)
import qualified Data.ByteString.Char8 as C
import Data.Either (isLeft, isRight)
import Data.Time (UTCTime, addUTCTime)
import Ledger.Core
import Ledger.Journal
import Ledger.Simulation
import System.Exit (die)
import Test.QuickCheck hiding (classify, replay)

at :: UTCTime
at = read "2026-01-01 12:00:00 UTC"

alice, bob :: AccountId
alice = AccountId "alice"
bob = AccountId "bob"

tx :: String -> AccountId -> AccountId -> Integer -> Transfer
tx tid a b n = Transfer (TxId tid) a b (cents n)

funded :: Integer -> Either LedgerError Ledger
funded quantity = do
  a <- openAccountAt at alice initialLedger
  b <- openAccountAt at bob a
  fst <$> submitTransferAt at (tx "fund" treasury alice quantity) b

check :: String -> Bool -> IO ()
check title ok = unless ok (die ("FAIL " ++ title))

right :: Show e => Either e a -> IO a
right = either (die . show) pure

verifyEngine :: IO ()
verifyEngine = do
  ledger <- right (funded 1000)
  (paid, receipt) <- right (submitTransferAt at (tx "charge" alice bob 800) ledger)
  (reversed, reversal) <- right (reverseTransfer at (TxId "charge") (TxId "undo") paid)
  check "reversal compensates without rewriting original" (accounts reversed == accounts ledger
    && transferReceipt (TxId "charge") reversed == Just receipt && audit reversed == Right ())
  check "reversal retries have the original receipt" (reverseTransfer (addUTCTime 5 at)
    (TxId "charge") (TxId "undo") reversed == Right (reversed, reversal))
  check "second reversal rejected" (reverseTransfer at (TxId "charge") (TxId "different") reversed
    == Left (AlreadyReversed (TxId "undo")))
  spent <- fst <$> right (submitTransferAt at (tx "spent" bob treasury 800) paid)
  check "reversal cannot overdraw current recipient" (reverseTransfer at (TxId "charge") (TxId "undo") spent
    == Left (InsufficientFunds (cents 0)))
  let due = addUTCTime 20 at
      t = tx "scheduled" alice bob 800
      s = Schedule t due
  (planned, _) <- right (planPayment at s ledger)
  check "scheduled funds are not reserved" (accounts planned == accounts ledger)
  check "scheduled ID cannot be reused by direct payment" (submitTransferAt at t planned
    == Left (ConflictingTransactionId (TxId "scheduled")))
  check "schedule cannot execute prematurely" (executePayment at (TxId "scheduled") planned
    == Left (ScheduleNotDue (TxId "scheduled")))
  (settled, status) <- right (executePayment due (TxId "scheduled") planned)
  check "schedule settles once" (executePayment due (TxId "scheduled") settled == Right (settled, status))
  let secondDue = addUTCTime 20 due
  (planFailure, _) <- right (planPayment due (Schedule (tx "too-big" alice bob 1001) secondDue) settled)
  (rejectedLedger, rejectedState) <- right (executePayment secondDue (TxId "too-big") planFailure)
  check "scheduled insufficient funds is a terminal journal event" (rejectedState == Rejected (InsufficientFunds (cents 200))
    && audit rejectedLedger == Right () && accounts rejectedLedger == accounts settled)

  snapshot <- fst <$> right (transition (const (Right (rejectedLedger, ()) :: Either LedgerError (Ledger, ()))) emptySnapshot)
  check "SHA-256 journal and postings verify" (verifyJournal snapshot == Right ())
  case entriesAfter 0 snapshot of
    e : next : _ -> do
      let row entry bytes = (sequenceNumber entry, previousHash entry, entryHash entry, bytes)
      check "changed bytes are detected" (isLeft (acceptStored emptySnapshot (row e (payload e <> C.singleton ' '))))
      check "deleted or reordered events are detected" (isLeft (acceptStored emptySnapshot (row next (payload next))))
    _ -> die "Expected at least two journal entries"

  initial <- fst <$> right (transition (const ((\l -> (l, ())) <$> funded 100)) emptySnapshot)
  engine <- newRuntime initial
  winners <- mapConcurrently (\n -> atomically (transact engine (submitTransferAt at (tx ("race-" ++ show n) alice bob 10))))
    [1 :: Int .. 150]
  check "STM contention cannot double spend" (length (filter isRight winners) == 10)
  retries <- replicateConcurrently 80 $ atomically (transact engine (submitTransferAt at (tx "race-1" alice bob 10)))
  after <- atomically (readRuntime engine)
  let agreed = case retries of
        first : rest -> all (== first) rest
        [] -> False
  check "concurrent retries do not append events" (agreed && snapshotCount after == snapshotCount initial + 10
    && verifyJournal after == Right ())
  retryEngine <- newRuntime initial
  succeed <- replicateConcurrently 100 $ atomically (transact retryEngine (submitTransferAt at (tx "same" alice bob 25)))
  retrySnapshot <- atomically (readRuntime retryEngine)
  check "duplicate race posts exactly once" (all isRight succeed && snapshotCount retrySnapshot == snapshotCount initial + 1)

  metrics' <- right (workloadEvaluation at)
  check "labelled reference detects some synthetic fraud and exposes error counts" (truePositive metrics' > 0
    && truePositive metrics' + trueNegative metrics' + falsePositive metrics' + falseNegative metrics' == 240)
  result <- quickCheckWithResult stdArgs {maxSuccess = 300} randomized
  check "randomized financial invariants" (isSuccess result)

randomized :: [(Bool, Integer)] -> Property
randomized attempts' = case funded 100000 of
  Left e -> counterexample (show e) False
  Right initial -> case foldM run initial (zip [1 :: Int ..] attempts') of
    Left e -> counterexample e False
    Right l -> conjoin
      [ audit l === Right ()
      , replay (history l) === Right l
      , totalBalance initialLedger === totalBalance l
      , property (all ((>= cents 0) . snd) (accounts l))
      , property (all (\entry -> null entry || sum (map postingDelta entry) == 0)
          (map eventPostings (history l)))
      ]
  where
    run l (n, (forward, size)) =
      let (a,b) = if forward then (alice,bob) else (bob,alice)
          stamp = addUTCTime (fromIntegral n) at
          t = tx (show n) a b (size * 1000)
      in case submitTransferAt stamp t l of
        Left (InsufficientFunds _) -> Right l
        Left NonPositiveAmount -> Right l
        Left other -> Left (show other)
        Right (next,r)
          | submitTransferAt stamp t next == Right (next,r) && eventCount next == eventCount l + 1 -> Right next
          | otherwise -> Left "Retry altered the ledger"

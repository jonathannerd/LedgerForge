{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TupleSections #-}

module Ledger.Store
  ( Store, StoreException(..), openStore, openStoreInSchema, readSnapshot, verifyStorage
  , commit, commitSnapshot, seedIfEmpty, awaitPublished
  ) where

import Control.Concurrent.MVar
import Control.Concurrent.STM (atomically, check, orElse, readTVar, registerDelay)
import Control.Exception (Exception, bracket, throwIO)
import Control.Monad (foldM, forM_, unless, void, when)
import Data.Aeson (encode)
import qualified Data.ByteString as B
import qualified Data.ByteString.Lazy as L
import Data.FileEmbed (embedFile)
import qualified Data.Map.Strict as M
import qualified Data.Set as S
import Data.Time (UTCTime)
import Database.PostgreSQL.Simple hiding (commit)
import Database.PostgreSQL.Simple.Types (Identifier, Query(..))
import Ledger.Core
import Ledger.Journal

data Store = Store !B.ByteString !(Maybe Identifier) !(MVar ()) !Runtime
newtype StoreException = StoreException String deriving (Show)
instance Exception StoreException

openStore :: B.ByteString -> IO Store
openStore dsn = initialize dsn Nothing

openStoreInSchema :: B.ByteString -> Identifier -> IO Store
openStoreInSchema dsn schema = initialize dsn (Just schema)

initialize :: B.ByteString -> Maybe Identifier -> IO Store
initialize dsn schema = do
  store <- Store dsn schema <$> newMVar () <*> newRuntime emptySnapshot
  withDatabase store $ \connection _ -> withTransaction connection $ do
    _ <- query_ connection "SELECT 1::integer FROM pg_advisory_xact_lock(671592734013)" :: IO [Only Int]
    void $ execute_ connection "CREATE TABLE IF NOT EXISTS ledger_schema_version (version integer PRIMARY KEY)"
    versions <- query_ connection "SELECT version FROM ledger_schema_version" :: IO [Only Int]
    case versions of
      [] -> do
        void $ execute_ connection (Query $(embedFile "migrations/001_initial.sql"))
        void $ execute_ connection "INSERT INTO ledger_schema_version VALUES (1)"
      [Only 1] -> pure ()
      _ -> throwIO (StoreException "Unsupported database schema version")
  _ <- verifyStorage store
  pure store

withDatabase :: Store -> (Connection -> Runtime -> IO a) -> IO a
withDatabase (Store dsn schema gate runtime) action = withMVar gate $ \_ ->
  bracket (connectPostgreSQL dsn) close $ \connection -> do
    forM_ schema $ \name -> void (execute connection "SET search_path TO ?" (Only name))
    action connection runtime

fromCheck :: Either String a -> IO a
fromCheck = either (throwIO . StoreException) pure

loadToHead :: Connection -> Bool -> Snapshot -> IO Snapshot
loadToHead connection useLock cached = do
  heads <- query_ connection (if useLock then lockedHead else plainHead)
  (n, digest) <- case heads of
    [(count, Binary checkpoint)] -> pure (count, checkpoint)
    _ -> throwIO (StoreException "Journal checkpoint missing")
  let start = snapshotCount cached
  when (n < start) (throwIO (StoreException "Journal checkpoint went backwards"))
  rows <- query connection
    "SELECT sequence, previous_hash, digest, payload FROM ledger_events WHERE sequence > ? AND sequence <= ? ORDER BY sequence"
    (start, n)
  next <- fromCheck $ foldM (\s (seqNo, Binary parent, Binary claimed, Binary bytes) ->
    acceptStored s (seqNo, parent, claimed, bytes)) cached rows
  unless (snapshotCount next == n && snapshotHash next == digest) $
    throwIO (StoreException "Journal disagrees with its committed checkpoint")
  pure next
  where
    plainHead = "SELECT head_sequence, head_hash FROM ledger_control WHERE singleton"
    lockedHead = "SELECT head_sequence, head_hash FROM ledger_control WHERE singleton FOR UPDATE"

readSnapshot :: Store -> IO Snapshot
readSnapshot store = withDatabase store $ \connection runtime -> do
  cached <- atomically (readRuntime runtime)
  next <- loadToHead connection False cached
  atomically (publish runtime next)
  pure next

verifyStorage :: Store -> IO Snapshot
verifyStorage store = withDatabase store $ \connection runtime -> do
  verified <- withTransaction connection $ do
    snapshot <- loadToHead connection True emptySnapshot
    counts <- query_ connection "SELECT count(*) FROM ledger_events"
    unless (counts == [Only (snapshotCount snapshot)]) $
      throwIO (StoreException "Uncommitted rows are present in the journal")
    fromCheck (verifyAccounting (snapshotLedger snapshot))
    verifyProjections connection snapshot
    pure snapshot
  atomically (publish runtime verified)
  pure verified

verifyProjections :: Connection -> Snapshot -> IO ()
verifyProjections connection s = do
  accountRows <- query_ connection "SELECT account_id, balance_minor::text FROM ledger_accounts"
  paymentRows <- query_ connection "SELECT payment_id, sender, recipient, amount_minor::text, journal_sequence, reverses FROM ledger_payments"
  alertRows <- query_ connection "SELECT payment_id, score, signals FROM ledger_alerts"
  scheduleRows <- query_ connection "SELECT payment_id, status, planned_sequence, finished_sequence FROM ledger_schedules"
  match "accounts" accountRows [(a, minor m) | (AccountId a, m) <- accounts (snapshotLedger s)]
  match "payments" paymentRows
    [(tid, source, target, minor (amount t), sequenceNumber e, reversedId (entryEvent e))
    | (e, r) <- receipts, let t = transfer r, let TxId tid = transactionId t,
      let AccountId source = sender t, let AccountId target = recipient t]
  match "fraud alerts" alertRows
    [(tid, riskScore (flags r), signals r) | (_, r) <- receipts, riskScore (flags r) >= 30,
      let TxId tid = transactionId (transfer r)]
  match "schedules" scheduleRows
    [(tid, statusText status, sequenceNumber e, M.lookup tid finishes)
    | e <- allEntries, PaymentScheduled _ schedule <- [entryEvent e],
      let txId@(TxId tid) = transactionId (scheduledTransfer schedule),
      Just status <- [M.lookup txId scheduleStatuses]]
  where
    allEntries = entriesAfter 0 s
    receipts = [(e, r) | e <- allEntries, Just r <- [eventReceipt (entryEvent e)]]
    scheduleStatuses = M.fromList [(transactionId (scheduledTransfer plan), status) | (plan, status) <- scheduledPayments (snapshotLedger s)]
    finishes = M.fromList [(t, sequenceNumber e) | e <- allEntries, Just t <- [finishedSchedule (entryEvent e)]]
    match label actual expected = unless (S.fromList actual == S.fromList expected) $
      throwIO (StoreException ("Projection disagrees with journal: " ++ label))
    minor = show . minorUnits

commit :: Store -> (UTCTime -> Ledger -> Either LedgerError (Ledger, a)) -> IO (Either LedgerError a)
commit store command = fmap snd <$> commitSnapshot store command

-- Reuse the exact committed snapshot when building a command response.
commitSnapshot :: Store -> (UTCTime -> Ledger -> Either LedgerError (Ledger, a)) -> IO (Either LedgerError (Snapshot, a))
commitSnapshot store command = update store (\at current -> transition (command at) current)

-- The demo seed must not overwrite a real journal or be applied twice.
seedIfEmpty :: Store -> (UTCTime -> Ledger -> Either LedgerError Ledger) -> IO (Either LedgerError ())
seedIfEmpty store seed = fmap snd <$> update store (\at current ->
  if snapshotCount current == 0
    then transition (\ledger -> (, ()) <$> seed at ledger) current
    else Right (current, ()))

update :: Store -> (UTCTime -> Snapshot -> Either LedgerError (Snapshot, a)) -> IO (Either LedgerError (Snapshot, a))
update store decide = withDatabase store $ \connection runtime -> do
  cached <- atomically (readRuntime runtime)
  (committed, result) <- withTransaction connection $ do
    current <- loadToHead connection True cached
    times <- query_ connection "SELECT clock_timestamp()"
    now <- case times of
      [Only at] -> pure (effectiveTime (snapshotLedger current) at)
      _ -> throwIO (StoreException "Database clock unavailable")
    case decide now current of
      Left err -> pure (current, Left err)
      Right (next, receipt) -> do
        let appended = entriesAfter (snapshotCount current) next
        mapM_ (persist connection) appended
        unless (null appended) $ void $ execute connection
          "UPDATE ledger_control SET head_sequence = ?, head_hash = ? WHERE singleton"
          (snapshotCount next, Binary (snapshotHash next))
        pure (next, Right receipt)
  atomically (publish runtime committed)
  pure ((committed,) <$> result)

persist :: Connection -> Entry -> IO ()
persist connection e = do
  void $ execute connection "INSERT INTO ledger_events VALUES (?, ?, ?, ?)"
    (n, Binary (previousHash e), Binary (entryHash e), Binary (payload e))
  case event of
    AccountOpened a -> insertAccount a
    AccountOpenedAt _ a -> insertAccount a
    PaymentScheduled _ s -> void $ execute connection
      "INSERT INTO ledger_schedules (payment_id, planned_sequence, status) VALUES (?, ?, 'pending')"
      (txText (transactionId (scheduledTransfer s)), n)
    ScheduledTransferRejected _ tid _ -> finish (txText tid) "rejected"
    _ -> pure ()
  forM_ (eventReceipt event) $ \r -> do
    let t = transfer r
        tid = txText (transactionId t)
    forM_ (eventPostings event) $ \p -> case postingAccount p of
      Wallet (AccountId a) -> void $ execute connection
        "UPDATE ledger_accounts SET balance_minor = balance_minor + ? WHERE account_id = ?" (postingDelta p, a)
      IssuanceEquity -> pure ()
    let AccountId source = sender t
        AccountId target = recipient t
    void $ execute connection "INSERT INTO ledger_payments VALUES (?, ?, ?, ?, ?, ?)"
      (tid, source, target, minorUnits (amount t), n, reversedId event)
    when (riskScore (flags r) >= 30) $ void $ execute connection
      "INSERT INTO ledger_alerts VALUES (?, ?, ?)" (tid, riskScore (flags r), signals r)
    forM_ [tid | ScheduledTransferPosted _ _ <- [event]] (\paid -> finish paid "paid")
  where
    n = sequenceNumber e
    event = entryEvent e
    insertAccount (AccountId a) = void $ execute connection "INSERT INTO ledger_accounts VALUES (?, 0)" (Only a)
    finish :: String -> String -> IO ()
    finish tid status = void $ execute connection
      "UPDATE ledger_schedules SET status = ?, finished_sequence = ? WHERE payment_id = ?"
      (status, n, tid)

signals :: Receipt -> Binary B.ByteString
signals = Binary . L.toStrict . encode . flags

txText :: TxId -> String
txText (TxId tid) = tid

reversedId :: Event -> Maybe String
reversedId (TransferReversed _ original _) = Just (txText original)
reversedId _ = Nothing

finishedSchedule :: Event -> Maybe String
finishedSchedule (ScheduledTransferPosted _ r) = Just (txText (transactionId (transfer r)))
finishedSchedule (ScheduledTransferRejected _ tid _) = Just (txText tid)
finishedSchedule _ = Nothing

statusText :: ScheduleStatus -> String
statusText Pending = "pending"
statusText (Paid _) = "paid"
statusText (Rejected _) = "rejected"

awaitPublished :: Store -> Int -> IO ()
awaitPublished (Store _ _ _ runtime) n = do
  timer <- registerDelay 2000000
  atomically $ (readRuntime runtime >>= check . (> n) . snapshotCount)
    `orElse` (readTVar timer >>= check)

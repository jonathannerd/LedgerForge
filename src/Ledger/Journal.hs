{-# LANGUAGE OverloadedStrings #-}

module Ledger.Journal
  ( Entry(..), genesisHash, Snapshot, emptySnapshot, snapshotLedger, snapshotCount
  , snapshotHash, entriesAfter, entriesBefore, entryAt, ledgerAt, transition, acceptStored, verifyJournal
  , Runtime, newRuntime, readRuntime, publish, transact
  ) where

import Control.Concurrent.STM
import Control.Monad (foldM, unless, when)
import Crypto.Hash (Digest, SHA256, hash)
import Data.Aeson (eitherDecodeStrict', encode)
import qualified Data.ByteString as B
import qualified Data.ByteString.Char8 as C
import qualified Data.ByteString.Lazy as L
import qualified Data.Foldable as F
import qualified Data.Sequence as Q
import Ledger.Core

data Entry = Entry
  { sequenceNumber :: !Int
  , previousHash :: !B.ByteString
  , entryHash :: !B.ByteString
  , payload :: !B.ByteString
  , entryEvent :: !Event
  } deriving (Eq, Show)

data Snapshot = Snapshot
  { snapshotLedger :: !Ledger
  , snapshotHash :: !B.ByteString
  , entries :: !(Q.Seq Entry)
  } deriving (Eq, Show)

genesisHash :: B.ByteString
genesisHash = C.replicate 64 '0'

emptySnapshot :: Snapshot
emptySnapshot = Snapshot initialLedger genesisHash Q.empty

snapshotCount :: Snapshot -> Int
snapshotCount = Q.length . entries

entriesAfter :: Int -> Snapshot -> [Entry]
entriesAfter n = F.toList . Q.drop n . entries

entriesBefore :: Int -> Snapshot -> [Entry]
entriesBefore n = newest . Q.take (max 1 n - 1) . entries
  where
    newest xs = case Q.viewr xs of
      Q.EmptyR -> []
      rest Q.:> entry -> entry : newest rest

entryAt :: Int -> Snapshot -> Maybe Entry
entryAt n = Q.lookup (n - 1) . entries

ledgerAt :: Int -> Snapshot -> Either String Ledger
ledgerAt n snapshot
  | n < 0 || n > snapshotCount snapshot = Left "Event sequence is outside this journal"
  | n == snapshotCount snapshot = Right (snapshotLedger snapshot)
  | otherwise = replay (map entryEvent (F.toList (Q.take n (entries snapshot))))

digest :: Int -> B.ByteString -> B.ByteString -> B.ByteString
digest n parent bytes = C.pack $ show
  (hash (C.concat ["ledgerforge/event/v1\n", C.pack (show n), "\n", parent, "\n", bytes]) :: Digest SHA256)

appendEntry :: Ledger -> Entry -> Snapshot -> Snapshot
appendEntry l e s = Snapshot l (entryHash e) (entries s Q.|> e)

transition :: (Ledger -> Either e (Ledger, a)) -> Snapshot -> Either e (Snapshot, a)
transition command s = do
  (next, result) <- command (snapshotLedger s)
  let encoded = F.foldl' seal s (eventsAfter (snapshotCount s) next)
      seal accumulated event = appendEntry next entry accumulated
        where
          n = snapshotCount accumulated + 1
          parent = snapshotHash accumulated
          bytes = L.toStrict (encode event)
          entry = Entry n parent (digest n parent bytes) bytes event
  pure (encoded, result)

acceptStored :: Snapshot -> (Int, B.ByteString, B.ByteString, B.ByteString) -> Either String Snapshot
acceptStored s (n, parent, claimed, bytes) = do
  let prefix = "Journal event " ++ show n ++ " "
  unless (n == snapshotCount s + 1) (Left (prefix ++ "is out of sequence"))
  unless (parent == snapshotHash s) (Left (prefix ++ "has the wrong parent"))
  unless (claimed == digest n parent bytes) (Left (prefix ++ "has an invalid SHA-256 digest"))
  event <- either (Left . ((prefix ++ "cannot decode: ") ++)) Right (eitherDecodeStrict' bytes)
  ledger <- either (Left . (prefix ++)) Right (applyEvent (snapshotLedger s) event)
  pure (appendEntry ledger (Entry n parent claimed bytes event) s)

verifyJournal :: Snapshot -> Either String ()
verifyJournal s = do
  rebuilt <- foldM acceptStored emptySnapshot
    [(sequenceNumber e, previousHash e, entryHash e, payload e) | e <- entriesAfter 0 s]
  unless (rebuilt == s) (Left "Journal replay does not match the state")
  verifyAccounting (snapshotLedger rebuilt)

newtype Runtime = Runtime (TVar Snapshot)

newRuntime :: Snapshot -> IO Runtime
newRuntime = fmap Runtime . newTVarIO

readRuntime :: Runtime -> STM Snapshot
readRuntime (Runtime var) = readTVar var

-- The publisher sees durable state only after the database transaction commits.
publish :: Runtime -> Snapshot -> STM ()
publish (Runtime var) updated = do
  current <- readTVar var
  when (snapshotCount updated > snapshotCount current) (writeTVar var updated)

-- Lab workloads share one STM snapshot. Domain validation runs inside the same
-- transaction as the write and reruns automatically if another worker commits.
transact :: Runtime -> (Ledger -> Either e (Ledger, a)) -> STM (Either e a)
transact (Runtime var) command = do
  current <- readTVar var
  case transition command current of
    Left err -> pure (Left err)
    Right (next, result) -> do
      when (snapshotCount next > snapshotCount current) (writeTVar var next)
      pure (Right result)

{-# LANGUAGE DeriveGeneric #-}

module Ledger.Evidence
  ( Assurance(..), Check(..), assurance, TamperResult(..), tamper
  , Investigation(..), FlowStep(..), investigate
  ) where

import Data.Aeson (ToJSON)
import qualified Data.ByteString.Char8 as C
import Data.Graph (SCC(..), stronglyConnComp)
import Data.List (find, sortOn)
import qualified Data.Map.Strict as M
import Data.Ord (Down(..))
import qualified Data.Set as S
import Data.Time (UTCTime, diffUTCTime)
import GHC.Generics (Generic)
import Ledger.Certificate
import Ledger.Core
import Ledger.Journal

data Check = Check { checkName :: !String, passed :: !Bool, evidence :: !String } deriving (Generic)
instance ToJSON Check

data Assurance = Assurance { sequenceChecked :: !Int, digestChecked :: !String, checks :: ![Check] }
  deriving (Generic)
instance ToJSON Assurance

assurance :: Snapshot -> Maybe (Either String ()) -> Assurance
assurance s projection = Assurance (snapshotCount s) digest $
  [ Check "Money conservation" (totalBalance l == totalBalance initialLedger) (formatMoney (totalBalance l) ++ " across all wallets")
  , Check "Nonnegative balances" (all ((>= cents 0) . snd) (accounts l)) (show (length (accounts l)) ++ " wallet balances inspected")
  , Check "Balanced postings" (all balanced postings) (show (length postings) ++ " posting pairs, including genesis")
  , Check "Unique payment IDs" (length ids == S.size (S.fromList ids)) (show (length ids) ++ " posted payment IDs")
  , checked "Deterministic replay" (audit l) "Replay and posting fold reconcile with the snapshot"
  , checked "Journal chain" (verifyJournal s) "Sequence, SHA-256 links and decoded events verified"
  ] ++ maybe [] (\result -> [checked "PostgreSQL projections" result "Persisted accounts, payments, schedules and alerts reconcile"]) projection
  where
    l = snapshotLedger s
    digest = C.unpack (snapshotHash s)
    ids = [transactionId (transfer r) | e <- history l, Just r <- [eventReceipt e]]
    postings = genesisPostings : [eventPostings e | e <- history l, Just _ <- [eventReceipt e]]
    balanced xs = length xs == 2 && all ((> cents 0) . postingAmount) xs && sum (map postingDelta xs) == 0
    checked name outcome success = either (Check name False) (const (Check name True success)) outcome

data TamperResult = TamperResult
  { alteration :: !String, chainAccepted :: !Bool, explanation :: !String
  , originalRows :: !Int, alteredRows :: !Int
  } deriving (Generic)
instance ToJSON TamperResult

tamper :: String -> Snapshot -> Either String TamperResult
tamper op snapshot = do
  let rows = journalRecords snapshot
  edited <- alterRecords op rows
  let result = do
        restored <- verifyRecords edited
        if snapshotHash restored == snapshotHash snapshot && snapshotCount restored == snapshotCount snapshot
          then Right ()
          else Left "The replayed prefix differs from the retained checkpoint"
  pure $ case result of
    Left problem -> TamperResult op False problem (length rows) (length edited)
    Right () -> TamperResult op True "Every event reconciled to the retained checkpoint" (length rows) (length edited)

data FlowStep = FlowStep
  { flowPayment :: !TxId, flowFrom :: !AccountId, flowTo :: !AccountId
  , flowAmount :: !Money, flowAt :: !UTCTime, flowRisk :: !Int }
  deriving (Generic)
instance ToJSON FlowStep

data Investigation = Investigation
  { incomingPaths :: ![[FlowStep]], outgoingPaths :: ![[FlowStep]], relatedCluster :: ![AccountId]
  , counterpartyCount :: !Int, concentration :: !(Maybe Double), observedTransfers :: !Int
  } deriving (Generic)
instance ToJSON Investigation

-- Ordered paths are evidence of temporal adjacency. They do not attribute
-- fungible dollars to a particular upstream payment.
investigate :: TxId -> Snapshot -> Maybe Investigation
investigate key snapshot = do
  center <- find ((== key) . flowPayment) rows
  let window r = abs (diffUTCTime (flowAt r) (flowAt center)) <= 86400
      relevant = filter window rows
      prior = filter ((< flowAt center) . flowAt) relevant
      after = filter ((> flowAt center) . flowAt) relevant
      back = paths False prior (flowFrom center) (flowAt center)
      forward = paths True after (flowTo center) (flowAt center)
      allFrom = filter (\r -> flowFrom r == flowFrom center) prior
      sums = M.fromListWith (+) [(flowTo r, minorUnits (flowAmount r)) | r <- allFrom]
      total = sum (M.elems sums)
      hhi = if total == 0 then Nothing else Just (fromRational
        (toRational (sum [n*n | n <- M.elems sums]) / toRational (total*total)))
      adjacency = M.fromListWith S.union [(flowFrom r, S.singleton (flowTo r)) | r <- relevant]
      clusters = [xs | CyclicSCC xs <- stronglyConnComp
        [(a, a, S.toList ts) | (a, ts) <- M.toList adjacency]]
      connected = maybe [] id (find (\xs -> flowFrom center `elem` xs || flowTo center `elem` xs) clusters)
  pure (Investigation back forward connected (M.size sums) hhi (length relevant))
  where
    rows = [FlowStep (transactionId t) (sender t) (recipient t) (amount t) at (riskScore (flags r))
          | e <- entriesAfter 0 snapshot, Just r <- [eventReceipt (entryEvent e)], Just at <- [eventTime (entryEvent e)],
            let t = transfer r, sender t /= treasury, recipient t /= treasury]

paths :: Bool -> [FlowStep] -> AccountId -> UTCTime -> [[FlowStep]]
paths forward candidates initial time = take 6 (go 3 (S.singleton initial) initial time)
  where
    next = if forward then flowTo else flowFrom
    here = if forward then flowFrom else flowTo
    order edge = if forward then Left (flowAt edge) else Right (Down (flowAt edge))
    adjacency = M.map (sortOn order) (M.fromListWith (++) [(here r, [r]) | r <- candidates])
    go :: Int -> S.Set AccountId -> AccountId -> UTCTime -> [[FlowStep]]
    go 0 _ _ _ = []
    go depth seen wallet boundary = concatMap extend (take 3 viable)
      where
        viable = [edge | edge <- M.findWithDefault [] wallet adjacency, S.notMember (next edge) seen,
          if forward then flowAt edge > boundary else flowAt edge < boundary]
        extend edge = case go (depth - 1) (S.insert (next edge) seen) (next edge) (flowAt edge) of
          [] -> [[edge]]
          xs -> map (if forward then (edge :) else (++ [edge])) xs

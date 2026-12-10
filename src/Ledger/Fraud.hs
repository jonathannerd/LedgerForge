{-# LANGUAGE DeriveGeneric #-}

module Ledger.Fraud
  ( RiskFlag(..), RiskBook, emptyRiskBook, recordActivity, assessActivity
  , riskWeight, riskExplanation, riskScore, riskLevel
  ) where

import Data.Aeson (FromJSON, ToJSON)
import Data.Foldable (toList)
import Data.List (sort)
import qualified Data.Map.Strict as M
import qualified Data.Sequence as Q
import qualified Data.Set as S
import Data.Time (NominalDiffTime, UTCTime, diffUTCTime)
import GHC.Generics (Generic)
import Ledger.Types

data RiskFlag
  = LargeTransfer | RecentOutgoingActivity | NewRecipient | NearThreshold
  | UnusualAmount | RapidOutgoing | CircularFlow | Consolidation
  deriving (Eq, Show, Generic)
instance ToJSON RiskFlag
instance FromJSON RiskFlag

data Profile = Profile
  { recentAmounts :: !(Q.Seq Integer)
  , priorRecipients :: !(S.Set AccountId)
  , recentOutgoing :: !(Q.Seq UTCTime)
  } deriving (Eq, Show)

data Activity = Activity !UTCTime !AccountId !Integer deriving (Eq, Show)
data Edge = Edge !UTCTime !Integer deriving (Eq, Show)

data RiskBook = RiskBook
  { profiles :: !(M.Map AccountId Profile)
  , incoming :: !(M.Map AccountId (Q.Seq Activity))
  , graph :: !(M.Map AccountId (M.Map AccountId Edge))
  } deriving (Eq, Show)

emptyProfile :: Profile
emptyProfile = Profile Q.empty S.empty Q.empty

emptyRiskBook :: RiskBook
emptyRiskBook = RiskBook M.empty M.empty M.empty

within :: NominalDiffTime -> UTCTime -> UTCTime -> Bool
within window now thenAt = let elapsed = diffUTCTime now thenAt in elapsed >= 0 && elapsed <= window

recordActivity :: UTCTime -> Transfer -> RiskBook -> RiskBook
recordActivity at t book
  | from == treasury || to == treasury = book
  | otherwise = RiskBook
      (M.alter (Just . update . maybe emptyProfile id) from (profiles book))
      (M.alter (Just . appendInbound . maybe Q.empty id) to (incoming book))
      (M.insertWith M.union from (M.singleton to (Edge at value)) (graph book))
  where
    from = sender t
    to = recipient t
    value = minorUnits (amount t)
    appendInbound previous = keepLast 32 $ previous Q.|> Activity at from value
    update p = Profile (keepLast 32 (recentAmounts p Q.|> value))
      (S.insert to (priorRecipients p)) (keepLast 5 (recentOutgoing p Q.|> at))
    keepLast n xs = Q.drop (Q.length xs - n) xs

-- Robust upper-tail test. Use doubled minor units to preserve half-cent
-- medians. The constant 1.4826 scales MAD to a normal-distribution sigma.
unusualAmount :: Integer -> Profile -> Bool
unusualAmount x p = length amounts >= 8 && delta * 20000 > 4 * scale
  where
    amounts = toList (recentAmounts p)
    mid = medianTwice amounts
    delta = 2*x - mid
    spread = medianTwice (map (abs . subtract mid . (2 *)) amounts)
    scale = max (14826 * spread) (10000 * 10000)

medianTwice :: [Integer] -> Integer
medianTwice values = case drop ((n - 1) `div` 2) ordered of
  a : b : _ | even n -> a + b
  a : _ -> 2 * a
  [] -> 0
  where
    ordered = sort values
    n = length ordered

-- Bounded breadth-first search over recent, similarly sized directed
-- edges. A recipient-to-sender path of 1–3 hops closes a short cycle.
closesCycle :: UTCTime -> Integer -> AccountId -> AccountId -> RiskBook -> Bool
closesCycle now value start target book = walk (3 :: Int) (S.singleton start) (S.singleton start)
  where
    walk 0 _ _ = False
    walk depth seen wave
      | S.null wave = False
      | S.member target next = True
      | otherwise = walk (depth - 1) (seen `S.union` next) next
      where
        next = S.unions (map neighbours (S.toList wave)) S.\\ seen
    neighbours node = M.keysSet $ M.filter similar $ M.findWithDefault M.empty node (graph book)

    similar (Edge ts observed) = within 86400 now ts && observed * 2 >= value && observed <= value * 2

assessActivity :: UTCTime -> Transfer -> RiskBook -> [RiskFlag]
assessActivity at t book
  | from == treasury || to == treasury = []
  | otherwise = concat
    [ [LargeTransfer | value >= 1000000]
    , [NearThreshold | value >= 900000 && value < 1000000]
    , [NewRecipient | S.notMember to (priorRecipients p)]
    , [UnusualAmount | unusualAmount value p]
    , [RapidOutgoing | length (filter (within 60 at) (toList (recentOutgoing p))) >= 5]
    , [CircularFlow | closesCycle at value to from book]
    , [Consolidation | S.size sources >= 4 && value * 2 >= collected]
    ]
  where
    from = sender t
    to = recipient t
    value = minorUnits (amount t)
    p = M.findWithDefault emptyProfile from (profiles book)
    recent = [(origin, n) | Activity ts origin n <- toList (M.findWithDefault Q.empty from (incoming book)), within 3600 at ts]
    sources = S.fromList (map fst recent)
    collected = sum (map snd recent)

riskWeight :: RiskFlag -> Int
riskWeight LargeTransfer = 45
riskWeight RecentOutgoingActivity = 35
riskWeight NewRecipient = 20
riskWeight NearThreshold = 30
riskWeight UnusualAmount = 68
riskWeight RapidOutgoing = 42
riskWeight CircularFlow = 65
riskWeight Consolidation = 58

riskExplanation :: RiskFlag -> (String, String)
riskExplanation LargeTransfer = ("Large transfer", "Amount is $10,000 or more.")
riskExplanation RecentOutgoingActivity = ("Recent activity", "At least three outgoing payments in the previous ten ledger transfers.")
riskExplanation NewRecipient = ("New recipient", "The sender has not paid this account before.")
riskExplanation NearThreshold = ("Near threshold", "Amount is between $9,000 and $9,999.99.")
riskExplanation UnusualAmount = ("Unusual amount", "More than four robust deviations above the median of the last 32 amounts, with at least eight samples and a $25 deviation floor.")
riskExplanation RapidOutgoing = ("High velocity", "At least five outgoing payments in the preceding 60 seconds.")
riskExplanation CircularFlow = ("Circular flow", "Closes a two-to-four-edge payment cycle using edges in the last 24 hours within half to twice this amount.")
riskExplanation Consolidation = ("Consolidation", "Moves at least half of recent inbound funds from four or more senders, using the latest 32 receipts within one hour.")

riskScore :: [RiskFlag] -> Int
riskScore = min 100 . sum . map riskWeight

riskLevel :: [RiskFlag] -> String
riskLevel fs
  | score >= 60 = "HIGH"
  | score >= 30 = "REVIEW"
  | otherwise = "LOW"
  where score = riskScore fs

{-# LANGUAGE DeriveGeneric #-}

module Ledger.Core
  ( Money, cents, minorUnits, formatMoney, parseMoney
  , AccountId(..), TxId(..), Transfer(..), Ledger, LedgerError(..)
  , RiskFlag(..), Receipt(..), Event(..), Schedule(..), ScheduleStatus(..)
  , LedgerAccount(..), Side(..), Posting(..), genesisPostings, eventPostings, postingDelta
  , initialLedger, treasury, accounts, history, eventCount, eventsAfter, totalBalance
  , effectiveTime, eventTime, eventReceipt, transferReceipt, reversalFor, scheduledPayments
  , openAccount, openAccountAt, submitTransfer, submitTransferAt, reverseTransfer
  , planPayment, firstDue, executePayment
  , applyEvent, replay, audit, verifyAccounting, riskScore, riskLevel
  ) where

import Control.Monad (foldM, unless, when)
import Data.Aeson (FromJSON, ToJSON)
import qualified Data.Foldable as F
import qualified Data.Map.Strict as M
import Data.Maybe (isJust)
import qualified Data.Sequence as Q
import qualified Data.Set as S
import Data.Time (UTCTime)
import GHC.Generics (Generic)
import Ledger.Fraud
import Ledger.Types

data Receipt = Receipt { transfer :: !Transfer, flags :: ![RiskFlag] }
  deriving (Eq, Show, Generic)
instance ToJSON Receipt
instance FromJSON Receipt

data Schedule = Schedule { scheduledTransfer :: !Transfer, dueAt :: !UTCTime }
  deriving (Eq, Show, Generic)
instance ToJSON Schedule
instance FromJSON Schedule

data ScheduleStatus = Pending | Paid !Receipt | Rejected !LedgerError
  deriving (Eq, Show, Generic)
instance ToJSON ScheduleStatus

data Event
  = AccountOpened !AccountId
  | TransferPosted !Receipt
  | AccountOpenedAt !UTCTime !AccountId
  | TimedTransferPosted !UTCTime !Receipt
  | TransferReversed !UTCTime !TxId !Receipt
  | PaymentScheduled !UTCTime !Schedule
  | ScheduledTransferPosted !UTCTime !Receipt
  | ScheduledTransferRejected !UTCTime !TxId !LedgerError
  deriving (Eq, Show, Generic)
instance ToJSON Event
instance FromJSON Event

data LedgerAccount = Wallet !AccountId | IssuanceEquity deriving (Eq, Ord, Show)
data Side = Debit | Credit deriving (Eq, Show)
data Posting = Posting
  { postingAccount :: !LedgerAccount, postingSide :: !Side, postingAmount :: !Money }
  deriving (Eq, Show)

-- Both legs always have the same positive amount. Wallets are debit-normal assets.
data EntryPair = EntryPair !LedgerAccount !LedgerAccount !PositiveAmount

postings :: EntryPair -> [Posting]
postings (EntryPair debited credited quantity) =
  [Posting debited Debit value, Posting credited Credit value]
  where value = amountMoney quantity

postingDelta :: Posting -> Integer
postingDelta (Posting _ Debit value) = minorUnits value
postingDelta (Posting _ Credit value) = negate (minorUnits value)

genesisPostings :: [Posting]
genesisPostings =
  [Posting (Wallet treasury) Debit openingFloat, Posting IssuanceEquity Credit openingFloat]

openingFloat :: Money
openingFloat = cents 100000000

transferPair :: Transfer -> PositiveAmount -> EntryPair
transferPair t = EntryPair (Wallet (recipient t)) (Wallet (sender t))

eventPostings :: Event -> [Posting]
eventPostings e = case eventReceipt e of
  Nothing -> []
  Just r -> either (const []) (postings . transferPair t) (positiveAmount (amount t))
    where t = transfer r

data Origin = Direct | ReversalOf !TxId | Scheduled deriving (Eq, Show)

data Ledger = Ledger
  { balances :: !(M.Map AccountId Money)
  , journal :: !(Q.Seq Event)
  , indexed :: !(M.Map TxId (Origin, Receipt))
  , reversals :: !(M.Map TxId TxId)
  , schedules :: !(M.Map TxId (Schedule, ScheduleStatus))
  , pending :: !(S.Set (UTCTime, TxId))
  , ledgerClock :: !(Maybe UTCTime)
  , legacyRecent :: !(Q.Seq AccountId)
  , legacyEdges :: !(S.Set (AccountId, AccountId))
  , riskBook :: !RiskBook
  } deriving (Eq, Show)

initialLedger :: Ledger
initialLedger = Ledger (M.singleton treasury openingFloat) Q.empty M.empty M.empty
  M.empty S.empty Nothing Q.empty S.empty emptyRiskBook

accounts :: Ledger -> [(AccountId, Money)]
accounts = M.toAscList . balances

history :: Ledger -> [Event]
history = F.toList . journal

eventCount :: Ledger -> Int
eventCount = Q.length . journal

eventsAfter :: Int -> Ledger -> [Event]
eventsAfter n = F.toList . Q.drop n . journal

totalBalance :: Ledger -> Money
totalBalance = cents . sum . map (minorUnits . snd) . accounts

effectiveTime :: Ledger -> UTCTime -> UTCTime
effectiveTime l at = maybe at (max at) (ledgerClock l)

eventTime :: Event -> Maybe UTCTime
eventTime (AccountOpenedAt at _) = Just at
eventTime (TimedTransferPosted at _) = Just at
eventTime (TransferReversed at _ _) = Just at
eventTime (PaymentScheduled at _) = Just at
eventTime (ScheduledTransferPosted at _) = Just at
eventTime (ScheduledTransferRejected at _ _) = Just at
eventTime _ = Nothing

eventReceipt :: Event -> Maybe Receipt
eventReceipt (TransferPosted r) = Just r
eventReceipt (TimedTransferPosted _ r) = Just r
eventReceipt (TransferReversed _ _ r) = Just r
eventReceipt (ScheduledTransferPosted _ r) = Just r
eventReceipt _ = Nothing

transferReceipt :: TxId -> Ledger -> Maybe Receipt
transferReceipt tid = fmap snd . M.lookup tid . indexed

reversalFor :: TxId -> Ledger -> Maybe TxId
reversalFor tid = M.lookup tid . reversals

scheduledPayments :: Ledger -> [(Schedule, ScheduleStatus)]
scheduledPayments = M.elems . schedules

append :: Event -> Ledger -> Ledger
append e l = l {journal = journal l Q.|> e, ledgerClock = maybe (ledgerClock l) Just (eventTime e)}

checkTime :: UTCTime -> Ledger -> Either LedgerError ()
checkTime at l = when (at < effectiveTime l at) (Left ClockMovedBack)

openAccount :: AccountId -> Ledger -> Either LedgerError Ledger
openAccount = openWith Nothing

openAccountAt :: UTCTime -> AccountId -> Ledger -> Either LedgerError Ledger
openAccountAt at = openWith (Just at)

openWith :: Maybe UTCTime -> AccountId -> Ledger -> Either LedgerError Ledger
openWith at a@(AccountId name) l = do
  unless (validId name) (Left InvalidAccountId)
  when (M.member a (balances l)) (Left (AccountExists a))
  mapM_ (`checkTime` l) at
  pure $ append (maybe (AccountOpened a) (`AccountOpenedAt` a) at)
    l {balances = M.insert a (cents 0) (balances l)}

legacyAssessment :: Transfer -> Ledger -> [RiskFlag]
legacyAssessment t l
  | sender t == treasury = []
  | otherwise = concat
    [ [LargeTransfer | value >= 1000000]
    , [RecentOutgoingActivity | length (filter (== sender t) (F.toList (legacyRecent l))) >= 3]
    , [NewRecipient | S.notMember (sender t, recipient t) (legacyEdges l)]
    , [NearThreshold | value >= 900000 && value < 1000000]
    ]
  where value = minorUnits (amount t)

validateTransfer :: Transfer -> Ledger -> Either LedgerError PositiveAmount
validateTransfer t l = do
  let TxId tid = transactionId t
  unless (validId tid) (Left InvalidTransactionId)
  quantity <- positiveAmount (amount t)
  when (sender t == recipient t) (Left SameAccount)
  mapM_ (\a -> unless (M.member a (balances l)) (Left (UnknownAccount a))) [sender t, recipient t]
  pure quantity

applyPosting :: M.Map AccountId Money -> Posting -> M.Map AccountId Money
applyPosting bs p = case postingAccount p of
  IssuanceEquity -> bs
  Wallet a -> M.adjust (cents . (+ postingDelta p) . minorUnits) a bs

post :: Origin -> Maybe UTCTime -> (Receipt -> Event) -> Transfer -> Ledger -> Either LedgerError (Ledger, Receipt)
post origin at intoEvent t l = do
  quantity <- validateTransfer t l
  let available = M.findWithDefault (cents 0) (sender t) (balances l)
  when (available < amountMoney quantity) (Left (InsufficientFunds available))
  let r = Receipt t signals
      updated = F.foldl' applyPosting (balances l) (postings (transferPair t quantity))
      recent = legacyRecent l Q.|> sender t
      next = l
        { balances = updated
        , indexed = M.insert (transactionId t) (origin, r) (indexed l)
        , legacyRecent = Q.drop (Q.length recent - 10) recent
        , legacyEdges = S.insert (sender t, recipient t) (legacyEdges l)
        , riskBook = case (origin, at) of
            (ReversalOf _, _) -> riskBook l
            (_, Just ts) -> recordActivity ts t (riskBook l)
            (_, Nothing) -> riskBook l
        }
  pure (append (intoEvent r) next, r)
  where
    signals = case (origin, at) of
      (ReversalOf _, _) -> []
      (_, Just ts) -> assessActivity ts t (riskBook l)
      (_, Nothing) -> legacyAssessment t l

submitTransfer :: Transfer -> Ledger -> Either LedgerError (Ledger, Receipt)
submitTransfer = submitWith Nothing

submitTransferAt :: UTCTime -> Transfer -> Ledger -> Either LedgerError (Ledger, Receipt)
submitTransferAt at = submitWith (Just at)

submitWith :: Maybe UTCTime -> Transfer -> Ledger -> Either LedgerError (Ledger, Receipt)
submitWith at t l = case M.lookup tid (indexed l) of
  Just (Direct, r) | transfer r == t -> Right (l, r)
  Just _ -> conflict
  Nothing | M.member tid (schedules l) -> conflict
  Nothing -> do
    mapM_ (`checkTime` l) at
    post Direct at (maybe TransferPosted TimedTransferPosted at) t l
  where
    tid = transactionId t
    conflict = Left (ConflictingTransactionId tid)

reverseTransfer :: UTCTime -> TxId -> TxId -> Ledger -> Either LedgerError (Ledger, Receipt)
reverseTransfer at original reversalId l = case M.lookup reversalId (indexed l) of
  Just (ReversalOf tid, r) | tid == original -> Right (l, r)
  Just _ -> conflict
  Nothing | M.member reversalId (schedules l) -> conflict
  Nothing -> do
    checkTime at l
    (origin, r) <- maybe (Left (UnknownTransaction original)) Right (M.lookup original (indexed l))
    case origin of
      ReversalOf _ -> Left (CannotReverse original)
      _ -> pure ()
    mapM_ (Left . AlreadyReversed) (reversalFor original l)
    let t = transfer r
        reverseLeg = Transfer reversalId (recipient t) (sender t) (amount t)
    (next, receipt) <- post (ReversalOf original) (Just at) (TransferReversed at original) reverseLeg l
    pure (next {reversals = M.insert original reversalId (reversals next)}, receipt)
  where conflict = Left (ConflictingTransactionId reversalId)

planPayment :: UTCTime -> Schedule -> Ledger -> Either LedgerError (Ledger, ScheduleStatus)
planPayment at s l = case M.lookup tid (schedules l) of
  Just (saved, status) | saved == s -> Right (l, status)
  Just _ -> conflict
  Nothing | M.member tid (indexed l) -> conflict
  Nothing -> do
    checkTime at l
    _ <- validateTransfer (scheduledTransfer s) l
    unless (dueAt s > at) (Left ScheduleNotInFuture)
    pure (append (PaymentScheduled at s) l
      {schedules = M.insert tid (s, Pending) (schedules l), pending = S.insert (dueAt s, tid) (pending l)}, Pending)
  where
    tid = transactionId (scheduledTransfer s)
    conflict = Left (ConflictingTransactionId tid)

firstDue :: UTCTime -> Ledger -> Maybe TxId
firstDue at l = case S.lookupMin (pending l) of
  Just (due, tid) | due <= at -> Just tid
  _ -> Nothing

executePayment :: UTCTime -> TxId -> Ledger -> Either LedgerError (Ledger, ScheduleStatus)
executePayment at tid l = case M.lookup tid (schedules l) of
  Nothing -> Left (UnknownSchedule tid)
  Just (s, Pending) -> do
    checkTime at l
    when (dueAt s > at) (Left (ScheduleNotDue tid))
    let (next, status) = case post Scheduled (Just at) (ScheduledTransferPosted at) (scheduledTransfer s) l of
          Left err -> (append (ScheduledTransferRejected at tid err) l, Rejected err)
          Right (updated, r) -> (updated, Paid r)
    pure (next {schedules = M.insert tid (s, status) (schedules next),
                pending = S.delete (dueAt s, tid) (pending next)}, status)
  Just (_, status) -> Right (l, status)

applyEvent :: Ledger -> Event -> Either String Ledger
applyEvent l expected = do
  next <- either (Left . show) Right $ case expected of
    AccountOpened a -> openAccount a l
    AccountOpenedAt at a -> openAccountAt at a l
    TransferPosted r -> fst <$> submitTransfer (transfer r) l
    TimedTransferPosted at r -> fst <$> submitTransferAt at (transfer r) l
    TransferReversed at tid r -> fst <$> reverseTransfer at tid (transactionId (transfer r)) l
    PaymentScheduled at s -> fst <$> planPayment at s l
    ScheduledTransferPosted at r -> fst <$> executePayment at (transactionId (transfer r)) l
    ScheduledTransferRejected at tid _ -> fst <$> executePayment at tid l
  case eventsAfter (eventCount l) next of
    [actual] | actual == expected -> Right next
    [] -> Left "Duplicate transfer event"
    _ -> Left "Receipt mismatch"

replay :: [Event] -> Either String Ledger
replay = foldM applyEvent initialLedger

verifyAccounting :: Ledger -> Either String ()
verifyAccounting l = do
  let groups = genesisPostings : map eventPostings (history l)
      actual = F.foldl' applyPosting zeros (concat groups)
      zeros = M.map (const (cents 0)) (balances l)
      balanced ps = length ps == 2 && all ((> cents 0) . postingAmount) ps && sum (map postingDelta ps) == 0
  unless (all balanced (filter (not . null) groups)) (Left "Unbalanced journal entry")
  unless (all (not . null . eventPostings) [e | e <- history l, isJust (eventReceipt e)]) (Left "Missing posting")
  unless (balances l == actual) (Left "Posting totals do not reconcile to wallet balances")
  unless (totalBalance l == openingFloat) (Left "Money conservation failed")
  unless (all (>= cents 0) (M.elems (balances l))) (Left "Negative balance")

audit :: Ledger -> Either String ()
audit l = do
  rebuilt <- replay (history l)
  unless (rebuilt == l) (Left "Replay does not match current state")
  verifyAccounting l

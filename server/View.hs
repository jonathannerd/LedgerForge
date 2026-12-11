{-# LANGUAGE DeriveGeneric #-}

module View
  ( AccountView(..), accountsView, TxView(..), transactionView, transactionsView
  , JournalView(..), journalView, Overview(..), buildOverview, Graph(..), buildGraph
  , ScheduleView(..), scheduleViews, errorMessage, BalanceMark, walletTrace
  ) where

import Data.Aeson (ToJSON)
import qualified Data.ByteString.Char8 as C
import qualified Data.Foldable as F
import Data.List (sortOn)
import qualified Data.Map.Strict as M
import Data.Ord (Down(..))
import Data.Time (Day, UTCTime(..), addDays)
import GHC.Generics (Generic)
import Ledger.Core
import Ledger.Fraud (riskExplanation, riskWeight)
import Ledger.Journal

data AccountView = AccountView { account :: !AccountId, balanceMinor :: !Money }
  deriving (Generic)
instance ToJSON AccountView

accountsView :: Ledger -> [AccountView]
accountsView = map (uncurry AccountView) . accounts

data RiskFactor = RiskFactor { signal :: !RiskFlag, label :: !String, detail :: !String, weight :: !Int }
  deriving (Generic)
instance ToJSON RiskFactor

data TxView = TxView
  { sequenceId :: !Int, paymentId :: !TxId, fromAccount :: !AccountId, toAccount :: !AccountId
  , amountMinor :: !Money, occurredAt :: !(Maybe UTCTime), score :: !Int, level :: !String
  , factors :: ![RiskFactor], reverses :: !(Maybe TxId), reversedBy :: !(Maybe TxId)
  } deriving (Generic)
instance ToJSON TxView

transactionView :: Ledger -> Entry -> Maybe TxView
transactionView l e = do
  r <- eventReceipt event
  let t = transfer r
      tid = transactionId t
      original = case event of
        TransferReversed _ tx _ -> Just tx
        _ -> Nothing
      factor f = let (title, description) = riskExplanation f in RiskFactor f title description (riskWeight f)
  pure $ TxView (sequenceNumber e) tid (sender t) (recipient t) (amount t) (eventTime event)
    (riskScore (flags r)) (riskLevel (flags r)) (map factor (flags r)) original (reversalFor tid l)
  where event = entryEvent e

transactionsView :: Snapshot -> [TxView]
transactionsView s = [t | e <- entriesAfter 0 s, Just t <- [transactionView (snapshotLedger s) e]]

data PostingView = PostingView { postingWallet :: !String, side :: !String, quantityMinor :: !Money }
  deriving (Generic)
instance ToJSON PostingView

data JournalView = JournalView
  { eventSequence :: !Int, eventKind :: !String, at :: !(Maybe UTCTime)
  , hash :: !String, parentHash :: !String, subject :: !String, postings :: ![PostingView]
  } deriving (Generic)
instance ToJSON JournalView

journalView :: Entry -> JournalView
journalView e = JournalView (sequenceNumber e) kind (eventTime event) (C.unpack (entryHash e))
  (C.unpack (previousHash e)) item (map postingView (eventPostings event))
  where
    event = entryEvent e
    (kind, item) = case event of
      AccountOpened (AccountId a) -> ("Account opened", a)
      AccountOpenedAt _ (AccountId a) -> ("Account opened", a)
      TransferPosted r -> ("Payment posted", receiptID r)
      TimedTransferPosted _ r -> ("Payment posted", receiptID r)
      TransferReversed _ _ r -> ("Reversal posted", receiptID r)
      PaymentScheduled _ s -> ("Payment scheduled", txID (transactionId (scheduledTransfer s)))
      ScheduledTransferPosted _ r -> ("Schedule settled", receiptID r)
      ScheduledTransferRejected _ tid _ -> ("Schedule rejected", txID tid)
    receiptID = txID . transactionId . transfer
    txID (TxId s) = s
    postingView p = PostingView (case postingAccount p of Wallet (AccountId s) -> s; IssuanceEquity -> "issuance-equity")
      (show (postingSide p)) (postingAmount p)

data BalancePoint = BalancePoint { day :: !Day, walletMinor :: !Money, flaggedCount :: !Int }
  deriving (Generic)
instance ToJSON BalancePoint

data Overview = Overview
  { customerBalanceMinor :: !Money, systemBalanceMinor :: !Money, transferVolumeMinor :: !Money
  , activeAccounts :: !Int, transferCount :: !Int, reviewCount :: !Int, highCount :: !Int
  , headSequence :: !Int, headHash :: !String, balanceSeries :: ![BalancePoint]
  , accountBalances :: ![AccountView], recent :: ![TxView]
  } deriving (Generic)
instance ToJSON Overview

buildOverview :: UTCTime -> Snapshot -> Overview
buildOverview now s = Overview (cents net) (totalBalance l) (cents volume)
  (length customer) paymentCount reviews high (snapshotCount s) (C.unpack (snapshotHash s))
  points (accountsView l) (take 8 (reverse transactions))
  where
    l = snapshotLedger s
    transactions = transactionsView s
    customer = filter ((/= treasury) . fst) (accounts l)
    net = sum (map (minorUnits . snd) customer)
    paymentCount = length transactions
    reviews = length (filter ((>= 30) . score) transactions)
    high = length (filter ((>= 60) . score) transactions)
    volume = sum (map (minorUnits . amountMinor) transactions)
    today = utctDay now
    firstDay = addDays (-89) today
    delta t
      | fromAccount t == treasury = minorUnits (amountMinor t)
      | toAccount t == treasury = negate (minorUnits (amountMinor t))
      | otherwise = 0
    daily = M.fromListWith addPair
      [(maybe firstDay utctDay (occurredAt t), (delta t, fromEnum (score t >= 30))) | t <- transactions]
    addPair (moneyA, flagsA) (moneyB, flagsB) = (moneyA + moneyB, flagsA + flagsB)
    opening = sum [value | (ts, (value, _)) <- M.toList daily, ts < firstDay]
    (_, backwards) = F.foldl' point (opening, []) [firstDay .. today]
    point (previous, acc) ts =
      let (change, numFlags) = M.findWithDefault (0,0) ts daily
          balance = previous + change
      in (balance, BalancePoint ts (cents balance) numFlags : acc)
    points = reverse backwards

data Edge = Edge
  { source :: !AccountId, target :: !AccountId, volumeMinor :: !Money
  , count :: !Int, maximumRisk :: !Int
  } deriving (Generic)
instance ToJSON Edge

data Graph = Graph { nodes :: ![AccountView], edges :: ![Edge] }
  deriving (Generic)
instance ToJSON Graph

buildGraph :: Snapshot -> Graph
buildGraph s = Graph (accountsView (snapshotLedger s)) (sortOn ordering allEdges)
  where
    grouped = M.fromListWith add [((fromAccount t, toAccount t), (minorUnits (amountMinor t), 1, score t))
                              | t <- transactionsView s]
    add (av, an, ar) (bv, bn, br) = (av+bv, an+bn, max ar br)
    allEdges = [Edge from to (cents volume) n risk | ((from,to), (volume,n,risk)) <- M.toList grouped]
    ordering e = (Down (maximumRisk e), Down (volumeMinor e), source e, target e)

data ScheduleView = ScheduleView
  { planned :: !Transfer, due :: !UTCTime, status :: !String, failure :: !(Maybe String) }
  deriving (Generic)
instance ToJSON ScheduleView

scheduleViews :: Ledger -> [ScheduleView]
scheduleViews l = sortOn due [display s state | (s, state) <- scheduledPayments l]
  where
    display s Pending = ScheduleView (scheduledTransfer s) (dueAt s) "pending" Nothing
    display s (Paid _) = ScheduleView (scheduledTransfer s) (dueAt s) "paid" Nothing
    display s (Rejected reason) = ScheduleView (scheduledTransfer s) (dueAt s) "rejected" (Just (errorMessage reason))

errorMessage :: LedgerError -> String
errorMessage InvalidAccountId = "Account ID must be 1–64 ASCII letters, digits, underscores or hyphens."
errorMessage InvalidTransactionId = "Payment ID must be 1–64 ASCII letters, digits, underscores or hyphens."
errorMessage (AccountExists _) = "That account already exists."
errorMessage (UnknownAccount (AccountId a)) = "Unknown account: " ++ a
errorMessage NonPositiveAmount = "Enter an amount greater than zero."
errorMessage SameAccount = "Choose two different accounts."
errorMessage (InsufficientFunds available) = "Insufficient funds. Available balance is " ++ formatMoney available ++ "."
errorMessage (ConflictingTransactionId _) = "This ID is already assigned to a different command."
errorMessage (UnknownTransaction _) = "Payment was not found."
errorMessage (AlreadyReversed _) = "This payment was already reversed."
errorMessage (CannotReverse _) = "A reversal cannot itself be reversed."
errorMessage ScheduleNotInFuture = "Scheduled time must be in the future."
errorMessage (ScheduleNotDue _) = "Scheduled payment is not due yet."
errorMessage (UnknownSchedule _) = "Schedule was not found."
errorMessage ClockMovedBack = "The clock precedes the committed journal."

data BalanceMark = BalanceMark { traceSequence :: !Int, traceBalanceMinor :: !Money }
  deriving (Generic)
instance ToJSON BalanceMark

walletTrace :: AccountId -> Snapshot -> [BalanceMark]
walletTrace wallet snapshot = BalanceMark 0 (cents start) : reverse points
  where
    start = if wallet == treasury then minorUnits (totalBalance initialLedger) else 0
    spacing = max 1 ((snapshotCount snapshot + 59) `div` 60)
    (_, points) = F.foldl' accumulate (start, []) (entriesAfter 0 snapshot)
    accumulate (previous, marks) e =
      let n = sequenceNumber e
          balance = previous + sum [postingDelta p | p <- eventPostings (entryEvent e), postingAccount p == Wallet wallet]
      in balance `seq` (balance, if n `mod` spacing == 0 || n == snapshotCount snapshot
          then BalanceMark n (cents balance) : marks else marks)

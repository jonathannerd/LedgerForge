module Ledger.Core
  ( Money, cents, minorUnits, formatMoney, parseMoney
  , AccountId(..), TxId(..), Transfer(..), Ledger, LedgerError(..)
  , RiskFlag(..), Receipt(..), Event(..), initialLedger, treasury
  , accounts, history, totalBalance, openAccount, submitTransfer
  , replay, audit, riskScore, riskLevel
  ) where

import Control.Monad (foldM)
import Data.Char (isAscii, isDigit, isAlphaNum)
import Data.List (foldl')
import qualified Data.Map.Strict as M
import qualified Data.Sequence as S
import qualified Data.Foldable as F
import Text.Read (readMaybe)

-- Integer minor units avoid floating-point rounding and fixed-width overflow.
newtype Money = Money Integer deriving (Eq, Ord)
instance Show Money where show = formatMoney
cents :: Integer -> Money
cents = Money
minorUnits :: Money -> Integer
minorUnits (Money n) = n
formatMoney :: Money -> String
formatMoney (Money n) = (if n < 0 then "-" else "") ++ "$" ++ show dollars ++ "." ++ pad fraction
  where
    (dollars, fraction) = abs n `divMod` 100
    pad v = if v < 10 then '0' : show v else show v

parseMoney :: String -> Maybe Money
parseMoney input = case break (== '.') input of
  (whole, "") -> assemble whole "00"
  (whole, '.':fraction) | length fraction == 1 -> assemble whole (fraction ++ "0")
                       | length fraction == 2 -> assemble whole fraction
  _ -> Nothing
  where
    digits s = not (null s) && all (\c -> isAscii c && isDigit c) s
    assemble whole fraction
      | digits whole && digits fraction = do
          w <- readMaybe whole
          f <- readMaybe fraction
          pure (Money (100*w + f))
      | otherwise = Nothing

newtype AccountId = AccountId String deriving (Eq, Ord, Show)
newtype TxId = TxId String deriving (Eq, Ord, Show)
data Transfer = Transfer
  { transactionId :: TxId, sender :: AccountId, recipient :: AccountId
  , amount :: Money } deriving (Eq, Show)
data LedgerError = InvalidAccountId | InvalidTransactionId | AccountExists AccountId
  | UnknownAccount AccountId | NonPositiveAmount | SameAccount
  | InsufficientFunds Money | ConflictingTransactionId TxId
  deriving (Eq, Show)
data RiskFlag = LargeTransfer | RecentOutgoingActivity | NewRecipient | NearThreshold
  deriving (Eq, Show)
data Receipt = Receipt { transfer :: Transfer, flags :: [RiskFlag] }
  deriving (Eq, Show)
data Event = AccountOpened AccountId | TransferPosted Receipt deriving (Eq, Show)

-- The constructor is deliberately private: callers cannot mutate balances directly.
data Ledger = Ledger
  { balances :: M.Map AccountId Money
  , journal :: S.Seq Event
  , indexed :: M.Map TxId Receipt
  } deriving (Eq, Show)

treasury :: AccountId
treasury = AccountId "treasury"
initialLedger :: Ledger
initialLedger = Ledger (M.singleton treasury (cents 100000000)) S.empty M.empty
accounts :: Ledger -> [(AccountId, Money)]
accounts = M.toAscList . balances
history :: Ledger -> [Event]
history = F.toList . journal
totalBalance :: Ledger -> Money
totalBalance = cents . sum . map (minorUnits . snd) . accounts

validId :: String -> Bool
validId s = not (null s) && length s <= 64 && all (\c -> isAscii c && (isAlphaNum c || c `elem` "_-")) s

openAccount :: AccountId -> Ledger -> Either LedgerError Ledger
openAccount a@(AccountId name) l
  | not (validId name) = Left InvalidAccountId
  | M.member a (balances l) = Left (AccountExists a)
  | otherwise = Right l { balances = M.insert a (cents 0) (balances l)
                        , journal = journal l S.|> AccountOpened a }

-- Risk signals are deterministic and refer only to already-posted transactions.
-- The recent window is ten posted transfers globally, not a time window.
assess :: Ledger -> Transfer -> [RiskFlag]
assess l t
  | sender t == treasury = [] -- demo funding is not customer spending
  | otherwise = concat
      [ [LargeTransfer | value >= 1000000]
      , [RecentOutgoingActivity | length (filter ((== sender t) . sender) recent) >= 3]
      , [NewRecipient | not (any (\p -> sender p == sender t && recipient p == recipient t) prior)]
      , [NearThreshold | value >= 900000 && value < 1000000]
      ]
  where
    value = minorUnits (amount t)
    prior = [transfer r | TransferPosted r <- history l]
    recent = take 10 (reverse prior)

riskScore :: [RiskFlag] -> Int
riskScore = min 100 . sum . map weight
  where
    weight LargeTransfer = 45
    weight RecentOutgoingActivity = 35
    weight NewRecipient = 20
    weight NearThreshold = 30
riskLevel :: [RiskFlag] -> String
riskLevel fs | score >= 60 = "HIGH" | score >= 30 = "REVIEW" | otherwise = "LOW"
  where score = riskScore fs

-- Retrying the same ID and payload returns the original receipt without posting again.
submitTransfer :: Transfer -> Ledger -> Either LedgerError (Ledger, Receipt)
submitTransfer t l = case M.lookup (transactionId t) (indexed l) of
  Just r | transfer r == t -> Right (l, r)
         | otherwise -> Left (ConflictingTransactionId (transactionId t))
  Nothing -> do
    let TxId tid = transactionId t
    if validId tid then Right () else Left InvalidTransactionId
    if amount t > cents 0 then Right () else Left NonPositiveAmount
    if sender t /= recipient t then Right () else Left SameAccount
    from <- lookupBalance (sender t)
    to <- lookupBalance (recipient t)
    if from < amount t then Left (InsufficientFunds from) else do
      let n = minorUnits (amount t)
          updated = M.insert (recipient t) (cents (minorUnits to + n))
                  $ M.insert (sender t) (cents (minorUnits from - n)) (balances l)
          r = Receipt t (assess l t)
      pure (l { balances = updated, journal = journal l S.|> TransferPosted r
              , indexed = M.insert (transactionId t) r (indexed l) }, r)
  where lookupBalance a = maybe (Left (UnknownAccount a)) Right (M.lookup a (balances l))

-- Rejects altered risk metadata and duplicate events rather than silently accepting them.
replay :: [Event] -> Either String Ledger
replay = foldM apply initialLedger
  where
    apply l (AccountOpened a) = either (Left . show) Right (openAccount a l)
    apply l (TransferPosted expected) = do
      (next, actual) <- either (Left . show) Right (submitTransfer (transfer expected) l)
      if actual /= expected then Left "Receipt mismatch"
      else if next == l then Left "Duplicate transfer event"
      else Right next

audit :: Ledger -> Either String ()
audit l = do
  rebuilt <- replay (history l)
  if rebuilt /= l then Left "Replay does not match current state"
  else if totalBalance l /= totalBalance initialLedger then Left "Money conservation failed"
  else if foldl' (\ok (_, m) -> ok && m >= cents 0) True (accounts l) then Right ()
  else Left "Negative balance"

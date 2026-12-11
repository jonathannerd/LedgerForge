{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE DerivingStrategies #-}
{-# LANGUAGE GeneralizedNewtypeDeriving #-}

module Ledger.Types
  ( Money, cents, minorUnits, formatMoney, parseMoney
  , AccountId(..), TxId(..), Transfer(..), LedgerError(..), validId
  , PositiveAmount, positiveAmount, amountMoney, treasury
  ) where

import Data.Aeson (FromJSON(..), ToJSON(..), withText)
import Data.Char (isAlphaNum, isAscii, isDigit)
import qualified Data.Text as T
import GHC.Generics (Generic)
import Text.Read (readMaybe)

-- Monetary arithmetic never goes through a floating-point representation.
newtype Money = Money Integer deriving (Eq, Ord)
instance Show Money where show = formatMoney
instance ToJSON Money where toJSON = toJSON . show . minorUnits
instance FromJSON Money where
  parseJSON = withText "integer minor units" $ \raw ->
    maybe (fail "Invalid minor units") (pure . cents) (readMaybe (T.unpack raw))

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

newtype AccountId = AccountId String deriving stock (Eq, Ord, Show)
  deriving newtype (ToJSON, FromJSON)
newtype TxId = TxId String deriving stock (Eq, Ord, Show)
  deriving newtype (ToJSON, FromJSON)

data Transfer = Transfer
  { transactionId :: TxId, sender :: AccountId, recipient :: AccountId
  , amount :: Money } deriving (Eq, Show, Generic)
instance ToJSON Transfer
instance FromJSON Transfer

data LedgerError = InvalidAccountId | InvalidTransactionId | AccountExists AccountId
  | UnknownAccount AccountId | NonPositiveAmount | SameAccount
  | InsufficientFunds Money | ConflictingTransactionId TxId | UnknownTransaction TxId
  | AlreadyReversed TxId | CannotReverse TxId | ScheduleNotInFuture
  | ScheduleNotDue TxId | UnknownSchedule TxId | ClockMovedBack
  deriving (Eq, Show, Generic)
instance ToJSON LedgerError
instance FromJSON LedgerError

-- The constructor is private. A posting can only carry a validated positive amount.
newtype PositiveAmount = PositiveAmount Money deriving (Eq, Show)

positiveAmount :: Money -> Either LedgerError PositiveAmount
positiveAmount m
  | m > cents 0 = Right (PositiveAmount m)
  | otherwise = Left NonPositiveAmount

amountMoney :: PositiveAmount -> Money
amountMoney (PositiveAmount m) = m

validId :: String -> Bool
validId s = not (null s) && length s <= 64 && all (\c -> isAscii c && (isAlphaNum c || c `elem` "_-")) s

treasury :: AccountId
treasury = AccountId "treasury"

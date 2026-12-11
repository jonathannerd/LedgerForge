{-# LANGUAGE OverloadedStrings #-}

module ChallengeCases (content) where

import Control.Monad (foldM)
import Data.Aeson (Value, object, (.=))
import qualified Data.Map.Strict as M
import Data.Time (UTCTime)
import Ledger.Certificate (journalRecords)
import Ledger.Core
import Ledger.Evidence (assurance)
import Ledger.Journal
import View (journalView)

type Wallet = (AccountId, Money)

content :: UTCTime -> Either LedgerError Value
content at = do
  results <- traverse (runCase at) examples
  source <- foldM (flip (openAccountAt at)) initialLedger (map aid ["oak", "river"])
  funded <- fst <$> submitTransferAt at (payment "seed" "treasury" "oak" 10000) source
  posted <- fst <$> submitTransferAt at (payment "settle-01" "oak" "river" 3500) funded
  (finished, _) <- submitTransferAt at (payment "settle-02" "river" "oak" 800) posted
  snapshot <- fst <$> transition (const (Right (finished, ()) :: Either LedgerError (Ledger, ()))) emptySnapshot
  pure $ object ["cases" .= results, "journal" .= object
    ["records" .= journalRecords snapshot, "events" .= map journalView (entriesAfter 0 snapshot)
    ,"checkpoint" .= assurance snapshot Nothing]]

aid :: String -> AccountId
aid = AccountId

payment :: String -> String -> String -> Integer -> Transfer
payment key from to n = Transfer (TxId key) (aid from) (aid to) (cents n)

examples :: [(String, [Wallet], [Transfer])]
examples =
  [ ("Two $80 requests on $100", wallets 10000, [send "a" 8000, send "b" 8000])
  , ("Both requests covered", wallets 16000, [send "a" 8000, send "b" 8000])
  , ("Several requests and an exact final spend", wallets 10500, [send (show n) 3500 | n <- [1 :: Int .. 6]])
  , ("Lost response, exact retry, conflicting retry", wallets 10000,
      [send "invoice" 3500, send "invoice" 3500, send "invoice" 3600, send "invoice" 3500])
  , ("Transfer validation and recovery", wallets 10000,
      [send "zero" 0, send "negative" (-1), payment "self" "oak" "oak" 100, payment "unknown" "oak" "unknown" 100,
       payment "missing" "unknown" "oak" 100, send "over" 10001, send "over" 10000, send "over" 10000])
  ] ++ [("Generated sequence " ++ show seed, wallets (toInteger (3000 + seed * 137)), commands seed)
       | seed <- [1 :: Int .. 40]]
  where
    wallets n = [(aid "oak", cents n), (aid "river", cents 5300), (aid "cedar", cents 2000)]
    send key = payment key "oak" "river"
    commands seed =
      [payment ("case-" ++ show ((seed + i * 5) `mod` 13)) (choose (value + i)) (choose (value `div` 23))
        (toInteger (value `mod` 14000) - 200) | (i,value) <- take 26 (zip [0..] (iterate next seed))]
    next x = (48271 * x + 31) `mod` 65521
    choose n = case n `mod` 3 of
      0 -> "oak"
      1 -> "river"
      _ -> "cedar"

runCase :: UTCTime -> (String, [Wallet], [Transfer]) -> Either LedgerError Value
runCase at (title, starting, inputs) = do
  opened <- foldM (flip (openAccountAt at)) initialLedger (map fst starting)
  genesis <- foldM fund opened (zip [1 :: Int ..] starting)
  (_, _, observations) <- foldM observe (genesis, M.empty, []) inputs
  pure (object ["title" .= title, "starting" .= balanceView genesis, "commands" .= inputs, "observations" .= reverse observations])
  where
    fund ledger (n, (a, amount')) = fst <$> submitTransferAt at (Transfer (TxId ("setup-" ++ show n)) treasury a amount') ledger
    balanceView l = M.fromList [(name, balance) | (AccountId name, balance) <- accounts l, name /= "treasury"]
    observe (ledger, receipts, rows) t =
      let tid = transactionId t
          reply outcome reason number after posts = object
            [ "outcome" .= (outcome :: String), "reason" .= (reason :: Maybe String)
            , "receipt" .= (number :: Maybe Int), "balances" .= balanceView after
            , "postings" .= map describePosting posts ]
      in case submitTransferAt at t ledger of
        Left err -> Right (ledger, receipts, reply "rejected" (Just (errorCode err)) Nothing ledger [] : rows)
        Right (after, _) -> case eventsAfter (eventCount ledger) after of
          event : _ ->
            let sequenceNo = M.size receipts + 1
            in Right (after, M.insert tid sequenceNo receipts,
              reply "posted" Nothing (Just sequenceNo) after (eventPostings event) : rows)
          [] -> Right (after, receipts, reply "retry" Nothing (M.lookup tid receipts) after [] : rows)
    describePosting p = object
      ["wallet" .= (case postingAccount p of Wallet (AccountId name) -> name; IssuanceEquity -> "equity")
      ,"side" .= show (postingSide p), "amount" .= postingAmount p]

errorCode :: LedgerError -> String
errorCode e = case e of
  ConflictingTransactionId _ -> "conflict"
  NonPositiveAmount -> "amount"
  SameAccount -> "same-wallet"
  UnknownAccount _ -> "unknown-wallet"
  InsufficientFunds _ -> "funds"
  InvalidTransactionId -> "invalid-key"
  _ -> show e

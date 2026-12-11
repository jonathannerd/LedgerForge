module Ledger.Demo (demoLedger, workspaceDemo) where

import Control.Monad (foldM)
import Data.Time (UTCTime, addUTCTime)
import Ledger.Core

demoLedger :: Either LedgerError Ledger
demoLedger = do
  opened <- foldM (flip openAccount) initialLedger (map AccountId ["atlas", "orbit", "nova", "vendor"])
  foldM post opened
    [ ("fund-1", "treasury", "atlas", 4500000)
    , ("fund-2", "treasury", "orbit", 2000000)
    , ("pay-1", "atlas", "vendor", 12500)
    , ("pay-2", "atlas", "vendor", 80000)
    , ("pay-3", "atlas", "orbit", 24000)
    , ("pay-4", "atlas", "nova", 980000)
    , ("pay-5", "atlas", "orbit", 1200000)
    ]
  where
    post l (tid, from, to, n) = fst <$> submitTransfer
      (Transfer (TxId tid) (AccountId from) (AccountId to) (cents n)) l

-- Opt-in, synthetic workspace data. Time is supplied by the store.
workspaceDemo :: UTCTime -> Ledger -> Either LedgerError Ledger
workspaceDemo now ledger = do
  opened <- foldM (flip (openAccountAt (stamp 29 64800))) ledger (map AccountId names)
  foldM settleDay opened [29,28..0]
  where
    names = ["atlas-studio", "orbit-supply", "nova-collective", "fieldwork", "meridian", "forma-labs", "northline"]
    stamp :: Int -> Int -> UTCTime
    stamp ago earlier = addUTCTime (negate (fromIntegral (ago * 86400 + earlier))) now
    post at tid from to n l = fst <$> submitTransferAt at
      (Transfer (TxId tid) (AccountId from) (AccountId to) (cents n)) l
    settleDay l day = do
      let key = "lf-" ++ show (30 - day)
          idx = day `mod` length names
          customer = names !! idx
          counterparty = names !! ((idx + 2) `mod` length names)
          followOn = names !! ((idx + 5) `mod` length names)
          funding
            | day == 29 = 7200000
            | day `mod` 7 == 0 = 1300000
            | otherwise = 120000 + toInteger ((day * 137971) `mod` 680000)
      funded <- post (stamp day 54000) (key ++ "-f") "treasury" customer funding l
      posted <- post (stamp day 39600) (key ++ "-a") customer counterparty (18500 + toInteger (day * 1729)) funded
      secondary <- post (stamp day 26000) (key ++ "-b") customer followOn (7350 + toInteger (day * 391)) posted
      if day `elem` [12,4,0] then do
        a <- post (stamp day 1000) (key ++ "-c") counterparty followOn 21300 secondary
        b <- post (stamp day 950) (key ++ "-d") followOn customer 19300 a
        post (stamp day 900) (key ++ "-e") customer counterparty (min 987500 (available customer b)) b
      else if day `mod` 8 == 2 then
        post (stamp day 900) (key ++ "-c") customer "treasury" (available customer secondary `div` 3) secondary
      else pure secondary
    available owner = maybe 0 minorUnits . lookup (AccountId owner) . accounts

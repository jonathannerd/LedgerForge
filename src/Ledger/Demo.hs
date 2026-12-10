module Ledger.Demo (demoLedger) where

import Control.Monad (foldM)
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

module Main (main) where

import Control.Monad (foldM, unless, forM_)
import Data.List (isInfixOf)
import Certificates (verifySignatures)
import Model (verifyModel)
import Engine (verifyEngine)
import Ledger.Core
import Ledger.Demo (demoLedger)
import Ledger.Report (renderReport)
import System.Exit (die)

assert :: String -> Bool -> IO ()
assert label condition = if condition then putStrLn ("PASS " ++ label) else die ("FAIL " ++ label)
right :: Show e => Either e a -> IO a
right = either (die . show) pure

main :: IO ()
main = do
  let a = AccountId "alice"; b = AccountId "bob"
      mk tid from to n = Transfer (TxId tid) from to (cents n)
      funding = mk "fund" treasury a 1000000
      payment = mk "p1" a b 12345
  l0 <- right (foldM (flip openAccount) initialLedger [a,b])
  (l1,_) <- right (submitTransfer funding l0)
  (l2,r) <- right (submitTransfer payment l1)
  assert "exact decimal parsing" (parseMoney "12.30" == Just (cents 1230) && parseMoney "0.1" == Just (cents 10))
  assert "malformed amounts rejected" (all ((== Nothing) . parseMoney) ["1.234", "NaN", "-1", "1.", "", "1e3", ".50"])
  assert "money formatting" (formatMoney (cents (-1)) == "-$0.01" && formatMoney (cents 1230) == "$12.30")
  assert "balanced posting" (lookup a (accounts l2) == Just (cents 987655) && lookup b (accounts l2) == Just (cents 12345))
  assert "new recipient flagged" (flags r == [NewRecipient])
  assert "same ID retry is idempotent" (submitTransfer payment l2 == Right (l2,r))
  assert "changed payload with same ID rejected" (submitTransfer (payment { amount = cents 1 }) l2 == Left (ConflictingTransactionId (TxId "p1")))
  assert "overdraft rejected" (submitTransfer (mk "p2" a b 999999999) l2 == Left (InsufficientFunds (cents 987655)))
  assert "zero and negative rejected" (all (\n -> submitTransfer (mk "p2" a b n) l2 == Left NonPositiveAmount) [0,-1])
  assert "self transfer rejected" (submitTransfer (mk "p2" a a 1) l2 == Left SameAccount)
  assert "unknown account rejected" (submitTransfer (mk "p2" a (AccountId "missing") 1) l2 == Left (UnknownAccount (AccountId "missing")))
  assert "duplicate account rejected" (openAccount a l2 == Left (AccountExists a))
  assert "invalid account identifier rejected" (openAccount (AccountId "<script>") l2 == Left InvalidAccountId)
  assert "invalid transaction ID rejected" (submitTransfer (mk "" a b 1) l2 == Left InvalidTransactionId)
  assert "replay exact" (replay (history l2) == Right l2)
  assert "duplicate journal entry rejected" (replay (history l2 ++ [TransferPosted r]) == Left "Duplicate transfer event")
  assert "altered risk metadata rejected" (replay (history l1 ++ [TransferPosted (r { flags = [] })]) == Left "Receipt mismatch")
  assert "audit passes" (audit l2 == Right ())
  demo <- right demoLedger
  let demoReceipts = [x | TransferPosted x <- history demo]
  assert "demo includes high risk and near-threshold signals" (any ((== "HIGH") . riskLevel . flags) demoReceipts && any (elem NearThreshold . flags) demoReceipts)
  assert "HTML report includes audit and risk" (all (`isInfixOf` renderReport demo) ["PASS", "HIGH", "Transaction journal"])
  -- Exhaustive small transfer grid: every successful case must conserve money and replay.
  forM_ [0..30] $ \n -> forM_ [0..35] $ \k -> do
    (funded,_) <- if n == 0 then pure (l0, r) else right (submitTransfer (mk "grid-fund" treasury a n) l0)
    case submitTransfer (mk "grid-pay" a b k) funded of
      Left _ -> unless (k == 0 || k > n) (die "Unexpected rejection in grid")
      Right (next,_) -> unless (k > 0 && k <= n && audit next == Right () && totalBalance next == totalBalance initialLedger) (die "Invariant failure in grid")
  putStrLn "PASS exhaustive 1,116-case transfer grid"
  verifyEngine
  verifySignatures
  verifyModel

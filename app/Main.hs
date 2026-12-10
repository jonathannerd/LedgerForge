module Main (main) where

import Control.Monad (forM_)
import Data.List (intercalate)
import Ledger.Core
import Ledger.Demo (demoLedger)
import Ledger.Report (renderReport)
import System.Environment (getArgs)
import System.IO (hFlush, stdout, isEOF)
import System.Exit (die)

main :: IO ()
main = do
  args <- getArgs
  case args of
    ["--demo"] -> withDemo $ \l -> dashboard l >> printHistory l >> printAudit l
    ["--report"] -> withDemo writeReport
    [] -> withDemo $ \l -> do
      putStrLn "\nLEDGERFORGE / financial ledger sandbox"
      putStrLn "Demo accounts loaded. Type help for commands."
      dashboard l
      loop l
    ["--empty"] -> loop initialLedger
    _ -> die "Usage: ledgerforge [--demo | --empty | --report]"
  where withDemo action = either (die . show) action demoLedger

loop :: Ledger -> IO ()
loop l = do
  putStr "ledger> "
  hFlush stdout
  eof <- isEOF
  if eof then pure () else do
    line <- getLine
    case words line of
      ["quit"] -> pure ()
      ["exit"] -> pure ()
      ["help"] -> putStrLn help >> loop l
      ["accounts"] -> dashboard l >> loop l
      ["history"] -> printHistory l >> loop l
      ["risk"] -> printRisk l >> loop l
      ["audit"] -> printAudit l >> loop l
      ["report"] -> writeReport l >> loop l
      ["open", name] -> case openAccount (AccountId name) l of
        Left e -> reject e >> loop l
        Right next -> putStrLn ("Opened " ++ name) >> loop next
      ["send", tid, from, to, raw] -> case parseMoney raw of
        Nothing -> putStrLn "Use a positive decimal amount, e.g. 12.50" >> loop l
        Just money -> case submitTransfer (Transfer (TxId tid) (AccountId from) (AccountId to) money) l of
          Left e -> reject e >> loop l
          Right (next, r) -> do
            putStrLn (if next == l then "RETRY / original receipt" else "POSTED")
            printReceipt r
            loop next
      [] -> loop l
      _ -> putStrLn "Unknown command. Type help." >> loop l

reject :: LedgerError -> IO ()
reject e = putStrLn ("REJECTED / " ++ show e)

help :: String
help = unlines
  [ "accounts                         Account balances"
  , "open NAME                        Create a zero-balance account"
  , "send ID FROM TO AMOUNT           Transfer dollars (e.g. 12.50)"
  , "history                          Full event journal"
  , "risk                             Flagged transactions"
  , "audit                            Replay and check invariants"
  , "report                           Generate ledger-report.html"
  , "quit                             Exit (session is in-memory)" ]

accountName :: AccountId -> String
accountName (AccountId s) = s
txName :: TxId -> String
txName (TxId s) = s
pad :: Int -> String -> String
pad n s = s ++ replicate (max 1 (n - length s)) ' '

dashboard :: Ledger -> IO ()
dashboard l = do
  putStrLn "\n--- BALANCES --------------------------------"
  forM_ (accounts l) $ \(a, m) -> putStrLn (pad 18 (accountName a) ++ formatMoney m)
  putStrLn ("Total: " ++ formatMoney (totalBalance l))
  let receipts = [r | TransferPosted r <- history l]
      flagged = length (filter (not . null . flags) receipts)
  putStrLn ("Posted transfers: " ++ show (length receipts) ++ " | Flagged: " ++ show flagged ++ "\n")

printHistory :: Ledger -> IO ()
printHistory l = do
  putStrLn "--- EVENT JOURNAL ---------------------------"
  forM_ (zip [1 :: Int ..] (history l)) $ \(i, e) -> do
    putStr (show i ++ ". ")
    case e of
      AccountOpened a -> putStrLn ("OPEN " ++ accountName a)
      _ -> maybe (print e) printReceipt (eventReceipt e)

printReceipt :: Receipt -> IO ()
printReceipt r = do
  let t = transfer r
  putStrLn (txName (transactionId t) ++ " | " ++ accountName (sender t) ++ " -> " ++ accountName (recipient t)
    ++ " | " ++ formatMoney (amount t) ++ " | " ++ riskLevel (flags r) ++ " " ++ show (riskScore (flags r)) ++ "/100")
  if null (flags r) then pure () else putStrLn ("   Signals: " ++ intercalate ", " (map show (flags r)))

printRisk :: Ledger -> IO ()
printRisk l = do
  let rs = [r | TransferPosted r <- history l, not (null (flags r))]
  if null rs then putStrLn "No flags." else mapM_ printReceipt rs

printAudit :: Ledger -> IO ()
printAudit l = case audit l of
  Right () -> putStrLn "AUDIT PASSED / replay, conservation, non-negative balances"
  Left e -> putStrLn ("AUDIT FAILED / " ++ e)

writeReport :: Ledger -> IO ()
writeReport l = do
  writeFile "ledger-report.html" (renderReport l)
  putStrLn "Generated ledger-report.html. Open it in your browser."

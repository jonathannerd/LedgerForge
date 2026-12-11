module Ledger.Report (renderReport) where

import Data.List (intercalate)
import Ledger.Core

escape :: String -> String
escape = concatMap entity
  where
    entity '&' = "&amp;"
    entity '<' = "&lt;"
    entity '>' = "&gt;"
    entity '"' = "&quot;"
    entity '\'' = "&#39;"
    entity c = [c]

name :: AccountId -> String
name (AccountId a) = escape a
identifier :: TxId -> String
identifier (TxId t) = escape t

renderReport :: Ledger -> String
renderReport l = unlines
  [ "<!doctype html><html lang='en'><head><meta charset='utf-8'>"
  , "<meta name='viewport' content='width=device-width,initial-scale=1'>"
  , "<title>LedgerForge | Risk console</title><style>" ++ css ++ "</style></head><body>"
  , "<main><header><div class='eyebrow'>LEDGERFORGE / SANDBOX</div><h1>Transaction intelligence</h1><p>Event-sourced ledger &middot; synthetic funds &middot; explainable risk signals</p></header>"
  , "<section class='metrics'>" ++ metric "Total funds" (formatMoney (totalBalance l)) ++ metric "Accounts" (show (length (accounts l))) ++ metric "Posted payments" (show (length receipts)) ++ metric "High-risk payments" (show high) ++ "</section>"
  , "<section class='panel'><h2>Account balances</h2><p>Customer accounts, excluding the funding treasury.</p>" ++ concatMap balanceBar customerAccounts ++ "</section>"
  , "<section class='panel'><h2>Transaction journal</h2><p>Risk scores are illustrative rules, not fraud probabilities.</p><div class='scroll'><table><thead><tr><th>ID</th><th>Route</th><th>Amount</th><th>Risk</th><th>Signals</th></tr></thead><tbody>"
  , concatMap receiptRow (reverse receipts)
  , "</tbody></table></div></section>"
  , "<section class='panel'><h2>Integrity check</h2><p>" ++ auditText ++ "</p></section>"
  , "<footer>Local report generated entirely by Haskell. No real payments or personal data.</footer></main></body></html>" ]
  where
    receipts = [r | e <- history l, Just r <- [eventReceipt e]]
    high = length (filter ((== "HIGH") . riskLevel . flags) receipts)
    customerAccounts = filter ((/= treasury) . fst) (accounts l)
    largest = maximum (1 : map (minorUnits . snd) customerAccounts)
    metric title value = "<div class='metric'><span>" ++ title ++ "</span><strong>" ++ escape value ++ "</strong></div>"
    balanceBar (a, m) = "<div class='balance'><div><b>" ++ name a ++ "</b><span>" ++ formatMoney m ++ "</span></div><div class='track'><i style='width:" ++ show (100 * minorUnits m `div` largest) ++ "%'></i></div></div>"
    receiptRow r = let t = transfer r; fs = flags r; level = riskLevel fs in
      "<tr><td><code>" ++ identifier (transactionId t) ++ "</code></td><td>" ++ name (sender t) ++ " &rarr; " ++ name (recipient t) ++ "</td><td>" ++ formatMoney (amount t) ++ "</td><td><span class='risk " ++ level ++ "'>" ++ level ++ " / " ++ show (riskScore fs) ++ "</span></td><td>" ++ (if null fs then "None" else escape (intercalate ", " (map show fs))) ++ "</td></tr>"
    auditText = case audit l of
      Right () -> "PASS &mdash; deterministic replay, conservation of funds and non-negative balances."
      Left e -> "FAIL &mdash; " ++ escape e

css :: String
css = concat
  [ "*{box-sizing:border-box}body{margin:0;background:#0b1220;color:#e7eef7;font:15px system-ui,sans-serif}main{max-width:1120px;margin:auto;padding:48px 22px}"
  , "header{margin-bottom:32px}.eyebrow{color:#73e6bd;letter-spacing:.16em;font-weight:700;font-size:12px}h1{font-size:clamp(32px,5vw,54px);letter-spacing:-.04em;margin:12px 0}h2{font-size:21px;margin:0 0 8px}p,footer{color:#a0afc1}"
  , ".metrics{display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:12px}.metric,.panel{border:1px solid #29384d;background:#121e30;border-radius:14px;padding:20px}.metric span{display:block;color:#a0afc1;font-size:13px}.metric strong{display:block;margin-top:10px;font-size:25px;font-variant-numeric:tabular-nums}.panel{margin-top:18px}"
  , ".balance{margin:18px 0}.balance>div:first-child{display:flex;justify-content:space-between;margin-bottom:7px}.track{height:9px;background:#28374b;border-radius:8px;overflow:hidden}.track i{display:block;background:#73e6bd;height:100%;border-radius:8px}"
  , ".scroll{overflow:auto}table{width:100%;border-collapse:collapse;text-align:left;white-space:nowrap}th,td{padding:13px 10px;border-bottom:1px solid #29384d}th{color:#a0afc1;font-size:12px;text-transform:uppercase;letter-spacing:.08em}td:nth-child(3){font-variant-numeric:tabular-nums}.risk{font-size:12px;font-weight:700}.HIGH{color:#ff8c9a}.REVIEW{color:#ffd087}.LOW{color:#73e6bd}footer{margin:28px 0;font-size:12px}"
  ]

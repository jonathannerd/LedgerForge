{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import qualified ChallengeCases
import Data.Aeson (Value, encodeFile, object, (.=))
import Data.Maybe (isJust)
import Data.Time (UTCTime)
import Ledger.Certificate (journalRecords)
import Ledger.Core
import Ledger.Demo (workspaceDemo)
import Ledger.Evidence
import Ledger.Journal
import Ledger.Simulation
import System.FilePath ((</>), takeDirectory)
import System.Environment (getArgs)
import System.Exit (die)
import View

stamp :: UTCTime
stamp = read "2026-06-15 18:00:00 UTC"

main :: IO ()
main = do
  args <- getArgs
  output <- case args of
    [path] -> pure path
    _ -> die "Usage: ledgerforge-fixture OUTPUT.json"
  snapshot <- either (die . show) (pure . fst) $ transition (\l -> (\next -> (next, ())) <$> workspaceDemo stamp l) emptySnapshot
  reference <- either (die . show) pure (workloadEvaluation stamp)
  evaluation <- either (die . show) pure (evaluateSuite stamp)
  let directory = takeDirectory output
  mapM_ (emitScenario directory) scenarios
  challenge <- either (die . show) pure (ChallengeCases.content stamp)
  encodeFile (directory </> "challenge-cases.json") challenge
  emitStress directory
  let transactions = transactionsView snapshot
  encodeFile output $ object
    [ "overview" .= buildOverview stamp snapshot, "graph" .= buildGraph snapshot
    , "transactions" .= transactions, "replay" .= replayFrames snapshot
    , "journal" .= map journalView (entriesAfter 0 snapshot), "records" .= journalRecords snapshot
    , "assurance" .= assurance snapshot Nothing, "evaluation" .= evaluation, "reference" .= reference
    , "scenarioIds" .= map fst scenarios
    , "investigations" .= [object ["id" .= paymentId t, "report" .= r]
                         | t <- transactions, isJust (occurredAt t), Just r <- [investigate (paymentId t) snapshot]]
    ]

emitScenario :: FilePath -> (String, Workload) -> IO ()
emitScenario directory (name, w) = do
  historyFrames <- either (die . show) pure (recordedRun stamp w)
  case reverse historyFrames of
    [] -> die "Scenario has no genesis frame"
    (_, lastFrame):_ -> do
      either die pure (verifyJournal lastFrame)
      encodeFile (directory </> ("scenario-" ++ name ++ ".json")) $ object
        ["id" .= name, "workload" .= w, "frames" .= map frame historyFrames, "replay" .= replayFrames lastFrame]
  where
    frame (summary, snapshot) = object
      ["summary" .= summary, "live" .= take 12 (reverse (transactionsView snapshot))
      ,"flow" .= buildGraph snapshot, "sequence" .= snapshotCount snapshot
      ,"balanceTrace" .= walletTrace (AccountId "lab-0") snapshot]

replayFrames :: Snapshot -> [Value]
replayFrames snapshot =
  [object ["replaySequence" .= n, "replayAccounts" .= accountsView l
    ,"replayEntry" .= fmap journalView (entryAt n snapshot)
    ,"replayIntegrity" .= object ["verified" .= ok, "checkedSequence" .= n, "message" .= note]]
  | n <- [0 .. snapshotCount snapshot], Right l <- [ledgerAt n snapshot]
  , let (ok, note) = either (\problem -> (False, problem)) (const (True, "Haskell replay and posting checks reconciled")) (verifyAccounting l)]

-- Keep the long challenge small enough to fetch on demand. Each published frame
-- is an actual prefix, with no interpolation of outcomes or timings.
emitStress :: FilePath -> IO ()
emitStress directory = do
  let w = Workload 1200 12 4 400 12 19 Mixed 41
  result <- either (die . show) pure (recordedRun stamp w)
  case reverse result of
    [] -> die "Stress fixture has no genesis frame"
    final@(_, snapshot):_ -> do
      either die pure (verifyJournal snapshot)
      let selected = [frame | frame@(summary, _) <- result, attempts summary < attempts (fst final), attempts summary `mod` 50 == 0] ++ [final]
      encodeFile (directory </> "challenge-stress.json") $ object
        ["workload" .= w, "frames" .= map frameView selected]
  where
    frameView (summary, snapshot) = object
      ["summary" .= summary, "live" .= take 12 (reverse (transactionsView snapshot))
      ,"flow" .= buildGraph snapshot, "sequence" .= snapshotCount snapshot
      ,"balanceTrace" .= walletTrace (AccountId "lab-0") snapshot]

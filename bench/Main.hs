module Main (main) where

import Control.Concurrent.Async (mapConcurrently_)
import Control.Concurrent.STM (atomically)
import Control.Monad (foldM, forM_)
import Criterion.Main
import Data.Time (UTCTime)
import Ledger.Core
import Ledger.Journal
import Ledger.Simulation

at :: UTCTime
at = read "2026-01-01 12:00:00 UTC"

settings :: Int -> Workload
settings number = Workload number 24 1 0 0 0 Routine 41

runPure :: Workload -> Snapshot
runPure config = require $ do
  setup <- prepareRun config at
  foldM post setup (workloadPayments config)
  where
    post snapshot (Planned _ t) = fst <$> transition (submitTransferAt at t) snapshot

runSTM :: Int -> IO Int
runSTM parallelism = do
  let config = settings 1000
      setup = require (prepareRun config at)
      work = workloadPayments config
      takeWorker i = [p | (n,p) <- zip [0 :: Int ..] work, n `mod` parallelism == i]
  runtime <- newRuntime setup
  mapConcurrently_ (\workerId -> forM_ (takeWorker workerId) $ \(Planned _ t) -> do
      result <- atomically (transact runtime (submitTransferAt at t))
      either (fail . show) (const (pure ())) result)
    [0 .. parallelism - 1]
  snapshotCount <$> atomically (readRuntime runtime)

require :: Show e => Either e a -> a
require = either (error . show) id

main :: IO ()
main = do
  let config = settings 1000
      fixture = runPure config
      sizes = [(n, runPure (settings n)) | n <- [250,1000,4000]]
      withCount f s = snapshotCount s `seq` f s
      replayLedger = replay . history . snapshotLedger
      pageSize entries = sum (map sequenceNumber (take 30 entries))
      legacyPage s = pageSize (reverse (entriesAfter 0 s))
      suffixPage s = pageSize (entriesBefore (snapshotCount s + 1) s)
      unit name count input = bench (show count) $ whnf name input
  sum (map (snapshotCount . snd) sizes) `seq` snapshotCount fixture `seq` defaultMain
    [ bench "post-and-seal/1000" $ whnf (snapshotCount . runPure) config
    , bgroup "replay" [unit (withCount replayLedger) n s | (n,s) <- sizes]
    , bgroup "verify-journal" [unit (withCount verifyJournal) n s | (n,s) <- sizes]
    , bgroup "journal-page-30/4048"
        [bench "materialize-reverse" $ whnf legacyPage (snd (last sizes))
        ,bench "lazy-suffix" $ whnf suffixPage (snd (last sizes))]
    , bgroup "stm-post-and-seal/1000"
      [ bench (show n ++ "-worker") $ whnfIO (runSTM n) | n <- [1,4,8] ]
    ]

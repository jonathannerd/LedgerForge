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
  mapConcurrently_ (\worker -> forM_ (takeWorker worker) $ \(Planned _ t) -> do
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
  snapshotCount fixture `seq` defaultMain
    [ bench "post-and-seal/1000" $ whnf (snapshotCount . runPure) config
    , bench "verify-journal/1048" $ whnf verifyJournal fixture
    , bgroup "stm-post-and-seal/1000"
      [ bench "1-worker" $ whnfIO (runSTM 1)
      , bench "4-workers" $ whnfIO (runSTM 4)
      ]
    ]

{-# LANGUAGE DeriveGeneric #-}

module Ledger.Simulation
  ( Lab, newLab, startSimulation, currentRun, completedRuns, RunView(..), Workload(..)
  , Pattern(..), validateWorkload, LabError(..), workloadEvaluation, Metrics(..)
  , prepareRun, workloadPayments, ScenarioKind(..), Planned(..)
  , Attempt(..), Evaluation(..), Threshold(..), evaluateSuite, recordedRun, scenarios
  ) where

import Control.Concurrent (threadDelay)
import Control.Concurrent.Async (async, mapConcurrently_)
import Control.Concurrent.STM
import Control.Exception (SomeException, mask, try)
import Control.Monad (foldM, unless)
import Data.Aeson (FromJSON, ToJSON)
import Data.List (mapAccumL, sort)
import Data.Time (UTCTime, addUTCTime, getCurrentTime)
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Generics (Generic)
import Ledger.Core
import Ledger.Journal
import System.Random (mkStdGen, randomRs)

data Pattern = Routine | Cycles | Outliers | Mixed | Contention deriving (Eq, Show, Generic)
instance FromJSON Pattern
instance ToJSON Pattern

data Workload = Workload
  { payments :: !Int, accountCount :: !Int, workers :: !Int, rate :: !Int
  , duplicateEvery :: !Int, overdraftEvery :: !Int, patternType :: !Pattern, seed :: !Int
  } deriving (Eq, Show, Generic)
instance FromJSON Workload
instance ToJSON Workload

data ScenarioKind = Ordinary | Suspicious | DeliberateOverdraft deriving (Eq, Show)
data Planned = Planned !ScenarioKind !Transfer deriving (Eq, Show)

data Metrics = Metrics
  { truePositive :: !Int, falsePositive :: !Int, trueNegative :: !Int, falseNegative :: !Int
  , precision :: !(Maybe Double), recall :: !(Maybe Double), f1 :: !(Maybe Double), falsePositiveRate :: !(Maybe Double)
  } deriving (Eq, Show, Generic)
instance ToJSON Metrics

data Attempt = Attempt
  { worker :: !Int, attemptId :: !TxId, attemptFrom :: !AccountId, attemptTo :: !AccountId
  , attemptOutcome :: !String }
  deriving (Eq, Show, Generic)
instance ToJSON Attempt

data RunView = RunView
  { runId :: !Int, workload :: !Workload, phase :: !String
  , attempts :: !Int, posted :: !Int, duplicates :: !Int, rejected :: !Int, alerts :: !Int
  , elapsedSeconds :: !Double, throughput :: !Double, p50Ms :: !(Maybe Double), p95Ms :: !(Maybe Double)
  , verification :: !(Maybe String), metrics :: !Metrics, recentAttempts :: ![Attempt]
  } deriving (Eq, Show, Generic)
instance ToJSON RunView

data Counts = Counts
  { countAttempts :: !Int, countPosted :: !Int, countDuplicates :: !Int
  , countRejected :: !Int, countAlerts :: !Int
  , timings :: ![Double], confusion :: !(Int, Int, Int, Int), attemptLog :: ![Attempt]
  }

data Run = Run
  { identifier :: !Int, config :: !Workload, runtime :: !Runtime
  , counts :: !(TVar Counts), queue :: !(TVar [(Int, Planned)])
  , started :: !Double, finished :: !(TVar (Maybe (Double, String, String)))
  }

data Lab = Lab !(TVar (Int, Maybe Run, [RunView]))
data LabError = InvalidWorkload String | RunInProgress deriving (Eq, Show)

newLab :: IO Lab
newLab = Lab <$> newTVarIO (1, Nothing, [])

validateWorkload :: Workload -> Either LabError ()
validateWorkload w = do
  mapM_ bounds
    [("payments", 1, 10000, payments w), ("accountCount", 6, 100, accountCount w)
    ,("workers", 1, 32, workers w), ("rate", 0, 20000, rate w)
    ,("duplicateEvery", 0, 10000, duplicateEvery w), ("overdraftEvery", 0, 10000, overdraftEvery w)]
  unless (rate w == 0 || estimatedAttempts <= 900 * rate w)
    (Left (InvalidWorkload "Choose a rate that completes this run within 15 minutes."))
  where
    every n = if n == 0 then 0 else payments w `div` n
    estimatedAttempts = payments w + every (duplicateEvery w) + every (overdraftEvery w)
    bounds (label, low, high, value) = unless (value >= low && value <= high)
      (Left (InvalidWorkload (label ++ " must be between " ++ show low ++ " and " ++ show high)))

labAccount :: Int -> AccountId
labAccount n = AccountId ("lab-" ++ show n)

prepareRun :: Workload -> UTCTime -> Either LedgerError Snapshot
prepareRun w at = fst <$> transition initialize emptySnapshot
  where
    initialize ledger = do
      opened <- foldM (flip (openAccountAt at)) ledger (map labAccount [0 .. accountCount w - 1])
      funded <- foldM (\acc n -> fst <$> submitTransferAt at
        (Transfer (TxId ("lab-fund-" ++ show n)) treasury (labAccount n)
          (cents (90000000 `div` toInteger (accountCount w)))) acc)
        opened [0 .. accountCount w - 1]
      pure (funded, ())

-- Seeded traffic reserves accounts 0–2 for a cycle, and 3 for spending-profile tests.
-- Rejections and retries are injected independently of the labelled payment path.
workloadPayments :: Workload -> [Planned]
workloadPayments w = concatMap generate $ zip [1 .. payments w] draws
  where
    draws = randomRs (0, 9999999 :: Int) (mkStdGen (seed w))
    ordinary n roll = (from, to, toInteger (500 + roll `mod` 7400))
      where
        ring = accountCount w - 4
        sources = ring `div` 2
        payer = 4 + n `mod` sources
        merchant = 4 + sources + roll `mod` (ring - sources)
        (from, to) = if n `mod` 53 == 0 then (merchant, payer) else (payer, merchant)
    generate (n, roll) =
      let band = n `mod` 40
          block = (n - 1) `div` 40 + (seed w - 41) `mod` 5
          wantsCycle = patternType w `elem` [Cycles, Mixed]
          wantsOutlier = patternType w `elem` [Outliers, Mixed]
          (from, to, size, label)
            | patternType w == Contention =
                (0, 1 + roll `mod` (accountCount w - 1), 30000000 `div` toInteger (accountCount w) + 1, Ordinary)
            | wantsCycle && band `elem` [1, 2, 3] =
                let closing = band == 3
                    size' = if closing && block `mod` 5 == 2 then 90000 else 14200
                    label' = if closing && block `mod` 5 /= 1 then Suspicious else Ordinary
                in (band - 1, band `mod` 3, size', label')
            | wantsOutlier && band >= 4 && band <= 13 =
                let injection = band == 13
                    size' | not injection = 1250
                          | block `mod` 4 == 3 = 4200
                          | otherwise = 61500
                    label' = if injection && block `mod` 5 /= 2 then Suspicious else Ordinary
                in (3, 4, size', label')
            | otherwise = let (a,b,c) = ordinary n roll in (a,b,c,Ordinary)
          t = Transfer (TxId ("lab-pay-" ++ show n)) (labAccount from) (labAccount to) (cents size)
          overdraft = t {transactionId = TxId ("lab-over-" ++ show n), amount = cents 100000001}
          every k = k > 0 && n `mod` k == 0
      in [Planned label t] ++ [Planned label t | every (duplicateEvery w)]
         ++ [Planned DeliberateOverdraft overdraft | every (overdraftEvery w)]

emptyCounts :: Counts
emptyCounts = Counts 0 0 0 0 0 [] (0, 0, 0, 0) []

classify :: ScenarioKind -> Bool -> (Int, Int, Int, Int) -> (Int, Int, Int, Int)
classify label flagged (tp, fp, tn, fn) = case (label, flagged) of
  (Suspicious, True) -> (tp + 1, fp, tn, fn)
  (Suspicious, False) -> (tp, fp, tn, fn + 1)
  (Ordinary, True) -> (tp, fp + 1, tn, fn)
  (Ordinary, False) -> (tp, fp, tn + 1, fn)
  (DeliberateOverdraft, _) -> (tp, fp, tn, fn)

measurement :: (Int, Int, Int, Int) -> Metrics
measurement (tp, fp, tn, fn) = Metrics tp fp tn fn (ratio tp (tp + fp)) (ratio tp (tp + fn)) (ratio (2 * tp) (2 * tp + fp + fn)) (ratio fp (fp + tn))
  where
    ratio _ 0 = Nothing
    ratio numerator denominator = Just (fromIntegral numerator / fromIntegral denominator)

data Threshold = Threshold { cutoff :: !Int, aggregate :: !Metrics } deriving (Generic)
instance ToJSON Threshold

data Evaluation = Evaluation
  { developmentSeeds :: ![Int], evaluationSeeds :: ![Int], testedPayments :: !Int
  , thresholdResults :: ![Threshold] }
  deriving (Generic)
instance ToJSON Evaluation

referenceScores :: UTCTime -> Int -> Either LedgerError [(ScenarioKind, Int)]
referenceScores at scenarioSeed = do
  snapshot <- prepareRun w at
  (_, backwards) <- foldM evaluate (snapshotLedger snapshot, []) (zip [1 :: Int ..] (workloadPayments w))
  pure (reverse backwards)
  where
    w = Workload 240 12 1 0 0 0 Mixed scenarioSeed
    evaluate (ledger, stats) (n, Planned label t) = do
      (next, receipt) <- submitTransferAt (addUTCTime (fromIntegral (n * 600 + ((n - 1) `div` 40) * 86400)) at) t ledger
      pure (next, (label, riskScore (flags receipt)) : stats)

threshold :: Int -> [(ScenarioKind, Int)] -> Metrics
threshold score = measurement . foldl (\counts' (label, risk) -> classify label (risk >= score) counts') (0,0,0,0)

workloadEvaluation :: UTCTime -> Either LedgerError Metrics
workloadEvaluation at = threshold 60 <$> referenceScores at 41

evaluateSuite :: UTCTime -> Either LedgerError Evaluation
evaluateSuite at = do
  observed <- concat <$> traverse (referenceScores at) heldOut
  pure $ Evaluation [41] heldOut (length observed) [Threshold limit (threshold limit observed) | limit <- [30,45,60,75,90]]
  where heldOut = [211,641,2027,9001,10433]

-- Virtual playback captures actual Haskell outcomes and accounting snapshots.
-- It intentionally leaves worker IDs and measured latency/throughput unspecified.
scenarios :: [(String, Workload)]
scenarios =
  [ ("routine", Workload 108 12 1 18 0 0 Routine 41)
  , ("contention", Workload 48 8 8 18 0 0 Contention 41)
  , ("retries", Workload 90 12 4 18 3 0 Routine 41)
  , ("overdrafts", Workload 90 12 4 18 0 4 Routine 41)
  , ("cycles", Workload 108 12 4 18 0 0 Cycles 41)
  ]

recordedRun :: UTCTime -> Workload -> Either LedgerError [(RunView, Snapshot)]
recordedRun at w = do
  initial <- prepareRun w at
  pure $ initialFrame initial : snd (mapAccumL step (initial, emptyCounts) (zip [1..] commands))
  where
    commands = workloadPayments w
    initialFrame snap = (view 0 emptyCounts snap, snap)
    step (snap, c) (n, Planned kind t) =
      let stamp = addUTCTime (fromIntegral n / fromIntegral (max 1 (rate w))) at
          answer = transition (submitTransferAt stamp t) snap
          next = either (const snap) fst answer
          result = fmap (\(updated, receipt) -> (snapshotCount updated > snapshotCount snap, receipt)) answer
          observed = count kind 0 t Nothing result c
      in ((next, observed), (view n observed next, next))
    view n c snap = runView 0 w (if done then "complete" else "running") 0 c (if done then Just verified else Nothing)
      where
        done = n == length commands
        verified = either id (const "verified") (verifyJournal snap)

clockSeconds :: IO Double
clockSeconds = (/ 1e9) . fromIntegral <$> getMonotonicTimeNSec

startSimulation :: Lab -> Workload -> IO (Either LabError Int)
startSimulation (Lab state) w = case validateWorkload w of
  Left err -> pure (Left err)
  Right () -> mask $ \restore -> do
    at <- getCurrentTime
    first <- clockSeconds
    case prepareRun w at of
      Left err -> pure (Left (InvalidWorkload (show err)))
      Right snapshot -> do
        engine <- newRuntime snapshot
        decision <- atomically $ do
          (nextId, active, someRuns) <- readTVar state
          completion <- traverse (readTVar . finished) active
          case completion of
            Just Nothing -> pure (Left RunInProgress)
            _ -> do
              updated <- case (active, completion) of
                (Just previous, Just (Just (stop, _, _))) -> do
                  view <- describe stop previous
                  pure (take 5 (view : someRuns))
                _ -> pure someRuns
              tally <- newTVar emptyCounts
              tasks <- newTVar (zip [0..] (workloadPayments w))
              end <- newTVar Nothing
              let run = Run nextId w engine tally tasks first end
              writeTVar state (nextId + 1, Just run, updated)
              pure (Right run)
        case decision of
          Left err -> pure (Left err)
          Right run -> do
            _ <- async (restore (executeRun run))
            pure (Right (identifier run))

executeRun :: Run -> IO ()
executeRun run = do
  result <- try $ mapConcurrently_ (work run) [1 .. workers (config run)]
  end <- clockSeconds
  snapshot <- atomically (readRuntime (runtime run))
  let (status, checked) = case result :: Either SomeException () of
        Left _ -> ("failed", "Worker execution failed")
        Right () -> case verifyJournal snapshot of
          Left err -> ("failed", err)
          Right () -> ("complete", "verified")
  -- Force verification before publishing run completion.
  status `seq` atomically (writeTVar (finished run) (Just (end, status, checked)))

work :: Run -> Int -> IO ()
work run workerId = do
  job <- atomically $ do
    next <- readTVar (queue run)
    case next of
      [] -> pure Nothing
      (item:rest) -> writeTVar (queue run) rest >> pure (Just item)
  case job of
    Nothing -> pure ()
    Just (position, Planned label t) -> do
      let speed = rate (config run)
      now <- clockSeconds
      if speed > 0 then do
        let delaySeconds = started run + fromIntegral position / fromIntegral speed - now
        if delaySeconds > 0 then threadDelay (ceiling (delaySeconds * 1e6)) else pure ()
      else pure ()
      stamp <- getCurrentTime
      before <- clockSeconds
      outcome <- atomically $ transact (runtime run) $ \ledger -> do
        (next, receipt) <- submitTransferAt (effectiveTime ledger stamp) t ledger
        pure (next, (eventCount next > eventCount ledger, receipt))
      after <- clockSeconds
      atomically $ modifyTVar' (counts run) (count label workerId t (Just (1000 * (after - before))) outcome)
      work run workerId

count :: ScenarioKind -> Int -> Transfer -> Maybe Double -> Either LedgerError (Bool, Receipt) -> Counts -> Counts
count label workerId t latency outcome c = case outcome of
  Left _ -> measured {countRejected = countRejected c + 1}
  Right (False, _) -> measured {countDuplicates = countDuplicates c + 1}
  Right (True, receipt) -> measured
    { countPosted = countPosted c + 1
    , countAlerts = countAlerts c + fromEnum alert
    , confusion = classify label (score >= 60) (confusion c)
    }
    where
      score = riskScore (flags receipt)
      alert = score >= 30
  where
    measured = c {countAttempts = countAttempts c + 1, timings = maybe id (:) latency (timings c),
      attemptLog = take 24 (item : attemptLog c)}
    item = Attempt workerId (transactionId t) (sender t) (recipient t) (case outcome of
      Left _ -> "rejected"
      Right (False, _) -> "duplicate"
      Right (True, _) -> "posted")

describe :: Double -> Run -> STM RunView
describe now run = do
  stop <- readTVar (finished run)
  c <- readTVar (counts run)
  let (untilAt, status, verificationResult) = case stop of
        Nothing -> (now, "running", Nothing)
        Just (finishedAt, finishedStatus, value) -> (finishedAt, finishedStatus, Just value)
      elapsed = max 0 (untilAt - started run)
  pure (runView (identifier run) (config run) status elapsed c verificationResult)

runView :: Int -> Workload -> String -> Double -> Counts -> Maybe String -> RunView
runView ident w status elapsed c verificationResult =
  RunView ident w status (countAttempts c) (countPosted c) (countDuplicates c)
    (countRejected c) (countAlerts c) elapsed perSecond (percentile (0.5 :: Double) sorted)
    (percentile (0.95 :: Double) sorted) verificationResult (measurement (confusion c)) (attemptLog c)
  where
      sorted = sort (timings c)
      percentile _ [] = Nothing
      percentile p samples = Just (samples !! max 0 (ceiling (p * fromIntegral (length samples)) - 1))
      perSecond = if elapsed > 0 then fromIntegral (countAttempts c) / elapsed else 0

currentRun :: Lab -> IO (Maybe (RunView, Snapshot))
currentRun (Lab state) = do
  now <- clockSeconds
  atomically $ do
    (_, active, _) <- readTVar state
    traverse (\run -> (,) <$> describe now run <*> readRuntime (runtime run)) active

completedRuns :: Lab -> IO [RunView]
completedRuns (Lab state) = atomically $ do
  (_, _, previous) <- readTVar state
  pure previous

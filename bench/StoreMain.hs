{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE DeriveGeneric #-}


module Main (main) where

import Control.Concurrent.Async (mapConcurrently)
import Control.Exception (bracket)
import Control.Monad (forM, forM_, void)
import Data.Aeson (ToJSON, encode, object, (.=))
import qualified Data.ByteString.Char8 as C
import qualified Data.ByteString.Lazy.Char8 as L
import Data.List (sort)
import qualified Data.Text as T
import Database.PostgreSQL.Simple hiding (commit)
import Database.PostgreSQL.Simple.Types (Identifier(..))
import GHC.Clock (getMonotonicTimeNSec)
import GHC.Generics (Generic)
import GHC.Stats (getRTSStats, getRTSStatsEnabled, max_live_bytes)
import Ledger.Core
import Ledger.Journal (snapshotCount)
import Ledger.Store
import System.Environment (getEnv)
import System.Mem (performMajorGC)

data Measurement = Measurement
  { workers :: !Int, commands :: !Int, commitsPerSecond :: !Double
  , p50CommitMs :: !Double, p95CommitMs :: !Double, p99CommitMs :: !Double
  , verifiedEvents :: !Int, verifyDatabaseMs :: !Double, peakLiveBytes :: !(Maybe Integer) }
  deriving (Generic)
instance ToJSON Measurement

main :: IO ()
main = do
  dsn <- C.pack <$> getEnv "LEDGERFORGE_BENCH_DATABASE"
  result <- traverse (workload dsn) [(1,200),(4,200),(1,600),(4,600),(8,600)]
  L.putStrLn (encode (object ["postgres" .= result, "schema" .= ("one fresh schema per workload" :: String)]))

workload :: C.ByteString -> (Int, Int) -> IO Measurement
workload dsn (parallelism, size) = bracket (connectPostgreSQL dsn) close $ \root -> do
  nonce <- getMonotonicTimeNSec
  let schema = Identifier (T.pack ("ledger_bench_" ++ show nonce))
  bracket (execute root "CREATE SCHEMA ?" (Only schema))
    (const (execute root "DROP SCHEMA ? CASCADE" (Only schema))) $ \_ -> do
      stores <- forM [1 .. parallelism] (const (openStoreInSchema dsn schema))
      primary <- case stores of
        first : _ -> pure first
        [] -> fail "At least one worker is required"
      forM_ wallets $ \wallet -> do
        opened <- commit primary (\at l -> (\next -> (next, ())) <$> openAccountAt at wallet l)
        either (fail . show) pure opened
      (elapsed, outcomes) <- measured $ mapConcurrently (\(offset, store) ->
        forM [offset, offset + parallelism .. size] $ \n -> do
          let next = Transfer (TxId ("bench-" ++ show n)) treasury (headWallet n) (cents 127)
          (t, r) <- measured (commit store (\at -> submitTransferAt at next))
          void (either (fail . show) pure r)
          pure (1000*t)) $ zip [1..] stores
      (verifySeconds, verified) <- measured (verifyStorage primary)
      performMajorGC
      inspect <- getRTSStatsEnabled
      memory <- if inspect then Just . fromIntegral . max_live_bytes <$> getRTSStats else pure Nothing
      let latencies = sort (concat outcomes)
          percentile fraction = latencies !! max 0 (ceiling (fraction * fromIntegral size) - 1)
      pure $ Measurement parallelism size (fromIntegral size / elapsed)
        (percentile (0.5 :: Double)) (percentile (0.95 :: Double)) (percentile (0.99 :: Double))
        (snapshotCount verified) (1000*verifySeconds) memory
  where
    headWallet :: Int -> AccountId
    headWallet n = AccountId ("wallet-" ++ show (n `mod` 8))
    wallets = map headWallet [0..7]

measured :: IO a -> IO (Double, a)
measured action = do
  start <- getMonotonicTimeNSec
  result <- action
  end <- getMonotonicTimeNSec
  pure (fromIntegral (end - start) / 1e9, result)

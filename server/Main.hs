{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import API (application)
import Control.Concurrent (threadDelay)
import Control.Concurrent.Async (withAsync)
import Control.Exception (Handler(..), catches)
import Control.Monad (forever, when)
import Data.Aeson (encode, object, (.=))
import qualified Data.ByteString.Char8 as C
import qualified Data.ByteString.Lazy.Char8 as L
import Data.Maybe (fromMaybe)
import Data.String (fromString)
import Data.Time (getCurrentTime)
import Database.PostgreSQL.Simple (SqlError)
import Ledger.Certificate (loadSigningKey)
import Ledger.Core
import Ledger.Demo (workspaceDemo)
import Ledger.Simulation (newLab, workloadEvaluation, evaluateSuite)
import Ledger.Store
import Network.Wai.Handler.Warp (defaultSettings, runSettings, setHost, setPort)
import System.Environment (getEnv, lookupEnv)
import System.Exit (die)
import System.IO (stderr)
import Text.Read (readMaybe)

main :: IO ()
main = do
  dsn <- C.pack <$> getEnv "DATABASE_URL"
  port <- maybe 8080 id . (>>= readMaybe) <$> lookupEnv "PORT"
  host <- fromMaybe "127.0.0.1" <$> lookupEnv "HOST"
  store <- openStore dsn
  shouldSeed <- (== Just "1") <$> lookupEnv "LEDGERFORGE_SEED"
  when shouldSeed $ seedIfEmpty store workspaceDemo >>= either (die . show) pure
  lab <- newLab
  now <- getCurrentTime
  reference <- either (die . show) pure (workloadEvaluation now)
  advanced <- either (die . show) pure (evaluateSuite now)
  signing <- lookupEnv "LEDGERFORGE_SIGNING_KEY_FILE" >>= traverse (\path -> loadSigningKey path >>= either die pure)
  logEvent "listening" (host ++ ":" ++ show port)
  withAsync (scheduler store) $ \_ ->
    runSettings (setPort port (setHost (fromString host) defaultSettings)) (application store lab reference advanced signing)

scheduler :: Store -> IO ()
scheduler store = forever $ do
  catches runDue
    [Handler recoverStore, Handler recoverSQL, Handler recoverIO]
  threadDelay 1000000
  where
    runDue = do
      outcome <- commit store $ \at ledger -> case firstDue at ledger of
        Nothing -> Right (ledger, False)
        Just tid -> (\(next, _) -> (next, True)) <$> executePayment at tid ledger
      case outcome of
        Right True -> runDue
        Right False -> pure ()
        Left e -> logEvent "scheduler" (show e)
    recoverStore :: StoreException -> IO ()
    recoverStore (StoreException detail) = logEvent "scheduler" detail
    recoverSQL :: SqlError -> IO ()
    recoverSQL _ = logEvent "scheduler" "Database query failed"
    recoverIO :: IOError -> IO ()
    recoverIO _ = logEvent "scheduler" "Database connection failed"

logEvent :: String -> String -> IO ()
logEvent event detail = L.hPutStrLn stderr (encode (object ["event" .= event, "detail" .= detail]))

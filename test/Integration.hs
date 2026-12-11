{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Control.Concurrent.Async (mapConcurrently)
import Control.Exception (bracket, try)
import Control.Monad (unless, void)
import qualified Data.ByteString.Char8 as C
import Data.Either (isRight)
import Data.Time (addUTCTime)
import Database.PostgreSQL.Simple hiding (commit)
import Database.PostgreSQL.Simple.Types (Identifier(..))
import qualified Data.Text as T
import GHC.Clock (getMonotonicTimeNSec)
import Ledger.Core
import Ledger.Journal
import Ledger.Store
import System.Environment (lookupEnv)
import System.Exit (die)

main :: IO ()
main = do
  setting <- lookupEnv "LEDGERFORGE_TEST_DATABASE"
  case setting of
    Nothing -> putStrLn "SKIP PostgreSQL integration (set LEDGERFORGE_TEST_DATABASE to enable)"
    Just value -> runIntegration (C.pack value)

runIntegration :: C.ByteString -> IO ()
runIntegration dsn = bracket (connectPostgreSQL dsn) close $ \connection -> do
  token <- getMonotonicTimeNSec
  let schema = Identifier (T.pack ("ledger_test_" ++ show token))
      create = execute connection "CREATE SCHEMA ?" (Only schema)
      dropSchema _ = execute connection "DROP SCHEMA ? CASCADE" (Only schema)
      a = AccountId "alice"
      b = AccountId "bob"
      t tid source target n = Transfer (TxId tid) source target (cents n)
      expectTitle title = either (die . ((title ++ ": ") ++) . show) pure
      assert title value = unless value (die title)
  bracket create dropSchema $ \_ -> do
    store <- openStoreInSchema dsn schema
    mirror <- openStoreInSchema dsn schema
    mapM_ (\account -> commit store (\at l -> (\next -> (next, ())) <$> openAccountAt at account l)
      >>= expectTitle "open account") [a,b]
    void $ commit store (\at -> submitTransferAt at (t "fund" treasury a 100))
      >>= expectTitle "funding"
    receipts <- mapConcurrently (\n -> commit (if even n then store else mirror)
      (\at -> submitTransferAt at (t (show n) a b 10))) [1 :: Int .. 30]
    assert "postings across two independent Store instances overdrew wallet" (length (filter isRight receipts) == 10)
    void $ commit store (\at -> planPayment at (Schedule (t "scheduled" b a 30) (addUTCTime 30 at)))
      >>= expectTitle "plan scheduled payment"
    before <- verifyStorage mirror
    restarted <- openStoreInSchema dsn schema
    restored <- readSnapshot restarted
    assert "restart did not restore exact journal, balances and schedule" (before == restored && snapshotCount restored == 14)
    let entry = last (entriesAfter 0 restored)
    void $ commit restarted (\at -> executePayment (addUTCTime 31 at) (TxId "scheduled"))
      >>= expectTitle "settle after restart"
    checked <- verifyStorage store
    assert "scheduled settlement did not reconcile" (snapshotCount checked == 15
      && lookup a (accounts (snapshotLedger checked)) == Just (cents 30))
    void $ execute connection "SET search_path TO ?" (Only schema)
    void $ execute connection "UPDATE ledger_accounts SET balance_minor = balance_minor + 1 WHERE account_id = 'alice'" ()
    tamperedBalance <- try (verifyStorage restarted) :: IO (Either StoreException Snapshot)
    assert "integrity engine missed balance projection alteration" (not (isRight tamperedBalance))
    void $ execute connection "UPDATE ledger_accounts SET balance_minor = balance_minor - 1 WHERE account_id = 'alice'" ()
    void $ execute connection "UPDATE ledger_events SET payload = payload || ? WHERE sequence = ?"
      (Binary (C.singleton ' '), sequenceNumber entry)
    tamperedEvent <- try (openStoreInSchema dsn schema) :: IO (Either StoreException Store)
    assert "startup accepted a modified journal event" (not (isRight tamperedEvent))
    putStrLn "PASS PostgreSQL migrations, multi-store contention, restart, schedules and tamper detection"

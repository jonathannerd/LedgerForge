{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeOperators #-}

module API (application) where

import Control.Exception (Handler(..), catches, try)
import Control.Monad.IO.Class (liftIO)
import Data.Aeson (FromJSON, ToJSON, encode, object, (.=))
import qualified Data.ByteString.Builder as Builder
import qualified Data.ByteString.Char8 as C
import Data.Char (toLower)
import Data.List (find, isInfixOf)
import Data.Maybe (fromMaybe)
import Data.Time (UTCTime, getCurrentTime)
import Database.PostgreSQL.Simple (SqlError, sqlState)
import GHC.Generics (Generic)
import Ledger.Certificate (Certificate, SigningKey, signSnapshot)
import Ledger.Core
import Ledger.Evidence
import Ledger.Journal
import Ledger.Simulation
import Ledger.Store
import Network.HTTP.Types (status200, status413, statusCode)
import Network.Wai (Middleware, rawPathInfo, requestHeaders, requestMethod,
  responseLBS, responseStatus, responseStream)
import Network.Wai.Middleware.RequestSizeLimit
import Servant hiding (Handler, respond)
import qualified Servant as S (Handler)
import System.IO (stderr)
import qualified Data.ByteString.Lazy.Char8 as L
import Text.Read (readMaybe)
import View hiding (status)

data NewAccount = NewAccount { name :: !AccountId } deriving (Generic)
instance FromJSON NewAccount

data NewPayment = NewPayment
  { idempotencyKey :: !TxId, from :: !AccountId, to :: !AccountId, dollars :: !String }
  deriving (Generic)
instance FromJSON NewPayment

data NewSchedule = NewSchedule { payment :: !NewPayment, executeAt :: !UTCTime } deriving (Generic)
instance FromJSON NewSchedule

data NewReversal = NewReversal { reversalKey :: !TxId } deriving (Generic)
instance FromJSON NewReversal

data Page a = Page { items :: ![a], nextBefore :: !(Maybe Int) } deriving (Generic)
instance ToJSON a => ToJSON (Page a)

data Integrity = Integrity { verified :: !Bool, checkedSequence :: !Int, message :: !String } deriving (Generic)
instance ToJSON Integrity

data ReplayView = ReplayView
  { replaySequence :: !Int, replayAccounts :: ![AccountView], replayEntry :: !(Maybe JournalView)
  , replayIntegrity :: !Integrity } deriving (Generic)
instance ToJSON ReplayView

data Health = Health { service :: !String, database :: !String } deriving (Generic)
instance ToJSON Health

data StartRun = StartRun { acceptedRun :: !Int } deriving (Generic)
instance ToJSON StartRun

data LabView = LabView
  { current :: !(Maybe RunView), previous :: ![RunView], live :: ![TxView]
  , flow :: !(Maybe Graph), lastSequence :: !Int, evaluation :: !Metrics, balanceTrace :: ![BalanceMark] } deriving (Generic)
instance ToJSON LabView

type API = "api" :>
  ( "health" :> Get '[JSON] Health
    :<|> "ready" :> Get '[JSON] Health
    :<|> "overview" :> Get '[JSON] Overview
    :<|> "accounts" :> Get '[JSON] [AccountView]
    :<|> "accounts" :> ReqBody '[JSON] NewAccount :> PostCreated '[JSON] AccountView
    :<|> "transactions" :> QueryParam "q" String :> QueryParam "account" String
          :> QueryParam "risk" String :> QueryParam "before" Int :> QueryParam "limit" Int :> Get '[JSON] (Page TxView)
    :<|> "transactions" :> ReqBody '[JSON] NewPayment :> Post '[JSON] TxView
    :<|> "transactions" :> Capture "id" String :> Get '[JSON] TxView
    :<|> "transactions" :> Capture "id" String :> "reverse" :> ReqBody '[JSON] NewReversal :> Post '[JSON] TxView
    :<|> "schedules" :> Get '[JSON] [ScheduleView]
    :<|> "schedules" :> ReqBody '[JSON] NewSchedule :> Post '[JSON] ScheduleView
    :<|> "graph" :> Get '[JSON] Graph
    :<|> "integrity" :> Get '[JSON] Integrity
    :<|> "assurance" :> Get '[JSON] Assurance
    :<|> "assurance" :> "certificate" :> Get '[JSON] Certificate
    :<|> "assurance" :> "tamper" :> Capture "operation" String :> Get '[JSON] TamperResult
    :<|> "evaluation" :> Get '[JSON] Evaluation
    :<|> "investigations" :> Capture "id" String :> Get '[JSON] Investigation
    :<|> "journal" :> QueryParam "before" Int :> QueryParam "limit" Int :> Get '[JSON] (Page JournalView)
    :<|> "journal" :> Capture "sequence" Int :> "replay" :> Get '[JSON] ReplayView
    :<|> "lab" :> Get '[JSON] LabView
    :<|> "lab" :> ReqBody '[JSON] Workload :> PostAccepted '[JSON] StartRun
    :<|> "lab" :> "integrity" :> Get '[JSON] Integrity
    :<|> "lab" :> "journal" :> Capture "sequence" Int :> "replay" :> Get '[JSON] ReplayView
    :<|> "stream" :> Raw
  )

application :: Store -> Lab -> Metrics -> Evaluation -> Maybe SigningKey -> Application
application store lab reference evaluationSuite signingKey = logRequests $ requestSizeLimitMiddleware limits $
  serve (Proxy :: Proxy API) (handlers store lab reference evaluationSuite signingKey)
  where
    limits = setMaxLengthForRequest (const (pure (Just 8192))) $
      setOnLengthExceeded (\_ _ _ respond ->
        respond (responseLBS status413 [("Content-Type", "application/json")]
          (encode (object ["error" .= ("Request body exceeds 8 KiB." :: String)]))))
        defaultRequestSizeLimitSettings

handlers :: Store -> Lab -> Metrics -> Evaluation -> Maybe SigningKey -> Server API
handlers store lab reference evaluationSuite signingKey =
  pure (Health "running" "unchecked")
  :<|> (readStore >> pure (Health "running" "ready"))
  :<|> (buildOverview <$> liftIO getCurrentTime <*> readStore)
  :<|> (accountsView . snapshotLedger <$> readStore)
  :<|> createAccount
  :<|> listTransactions
  :<|> createPayment
  :<|> findPayment . TxId
  :<|> reversePayment
  :<|> (scheduleViews . snapshotLedger <$> readStore)
  :<|> createSchedule
  :<|> (buildGraph <$> readStore)
  :<|> checkStorage
  :<|> fullAssurance
  :<|> exportCertificate
  :<|> tamperCopy
  :<|> pure evaluationSuite
  :<|> investigation
  :<|> listJournal
  :<|> (\n -> readStore >>= replayView n)
  :<|> viewLab
  :<|> runLab
  :<|> (runSnapshot >>= \s -> pure (integrityResult s (verifyJournal s)))
  :<|> (\n -> runSnapshot >>= replayView n)
  :<|> Tagged (stream store)
  where
    readStore = databaseIO (readSnapshot store)
    runCommand command = databaseIO (commit store command) >>= either (throwError . financeError) pure
    runWithSnapshot command = databaseIO (commitSnapshot store command) >>= either (throwError . financeError) pure
    createAccount input = do
      let a = name input
      _ <- runCommand (\at' l -> (\next -> (next, ())) <$> openAccountAt at' a l)
      pure (AccountView a (cents 0))
    createPayment input = do
      t <- parsePayment input
      (s, _) <- runWithSnapshot (\at' -> submitTransferAt at' t)
      paymentIn s (transactionId t)
    findPayment tid = readStore >>= flip paymentIn tid
    paymentIn :: Snapshot -> TxId -> S.Handler TxView
    paymentIn s tid =
      maybe (throwError (jsonError err404 "Payment was not found.")) pure
        (find ((== tid) . paymentId)
          [t | e <- entriesBefore (snapshotCount s + 1) s, Just t <- [transactionView (snapshotLedger s) e]])
    reversePayment raw input = do
      (s, _) <- runWithSnapshot (\at' -> reverseTransfer at' (TxId raw) (reversalKey input))
      paymentIn s (reversalKey input)
    createSchedule request = do
      t <- parsePayment (payment request)
      (s, _) <- runWithSnapshot (\at' -> planPayment at' (Schedule t (executeAt request)))
      maybe (throwError (jsonError err500 "Schedule projection is unavailable.")) pure
        (find ((== transactionId t) . transactionId . planned) (scheduleViews (snapshotLedger s)))
    listTransactions search wallet risk before limit = do
      validatePage before limit
      s <- readStore
      let matches t =
            maybe True (\text -> any (contains text) (map textId [paymentId t] ++ map accountId [fromAccount t, toAccount t])) search
            && maybe True (\text -> AccountId text `elem` [fromAccount t, toAccount t]) wallet
            && maybe True (\text -> if text == "FLAGGED" then score t >= 30 else level t == text) risk
          contains query str = map toLower query `isInfixOf` map toLower str
      case risk of
        Just mode | mode `notElem` ["LOW", "REVIEW", "HIGH", "FLAGGED"] ->
          throwError (jsonError err400 "Unknown risk filter.")
        _ -> pure ()
      pure $ makePage (fromMaybe 30 limit) sequenceId
        [t | e <- entriesBefore (fromMaybe (snapshotCount s + 1) before) s,
             Just t <- [transactionView (snapshotLedger s) e], matches t]
    listJournal before limit = do
      validatePage before limit
      s <- readStore
      pure $ makePage (fromMaybe 30 limit) eventSequence
        (map journalView (entriesBefore (fromMaybe (snapshotCount s + 1) before) s))
    checkStorage = do
      checked <- databaseIO (try (verifyStorage store))
      pure $ case checked of
        Left (StoreException problem) -> Integrity False 0 problem
        Right s -> integrityResult s (Right ())
    fullAssurance = do
      checked <- databaseIO (try (verifyStorage store))
      case checked of
        Right s -> pure (assurance s (Just (Right ())))
        Left (StoreException problem) ->
          pure (Assurance 0 "" [Check "PostgreSQL integrity" False problem])
    exportCertificate :: S.Handler Certificate
    exportCertificate = case signingKey of
      Nothing -> throwError (jsonError err503 "Set LEDGERFORGE_SIGNING_KEY_FILE to enable signed exports.")
      Just key -> signSnapshot key <$> databaseIO (verifyStorage store)
    tamperCopy :: String -> S.Handler TamperResult
    tamperCopy operation = either (throwError . jsonError err400) pure (tamper operation sampleJournal)
    investigation tid = do
      snap <- readStore
      maybe (throwError (jsonError err404 "No timed customer transfer to trace.")) pure (investigate (TxId tid) snap)
    sampleJournal = either (const emptySnapshot) fst $
      transition (\l -> (\next -> (next, ())) <$> seedSample l) emptySnapshot
    seedSample l = do
      opened <- openAccount (AccountId "verification-sample") l
      fst <$> submitTransfer (Transfer (TxId "verification-funding") treasury (AccountId "verification-sample") (cents 10000)) opened
    viewLab = do
      run <- liftIO (currentRun lab)
      completed <- liftIO (completedRuns lab)
      pure $ case run of
        Nothing -> LabView Nothing completed [] Nothing 0 reference []
        Just (view,s) -> LabView (Just view) completed (take 12 (reverse (transactionsView s)))
          (Just (buildGraph s)) (snapshotCount s) reference (walletTrace (AccountId "lab-0") s)
    runLab :: Workload -> S.Handler StartRun

    runLab config = do
      result <- liftIO (startSimulation lab config)
      case result of
        Left RunInProgress -> throwError (jsonError err409 "A simulation is already running.")
        Left (InvalidWorkload problem) -> throwError (jsonError err400 problem)
        Right n -> pure (StartRun n)
    runSnapshot = do
      result <- liftIO (currentRun lab)
      maybe (throwError (jsonError err404 "No active simulation journal.")) (pure . snd) result

accountId :: AccountId -> String
accountId (AccountId a) = a

textId :: TxId -> String
textId (TxId tid) = tid

parsePayment :: NewPayment -> S.Handler Transfer
parsePayment input = case parseMoney (take 21 (dollars input)) of
  Just quantity | length (dollars input) <= 20 && quantity > cents 0 ->
    pure (Transfer (idempotencyKey input) (from input) (to input) quantity)
  _ -> throwError (jsonError err400 "Enter a positive decimal amount with at most two fractional digits.")

validatePage :: Maybe Int -> Maybe Int -> S.Handler ()
validatePage before limit
  | maybe False (< 1) before = throwError (jsonError err400 "Cursor must be positive.")
  | maybe False (\n -> n < 1 || n > 100) limit = throwError (jsonError err400 "Limit must be between 1 and 100.")
  | otherwise = pure ()

makePage :: Int -> (a -> Int) -> [a] -> Page a
makePage limit position entries = case splitAt limit entries of
  (page, _ : _) -> Page page (position <$> safeLast page)
  (page, []) -> Page page Nothing
  where
    safeLast = foldl (\_ x -> Just x) Nothing

integrityResult :: Snapshot -> Either String () -> Integrity
integrityResult s result = case result of
  Left problem -> Integrity False (snapshotCount s) problem
  Right () -> Integrity True (snapshotCount s) "Journal and accounting checks passed."

replayView :: Int -> Snapshot -> S.Handler ReplayView
replayView n s = case ledgerAt n s of
  Left problem -> throwError (jsonError err404 problem)
  Right l -> pure (ReplayView n (accountsView l) (journalView <$> entryAt n s)
    (case verifyAccounting l of
      Left problem -> Integrity False n problem
      Right () -> Integrity True n "Replay balances and double-entry postings reconcile."))

financeError :: LedgerError -> ServerError
financeError e = jsonError status (errorMessage e)
  where
    status = case e of
      UnknownAccount _ -> err404
      UnknownTransaction _ -> err404
      UnknownSchedule _ -> err404
      AccountExists _ -> err409
      AlreadyReversed _ -> err409
      ConflictingTransactionId _ -> err409
      InsufficientFunds _ -> err422
      _ -> err400

jsonError :: ServerError -> String -> ServerError
jsonError status messageText = status {errBody = encode (object ["error" .= messageText]),
  errHeaders = [("Content-Type", "application/json")]}

databaseIO :: forall a. IO a -> S.Handler a
databaseIO operation = do
  result <- liftIO $ catches (Right <$> operation)
    [ Handler (\(e :: SqlError) -> logFailure "database" (C.unpack (sqlState e)) >> pure (Left "Database is unavailable."))
    , Handler (\(StoreException problem) -> logFailure "journal" problem >> pure (Left "Journal verification failed."))
    , Handler (\(_ :: IOError) -> logFailure "database" "connection error" >> pure (Left "Database is unavailable."))
    ]
  either (throwError . jsonError err503) pure (result :: Either String a)

logFailure :: String -> String -> IO ()
logFailure category description = L.hPutStrLn stderr $ encode $
  object ["level" .= ("error" :: String), "component" .= category, "message" .= description]

logRequests :: Middleware
logRequests next req respond = next req $ \response -> do
  L.hPutStrLn stderr $ encode $ object
    ["method" .= C.unpack (requestMethod req), "path" .= C.unpack (rawPathInfo req),
     "status" .= statusCode (responseStatus response)]
  respond response

stream :: Store -> Application
stream store req respond = respond $ responseStream status200 headers $ \send flush -> do
  send (Builder.string8 ": LedgerForge stream\nretry: 1500\n\n")
  flush
  loop initial send flush
  where
    headers = [("Content-Type", "text/event-stream"), ("Cache-Control", "no-cache"), ("X-Accel-Buffering", "no")]
    initial = max 0 $ fromMaybe 0 (lookup "Last-Event-ID" (requestHeaders req) >>= readMaybe . C.unpack)
    loop :: Int -> (Builder.Builder -> IO ()) -> IO () -> IO ()
    loop cursor send flush = do
      snapshot <- readSnapshot store
      let events = take 100 (entriesAfter cursor snapshot)
      if null events
        then do
          send (Builder.string8 ": heartbeat\n\n")
          flush
          awaitPublished store cursor
          loop cursor send flush
        else do
          let position = foldl (\_ e -> sequenceNumber e) cursor events
          send $ Builder.string8 "event: journal\nid: " <> Builder.intDec position
            <> Builder.string8 "\ndata: " <> Builder.lazyByteString (encode (map journalView events))
            <> Builder.string8 "\n\n"
          flush
          loop position send flush

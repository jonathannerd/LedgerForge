module Model (verifyModel) where

import Control.Concurrent.Async (mapConcurrently)
import Control.Concurrent.STM (atomically)
import Control.Monad (foldM, unless)
import Data.IORef (atomicModifyIORef', newIORef)
import Data.List (permutations)
import qualified Data.Map.Strict as M
import Data.Maybe (fromMaybe)
import Data.Time (UTCTime, addUTCTime)
import Ledger.Core hiding (replay)
import qualified Ledger.Core as Core
import Ledger.Journal
import System.Environment (lookupEnv)
import System.Exit (die)
import qualified Test.QuickCheck as Q
import Test.QuickCheck.Random (mkQCGen)
import Text.Read (readMaybe)

-- The reference model takes primitive requests and updates integer account
-- balances directly. It never evaluates ledger transitions, postings, or hashes.
type Wallet = Int
type Key = Int
data Payment = Payment !Key !Wallet !Wallet !Integer deriving (Eq, Show)
data Command
  = Open !Wallet | Send !Payment | Plan !Payment !Int | Execute !Key | Reverse !Key !Key | Restart
  deriving (Eq, Show)
data Origin = Immediate | Scheduled | Undo !Key deriving (Eq, Show)
data Status = Waiting | Settled | Failed !LedgerError deriving (Eq, Show)
data Reply = Opened | Posted !Payment | ScheduleReply !Status | Restored deriving (Eq, Show)

data Model = Model
  { wallets :: !(M.Map Wallet Integer)
  , paid :: !(M.Map Key (Origin, Payment))
  , reserved :: !(M.Map Key (Payment, Int, Status))
  , reversed :: !(M.Map Key Key)
  , recorded :: !Int
  } deriving (Eq, Show)

initial :: Model
initial = Model (M.singleton 0 100000000) M.empty M.empty M.empty 0

account :: Wallet -> AccountId
account 0 = AccountId "treasury"
account n = AccountId ("wallet-" ++ show n)

txId :: Key -> TxId
txId n = TxId ("payment-" ++ show n)

asTransfer :: Payment -> Transfer
asTransfer (Payment key source target value) = Transfer (txId key) (account source) (account target) (cents value)

stamp :: Int -> UTCTime
stamp n = addUTCTime (fromIntegral n) (read "2026-06-15 00:00:00 UTC")

paymentKey :: Payment -> Key
paymentKey (Payment key _ _ _) = key

reference :: Int -> Command -> Model -> Either LedgerError (Model, Reply)
reference now command model = case command of
  Open wallet
    | M.member wallet (wallets model) -> Left (AccountExists (account wallet))
    | otherwise -> Right (advance model {wallets = M.insert wallet 0 (wallets model)}, Opened)
  Send p -> case M.lookup (paymentKey p) (paid model) of
    Just (Immediate, saved) | saved == p -> Right (model, Posted saved)
    _ | occupied (paymentKey p) -> conflict (paymentKey p)
    _ -> do
      next <- move Immediate p
      Right (next, Posted p)
  Plan p due -> case M.lookup (paymentKey p) (reserved model) of
    Just (saved, oldDue, status) | (saved, oldDue) == (p, due) -> Right (model, ScheduleReply status)
    _ | occupied (paymentKey p) -> conflict (paymentKey p)
    _ -> do
      _ <- validated p
      unless (due > now) (Left ScheduleNotInFuture)
      Right (advance model {reserved = M.insert (paymentKey p) (p, due, Waiting) (reserved model)}, ScheduleReply Waiting)
  Execute key -> case M.lookup key (reserved model) of
    Nothing -> Left (UnknownSchedule (txId key))
    Just (_, _, status) | status /= Waiting -> Right (model, ScheduleReply status)
    Just (p, due, _)
      | now < due -> Left (ScheduleNotDue (txId key))
      | otherwise -> case move Scheduled p of
          Left reason -> Right (mark key p due (Failed reason) (advance model), ScheduleReply (Failed reason))
          Right next -> Right (mark key p due Settled next, ScheduleReply Settled)
  Reverse original newKey -> case M.lookup newKey (paid model) of
    Just (Undo old, saved) | old == original -> Right (model, Posted saved)
    _ | occupied newKey -> conflict newKey
    _ -> case M.lookup original (paid model) of
      Nothing -> Left (UnknownTransaction (txId original))
      Just (Undo _, _) -> Left (CannotReverse (txId original))
      Just (_, Payment _ source target value) -> case M.lookup original (reversed model) of
        Just prior -> Left (AlreadyReversed (txId prior))
        Nothing -> do
          let p = Payment newKey target source value
          next <- move (Undo original) p
          Right (next {reversed = M.insert original newKey (reversed next)}, Posted p)
  Restart -> Right (model, Restored)
  where
    advance m = m {recorded = recorded m + 1}
    occupied key = M.member key (paid model) || M.member key (reserved model)
    conflict = Left . ConflictingTransactionId . txId
    balance wallet = maybe (Left (UnknownAccount (account wallet))) Right (M.lookup wallet (wallets model))
    validated (Payment _ source target value)
      | value <= 0 = Left NonPositiveAmount
      | source == target = Left SameAccount
      | otherwise = (,) <$> balance source <*> balance target
    move origin p@(Payment key source target value) = do
      (available, targetBalance) <- validated p
      unless (available >= value) (Left (InsufficientFunds (cents available)))
      Right $ advance model {wallets = M.insert source (available - value) $
        M.insert target (targetBalance + value) (wallets model), paid = M.insert key (origin,p) (paid model)}
    mark key p due status next = next {reserved = M.insert key (p,due,status) (reserved next)}

paymentOf :: Transfer -> Payment
paymentOf t = Payment (suffix (showId (transactionId t))) (asWallet (sender t)) (asWallet (recipient t)) (minorUnits (amount t))
  where
    showId (TxId value) = value
    asWallet (AccountId "treasury") = 0
    asWallet (AccountId value) = suffix value
    suffix = fromMaybe (-999) . readMaybe . drop 1 . dropWhile (/= '-')

runCommand :: Int -> Command -> Ledger -> Either LedgerError (Ledger, Reply)
runCommand n command ledger = case command of
  Open wallet -> (\l -> (l, Opened)) <$> openAccountAt time (account wallet) ledger
  Send p -> reply (submitTransferAt time (asTransfer p) ledger)
  Reverse original key -> reply (reverseTransfer time (txId original) (txId key) ledger)
  Plan p at -> statusReply (planPayment time (Schedule (asTransfer p) (stamp at)) ledger)
  Execute key -> statusReply (executePayment time (txId key) ledger)
  Restart -> Right (ledger, Restored)
  where
    time = stamp n
    reply = fmap (\(l,r) -> (l, Posted (paymentOf (transfer r))))
    statusReply = fmap (\(l,s) -> (l, ScheduleReply (remap s)))
    remap Pending = Waiting
    remap (Paid _) = Settled
    remap (Rejected why) = Failed why

aligned :: Model -> Snapshot -> Bool
aligned model snap = snapshotCount snap == recorded model &&
  M.fromList (accounts (snapshotLedger snap)) ==
    M.fromList [(account a, cents value) | (a, value) <- M.toList (wallets model)]

genCommand :: Q.Gen Command
genCommand = Q.frequency
  [(2, Open <$> Q.chooseInt (0,5)), (7, Send <$> payment),
   (3, Plan <$> payment <*> Q.chooseInt (0,50)), (3, Execute <$> key),
   (3, Reverse <$> key <*> key), (2, pure Restart)]
  where
    key = Q.chooseInt (0,12)
    wallet = Q.chooseInt (0,5)
    payment = Payment <$> key <*> wallet <*> wallet <*> Q.elements [-1,0,1,300,750,2000,5000,100000001]

modelProp :: Q.Property
modelProp = Q.forAllShrink (Q.resize 55 (Q.listOf genCommand)) (Q.shrinkList (const [])) $ \tailCommands ->
  case foldM step (initial, emptySnapshot) (zip [0..] (prefix ++ tailCommands)) of
    Left failure -> Q.counterexample failure False
    Right (m,s) -> Q.counterexample (show (m, snapshotCount s)) $
      aligned m s && verifyJournal s == Right () && Core.replay (history (snapshotLedger s)) == Right (snapshotLedger s)
  where
    p = Payment 1 1 2 300
    prefix = [Open 1, Open 2, Send (Payment 0 0 1 1000), Send p, Send p, Send (Payment 1 1 2 301),
              Plan (Payment 2 1 2 300) 9, Restart, Execute 2, Execute 2, Reverse 2 3, Restart]
    step (m,s) (n,cmd) = case cmd of
      Restart -> do
        rebuilt <- foldM acceptStored emptySnapshot
          [(sequenceNumber e, previousHash e, entryHash e, payload e) | e <- entriesAfter 0 s]
        if rebuilt == s then Right (m,rebuilt) else Left "Recovery changed the snapshot"
      _ -> case (reference n cmd m, transition (runCommand n cmd) s) of
        (Left a, Left b) | a == b -> Right (m,s)
        (Right (nextM, a), Right (nextS, b)) | a == b && aligned nextM nextS -> Right (nextM,nextS)
        (expected, observed) -> Left (show (n, cmd, fmap snd expected, fmap snd observed, m))

data Interval = Interval !Int !Int !Command !(Either LedgerError Reply) deriving (Eq, Show)

linearizable :: Q.Property
linearizable = Q.forAll (Q.vectorOf 6 operation) $ \commands -> Q.ioProperty $ do
  let setup = [Open 1, Open 2, Send (Payment 0 0 1 100)]
      (model, snapshot) = either error id $ foldM establish (initial, emptySnapshot) setup
  rt <- newRuntime snapshot
  ticks <- newIORef (0 :: Int)
  let tick = atomicModifyIORef' ticks (\v -> (v + 1, v))
  intervals <- mapConcurrently (\cmd -> do
      start <- tick
      outcome <- atomically (transact rt (runCommand 0 cmd))
      end <- tick
      pure (Interval start end cmd outcome)) commands
  final <- atomically (readRuntime rt)
  let legal proposed = and [closeA >= openB | (i, Interval _ closeA _ _) <- zip [0 :: Int ..] proposed,
          (j, Interval openB _ _ _) <- zip [0 :: Int ..] proposed, i > j]
      matches order = legal order && case foldM advance model order of
        Nothing -> False
        Just end -> aligned end final
      advance state (Interval _ _ cmd seen) = case reference 0 cmd state of
        Left expected | seen == Left expected -> Just state
        Right (next, expected) | seen == Right expected -> Just next
        _ -> Nothing
  pure (Q.counterexample (show intervals) (any matches (permutations intervals) && verifyJournal final == Right ()))
  where
    operation = Send <$> (Payment <$> Q.chooseInt (1,5) <*> pure 1 <*> pure 2 <*> Q.elements [7,20,50,90,111])
    establish (model, snapshot) cmd = do
      (m, _) <- either (Left . show) Right (reference 0 cmd model)
      (s, _) <- either (Left . show) Right (transition (runCommand 0 cmd) snapshot)
      Right (m,s)

verifyModel :: IO ()
verifyModel = do
  configured <- (>>= readMaybe) <$> lookupEnv "LEDGERFORGE_QC_SEED"
  let seed = fromMaybe 245061 configured
      run offset count property = do
        let scenarioSeed = seed + offset
        putStrLn ("QuickCheck seed " ++ show scenarioSeed)
        result <- Q.quickCheckWithResult Q.stdArgs {Q.maxSuccess = count, Q.replay = Just (mkQCGen scenarioSeed, 0)} property
        unless (Q.isSuccess result) (die ("Re-run LEDGERFORGE_QC_SEED=" ++ show seed ++ " cabal test ledgerforge-tests"))
  run 0 500 modelProp
  run 1 60 linearizable

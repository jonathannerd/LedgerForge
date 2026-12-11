{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE OverloadedStrings #-}

module Ledger.Certificate
  ( SigningKey, newSigningKey, loadSigningKey, generateKey, publicKeyText
  , Checkpoint(..), JournalRecord(..), Certificate(..), journalRecords
  , signSnapshot, verifyRecords, verifyCertificate, alterRecords
  ) where

import Control.Monad (foldM, unless)
import Crypto.Error (CryptoFailable(..))
import qualified Crypto.PubKey.Ed25519 as Ed
import Data.Aeson (FromJSON, ToJSON)
import Data.ByteArray (convert)
import Data.ByteArray.Encoding (Base(Base16), convertFromBase, convertToBase)
import qualified Data.ByteString as B
import qualified Data.ByteString.Char8 as C
import Data.Char (isHexDigit)
import GHC.Generics (Generic)
import Ledger.Core (verifyAccounting)
import Ledger.Journal
import System.IO (hClose, openBinaryTempFile)

newtype SigningKey = SigningKey Ed.SecretKey

data Checkpoint = Checkpoint
  { signedSequence :: !Int, signedDigest :: !String, signatureHex :: !String }
  deriving (Eq, Show, Generic)
instance FromJSON Checkpoint
instance ToJSON Checkpoint

data JournalRecord = JournalRecord
  { position :: !Int, parentDigest :: !String, digestHex :: !String, payloadHex :: !String }
  deriving (Eq, Show, Generic)
instance FromJSON JournalRecord
instance ToJSON JournalRecord

data Certificate = Certificate { checkpoint :: !Checkpoint, records :: ![JournalRecord] }
  deriving (Eq, Show, Generic)
instance FromJSON Certificate
instance ToJSON Certificate

hex :: B.ByteString -> String
hex = C.unpack . convertToBase Base16

unhex :: String -> Either String B.ByteString
unhex = convertFromBase Base16 . C.pack

fromCrypto :: CryptoFailable a -> Either String a
fromCrypto (CryptoPassed value) = Right value
fromCrypto (CryptoFailed failure) = Left (show failure)

publicKeyText :: SigningKey -> String
publicKeyText (SigningKey key) = hex (convert (Ed.toPublic key))

loadSigningKey :: FilePath -> IO (Either String SigningKey)
loadSigningKey path = do
  value <- B.readFile path
  let candidate = C.unpack (C.strip value)
  pure $ if length candidate == 64 && all isHexDigit candidate
    then SigningKey <$> (unhex candidate >>= fromCrypto . Ed.secretKey)
    else Left "The signing key must contain exactly 64 hexadecimal characters."

newSigningKey :: IO SigningKey
newSigningKey = SigningKey <$> Ed.generateSecretKey

generateKey :: IO (FilePath, String)
generateKey = do
  SigningKey key <- newSigningKey
  -- openBinaryTempFile creates an owner-only file with a unique name.
  (path, handle) <- openBinaryTempFile "." "ledgerforge-private.key"
  B.hPut handle (convertToBase Base16 (convert key :: B.ByteString) <> "\n")
  hClose handle
  pure (path, publicKeyText (SigningKey key))

journalRecords :: Snapshot -> [JournalRecord]
journalRecords = map record . entriesAfter 0
  where record e = JournalRecord (sequenceNumber e) (C.unpack (previousHash e))
          (C.unpack (entryHash e)) (hex (payload e))

message :: Int -> String -> B.ByteString
message n digest = C.pack ("ledgerforge/checkpoint/v1\n" ++ show n ++ "\n" ++ digest)

signSnapshot :: SigningKey -> Snapshot -> Certificate
signSnapshot (SigningKey key) snapshot = Certificate (Checkpoint seqNo digest (hex (convert signed))) (journalRecords snapshot)
  where
    seqNo = snapshotCount snapshot
    digest = C.unpack (snapshotHash snapshot)
    signed = Ed.sign key (Ed.toPublic key) (message seqNo digest)

verifyRecords :: [JournalRecord] -> Either String Snapshot
verifyRecords stored = do
  snapshot <- foldM append emptySnapshot stored
  verifyAccounting (snapshotLedger snapshot)
  pure snapshot
  where
    append snap e = do
      bytes <- unhex (payloadHex e)
      acceptStored snap (position e, C.pack (parentDigest e), C.pack (digestHex e), bytes)

verifyCertificate :: String -> Certificate -> Either String Snapshot
verifyCertificate trusted (Certificate cp entries) = do
  key <- unhex trusted >>= fromCrypto . Ed.publicKey
  sig <- unhex (signatureHex cp) >>= fromCrypto . Ed.signature
  unless (Ed.verify key (message (signedSequence cp) (signedDigest cp)) sig) (Left "Checkpoint signature rejected by the trusted public key")
  snapshot <- verifyRecords entries
  unless (snapshotCount snapshot == signedSequence cp && snapshotHash snapshot == C.pack (signedDigest cp))
    (Left "Replayed journal does not match the signed checkpoint")
  pure snapshot

alterRecords :: String -> [JournalRecord] -> Either String [JournalRecord]
alterRecords operation entries = case (operation, entries) of
  ("clean", _) -> Right entries
  ("modify", x:xs) -> Right (x {payloadHex = payloadHex x ++ "20"} : xs)
  ("remove", _:xs) -> Right xs
  ("duplicate", x:xs) -> Right (x:x:xs)
  ("reorder", x:y:xs) -> Right (y:x:xs)
  _ -> Left "Choose an alteration supported by at least two entries"

module Certificates (verifySignatures) where

import Control.Monad (forM_, unless)
import Data.Either (isLeft)
import Ledger.Certificate
import Ledger.Core
import Ledger.Journal
import System.Exit (die)

verifySignatures :: IO ()
verifySignatures = do
  signer <- newSigningKey
  other <- newSigningKey
  snapshot <- either (die . show) (pure . fst) $ transition (\l -> do
    next <- openAccount (AccountId "sample") l
    (funded, _) <- submitTransfer (Transfer (TxId "sample-funding") treasury (AccountId "sample") (cents 1)) next
    pure (funded, ())) emptySnapshot
  let original = signSnapshot signer snapshot
      key = publicKeyText signer
      check condition name = unless condition (die name)
  check (verifyCertificate key original == Right snapshot) "Signed journal failed verification"
  check (isLeft (verifyCertificate (publicKeyText other) original)) "Untrusted public key accepted"
  check (isLeft (verifyCertificate key original {records = take 1 (records original)})) "Signed checkpoint accepted a truncated prefix"
  forM_ ["modify","remove","duplicate","reorder"] $ \change -> do
    altered <- either die pure (alterRecords change (records original))
    check (isLeft (verifyCertificate key original {records = altered})) ("Alteration accepted: " ++ change)
  putStrLn "PASS signed checkpoint, independent trusted key, altered records and truncation"

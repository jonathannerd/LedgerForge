module Main (main) where

import Data.Aeson (eitherDecodeFileStrict', encodeFile)
import qualified Data.ByteString.Char8 as B
import Ledger.Certificate
import Ledger.Journal (snapshotCount)
import Ledger.Store (openStore, verifyStorage)
import System.Environment (getArgs, getEnv)
import System.Exit (die)
import System.IO (hPutStrLn, stderr)

main :: IO ()
main = getArgs >>= run
  where
    run ["keygen"] = do
      (privatePath, publicText) <- generateKey
      hPutStrLn stderr ("Private key saved to " ++ privatePath)
      putStrLn publicText
    run ["export", keyPath, destination] = do
      key <- loadSigningKey keyPath >>= either die pure
      store <- B.pack <$> getEnv "DATABASE_URL" >>= openStore
      snapshot <- verifyStorage store
      encodeFile destination (signSnapshot key snapshot)
    run ["verify", trustedKeyPath, file] = do
      trusted <- headLine <$> readFile trustedKeyPath
      certificate <- eitherDecodeFileStrict' file >>= either die pure
      restored <- either die pure (verifyCertificate trusted certificate)
      putStrLn ("Verified Ed25519 checkpoint, journal replay and accounting at sequence " ++ show (snapshotCount restored))
    run _ = die "Usage: ledgerforge-verify keygen | export PRIVATE_KEY FILE | verify TRUSTED_PUBLIC_KEY FILE"
    headLine = takeWhile (\c -> c /= '\r' && c /= '\n')

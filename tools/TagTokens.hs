-- | The parser's own tokenization, for the NeST cache writer. Each stdin line
-- is one document (as the tools would receive it, newlines replaced by
-- spaces); each output line is one sentence:
--
-- > <cache key> TAB <parser tokens, space-separated> TAB <NeST input tokens>
--
-- The key and both token lists come from the same functions the parser uses
-- ('ccgDocumentTokens', 'tokenKey', 'nestInputTokens'), so cached tags always
-- align with what 'semParse' looks up. No model is loaded.
module Main (main) where

import NL2Proof.Pipeline (ccgDocumentTokens)
import NL2Proof.Syntax.TagSource (nestInputTokens, tokenKey)
import NL2Proof.Syntax.Tokenize (Token(..))

main :: IO ()
main = interact (unlines . concatMap document . lines)
  where
    document text =
      [ tokenKey ws ++ "\t" ++ unwords ws ++ "\t" ++ unwords (nestInputTokens ws)
      | toks <- ccgDocumentTokens text, let ws = map tokText toks, not (null ws) ]

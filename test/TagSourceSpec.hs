-- | The tag-source seam: parser-token alignment, the NeST cache format and its
-- typed failures, NeST candidates under the reviewed lexical layers, and the
-- NeST ∪ baseline fallback with its provenance. No corpus and no model: the
-- NeST side is a committed cache fixture plus synthetic caches.
module Main (main) where

import Data.Either (isLeft)
import Data.List (isInfixOf)
import qualified Data.Map.Strict as M
import qualified Data.Set as Set

import Harness
import NL2Proof.Pipeline
import NL2Proof.Provenance (SourceId(..))
import NL2Proof.Semantics.CCGSem (LexItem(..), Stipulation(..))
import NL2Proof.Syntax.CCGBank (CCat, parseCCGCat)
import NL2Proof.Syntax.CCGParse (Rules(..))
import NL2Proof.Syntax.CCGSemParse
import NL2Proof.Syntax.CCGSupertag (buildPOSModel, buildTagModel)
import NL2Proof.Syntax.TagSource
import NL2Proof.Syntax.Tokenize (Token(..))
import NL2Proof.Trace

main :: IO ()
main = do
  fixture <- readTagCache "test/data/nest-fixture.tagcache.tsv"
  missing <- readTagCache "test/data/no-such-cache.tsv"
  runChecks "tag-source" (alignment ++ parsing ++ fixtureChecks fixture ++ [missingCheck missing]
                          ++ options ++ layers ++ fallback)

cc :: String -> CCat
cc = either error id . parseCCGCat

parserTokens :: String -> [[String]]
parserTokens = map (map tokText) . ccgDocumentTokens

--------------------------------------------------------------------------------
-- Token alignment
--------------------------------------------------------------------------------

alignment :: [Check]
alignment =
  [ expectEq "parser keeps clitic and hyphenated words whole; brackets are tokens"
      [["John's","well-known","dog","(","the","big","one",")","is","red","."]]
      (parserTokens "John's well-known dog (the big one) is red.")
  , expectEq "NeST sees brackets as -LRB-/-RRB-, one-for-one"
      ["John's","well-known","dog","-LRB-","the","big","one","-RRB-","is","red","."]
      (nestInputTokens ["John's","well-known","dog","(","the","big","one",")","is","red","."])
  , expectEq "double quotes alternate `` and ''"
      ["Mary","says","``","the","cat","is","red","''","."]
      (nestInputTokens (concat (parserTokens "Mary says \"the cat is red\".")))
  , expectEq "a detached 's is two parser tokens, passed through unchanged"
      [["Bob","'","s","cat","sleeps","."]] (parserTokens "Bob 's cat sleeps.")
  , expect "NeST input never changes the token count"
      (and [ length (nestInputTokens ws) == length ws
           | t <- ["A (b) [c] {d} \"e\" f.", "x - y -- z.", "-LRB- stays."], ws <- parserTokens t ])
  , expectEq "a literal -LRB- in text is tokenized by the parser, not respelled"
      [["-","LRB","-","stays","."]] (parserTokens "-LRB- stays.")
  , expectEq "cache key matches the Python FNV-1a reference"
      "fnv1a64:ed2533cb4ea7d502" (tokenKey ["The","cat","is","kind","."])
  , expect "key covers token boundaries" (tokenKey ["ab","c"] /= tokenKey ["a","bc"])
  ]

--------------------------------------------------------------------------------
-- Cache parsing
--------------------------------------------------------------------------------

sentence :: [String] -> [[(String, Double)]] -> [String]
sentence ws rows =
  ("S\t" ++ tokenKey ws ++ "\t" ++ unwords ws)
  : [ concatTabs (["T", show i, w] ++ concat [ [c, show p] | (c, p) <- r ]) | (i, w, r) <- zip3 [0 :: Int ..] ws rows ]
  where concatTabs = foldr1 (\a b -> a ++ "\t" ++ b)

cacheText :: [[String]] -> String
cacheText blocks = unlines ("NL2PROOF-TAGCACHE\t1" : "H\ttopk\t5" : concat blocks)

parsed :: String -> Either TagFailure TagCache
parsed = parseTagCache "t.tsv"

malformedAt :: Int -> Either TagFailure TagCache -> Bool
malformedAt n (Left (TagCacheMalformed _ k _)) = n == k
malformedAt _ _ = False

goodBlock :: [String]
goodBlock = sentence ["Bob", "barks", "."]
  [[("N", 0.99), ("NP", 0.01)], [("S[dcl]\\NP", 1)], [(".", 1)]]

parsing :: [Check]
parsing =
  [ expect "well-formed cache parses" (either (const False) ((== 1) . M.size . tcEntries) (parsed (cacheText [goodBlock])))
  , expectEq "header kept" (Right [("topk", "5")]) (tcHeader <$> parsed (cacheText [goodBlock]))
  , expect "wrong magic line" (malformedAt 1 (parsed ("NL2PROOF-TAGCACHE\t2\n" ++ unlines goodBlock)))
  , expect "empty file" (malformedAt 1 (parsed ""))
  , expect "unknown record" (malformedAt 3 (parsed (cacheText [["X\tfoo"]])))
  , expect "header without value" (malformedAt 3 (parsed (cacheText [["H\tlonely"]])))
  , expect "key does not match tokens"
      (malformedAt 3 (parsed (cacheText [("S\tfnv1a64:0000000000000000\tBob barks ." : drop 1 goodBlock)])))
  , expect "missing T line" (malformedAt 3 (parsed (cacheText [take 3 goodBlock])))
  , expect "T index out of order"
      (malformedAt 5 (parsed (cacheText [take 2 goodBlock ++ ["T\t7\tbarks\tS[dcl]\\NP\t1"] ++ drop 3 goodBlock])))
  , expect "T token differs from S token"
      (malformedAt 5 (parsed (cacheText [take 2 goodBlock ++ ["T\t1\tbites\tS[dcl]\\NP\t1"] ++ drop 3 goodBlock])))
  , expect "odd category/probability fields"
      (malformedAt 5 (parsed (cacheText [take 2 goodBlock ++ ["T\t1\tbarks\tS[dcl]\\NP"] ++ drop 3 goodBlock])))
  , expect "probability above 1"
      (malformedAt 5 (parsed (cacheText [take 2 goodBlock ++ ["T\t1\tbarks\tS[dcl]\\NP\t1.5"] ++ drop 3 goodBlock])))
  , expect "probability not a number"
      (malformedAt 5 (parsed (cacheText [take 2 goodBlock ++ ["T\t1\tbarks\tS[dcl]\\NP\tx"] ++ drop 3 goodBlock])))
  , expect "zero probability rejected (writer omits them)"
      (malformedAt 5 (parsed (cacheText [take 2 goodBlock ++ ["T\t1\tbarks\tS[dcl]\\NP\t0"] ++ drop 3 goodBlock])))
  , expect "conflicting duplicate is impossible (key is of the tokens); exact duplicate is accepted"
      (either (const False) ((== 1) . M.size . tcEntries) (parsed (cacheText [goodBlock, goodBlock])))
  , expectEq "lookup: log-probabilities through the beta-beam"
      (Right [[(cc "N", log 0.99), (cc "NP", log 0.01)], [(cc "S[dcl]\\NP", 0)], [(cc ".", 0)]])
      (fmap fst . (\c -> lookupSentence 0.01 20 c ["Bob", "barks", "."]) =<< parsed (cacheText [goodBlock]))
  , expectEq "lookup: tighter beta drops the weak candidate"
      (Right [cc "N"]) (map fst . head . fst <$> (lookupSentence 0.1 20 `withCache` ["Bob", "barks", "."]))
  , expectEq "lookup: cache miss is typed"
      (Left (TagCacheMiss (tokenKey ["Bob", "sleeps", "."]) ["Bob", "sleeps", "."]))
      (fst <$> (lookupSentence 0.01 20 `withCache` ["Bob", "sleeps", "."]))
  , expectEq "unparseable category: dropped with a warning"
      (Right ([[(cc "N", log 0.5)], [(cc "S[dcl]\\NP", 0)], [(cc ".", 0)]], [TagUnparseableCategory 0 "Bob" "(S\\NP"]))
      (parsed (cacheText [sentence ["Bob", "barks", "."] [[("(S\\NP", 0.5), ("N", 0.5)], [("S[dcl]\\NP", 1)], [(".", 1)]]])
        >>= \c -> lookupSentence 0.01 20 c ["Bob", "barks", "."])
  , expectEq "only unparseable categories: fatal no-candidates"
      (Left (TagNoCandidates 1 "barks"))
      (fst <$> (parsed (cacheText [sentence ["Bob", "barks", "."] [[("N", 1)], [("S[dcl\\NP", 1)], [(".", 1)]]])
        >>= \c -> lookupSentence 0.01 20 c ["Bob", "barks", "."]))
  , expectEq "token mismatch behind a key is typed, never misaligned"
      (Left (TagTokenMismatch 1 "barks" "bites"))
      (fst <$> lookupSentence 0.01 20
         (TagCache "t" [] (M.singleton (tokenKey ["Bob", "barks", "."])
            (CachedSentence ["Bob", "bites", "."] [[("N", Right (cc "N"), 1)] | _ <- [1 :: Int, 2, 3]])))
         ["Bob", "barks", "."])
  ]
  where
    withCache f ws = parsed (cacheText [goodBlock]) >>= \c -> f c ws

fixtureChecks :: Either TagFailure TagCache -> [Check]
fixtureChecks (Left f) = [bad "fixture cache loads" (renderTagFailure f)]
fixtureChecks (Right c) =
  [ expectEq "fixture: nine sentences" 9 (M.size (tcEntries c))
  , expect "fixture: records checkpoint, commit, torch, hardware"
      (all (`elem` map fst (tcHeader c)) ["checkpoint_sha256", "nest_commit", "torch", "hardware"])
  , expect "fixture: every category parses"
      (and [ not (isLeft e) | cs <- M.elems (tcEntries c), row <- csTags cs, (_, e, _) <- row ])
  , expect "fixture: every fixture text aligns with the parser's tokens"
      (and [ either (const False) (const True) (lookupSentence 0.01 20 c ws)
           | t <- fixtureTexts, ws <- parserTokens t ])
  , expectEq "fixture: kind is predicative (the frequency tagger never offers this)"
      (Right (cc "S[adj]\\NP")) (topAt 3 "The cat is kind.")
  , expectEq "fixture: OOV barks gets an intransitive category"
      (Right (cc "S[dcl]\\NP")) (topAt 1 "Bob barks.")
  , expectEq "fixture: the closing bracket aligned as a bracket after the parenthetical"
      (Right (cc "RRB")) (topAt 7 "John's well-known dog (the big one) is red.")
  ]
  where
    topAt i t = case parserTokens t of
      [ws] -> fst . head . (!! i) . fst <$> lookupSentence 0.01 20 c ws
      _ -> Left (TagCacheMiss "" [])
    fixtureTexts =
      [ "The cat is kind.", "Bob barks. Alice excels.", "John's well-known dog (the big one) is red."
      , "Mary says \"the cat is red\".", "If the cat is red then Bob is happy."
      , "Bob says that the cat is red.", "All red things are big.", "The cat is not red." ]

missingCheck :: Either TagFailure TagCache -> Check
missingCheck r = case r of
  Left (TagCacheMissing p) -> expect "missing cache file is typed and names the remedy"
    (p == "test/data/no-such-cache.tsv" && "--tagger baseline" `isInfixOf` renderTagFailure (TagCacheMissing p))
  _ -> bad "missing cache file is typed" "expected TagCacheMissing"

options :: [Check]
options =
  [ expectEq "defaults: nothing selected" (Right (TaggerOptions Nothing Nothing, ["x"])) (splitTaggerArgs ["x"])
  , expectEq "--tagger baseline" (Right (TaggerOptions (Just TaggerBaseline) Nothing, [])) (splitTaggerArgs ["--tagger", "baseline"])
  , expectEq "--tagger=nest --tag-cache F"
      (Right (TaggerOptions (Just TaggerNeST) (Just "f.tsv"), ["--hand"]))
      (splitTaggerArgs ["--tagger=nest", "--hand", "--tag-cache", "f.tsv"])
  , expect "unknown tagger" (isLeft (splitTaggerArgs ["--tagger", "bert"]))
  , expect "duplicate tagger" (isLeft (splitTaggerArgs ["--tagger=nest", "--tagger=nest"]))
  , expect "cache with baseline" (isLeft (splitTaggerArgs ["--tagger=baseline", "--tag-cache=f"]))
  , expect "dangling --tag-cache" (isLeft (splitTaggerArgs ["--tag-cache"]))
  ]

--------------------------------------------------------------------------------
-- A miniature model; NeST candidates come from synthetic caches
--------------------------------------------------------------------------------

mini :: SemModel
mini = (defaultSemModel tm pm (Rules [] []) Set.empty) { smAlpha = 0, smSeenRules = False }
  where
    obs =
      [ ("the", "NP[nb]/N"), ("cat", "N"), ("Bob", "N")
      , ("is", "(S[dcl]\\NP)/(S[adj]\\NP)"), ("red", "S[adj]\\NP")
      , ("that", "(NP\\NP)/(S[dcl]\\NP)"), ("that", "S[em]/S[dcl]")
      , ("added", "(S[dcl]\\NP)/S[em]"), ("adds", "(S[dcl]\\NP)/S[dcl]")
      , ("kind", "N/N"), ("sleeps", "S[dcl]\\NP"), (".", ".") ]
    tm = buildTagModel [ (w, cc c) | (w, c) <- obs ]
    pm = buildPOSModel [ (w, pos w) | (w, _) <- obs ]
    pos w | w == "Bob" = "NNP"
          | w `elem` ["kind", "red"] = "JJ"
          | w `elem` ["added", "adds", "sleeps"] = "VBZ"
          | otherwise = "XX"

withNeST :: [[String]] -> SemModel
withNeST blocks = either (error . renderTagFailure) (\c -> mini { smTagSource = TagNeST c })
  (parseTagCache "synthetic" (cacheText blocks))

parseText :: SemModel -> String -> SemParse
parseText m t = case ccgDocumentTokens t of
  [toks] -> semParse m (SourceId "t") toks
  _ -> error "one sentence"

lexCats :: SemParse -> Int -> [CCat]
lexCats sp i = map lxCat (spLexical sp !! i)

whyAt :: SemParse -> Int -> [String]
whyAt sp i = [ stWhy st | LexSign _ (LexTerm _ _ (Just st)) _ <- spLexical sp !! i ]

notesAt :: SemParse -> Int -> [String]
notesAt sp i = [ stKind st | LexSign _ (LexTerm _ _ (Just st)) _ <- spLexical sp !! i ]

layers :: [Check]
layers =
  [ expect "that-clause restoration applies to a NeST bare-clause tag"
      (cc "(S[dcl]\\NP)/S[em]" `elem` lexCats thatSP 1
       && any ("explicit-that attestation" `isInfixOf`) (whyAt thatSP 1))
  , expect "POS backoff adds S[adj]\\NP to a NeST N/N for a JJ word"
      (cc "S[adj]\\NP" `elem` lexCats kindSP 3 && "pos-backoff" `elem` notesAt kindSP 3)
  , expect "name policy lifts a NeST N for an NNP word to a rigid name"
      (any isName (spLexical kindSP !! 0) || any isName (spLexical bobSP !! 0))
  , expect "restrictive relative reanalysis applies to a NeST NP-attached relative"
      (cc "(N\\N)/(S[dcl]\\NP)" `elem` lexCats relSP 2)
  , expect "lexicalSignsWith on NeST tags equals the chart's lexical layer"
      (map lxCat (lexicalSignsWith [(cc "N/N", 0)] (mini { smPOSBackoff = True }) 3 "kind") == lexCats kindSP 3)
  ]
  where
    isName (LexSign _ (LexTerm _ "proper name" _) _) = True
    isName _ = False
    thatSP = parseText (withNeST [sentence ["Bob", "adds", "that", "the", "cat", "is", "red", "."]
      [[("N", 1)], [("(S[dcl]\\NP)/S[dcl]", 1)], [("S[em]/S[dcl]", 1)], [("NP[nb]/N", 1)], [("N", 1)]
      , [("(S[dcl]\\NP)/(S[adj]\\NP)", 1)], [("S[adj]\\NP", 1)], [(".", 1)]]]) "Bob adds that the cat is red."
    kindSP = parseText ((withNeST [sentence ["Bob", "is", "the", "kind", "."]
      [[("N", 1)], [("(S[dcl]\\NP)/(S[adj]\\NP)", 1)], [("NP[nb]/N", 1)], [("N/N", 1)], [(".", 1)]]])
      { smPOSBackoff = True }) "Bob is the kind."
    bobSP = parseText (withNeST [sentence ["Bob", "sleeps", "."] [[("N", 1)], [("S[dcl]\\NP", 1)], [(".", 1)]]]) "Bob sleeps."
    relSP = parseText (withNeST [sentence ["the", "cat", "that", "sleeps", "is", "red", "."]
      [[("NP[nb]/N", 1)], [("N", 1)], [("(NP\\NP)/(S[dcl]\\NP)", 1)], [("S[dcl]\\NP", 1)]
      , [("(S[dcl]\\NP)/(S[adj]\\NP)", 1)], [("S[adj]\\NP", 1)], [(".", 1)]]]) "the cat that sleeps is red."

--------------------------------------------------------------------------------
-- Fallback and its provenance
--------------------------------------------------------------------------------

fallback :: [Check]
fallback =
  [ expect "NeST parse: source nest, no fallback"
      (trSource (spTagging good) == Just FromNeST && not (trFallbackTried (spTagging good)) && not (null (spRoots good)))
  , expect "NeST parse: trace records the nest tag-source decision"
      (any (\d -> decKind d == "tag-source" && decChoice d == "nest candidates") (traceDecisions (spTrace good)))
  , expect "no parse with NeST: NeST ∪ baseline rescues it"
      (trSource (spTagging rescued) == Just FromNeSTPlusBaseline && trFallbackTried (spTagging rescued)
       && trRescued (spTagging rescued) && not (null (spRoots rescued)))
  , expect "rescue is recorded in the trace"
      (any (\d -> decKind d == "tag-source" && decChoice d == "nest+baseline candidates") (traceDecisions (spTrace rescued)))
  , expectEq "first-pass candidate counts are NeST's" [1, 1, 1, 1] (trFirstPass (spTagging rescued))
  , expect "baseline-only candidates rank below every NeST candidate"
      (let u = unionTags [[(cc "N", log 0.9), (cc "NP", log 0.1)]] [[(cc "S[adj]\\NP", log 0.5), (cc "N", log 0.5)]]
       in u == [[(cc "N", log 0.9), (cc "NP", log 0.1), (cc "S[adj]\\NP", log 0.5 + log 0.1)]])
  , expect "cache miss: no readings, typed failure, diagnostic"
      (null (spRoots miss) && trSource (spTagging miss) == Nothing
       && trFailures (spTagging miss) == [TagCacheMiss (tokenKey ["the", "cat", "sleeps", "."]) ["the", "cat", "sleeps", "."]]
       && any ((== TagSourceFailure) . diagKind) (traceDiagnostics (spTrace miss)))
  , expect "cache miss surfaces as a fatal pipeline failure, never a baseline parse"
      (case fatalTagFailures (runPipelineWith (CCGBankParser nestModel) (SourceId "t") "the cat sleeps.") of
         [TagCacheMiss _ _] -> True
         _ -> False)
  , expectEq "the pre-parse check agrees with the pipeline"
      1 (length (textTagFailures nestModel "Bob is red. the cat sleeps."))
  , expect "baseline source: same readings as before, no tag-source decision"
      (trSource (spTagging base) == Just FromBaseline && not (null (spRoots base))
       && null [ () | d <- traceDecisions (spTrace base), decKind d == "tag-source" ])
  , expect "baseline semParse equals semParseWith over baselineTags"
      (map ssScore (spRoots base) == map ssScore (spRoots (semParseWith (baselineTags mini toksBase) mini (SourceId "t") toksBase)))
  ]
  where
    nestModel = withNeST
      [ sentence ["Bob", "is", "red", "."] [[("N", 1)], [("(S[dcl]\\NP)/(S[adj]\\NP)", 1)], [("S[adj]\\NP", 1)], [(".", 1)]]
      , sentence ["the", "cat", "is", "red", "."]
          [[("NP[nb]/N", 1)], [("N", 1)], [("(S[dcl]\\NP)/(S[adj]\\NP)", 1)], [("N", 1)], [(".", 1)]] ]
    wrongTag = withNeST [ sentence ["Bob", "is", "red", "."] [[("N", 1)], [("(S[dcl]\\NP)/(S[adj]\\NP)", 1)], [("N", 1)], [(".", 1)]] ]
    good = parseText nestModel "Bob is red."
    rescued = parseText wrongTag "Bob is red."
    miss = parseText nestModel "the cat sleeps."
    base = parseText mini "Bob is red."
    toksBase = head (ccgDocumentTokens "Bob is red.")

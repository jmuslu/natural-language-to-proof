-- | Where a sentence's supertag candidates come from: the one seam between a
-- tagger and the chart.
--
-- The standard tagger is NeST-CCG (Tian, Song & Xia, EMNLP 2020), a contextual
-- BERT + attentive-GCN supertagger. It runs in Python (@tagger/nest/@); this
-- module never spawns it. Its output for the parser's /own/ tokens is written
-- once to a plain TSV cache, which is read here. The frequency tagger of
-- "NL2Proof.Syntax.CCGSupertag" is the naive baseline: kept for comparison,
-- as the fallback candidate set, and for model-free tests.
--
-- Tag probabilities only rank chart search. Nothing here reaches Fusion or
-- Reward.
--
-- Cache format (version 1), one record per line, tab-separated:
--
-- > NL2PROOF-TAGCACHE	1
-- > H	<key>	<value>                       header (nest_commit, checkpoint_sha256, torch, hardware, topk, decimals)
-- > S	<sentence key>	<tok1 tok2 ...>       parser tokens, space-separated
-- > T	<i>	<token>	<cat>	<p>	<cat>	<p> ...  one line per token, i = 0..n-1, after its S line
--
-- The sentence key is 'tokenKey' of the parser tokens; the stored tokens are
-- also compared, so a hash collision or tokenizer change is a typed
-- 'TagTokenMismatch', never a silent misalignment.
module NL2Proof.Syntax.TagSource
  ( -- * Choice of tagger
    Tagger(..)
  , taggerName
  , TagSource(..)
    -- * Cache
  , TagCache(..)
  , CachedSentence(..)
  , parseTagCache
  , readTagCache
  , lookupSentence
  , tokenKey
  , nestInputTokens
    -- * Failures and reports
  , TagFailure(..)
  , tagFailureKind
  , renderTagFailure
  , ReadingSource(..)
  , readingSourceName
  , TagReport(..)
    -- * Command-line selection
  , TaggerOptions(..)
  , splitTaggerArgs
  , defaultTagCachePath
  , resolveTagSource
    -- * Candidate sets
  , betaBeam
  , unionTags
  ) where

import Control.Exception (IOException, try)
import Data.Bits (shiftR, xor, (.&.), (.|.))
import Data.Char (ord)
import Data.List (intercalate)
import qualified Data.Map.Strict as M
import Data.Word (Word64, Word8)
import Numeric (showHex)
import Text.Read (readMaybe)

import NL2Proof.Syntax.CCGBank (CCat, parseCCGCat)

-- | Which tagger the user selected.
data Tagger = TaggerNeST | TaggerBaseline deriving (Eq, Ord, Show)

taggerName :: Tagger -> String
taggerName TaggerNeST = "nest"
taggerName TaggerBaseline = "baseline"

-- | The tag source installed in a model. 'TagBaseline' needs no IO and is the
-- library default (so model-free tests keep their pinned outputs); the tools
-- default to 'TagNeST' and fail loudly when its cache cannot serve a sentence.
data TagSource = TagBaseline | TagNeST TagCache

-- | One cached sentence: the parser tokens and, per token, NeST's top-k
-- categories with rounded probabilities. A category that does not parse is
-- kept as its string so the lookup can report it.
data CachedSentence = CachedSentence
  { csTokens :: [String]
  , csTags   :: [[(String, Either String CCat, Double)]]
  }

data TagCache = TagCache
  { tcPath    :: FilePath
  , tcHeader  :: [(String, String)]
  , tcEntries :: M.Map String CachedSentence
  }

-- | Typed tagging failures. Cache-file failures stop a tool before it parses;
-- per-sentence failures leave that sentence without readings and are surfaced
-- as trace diagnostics and in the JSON export. Only 'TagUnparseableCategory'
-- is non-fatal: that one candidate is dropped and the rest are used.
data TagFailure
  = TagCacheMissing FilePath
  | TagCacheMalformed FilePath Int String
    -- ^ file, 1-based line, reason
  | TagCacheMiss String [String]
    -- ^ sentence key, parser tokens
  | TagTokenMismatch Int String String
    -- ^ token index, parser token, cached token (or a count mismatch)
  | TagUnparseableCategory Int String String
    -- ^ token index, token, category string
  | TagNoCandidates Int String
    -- ^ token index, token: nothing usable survived
  deriving (Eq, Show)

tagFailureKind :: TagFailure -> String
tagFailureKind f = case f of
  TagCacheMissing _ -> "cache-missing"
  TagCacheMalformed {} -> "cache-malformed"
  TagCacheMiss _ _ -> "cache-miss"
  TagTokenMismatch {} -> "token-mismatch"
  TagUnparseableCategory {} -> "unparseable-category"
  TagNoCandidates _ _ -> "no-candidates"

renderTagFailure :: TagFailure -> String
renderTagFailure f = case f of
  TagCacheMissing p -> "NeST tag cache not found: " ++ p ++ remedy
  TagCacheMalformed p n why -> "NeST tag cache " ++ p ++ " line " ++ show n ++ ": " ++ why
  TagCacheMiss k ts -> "sentence not in NeST tag cache (key " ++ k ++ "): " ++ unwords ts ++ remedy
  TagTokenMismatch i a b -> "token " ++ show i ++ ": parser token " ++ show a
    ++ " but cached token " ++ show b ++ "; rebuild the cache with the current tokenizer" ++ remedy
  TagUnparseableCategory i w c -> "token " ++ show i ++ " " ++ show w
    ++ ": NeST category " ++ show c ++ " does not parse; candidate dropped"
  TagNoCandidates i w -> "token " ++ show i ++ " " ++ show w ++ ": no usable NeST candidate"
  where
    remedy = "\n  run tagger/nest/write_cache.py on these texts, or pass --tagger baseline"
      ++ " to use the naive frequency tagger"

-- | Which candidate set produced the returned readings.
data ReadingSource = FromBaseline | FromNeST | FromNeSTPlusBaseline
  deriving (Eq, Ord, Show)

readingSourceName :: ReadingSource -> String
readingSourceName FromBaseline = "baseline"
readingSourceName FromNeST = "nest"
readingSourceName FromNeSTPlusBaseline = "nest+baseline"

-- | Per-sentence tagging record.
data TagReport = TagReport
  { trTagger        :: Tagger
  , trSource        :: Maybe ReadingSource
    -- ^ The candidate set of the returned readings (or of the last attempt
    -- when none). 'Nothing' after a fatal failure: nothing was parsed.
  , trFallbackTried :: Bool
    -- ^ NeST candidates gave no parse, so NeST ∪ baseline was tried.
  , trRescued       :: Bool
    -- ^ ... and that retry returned readings.
  , trFailures      :: [TagFailure]
  , trOffered       :: [[(CCat, Double)]]
    -- ^ Per token, the candidates of 'trSource' (what Explain shows).
  , trFirstPass     :: [Int]
    -- ^ Per token, how many candidates the selected tagger offered.
  }

--------------------------------------------------------------------------------
-- Command-line selection
--------------------------------------------------------------------------------

-- | @--tagger nest|baseline@ and @--tag-cache FILE@ (also @--opt=value@).
data TaggerOptions = TaggerOptions
  { toTagger :: Maybe Tagger
  , toCache  :: Maybe FilePath
  } deriving (Eq, Show)

-- | Remove the tagger options from an argument list; duplicates, unknown
-- taggers and a cache for the baseline are errors.
splitTaggerArgs :: [String] -> Either String (TaggerOptions, [String])
splitTaggerArgs = go (TaggerOptions Nothing Nothing) []
  where
    go o acc [] = case o of
      TaggerOptions (Just TaggerBaseline) (Just _) ->
        Left "--tag-cache applies only to --tagger nest"
      _ -> Right (o, reverse acc)
    go o acc (a : rest)
      | a == "--tagger", (v : rest') <- rest = setTagger o acc v rest'
      | Just v <- strip "--tagger=" a = setTagger o acc v rest
      | a == "--tag-cache", (v : rest') <- rest = setCache o acc v rest'
      | Just v <- strip "--tag-cache=" a = setCache o acc v rest
      | a `elem` ["--tagger", "--tag-cache"] = Left (a ++ " needs a value")
      | otherwise = go o (a : acc) rest
    setTagger o acc v rest = case (toTagger o, v) of
      (Just _, _) -> Left "--tagger given more than once"
      (_, "nest") -> go o { toTagger = Just TaggerNeST } acc rest
      (_, "baseline") -> go o { toTagger = Just TaggerBaseline } acc rest
      _ -> Left ("--tagger must be nest or baseline, not " ++ show v)
    setCache o acc v rest
      | toCache o /= Nothing = Left "--tag-cache given more than once"
      | null v = Left "--tag-cache needs a file"
      | otherwise = go o { toCache = Just v } acc rest
    strip p s = if take (length p) s == p then Just (drop (length p) s) else Nothing

-- | Where the cache writer puts the cache by default (git-ignored).
defaultTagCachePath :: FilePath
defaultTagCachePath = "tagger/nest/cache/tags.tsv"

-- | The selected tag source; NeST (the default) reads its cache now, so a
-- missing or malformed cache stops the tool before any model load.
resolveTagSource :: TaggerOptions -> IO (Either TagFailure (Tagger, TagSource))
resolveTagSource o = case toTagger o of
  Just TaggerBaseline -> pure (Right (TaggerBaseline, TagBaseline))
  _ -> fmap (\c -> (TaggerNeST, TagNeST c)) <$> readTagCache (maybe defaultTagCachePath id (toCache o))

--------------------------------------------------------------------------------
-- Keys and token alignment
--------------------------------------------------------------------------------

-- | FNV-1a 64 of the UTF-8 bytes of the tokens joined by tabs, as
-- @fnv1a64:<16 hex digits>@. Computed only here; the cache writer copies the
-- key printed by @nl2proof-tag-tokens@.
tokenKey :: [String] -> String
tokenKey toks = "fnv1a64:" ++ pad (showHex h "")
  where
    h = foldl step 0xcbf29ce484222325 (concatMap utf8 (intercalate "\t" toks))
    step :: Word64 -> Word8 -> Word64
    step acc b = (acc `xor` fromIntegral b) * 0x100000001b3
    pad s = replicate (16 - length s) '0' ++ s

utf8 :: Char -> [Word8]
utf8 ch
  | c < 0x80 = [fromIntegral c]
  | c < 0x800 = map fromIntegral [0xc0 .|. shiftR c 6, cont c]
  | c < 0x10000 = map fromIntegral [0xe0 .|. shiftR c 12, cont (shiftR c 6), cont c]
  | otherwise = map fromIntegral [0xf0 .|. shiftR c 18, cont (shiftR c 12), cont (shiftR c 6), cont c]
  where
    c = ord ch
    cont x = 0x80 .|. (x .&. 0x3f)

-- | The tokens NeST is shown: the parser's tokens one-for-one, with brackets
-- and double quotes in CCGbank's spelling (NeST was trained on it). Words are
-- never split or merged, so token @i@ of NeST's output is parser token @i@;
-- e.g. the parser keeps @John's@ and @well-known@ whole, and so does this.
nestInputTokens :: [String] -> [String]
nestInputTokens = go False
  where
    go _ [] = []
    go open (t : ts) = case t of
      "\"" -> (if open then "''" else "``") : go (not open) ts
      "(" -> "-LRB-" : go open ts
      ")" -> "-RRB-" : go open ts
      "[" -> "-LSB-" : go open ts
      "]" -> "-RSB-" : go open ts
      "{" -> "-LCB-" : go open ts
      "}" -> "-RCB-" : go open ts
      _ -> t : go open ts

--------------------------------------------------------------------------------
-- Reading the cache
--------------------------------------------------------------------------------

readTagCache :: FilePath -> IO (Either TagFailure TagCache)
readTagCache path = do
  r <- try (readFile path) :: IO (Either IOException String)
  pure $ case r of
    Left _ -> Left (TagCacheMissing path)
    Right s -> length s `seq` parseTagCache path s

parseTagCache :: FilePath -> String -> Either TagFailure TagCache
parseTagCache path contents = case zip [1 :: Int ..] (lines contents) of
  ((_, l) : rest) | splitTabs l == ["NL2PROOF-TAGCACHE", "1"] -> go [] M.empty rest
  ((n, _) : _) -> bad n "first line must be NL2PROOF-TAGCACHE<TAB>1"
  [] -> bad 1 "empty file"
  where
    bad n why = Left (TagCacheMalformed path n why)
    go hdr acc [] = Right (TagCache path (reverse hdr) acc)
    go hdr acc ((n, l) : rest) = case splitTabs l of
      [""] -> go hdr acc rest
      ["H", k, v] -> go ((k, v) : hdr) acc rest
      ("H" : _) -> bad n "header needs exactly a key and a value"
      ["S", key, toks] -> do
        let ws = words toks
            (tls, rest') = splitAt (length ws) rest
        if null ws then bad n "sentence has no tokens" else pure ()
        if key /= tokenKey ws then bad n ("key does not match tokens (expected " ++ tokenKey ws ++ ")") else pure ()
        rows <- mapM tokenLine (zip3 [0 ..] ws (tls ++ repeat (n, "")))
        let entry = CachedSentence ws rows
        case M.lookup key acc of
          Just old | csTokens old /= ws -> bad n "conflicting entries for one key"
          Just _ -> go hdr acc rest'
          Nothing -> go hdr (M.insert key entry acc) rest'
      _ -> bad n "expected an H, S or T record in sequence"
    tokenLine (i, w, (n, l)) = case splitTabs l of
      ("T" : ix : tok : cands)
        | readMaybe ix /= Just (i :: Int) -> bad n ("expected token index " ++ show i)
        | tok /= w -> bad n ("token " ++ show tok ++ " does not match S record token " ++ show w)
        | odd (length cands) -> bad n "categories and probabilities must alternate"
        | otherwise -> mapM (cand n) (pairs cands)
      _ -> bad n ("expected T record for token " ++ show i)
    cand n (c, p) = case readMaybe p :: Maybe Double of
      Just x | x > 0, x <= 1 -> Right (c, parseCCGCat c, x)
      _ -> bad n ("probability must be in (0,1]: " ++ show p)
    pairs (a : b : xs) = (a, b) : pairs xs
    pairs _ = []

splitTabs :: String -> [String]
splitTabs s = case break (== '\t') s of
  (a, []) -> [a]
  (a, _ : b) -> a : splitTabs b

-- | NeST candidates for one sentence, as log-probabilities, through the same
-- β-beam (relative to the top) and k cap as the baseline. Fatal failures are
-- 'Left'; dropped unparseable categories come back as warnings.
lookupSentence :: Double -> Int -> TagCache -> [String] -> Either TagFailure ([[(CCat, Double)]], [TagFailure])
lookupSentence _ _ _ [] = Right ([], [])
lookupSentence beta kmax cache toks = do
  let key = tokenKey toks
  cs <- maybe (Left (TagCacheMiss key toks)) Right (M.lookup key (tcEntries cache))
  checkTokens 0 toks (csTokens cs)
  rows <- mapM row (zip3 [0 ..] toks (csTags cs))
  pure (map fst rows, concatMap snd rows)
  where
    checkTokens _ [] [] = Right ()
    checkTokens i (a : as) (b : bs)
      | a == b = checkTokens (i + 1) as bs
      | otherwise = Left (TagTokenMismatch i a b)
    checkTokens i as bs = Left (TagTokenMismatch i (unwords as) (unwords bs))
    row (i, w, cands) =
      let good = betaBeam beta kmax [ (c, log p) | (_, Right c, p) <- cands ]
          warns = [ TagUnparseableCategory i w s | (s, Left _, _) <- cands ]
      in if null good then Left (TagNoCandidates i w) else Right (good, warns)

-- | Keep candidates within @beta@ of the best probability, at most @k@, best
-- first (input scores are log-probabilities).
betaBeam :: Double -> Int -> [(CCat, Double)] -> [(CCat, Double)]
betaBeam beta k xs = case xs of
  [] -> []
  _ -> let top = maximum (map snd xs)
       in take k [ x | x@(_, s) <- xs, s >= top + log beta ]

-- | NeST ∪ baseline for the fallback pass. NeST candidates keep their scores;
-- a baseline-only candidate scores its own log-probability plus the token's
-- lowest NeST score, so it ranks below every NeST candidate.
unionTags :: [[(CCat, Double)]] -> [[(CCat, Double)]] -> [[(CCat, Double)]]
unionTags = zipWith merge
  where
    merge nest base =
      let floor' = minimum (0 : map snd nest)
      in nest ++ [ (c, s + floor') | (c, s) <- base, c `notElem` map fst nest ]

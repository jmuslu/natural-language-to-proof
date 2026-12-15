# NeST-CCG as the standard tagger: measured result

NeST-CCG (Tian, Song & Xia, EMNLP 2020; 425-tag BERT-large checkpoint,
sha256 `d6cf047f…4f84`, clone 5a1dbc2 + `tagger/nest/nest_modern_torch.patch`,
torch 2.15.0+cpu) replaces the context-free frequency tagger as the source of
supertag candidates. The frequency tagger stays as the naive baseline and as the
fallback candidate set (NeST ∪ baseline, baseline-only tags ranked below every
NeST tag) when NeST tags give no parse. Same β = 0.01 beam and k = 20 for both.
Everything from the chart on is unchanged. CPU only.

## Frozen 208 panel (`--parser default --nominal-nouns known-only`)

Cases sha256 `1639b17e…fdb89`; cache `research/nest/panel208.tagcache.tsv`
(207 sentences, 181 KB).

| tagger | exact | strict-wrong | no-parse | incomplete |
|---|---:|---:|---:|---:|
| baseline (`--tagger baseline`) | 70 | 36 | 101 | 1 |
| NeST (`--tagger nest`, default) | 77 | 40 | 90 | 1 |

The baseline run reproduces the accepted 70/36/101/1 observations exactly
(every response identical to a 73bf85b build apart from the additive `tagging` key).

Transitions baseline → NeST:

| transition | n | ids |
|---|---:|---|
| exact → exact | 70 | |
| exact → anything else | 0 | |
| no-parse → exact | 6 | pw-cond-ground-coord-1/-2, folio-extended-conditional-anaphora-1/-2, folio-mixed-relative-neg-2/-3 |
| no-parse → wrong | 5 | see below |
| wrong → exact | 1 | prover-existential_nominal-1 |
| wrong → wrong | 35 | |
| no-parse → no-parse | 90 | |
| incomplete → incomplete | 1 | |

New wrong readings (each was a no-parse; NeST tags now reach a typed reading the
downstream layers get wrong):

- pw-cond-generic-1, -2 (`If something is kind/red then it is …`): parses now; `something` adds a `thing(r0)` restriction the gold omits (existing sortal policy, not a tag error).
- pw-universal-bare-1 (`Blue, furry people are kind.`): parses now; restriction order `blue, furry, person` vs gold `person, blue, furry` (comma-list composition order).
- folio-mixed-relative-neg-1 (`All plates that do not glow …`): parses now; `plates` not lemmatized to `plate` (the regular-plural policy lacks its POS evidence here).
- prover-person-pronoun-1 (`Everyone is rational or emotional (or both).`): fallback rescue; the parenthetical `(or both)` becomes a third disjunct `both(r0)`.

Tagging: NeST offers 1.05 candidates/token after the beam (baseline 11.21).
NeST alone parsed 103 of 211 sentences; the fallback ran on 108 and rescued 16
(one changed the outcome: prover-person-pronoun-1, no-parse → wrong; the other 15
are in cases wrong under both taggers). No tagging failures.

Of the 12 failures previously attributed to tags alone, 7 became exact. NeST
being right about a tag is not enough when the semantic layer, sortal policy or
composition order is what fails; the remaining no-parses are mostly not tag errors.

## ProofWriter OWA depth-5 dev, first 120 theories (`--questions`)

Cache of the 2,124 distinct sentences built in 13m52s (not committed;
`write_cache.py --texts`); each coverage run ~2–3 min.

| tagger | theory sentences exact | facts | rules | questions | whole theories |
|---|---:|---:|---:|---:|---:|
| baseline | 86.7% | 89.7% | 82.8% | 90.5% | 32/120 |
| NeST | 100.0% | 100.0% | 100.0% | 100.0% | 120/120 |

NeST: 1.01 candidates/token (baseline 10.59); 20 fallback rescues among the
2,124 distinct sentences. ProofWriter is a small synthetic vocabulary; 100% here
says the earlier gap was the tagger, not that the parser is solved (see the
panel above).

## Reproduce

```sh
tagger/nest/venv/bin/python -I tagger/nest/write_cache.py --jsonl cases.jsonl --field text \
  --output research/nest/panel208.tagcache.tsv
python3 test/fidelity/run.py --cases cases.jsonl --binary "$(cabal list-bin nl2proof-fidelity-json)" \
  --parser default --nominal-nouns known-only --tagger nest --tag-cache research/nest/panel208.tagcache.tsv \
  --output research/runs/nest208/report.json        # and --tagger baseline
proofwriter-coverage --tag-cache pw.tsv --owa --split dev --limit 120 --questions   # and --tagger baseline
```

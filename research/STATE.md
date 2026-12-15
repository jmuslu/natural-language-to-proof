# Research state

last pushed: be555b3; reviewed either source and results committed on astra/research.

Original ASTRA_GOAL remains active; linguistic design first overrides phase order.
No new model/LLM/answer benchmarks until representative ProverQA >=90% exact and
near-zero wrong. Gate CLOSED. Local independent fidelity/Explain audits allowed.
Owner authorizes full access/no prompts and saved usage resets across restarts.
Shell verified working; never supply sandbox_permissions. Actual list_agents on
this refresh observed root plus eight running specialists; not all32 slots tested.
Root alone STATE/LOG/cabal/integration; workers own separate astra branches/worktrees.
Never main/tags/raw datasets/secrets. Explicit staging and all gates before push.

## Supertagger

Standard tagger: NeST-CCG (contextual, from `tagger/nest` cache via
`NL2Proof.Syntax.TagSource`). The CCGbank frequency tagger is a naive count-based
baseline (`--tagger baseline`): comparison, fallback (NeST ∪ baseline when NeST
tags give no parse) and model-free tests. Frozen-panel numbers below are baseline
numbers; NeST on the same 208: 77/40/90/1, no exact regressions
(research/NEST_TAGGER_RESULT.md).

## Next three actions

1. Source/result/prose approved (87d1658), committed and pushed0bc2323.
   Resume reviewed docs queue below; all gates per serial merge.
   Source/default and optional results already independently approved. No source
   changes after gates. Default all208 observations byte-identical accepted
   baseline d3e34d6a;70 exact/36 strictwrong/101 no-parse/1 incomplete. Explicit
   disabled identical except execution metadata. Enabled73/35/99/1: Nathalia,
   Mira,Noel sole-exact gains; full bird wrong→no-parse;204 complete records
   unchanged, no new wrong ANYcontract, no exact regressions or origin failures.
   Evidence research/runs/either-integration-default and either-policy-*.
2. Archive ignored worker evidence and remove integrated worktrees only after
   owned-file/commit verification. Workers resumed notes-only cached-result
   audits; obtain their final commits before cleanup. Preserve reviewer worktree.
3. Resume held reviewed-followups-queue.py (remove hold-followups marker only
   after current merge committed/pushed). Merge one at a time, all gates/replay.
   Remaining: prover-panel-contract37b9776, something-origin-planaf00f69,
   gold-construction-matrixfbf436e, unknown-name-policy38d164f,
   either-occurrence-designf440c1b. Later approved docs plural-modifier-audit,
   fidelity-order-audit,name-policy-consistency; inspect current heads/reviews.

## Validated release evidence

All36 Haskell suites/2138checks,131 Python/no skips or xfails, build,oracle,
Explain,hand4,privatecarrier17 and real Explain policy controls PASS.
Default session69235 and optional sessions38275/10027 complete; no producer active.
Binary21c2c992bb7b141a9529c3ea2631f5d665cde99a9f333719ce961b64f279dcf9.
Frozen208 IDs206texts SHA1639b17ef41c4b905a10b1bdd7160adb1b415aca36c29f10d6254bca723fdb89.
All2000 ordered training input hashes unchanged,1875 readable125 missing.
Review source dc84e7a,default9b9174e,disabledde35fcc,enabledcdbb96d.
Replay helper now either-integration-default, verified either-release replay;
serial helper hand binary advanced likewise. Both actual exporter envs required.
No scoring/gold changes. Existing capitalization name heuristics retained;
corpus export does not expose full COr provenance tree. Origin proof supported
by separate reviewed source/synthetic tests. Explain replay plan still deferred.

## Preservation and memory

Global loader/reader token cap3, scripts/with-ccgbank-slot.py,
~/astra-wt/.ccgbank-slots. First Explain163072KiB; largestreader298240KiB
(floor10GB/peak32); conservative3 retained. Latest optionalpeak177280KiB.
Preserve original dirty bench/reasoning/{report.py,solver.py,test_report.py,
test_solver.py,llm.py,test_llm.py},research/SEAMS.md,
research/{plot-risk-coverage.py,requirements-figures.txt}. No stash/reset/add-all.
State history in ignored research/runs/state-before-either-release.md;
worktree evidence archives retained. Original B–H unfinished. Inventories and
CONSTRUCTIONS/DESIGN delivered; further construction fidelity work remains.

- Active serial integration: prover-panel-contract (37b9776), preserve dirty work; all gates/fidelity passed in research/runs/serial-merges/prover-panel-contract; committing/pushing now.

- Active serial integration: something-origin-plan (af00f69), preserve dirty work; all gates/fidelity passed in research/runs/serial-merges/something-origin-plan; committing/pushing now.


## Active next specialists

All full-access, isolated from released0bc2323; no new source/policy activations.
Seven workers: panel-sampler (pure suppliedseed algorithm, no actualdraw),
panel-sampler-controls (independent synthetic vectors), nominal-intersection-admission,
plural-lemma-design, particle-offer-audit (tool only, no load), either-next-boundary,
explain-witness-update. Reviewer independent. New branches/worktrees same names.
Old source audit notes preserved; assembled either-result-audits7ba0976 pending
aggregate reviewer approval. Retain old worktrees until auditnotes integrated.
Serial reviewed-followups session91268 active, logfile reviewed-followups-resumed.log;
prover-panel-contract pushed3d763e3, currently something-origin-plan gates.

- Active serial integration: gold-construction-matrix (fbf436e), preserve dirty work; all gates/fidelity passed in research/runs/serial-merges/gold-construction-matrix; committing/pushing now.

- Active serial integration: unknown-name-policy (38d164f), preserve dirty work; all gates/fidelity passed in research/runs/serial-merges/unknown-name-policy; committing/pushing now.

- Active serial integration: either-occurrence-design (f440c1b), preserve dirty work; all gates/fidelity passed in research/runs/serial-merges/either-occurrence-design; committing/pushing now.

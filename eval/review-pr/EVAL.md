# Eval: review-pr

Target: the finding step of `/code-reviewer:review-pr`, from the fetch of the PR to `findings.json`. The review page is not part of it.
Goal: a cheaper or faster review must still find each bug that the version before it finds.

## How a run works

1. `run.py` makes a throwaway repository for the case. `main` holds the base side, and the PR branch the head side. A history case takes both sides from two commits of this repository, without their history, so no review can read the later fix.
2. The plugin gets copied without `eval/`, so no review can read the answers. `bin/gh` stands in for `gh`: it answers from files and refuses every write.
3. A headless session starts the find step. Haiku drives it. The reviewers use the models of their agent files.
4. Sonnet compares `findings.json` with `defects.json` and says which known bugs the review names.

```bash
bash eval/review-pr/run.sh --arm before=39fb08b:orchestrator --arm after=. --runs 3 --out /tmp/review-eval
```

An arm is a git ref or a plugin folder. The commit `39fb08b` is version 3.12.1. Use the flow `orchestrator` for it and for older versions. A run costs US$0.40 to US$1.10.

## Cases

| Case | Known bugs | Source |
|---|---|---|
| `orders-api` | 12 | Python API with planted bugs |
| `webhook-worker` | 12 | TypeScript worker with planted bugs |
| `history-post-hook` | 2 | the review body hook of 3.4.0 |
| `history-review-draft` | 2 | the review draft panel of 3.12.0 |
| `history-okf-migration` | 5 | the OKF migration script |
| `history-signal-miners` | 2 | the git and PR signal miners |

Each history bug was reproduced or read at the old commit. All but `flag-before-subcommand` have a later fix in this repository.

## Rule

A new reviewer set ships only when it finds each known bug that the version before finds, when its total is not lower, and when its mean cost and mean time are lower.

## Result of 2026-12-23

Six cases with 35 known bugs, three runs each, so 105 is the most that a version can find.

| Version | Known bugs found | Mean cost | Findings per run |
|---|---|---|---|
| 3.12.1: orchestrator and five reviewers | 102 | $0.89 | 13.8 |
| one Opus reviewer over five scopes, and scripts | 101 | $0.41 | 11.9 |
| **3.13.0: five reviewers, and scripts** | **102** | **$0.65** | 15.1 |

Every version misses `draft-gets-page-style` in every run.

The one-reviewer version lost on the rule. It missed `flag-before-subcommand` in one of three runs. Before a prompt fix, it also missed a CSV formula injection in `orders-api` in five of five runs. The five reviewers found it in every run. That bug is not in the answer key, so the totals do not show it.

Two more candidates had one run on each planted case. One Sonnet reviewer found 24 of 24 for about $0.15. It has no three runs on all cases, so nothing says that it holds. Five Haiku reviewers found 22 of 24 for about $0.05 and missed a critical bug, so they got no second run.

### Time

The 18 runs of 3.12.1 took 202 s on average, on a machine with much other work, so that number does not compare. On a quiet machine, three cases give:

| Case | 3.12.1, one run | 3.13.0, mean of three runs |
|---|---|---|
| `orders-api` | 188 s | 65 s |
| `webhook-worker` | 161 s | 57 s |
| `history-post-hook` | 161 s | 79 s |
| Mean | 170 s | 67 s |

## Limits

- The known bugs are near the ceiling: most versions find almost all of them. A total that is the same does not prove that two versions are equal. Read the findings outside the answer key too.
- One missed bug in 18 runs can be chance.
- The key holds correctness, security, ops, test, and simplicity bugs in small PRs of Python, TypeScript, and shell. It says nothing about a large PR.
- The cost covers the finding step only. A full review with the page cost $1.93 on PR 12. Nobody measured that for 3.12.1.

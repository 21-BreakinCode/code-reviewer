# code-reviewer

> Multi-agent PR review with a per-repo policy layer

Runs five reviewers in parallel on a PR: correctness, tests, security, ops, and simplicity (ponytail and /simplify rules). If the repo has a local review policy, a sixth reviewer cites the repo's own red-flags, pitfalls, and hotspots. Includes `refresh-policy`, which learns that policy from merged git and PR history. Each finding says why the change is worth making. A script looks up each quoted line in git, sets the verdict, and writes the report. After the report, it builds a local review page in GitHub colors, in light or dark mode: architecture diagrams when the PR changes the structure of the code, then each finding with the real code and inline diffs as evidence. You answer on the page and paste the reply into the chat. Each reply makes a new page version that shows what changed and answers the questions of your last reply. When every finding has a call, the page shows the review draft as its first panel. The new version folds each finding that you decided as Block, Suggest, or Nit, and leaves out each finding that you skipped. Claude posts the GitHub review after your approval. Before Claude posts a review or a PR comment with `gh`, a hook checks that the body has only the sections Blocker, Suggestion, and Nit, in that order, that no item claim is a question to the author, and that it has no Claude Code footer. If the body breaks a rule, Claude shows you the problems and asks. With your OK, it posts the body anyway with `CODE_REVIEWER_STYLE_OK=1` in front of `gh`. `/code-reviewer:re-review` checks the earlier findings against new commits and reviews only the files whose PR diff changed. `/code-reviewer:clean` deletes the reviews of merged PRs and keeps your calls in `calls.jsonl`. `/code-reviewer:walkthrough` walks you through a PR in the chat, one stop at a time, with diagrams and check questions, and ends with the impact of the PR. The review page is inspired by answer-me-with-html (MIT) by QingYunA, and is built with this plugin's fork of it in `lib/am.mjs`.

## Install

```bash
claude plugin install code-reviewer@21-cc-plugins
```

## Commands

- **`/code-reviewer:clean`** — Delete the stored reviews and pages of merged PRs
- **`/code-reviewer:re-review`** — Review a PR again after new commits: check the last findings and run the full review again
- **`/code-reviewer:review-pr`** — Multi-agent PR review with an interactive review page: five common reviewers plus an optional repo-specific policy layer
- **`/code-reviewer:walkthrough`** — Walk through a PR step by step in the chat: a learning path, diagrams that grow one part at a time, and check questions

## Where you answer a review

When Plannotator is on the machine, the review opens its review window: the PR diff, with each finding as a comment on its line. The first word of a comment is the call: Block, Suggest, Nit, or Skip. Keep a comment to send it, edit its first word to change the call, or delete it to skip the finding. Write Discuss and a question to talk a finding over first. You can add your own comments on any line. Press Send Feedback, and the answers come back to the session with no paste. The review page stays one link away, with the evidence of each finding.

Without Plannotator, the review ends in the review page: you answer on the page, press Reply, and paste the reply into the chat. The same page flow runs when Plannotator refuses the comments, or when you close the window with no answers. [Plannotator](https://plannotator.ai) is a separate tool, and the plugin needs version 0.29 or newer of it for the window.

## Configuration

| Variable | Default | Description |
|---|---|---|
| `CODE_REVIEWER_POLICY_DIR` | `—` | Repo review-policy dir. A relative value resolves against the main clone root. Unset means the policy layer is off. |

The policy reviewer loads at most 30,000 characters of the policy. It drops each file past that budget from the review. To change the budget for one repository, set `budget: <characters>` in the frontmatter of the policy dir's `index.md`.

---

Part of the [21-cc-plugins](https://github.com/21-BreakinCode/cc-plugins) marketplace.

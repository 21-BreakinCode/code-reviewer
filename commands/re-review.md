---
description: "Review a PR again after new commits: check the last findings and review what changed"
argument-hint: "<pr-number>"
allowed-tools: ["Bash", "Read", "Write", "Edit", "Agent", "AskUserQuestion"]
---

# Re-review a PR

**PR Number**: $ARGUMENTS

A re-review is round 2 or later of a PR that `/code-reviewer:review-pr` reviewed. It reads the last round from the review store, so it works after `/compact`. Two jobs run in parallel: `followup-checker` judges each finding of the last round against the new commits, and the review runs on the files whose PR diff changed since that round. A finding of the last round that is still open comes back with its id. The new page starts with "What changed since the last review".

## Step 1: Validate input

If `$ARGUMENTS` is empty or not numeric, tell the user:

> Usage: `/code-reviewer:re-review <pr-number>` (for example, `/code-reviewer:re-review 5`)

Then stop. Then run `node --version`. If `node` is not found, or its major version is lower than 20, stop. Tell the user that the review page needs Node.js 20 or newer.

## Step 2: Fetch PR metadata

Run the command of Step 2 of `${CLAUDE_PLUGIN_ROOT}/commands/review-pr.md`, with its gh account fallback. Keep `GH_LOGIN`.

## Step 3: Find the last round

```bash
bash ${CLAUDE_PLUGIN_ROOT}/lib/review-store.sh latest "<PR url>"
```

If it fails, tell the user that this PR has no stored review, and that `/code-reviewer:review-pr <number>` starts one. Then stop. Otherwise, keep its `REVIEW_DIR` as `PRIOR_DIR`. Read these from `PRIOR_DIR`:

- `OLD_HEAD`: `headRefOid` in `pr.json`.
- `REPO_ROOT`: the `(repo <path>)` part of the `Review files:` line of `report.md`. If you run in another clone of the same repo, use the current clone root.

If `OLD_HEAD` is the same as the new `headRefOid`, the author pushed nothing new. Ask with `AskUserQuestion`: "Review the same head again" or "Stop". For "Stop", stop.

## Step 4: Find the latest base and fetch

Run Step 3 of `${CLAUDE_PLUGIN_ROOT}/commands/review-pr.md`: keep `LATEST_BASE`, check the local commits, and ask before you fetch. Also check `OLD_HEAD` with `git cat-file -e`. A rewritten branch can make `OLD_HEAD` missing. That is not an error: `followup-checker` then compares files at the new head only.

## Step 5: Make the new round

```bash
bash ${CLAUDE_PLUGIN_ROOT}/lib/review-store.sh new "<PR url>" "<GH_LOGIN, or empty>"
```

Keep `REVIEW_DIR`. It is the next round dir, next to `PRIOR_DIR`.

## Step 6: Run both jobs in parallel

Read `${CLAUDE_PLUGIN_ROOT}/references/find-step.md` and follow it with `PRIOR_DIR` and an empty `CONTEXT`: the script takes the context from the last round. Change two things:

1. In its step 2, launch `code-reviewer:followup-checker` in the same message as the reviewers. Launch it also when `AGENTS` is `none`. Its prompt:

```
PRIOR_DIR=<path>
REVIEW_DIR=<path>
REPO_ROOT=<path>
OLD_HEAD=<sha>
NEW_HEAD=<headRefOid>
PR_URL=<url>
GH_LOGIN=<login, or empty>
```

2. Start its step 3 only after every agent returned, because the script reads `followup.json`. It brings back each finding that is still open and that the reviewers did not report again.

Show the user the verdict, the finding lines, and the summary line of `followup-checker`. If `followup-checker` returns `error: ...`, show the error. The page is then built without the follow-up table.

## Step 7: Build the page

Run Step 6 of `review-pr.md`, with `PRIOR_DIR=<path>` in the prompt of the page builder. The page shows "What changed since the last review" at the top: each earlier finding with its status and evidence, and the new findings. The earlier answers of the user are suggested again for each finding that has the same id.

Step 6 also runs the answer step, `${CLAUDE_PLUGIN_ROOT}/references/answer-step.md`. With Plannotator on this machine, the user answers in its review window, and its top note counts the fixed and the open findings of the last round. In every other case, the user answers on the page.

## Step 8: The reply loop

When the user pastes a reply from the page, read `${CLAUDE_PLUGIN_ROOT}/references/reply-loop.md` and follow it with the review that the reply title names. The answers from the Plannotator review window go through the same file.

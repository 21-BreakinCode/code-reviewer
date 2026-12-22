---
description: "Multi-agent PR review with an interactive review page: five common reviewers plus an optional repo-specific policy layer"
argument-hint: "<pr-number>"
allowed-tools: ["Bash", "Read", "Write", "Edit", "Agent", "AskUserQuestion"]
---

# Multi-agent PR Review

**PR Number**: $ARGUMENTS

Every run is a new review. For a PR that you reviewed before, run every step again, and build a new page in a new round dir. Never reuse an older review page or an older reply. To check the new commits of a PR against the last review, use `/code-reviewer:re-review <pr-number>`.

## Step 1: Validate input

If `$ARGUMENTS` is empty or not numeric, tell the user:

> Usage: `/code-reviewer:review-pr <pr-number>` (for example, `/code-reviewer:review-pr 5`)

Then stop.

Then run `node --version`. If `node` is not found, or its major version is lower than 20, stop. Tell the user that the review page needs Node.js 20 or newer. Give the install command (macOS: `brew install node`).

## Step 2: Fetch PR metadata

```bash
gh pr view $ARGUMENTS --json number,title,body,url,headRefName,baseRefName,headRefOid,additions,deletions,changedFiles,files,state,author
```

If the command fails, the active gh account can be one that cannot see this repo. List the other accounts with `gh auth status`. For each other account, run the same command again with `GH_TOKEN="$(gh auth token --user <login>)"` in front of `gh`. When one works, set `GH_LOGIN=<login>`, and put the same prefix in front of every later `gh` command of this review. Never run `gh auth switch`, and never print a token. If no account works, tell the user the PR was not found and stop.

Display a brief summary:
- PR title, author, branch, changed file count

## Step 3: Find the latest base

Take `<owner>/<repo>` from the PR `url`.

```bash
gh api "repos/<owner>/<repo>/branches/<baseRefName>" --jq .commit.sha
```

Keep the output as `LATEST_BASE`. If the command fails, `LATEST_BASE` is empty, and the review has no base drift check. Then check which commits the local clone has. If `LATEST_BASE` is empty, run only the first line.

```bash
git cat-file -e "<headRefOid>^{commit}" && echo HEAD_LOCAL=yes || echo HEAD_LOCAL=no
git cat-file -e "<LATEST_BASE>^{commit}" && echo BASE_LOCAL=yes || echo BASE_LOCAL=no
```

If either line says `no`, ask with `AskUserQuestion` before you fetch:

- "Fetch (recommended)": run `git fetch <remote> <baseRefName> "pull/<number>/head"`. `<remote>` is the remote whose URL has `<owner>/<repo>`, usually `origin`. The fetch adds commits to the local clone and changes no branch or file.
- "Skip": the reviewers read the diff only. Without the PR head, there is no review page. Without the latest base, there is no base drift check.

## Step 4: Ask user for context

Ask with `AskUserQuestion`: "What is this PR about? This helps focus the review on what matters." Give two or three short options drawn from the PR title and body, for example "New feature for user authentication" or "Bugfix for login timeout on slow networks". The user can type another answer in the free-text option. Wait for the answer.

## Step 5: Dispatch the orchestrator

Make the review dir. It stays until `/code-reviewer:clean` finds the PR merged.

```bash
bash ${CLAUDE_PLUGIN_ROOT}/lib/review-store.sh new "<PR url>" "<GH_LOGIN, or empty>"
```

Keep `REVIEW_DIR` from the output.

Launch `code-reviewer:pr-review-orchestrator` with the Agent tool and this prompt:

```
Review PR #<number>

PR metadata:
<paste the gh pr view output>

User context: "<user description>"
REVIEW_DIR=<path>
LATEST_BASE=<sha, or empty>
GH_LOGIN=<login, or empty>
PRIOR_FINDINGS=

Run Phase 1 to Phase 6 and emit the report.
```

The orchestrator prepares the shared input and test-merges the PR into the latest base. It resolves the policy dir, dispatches the reviewers in parallel, and writes the report. It asks no questions. When the orchestrator returns, print its report to the user verbatim. Keep `REPO_ROOT` from its `Review files:` line.

## Step 6: Build the review page

If the local clone does not have the PR head, skip Steps 6 and 7. Tell the user that the review page needs the PR head in the local clone.

Launch `code-reviewer:review-page-builder` with the Agent tool and this prompt:

```
REVIEW_DIR=<path>
REPO_ROOT=<path>
CONTEXT=<user context>
PRIOR_DIR=
```

It writes `page.json`, builds the page with the bundled am CLI, a fork of answer-me-with-html, and the GitHub theme, and returns `PAGE_FILE=<path>`. If it returns `error: ...`, show the error and stop. The report above is then the full result.

Open the page: `open "<PAGE_FILE>"` on macOS, `xdg-open "<PAGE_FILE>"` on Linux. Give the user the path as a `file://` link, and tell them: "Read the page from the top. It shows the architecture before and after the PR, then each finding with its evidence. Answer the questions on the page, press Reply, and paste the reply here."

The page is a local file. Nothing is published.

To fix the page during the same review, edit `<REVIEW_DIR>/page.json`, keep every finding id, and run the builder again: `python3 ${CLAUDE_PLUGIN_ROOT}/lib/build-review-page.py "<REVIEW_DIR>" "<REPO_ROOT>"`. Then tell the user to reload the page. A reload clears the answers that are not in a reply yet.

## Step 7: The reply loop

When the user pastes a reply from the page, read `${CLAUDE_PLUGIN_ROOT}/references/reply-loop.md` and follow it with the review that the reply title names. Each reply makes a new page version. The top of the page shows what changed and answers the questions of the user. When every finding has a call, Claude drafts the GitHub review. The page shows the draft as its first panel, "Review draft", and Claude posts it after your approval.

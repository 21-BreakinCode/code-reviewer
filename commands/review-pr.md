---
description: "Multi-agent PR review with an interactive review page: five common reviewers plus an optional repo-specific policy layer"
argument-hint: "<pr-number> [what the PR is about]"
allowed-tools: ["Bash", "Read", "Write", "Edit", "Agent", "AskUserQuestion"]
---

# PR Review

**Arguments**: $ARGUMENTS

Every run is a new review. For a PR that you reviewed before, run every step again, and build a new page in a new round dir. Never reuse an older review page or an older reply. To check the new commits of a PR against the last review, use `/code-reviewer:re-review <pr-number>`.

## Step 1: Validate input

The first word of the arguments is the PR number, `<number>` below. If it is missing or not numeric, tell the user:

> Usage: `/code-reviewer:review-pr <pr-number> [what the PR is about]` (for example, `/code-reviewer:review-pr 5 new login flow`)

Then stop.

Then run `node --version`. If `node` is not found, or its major version is lower than 20, stop. Tell the user that the review page needs Node.js 20 or newer. Give the install command (macOS: `brew install node`).

## Step 2: Fetch PR metadata

```bash
gh pr view <number> --json number,title,body,url,headRefName,baseRefName,headRefOid,additions,deletions,changedFiles,files,state,author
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
- "Skip": the reviewer reads the diff only. Without the PR head, there is no review page. Without the latest base, there is no base drift check.

## Step 4: Set the context

`CONTEXT` is the text after the PR number in the arguments, unchanged. If there is none, leave it empty: the script then uses the PR title. Do not ask the user what the PR is about.

## Step 5: Find the problems

Make the review dir. It stays until `/code-reviewer:clean` finds the PR merged.

```bash
bash ${CLAUDE_PLUGIN_ROOT}/lib/review-store.sh new "<PR url>" "<GH_LOGIN, or empty>"
```

Keep `REVIEW_DIR` from the output. Then read `${CLAUDE_PLUGIN_ROOT}/references/find-step.md` and follow it with an empty `PRIOR_DIR`. Keep `REPO_ROOT` from its output.

Show the user the verdict, the finding lines, and the path of `report.md`. Do not print the whole report: the review page shows the same findings with their code.

## Step 6: Build the review page

If the local clone does not have the PR head, skip Steps 6 and 7. Tell the user that the review page needs the PR head in the local clone.

Launch `code-reviewer:review-page-builder` with the Agent tool and this prompt:

```
REVIEW_DIR=<path>
REPO_ROOT=<path>
CONTEXT=<user context>
PRIOR_DIR=
```

It writes `page.json`, builds the page with the bundled am CLI, a fork of answer-me-with-html, and the GitHub theme, and returns `PAGE_FILE=<path>`. If it returns `error: ...`, show the error, print `report.md`, and stop. The report is then the full result.

Then save what the round cost. If the script prints `error:`, go on without it.

```bash
python3 ${CLAUDE_PLUGIN_ROOT}/lib/review-usage.py "<REVIEW_DIR>"
```

Then read `${CLAUDE_PLUGIN_ROOT}/references/answer-step.md` and follow it with `REVIEW_DIR` and `PAGE_FILE`. With Plannotator on this machine, the user answers in its review window, on the lines of the PR diff, and the answers come back with no paste. If the answer step says to use the review page, go on here.

Open the page: `open "<PAGE_FILE>"` on macOS, `xdg-open "<PAGE_FILE>"` on Linux. Give the user the path as a `file://` link, and tell them: "Read the page from the top. It shows each finding with its evidence. If the PR changes the structure of the code, it starts with the architecture before and after. Answer the questions on the page, press Reply, and paste the reply here."

The page is a local file. Nothing is published.

To fix the page during the same review, edit `<REVIEW_DIR>/page.json`, keep every finding id, and run the builder again: `python3 ${CLAUDE_PLUGIN_ROOT}/lib/build-review-page.py "<REVIEW_DIR>" "<REPO_ROOT>"`. Then tell the user to reload the page. A reload clears the answers that are not in a reply yet.

## Step 7: The reply loop

When the user pastes a reply from the page, read `${CLAUDE_PLUGIN_ROOT}/references/reply-loop.md` and follow it with the review that the reply title names. Each reply makes a new page version. The top of the page shows what changed and answers the questions of the user. When every finding has a call, Claude drafts the GitHub review. The page shows the draft as its first panel, "Review draft", and Claude posts it after your approval.

The answers from the Plannotator review window go through the same file. The answer step names its part "A reply from Plannotator".

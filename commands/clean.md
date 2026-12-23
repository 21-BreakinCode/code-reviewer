---
description: "Delete the stored reviews and pages of merged PRs"
allowed-tools: ["Bash", "AskUserQuestion"]
---

# Clean the review store

The reviews are in `~/.claude/code-reviewer/reviews/<owner>/<repo>/pr-<number>/`. Each PR dir holds every round, page version, and reply of that PR. This command asks GitHub for the state of each PR, then deletes the dirs of the merged PRs after your approval.

## Step 1: List

```bash
bash ${CLAUDE_PLUGIN_ROOT}/lib/clean-reviews.sh
```

Each line is `<STATE>  <owner>/<repo>#<number>  <dir>`. UNKNOWN means that gh cannot read the PR, for example with a gh account that has no access. The script never deletes an UNKNOWN PR.

Show the user a short table: the count of each state, then each MERGED and CLOSED PR. If no PR is MERGED or CLOSED, tell the user that there is nothing to clean, and stop.

## Step 2: Ask

Ask with `AskUserQuestion`:

- "Delete merged (<n>)": the reviews of the merged PRs.
- "Delete merged and closed (<n>)": also the closed PRs that did not merge. A closed PR can open again.
- "Cancel".

For "Cancel", stop.

## Step 3: Delete

```bash
bash ${CLAUDE_PLUGIN_ROOT}/lib/clean-reviews.sh --delete MERGED
```

For "Delete merged and closed", use `--delete MERGED,CLOSED`. Tell the user how many PR dirs the script deleted. Those are the lines that end with `deleted`. Before each delete, the script saves the user's calls (Block, Suggest, Nit, Skip) to `~/.claude/code-reviewer/calls.jsonl`. They show which findings were worth reporting. If it prints an `error:` line for a PR, it kept the reviews of that PR. Show the line.

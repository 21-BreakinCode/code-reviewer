# The find step of a review

`/code-reviewer:review-pr`, `/code-reviewer:re-review`, and the eval in `eval/review-pr/` run these steps. You need `PR_NUMBER`, `REVIEW_DIR`, `LATEST_BASE`, `GH_LOGIN`, `CONTEXT`, and `PRIOR_DIR`. All but the first two can be empty. `<PLUGIN_ROOT>` is the plugin folder, the parent of the `references/` folder that holds this file.

When `GH_LOGIN` has a value, start the command of step 1 with `export GH_TOKEN="$(gh auth token --user <GH_LOGIN>)" &&`. Never print the token.

## 1. Prepare

If `CONTEXT` has a value, write it to `<REVIEW_DIR>/context.txt` with the Write tool. Never put it, the PR title, or other text of the PR into a shell command, because the shell runs a `$(...)` in it.

Leave out each option whose value is empty.

```bash
python3 "<PLUGIN_ROOT>/lib/prepare-review.py" <PR_NUMBER> "<REVIEW_DIR>" --base "<LATEST_BASE>" --prior "<PRIOR_DIR>"
```

It prints `KEY=value` lines. If it prints `error:`, show the error and stop. Never review a partial diff.

## 2. Review

The `AGENTS` line names the agents to launch. If it is `none`, no file of the PR changed since a last round that every agent finished, so go to step 3.

In ONE message, launch `code-reviewer:<name>` with the Agent tool for each name. The prompt is the printed `KEY=value` lines, unchanged, and one more line:

```
OUT_FILE=<REVIEW_DIR>/raw/<name>.json
```

Claude Code sends a notice when an agent ends. Wait for that notice, and start no Monitor, sleep, or other command to watch the agent or its file. If an agent fails or writes no file, go on: the report names it as an error, and the verdict is then not an approval.

## 3. Assemble

```bash
python3 "<PLUGIN_ROOT>/lib/assemble-report.py" build "<REVIEW_DIR>"
```

It writes `findings.json` and `report.md`, and prints the verdict, one line with its fix for each finding (`<severity>  <id>  <file>:<line>  <claim>`), and `REPORT_FILE=`.

No reviewer sees the findings of another one, so read the lines once for these cases. When you find one, run the command a second time with one option for each pair:

- `--merge <kept id>=<other id>`: two findings have the same root cause in the same code, so one fix solves both. The kept finding gets the sources, the refs, the reason, and the higher severity of both. Two defects on one line stay two findings, and so do a bug and the missing test for it. If you are not sure, do not merge. In a re-review, also compare each new finding with the lines that end in `(from the last review)` and the lines that start with `last review`. For the same problem at the same code, keep the earlier id, so the page shows the earlier call of the user.
- `--order <first id>=<second id>`: both fixes hold, but the second one needs the result of the first, for example a move and then an edit of the moved file.
- `--disagree <id>=<id>`: the fixes of two findings exclude each other. Both stay, and the author picks one.

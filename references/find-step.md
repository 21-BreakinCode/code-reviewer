# The find step of a review

`/code-reviewer:review-pr`, `/code-reviewer:re-review`, and the eval in `eval/review-pr/` run these steps. You need `PR_NUMBER`, `REVIEW_DIR`, `LATEST_BASE`, `GH_LOGIN`, `CONTEXT`, and `PRIOR_DIR`. All but the first two can be empty. `<PLUGIN_ROOT>` is the plugin folder, the parent of the `references/` folder that holds this file.

When `GH_LOGIN` has a value, start the command of step 1 with `export GH_TOKEN="$(gh auth token --user <GH_LOGIN>)" &&`. Never print the token.

## 1. Prepare

Leave out each option whose value is empty.

```bash
python3 "<PLUGIN_ROOT>/lib/prepare-review.py" <PR_NUMBER> "<REVIEW_DIR>" --base "<LATEST_BASE>" --prior "<PRIOR_DIR>" --context "<CONTEXT>"
```

It prints `KEY=value` lines. If it prints `error:`, show the error and stop. Never review a partial diff.

## 2. Review

The `AGENTS` line names the agents to launch. If it is `none`, no file changed since the last round, so go to step 3.

In ONE message, launch `code-reviewer:<name>` with the Agent tool for each name. The prompt is the printed `KEY=value` lines, unchanged, and one more line:

```
OUT_FILE=<REVIEW_DIR>/raw/<name>.json
```

Claude Code sends a notice when an agent ends. Wait for that notice, and start no Monitor, sleep, or other command to watch the agent or its file. If an agent fails or writes no file, go on: the report names it as an error, and the verdict is then not an approval.

## 3. Assemble

```bash
python3 "<PLUGIN_ROOT>/lib/assemble-report.py" build "<REVIEW_DIR>"
```

It writes `findings.json` and `report.md`, and prints the verdict, one line for each finding, and `REPORT_FILE=`.

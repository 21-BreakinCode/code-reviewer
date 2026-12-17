#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/_assert.sh"
ROOT="$DIR/.."
A="$ROOT/agents"
CONTRACT="$ROOT/references/review-contract.md"

fm() { awk 'NR==1&&/^---/{f=1;next} f&&/^---/{exit} f{print}' "$1"; }
fm_value() { fm "$1" | sed -n "s/^$2:[[:space:]]*//p" | head -1; }

echo "Test: shared contract"
assert "contract exists" '[ -f "$CONTRACT" ]'
assert "contract has PR-head fallback (Review Focus 5)" 'grep -q "cat-file -e" "$CONTRACT" && grep -q "only source of truth" "$CONTRACT"'
assert "contract forbids repo writes" 'grep -q "git checkout" "$CONTRACT"'
assert "contract defines none" 'grep -q "findings part is exactly \`none\`" "$CONTRACT"'

check_reviewer() {  # <name> <model>
  local agent_name="$1" agent_model="$2"
  local f="$A/$agent_name.md"
  assert "$agent_name exists" '[ -f "$f" ]'
  [ -f "$f" ] || return 0
  assert "$agent_name name" '[ "$(fm_value "$f" name)" = "$agent_name" ]'
  assert "$agent_name model $agent_model" '[ "$(fm_value "$f" model)" = "$agent_model" ]'
  assert "$agent_name tools Read,Bash only" '[ "$(fm_value "$f" tools)" = "[\"Read\", \"Bash\"]" ]'
  assert "$agent_name reads contract" 'grep -q "\${CLAUDE_PLUGIN_ROOT}/references/review-contract.md" "$f"'
}

echo "Test: reviewer agents"
check_reviewer correctness-reviewer opus
check_reviewer test-reviewer sonnet
check_reviewer security-reviewer sonnet
check_reviewer ops-reviewer sonnet
check_reviewer simplicity-reviewer sonnet
check_reviewer policy-reviewer opus

echo "Test: orchestrator"
O="$A/pr-review-orchestrator.md"
assert "orchestrator model sonnet" '[ "$(fm_value "$O" model)" = "sonnet" ]'
assert "orchestrator tools" '[ "$(fm_value "$O" tools)" = "[\"Bash\", \"Read\", \"Write\", \"Agent\"]" ]'
assert "orchestrator passes the diff by path" 'grep -q "DIFF_FILE=" "$O"'
assert "orchestrator uses new resolver" 'grep -q "lib/resolve-policy-dir.sh" "$O"'
assert "orchestrator has no AskUserQuestion" '! grep -q "AskUserQuestion" "$O"'
assert "Phase 5 does not reuse \$REVIEW_DIR" '! sed -n "/^## Phase 5/,\$p" "$O" | grep -qF "\$REVIEW_DIR"'
assert "Phase 1 prints labeled DIFF_FILE" 'grep -qF "DIFF_FILE=%s" "$O"'
assert "contract defines error output" 'grep -qF "error:" "$CONTRACT"'
assert "orchestrator shows agent errors" 'grep -qF "=error" "$O"'
assert "orchestrator runs the base drift check" 'grep -q "lib/check-base-drift.sh" "$O"'
assert "orchestrator gives MERGED_TREE to correctness" 'grep -q "^MERGED_TREE=.*correctness-reviewer only" "$O"'
assert "orchestrator writes findings with ids and refs" 'grep -q "\"id\": .*\"refs\": \[" "$O"'
assert "orchestrator writes report.md and pr.json" 'grep -qF "<REVIEW_DIR>/report.md" "$O" && grep -qF "/pr.json" "$O"'
assert "orchestrator never prints the gh token" 'grep -qF "Never print the token" "$O"'

echo "Test: why and fix reconcile"
assert "contract finding has a Why line between Ref and Fix" 'grep -A1 "^  Ref: <evidence ref>" "$CONTRACT" | grep -q "^  Why: <" && grep -A1 "^  Why: <" "$CONTRACT" | grep -q "^  Fix: <"'
assert "contract drops a finding with no cost of keeping the code" 'grep -qF "Every finding has a \`Why:\` line" "$CONTRACT" && grep -qF "It works today, so why change it?" "$CONTRACT"'
assert "orchestrator writes why into findings.json" 'grep -qF "\"why\": \"<Why line>\"" "$O" && grep -qF "Copy the \`Why:\` line into \`why\`" "$O"'
assert "drift finding has a Why line" 'grep -A1 "^  Ref: merge-tree" "$O" | grep -q "^  Why: "'
assert "orchestrator reconciles the fixes" 'grep -qF "Reconcile the fixes" "$O" && grep -qF "(reviewers disagree)" "$O"'
assert "report has a Fix conflicts line" 'grep -qF "> Fix conflicts: none | <n> reconciled: <finding ids>" "$O"'
assert "ops: a metric only shows a failure, the fix is the response" 'grep -qF "A log, a metric, or an alert only shows a failure" "$A/ops-reviewer.md" && grep -qF "changes the HTTP status and body, not a metric" "$A/ops-reviewer.md"'
assert "page builder takes Why it matters from why" 'grep -qF "Take it from the \`why\` of the finding" "$A/review-page-builder.md"'
assert "reply loop posts one why sentence per finding" 'grep -qF "one sentence on why the change is worth it" "$ROOT/references/reply-loop.md"'

echo "Test: collaborator tone"
assert "contract: a claim is a statement, never a question to the author" 'grep -qF "Never write it as a question that asks the author to defend a choice" "$CONTRACT"'
assert "contract: a design finding greps for an existing setup first" 'grep -qF "grep for an existing one that covers the same need. Add that grep as a \`Ref:\`" "$CONTRACT"'
assert "reply loop: Blocker line" 'grep -qF "\`## Blocker\`: \"Must change before merge.\"" "$ROOT/references/reply-loop.md"'
assert "reply loop: Suggestion line" 'grep -qF "\`## Suggestion\`: \"Recommended. You decide. If you keep the code, a short reason is enough.\"" "$ROOT/references/reply-loop.md"'
assert "reply loop: Nit line" 'grep -qF "\`## Nit\`: \"Optional. No reply or change needed.\"" "$ROOT/references/reply-loop.md"'
assert "followup: a declined Suggest or Nit is moot" 'grep -qF "A finding with the call Suggest or Nit in \`decisions\` is \`moot\` when the author declined it with any reason" "$A/followup-checker.md"'
assert "page builder: suggest Skip for a Nit or moot repeat" 'grep -qF "If the prior call of that id was Nit, or \`followup\` marks that id \`moot\`, write the call Skip" "$A/review-page-builder.md"'

echo "Test: evidence refs (review page)"
assert "contract finding format has Ref lines" 'grep -q "^  Ref: <evidence ref>" "$CONTRACT"'
for form in '`code <path>:<start>-<end>`' '`diff <path> "<text>"`' '`grep [-w]' '`merge-tree`' '@merged'; do
  assert "contract defines ref form $form" 'grep -qF "$form" "$CONTRACT"'
done
assert "correctness searches the test merge" 'grep -q "merge-drift" "$A/correctness-reviewer.md" && grep -q "MERGED_TREE" "$A/correctness-reviewer.md"'

echo "Test: review page builder agent"
P="$A/review-page-builder.md"
assert "page builder exists" '[ -f "$P" ]'
assert "page builder name" '[ "$(fm_value "$P" name)" = "review-page-builder" ]'
assert "page builder model opus" '[ "$(fm_value "$P" model)" = "opus" ]'
assert "page builder tools Read,Bash,Write,Edit" '[ "$(fm_value "$P" tools)" = "[\"Read\", \"Bash\", \"Write\", \"Edit\"]" ]'
assert "page builder edits only the flagged parts of page.json" 'grep -qF "change only the parts of \`page.json\` that the lines name, with the Edit tool" "$P"'
assert "page builder reads contract" 'grep -q "\${CLAUDE_PLUGIN_ROOT}/references/review-contract.md" "$P"'
assert "page builder runs the builder script" 'grep -q "\${CLAUDE_PLUGIN_ROOT}/lib/build-review-page.py" "$P"'
assert "page builder draws before and after diagrams" 'grep -q "Draw the architecture before and after" "$P" && grep -qF "@base" "$P"'
assert "am CLI is bundled with its license" '[ -f "$ROOT/lib/am.mjs" ] && grep -q "MIT License" "$ROOT/lib/am.LICENSE"'
assert "contract defines the @base ref" 'grep -qF "@base" "$CONTRACT"'

echo "Test: command builds a local page and posts from the reply"
C="$ROOT/commands/review-pr.md"
assert "command dispatches the page builder" 'grep -q "code-reviewer:review-page-builder" "$C"'
assert "command checks for Node.js 20" 'grep -q "node --version" "$C" && grep -q "Node.js 20 or newer" "$C"'
assert "command opens the local page" 'grep -qF "open \"<PAGE_FILE>\"" "$C" && grep -q "Nothing is published" "$C"'
assert "every run is a new review" 'grep -q "Every run is a new review" "$C"'
assert "command never switches the gh account" 'grep -qF "Never run \`gh auth switch\`" "$C"'
assert "command uses no Artifact tools" '! fm "$C" | grep -q "Artifact"'
assert "command keeps the review in the store" 'grep -qF "lib/review-store.sh new" "$C" && grep -qF "REVIEW_DIR=<path>" "$C"'
assert "command hands replies to the reply loop" 'grep -qF "references/reply-loop.md" "$C"'
assert "orchestrator uses the given review dir" '! grep -q "mktemp" "$O" && grep -qF "REVIEW_DIR=\"<REVIEW_DIR>\"" "$O"'
assert "orchestrator keeps prior ids" 'grep -q "PRIOR_FINDINGS" "$O"'

echo "Test: reply loop"
L="$ROOT/references/reply-loop.md"
assert "reply loop reads the reply by tag" 'grep -qF "[<finding id>] Your call on this finding?" "$L" && grep -qF "[review] GitHub action?" "$L"'
assert "reply loop saves the reply" 'grep -qF "<REVIEW_DIR>/replies/v<v>.md" "$L"'
assert "reply loop makes a new page version" 'grep -qF "\`version\`: the current version plus 1" "$L" && grep -qF "\`thread\`" "$L" && grep -qF "\`changes\`" "$L"'
assert "reply loop never posts without approval" 'grep -q "Never post without approval" "$L"'
assert "reply loop records the post for re-review" 'grep -qF "posted.json" "$L"'
H="$ROOT/hooks/hooks.json"
assert "reply hook is registered" 'jq -e ".hooks.UserPromptSubmit[0].hooks[0].command | test(\"lib/reply_hook.py\")" "$H" >/dev/null'
assert "review body hook is registered on Bash" 'jq -e ".hooks.PreToolUse[0].matcher == \"Bash\" and (.hooks.PreToolUse[0].hooks[0].command | test(\"lib/review_body_hook.py\"))" "$H" >/dev/null'

echo "Test: re-review and clean"
R="$ROOT/commands/re-review.md"
F="$A/followup-checker.md"
assert "re-review reads the last round" 'grep -qF "lib/review-store.sh latest" "$R"'
assert "re-review runs both jobs in one message" 'grep -q "In ONE message" "$R" && grep -q "code-reviewer:followup-checker" "$R" && grep -q "code-reviewer:pr-review-orchestrator" "$R"'
assert "re-review passes the prior round" 'grep -qF "PRIOR_FINDINGS=<PRIOR_DIR>/findings.json" "$R" && grep -qF "PRIOR_DIR=<path>" "$R"'
assert "followup-checker name and tools" '[ "$(fm_value "$F" name)" = followup-checker ] && [ "$(fm_value "$F" tools)" = "[\"Read\", \"Bash\", \"Write\"]" ]'
assert "followup-checker reads contract" 'grep -q "\${CLAUDE_PLUGIN_ROOT}/references/review-contract.md" "$F"'
assert "followup-checker writes followup.json" 'grep -qF "<REVIEW_DIR>/followup.json" "$F"'
assert "page builder carries the prior round" 'grep -q "Carry over the last review" "$P" && grep -qF "followup.json" "$P"'
K="$ROOT/commands/clean.md"
assert "clean lists before it deletes" 'grep -qxF "bash \${CLAUDE_PLUGIN_ROOT}/lib/clean-reviews.sh" "$K" && grep -qF "clean-reviews.sh --delete MERGED" "$K"'
assert "clean asks first" 'grep -q "AskUserQuestion" "$K"'
assert "GitHub theme is bundled" 'jq -e ".label.en == \"GitHub\"" "$ROOT/lib/themes/github.json" >/dev/null && [ ! -e "$ROOT/lib/themes/night-shift.json" ]'
assert "bundled font license ships" 'grep -q "SIL OPEN FONT LICENSE" "$ROOT/lib/am-OFL-Bangers.txt" && grep -q "v0.6.4" "$ROOT/lib/am.LICENSE"'

echo "Test: no cross-plugin references (plugin-rules §2)"
assert "no pr-review-toolkit outside CHANGELOG" '! grep -rn "pr-review-toolkit" "$ROOT" --include=*.md --include=*.sh --include=*.json | grep -v CHANGELOG.md | grep -q .'

finish

#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/_assert.sh"
ASSEMBLE="$DIR/../lib/assemble-report.py"
DRIFT="$DIR/../lib/check-base-drift.sh"

T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export GIT_CEILING_DIRECTORIES="$T"
REPO="$T/repo"
git_q() { git -c user.email=t@t -c user.name=t -C "$REPO" "$@"; }
git init -q -b main "$REPO"
printf 'def old_helper(value):\n    return value * 2\n' > "$REPO/app.py"; echo 'import app' > "$REPO/caller.py"
git_q add -A; git_q commit -q -m base; BASE="$(git_q rev-parse HEAD)"
git_q switch -q -c pr
printf '# doubles\ndef double(value):\n    return value * 2\n' > "$REPO/app.py"
git_q commit -q -am rename; HEAD_SHA="$(git_q rev-parse HEAD)"

new_round() {  # <name> [latest base] ; makes $R with every input but the raw files
  R="$T/$1"; mkdir -p "$R/raw"
  git_q diff "$BASE" "$HEAD_SHA" > "$R/pr.diff"
  bash "$DRIFT" "$REPO" "${2:-$BASE}" "$HEAD_SHA" > "$R/drift.json"
  jq -n --arg head "$HEAD_SHA" '{number: 7, title: "Rename the helper", url: "https://github.com/acme/w/pull/7", author: {login: "dev"},
    headRefName: "pr", baseRefName: "main", headRefOid: $head, additions: 3, deletions: 2, changedFiles: 1}' > "$R/pr.json"
  jq -n --arg repo "$REPO" --arg sha "$HEAD_SHA" '{context: "A rename", repo_root: $repo, local_sha: $sha, head_local: true, policy_dir: "",
    policy_off_reason: "policy: off", agents: ["correctness-reviewer"], excluded: ["yarn.lock"], unchanged: [], prior_dir: ""}' > "$R/prep.json"
}
finding() {  # <id> <severity> <line> <evidence> [ref] [file]
  jq -n --arg id "$1" --arg severity "$2" --argjson line "$3" --arg evidence "$4" --arg ref "${5:-code app.py:1-3}" --arg file "${6:-app.py}" \
    '{id: $id, severity: $severity, tag: "correctness:bug", file: $file, line: $line, summary: "Claim of \($id)", evidence: $evidence,
      refs: [$ref], why: "Reason of \($id)", fix: "Fix of \($id)"}'
}
raw() { jq -s '{findings: ., done_well: ["Clear name, app.py:2"]}' > "$R/raw/${1:-correctness-reviewer}.json"; }
run() { set +e; OUT="$(python3 "$ASSEMBLE" "$@" 2>&1)"; RC=$?; set -e; }
field() { jq -r ".[] | select(.id == \"$1\") | .$2" "$R/findings.json"; }

echo "Test: evidence"
new_round evidence
{ finding wrong-line important 1 '    return value * 2'
  finding removed-code important 1 '-def old_helper(value):' 'diff app.py "def old_helper"'
  finding other-file important 1 'import app' 'code caller.py:1' caller.py
  finding base-code suggestion 1 'def old_helper(value):' 'code app.py:1 @base' caller.py
} | raw
run check "$R" "$R/raw/correctness-reviewer.json"
assert "quotes from the head, the diff, another file, and a ref pass" '[ "$RC" -eq 0 ] && [ "$OUT" = "ok: 4 findings" ]'
{ finding invented critical 2 'return value ** 2'; } | raw
run check "$R" "$R/raw/correctness-reviewer.json"
assert "a quote that is not in the code fails the check" '[ "$RC" -eq 1 ] && grep -q "^error: invented: evidence is not in app.py" <<<"$OUT"'
{ finding bad-ref critical 3 'return value * 2' 'code app.py:90'; } | raw
run check "$R" "$R/raw/correctness-reviewer.json"
assert "a ref to a missing line fails the check" '[ "$RC" -eq 1 ] && grep -q "line 90 does not exist" <<<"$OUT"'
{ finding no-why critical 3 'return value * 2' | jq 'del(.why) | .severity = "high"'; } | raw
run check "$R" "$R/raw/correctness-reviewer.json"
assert "a finding with no why and an unknown severity fails the check" '[ "$RC" -eq 1 ] && grep -q "findings\[0\].why" <<<"$OUT" && grep -q "findings\[0\].severity" <<<"$OUT"'

echo "Test: build"
new_round build
{ finding small suggestion 2 'def double(value):'; finding invented important 2 'return value ** 2'; finding wrong-line critical 1 'return value * 2'; } | raw
run build "$R"
assert "exits 0 and prints the verdict" '[ "$RC" -eq 0 ] && grep -qx "VERDICT=REQUEST_CHANGES" <<<"$OUT"'
assert "the most severe finding is first" '[ "$(jq -r "map(.id) | join(\",\")" "$R/findings.json")" = "wrong-line,invented,small" ]'
assert "a wrong line number is corrected" '[ "$(field wrong-line line)" = 3 ]'
assert "an invented quote is kept and marked" '[ "$(field invented flag)" = "unverified location" ] && grep -q "Claim of invented (unverified location)" "$R/report.md"'
assert "sources keep the scope tag" '[ "$(field small "sources[0]")" = correctness:bug ]'
assert "report has the lines that other steps read" 'grep -qx "> Context: A rename" "$R/report.md" && grep -qF "> Review files: $R (repo $REPO)" "$R/report.md" && grep -qx "## Verdict: REQUEST_CHANGES" "$R/report.md"'
assert "report names the excluded file" 'grep -q "excluded: yarn.lock" "$R/report.md"'
sed -n '/^### PR comment/,$p' "$R/report.md" | tail -n +2 > "$T/comment.md"
HOOK_OUT="$(jq -n --arg command "gh pr review 7 --comment --body-file $T/comment.md" '{tool_name: "Bash", tool_input: {command: $command}}' | python3 "$DIR/../lib/review_body_hook.py")"
assert "the PR comment passes the review body hook" '[ -z "$HOOK_OUT" ] && grep -q "^## Blocker" "$T/comment.md" && grep -q "^## Suggestion" "$T/comment.md"'

echo "Test: verdict"
verdict_for() { new_round "verdict-$1"; raw; run build "$R"; sed -n 's/^VERDICT=//p' <<<"$OUT"; }
assert "critical requests changes" '[ "$(finding a critical 2 "def double(value):" | verdict_for critical)" = REQUEST_CHANGES ]'
assert "important needs discussion" '[ "$(finding a important 2 "def double(value):" | verdict_for important)" = NEEDS_DISCUSSION ]'
assert "a suggestion alone approves" '[ "$(finding a suggestion 2 "def double(value):" | verdict_for suggestion)" = APPROVE ]'
assert "no finding approves" '[ "$(verdict_for none </dev/null)" = APPROVE ]'
new_round agent-failed; run build "$R"
assert "a missing result never approves, and the report names the agent" 'grep -qx "VERDICT=NEEDS_DISCUSSION" <<<"$OUT" && grep -q "^> Agents: correctness-reviewer=error" "$R/report.md" && [ "$(cat "$R/findings.json")" = "[]" ]'

echo "Test: two reviewers on one problem"
new_round merge; jq '.agents += ["ops-reviewer"]' "$R/prep.json" > "$R/p" && mv "$R/p" "$R/prep.json"
{ finding slow important 2 'def double(value):'; finding other suggestion 3 'return value * 2'; } | raw
finding slow-too critical 2 'def double(value):' 'code caller.py:1' | jq '.tag = "ops:config"' | raw ops-reviewer
run build "$R"
assert "each printed line has the id of its finding" 'grep -q "^critical  slow-too  app.py:2  Claim of slow-too" <<<"$OUT"'
run build "$R" --merge slow=slow-too --disagree slow=other
assert "a merge keeps the sources, refs, reasons, and higher severity of both" '[ "$(jq -c "map(select(.id == \"slow\"))[0] | [.severity, .sources, .refs, .why]" "$R/findings.json")" = "[\"critical\",[\"correctness:bug\",\"ops:config\"],[\"code app.py:1-3\",\"code caller.py:1\"],\"Reason of slow Reason of slow-too\"]" ] && [ "$(jq length "$R/findings.json")" = 2 ]'
assert "a disagreement marks both findings" '[ "$(field slow summary)" = "Claim of slow (reviewers disagree)" ] && [ "$(field other summary)" = "Claim of other (reviewers disagree)" ]'
run build "$R" --merge slow=typo
assert "a merge of an unknown id is an error" '[ "$RC" -eq 1 ] && grep -q "^error: --merge slow=typo" <<<"$OUT"'
run build "$R" --merge slow
assert "a pair with one id prints the usage" '[ "$RC" -eq 64 ]'

run build "$R" --order slow=other
assert "an order puts the first fix into the second one" '[ "$(field other fix)" = "After the fix of slow: Fix of other" ] && grep -q "^    fix: After the fix of slow" <<<"$OUT"'

echo "Test: broken output of a reviewer"
new_round partly-broken; { finding good critical 2 'def double(value):'; finding bad important 2 'def double(value):' | jq '.line = "2"'; } | raw; run build "$R"
assert "the valid findings of a broken file count" '[ "$(jq -r "map(.id) | join(\",\")" "$R/findings.json")" = good ] && grep -q "^> Agents: correctness-reviewer=error" "$R/report.md" && [ "$(jq -c .failed_agents "$R/prep.json")" = "[\"correctness-reviewer\"]" ]'
LONG_ID="$(printf 'a%.0s' $(seq 1 60))"
new_round long-id; jq '.agents += ["simplicity-reviewer"]' "$R/prep.json" > "$R/p" && mv "$R/p" "$R/prep.json"
finding "$LONG_ID" important 2 'def double(value):' | raw; finding "$LONG_ID" important 2 'def double(value):' | raw simplicity-reviewer; run build "$R"
assert "an id with a suffix stays in the length limit" '[ "$(jq "map(.id | length) | max <= 64" "$R/findings.json")" = true ] && [ "$(jq "map(.id) | unique | length" "$R/findings.json")" = 2 ]'
new_round no-target; echo '{"status": "skipped", "reason": "no base"}' > "$R/drift.json"; jq '.baseRefName = "gone"' "$R/pr.json" > "$R/p" && mv "$R/p" "$R/pr.json"
finding a important 2 'def double(value):' 'code app.py:1 @base' | raw; run build "$R"
assert "a missing target branch does not stop the report" '[ "$RC" -eq 0 ] && [ -s "$R/report.md" ] && [ "$(field a flag)" = null ]'

echo "Test: conflict with the latest base"
git_q switch -q main; printf 'def tripled(value):\n    return value * 3\n' > "$REPO/app.py"; git_q commit -q -am conflict
CONFLICT_BASE="$(git_q rev-parse HEAD)"; git_q switch -q pr
new_round conflict "$CONFLICT_BASE"; raw </dev/null; run build "$R"
assert "a conflict is an important finding" '[ "$(field drift-conflict severity)" = important ] && [ "$(field drift-conflict file)" = app.py ]'

echo "Test: re-review"
new_round prior
{ finding fixed-one important 2 'def double(value):'; finding open-one important 3 'return value * 2'; finding again important 2 'def double(value):'; } | raw; run build "$R"
prior_round() { new_round "$1"; jq --arg prior "$T/prior" '.prior_dir = $prior | .unchanged = ["app.py"]' "$R/prep.json" > "$R/p" && mv "$R/p" "$R/prep.json"; finding again critical 2 'def double(value):' | raw; }
prior_round with-followup
echo '[{"id": "fixed-one", "status": "fixed"}, {"id": "open-one", "status": "open"}, {"id": "again", "status": "open"}]' > "$R/followup.json"
run build "$R"
assert "an open finding comes back, a fixed one does not, and no id repeats" '[ "$(jq -r "map(.id) | join(\",\")" "$R/findings.json")" = "again,open-one" ]'
assert "the new text of a repeated finding wins" '[ "$(field again severity)" = critical ]'
assert "the report marks a finding from the last review" 'grep -q "Claim of open-one (from the last review)" "$R/report.md"'
prior_round reported-again; echo '[{"id": "fixed-one", "status": "moot"}, {"id": "open-one", "status": "open"}]' > "$R/followup.json"
{ finding other-name critical 3 'return value * 2'; finding moot-again suggestion 2 'def double(value):'; } | raw
run build "$R"
assert "the output names the findings of the last review" 'grep -q "open-one .*(from the last review)$" <<<"$OUT" && grep -q "^last review  fixed-one .*(moot)$" <<<"$OUT"'
assert "a finding that the follow-up check left out counts as open" '[ "$(field again carried)" = true ]'
run build "$R" --merge open-one=other-name --merge fixed-one=moot-again
assert "a problem reported again keeps its earlier id and gets the new text" '[ "$(field open-one summary)" = "Claim of other-name" ] && [ "$(field fixed-one summary)" = "Claim of moot-again" ] && [ -z "$(field other-name id)" ]'
prior_round merge-lower; mkdir "$T/prior-critical"; jq 'map(if .id == "open-one" then .severity = "critical" else . end)' "$T/prior/findings.json" > "$T/prior-critical/findings.json"
jq --arg prior "$T/prior-critical" '.prior_dir = $prior' "$R/prep.json" > "$R/p" && mv "$R/p" "$R/prep.json"
echo '[{"id": "open-one", "status": "open"}, {"id": "fixed-one", "status": "fixed"}, {"id": "again", "status": "fixed"}]' > "$R/followup.json"
finding other-name suggestion 3 'return value * 2' | jq '.tag = "ops:config"' | raw; run build "$R" --merge open-one=other-name
assert "a merge into an earlier finding never lowers its severity" 'grep -qx "VERDICT=REQUEST_CHANGES" <<<"$OUT" && [ "$(jq -c ".[0] | [.id, .severity, .summary, .sources]" "$R/findings.json")" = "[\"open-one\",\"critical\",\"Claim of other-name\",[\"correctness:bug\",\"ops:config\"]]" ]'
prior_round same-id; echo '[]' > "$R/followup.json"; finding open-one important 1 'import app' 'code caller.py:1' caller.py | raw; run build "$R"
assert "a new finding in another file does not take the id of an open one" '[ "$(field open-one carried)" = true ] && [ "$(field open-one-correctness-reviewer file)" = caller.py ]'
prior_round no-followup; raw </dev/null; run build "$R"
assert "a failed follow-up check never approves, and the report says so" 'grep -qx "VERDICT=NEEDS_DISCUSSION" <<<"$OUT" && grep -q "^> Follow-up check: error" "$R/report.md"'
assert "with no follow-up check, every finding of the last review stays" '[ "$(field open-one carried)" = true ] && [ "$(field fixed-one carried)" = true ]'

run build
assert "a call with no folder prints the usage" '[ "$RC" -eq 64 ] && grep -q "^usage: assemble-report.py" <<<"$OUT"'
finish

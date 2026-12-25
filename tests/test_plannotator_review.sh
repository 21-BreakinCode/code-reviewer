#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/_assert.sh"
SCRIPT="$DIR/../lib/plannotator-review.py"
FX="$DIR/fixtures/plannotator"

T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
ln -s "$FX/fake-plannotator" "$T/bin/plannotator"
STAND_IN_PATH="$T/bin:$PATH"

new_round() {  # sets ROUND to a fresh copy of the sample round, and LOG to an empty log folder
  ROUND="$(mktemp -d "$T/case.XXXXXX")/round-2"
  cp -R "$FX/round-2" "$ROUND"
  LOG="$(mktemp -d "$T/log.XXXXXX")"
}
open_window() {  # [arguments of open...] ; sets OUT and RC
  set +e; OUT="$(PATH="$STAND_IN_PATH" FAKE_PLANNOTATOR_LOG="$LOG" CODE_REVIEWER_PLANNOTATOR_WAIT=0 python3 "$SCRIPT" open "$ROUND" "$@" 2>&1)"; RC=$?; set -e
}
comment_of() { jq -c --arg id "[$2]" '.[] | select(.text | contains($id))' "$1"; }  # <comments file> <finding id>

echo "Test: where each comment goes"
new_round
python3 "$SCRIPT" comments "$ROUND" > "$T/comments.json"
assert "a finding on an added line is on that line, on the new side" \
  '[ "$(comment_of "$T/comments.json" total-skips-empty-list | jq -r "[.scope, .filePath, .lineStart, .side] | join(\" \")")" = "line app.py 6 new" ]'
assert "a deleted text that the new file also holds is on its old line, on the old side" \
  '[ "$(comment_of "$T/comments.json" removed-sum-still-needed | jq -r "[.scope, .filePath, .lineStart, .side] | join(\" \")")" = "line app.py 12 old" ]'
assert "a line outside the changed lines is a file comment that names the line" \
  '[ "$(comment_of "$T/comments.json" mean-divides-by-zero | jq -r "[.scope, .filePath] | join(\" \")")" = "file app.py" ] && comment_of "$T/comments.json" mean-divides-by-zero | jq -r .text | grep -qF "line 35"'
assert "a file that the diff does not have is a top note that names the file" \
  '[ "$(comment_of "$T/comments.json" caller-uses-removed-helper | jq -r .scope)" = "general" ] && comment_of "$T/comments.json" caller-uses-removed-helper | jq -r .text | grep -qF "caller.py"'

echo "Test: the text of a comment"
TEXT="$(comment_of "$T/comments.json" removed-sum-still-needed | jq -r .text)"
assert "it starts with the call word and the id" 'grep -qF "**Block** [removed-sum-still-needed]" <<<"$(head -1 <<<"$TEXT")"'
assert "it has the problem" 'grep -qF "The PR deletes the return line of legacy_total" <<<"$TEXT" && grep -qF "returns \`None\`" <<<"$TEXT"'
assert "it has the reason" 'grep -qF "**Why:** Callers add the result to a number" <<<"$TEXT"'
assert "it has the fix" 'grep -qF "**Fix:** Keep the return line." <<<"$TEXT"'
assert "it names the other fixes" 'grep -qF "Other fixes: b) Delete legacy_total and its callers." <<<"$TEXT"'
assert "a suggestion gets the call word Suggest" 'comment_of "$T/comments.json" mean-divides-by-zero | jq -r .text | grep -q "^\*\*Suggest\*\* "'
assert "a finding with a stored Skip gets the call word Skip" 'comment_of "$T/comments.json" helper-name-is-vague | jq -r .text | grep -q "^\*\*Skip\*\* "'

echo "Test: the top note"
NOTE="$(jq -r '.[0].text' "$T/comments.json")"
assert "the first comment is on the whole review" '[ "$(jq -r ".[0].scope" "$T/comments.json")" = "general" ]'
assert "it has the verdict" 'grep -qF "Verdict: REQUEST_CHANGES" <<<"$NOTE"'
assert "it has the page link" 'grep -qF "file://$ROUND/pr7-review.html" <<<"$NOTE"'
assert "it counts the findings of the last round" 'grep -qF "Since the last review: 1 fixed, 0 partly fixed, 1 still open, 0 no longer apply." <<<"$NOTE"'
assert "it says how to answer" 'grep -qF "Delete a comment to skip the finding." <<<"$NOTE"'

echo "Test: only the named findings"
python3 "$SCRIPT" comments "$ROUND" --only mean-divides-by-zero > "$T/only.json"
assert "one finding and the top note" '[ "$(jq length "$T/only.json")" -eq 2 ] && comment_of "$T/only.json" mean-divides-by-zero | grep -q .'

echo "Test: the answers of the user"
new_round
cat > "$T/actions.json" <<'JSON'
[{"id": "total-skips-empty-list", "do": "call", "word": "Nit"},
 {"id": "caller-uses-removed-helper", "do": "delete"},
 {"id": "mean-divides-by-zero", "do": "strip-call"},
 {"comment": "My own comment: why is this file so long?", "file": "app.py"}]
JSON
FAKE_PLANNOTATOR_ACTIONS="$T/actions.json" open_window
ANSWERS="$ROUND/replies/plannotator-1.json"
assert "open exits 0" '[ "$RC" -eq 0 ]'
assert "it prints the decision and the answers file" 'grep -qxF "DECISION=annotated" <<<"$OUT" && grep -qxF "ANSWERS_FILE=$ANSWERS" <<<"$OUT"'
assert "the stand-in got six comments" '[ "$(jq length "$LOG/start-1.json")" -eq 6 ]'
assert "a kept finding keeps its call word" '[ "$(jq -r ".kept[\"removed-sum-still-needed\"]" "$ANSWERS")" = "Block" ]'
assert "a new call word is the call" '[ "$(jq -r ".kept[\"total-skips-empty-list\"]" "$ANSWERS")" = "Nit" ]'
assert "a kept Skip is the call Skip" '[ "$(jq -r ".kept[\"helper-name-is-vague\"]" "$ANSWERS")" = "Skip" ]'
assert "a comment with no call word has no call" '[ "$(jq -r ".kept[\"mean-divides-by-zero\"]" "$ANSWERS")" = "null" ]'
assert "a deleted finding is removed" '[ "$(jq -c .removed "$ANSWERS")" = "[\"caller-uses-removed-helper\"]" ]'
assert "the new comment is in the comments" 'jq -r .comments "$ANSWERS" | grep -qF "My own comment: why is this file so long?"'
assert "the closing text of Plannotator is not in the comments" '! jq -r .comments "$ANSWERS" | grep -qF "Treat the findings above"'
assert "the sent text of each finding is stored" '[ "$(jq ".sent | length" "$ANSWERS")" -eq 5 ]'

echo "Test: the record of the real Plannotator"
# real-record.json is what Plannotator 0.29.23 printed after one new call word, one delete, and one new comment.
# real-state.json holds the id of each sent comment, and the comments that the window still had before Send Feedback.
module_json() {  # <python body that prints JSON>: runs it with the script loaded as the module `m`
  python3 -B - "$SCRIPT" "$FX" <<PY
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location('plannotator_review', sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
fixtures = sys.argv[2]
$1
PY
}
REAL="$(module_json "
record = json.load(open(fixtures + '/real-record.json'))
state = json.load(open(fixtures + '/real-state.json'))
print(json.dumps(m.read_answers(record['message'], state['comment_ids'], state['last_texts'])))")"
assert "the finding with the new call word has the call Nit" '[ "$(jq -r ".kept[\"removed-sum-still-needed\"]" <<<"$REAL")" = "Nit" ]'
assert "the kept top note finding has the call Block" '[ "$(jq -r ".kept[\"caller-uses-removed-helper\"]" <<<"$REAL")" = "Block" ]'
assert "the kept file comment has the call Suggest" '[ "$(jq -r ".kept[\"mean-divides-by-zero\"]" <<<"$REAL")" = "Suggest" ]'
assert "the kept Skip has the call Skip" '[ "$(jq -r ".kept[\"helper-name-is-vague\"]" <<<"$REAL")" = "Skip" ]'
assert "the deleted finding is removed" '[ "$(jq -c .removed <<<"$REAL")" = "[\"total-skips-empty-list\"]" ]'
assert "the comment of the user is in the comments" 'jq -r .comments <<<"$REAL" | grep -qF "My own comment: should legacy_total go away in this PR?"'
assert "the deleted line is on the old side" 'jq -r .comments <<<"$REAL" | grep -qx "### Line 12 (old)"'
assert "the closing text is not in the comments" '! jq -r .comments <<<"$REAL" | grep -qF "Treat the findings above"'

echo "Test: how the answers find their finding"
new_round
cat > "$T/rewrite.json" <<'JSON'
[{"id": "total-skips-empty-list", "do": "replace", "new": "Discuss is this really a problem?"},
 {"id": "removed-sum-still-needed", "do": "replace", "new": "why is this a problem?\n\n**Block** [removed-sum-still-needed] The PR deletes the return line"},
 {"id": "mean-divides-by-zero", "do": "replace", "new": "**Discuss** should this be a Nit [mean-divides-by-zero] mean fails"},
 {"id": "helper-name-is-vague", "do": "delete"},
 {"comment": "Nit: rename this, as [caller-uses-removed-helper] says", "file": "app.py", "line": 1}]
JSON
FAKE_PLANNOTATOR_ACTIONS="$T/rewrite.json" open_window
ANSWERS="$ROUND/replies/plannotator-1.json"
assert "a comment that the user wrote again with no id is still its finding, with its first word" '[ "$(jq -r ".kept[\"total-skips-empty-list\"]" "$ANSWERS")" = "Discuss" ]'
assert "the answers file says which text is that finding" '[ "$(jq -r ".texts[\"total-skips-empty-list\"]" "$ANSWERS")" = "Discuss is this really a problem?" ]'
assert "a question above the text of the finding gives no call" '[ "$(jq -r ".kept[\"removed-sum-still-needed\"]" "$ANSWERS")" = "null" ]'
assert "the call is the first word, also with a question before the id" '[ "$(jq -r ".kept[\"mean-divides-by-zero\"]" "$ANSWERS")" = "Discuss" ]'
assert "a comment of the user on the line of a deleted finding does not keep it" '[ "$(jq -c .removed "$ANSWERS")" = "[\"helper-name-is-vague\"]" ]'
assert "a comment of the user that names an id does not change the call of that finding" '[ "$(jq -r ".kept[\"caller-uses-removed-helper\"]" "$ANSWERS")" = "Block" ]'
new_round
printf '[{"id": "total-skips-empty-list", "do": "call", "word": "Nit", "late": true}]' > "$T/late.json"
FAKE_PLANNOTATOR_ACTIONS="$T/late.json" open_window
assert "a change in the last moment before Send Feedback gives no call" '[ "$(jq -r ".kept[\"total-skips-empty-list\"]" "$ROUND/replies/plannotator-1.json")" = "null" ]'
assert "the other findings keep their calls" '[ "$(jq -r ".kept[\"removed-sum-still-needed\"]" "$ROUND/replies/plannotator-1.json")" = "Block" ]'
assert "the answers file holds the last text of each kept finding" '[ "$(jq -r ".texts[\"removed-sum-still-needed\"]" "$ROUND/replies/plannotator-1.json" | head -1)" = "**Block** [removed-sum-still-needed] The PR deletes the return line of legacy_total" ]'
new_round
printf '[{"id": "total-skips-empty-list", "do": "prepend", "new": "why is this a problem?", "late": true}, {"id": "caller-uses-removed-helper", "do": "prepend", "new": "why?", "late": true}]' > "$T/late-question.json"
FAKE_PLANNOTATOR_ACTIONS="$T/late-question.json" open_window
assert "a question written above a line comment in the last moment gives no call" '[ "$(jq -r ".kept[\"total-skips-empty-list\"]" "$ROUND/replies/plannotator-1.json")" = "null" ]'
new_round
printf '[{"id": "review", "do": "delete"}, {"id": "removed-sum-still-needed", "do": "delete"}, {"id": "total-skips-empty-list", "do": "delete"}, {"id": "caller-uses-removed-helper", "do": "delete"}, {"id": "mean-divides-by-zero", "do": "delete"}, {"id": "helper-name-is-vague", "do": "delete"}, {"comment": "My own comment only", "file": "app.py", "line": 1}]' > "$T/delete-all.json"
FAKE_PLANNOTATOR_ACTIONS="$T/delete-all.json" open_window
assert "with every sent comment deleted, also the top note, each finding is removed" '[ "$(jq -c .kept "$ROUND/replies/plannotator-1.json")" = "{}" ] && [ "$(jq ".removed | length" "$ROUND/replies/plannotator-1.json")" -eq 5 ]'

echo "Test: the lines of a diff"
place_of() {  # <diff as a python string literal> <finding as a python dict literal>
  module_json "print(json.dumps(m.place($2, m.index_diff($1.splitlines()))))" | jq -r '[.scope, .filePath // "", (.lineStart // "" | tostring), .side // ""] | join(" ")'
}
assert "a finding in a deleted file is on the old side" \
  '[ "$(place_of "\"diff --git a/old.py b/old.py\ndeleted file mode 100644\n--- a/old.py\n+++ /dev/null\n@@ -1,2 +0,0 @@\n-def f():\n-    return 1\"" "{\"file\": \"old.py\", \"line\": 1, \"evidence\": \"-def f():\"}")" = "line old.py 1 old" ]'
assert "the same deleted text in two places: the comment goes to the place of the finding" \
  '[ "$(place_of "\"diff --git a/m.py b/m.py\n--- a/m.py\n+++ b/m.py\n@@ -1,4 +1,3 @@\n def a():\n-    return None\n     pass\n x = 1\n@@ -38,4 +37,3 @@\n def b():\n     pass\n-    return None\n y = 2\"" "{\"file\": \"m.py\", \"line\": 40, \"evidence\": \"-    return None\"}")" = "line m.py 40 old" ]'
assert "an added line that starts with ++ is a line of code, not a file header" \
  '[ "$(place_of "\"diff --git a/c.c b/c.c\n--- a/c.c\n+++ b/c.c\n@@ -1,3 +1,4 @@\n int f(int i) {\n+++ i;\n   return i;\n }\"" "{\"file\": \"c.c\", \"line\": 3, \"evidence\": \"  return i;\"}")" = "line c.c 3 new" ]'

echo "Test: a second window"
FAKE_PLANNOTATOR_ACTIONS="$T/actions.json" open_window --only mean-divides-by-zero
assert "the second answers file has the next number" '[ -f "$ROUND/replies/plannotator-2.json" ]'
assert "the stand-in got one finding and the top note" '[ "$(jq length "$LOG/start-2.json")" -eq 2 ]'

echo "Test: a closed window"
new_round
FAKE_PLANNOTATOR_MODE=close open_window
assert "open exits 0" '[ "$RC" -eq 0 ]'
assert "it prints the decision" 'grep -qxF "DECISION=dismissed" <<<"$OUT"'
assert "it writes no answers file" '[ ! -e "$ROUND/replies" ] && ! grep -q "ANSWERS_FILE" <<<"$OUT"'

echo "Test: Plannotator refuses the comments"
new_round
FAKE_PLANNOTATOR_MODE=refuse open_window
assert "open exits 3" '[ "$RC" -eq 3 ]'
assert "it prints one error line that names the page" 'grep -qx "error: plannotator refused the comments with HTTP 404. Use the review page." <<<"$OUT"'
assert "it writes no answers file" '[ ! -e "$ROUND/replies" ]'

echo "Test: no Plannotator"
new_round
set +e; OUT="$(PATH="/usr/bin:/bin" "$(command -v python3)" "$SCRIPT" open "$ROUND" 2>&1)"; RC=$?; set -e
assert "open exits 2 with an error line" '[ "$RC" -eq 2 ] && grep -qx "error: plannotator is not installed. Use the review page." <<<"$OUT"'

echo "Test: no page data"
new_round
rm "$ROUND/page.json"
open_window
assert "open exits 1 with an error line" '[ "$RC" -eq 1 ] && grep -q "^error: .*page.json is missing" <<<"$OUT"'
assert "the stand-in did not start" '[ -z "$(ls "$LOG")" ]'

finish

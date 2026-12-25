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
set +e
REAL="$(python3 -B - "$SCRIPT" "$FX/real-record.json" "$FX/round-2/findings.json" <<'PY'
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location('plannotator_review', sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
record = json.loads(open(sys.argv[2]).read())
sent = {finding['id']: '' for finding in json.loads(open(sys.argv[3]).read())}
print(json.dumps(module.read_answers(record['message'], sent, {})))
PY
)"
set -e
assert "the finding with the new call word has the call Nit" '[ "$(jq -r ".kept[\"removed-sum-still-needed\"]" <<<"$REAL")" = "Nit" ]'
assert "the kept top note finding has the call Block" '[ "$(jq -r ".kept[\"caller-uses-removed-helper\"]" <<<"$REAL")" = "Block" ]'
assert "the kept file comment has the call Suggest" '[ "$(jq -r ".kept[\"mean-divides-by-zero\"]" <<<"$REAL")" = "Suggest" ]'
assert "the kept Skip has the call Skip" '[ "$(jq -r ".kept[\"helper-name-is-vague\"]" <<<"$REAL")" = "Skip" ]'
assert "the deleted finding is removed" '[ "$(jq -c .removed <<<"$REAL")" = "[\"total-skips-empty-list\"]" ]'
assert "the comment of the user is in the comments" 'jq -r .comments <<<"$REAL" | grep -qF "My own comment: should legacy_total go away in this PR?"'
assert "the deleted line is on the old side" 'jq -r .comments <<<"$REAL" | grep -qx "### Line 12 (old)"'
assert "the closing text is not in the comments" '! jq -r .comments <<<"$REAL" | grep -qF "Treat the findings above"'

echo "Test: how the answers find their finding"
module_json() {  # <python body that prints JSON>: runs it with the script loaded as the module `m`
  python3 -B - "$SCRIPT" <<PY
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location('plannotator_review', sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
$1
PY
}
answers_of() {  # <message as a python string literal> [places as a python dict literal]
  module_json "print(json.dumps(m.read_answers($1, {'a': '', 'b': '', 'c': ''}, ${2:-{\}})))"
}
OUT="$(answers_of '"# Code Review Feedback\n\n## f.py\n\n### Line 5 (new)\n**Discuss** should this be a Nit [a] t\n\n### Line 9 (new)\nDiscuss why is this wrong? [b] t"')"
assert "the call is the first word of the comment, also with a question before the id" '[ "$(jq -c .kept <<<"$OUT")" = "{\"a\":\"Discuss\",\"b\":\"Discuss\"}" ]'
OUT="$(answers_of '"# Code Review Feedback\n\n## f.py\n\n### Line 5 (new)\n**Block** [b] same cause as [a]\n\nSee also [c] below."')"
assert "an id that another comment names does not keep a deleted finding" '[ "$(jq -c .kept <<<"$OUT")" = "{\"b\":\"Block\"}" ] && [ "$(jq -c .removed <<<"$OUT")" = "[\"a\",\"c\"]" ]'
OUT="$(answers_of '"# Code Review Feedback\n\n## f.py\n\n### Line 7 (new)\nDiscuss why?"' "{'c': {'scope': 'line', 'filePath': 'f.py', 'lineStart': 7, 'lineEnd': 7, 'side': 'new'}}")"
assert "a comment with no id is its finding by its file and line, and the finding stays open" '[ "$(jq -c .kept <<<"$OUT")" = "{\"c\":\"Discuss\"}" ] && [ "$(jq -c .removed <<<"$OUT")" = "[\"a\",\"b\"]" ]'
OUT="$(answers_of '"# Code Review Feedback\n\n## Global comments\n\n**Review of PR 7** [review]\n\nHow to answer\n\n**Nit** [a] a top note finding\n\nIts reason.\n\n## f.py\n\n### File Comment\n**Suggest** [b] a file finding"')"
assert "the answers find a top note finding and a file finding" '[ "$(jq -c .kept <<<"$OUT")" = "{\"a\":\"Nit\",\"b\":\"Suggest\"}" ]'
OUT="$(answers_of '"# Code Review Feedback\n\n## Global comments\n\n**Block** [b] a top note finding\n\nNit: the same cause as [a]"')"
assert "a top note line that only names an id gives that finding no call" '[ "$(jq -c .kept <<<"$OUT")" = "{\"b\":\"Block\",\"a\":null}" ]'
assert "the top note tells the user to keep the id" 'grep -qF "Keep the id in brackets" <<<"$NOTE"'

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

echo "Test: a whole comment that the user wrote again"
new_round
cat > "$T/rewrite.json" <<'JSON'
[{"id": "total-skips-empty-list", "do": "replace", "new": "Discuss is this really a problem?"},
 {"id": "removed-sum-still-needed", "do": "replace", "new": "**Discuss** should this be a Nit [removed-sum-still-needed] The PR deletes the return line"}]
JSON
FAKE_PLANNOTATOR_ACTIONS="$T/rewrite.json" open_window
ANSWERS="$ROUND/replies/plannotator-1.json"
assert "a line comment with no id stays open and is not removed" '[ "$(jq -r ".kept[\"total-skips-empty-list\"]" "$ANSWERS")" = "Discuss" ] && [ "$(jq -c .removed "$ANSWERS")" = "[]" ]'
assert "a question before the id keeps the call word Discuss" '[ "$(jq -r ".kept[\"removed-sum-still-needed\"]" "$ANSWERS")" = "Discuss" ]'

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

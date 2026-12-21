#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/_assert.sh"
IMPACT="$DIR/../lib/pr-impact.sh"

T="$(cd "$(mktemp -d)" && pwd -P)"
export GIT_CEILING_DIRECTORIES="$T"
git_q() { git -c user.email=t@t -c user.name=t "$@"; }
commit_all() { git_q -C "$REPO" add -A && git_q -C "$REPO" commit -q -m "$1"; }
TAB="$(printf '\t')"

# main has a helper, an old tool, their callers, a guide, and 21 files that name the settings.
# The PR changes the helper, deletes the old tool, adds a test, and changes the settings and the README.
REPO="$T/repo"
git_q init -q -b main "$REPO"
mkdir -p "$REPO/lib" "$REPO/app" "$REPO/docs" "$REPO/config" "$REPO/many"
printf 'helper() { echo hi; }\n' > "$REPO/lib/helper.sh"
printf 'def run():\n    return 1\n' > "$REPO/lib/old_tool.py"
printf 'source lib/helper.sh\nhelper\n' > "$REPO/app/main.sh"
printf 'import old_tool\nold_tool.run()\n' > "$REPO/app/uses_old.py"
printf 'Call helper to say hi.\n' > "$REPO/docs/guide.md"
printf 'mode: fast\n' > "$REPO/config/settings.yml"
printf '# Widget\n' > "$REPO/README.md"
for n in $(seq -w 1 21); do printf 'read settings.yml\n' > "$REPO/many/f$n.txt"; done
printf 'The settings are fast.\n' > "$REPO/docs/notes.md"
commit_all base
BASE="$(git -C "$REPO" rev-parse HEAD)"
git_q -C "$REPO" switch -q -c pr
printf 'helper() { echo hello; }\n' > "$REPO/lib/helper.sh"
git -C "$REPO" rm -q lib/old_tool.py
mkdir -p "$REPO/tests"
printf 'source lib/helper.sh\nhelper | grep -q hello\n' > "$REPO/tests/test_helper.sh"
printf 'mode: safe\n' > "$REPO/config/settings.yml"
printf '# Widget\n\nSays hello.\n' > "$REPO/README.md"
commit_all change
HEAD_SHA="$(git -C "$REPO" rev-parse HEAD)"

echo "Test: pr-impact lists the changed files"
set +e; OUT="$("${IMPACT_SHELL:-bash}" "$IMPACT" "$REPO" main pr 2>&1)"; RC=$?; set -e
assert "exits 0" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "first line is the merge base" '[ "$(head -1 <<<"$OUT")" = "merge_base: $BASE" ]'
assert "a changed code file" 'grep -qxF "file${TAB}M${TAB}1${TAB}1${TAB}code${TAB}lib/helper.sh" <<<"$OUT"'
assert "a deleted file" 'grep -qxF "file${TAB}D${TAB}0${TAB}2${TAB}code${TAB}lib/old_tool.py" <<<"$OUT"'
assert "an added test" 'grep -qxF "file${TAB}A${TAB}2${TAB}0${TAB}test${TAB}tests/test_helper.sh" <<<"$OUT"'
assert "a config file" 'grep -qxF "file${TAB}M${TAB}1${TAB}1${TAB}config${TAB}config/settings.yml" <<<"$OUT"'
assert "a doc file" 'grep -qxF "file${TAB}M${TAB}2${TAB}0${TAB}doc${TAB}README.md" <<<"$OUT"'
assert "one line for each changed file" '[ "$(grep -c "^file${TAB}" <<<"$OUT")" -eq 5 ]'

echo "Test: pr-impact lists the files outside the diff that name a changed file"
assert "a caller of a changed file" 'grep -qxF "reference${TAB}lib/helper.sh${TAB}app/main.sh" <<<"$OUT"'
assert "a doc that names a changed file" 'grep -qxF "reference${TAB}lib/helper.sh${TAB}docs/guide.md" <<<"$OUT"'
assert "a file inside the diff is not a reference" '! grep -q "^reference${TAB}[^${TAB}]*${TAB}tests/test_helper.sh$" <<<"$OUT"'
assert "a deleted file still lists its callers" 'grep -qxF "reference${TAB}lib/old_tool.py${TAB}app/uses_old.py" <<<"$OUT"'
assert "at most 20 references for one file" '[ "$(grep -c "^reference${TAB}config/settings.yml${TAB}" <<<"$OUT")" -eq 20 ]'
assert "a doc or config file is named by its full name, not its stem" '! grep -qxF "reference${TAB}config/settings.yml${TAB}docs/notes.md" <<<"$OUT"'
assert "the 21st reference becomes a count line" 'grep -qxF "reference_more${TAB}config/settings.yml${TAB}1" <<<"$OUT"'
assert "references read the PR head, not the working tree" \
  'git -C "$REPO" switch -q main && OUT_ON_MAIN="$("${IMPACT_SHELL:-bash}" "$IMPACT" "$REPO" main "$HEAD_SHA")" && [ "$OUT_ON_MAIN" = "$OUT" ]'

echo "Test: pr-impact refuses bad input"
set +e; "${IMPACT_SHELL:-bash}" "$IMPACT" "$REPO" main >/dev/null 2>&1; RC=$?; set -e
assert "two arguments exit 64" '[ "$RC" -eq 64 ]'
set +e; ERR="$("${IMPACT_SHELL:-bash}" "$IMPACT" "$REPO" main no-such-ref 2>&1)"; RC=$?; set -e
assert "a ref that git cannot read exits 65 and names it" '[ "$RC" -eq 65 ] && grep -qF "no-such-ref" <<<"$ERR"'

echo "Test: the walkthrough command"
W="$DIR/../commands/walkthrough.md"
fm() { awk 'NR==1&&/^---/{f=1;next} f&&/^---/{exit} f{print}' "$1"; }
fm_value() { fm "$1" | sed -n "s/^$2:[[:space:]]*//p" | head -1; }
assert "the command exists" '[ -f "$W" ]'
assert "it has a description" '[ -n "$(fm_value "$W" description)" ]'
assert "it takes a PR number" '[ "$(fm_value "$W" argument-hint)" = "\"<pr-number>\"" ]'
assert "its tools are Bash, Read, and AskUserQuestion only" '[ "$(fm_value "$W" allowed-tools)" = "[\"Bash\", \"Read\", \"AskUserQuestion\"]" ]'
assert "it maps the PR with the bundled script" 'grep -qF "\${CLAUDE_PLUGIN_ROOT}/lib/pr-impact.sh" "$W"'
assert "it asks with AskUserQuestion" 'grep -qF "AskUserQuestion" "$W"'
assert "it never searches the plugins dir" '! grep -qF "find ~/.claude/plugins" "$W"'
assert "it goes on when a question gets no answer" 'grep -qF "If no answer comes" "$W"'
assert "it changes no file and no branch" 'grep -qF "Change nothing: no file, no branch, no commit" "$W"'
for phrase in 'PR #<number>: <title>' 'Stop <n>/<total>' 'fenced ASCII diagram' '```diff' 'one check question' \
  '| Area | What changes | Who it reaches | Proof |' '/code-reviewer:review-pr <pr-number>'; do
  assert "it holds the phrase: $phrase" 'grep -qF -- "$phrase" "$W"'
done

rm -rf "$T"
finish

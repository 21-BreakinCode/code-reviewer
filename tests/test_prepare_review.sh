#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/_assert.sh"
PREPARE="$DIR/../lib/prepare-review.py"
FAKE_GH="$DIR/../eval/review-pr/bin"

T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export GIT_CEILING_DIRECTORIES="$T"
unset CODE_REVIEWER_POLICY_DIR
git_q() { git -c user.email=t@t -c user.name=t -C "$REPO" "$@"; }
value_of() { sed -n "s/^$1=//p" <<<"$OUT"; }

REPO="$T/repo"
git init -q -b main "$REPO"
seq 1 30 > "$REPO/long.txt"; echo one > "$REPO/a.py"; echo old > "$REPO/gone.py"
git_q add -A; git_q commit -q -m base
BASE="$(git_q rev-parse HEAD)"
git_q switch -q -c pr
echo two > "$REPO/a.py"; sed -i.bak 's/^30$/thirty/' "$REPO/long.txt"; rm "$REPO/long.txt.bak" "$REPO/gone.py"
echo '{}' > "$REPO/package-lock.json"
git_q add -A; git_q commit -q -m change

export FAKE_GH_DIR="$T/gh" PATH="$FAKE_GH:$PATH"
mkdir "$FAKE_GH_DIR"; echo "$BASE" > "$FAKE_GH_DIR/base_sha"
publish() {  # <base> ; the fake GitHub now shows HEAD
  git_q diff "$1" HEAD > "$FAKE_GH_DIR/pr.diff"
  git_q diff --name-only "$1" HEAD > "$FAKE_GH_DIR/files.txt"
  jq -n --arg head "$(git_q rev-parse HEAD)" '{number: 7, title: "Change $(touch pwned) a", body: "", url: "https://github.com/acme/w/pull/7",
    author: {login: "dev"}, headRefName: "pr", baseRefName: "main", headRefOid: $head, additions: 1, deletions: 1, changedFiles: 4}' > "$FAKE_GH_DIR/pr.json"
}
prepare() { set +e; OUT="$(cd "$REPO" && python3 "$PREPARE" 7 "$@" 2>&1)"; RC=$?; set -e; }

echo "Test: first round"
publish "$BASE"
prepare "$T/round-1" --base "$BASE"
assert "exits 0" '[ "$RC" -eq 0 ]'
assert "names the head and says that it is local" '[ "$(value_of HEAD_SHA)" = "$(git_q rev-parse HEAD)" ] && [ "$(value_of HEAD_LOCAL)" = yes ]'
assert "reviews every file but the lock file, and a deleted file too" '[ "$(paste -sd, "$T/round-1/files.txt")" = "a.py,gone.py,long.txt" ]'
assert "the lock file is listed as excluded" '[ "$(jq -r ".excluded[]" "$T/round-1/prep.json")" = package-lock.json ]'
assert "the first round reads the whole diff" '[ "$(value_of DIFF_FILE)" = "$T/round-1/pr.diff" ] && cmp -s "$T/round-1/pr.diff" "$FAKE_GH_DIR/pr.diff"'
assert "the test merge ran" '[ -n "$(value_of MERGED_TREE)" ]'
COMMON="correctness-reviewer test-reviewer security-reviewer ops-reviewer simplicity-reviewer"
assert "no policy means the five common reviewers" '[ "$(value_of AGENTS)" = "$COMMON" ] && grep -q "CODE_REVIEWER_POLICY_DIR not set" "$T/round-1/prep.json"'
assert "the PR title is the default context" '[ "$(value_of CONTEXT)" = "Change \$(touch pwned) a" ] && [ ! -e "$REPO/pwned" ]'
assert "a policy dir adds the policy reviewer" 'mkdir "$T/policy" && [ "$(cd "$REPO" && CODE_REVIEWER_POLICY_DIR="$T/policy" python3 "$PREPARE" 7 "$T/with-policy" | sed -n "s/^AGENTS=//p")" = "$COMMON policy-reviewer" ]'

echo "Test: later round"
git_q switch -q main
{ echo zero; seq 1 30; } > "$REPO/long.txt"; git_q commit -q -am "main moves the lines"
NEW_BASE="$(git_q rev-parse HEAD)"
git_q switch -q pr; git_q merge -q -m merge main
echo three > "$REPO/a.py"; echo new > "$REPO/b.py"; git_q add -A; git_q commit -q -m more
publish "$NEW_BASE"
prepare "$T/round-2" --base "$NEW_BASE" --prior "$T/round-1"
assert "only files with a new diff are reviewed" '[ "$(paste -sd, "$T/round-2/files.txt")" = "a.py,b.py" ]'
assert "moved lines are not a change" 'jq -e ".unchanged | index(\"long.txt\")" "$T/round-2/prep.json" >/dev/null'
assert "DIFF_FILE holds only those files" '[ "$(value_of DIFF_FILE)" = "$T/round-2/new.diff" ] && [ "$(grep -c "^diff --git" "$T/round-2/new.diff")" -eq 2 ]'
assert "FULL_DIFF_FILE holds the whole PR" 'grep -q "^+thirty" "$(value_of FULL_DIFF_FILE)"'
prepare "$T/round-3" --base "$NEW_BASE" --prior "$T/round-2"
assert "no new change means no agent" '[ "$RC" -eq 0 ] && [ "$(value_of AGENTS)" = none ]'

echo "Test: errors"
prepare "$T/round-4" --prior "$T/no-such-round"
assert "a prior round with no diff is an error" '[ "$RC" -eq 1 ] && grep -q "^error: .*pr.diff is missing" <<<"$OUT"'
rm "$FAKE_GH_DIR/pr.diff"
prepare "$T/round-5"
assert "a failed gh pr diff is an error" '[ "$RC" -eq 1 ] && grep -q "^error: gh pr diff failed" <<<"$OUT"'
assert "a failed fetch leaves no prep.json" '[ ! -e "$T/round-5/prep.json" ]'
: > "$FAKE_GH_DIR/pr.diff"
prepare "$T/round-6"
assert "an empty diff is an error" '[ "$RC" -eq 1 ] && grep -q "is empty" <<<"$OUT"'

finish

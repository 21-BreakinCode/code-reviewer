#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/_assert.sh"
STORE="$DIR/../lib/review-store.sh"
CLEAN="$DIR/../lib/clean-reviews.sh"

T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"
ROOT="$HOME/.claude/code-reviewer/reviews"
URL="https://github.com/acme/widget/pull/7"

echo "Test: review-store"
P7="$ROOT/acme/widget/pr-7"
set +e; OUT="$(bash "$STORE" latest "$URL" 2>&1)"; RC=$?; set -e
assert "latest without a review fails and names review-pr" '[ "$RC" -eq 1 ] && grep -q "review-pr" <<<"$OUT"'
OUT="$(bash "$STORE" new "$URL")"
assert "first round is round-1" 'grep -qxF "REVIEW_DIR=$P7/round-1" <<<"$OUT"'
assert "first round has no prior" 'grep -qxF "PRIOR_DIR=" <<<"$OUT"'
assert "round dir is private" '[ "$(stat -c %a "$P7/round-1" 2>/dev/null || stat -f %Lp "$P7/round-1")" = 700 ]'
set +e; bash "$STORE" latest "$URL" >/dev/null 2>&1; RC=$?; set -e
assert "a round without report.md is not finished" '[ "$RC" -eq 1 ]'
touch "$P7/round-1/report.md"
OUT="$(bash "$STORE" new "$URL" second-account)"
assert "second round points at the first" 'grep -qxF "ROUND=2" <<<"$OUT" && grep -qxF "PRIOR_DIR=$P7/round-1" <<<"$OUT"'
assert "gh login is saved for clean" '[ "$(cat "$P7/gh-login")" = second-account ]'
OUT="$(bash "$STORE" latest "$URL")"
assert "latest skips the empty round-2" 'grep -qxF "REVIEW_DIR=$P7/round-1" <<<"$OUT"'
OUT="$(bash "$STORE" new "$URL")"
assert "a new round after a failed one still points at the finished one" 'grep -qxF "ROUND=3" <<<"$OUT" && grep -qxF "PRIOR_DIR=$P7/round-1" <<<"$OUT"'
mkdir -p "$P7/round-10" && touch "$P7/round-10/report.md"
OUT="$(bash "$STORE" latest "$URL")"
assert "latest compares rounds as numbers" 'grep -qxF "ROUND=10" <<<"$OUT"'
set +e; OUT="$(bash "$STORE" new "https://github.com/acme/widget/issues/7" 2>&1)"; RC=$?; set -e
assert "issue url is refused" '[ "$RC" -eq 2 ] && grep -q "not a pull request url" <<<"$OUT"'

echo "Test: clean-reviews"
rows() { tr "\t" " " <<<"$OUT"; }
bash "$STORE" new "https://github.com/acme/widget/pull/8" >/dev/null
bash "$STORE" new "https://github.com/acme/gadget/pull/1" >/dev/null
bash "$STORE" new "https://github.com/other/tool/pull/3" >/dev/null
bash "$STORE" new "https://ghe.example.com/team/svc/pull/4" >/dev/null
echo '{"url": "https://ghe.example.com/team/svc/pull/4"}' > "$ROOT/team/svc/pr-4/round-1/pr.json"
mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
# fake gh: pr view <n> --repo <slug> ...  or  pr view <url> ...
[ "$1" = auth ] && { echo "token-of-$4"; exit 0; }
[ "$3" = https://ghe.example.com/team/svc/pull/4 ] && { echo MERGED; exit 0; }
case "$5#$3" in
  acme/widget#7) [ "$GH_TOKEN" = token-of-second-account ] && echo MERGED || exit 1 ;;
  acme/widget#8) echo OPEN ;;
  acme/gadget#1) echo CLOSED ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"

OUT="$(bash "$CLEAN")"
assert "list shows merged with the saved account" 'rows | grep -qE "^MERGED acme/widget#7 "'
assert "list shows open and closed" 'rows | grep -qE "^OPEN acme/widget#8" && rows | grep -qE "^CLOSED acme/gadget#1"'
assert "PR is asked by the url in pr.json, host and all" 'rows | grep -qE "^MERGED team/svc#4 "'
assert "unreadable PR is UNKNOWN" 'rows | grep -qE "^UNKNOWN other/tool#3"'
assert "list deletes nothing" '[ -d "$ROOT/acme/widget/pr-7" ] && ! grep -q deleted <<<"$OUT"'

set +e; bash "$CLEAN" --delete OPEN >/dev/null 2>&1; RC=$?; set -e
assert "open PRs can never be deleted" '[ "$RC" -eq 64 ]'

# Round 1 holds a call of each kind. Round 10 is broken JSON at first, so its calls cannot be saved.
CALLS="$ROOT/../calls.jsonl"
echo '[{"id": "a", "severity": "critical", "sources": ["security:auth"], "summary": "No role check"},
  {"id": "b", "severity": "suggestion", "sources": ["simplicity:shrink"], "summary": "Long loop"},
  {"id": "c", "severity": "important", "sources": ["ops:config"], "summary": "No default"},
  {"id": "d", "severity": "important", "sources": ["ops:ci"], "summary": "Slow build"}]' > "$P7/round-1/findings.json"
echo '{"decisions": {"a": {"call": "Block", "fix": "a", "round": 1}, "b": {"call": "Skip", "round": 1},
  "c": {"call": "Block"}, "d": {"call": "Discuss", "round": 1}, "review": {"action": "Comment"}}}' > "$P7/round-1/page.json"
echo '[]' > "$P7/round-10/findings.json"; echo '{broken' > "$P7/round-10/page.json"
OUT="$(bash "$CLEAN" --delete MERGED 2>&1)"
assert "a PR whose calls cannot be saved stays" '[ -d "$P7/round-1" ] && grep -q "cannot save the calls of acme/widget#7" <<<"$OUT" && ! rows | grep -q "acme/widget#7 .*deleted"'
echo '{}' > "$P7/round-10/page.json"
FULL_DISK="$(mktemp -d)"; printf '#!/bin/sh\n[ "$1" = . ] && exit 2\nexec /usr/bin/grep "$@"\n' > "$FULL_DISK/grep"; chmod +x "$FULL_DISK/grep"
OUT="$(PATH="$FULL_DISK:$PATH" bash "$CLEAN" --delete MERGED 2>&1)"; rm -r "$FULL_DISK"
assert "a PR stays when the write of its calls fails" '[ -d "$P7/round-1" ] && grep -q "cannot save the calls of acme/widget#7" <<<"$OUT"'

OUT="$(bash "$CLEAN" --delete MERGED)"
assert "clean keeps the final calls of the user" '[ "$(jq -r "[.repo, .pr, .id, .call, .severity] | join(\" \")" "$CALLS")" = "acme/widget 7 a Block critical
acme/widget 7 b Skip suggestion" ]'
assert "merged review is deleted" '! [ -d "$ROOT/acme/widget/pr-7" ] && rows | grep -qE "^MERGED acme/widget#7 .* deleted$"'
assert "open review stays" '[ -d "$ROOT/acme/widget/pr-8/round-1" ]'
assert "closed review stays without CLOSED" '[ -d "$ROOT/acme/gadget/pr-1" ]'

OUT="$(bash "$CLEAN" --delete MERGED,CLOSED)"
assert "closed review is deleted with CLOSED" '! [ -d "$ROOT/acme/gadget" ]'
assert "unknown review is never deleted" '[ -d "$ROOT/other/tool/pr-3" ]'
assert "owner dir stays while it has repos" '[ -d "$ROOT/acme/widget" ]'

finish

#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/_assert.sh"
HOOK="$DIR/../lib/review_body_hook.py"

T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/repo"

# hook <command> [cwd]: the hook output for a Bash call
hook() { jq -n --arg c "$1" --arg d "${2:-$T/repo}" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | python3 "$HOOK"; }
denied() { hook "$@" | jq -e '.hookSpecificOutput.permissionDecision == "deny"' >/dev/null; }
allowed() { [ -z "$(hook "$@")" ]; }
reason() { hook "$@" | jq -r '.hookSpecificOutput.permissionDecisionReason'; }
# comment_with <body>: a gh pr comment call with the body in single quotes
comment_with() { printf "gh pr comment 7 --body '%s'" "$1"; }

GOOD=$'## Blocker\n\n1. **A bug** ([a.go#L3](https://x/a.go#L3)). Fix it.\n\n## Suggestion\n\n1. **A name** ([L9](https://x/a.go#L9)).\n   - Rename it.\n\n## Nit\n\n1. A typo.'
printf '%s\n' "$GOOD" > "$T/repo/good.md"
printf '%s\n' $'Looks good.\n\n## Blocker\n\n1. **A bug**.' > "$T/repo/intro.md"
FENCED=$'## Suggestion\n\n1. **Shell**:\n\n```sh\n# not a heading\n## Nit\n## Nit\n```'
HEREDOC=$'gh pr review 7 --comment --body "$(cat <<\'EOF\'\n## Blocker\n\n1. **Say "no" (twice)** here.\nEOF\n)"'

echo "Test: review body hook allows"
assert "a good body file passes" 'allowed "gh pr review 7 --comment --body-file good.md"'
assert "a body with only Nit passes" 'allowed "$(comment_with $'"'"'## Nit\n\n1. A typo.'"'"')"'
assert "approve with no body passes" 'allowed "gh pr review 7 --approve"'
assert "an empty body passes" 'allowed "gh pr review 7 --approve --body \"\""'
assert "a non-gh command passes" 'allowed "ls -la"'
assert "gh pr view passes" 'allowed "gh pr view 7 --json body"'
assert "another tool passes" '[ -z "$(jq -n "{tool_name: \"Read\", tool_input: {file_path: \"x\"}}" | python3 "$HOOK")" ]'
assert "bad stdin prints nothing" '[ -z "$(echo "not json" | python3 "$HOOK")" ]'
assert "headings in a code fence do not count" 'allowed "$(comment_with "$FENCED")"'
assert "a literal dollar in single quotes is read" 'allowed "$(comment_with $'"'"'## Nit\n\n1. Drop ${lang}.'"'"')"'

echo "Test: review body hook denies a broken style"
assert "text before the first section" 'reason "gh pr review 7 --comment -F intro.md" | grep -qF "text before the first section"'
assert "an unknown heading" 'reason "$(comment_with $'"'"'## Blocker\n\n1. x\n\n## For the record\n\n- y'"'"')" | grep -qF "\"## For the record\" is not allowed"'
assert "sections out of order" 'reason "$(comment_with $'"'"'## Nit\n\n1. x\n\n## Blocker\n\n1. y'"'"')" | grep -qF "out of order"'
assert "a repeated section" 'reason "$(comment_with $'"'"'## Nit\n\n1. x\n\n## Nit\n\n1. y'"'"')" | grep -qF "more than once"'
assert "a Claude Code footer" 'reason "$(comment_with $'"'"'## Nit\n\n1. x\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)'"'"')" | grep -qF "Generated with [Claude Code]"'
assert "a Co-Authored-By line" 'reason "$(comment_with $'"'"'## Nit\n\n1. x\n\nCo-Authored-By: Claude <noreply@anthropic.com>'"'"')" | grep -qF "Co-Authored-By"'
assert "a plain comment" 'denied "gh pr comment 7 --body \"Thanks, LGTM\""'
assert "a deny is valid hook JSON" 'hook "gh pr comment 7 -b hi" | jq -e ".hookSpecificOutput.hookEventName == \"PreToolUse\"" >/dev/null'
assert "the reason states the rule" 'reason "gh pr comment 7 -b hi" | grep -qF "## Blocker, ## Suggestion, ## Nit"'

echo "Test: review body hook denies a question claim"
assert "a bold claim that ends with ? names the item" 'reason "$(comment_with $'"'"'## Blocker\n\n1. **A bug**. Fix it.\n2. **Why is this 200?** ([a.go#L3](https://x/a.go#L3)).'"'"')" | grep -qF "item 2 under \"## Blocker\" is a question"'
assert "a claim that ends with a full-width ？" 'denied "$(comment_with $'"'"'## Nit\n\n1. **為何不用 map？**'"'"')"'
assert "an item with no bold start that ends with ?" 'reason "$(comment_with $'"'"'## Nit\n\n1. Why not a map?'"'"')" | grep -qF "item 1 under \"## Nit\" is a question"'
assert "every question item is named" 'reason "$(comment_with $'"'"'## Suggestion\n\n1. **Why X?**\n2. **Why Y?**'"'"')" | grep -F "item 1 under" | grep -qF "item 2 under"'
assert "the reason states the statement rule" 'reason "$(comment_with $'"'"'## Nit\n\n1. Why not a map?'"'"')" | grep -qF "not as a question"'
assert "a ? in the item body after the claim passes" 'allowed "$(comment_with $'"'"'## Suggestion\n\n1. **The name hides the unit**. Is it ms?\n   - Rename it to `timeout_ms`.'"'"')"'
assert "a ? in a nested line passes" 'allowed "$(comment_with $'"'"'## Suggestion\n\n1. **The name hides the unit**.\n   1. Is it ms?'"'"')"'
assert "a ? in a code fence passes" 'allowed "$(comment_with $'"'"'## Suggestion\n\n1. **Shell**:\n\n```sh\n1. why?\n```'"'"')"'
assert "a reply with a ? passes" 'allowed "$(comment_with $'"'"'## Reply to review\n\n1. **Not fixed**: why change it?'"'"')"'

echo "Test: review body hook checks an author reply"
REPLY_HEAD=$'## Reply to review\n\n'
REPLY=$'## Reply to review\n\nOne of two points is fixed.\n\n1. **Fixed** in e9d8ea5: empty input. `parse` now returns early. Test: `test_empty`.\n   1. A nested step.\n2. **Not fixed**: the cache. It needs a schema change first.\n\nDocs: one new pitfall.\n\nVerified on e9d8ea5:\n- `make test`: 14 passed.\n- not run: the old version.'
printf '%s\n' "$REPLY" > "$T/repo/reply.md"
assert "a reply with an intro, items, and evidence passes" 'allowed "gh pr comment 7 --body-file reply.md"'
assert "a reply with a linked commit passes" 'allowed "$(comment_with "${REPLY_HEAD}1. **Fixed** in [e9d8ea5](https://x/commit/e9d8ea5): the name.")"'
assert "a reply with two commits passes" 'allowed "$(comment_with "${REPLY_HEAD}1. **Fixed** in e9d8ea5 and 85715c0: the name.")"'
assert "a code fence in a reply does not count" 'allowed "$(comment_with "$REPLY"$'"'"'\n\n```sh\n# a comment\n1. output\n```'"'"')"'
assert "gh pr review refuses a reply" 'reason "gh pr review 7 --comment --body-file reply.md" | grep -qF "\"## Reply to review\" is not allowed"'
assert "a reply without the heading" 'reason "$(comment_with "${REPLY#"$REPLY_HEAD"}")" | grep -qF "To answer a review of your own PR"'
assert "text before the reply heading" 'denied "$(comment_with "Hi. 

$REPLY")"'
assert "a reply with no numbered item" 'reason "$(comment_with "${REPLY_HEAD}All fixed.")" | grep -qF "no numbered item"'
assert "an item with no status" 'reason "$(comment_with "$REPLY"$'"'"'\n\n3. the name: renamed.'"'"')" | grep -qF "item 3 "'
assert "a fixed item with no commit" 'reason "$(comment_with "${REPLY_HEAD}1. **Fixed**: the name.")" | grep -qF "item 1 "'
assert "a fixed item with no evidence" 'denied "$(comment_with "${REPLY_HEAD}1. **Fixed** in e9d8ea5")"'
assert "a linked commit with no evidence" 'denied "$(comment_with "${REPLY_HEAD}1. **Fixed** in [e9d8ea5](https://x/commit/e9d8ea5)")"'
assert "a not fixed item with no reason" 'denied "$(comment_with "${REPLY_HEAD}1. **Not fixed**")"'
assert "a review section in a reply" 'reason "$(comment_with "$REPLY"$'"'"'\n\n## Nit\n\n- x'"'"')" | grep -qF "\"## Nit\" is not allowed in a reply"'
assert "a footer in a reply" 'reason "$(comment_with "$REPLY"$'"'"'\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)'"'"')" | grep -qF "Generated with [Claude Code]"'

echo "Test: review body hook reads each command form"
assert "-b form" 'denied "gh pr comment 7 -b hello"'
assert "--body= form" 'denied "gh pr comment 7 --body=hello"'
assert "--body-file= with an absolute path" 'denied "gh pr review 7 --comment --body-file=$T/repo/intro.md"'
assert "--body-file= with a good absolute path" 'allowed "gh pr review 7 --comment --body-file=$T/repo/good.md"'
assert "-F with a good file" 'allowed "gh pr comment 7 -F good.md"'
assert "attached -b form" 'denied "gh pr comment 7 -bhi"'
assert "attached -F form with a good file" 'allowed "gh pr comment 7 -Fgood.md"'
assert "attached -F- reads stdin" 'denied "gh pr comment 7 -F- < good.md"'
assert "a relative path resolves against cwd" 'allowed "gh pr review 7 --comment --body-file good.md" "$T/repo"'
assert "a relative path from another cwd is missing" 'denied "gh pr review 7 --comment --body-file good.md" "$T"'
assert "a heredoc body with quotes and parens passes" 'allowed "$HEREDOC"'
assert "a bad heredoc body is denied" 'denied "${HEREDOC/\#\# Blocker/Intro}"'
assert "an env prefix is read" 'denied "GH_TOKEN=\"\$(gh auth token --user me)\" gh pr comment 7 -b hi"'
assert "a good body after an env prefix passes" 'allowed "GH_TOKEN=\"\$(gh auth token --user me)\" gh pr review 7 --comment -F good.md"'
assert "the second of two && calls is read" 'denied "gh pr review 7 --approve && gh pr comment 7 -b hi"'
assert "a call after a newline is read" 'denied "echo hi
gh pr comment 7 -b hi"'

echo "Test: review body hook denies a body it cannot read"
assert "a \$VAR path" 'reason "gh pr review 7 --comment --body-file \"\$BODY\"" | grep -qF "literal path"'
assert "a command substitution body" 'denied "gh pr comment 7 --body \"\$(cat x.md)\""'
UNQUOTED_HEREDOC=$'gh pr comment 7 --body "$(cat <<EOF\n## Nit\n\n1. Drop $X.\nEOF\n)"'
assert "an unquoted heredoc with a dollar" 'reason "$UNQUOTED_HEREDOC" | grep -qF "heredoc delimiter is not quoted"'
assert "a body from stdin" 'denied "gh pr comment 7 -F - < good.md"'
assert "a missing file" 'reason "gh pr comment 7 -F nope.md" | grep -qF "nope.md"'

echo "Test: review body hook is a soft rule"
asks_user() { grep -F "AskUserQuestion" <<<"$1" | grep -qF "CODE_REVIEWER_STYLE_OK=1 in front of gh"; }
assert "a marked call with a broken body passes" 'allowed "CODE_REVIEWER_STYLE_OK=1 gh pr comment 7 -b hi"'
assert "a marked call with an unreadable body passes" 'allowed "CODE_REVIEWER_STYLE_OK=1 gh pr comment 7 -F nope.md"'
assert "a marker after an env prefix passes" 'allowed "GH_TOKEN=\"\$(gh auth token --user me)\" CODE_REVIEWER_STYLE_OK=1 gh pr review 7 --comment -F intro.md"'
assert "a marker on one call does not pass the next call" 'denied "CODE_REVIEWER_STYLE_OK=1 gh pr review 7 --approve && gh pr comment 7 -b hi"'
assert "a marker after gh does not count" 'denied "gh pr comment 7 -b hi CODE_REVIEWER_STYLE_OK=1"'
assert "the reason tells Claude to ask the user" 'asks_user "$(reason "gh pr comment 7 -b hi")"'
assert "the reason for an unreadable body asks the user too" 'asks_user "$(reason "gh pr comment 7 -F nope.md")"'

finish

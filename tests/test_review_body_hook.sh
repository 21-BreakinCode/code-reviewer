#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/_assert.sh"
HOOK="$DIR/../lib/review_body_hook.py"

T="$(cd "$(mktemp -d)" && pwd -P)"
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

finish

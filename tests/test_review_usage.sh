#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/_assert.sh"
USAGE="$DIR/../lib/review-usage.py"

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export CLAUDE_CONFIG_DIR="$T/config" CLAUDE_CODE_SESSION_ID=session-1
AGENTS="$CLAUDE_CONFIG_DIR/projects/-repo/session-1/subagents"
mkdir -p "$AGENTS" "$T/round-1"
echo '{"started_at": "2026-12-23T10:00:00+00:00"}' > "$T/round-1/prep.json"

agent() {  # <file id> <agent type> <hour:minute> ; one reply on two lines, then a second reply
  jq -n --arg type "$2" '{agentType: $type}' > "$AGENTS/agent-$1.meta.json"
  local usage='{"input_tokens": 1, "cache_creation_input_tokens": 10, "cache_read_input_tokens": 100, "output_tokens": 5}'
  {
    echo "{\"type\": \"user\", \"timestamp\": \"2026-12-23T$3:00.000Z\", \"message\": {}}"
    echo "{\"type\": \"assistant\", \"timestamp\": \"2026-12-23T$3:10.000Z\", \"message\": {\"id\": \"m1\", \"model\": \"opus\", \"usage\": $usage}}"
    echo "{\"type\": \"assistant\", \"timestamp\": \"2026-12-23T$3:11.000Z\", \"message\": {\"id\": \"m1\", \"model\": \"opus\", \"usage\": $usage}}"
    echo "{\"type\": \"assistant\", \"timestamp\": \"2026-12-23T$3:30.000Z\", \"message\": {\"id\": \"m2\", \"model\": \"opus\", \"usage\": $usage}}"
    printf '{"type": "assist'
  } > "$AGENTS/agent-$1.jsonl"
}
run() { set +e; OUT="$(python3 "$USAGE" "$@" 2>&1)"; RC=$?; set -e; }

agent old code-reviewer:correctness-reviewer 09:00
agent other wstack:reviewer 10:05
run "$T/round-1"
assert "no agent of this round is an error, with no file" '[ "$RC" -eq 1 ] && grep -q "^error: no code-reviewer agent" <<<"$OUT" && [ ! -e "$T/round-1/usage.json" ]'

agent new code-reviewer:correctness-reviewer 10:05
run "$T/round-1"
assert "counts only the agents of this plugin and this round" '[ "$RC" -eq 0 ] && [ "$(jq -r ".agents | map(.agent) | join(\",\")" "$T/round-1/usage.json")" = correctness-reviewer ]'
assert "a reply on two lines counts once" '[ "$(jq -c ".total" "$T/round-1/usage.json")" = "{\"input\":2,\"cache_write\":20,\"cache_read\":200,\"output\":10}" ]'
assert "time runs from the first line to the last" '[ "$(jq ".agents[0].seconds" "$T/round-1/usage.json")" = 30 ]'
run "$T"
assert "a folder with no prep.json is an error" '[ "$RC" -eq 1 ] && grep -q "prep.json is missing" <<<"$OUT"'
finish

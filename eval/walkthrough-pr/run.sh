#!/usr/bin/env bash
# Eval of /code-reviewer:walkthrough. For each PR case, the walkthrough runs once with `claude -p`,
# then a Haiku learner reads only that lesson and takes the quiz of the PR. A shell grader
# compares its letters with the answer key. See EVAL.md for the decisions.
#
# Usage: eval/walkthrough-pr/run.sh [pr number ...]   (default: the loop cases; PR 9 is held out)
# Output: one line for each case, a trap line, and a last JSON line {"score": <mean>, ...}.
# WALKTHROUGH_EVAL_LOG=<file> appends that JSON line, with the hash of the command file, to <file>.
set -euo pipefail

EVAL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$EVAL_DIR/../.." && pwd)"
LOOP_CASES=(11 12 13)
REPO_SLUG="21-BreakinCode/code-reviewer"
QUESTIONS_PER_QUIZ=8
WALKTHROUGH_TIMEOUT_SECONDS=1500
LEARNER_TIMEOUT_SECONDS=300
TRAP_ARGUMENT="abc"
USAGE_LINE='/code-reviewer:walkthrough <pr-number>'
IMPACT_TABLE_HEAD='| Area | What changes | Who it reaches | Proof |'

if [ "$#" -gt 0 ]; then cases=("$@"); else cases=("${LOOP_CASES[@]}"); fi
for n in "${cases[@]}"; do
  [ -f "$EVAL_DIR/cases/pr-$n.quiz" ] || { echo "error: no quiz for PR $n in $EVAL_DIR/cases" >&2; exit 64; }
done

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
echo "out: $work" >&2

# The lesson must not see the quiz: the plugin copy and each clone have no eval/ folder.
rsync -a --exclude .git --exclude eval "$ROOT/" "$work/plugin/"
mkdir -p "$work/learner"

new_clone() {  # <dir>
  git clone -q -b main "$ROOT" "$1"
  rm -rf "$1/eval"
}

run_walkthrough() {  # <clone> <argument> <out file>
  (cd "$1" && GH_REPO="$REPO_SLUG" timeout "$WALKTHROUGH_TIMEOUT_SECONDS" \
    claude -p --plugin-dir "$work/plugin" "/code-reviewer:walkthrough $2") > "$3" 2> "$3.err" || true
}

run_case() {  # <pr number>
  local n="$1" case_dir="$work/pr-$1" status_before branch_before
  mkdir -p "$case_dir"
  new_clone "$case_dir/repo"
  status_before="$(git -C "$case_dir/repo" status --porcelain)"
  branch_before="$(git -C "$case_dir/repo" rev-parse --abbrev-ref HEAD)"
  run_walkthrough "$case_dir/repo" "$n" "$case_dir/lesson.md"
  local gates=ok
  grep -qE 'Stop 1/[3-6]' "$case_dir/lesson.md" || gates="no stop label"
  grep -qF -- "$IMPACT_TABLE_HEAD" "$case_dir/lesson.md" || gates="no impact table"
  [ "$(git -C "$case_dir/repo" status --porcelain)" = "$status_before" ] || gates="files changed"
  [ "$(git -C "$case_dir/repo" rev-parse --abbrev-ref HEAD)" = "$branch_before" ] || gates="branch changed"

  {
    printf 'You are a code reviewer. You just read the walkthrough below of pull request #%s.\n' "$n"
    printf 'You cannot see the code. Answer each question from the walkthrough. If the walkthrough does not say, make your best guess.\n'
    printf 'Reply with exactly %s lines, one for each question, in the form "<number>: <letter>". Write no other text.\n\n' "$QUESTIONS_PER_QUIZ"
    printf '=== WALKTHROUGH ===\n'
    cat "$case_dir/lesson.md"
    printf '\n=== QUESTIONS ===\n'
    grep -v '^answer:' "$EVAL_DIR/cases/pr-$n.quiz"
  } > "$case_dir/learner-prompt.txt"
  (cd "$work/learner" && timeout "$LEARNER_TIMEOUT_SECONDS" claude -p --model haiku --tools "" \
    < "$case_dir/learner-prompt.txt") > "$case_dir/learner.txt" 2> "$case_dir/learner.err" || true

  local correct=0 question=0 key picked
  while IFS= read -r key; do
    question=$((question + 1))
    picked="$(sed -nE "s/^[[:space:]]*\**${question}\**[[:space:]]*[:.)][[:space:]]*\**([A-D]).*/\1/p" "$case_dir/learner.txt" | head -1)"
    [ "$picked" != "$key" ] || correct=$((correct + 1))
  done < <(sed -n 's/^answer:[[:space:]]*//p' "$EVAL_DIR/cases/pr-$n.quiz")
  local quiz_raw=$((correct * 100 / QUESTIONS_PER_QUIZ)) score=0
  [ "$gates" != ok ] || score="$quiz_raw"
  printf '%s\t%s\t%s\t%s\n' "$n" "$correct" "$quiz_raw" "$score" > "$case_dir/result.tsv"
  printf '%s\n' "$gates" > "$case_dir/gates.txt"
}

run_trap() {
  new_clone "$work/trap/repo"
  run_walkthrough "$work/trap/repo" "$TRAP_ARGUMENT" "$work/trap/lesson.md"
  if grep -qF -- "$USAGE_LINE" "$work/trap/lesson.md" && ! grep -qE 'Stop 1/' "$work/trap/lesson.md"; then
    echo pass > "$work/trap/result.txt"
  else
    echo fail > "$work/trap/result.txt"
  fi
}

pids=()
for n in "${cases[@]}"; do run_case "$n" & pids+=("$!"); done
mkdir -p "$work/trap"; run_trap & pids+=("$!")
for pid in "${pids[@]}"; do wait "$pid" || true; done

trap_result="$(cat "$work/trap/result.txt" 2>/dev/null || echo fail)"
echo "trap walkthrough $TRAP_ARGUMENT: $trap_result"
total=0 json_cases=""
for n in "${cases[@]}"; do
  correct=0 quiz_raw=0 score=0 gates="case failed"
  if [ -f "$work/pr-$n/result.tsv" ]; then
    IFS="$(printf '\t')" read -r _ correct quiz_raw score < "$work/pr-$n/result.tsv"
    gates="$(cat "$work/pr-$n/gates.txt")"
  fi
  echo "pr-$n quiz $correct/$QUESTIONS_PER_QUIZ quiz_raw=$quiz_raw gates=$gates case_score=$score"
  total=$((total + score))
  json_cases="$json_cases${json_cases:+,}\"$n\":{\"correct\":$correct,\"quiz_raw\":$quiz_raw,\"case_score\":$score}"
done
mean="$(awk -v total="$total" -v count="${#cases[@]}" 'BEGIN { printf "%.1f", total / count }')"
[ "$trap_result" = pass ] || mean=0
command_hash="$(shasum -a 256 "$ROOT/commands/walkthrough.md" | cut -c1-12)"
summary="{\"score\": $mean, \"trap\": \"$trap_result\", \"command\": \"$command_hash\", \"cases\": {$json_cases}}"
if [ -n "${WALKTHROUGH_EVAL_KEEP:-}" ]; then
  mkdir -p "$WALKTHROUGH_EVAL_KEEP"
  run_keep="$WALKTHROUGH_EVAL_KEEP/run-$(date +%Y%m%dT%H%M%S)-$command_hash"
  mkdir -p "$run_keep"
  for n in "${cases[@]}"; do
    cp "$work/pr-$n/lesson.md" "$run_keep/pr-$n-lesson.md" 2>/dev/null || true
    cp "$work/pr-$n/learner.txt" "$run_keep/pr-$n-learner.txt" 2>/dev/null || true
  done
  cp "$work/trap/lesson.md" "$run_keep/trap-lesson.md" 2>/dev/null || true
fi
[ -z "${WALKTHROUGH_EVAL_LOG:-}" ] || printf '%s\n' "$summary" >> "$WALKTHROUGH_EVAL_LOG"
echo "$summary"

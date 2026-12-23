#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/_assert.sh"
BUILD="$DIR/../lib/build-review-page.py"
DRIFT="$DIR/../lib/check-base-drift.sh"
FX="$DIR/fixtures/review-page"

T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export GIT_CEILING_DIRECTORIES="$T"
git_q() { git -c user.email=t@t -c user.name=t "$@"; }
commit_all() { git_q -C "$REPO" add -A && git_q -C "$REPO" commit -q -m "$1"; }

# main has old_helper. The PR renames it to double. main then adds caller.py,
# which still calls old_helper: a clean merge that breaks at run time.
REPO="$T/repo"
git_q init -q -b main "$REPO"
printf 'def old_helper(value):\n    return value * 2  # twice\n\n\ndef total(values):\n    return sum(old_helper(v) for v in values)\n' > "$REPO/app.py"
commit_all base
MERGE_BASE="$(git -C "$REPO" rev-parse HEAD)"
git_q -C "$REPO" switch -q -c pr
printf 'def double(value):\n    return value * 2  # twice\n\n\ndef total(values):\n    return sum(double(v) for v in values)\n' > "$REPO/app.py"
commit_all rename
HEAD_SHA="$(git -C "$REPO" rev-parse HEAD)"
git_q -C "$REPO" switch -q main
printf 'from app import old_helper\n\nprint("total:", old_helper(3))  # still the old name\n' > "$REPO/caller.py"
commit_all caller
LATEST_BASE="$(git -C "$REPO" rev-parse HEAD)"

REVIEW="$T/review"
mkdir -p "$REVIEW"
cp "$FX/findings.json" "$FX/page.json" "$REVIEW/"
git -C "$REPO" diff "$MERGE_BASE" "$HEAD_SHA" > "$REVIEW/pr.diff"
bash "$DRIFT" "$REPO" "$LATEST_BASE" "$HEAD_SHA" > "$REVIEW/drift.json"
printf '# PR #7 Review: Rename the helper\n\n## Verdict: NEEDS_DISCUSSION\n' > "$REVIEW/report.md"
jq -n --arg head "$HEAD_SHA" '{number: 7, title: "Rename the helper", url: "https://github.com/acme/widget/pull/7",
  author: {login: "dev"}, headRefName: "rename-helper", baseRefName: "main", headRefOid: $head,
  additions: 2, deletions: 2, changedFiles: 1}' > "$REVIEW/pr.json"

run_case() {  # <page.json jq filter> [findings.json jq filter] ; sets OUT and RC
  local dir
  dir="$(mktemp -d "$T/case.XXXXXX")"
  cp "$REVIEW"/pr.json "$REVIEW"/pr.diff "$REVIEW"/drift.json "$REVIEW"/report.md "$dir/"
  jq "$1" "$REVIEW/page.json" > "$dir/page.json"
  jq "${2:-.}" "$REVIEW/findings.json" > "$dir/findings.json"
  set +e; OUT="$(python3 "$BUILD" "$dir" "$REPO" 2>&1)"; RC=$?; set -e
}

panel_titles() { grep '^## ' "$1" | sed 's/^## //' | paste -sd '|' -; }

echo "Test: build from the fixture"
set +e; OUT="$(python3 "$BUILD" "$REVIEW" "$REPO" 2>&1)"; RC=$?; set -e
PAGE="$REVIEW/pr7-review.html"
D="$REVIEW/pr7-review.md"
assert "builds with exit 0" '[ "$RC" -eq 0 ]'
assert "prints PAGE_FILE" 'grep -qxF "PAGE_FILE=$PAGE" <<<"$OUT"'
assert "prints DRAFT_FILE" 'grep -qxF "DRAFT_FILE=$D" <<<"$OUT"'
[ -f "$PAGE" ] && [ -f "$D" ] || { echo "$OUT"; finish; exit 1; }
assert "am rendered with no error" 'grep -qF "am: ✓ $PAGE" <<<"$OUT" && ! grep -q "✗" <<<"$OUT"'
assert "am kept its state in the review dir" '[ -d "$REVIEW/.am" ]'
assert "page title names the repo, PR, round and version" 'grep -qF "<title>acme/widget PR 7 review, round 1, version 1</title>" "$PAGE"'
assert "page is a doc with the flow diagrams and asks" 'grep -q "8 panels · callout×1 kv×1 flow×2 ask×5" <<<"$OUT"'
assert "panels walk overview, arch, findings most severe first, verdict" \
  '[ "$(panel_titles "$D")" = "Overview|Architecture before|Architecture after|Important: New code on main still calls the old helper|Suggestion: No test covers \`total\`|Done well|How this review was made|Verdict" ]'
assert "verdict comes from report.md" 'grep -qxF "\`\`\`callout warn Verdict: NEEDS_DISCUSSION" "$D"'
assert "before diagram reads the merge base" 'grep -qF "The code at the merge base \`${MERGE_BASE:0:7}\`. Drawn from: \`code app.py:1-6 @base\`." "$D"'
assert "after diagram reads the PR head" 'grep -qF "The code at the PR head \`${HEAD_SHA:0:7}\`." "$D"'
assert "diagram source goes into a flow fence" 'grep -A1 -xF "\`\`\`flow LR" "$D" | grep -qxF "total -> *double: calls"'
assert "file and line come from findings.json" 'grep -qxF "\`app.py:5\`, found by test." "$D"'
assert "areas come from the finding sources" 'grep -qxF "\`app.py:1\`, found by correctness, policy." "$D"'
assert "claims carry their check" 'grep -qxF -- "- **FACT, read, not run:** The import fails at run time. I did not run it." "$D"'

assert "code ref copies the real lines with context" \
  'grep -A4 -F "py title=\"app.py L5-6 at the PR head" "$D" | tail -2 | paste -sd "|" - | grep -qxF "def total(values):|    return sum(double(v) for v in values)"'
assert "code ref numbers and marks the cited lines" 'grep -qxF "\`\`\`py title=\"app.py L5-6 at the PR head ${HEAD_SHA:0:7}\" start=3 hl=5-6 add=6" "$D"'
assert "code ref marks the lines the PR added" 'grep -qF "hl=5-6 add=6" "$D" && ! grep -qF "caller.py L1-3 at the test merge of" <(grep -F "add=" "$D")'
assert "page colors code tokens" 'grep -qF "<span class=\"am-tk-kw\">def</span>" "$PAGE" && grep -qF "<span class=\"am-tk-str\">&quot;total:&quot;</span>" "$PAGE" && grep -qF "<span class=\"am-tk-com\"># still the old name</span>" "$PAGE"'
assert "code ref shows the PR-added line in green" 'grep -qF "am-ln am-ln--hl am-ln--add\" data-n=\"6\"" "$PAGE"'
assert "finding head is sticky" 'grep -qF "position: sticky; top: 52px" "$PAGE" && grep -qF "min-width: 0; overflow: clip;" "$PAGE" && ! grep -qE "\.am-panel \{[^}]*overflow: hidden" "$PAGE"'
assert "navbar comes right after body" 'grep -A1 -xF "<body>" "$PAGE" | grep -q "^<header class=\"rp-nav\""'
assert "navbar names the PR" 'grep -qF "<a class=\"rp-nav-pr\" href=\"https://github.com/acme/widget/pull/7\">#7</a> <span class=\"rp-nav-title\">Rename the helper</span>" "$PAGE"'
outline_hrefs() { grep -o '<ol class="am-outline-list">.*</ol>' "$PAGE" | grep -o 'href="#panel-[A-Z]*"' | paste -sd ' ' -; }
tab_hrefs() { grep -o '<nav class="rp-nav-tabs".*</nav>' "$PAGE" | grep -o 'href="#panel-[A-Z]*"' | paste -sd ' ' -; }
assert "navbar has one tab for each outline link" '[ -n "$(outline_hrefs)" ] && [ "$(tab_hrefs)" = "$(outline_hrefs)" ]'
assert "navbar is sticky and hides the side rail" 'grep -qF ".rp-nav { position: sticky; top: 0;" "$PAGE" && grep -qF ".am-toc { display: none !important; }" "$PAGE"'
assert "navbar is hidden in print" 'grep -qF "@media print { .rp-nav { display: none !important; } }" "$PAGE"'
assert "navbar script marks the current tab" 'grep -qF "rp-nav-tabs" "$PAGE" && grep -qF "aria-current" <(grep -A40 -F "<script data-rp-nav>" "$PAGE")'
NAV_HASH="$( { printf '\n'; cat "$DIR/../lib/review-navbar.js"; } | openssl dgst -sha256 -binary | openssl base64 -A)"
assert "page CSP allows the navbar script" 'grep -qF "script-src '"'"'sha256-$NAV_HASH'"'"'" "$PAGE"'
nav_tabs() { grep -o '<a class="rp-tab"[^>]*>\(<span[^>]*>[^<]*</span>\)*</a>' "$1"; }
discussion_tab_texts() { nav_tabs "$1" | grep -F ' data-rp-in-discussion>' | sed 's/.*<span class="rp-tab-text" title="\([^"]*\)">.*/\1/' | paste -sd '|' -; }
assert "a page with no folded panel marks no tab" '[ "$(nav_tabs "$PAGE" | wc -l)" -gt 0 ] && [ -z "$(discussion_tab_texts "$PAGE")" ]'
assert "page styles the tab of a finding in discussion" 'grep -qF ".rp-tab[data-rp-in-discussion] .rp-tab-key {" "$PAGE"'
assert "diff ref writes a true hunk header" 'grep -A1 -F "diff view=inline file=app.py" "$D" | grep -qxF "@@ -1,6 +1,6 @@"'
assert "diff ref shows the removed line" 'grep -qxF -- "-def old_helper(value):" "$D"'
assert "grep ref on the test merge finds the new caller" 'grep -qxF "caller.py:1:from app import old_helper" "$D"'
assert "grep ref names the command and the place" 'grep -qE "^\`\`\`text title=\"git grep -n -I -w -e old_helper [0-9a-f]{7} \(test merge of main" "$D"'
assert "code ref on the test merge names it" 'grep -qF "py title=\"caller.py L1-3 at the test merge" "$D"'
assert "important finding suggests Block" 'grep -A2 -xF "[caller-uses-removed-helper] Your call on this finding?" "$D" | grep -qxF "* Block | must change before merge"'
assert "suggestion finding suggests Suggest" 'grep -A3 -xF "[total-has-no-test] Your call on this finding?" "$D" | grep -qxF "* Suggest | recommended, the author decides"'
assert "a finding offers the call Nit" 'grep -A6 -xF "[total-has-no-test] Your call on this finding?" "$D" | grep -qxF -- "- Nit | optional, no reply needed"'
assert "two fixes get a fix ask, first suggested" 'grep -A1 -xF "[caller-uses-removed-helper] Which fix?" "$D" | grep -qxF "* a. Fix the caller in the merge"'
assert "one fix gets no fix ask" '! grep -qF "[total-has-no-test] Which fix?" "$D"'
assert "verdict asks suggest the report verdict" 'grep -A3 -xF "[review] GitHub action?" "$D" | grep -qxF "* Comment | feedback without a verdict"'
assert "verdict asks who posts" 'grep -qxF "[review] Who posts the review?" "$D"'
assert "method notes come first in the notes" 'grep -A2 -xF "## How this review was made" "$D" | grep -qF "${HEAD_SHA:0:7}"'
assert "page text stays text" 'grep -qF "&lt;/script&gt;&lt;!--" "$PAGE"'
assert "builds with the system python too (3.9 on macOS)" '! [ -x /usr/bin/python3 ] || /usr/bin/python3 "$BUILD" "$REVIEW" "$REPO" >/dev/null'

assert "page uses the bundled GitHub theme" 'grep -q "doc · github ·" <<<"$OUT" && grep -qF "<html lang=\"en\" data-theme=\"github\"" "$PAGE"'
assert "theme picker has one option and is hidden" '[ "$(grep -F "<select data-am=\"theme\">" "$PAGE" | grep -o "<option " | wc -l | tr -d " ")" = 1 ] && grep -qF "<label class=\"am-pick\" hidden>" "$PAGE" && grep -qF ".am-pick[hidden] { display: none; }" "$PAGE"'
assert "page carries no other theme" '! grep -qE "<option value=\"(blueprint|shadcn|paper|night-shift)\"" "$PAGE"'
assert "page CSS has the Primer light and dark colors" 'grep -qF "#0969da" "$PAGE" && grep -qF "#0d1117" "$PAGE"'
assert "mode picker stays" 'grep -qF "<label class=\"am-pick\">Mode<select data-am=\"mode\">" "$PAGE"'
assert "version 1 has no What changed panel" '! grep -q "^## What changed" "$D"'
assert "version 1 is kept in history" '[ -f "$REVIEW/history/v1.page.json" ] && [ -f "$REVIEW/history/v1.html" ] && grep -qxF "VERSION=1" <<<"$OUT"'
assert "a page with no review draft writes no review body" '[ ! -e "$REVIEW/review-body.md" ] && ! grep -qxF "## Review draft" "$D"'

echo "Test: version 2 after a reply"
V2="$(mktemp -d "$T/case.XXXXXX")"
cp -R "$REVIEW"/. "$V2/"
jq '.version = 2
  | .changes = ["You chose Skip for the test finding."]
  | .findings["total-has-no-test"].title = "No test calls `total`"
  | .thread = [{"version": 1, "finding": "total-has-no-test", "question": "Why isn'"'"'t one test enough?", "answer": "One test is enough. Only `app.py` uses `total`."}]
  | .decisions = {"total-has-no-test": {"call": "Skip", "fix": "a"}, "caller-uses-removed-helper": {"call": "Block", "fix": "b"}, "review": {"action": "Hold", "poster": "Me"}}' \
  "$REVIEW/page.json" > "$V2/page.json"
set +e; OUT="$(python3 "$BUILD" "$V2" "$REPO" 2>&1)"; RC=$?; set -e
D2="$V2/pr7-review.md"
assert "version 2 builds" '[ "$RC" -eq 0 ] && grep -qxF "VERSION=2" <<<"$OUT"' || echo "$OUT"
assert "What changed comes first, with no top question panel" \
  '[ "$(panel_titles "$D2" | cut -d"|" -f1-2)" = "What changed since version 1|Overview" ]'
assert "changes list the text from page.json" 'grep -qxF -- "- You chose Skip for the test finding." "$D2"'
assert "changes list the changed finding" 'grep -qxF -- "- Changed findings: \`total-has-no-test\`." "$D2"'
assert "question keeps the reader text, contraction and all" 'grep -qxF "> Why isn'"'"'t one test enough?" "$D2"'
assert "answer follows the question" 'grep -A2 -xF "> Why isn'"'"'t one test enough?" "$D2" | grep -qxF "One test is enough. Only \`app.py\` uses \`total\`."'
assert "earlier call becomes the suggestion" 'grep -A4 -xF "[total-has-no-test] Your call on this finding?" "$D2" | grep -qxF "* Skip | do not mention it"'
assert "earlier fix becomes the suggestion" 'grep -A2 -xF "[caller-uses-removed-helper] Which fix?" "$D2" | grep -qxF "* b. Keep a short alias"'
assert "earlier review answers become the suggestion" 'grep -A4 -xF "[review] GitHub action?" "$D2" | grep -qxF "* Hold | post nothing now" && grep -A2 -xF "[review] Who posts the review?" "$D2" | grep -qxF "* Me | I post it on GitHub"'
assert "title names version 2" 'grep -qxF "title: acme/widget PR 7 review, round 1, version 2" "$D2"'
assert "both versions stay in history" '[ -f "$V2/history/v1.html" ] && [ -f "$V2/history/v2.html" ]'

assert "earlier answer names both parts the user gave" 'grep -qxF "Your answer in an earlier reply: **Block**, fix **b**. The page suggests it again." "$D2"'
run_case '.decisions = {"caller-uses-removed-helper": {"call": "Suggest"}}'
assert "a call alone never claims a fix" '[ "$RC" -eq 0 ] && grep -qxF "Your answer in an earlier reply: **Suggest**. The page suggests it again." "$(ls "$(dirname "$(sed -n "s/^PAGE_FILE=//p" <<<"$OUT")")"/pr7-review.md)"' || echo "$OUT"
assert "a call with no round keeps both panels open" \
  '[ "$(panel_titles "$D2" | grep -o "Important: \|Suggestion: " | wc -l)" -eq 2 ] && ! grep -q "<section class=\"am-panel\" data-rp-fold" "$V2/pr7-review.html"'

echo "Test: a call of this round folds or drops the panel"
case_files() { CASE_DIR="$(dirname "$(sed -n 's/^PAGE_FILE=//p' <<<"$OUT")")"; P="$CASE_DIR/pr7-review.html"; DC="$CASE_DIR/pr7-review.md"; }
run_case '.findings["total-has-no-doc"] = (.findings["total-has-no-test"] | .title = "No docstring on `total`")
  | .decisions = {"caller-uses-removed-helper": {"call": "Block", "fix": "b", "round": 1},
    "total-has-no-test": {"call": "Suggest", "round": 1}, "total-has-no-doc": {"call": "Nit", "fix": "a", "round": 1}}' \
  '. + [.[] | select(.id == "total-has-no-test") | .id = "total-has-no-doc"]'
case_files
assert "three decided findings build" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "Block, Suggest, and Nit each fold" '[ "$(grep -c "<section class=\"am-panel\" data-rp-fold=\"closed\" id=" "$P")" -eq 3 ]'
assert "a folded panel names the call and the fix" \
  'grep -qxF "## Important: New code on main still calls the old helper {meta=\"Your call: Block, fix b\"}" "$DC" && grep -qxF "## Suggestion: No docstring on \`total\` {meta=\"Your call: Nit, fix a\"}" "$DC"'
assert "a folded panel with no fix names the fix that the page suggests" 'grep -qxF "## Suggestion: No test covers \`total\` {meta=\"Your call: Suggest, fix a\"}" "$DC"'
assert "each folded head has a closed Show button" \
  '[ "$(grep -c "<span class=\"am-panel-meta\">Your call: [^<]*</span><button class=\"rp-fold\" type=\"button\" aria-expanded=\"false\">Show</button></header>" "$P")" -eq 3 ]'
assert "a folded panel keeps its ask" 'grep -qxF "[total-has-no-doc] Your call on this finding?" "$DC"'
assert "no tab is marked when every finding folds" '[ -z "$(discussion_tab_texts "$P")" ]'

run_case '.decisions = {"total-has-no-test": {"call": "Skip", "fix": "a", "round": 1}, "caller-uses-removed-helper": {"call": "Discuss", "round": 1}}'
case_files
assert "Skip and Discuss build" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "a Skip call of this round has no panel and no ask" \
  '! panel_titles "$DC" | grep -q "No test covers" && ! grep -qF "[total-has-no-test]" "$DC"'
assert "a skipped finding has no navbar tab" '[ "$(grep -o "class=\"rp-tab\"" "$P" | wc -l)" -eq "$(grep -c "^## " "$DC")" ] && ! grep -q "rp-tab-text[^>]*>Suggestion" "$P"'
assert "the Overview names the skipped finding" \
  'grep -qxF "* Skipped by your call: \`total-has-no-test\`. Ask in the chat to bring one back." "$DC"'
assert "a Discuss call stays open" '! grep -q "<section class=\"am-panel\" data-rp-fold" "$P" && grep -qxF "## Important: New code on main still calls the old helper" "$DC"'

echo "Test: a Discuss call is not the suggested call"
run_case '.decisions = {"caller-uses-removed-helper": {"call": "Discuss", "fix": "b", "round": 1}, "total-has-no-test": {"call": "Discuss", "round": 1}}'
case_files
assert "two Discuss calls build" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "an important finding with a Discuss call suggests Block" \
  'grep -A2 -xF "[caller-uses-removed-helper] Your call on this finding?" "$DC" | grep -qxF "* Block | must change before merge"'
assert "a suggestion finding with a Discuss call suggests Suggest" \
  'grep -A3 -xF "[total-has-no-test] Your call on this finding?" "$DC" | grep -qxF "* Suggest | recommended, the author decides"'
assert "the page suggests Discuss for no finding" '! grep -qxF "* Discuss | talk it over with Claude first" "$DC"'
assert "the earlier-answer line leaves out a Discuss call" '! grep -qF "Your answer in an earlier reply: **Discuss**" "$DC"'
assert "the earlier-answer line still names the picked fix" \
  'grep -qxF "Your answer in an earlier reply: fix **b**. The page suggests it again." "$DC" && grep -A2 -xF "[caller-uses-removed-helper] Which fix?" "$DC" | grep -qxF "* b. Keep a short alias"'

echo "Test: an answer sits in the panel of its finding"
panel_body() { awk -v head="$2" 'index($0, head) == 1 { on = 1; next } /^## / { on = 0 } on' "$1"; }
line_after_head() { awk -v head="$2" 'found { print; exit } index($0, head) == 1 { found = 1 }' "$1"; }
first_line_of() { grep -n -m1 -F -- "$2" <<<"$1" | cut -d: -f1; }
answers_callout_html() { python3 -c 'import re, sys; print("\n".join(re.findall(r"<div class=\"am-callout am-callout--info\" role=\"note\"><div class=\"am-callout-title\">Your questions?</div>.*?</div></div>", open(sys.argv[1]).read(), re.S)))' "$1"; }
run_from() {  # <review dir to copy> <page.json jq filter> ; sets OUT, RC, P and DC
  local dir
  dir="$(mktemp -d "$T/case.XXXXXX")"
  cp -R "$1"/. "$dir/"
  jq "$2" "$1/page.json" > "$dir/page.json"
  set +e; OUT="$(python3 "$BUILD" "$dir" "$REPO" 2>&1)"; RC=$?; set -e
  P="$dir/pr7-review.html"; DC="$dir/pr7-review.md"
}
TEST_PANEL="$(panel_body "$D2" "## Suggestion: No test calls")"
assert "the answers callout comes right after the panel head" \
  '[ "$(line_after_head "$D2" "## Suggestion: No test calls")" = "\`\`\`callout info Your question" ]'
assert "an entry in a panel names no finding and keeps the question" \
  'grep -A4 -xF "You asked in version 1:" <<<"$TEST_PANEL" | grep -qxF "> Why isn'"'"'t one test enough?" && ! grep -qF ", on \`" <<<"$TEST_PANEL"'
assert "the answers come before the proof, and the call comes last" \
  '[ "$(first_line_of "$TEST_PANEL" "\`\`\`callout info")" -lt "$(first_line_of "$TEST_PANEL" "\`app.py:5\`, found by")" ] && [ "$(first_line_of "$TEST_PANEL" "\`app.py:5\`, found by")" -lt "$(first_line_of "$TEST_PANEL" "[total-has-no-test] Your call on this finding?")" ]'
assert "an entry has no bold label" '! grep -qF "**You asked**" "$D2" && ! grep -qF "**Claude:**" "$D2" && [ -n "$(answers_callout_html "$V2/pr7-review.html")" ] && ! grep -q "<strong>" <<<"$(answers_callout_html "$V2/pr7-review.html")"'
assert "with every answer in a panel, no top panel and no tab" '! grep -qxF "## Your questions" "$D2" && ! grep -q "rp-tab-text[^>]*>Your questions<" "$V2/pr7-review.html"'
assert "What changed names the finding with a new answer" 'grep -qxF -- "- New answers to your questions: \`total-has-no-test\`." "$D2"'

run_from "$V2" '.version = 3 | .changes = ["You asked one more question."]
  | .thread += [{"version": 2, "finding": "total-has-no-test", "question": "And the other callers?", "answer": "No other file calls `total`."},
    {"version": 1, "question": "Is the diagram right?", "answer": "Yes. It shows the code at the PR head."}]'
assert "answers of two replies build" '[ "$RC" -eq 0 ]' || echo "$OUT"
TEST_PANEL="$(panel_body "$DC" "## Suggestion: No test calls")"
assert "a later answer takes the place of the earlier one in the panel" \
  '[ "$(line_after_head "$DC" "## Suggestion: No test calls")" = "\`\`\`callout info Your question" ] && grep -qxF "You asked in version 2:" <<<"$TEST_PANEL" && ! grep -qF "You asked in version 1" <<<"$TEST_PANEL"'
assert "an answer to an earlier reply with no finding leaves the page" '! grep -qxF "## Your questions" "$DC" && ! grep -qF "Is the diagram right?" "$DC"'
assert "page.json history keeps every thread entry" '[ "$(jq ".thread | length" "$(dirname "$DC")/history/v3.page.json")" -eq 3 ]'

run_from "$REVIEW" '.version = 2 | .changes = ["You asked about the diagram."]
  | .thread = [{"version": 1, "question": "Is the diagram right?", "answer": "Yes. It shows the code at the PR head."}]'
assert "an answer with no finding builds" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "an answer with no finding stays in the top panel, with one tab" \
  '[ "$(panel_titles "$DC" | cut -d"|" -f1-3)" = "What changed since version 1|Your questions|Overview" ] && grep -A2 -xF "You asked in version 1:" "$DC" | grep -qxF "> Is the diagram right?" && [ "$(grep -o "rp-tab-text[^>]*>Your questions<" "$P" | wc -l | tr -d " ")" = 1 ]'
assert "an answer with no finding gets no What changed line" '! grep -q "New answers to your questions" "$DC"'

run_from "$REVIEW" '.version = 2 | .changes = ["You chose Skip."] | .decisions = {"total-has-no-test": {"call": "Skip", "round": 1}}
  | .thread = [{"version": 1, "finding": "total-has-no-test", "question": "Is one test enough?", "answer": "Yes. Only `app.py` uses `total`."}]'
assert "an answer on a skipped finding builds" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "an answer on a finding skipped in this round goes to the top panel and names it" \
  'grep -qxF "## Your questions" "$DC" && grep -qxF "You asked in version 1, on \`total-has-no-test\`:" "$DC" && ! grep -q "New answers to your questions" "$DC"'

run_from "$REVIEW" '.version = 2 | .changes = ["You chose Block."] | .decisions = {"caller-uses-removed-helper": {"call": "Block", "fix": "b", "round": 1}}
  | .thread = [{"version": 1, "finding": "caller-uses-removed-helper", "question": "Who calls it?", "answer": "Only `caller.py` calls it."}]'
assert "a Block call with a new answer builds" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "a new answer keeps a panel with a Block call of this round open" \
  '! grep -q "<section class=\"am-panel\" data-rp-fold" "$P" && grep -qxF "## Important: New code on main still calls the old helper" "$DC"'
BLOCK_V2="$(dirname "$P")"
run_from "$BLOCK_V2" '.version = 3 | .changes = ["You kept Block."]'
assert "an older answer lets that panel fold" \
  '[ "$RC" -eq 0 ] && [ "$(grep -c "<section class=\"am-panel\" data-rp-fold=\"closed\" id=" "$P")" -eq 1 ] && grep -qxF "## Important: New code on main still calls the old helper {meta=\"Your call: Block, fix b\"}" "$DC"' || echo "$OUT"
assert "an answer that an earlier page showed is not shown again" '! grep -qF "You asked in version 1" "$DC" && ! grep -qF "Who calls it?" "$DC"'
assert "next to a folded finding, only the open finding tab is marked" '[ "$(discussion_tab_texts "$P")" = "Suggestion: No test covers \`total\`" ]'
DISCUSSION_HREF="$(nav_tabs "$P" | grep -F ' data-rp-in-discussion>' | sed 's/.* href="#\([^"]*\)".*/\1/' || true)"
assert "the marked tab links to the open finding panel" \
  'grep -A1 -F "<section class=\"am-panel\" id=\"$DISCUSSION_HREF\">" "$P" | grep -qF "<h2>Suggestion: No test covers \`total\`</h2>"'
assert "the marked tab ends with screen reader text outside the tab text" \
  'nav_tabs "$P" | grep -F " data-rp-in-discussion>" | grep -qE "</span><span class=\"rp-visually-hidden\">in discussion</span></a>$"'

echo "Test: a finding that changed since the last version stays open"
V3="$(mktemp -d "$T/case.XXXXXX")"
cp -R "$REVIEW"/. "$V3/"
jq '.version = 2 | .changes = ["The test finding names `total`."]
  | .findings["total-has-no-test"].title = "No test calls `total`"
  | .decisions = {"total-has-no-test": {"call": "Block", "round": 1}, "caller-uses-removed-helper": {"call": "Suggest", "fix": "a", "round": 1}}' \
  "$REVIEW/page.json" > "$V3/page.json"
set +e; OUT="$(python3 "$BUILD" "$V3" "$REPO" 2>&1)"; RC=$?; set -e
assert "version 2 with a changed finding builds" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "the changed finding stays open, the unchanged one folds" \
  'grep -qxF "## Suggestion: No test calls \`total\`" "$V3/pr7-review.md" && [ "$(grep -c "<section class=\"am-panel\" data-rp-fold=\"closed\"" "$V3/pr7-review.html")" -eq 1 ]'
assert "the changed finding next to a folded one is marked" '[ "$(discussion_tab_texts "$V3/pr7-review.html")" = "Suggestion: No test calls \`total\`" ]'

echo "Test: the review draft is the first panel"
DRAFT_BODY='## Suggestion\n\nRecommended. You decide. If you keep the code, a short reason is enough.\n\n1. **No test covers `total`.** One test keeps the sum right after a change.\n'
run_from "$REVIEW" ".version = 2 | .changes = [\"Every finding has a call, so Claude drafted the review.\"]
  | .review_draft = {\"event\": \"Comment\", \"body\": \"$DRAFT_BODY\"}"
CASE_DIR="$(dirname "$DC")"
assert "a page with a review draft builds" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "the review draft is the first panel, before What changed" \
  '[ "$(grep -o "<h2>[^<]*</h2>" "$P" | head -2 | paste -sd "|" -)" = "<h2>Review draft</h2>|<h2>What changed since version 1</h2>" ]'
assert "the draft panel names the event" 'grep -qxF "Claude posts this review as **Comment** after your OK in the chat. To change it, write a comment on this panel and press Reply, or answer in the chat." "$DC"'
assert "the body sits in one code block" \
  'grep -A1 -xF "\`\`\`md title=\"review-body.md\"" "$DC" | grep -qxF "## Suggestion" && grep -q "10 panels" <<<"$OUT" && ! grep -q "<h2>Suggestion</h2>" "$P"'
assert "review-body.md holds the body byte for byte" 'cmp -s <(jq -j ".review_draft.body" "$CASE_DIR/page.json") "$CASE_DIR/review-body.md"'

run_case '.review_draft = {"event": "Approve", "body": ""}'
case_files
assert "an empty draft body builds" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "an empty draft body shows the no-body line and writes an empty file" \
  'grep -qxF "The review has no body, so it posts with no text." "$DC" && [ -f "$CASE_DIR/review-body.md" ] && [ ! -s "$CASE_DIR/review-body.md" ]'

run_case '.review_draft = {"event": "Hold", "body": 7}'
assert "a draft with the event Hold and a body that is not text is refused" \
  '[ "$RC" -eq 1 ] && grep -qxF "error: review_draft.event: use one of Request changes, Comment, Approve" <<<"$OUT" && grep -qxF "error: review_draft.body: write the review body as text, or an empty text for no body" <<<"$OUT"'
run_case '.review_draft = null'
assert "a review draft of null is refused with an error line, not a crash" \
  '[ "$RC" -eq 1 ] && grep -qxF "error: review_draft: write an object with event and body, or remove the key" <<<"$OUT" && ! grep -q "Traceback" <<<"$OUT"'
# The post hook judges the style of the body, and the user can post it as it is (Step 6), so the builder keeps it.
EM_DASH_BODY="It works today ${EM_DASH_TEXT:-—} don't change it."
run_case ".review_draft = {\"event\": \"Comment\", \"body\": \"$EM_DASH_BODY\"}"
case_files
assert "the builder leaves the style of the draft body to the post hook" \
  '[ "$RC" -eq 0 ] && [ "$(cat "$CASE_DIR/review-body.md")" = "$EM_DASH_BODY" ]' || echo "$OUT"

echo "Test: a reply that asks for another fix changes the options"
# The user asked to rename the call in this PR instead of keeping an alias. The reply loop rewrote fix b and suggests it.
run_from "$REVIEW" '.version = 2 | .changes = ["Fix b now renames the call in `caller.py`, as you asked."]
  | .findings["caller-uses-removed-helper"].fixes[1] = {"id": "b", "label": "Rename the call in `caller.py` in this PR"}
  | .decisions = {"caller-uses-removed-helper": {"call": "Block", "fix": "b", "round": 1}}'
assert "a version with changed fixes builds" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "changed fixes show the new Which fix options" \
  'grep -A3 -xF "[caller-uses-removed-helper] Which fix?" "$DC" | grep -qF "b. Rename the call in \`caller.py\` in this PR" && ! grep -qF "Keep a short alias" "$DC"'
assert "the new fix is the suggested pick" \
  'grep -A2 -xF "[caller-uses-removed-helper] Which fix?" "$DC" | grep -qxF "* b. Rename the call in \`caller.py\` in this PR"'
assert "a finding with changed fixes stays open and is named in What changed" \
  'grep -qxF "## Important: New code on main still calls the old helper" "$DC" && ! grep -q "<section class=\"am-panel\" data-rp-fold" "$P" && grep -qxF -- "- Changed findings: \`caller-uses-removed-helper\`." "$DC"'

echo "Test: round 2 of a re-review"
R2="$T/store/pr-7/round-2"
mkdir -p "$R2"
cp "$REVIEW"/pr.json "$REVIEW"/pr.diff "$REVIEW"/drift.json "$REVIEW"/report.md "$REVIEW"/findings.json "$R2/"
jq '.changes = ["The author pushed 1 commit."] | .followup = [
  {"id": "old-name", "title": "The helper name is vague", "status": "fixed", "text": "The PR now names it `double`.", "refs": ["code app.py:1"]},
  {"id": "old-doc", "title": "The docstring is missing", "status": "open", "text": "`double` still has no docstring.", "refs": ["code app.py:1-2"]}]
  | .decisions = {"total-has-no-test": {"call": "Skip", "round": 1}, "caller-uses-removed-helper": {"call": "Block", "fix": "b", "round": 1}}' \
  "$REVIEW/page.json" > "$R2/page.json"
set +e; OUT="$(python3 "$BUILD" "$R2" "$REPO" 2>&1)"; RC=$?; set -e
D3="$R2/pr7-review.md"
assert "round 2 builds" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "round 2 opens with the follow-up" '[ "$(panel_titles "$D3" | cut -d"|" -f1)" = "What changed since the last review" ]'
assert "follow-up rows carry status badges" 'grep -qxF "| The helper name is vague | ok fixed | The PR now names it \`double\`. |" "$D3" && grep -qF "| no still open |" "$D3"'
assert "title names round 2" 'grep -qxF "title: acme/widget PR 7 review, round 2, version 1" "$D3"'
assert "a call copied from round 1 stays open as a suggestion" \
  '! grep -q "<section class=\"am-panel\" data-rp-fold" "$R2/pr7-review.html" && grep -qxF "Your answer in an earlier reply: **Block**, fix **b**. The page suggests it again." "$D3"'
assert "a Skip copied from round 1 keeps its panel" \
  'grep -A4 -xF "[total-has-no-test] Your call on this finding?" "$D3" | grep -qxF "* Skip | do not mention it" && ! grep -q "Skipped by your call" "$D3"'
assert "round 2 with no folded panel marks no tab" '[ -z "$(discussion_tab_texts "$R2/pr7-review.html")" ]'
R2V2="$T/store-v2/pr-7/round-2"
mkdir -p "$R2V2"
cp -R "$R2"/. "$R2V2/"
jq '.version = 2 | .changes = ["You chose Block."] | .decisions["caller-uses-removed-helper"].round = 2' "$R2/page.json" > "$R2V2/page.json"
set +e; OUT="$(python3 "$BUILD" "$R2V2" "$REPO" 2>&1)"; RC=$?; set -e
assert "round 2 version 2 builds" '[ "$RC" -eq 0 ]' || echo "$OUT"
assert "round 2 marks the finding with a call copied from round 1 next to a folded one" \
  '[ "$(grep -c "<section class=\"am-panel\" data-rp-fold=\"closed\"" "$R2V2/pr7-review.html")" -eq 1 ] && [ "$(discussion_tab_texts "$R2V2/pr7-review.html")" = "Suggestion: No test covers \`total\`" ]'

echo "Test: rejects bad input, all errors of one kind at once"
run_case '.version = 2 | .changes = ["x"]'
assert "version 2 needs version 1 in history" '[ "$RC" -eq 1 ] && grep -q "v1.page.json is missing" <<<"$OUT"'
run_case '.version = 2'
assert "version 2 needs changes" 'grep -q "changes: list what changed" <<<"$OUT"'
run_case '.decisions = {"total-has-no-test": {"call": "Maybe"}, "nope": {}}'
assert "decision call is checked" 'grep -q "decisions.total-has-no-test.call: use one of" <<<"$OUT"'
assert "decision id is checked" 'grep -q "decisions.nope: nope is not a finding" <<<"$OUT"'
run_case '.decisions = {"total-has-no-test": {"call": "Nit", "round": 0}, "caller-uses-removed-helper": {"call": "Block", "round": true}}'
assert "decision round is a whole number, 1 or more" \
  '[ "$RC" -eq 1 ] && grep -q "decisions.total-has-no-test.round: " <<<"$OUT" && grep -q "decisions.caller-uses-removed-helper.round: " <<<"$OUT"'
run_case '.changes = ["x"] | .followup = [{"id": "a", "title": "t", "status": "gone", "text": "x", "refs": []}]'
assert "follow-up status is checked" 'grep -q "followup\[0\].status: use one of fixed, partly, open, moot" <<<"$OUT"'
assert "follow-up needs a ref unless moot" 'grep -q "followup\[0\].refs: show the code" <<<"$OUT"'
run_case '.thread = [{"version": 1, "question": "q", "answer": "It — works"}]'
assert "answers follow the style rules" 'grep -q "thread\[0\].answer: replace the em-dash" <<<"$OUT"'
run_case 'del(.findings["total-has-no-test"])'
assert "missing finding is an error" '[ "$RC" -eq 1 ] && grep -q "finding total-has-no-test is not on the page" <<<"$OUT"'
run_case '.headline = "It — works" | .notes = ["It doesn'"'"'t run."]'
assert "em-dash is an error" 'grep -q "headline: replace the em-dash" <<<"$OUT"'
assert "contraction is an error in the same run" 'grep -qF "write \"doesn'"'"'t\" in full" <<<"$OUT"'
run_case '.headline = "It — works" | .findings["total-has-no-test"].claims[0].refs = ["code nope.py:1-3"]'
assert "style and ref errors come in one run" '[ "$RC" -eq 1 ] && grep -q "headline: replace the em-dash" <<<"$OUT" && grep -q "nope.py is not in the PR head" <<<"$OUT"'
run_case 'del(.findings["total-has-no-test"]) | .headline = "It — works"'
assert "a schema error stops the build before the style check" '[ "$RC" -eq 1 ] && grep -q "is not on the page" <<<"$OUT" && ! grep -q "replace the em-dash" <<<"$OUT"'
run_case '.findings["total-has-no-test"].claims[0].kind = "assume"'
assert "ASSUME must be not checked" 'grep -q "an ASSUME claim has check \"none\"" <<<"$OUT"'
run_case '.findings["total-has-no-test"].claims[0].refs = []'
assert "seen in code needs a ref" 'grep -q "needs a ref that shows the code" <<<"$OUT"'
run_case '.findings["total-has-no-test"].claims[0].refs = ["code caller.py:1-3"]'
assert "code ref missing at the head points to diff" 'grep -qE "caller.py is not in the PR head [0-9a-f]{7}. For removed code, use a diff ref" <<<"$OUT"'
run_case '.findings["total-has-no-test"].claims[0].refs = ["grep -O less old_helper"]'
assert "grep flags are allow-listed" 'grep -q "flag -O is not allowed" <<<"$OUT"'
run_case '.findings["total-has-no-test"].claims[0].refs = ["diff app.py \"no such text\""]'
assert "diff marker must exist" 'grep -q "no hunk of app.py has the text" <<<"$OUT"'
run_case '.findings["total-has-no-test"].claims[0].refs = ["curl https://example.com"]'
assert "unknown ref form is an error" 'grep -q "use one ref form of the review contract" <<<"$OUT"'
run_case '.notes = "one note"'
assert "notes must be a list" '[ "$RC" -eq 1 ] && grep -q "notes must be a list" <<<"$OUT"'
run_case '.' '.[1].id = "total-has-no-test"'
assert "duplicate finding id is an error" 'grep -q "id total-has-no-test is used more than once" <<<"$OUT"'
run_case 'del(.arch)'
assert "a page can have no diagrams" '[ "$RC" -eq 0 ] && grep -q "6 panels" <<<"$OUT" && ! grep -q "before diagram" "$(sed -n "s/^DRAFT_FILE=//p" <<<"$OUT")"'
run_case '.arch = "none"'
assert "arch is an object when it is there" '[ "$RC" -eq 1 ] && grep -q "arch: write an object" <<<"$OUT"'
run_case 'del(.arch.after)'
assert "one diagram alone is an error" '[ "$RC" -eq 1 ] && grep -q "arch.after: write an object" <<<"$OUT"'
run_case '.arch.after.kind = "class"'
assert "both diagrams use one kind" 'grep -q "arch: use the same kind" <<<"$OUT"'
run_case '.arch.before.source = "```flow\nA -> B\n```"'
assert "diagram source has no fence lines" 'grep -q "arch.before.source: write only the diagram body" <<<"$OUT"'
run_case '.arch.before.refs = ["code caller.py:1 @base"]'
assert "@base ref reads the merge base" 'grep -q "caller.py is not in the merge base" <<<"$OUT"'
run_case '.findings["total-has-no-test"].fixes = [range(7) | {id: "f\(.)", label: "Fix"}]'
assert "at most six fixes fit an ask" 'grep -q "write at most 6 fixes" <<<"$OUT"'
run_case '.arch.after.source = "total ->"'
assert "am errors come back as error lines with the draft" 'grep -q "^error: am: ✗" <<<"$OUT" && grep -q "fix page.json, the draft is" <<<"$OUT"'

echo "Test: PR head must be local"
CASE="$(mktemp -d "$T/case.XXXXXX")"
cp "$REVIEW"/*.json "$REVIEW"/pr.diff "$REVIEW"/report.md "$CASE/"
jq '.headRefOid = "1111111111111111111111111111111111111111"' "$REVIEW/pr.json" > "$CASE/pr.json"
set +e; OUT="$(python3 "$BUILD" "$CASE" "$REPO" 2>&1)"; RC=$?; set -e
assert "missing head names the fetch command" '[ "$RC" -eq 1 ] && grep -qF "git fetch origin pull/7/head" <<<"$OUT"'

echo "Test: usage"
set +e; python3 "$BUILD" >/dev/null 2>&1; RC=$?; set -e
assert "no arguments exits 64" '[ "$RC" -eq 64 ]'

echo "Test: the reply loop uses the review draft"
LOOP="$DIR/../references/reply-loop.md"
loop_step() { sed -n "/^## Step $1:/,/^## Step $(($1 + 1)):/p" "$LOOP"; }
assert "Step 3 removes the review draft" 'loop_step 3 | grep -qF -- "- \`review_draft\`: remove it."'
assert "Step 3 says that a Discuss call is not suggested again" 'loop_step 3 | grep -qF "A Discuss call is the exception"'
assert "Step 3 says that the page shows only the answers of this reply" 'loop_step 3 | grep -qF "The next page shows only the entries of this reply"'
assert "Step 5 puts the draft in review_draft and builds the same version again" \
  'loop_step 5 | grep -qF "Put the draft into \`page.json\` as \`review_draft\`" && loop_step 5 | grep -qF "Keep \`version\`, and run the builder of Step 3 again"'
assert "Step 6 fixes the body through review_draft.body" 'loop_step 6 | grep -qF "For \"Fix the body\", change \`review_draft.body\`"'
assert "Step 7 of review-pr names the review draft panel" 'sed -n "/^## Step 7/,\$p" "$DIR/../commands/review-pr.md" | grep -qF "\"Review draft\""'
assert "the page builder agent never writes a review draft" 'grep -qF "Only the reply loop writes \`review_draft\`" "$DIR/../agents/review-page-builder.md"'

finish

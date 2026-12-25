# Changelog

## 3.14.0 — 2026-12-25

- **feat:** with Plannotator on the machine, `/code-reviewer:review-pr` and `/code-reviewer:re-review` open its review window. Each finding is a comment on its line of the PR diff. You keep, edit, or delete each comment, add your own, and press Send Feedback. The answers come back to the session with no paste. `lib/plannotator-review.py` runs the window, and `references/answer-step.md` holds the steps.
- **feat:** a finding on a deleted line sits on the old side of the diff. A finding outside the changed lines is a comment on its file. A finding in a file that the diff does not have is a note on the whole review.
- **feat:** the review page stays as the evidence view. Without Plannotator, after a refusal, or after a closed window, the review ends in the page and the pasted reply, as before.
- **test:** `tests/test_plannotator_review.sh` runs the script against a stand-in and against a record of the real Plannotator 0.29.23.
- **docs:** the README says where you answer a review.

## 3.13.0 — 2026-12-23

- **perf:** the five reviewers start from the command itself, and the orchestrator agent is gone. In our eval on six PRs, three runs each, the review found the same known bugs for 27% less money. On three of those PRs, on a quiet machine, it took 67 s where one run of 3.12.1 took 170 s. This covers the search for findings, not the review page. The numbers are in `eval/review-pr/EVAL.md`.
- **feat:** two scripts do the fixed steps of a review. `lib/prepare-review.py` fetches the PR, the diff, and the drift against the base. `lib/assemble-report.py` checks each quote and line number against the code, sets the verdict, and writes `findings.json` and `report.md`. With `--merge`, `--order`, and `--disagree`, the main session tells it which findings have one root cause, which fix comes first, and which fixes exclude each other. Before, an agent did this from a prompt.
- **feat:** a re-review reads only the files whose PR diff changed since the last round, and carries over the open findings. If a reviewer failed in the last round, or the head is the same, it reads every file again.
- **feat:** `/code-reviewer:review-pr <pr-number> [context]` takes the context as an optional argument, and no longer asks what the PR is about.
- **feat:** the review page has architecture diagrams only when the PR changes the structure.
- **feat:** each round writes `usage.json` with the tokens of each agent.
- **feat:** `/code-reviewer:clean` first adds your final calls to `~/.claude/code-reviewer/calls.jsonl`, then deletes the stored review. If it cannot save the calls, it keeps the review.
- **perf:** the review body hook starts only for `gh` commands. Before, it started Python for every Bash command. A `gh` that is called by a full path other than the Homebrew, `/usr/local/bin`, and `/usr/bin` ones no longer starts it.
- **fix:** a reviewer never runs the code of the PR or of the repository.
- **fix:** the main session waits for the notice of an agent and starts no command to watch it.
- **test:** `eval/review-pr/` counts the known bugs that a review finds in six PRs, with its cost and its time.

## 3.12.1 — 2026-12-22

- **fix:** `/code-reviewer:refresh-policy --since` takes a date only, `YYYY-MM-DD`. Before, the skill also offered a commit SHA, but `lib/mine-pr-signals.sh` puts the value into a GitHub date search.
- **fix:** the `refresh-policy` skill writes the policy dir, the start date, and the base branch into each command as literal values. Before, it used shell variables, which do not last from one Bash call to the next.
- **fix:** the PR comment in the review report follows the style that the review body hook checks: only `## Blocker` and `## Suggestion`, with no text before them. What the PR does well moves to its own "Done well" section, and the page builder reads it there.
- **fix:** `/code-reviewer:review-pr` asks what the PR is about with two or three options drawn from the PR title and body. You can still type your own answer. Before, the step asked for free text only, and `AskUserQuestion` needs at least two options.
- **fix:** the descriptions of the orchestrator and the page builder name `/code-reviewer:re-review` as a caller too.
- **refactor:** the walkthrough and the answers on the review page have no fixed sentence or line limits. The prompts name the reader and the goal instead. The walkthrough still has 3 to 6 stops.
- **refactor:** the MIT license of the ponytail rules moves from the simplicity reviewer prompt to `lib/ponytail.LICENSE`, so a review no longer loads it.
- **docs:** the plugin rules give the paths of a repository that holds one plugin.

## 3.12.0 — 2026-12-22

- **feat:** `/code-reviewer:walkthrough <pr-number>` walks you through a PR in the chat, one stop at a time. It maps the changed files and the files outside the diff that name them, with the new `lib/pr-impact.sh`. Then it picks 3 to 6 stops: goal, entry point, core change, ripple, and proof. Each stop gives a short plain account, an ASCII diagram that adds one part to the diagram of the last stop, the key diff lines, and one check question. It ends with an impact table and changes no file or branch.
- **feat:** when every finding has a final call, the review page shows the GitHub review draft as its first panel, "Review draft". The draft lives in `page.json` as `review_draft`, and the builder writes `review-body.md` from it, so the page and the posted body are the same text.
- **feat:** a review page shows only the answers to the last reply. An answer that an earlier page showed is done, so the next version leaves it out, and a later answer in a panel takes the place of the earlier one. `page.json` and `history/` keep every entry.
- **fix:** after a Discuss call, the next page suggests the call of the severity of the finding: Block for critical and important, Suggest for suggestion. Before, it suggested Discuss again, and the line "Your answer in an earlier reply" named Discuss.
- **test:** `eval/walkthrough-pr/` checks how well the walkthrough teaches. A Haiku learner reads each lesson of PRs 11, 12, and 13 and takes a quiz of 8 questions on the PR. A shell script grades the letters against an answer key.

## 3.11.0 — 2026-12-21

- **feat:** each repository sets its own policy budget. The policy reviewer loads at most 30,000 characters of the policy and drops each file past that budget. A `budget: <characters>` line in the frontmatter of the policy dir's `index.md` now changes the budget for that repository. A cap argument to `lib/load-policy.sh` still wins. A `budget:` value that is not a positive whole number stops the loader with exit 65 and names the value. `refresh-policy` keeps the line when it writes `index.md` again.

## 3.10.1 — 2026-12-20

- **fix:** when a reply on the review page asks for another fix, another ask to the author, or new wording, the next page version changes the finding itself. Its fixes, the options of "Which fix?", its title and points, and the suggested fix follow the answer. Before, the answer only showed in the thread, and the options stayed the old ones. The posted review takes each fix from the fix that you picked in the latest `page.json`.
- **fix:** the review body hook is a soft rule. A `gh pr review` or `gh pr comment` body that breaks the review style still stops the first call, but the reason tells Claude to show you the problems and ask. With your OK, Claude runs the same command with `CODE_REVIEWER_STYLE_OK=1` in front of `gh`, and the hook lets that call pass. Before, the hook denied the post with no way through.

## 3.10.0 — 2026-12-18

- **feat:** on a review page or re-review page that folds at least one decided finding, the navbar marks the tab of each finding that is still open. The letter pill of that tab turns to the warn color with a thin ring, and a screen reader hears "in discussion". A page with no folded finding marks no tab. The mark comes from the build, so Show and Hide do not change it.
- **fix:** on a phone, the review page no longer scrolls sideways. The empty first row of the navbar kept room for the toolbar and grew wider than the screen.

## 3.9.2 — 2026-12-17

- **perf:** a failed build of the review page costs less to fix. The page builder reports the style errors and the ref errors of `page.json` in one run, so a page needs at most two fix rounds before am runs, not three. Schema errors still come first.
- **perf:** the review page builder agent has the Edit tool, and it changes only the parts of `page.json` that the `error:` lines name. Before, each fix wrote the whole `page.json` again.

## 3.9.1 — 2026-12-17

- **fix:** on a new version of the review page, the answer to a question on a finding shows in the panel of that finding. Before, all answers sat in one "Your questions" panel at the top. The answers come first in the panel, in one info box with no bold labels, newest first. Then the proof follows, and the call question stays last. The panel "What changed" names each finding with a new answer. A panel with a new answer stays open, also after a Block, Suggest, or Nit call. An answer with no finding, or on a finding skipped in this round, stays in "Your questions".

## 3.9.0 — 2026-12-17

- **feat:** on the review page, a second click on the option that you picked clears it. The question then counts as not answered: the Answered count drops, a reload keeps it clear, and the reply says `not answered`. A call that an earlier reply already sent stays recorded until you pick another call or Discuss.

## 3.8.0 — 2026-12-17

- **feat:** each new version of the review page folds the findings that you decided in this round. A finding with the call Block, Suggest, or Nit shows only its head with your call, and a Show button opens it. A finding with the call Skip has no panel, and the Overview names it. A finding with Discuss or no call, a finding whose text changed, and a call that a re-review copied from an earlier round stay open. The reply loop writes `round` into each decision that it records.

## 3.7.0 — 2026-12-17

- **feat:** each finding claim is a statement of what the code does and what it costs. It never asks the author to defend a choice, such as "Why did you do X?". The review body hook denies a numbered item whose claim ends with `?` or `？`, and names each such item.
- **feat:** before a finding proposes a new pattern, abstraction, helper, or shared setup, the reviewer greps for an existing one and cites the grep. If one exists, the finding is dropped or names the existing one.
- **feat:** each section of the posted review starts with what it asks of the author. Blocker: "Must change before merge." Suggestion: "Recommended. You decide." Nit: "Optional. No reply or change needed." The page labels the calls Suggest and Nit the same way.
- **feat:** in a re-review, a Suggest or Nit finding that the author declined with a reason is `moot`. The page suggests Skip for a repeat of a Nit or a `moot` finding, so the review does not ask the author again.

## 3.6.0 — 2026-12-16

- **feat:** the review body hook accepts the reply of a PR author to a review. The reply is a `gh pr comment` body that starts with `## Reply to review`. Each numbered item starts with `**Fixed** in <commit>: ` or `**Not fixed**: `, then the evidence or the reason. Other text is free, but another heading or a Claude Code footer stops the post. `gh pr review` bodies keep the `## Blocker`, `## Suggestion`, and `## Nit` rule.

## 3.5.0 — 2026-12-16

- **feat:** the review page has one fixed style: GitHub page colors (Primer), in light and dark mode, from `lib/themes/github.json`. The page carries no other theme, and the toolbar hides the theme picker. The mode picker stays. The Night Shift theme is removed.
- **feat:** each finding has a `Why:` line that answers "It works today, so why change it?". It names the principle that puts the fix there and the cost of keeping the code. The orchestrator writes it as `why` in `findings.json`, the page shows it as "Why it matters", and the posted review gives one why sentence per finding.
- **feat:** the orchestrator reconciles the fixes of different reviewers. Fixes that apply in order merge into one finding. Fixes that exclude each other stay as two findings marked `(reviewers disagree)`. The report has a `Fix conflicts:` line.
- **feat:** the ops reviewer treats a log, a metric, or an alert as a way to see a failure, not to handle it. An abnormal API case answered with 200 is a finding about the HTTP response.

## 3.4.0 — 2026-12-15

- **feat:** a hook checks the body of `gh pr review` and `gh pr comment` before Claude posts it. The body can have only the sections `## Blocker`, `## Suggestion`, and `## Nit`, in that order, each once, with no text before the first section and no Claude Code footer. A body that breaks a rule, or that the hook cannot read, stops the post with the reason. An empty body passes.
- **feat:** the review page offers a new call, Nit, for a finding to post under `## Nit`.
- **docs:** the reply loop drafts the review body in the new style: numbered items, each a bold claim, a short link, and the fix.

## 3.3.0 — 2026-12-15

- **feat:** the review page has a sticky navbar, in the style of a GitHub pull request page. It shows the PR number, title, and branches, and one tab for each panel. The tab of the panel you read gets an accent line. The tabs replace the side outline rail.
- **fix:** text that scrolls up hides under the opaque navbar, and no longer shows in the gap above a sticky finding head.

## 3.2.0 — 2026-12-15

- **feat:** each finding's head on the review page (its key, title, and comment button) stays at the top while you read that finding, and leaves with it.
- **feat:** code blocks and diff blocks color keywords, strings, comments, and numbers. A code ref marks the lines that the PR added in green, through the new `add=` code block setting.
- **refactor:** `lib/am.mjs` is now this plugin's fork of answer-me-with-html v0.6.4. `lib/am.LICENSE` keeps the MIT license, and the README credits the project.

## 3.1.0 — 2026-12-01

- **feat:** the review page always uses the Night Shift theme, bundled in `lib/themes/night-shift.json`. Diff evidence uses the inline view: a changed line shows its removed and added words in one row.
- **feat:** `lib/am.mjs` is answer-me-with-html v0.6.4 (MIT). It embeds the Bangers font, so `lib/am-OFL-Bangers.txt` ships its SIL Open Font License 1.1. The README credits answer-me-with-html.
- **feat:** reviews stay in `~/.claude/code-reviewer/reviews/<owner>/<repo>/pr-<number>/round-<n>/`, not in a temp dir. `lib/review-store.sh` makes and finds the round dirs.
- **feat:** each pasted reply makes a new page version. The first panel shows what changed since the last version, and "Your questions" shows each question of the user with its answer. Earlier answers are suggested again. Each version stays in `history/`. The steps are in `references/reply-loop.md`.
- **feat:** a UserPromptSubmit hook finds the stored review of a pasted reply from the page title, so a reply works after `/compact`.
- **feat:** new `/code-reviewer:re-review <pr>`. The new `followup-checker` agent judges each earlier finding against the new commits and the author replies. At the same time, the full review runs again on the new head. The page opens with "What changed since the last review".
- **feat:** new `/code-reviewer:clean`. It asks GitHub for the state of each stored PR. After your approval, it deletes the reviews of merged PRs. If you choose, it also deletes the reviews of closed PRs.
- **test:** tests for the review store, the clean script, the reply hook, page versions, and the follow-up panel.

## 3.0.0 — 2026-11-11

- **feat:** Breaking: the review page is a local file built with answer-me-with-html. `lib/am.mjs` (v0.5.11, MIT) is bundled with its license in `lib/am.LICENSE`. `/code-reviewer:review-pr` now needs Node.js 20 or newer.
- **feat:** the page reads from top to bottom: an overview, an architecture diagram before the PR and after it, one panel per finding, then the verdict.
- **feat:** the page builder agent draws the before and after diagrams as `class` or `flow` diagrams. The after diagram marks the changed parts. Each diagram lists the refs that it is drawn from, and the builder checks each ref against git.
- **feat:** new ref suffix `@base` reads the merge base, the commit where the PR branch starts.
- **feat:** Breaking: you answer the questions on the page, press Reply, and paste the reply into the chat. The page is no longer published, has no db, and is not deleted.
- **refactor:** `lib/build-review-page.py` writes an am draft from git evidence and renders it. `templates/review-page.html` is removed.
- **test:** the page builder test renders the fixture with the real am CLI.

## 2.1.0 — 2026-10-20

- **feat:** `/code-reviewer:review-pr` publishes an interactive review page after the report. For each finding, you choose a call, a fix, and an optional note. The page saves your choices in its own db.
- **feat:** you tell Claude that you are done. Claude then reads your choices, drafts the GitHub review, and posts it with `gh` after your approval. Then Claude deletes the page once, and Claude Code shows you a delete prompt. If the delete is refused, Claude gives you the page URL and the manual steps.
- **feat:** every run is a new review with a new page and empty choices. The command never reuses an older page or its db.
- **feat:** new `review-page-builder` agent, `lib/build-review-page.py`, and `templates/review-page.html`. The evidence on the page comes from git at the PR head: code lines, diff hunks, and `git grep` output. Nothing is typed by hand.
- **feat:** new `lib/check-base-drift.sh` test-merges the PR head into the latest base. Conflicts become a finding. The correctness reviewer searches the test merge for new base code that still uses an API that the PR removes.
- **feat:** each finding carries `Ref:` evidence refs. The orchestrator writes them to `findings.json` with stable ids, and it also writes `pr.json`, `drift.json`, and `report.md`.
- **feat:** a gh account fallback. If the active account cannot see the repo, each `gh` call gets `GH_TOKEN` for an account that can. The plugin never runs `gh auth switch`.
- **test:** tests for the base drift check and the page builder.

## 2.0.0 — 2026-09-27

- **feat:** Breaking: five owned reviewer agents (correctness, test, security, ops, simplicity) replace the pr-review-toolkit agents and the orchestrator's inline perspectives. The pr-review-toolkit dependency is removed.
- **feat:** Breaking: the repo policy is found only through `CODE_REVIEWER_POLICY_DIR`. The env vars `CODE_REVIEWER_PRINCIPLE_DIR`, `CODE_REVIEWER_CONFIG_FILE`, and `CODE_REVIEWER_CACHE_FILE` are removed. The plugin no longer reads the files in `~/.claude/code-reviewer/`.
- **feat:** Breaking: the skill `refresh-principles` is renamed to `refresh-policy`. It keeps only repo-specific concepts.
- **feat:** the orchestrator passes the diff by file path, and reviewers read code at the PR head SHA.
- **feat:** policy severity is set by rule. The report adds Scrutiny, agent counts, and policy coverage lines.
- **refactor:** "principle" is renamed to "policy" in libs, agents, skill, and tests.
- **chore:** remove the one-time `migrate-to-okf.py` script and its test.

## 1.1.1 - 2026-09-19

- **fix:** rewrite prose across plugin files to clear the simple-english linter. No content or meaning changed, only sentence shape.

## 1.1.0 - 2026-08-09

- **feat:** QA fixture representativeness check. Flags synthetic test inputs asserting on diversity-sensitive behavior.
- **feat:** QA verdict → blast radius gate. Flags structural decisions lacking production-shaped test evidence.
- **feat:** mine-git-signals revert chain detection (misdiagnosis signal)
- **feat:** refresh-principles misdiagnosis sequence mining (Pitfall capture)

## 1.0.0 — 2026-08-07

- **feat:** migrate to OKF v0.2 concept format
- **feat:** reader walks OKF concept bundle, skips deprecated, flags stale
- **feat:** principle-reviewer cites OKF concept paths + trust/stale weighting
- **feat:** deterministic old→OKF bundle migration transform
- **docs:** refresh-principles writes OKF concepts, stamps verified on approval
- **fix:** seed OKF skeleton on bootstrap. Emit concept path in reader header.
- **fix:** compute caused_change from comment outdated-ness
- **fix:** exclude generated/vendored files from churn hotspots
- **fix:** quote YAML-hostile concept titles, capture wrapped What/Why lines
- **test:** OKF concept conformance check replaces evidence-line check

## 0.3.0 — 2026-08-07

- **feat:** add learn-state watermark lib + test helper
- **feat:** add git-signal miner (reverts/hotfixes/churn)
- **feat:** add PR-signal miner with comment→change correlation
- **feat:** add diff-coverage guard (coverage + finding validation)
- **feat:** add refresh-principles producer skill + format reference
- **feat:** wire deterministic coverage guards into orchestrator
- **fix:** handle omitted counts in learn-state write

## 0.2.0 — 2026-06-03

- **feat:** configurable principle-directory roots

## 0.1.0 — 2026-06-01

- **feat:** initial release. Principle-aware PR review plugin.

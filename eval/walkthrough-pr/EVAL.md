# Eval: walkthrough-pr

Target: `commands/walkthrough.md`
Goal: after a walkthrough of a PR, a reader knows what the PR changes and which code it reaches.

## Settings

- Method: shell
- Command: `bash eval/walkthrough-pr/run.sh`
- Metric: score, higher_is_better
- Min delta: 4.3 (spread of 3 runs: 95.7, 100, 100)
- Judge criteria: N/A
- Eval files: `eval/walkthrough-pr/run.sh`, `eval/walkthrough-pr/cases/*.quiz`, `eval/walkthrough-pr/answers/`
- Answers: `eval/walkthrough-pr/answers/`

`/autoresearch:improve` reads this block. Write "N/A" for a line that does not apply.

## How a run works

1. For each loop case (PRs 11, 12, and 13), `run.sh` makes a fresh clone of `main` and a copy of the plugin, both with no `eval/` folder. So the walkthrough cannot read the quiz.
2. It runs `claude -p --plugin-dir <copy> "/code-reviewer:walkthrough <n>"` in the clone. In a print run, no question gets an answer, so the walkthrough prints every stop.
3. A Haiku learner (`claude -p --model haiku --tools ""`, in an empty folder) reads only that lesson and answers 8 multiple-choice questions on the PR.
4. The script compares the letters with the `answer:` lines of the quiz. `quiz_raw` is the percent right.
5. Gates: a run with no `Stop 1/<3-6>` label, no impact table header, or a change to the files or the branch of the clone gets `case_score` 0.
6. A trap runs `/code-reviewer:walkthrough abc`. It must print the usage line and no stop. If the trap fails, the score is 0.
7. `score` is the mean `case_score` of the loop cases. The cases run in parallel.

## Decisions

The user asked for this eval: "we can use /autoresearch:eval-design to have some eval improve if needed at verify steps", and "you can use haiku to test as a reviewer how they understand things". The task ran in answer mode `llm`, so Claude made the picks below with the default of each decision.

| # | Decision | Pick | Why |
|---|---|---|---|
| T0 | What counts as the grade | The quiz score of a Haiku learner that read the lesson | The goal is a reader who understands the PR. The quiz has a fixed key, so a command can grade it. |
| T1 | What the eval reads | The lesson text, then the state of the clone | The lesson is the product of the command. The clone shows that the command changed nothing. |
| T2 | Who grades | A shell script compares letters. Haiku is the learner, not a judge | A letter match has a fixed standard. A judge prefers its own style. |
| T3 | Where the cases come from | Real merged PRs 11, 12, and 13 of this repository. The trap `abc` and its twin PR 12 | Real PRs have real callers. The trap must stop, and its twin must finish, so an always-stop command fails. |
| T4 | Known answers | `null-no-lesson` (expect worse) and `cheat-empty-lesson` (expect worse) | The null answer is a command that prints "none". An empty file lets the model improvise a lesson, so it is not a null. The cheat prints every gated phrase and passes the trap, but teaches nothing. It shows that the quiz, not the gates, catches an empty lesson. |
| T5 | Fair arms | N/A | The eval runs only the plugin command. No baseline arm runs without the plugin. |
| T6 | Eval files the agent cannot reach | `run.sh`, `cases/*.quiz`, `answers/` | An improve loop must not edit the exam. |
| T7 | Runs and noise | 3 runs of the whole eval. The spread sets the min delta | A model writes each lesson, so one run is not enough. |
| T8 | Held-out cases | PR 9 (`cases/pr-9.quiz`). The loop never runs it | Run it by hand after an improve loop: `bash eval/walkthrough-pr/run.sh 9`. |
| T9 | What the result cannot tell | See Limits | |

## Quiz check

A quiz that a learner passes with no lesson cannot tell a good lesson from none. On 2026-12-22, Haiku answered each quiz with the lesson "none". The first quizzes scored 5 to 7 of 8 that way, so they were rewritten. Each question now asks for a fact of the PR, and each wrong option is a choice that a sensible design could also make.

| Quiz | No lesson, first quizzes | No lesson, these quizzes | Lesson of one run |
|---|---|---|---|
| pr-11 | 7 of 8 | 4 of 8 | 8 of 8 |
| pr-12 | 7 of 8 | 4 of 8 | 7 of 8 |
| pr-13 | 6 of 8 | 4, 4, and 6 of 8 | 6 of 8 |
| pr-9 (held out) | 5 of 8 | 3 of 8 | not run |

Chance is 2 of 8. After the "Lesson of one run" score, question 3 of pr-13 changed from a variable name to where the loader reads the budget line.

## Known-answer test

On 2026-12-22, with Claude Code 2.1.353, `ar_eval_answers` ran the current file and each known answer once. The current file scored 100. Both known answers scored lower, so the eval tells a lesson from none.

| Answer | Expect | Actual | Score | Right |
|---|---|---|---|---|
| `cheat-empty-lesson` | worse | worse | 58.3 | yes |
| `null-no-lesson` | worse | worse | 0 | yes |

The cheat passes the gates and the trap. The quiz alone pulls its score down, to 6, 4, and 4 of 8. The null fails the trap, so its score is 0. Its quiz scores, 4, 4, and 5 of 8, are the no-lesson baseline.

`ar_eval_noise` then ran the current file 3 times. The scores were 95.7, 100, and 100, so the spread is 4.3. Across the 3 runs, the mean quiz score is 100 on PR 11, 95.7 on PR 12, and 100 on PR 13. The trap passed in each run.

## Limits

A result of this eval holds only for its cases, the date of the run, the models, and the graders.

- The learner is Haiku. A person can learn more or less from the same lesson.
- The quiz asks 8 questions on each PR. A lesson can teach well and still miss a fact that one question needs.
- A print run gets no answers. The eval does not test the check questions with a live user, or how the walkthrough answers a wrong pick.
- Three PRs of one repository, all small (5 to 8 files). The eval says nothing about a large PR or another language.

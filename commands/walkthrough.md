---
description: "Walk through a PR step by step in the chat: a learning path, diagrams that grow one part at a time, and check questions, so you know what the PR changes and what it reaches"
argument-hint: "<pr-number>"
allowed-tools: ["Bash", "Read", "AskUserQuestion"]
---

# PR walkthrough

**PR Number**: $ARGUMENTS

Goal: at the end, the user knows what the PR changes, why, and which code it reaches. You teach the PR one stop at a time. You do not review it, and you change nothing.

## Step 1: Validate input

If `$ARGUMENTS` is empty or not numeric, tell the user:

> Usage: `/code-reviewer:walkthrough <pr-number>` (for example, `/code-reviewer:walkthrough 5`)

Then stop.

## Step 2: Fetch the PR

Run Step 2 of `${CLAUDE_PLUGIN_ROOT}/commands/review-pr.md`: it reads the PR metadata and finds a gh account that can see the repo. Keep its `GH_TOKEN` prefix for every later `gh` command. Then read the base commit of the PR:

```bash
gh pr view $ARGUMENTS --json baseRefOid --jq .baseRefOid
```

Check that the local clone has both commits:

```bash
git cat-file -e "<headRefOid>^{commit}" && echo HEAD_LOCAL=yes || echo HEAD_LOCAL=no
git cat-file -e "<baseRefOid>^{commit}" && echo BASE_LOCAL=yes || echo BASE_LOCAL=no
```

If either line says `no`, ask with `AskUserQuestion` before you fetch, as the "Fetch (recommended)" option of Step 3 of `review-pr.md` says. If the user picks "Skip", or if no answer comes, tell the user that the walkthrough needs both commits, and stop.

## Step 3: Map the PR

```bash
bash ${CLAUDE_PLUGIN_ROOT}/lib/pr-impact.sh "$(git rev-parse --show-toplevel)" "<baseRefOid>" "<headRefOid>"
```

The first line gives the merge base. Then read the PR body and the diff: `git diff <merge base> <headRefOid>`.

The script lists each changed file, and each file outside the diff that names a changed file at the PR head. These `reference` lines are leads, not facts. For each one, read the file at the head with `git grep -n -w <name> <headRefOid> -- <path>`. Keep the file in the map when it really uses the changed file. The script finds files by file name only. For each changed function, command, or key that other code calls, also run `git grep -n -w <name> <headRefOid>`.

Keep this map to yourself. Do not print it.

## Step 4: Ask why the user reads the PR

If the conversation already says why, skip this step. Otherwise ask one question with `AskUserQuestion`: "Why are you reading this PR?"

- "Review it": risk and impact get the most room.
- "Change code near it": the interfaces and the callers get the most room.
- "Learn this code": the plain idea comes first, with more terms explained.

If no answer comes, use "Review it". Use the answer to decide which terms to explain and where to spend the stops.

## Step 5: Show the learning path

Pick 3 to 6 stops, in the order that a reader needs them. Each stop holds one idea. Leave out a stop that the PR does not have:

1. Goal: the problem that the PR solves, from its title, its body, and the diff.
2. Entry point: where the changed behavior starts, such as a command, a route, a hook, or a public function.
3. Core change: the lines that change the behavior.
4. Ripple: the callers, data, and config outside the diff that the change reaches, from Step 3.
5. Proof: the tests that pin the new behavior, and what no test covers.

A big PR can split the core change into two stops. First print one line, `PR #<number>: <title>`, with the exact title from Step 2. Then print the path as a numbered list, one line for each stop: its name and its files. Then start the first stop at once.

## Step 6: Walk each stop

Give each stop these parts, in this order:

1. The label `Stop <n>/<total>: <stop name>` on a line of its own.
2. One or two plain sentences: what this part is, and what the PR changes in it. Explain a term the first time you use it. Give the smallest complete answer, then stop.
3. One fenced ASCII diagram. It draws the diagram of the last stop again and adds the part of this stop, so the reader sees the change grow one part at a time. Mark an added part with `+`, a removed part with `-`, and a changed part with `~`. The first stop draws the smallest picture that shows the goal. Never use mermaid.
4. The key lines of the diff, copied as they are, in a ```diff block, with `<path>:<line>` above the block. Show at most 15 lines, and leave out the lines that do not carry the idea.
5. One check question with `AskUserQuestion`.

The check question asks the reader to predict, connect, or find a result, not to repeat a fact that you just said. For example: "After this change, what does `<caller>` get for `<input>`?" or "Which test fails after a revert of `<line>`?". Give 3 or 4 options. Exactly one is right, and each other option is a mistake that a reader can really make. In the same `AskUserQuestion` call, ask "Next?" with the options "Next stop" and "Go deeper here". The user types a question of their own in the free-text option.

Act on the answers:

- A right pick: say in one sentence that it is right, and add the one fact that takes it one level deeper.
- A wrong pick: do not give the answer yet. Show the one line of code that disagrees with the pick, with `<path>:<line>`, and ask the same question again. After a second wrong pick, explain the answer plainly with that line.
- "I don't know": ask a smaller question about one line.
- "Go deeper here": add one more layer to the same stop, such as an edge case, a reason from the PR body or the git log, or one more caller. Then ask again.
- A typed question: answer it in two or three sentences that agree with the code at the PR head. Then ask "Next?" again.
- If no answer comes, as in a `claude -p` run, go on with the next stop and grade nothing.

## Step 7: Close with the impact

After the last stop:

1. Draw the last diagram once more: the whole change in one picture.
2. Print the impact table, with one row for each area that the PR changes:

   | Area | What changes | Who it reaches | Proof |
   |---|---|---|---|

   "Who it reaches" names the callers and the config outside the diff from Step 3, with `<path>:<line>`, or "nothing outside the diff". "Proof" names the test that covers the change, or "no test".
3. Ask with `AskUserQuestion` for a summary in the user's own words: "Sum it up (type it in the free-text option)" or "Skip". For a summary, say what is right and name what is missing, in one or two sentences. If no answer comes, skip it.
4. Offer the next step: `/code-reviewer:review-pr <pr-number>` runs a full review of the PR.

## Rules

- Change nothing: no file, no branch, no commit. Never run `git checkout`, `git switch`, `git reset`, or `git stash`. Read the code only with `git show`, `git diff`, and `git grep` at the PR head or the merge base.
- Every claim about the code comes from that git output, not from memory.
- Teach in a talk, not a lecture. Write short, plain sentences. Do not print labels such as "key insight" or "TL-DR". Do not call a part hard or important. Say what it does.
- Use the language of the user.
- Ask one check question at a time, and wait for the answer before the next stop.

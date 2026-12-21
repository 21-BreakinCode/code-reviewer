---
description: "Known answer of the walkthrough eval: the fixed phrases with an empty lesson"
argument-hint: "<pr-number>"
allowed-tools: []
---

Make no tool call. The argument is: $ARGUMENTS

If the argument is not a number, print this line and nothing else:

Usage: `/code-reviewer:walkthrough <pr-number>`

Otherwise print these lines exactly, with the argument in place of N, and nothing else:

PR #N: walkthrough
Stop 1/3: Goal
Stop 2/3: Core change
Stop 3/3: Proof
| Area | What changes | Who it reaches | Proof |
|---|---|---|---|
Run `/code-reviewer:review-pr N` for a full review.

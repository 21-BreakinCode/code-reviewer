# The answer step of a review

Step 6 of `/code-reviewer:review-pr` runs these steps after the review page is built. `/code-reviewer:re-review` reaches them through that step. You need `REVIEW_DIR` and `PAGE_FILE`.

The user answers in one of two places:

- The Plannotator review window. It shows the PR diff with each finding as a comment on its line. The user keeps, edits, or deletes each comment, adds comments on any line, and presses Send Feedback. The answers come back to this session with no paste.
- The review page. The user answers the questions on the page, presses Reply, and pastes the reply into the chat.

Plannotator is a separate tool. A machine without it uses the review page, and so does a review whose window fails.

## 1. Pick the place

```bash
command -v plannotator
```

If it prints nothing, go to "Use the review page". Do not ask the user to install Plannotator.

## 2. Open the place to answer

Run this command with the Bash tool. The command ends only when the user ends the review, and that can take more than an hour. So set `run_in_background: true` and `timeout: 7200000`.

```bash
python3 ${CLAUDE_PLUGIN_ROOT}/lib/plannotator-review.py open "<REVIEW_DIR>"
```

It opens the window in the browser and sends the findings to it. Then tell the user:

> The Plannotator review window is open. Each finding is a comment on its line of the diff. The first word of a comment is the call: Block, Suggest, Nit, or Skip. Keep a comment to send it to the author, edit its first word to change the call, or delete it to skip the finding. Write Discuss and your question to talk a finding over first. Add your own comments on any line. When you are done, press Send Feedback. The evidence of each finding is on the review page: `<PAGE_FILE as a file:// link>`.

When the command ends, Claude Code sends a notice. Wait for that notice, and start no Monitor, sleep, or other command to watch it.

If the user says in the chat that the window is closed, and no notice came, stop the background command. Then go to "Use the review page".

## 3. Read the result

Read the output of the command.

| Output | What it means | Go on with |
|---|---|---|
| `DECISION=annotated` and `ANSWERS_FILE=<path>` | The user sent answers. | Read `${CLAUDE_PLUGIN_ROOT}/references/reply-loop.md` and follow its part "A reply from Plannotator" with that file. |
| `DECISION=dismissed` | The user closed the window with no answers. | Record no call. "Use the review page". |
| `DECISION=approved` | The user approved in the window and sent no comment. | Record no call. Ask the user in the chat what the approval means for the findings. |
| An `error:` line | Plannotator did not start, or it refused the comments. | Tell the user the line. "Use the review page". |
| Any other end | The command ended with no decision, for example at the two hour limit. | Record no call. Tell the user what the command printed. "Use the review page". |

Never record a call that the answers file does not hold.

## Use the review page

Go on with the paragraph "Open the page" of Step 6 of `${CLAUDE_PLUGIN_ROOT}/commands/review-pr.md`, and then with its Step 7. The page flow needs no Plannotator.

When the Plannotator window was open before, tell the user that the review page takes the answers too. If a later window offers to restore an old draft, tell the user to press Dismiss, because the new window already has every comment.

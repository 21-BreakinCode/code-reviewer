#!/usr/bin/env python3
"""PreToolUse hook on Bash. Before Claude posts a PR review or a PR comment
with `gh pr review` or `gh pr comment`, check the body against the review
style: only the sections ## Blocker, ## Suggestion, ## Nit, in that order, each
at most once, no text before the first section, no numbered item whose claim is
a question, and no Claude Code footer.
A `gh pr comment` body that starts with ## Reply to review is an author's reply
to a review instead: each numbered item says Fixed with a commit, or Not fixed.
An empty body passes. A body that breaks a rule, or that the hook cannot read,
denies the call with the reason. The rule is soft: the reason tells Claude to ask
the user, and a call with CODE_REVIEWER_STYLE_OK=1 before gh passes unchecked,
because the user approved that post. Any other command prints nothing.
"""

import json
import os
import re
import sys
from pathlib import Path

SECTIONS = ('## Blocker', '## Suggestion', '## Nit')
REPLY_HEADING = '## Reply to review'
POST_SUBCOMMANDS = ('review', 'comment')
BODY_TEXT_FLAGS = ('--body', '-b')
BODY_FILE_FLAGS = ('--body-file', '-F')
CONTROL_OPERATORS = ('&&', '||', ';', '|', '&', '\n')
HEREDOC_SUBSTITUTION = re.compile(
    r"\$\(\s*cat\s*<<-?\s*(['\"]?)(\w+)\1[ \t]*\n(.*?)\n[ \t]*\2[ \t]*\n\s*\)", re.DOTALL)
HEREDOC_PLACEHOLDER = '__REVIEW_BODY_HEREDOC_{}__'
HEADING = re.compile(r'^ {0,3}#{1,6}(\s|$)')
FENCE = re.compile(r'^ {0,3}(```|~~~)')
NUMBERED_ITEM = re.compile(r'^ {0,2}(\d+)[.)]\s')
BOLD_CLAIM = re.compile(r'\*\*(.+?)\*\*')
QUESTION_MARKS = ('?', '？')
REPLY_STATUS = re.compile(r'\*\*(Fixed\*\* in [`\[]?[0-9a-f]{7,40}\b.*?|Not fixed\*\*): +\S')
FOOTERS = (
    (re.compile(r'Generated with \[Claude Code\]', re.IGNORECASE), 'a "Generated with [Claude Code]" footer'),
    (re.compile(r'^\s*Co-Authored-By:', re.IGNORECASE | re.MULTILINE), 'a "Co-Authored-By:" footer'),
)
STYLE_RULE = ('Use only the sections ## Blocker, ## Suggestion, ## Nit, in that order, each at most once. '
              'Start the body with a section, use no other heading, and add no Claude Code footer. '
              'Write each item claim as a statement of what the code does and the fix, not as a question to the author.')
REPLY_RULE = ('To answer a review of your own PR, use gh pr comment with a body that starts with "## Reply to review". '
              'Then write one numbered item per review point: "1. **Fixed** in <commit>: <point and evidence>" or '
              '"1. **Not fixed**: <point and reason>". Other text and "-" lists are free, but use no other heading, '
              'no other numbered list, and no Claude Code footer.')
READ_RULE = 'Write the body to a file and pass its literal path with --body-file, or pass literal text with --body.'
USER_APPROVAL_MARKER = 'CODE_REVIEWER_STYLE_OK=1'
ASK_RULE = ('This rule is soft. Show the user these problems and ask with AskUserQuestion: fix the body first, or post it as it is. '
            f'Only after the user approves the post as it is, run the same command again with {USER_APPROVAL_MARKER} in front of gh.')


class Unreadable(Exception):
    pass


def take_heredocs(command):
    """Replace each "$(cat <<'EOF' ... EOF)" with a placeholder, because its body
    can hold quotes that end the outer string early. Returns the new command and
    a list of (body, has_expansion)."""
    heredocs = []

    def keep(match):
        delimiter_quoted = bool(match.group(1))
        body = match.group(3)
        heredocs.append((body, not delimiter_quoted and bool(re.search(r'[$`]', body))))
        return HEREDOC_PLACEHOLDER.format(len(heredocs) - 1)

    return HEREDOC_SUBSTITUTION.sub(keep, command), heredocs


def split_words(command):
    """Split a shell command into words and control operators, as bash quotes them.
    A word is (text, has_expansion): has_expansion marks a $ or a backtick outside
    single quotes. An operator is (operator, None). Raises ValueError on an open quote."""
    items, text, has_expansion, in_word = [], '', False, False
    index, length = 0, len(command)
    while index < length:
        char = command[index]
        if char in ' \t\n&|;':
            if in_word:
                items.append((text, has_expansion))
                text, has_expansion, in_word = '', False, False
            if char in ' \t':
                index += 1
                continue
            operator = command[index:index + 2] if command[index:index + 2] in ('&&', '||') else char
            items.append((operator, None))
            index += len(operator)
            continue
        in_word = True
        if char == "'":
            end = command.find("'", index + 1)
            if end < 0:
                raise ValueError('open single quote')
            text += command[index + 1:end]
            index = end + 1
        elif char == '"':
            index += 1
            while index < length and command[index] != '"':
                if command[index] == '\\' and index + 1 < length and command[index + 1] in '"\\$`\n':
                    text += command[index + 1]
                    index += 2
                    continue
                has_expansion = has_expansion or command[index] in '$`'
                text += command[index]
                index += 1
            if index >= length:
                raise ValueError('open double quote')
            index += 1
        elif char == '\\' and index + 1 < length:
            text += command[index + 1]
            index += 2
        else:
            has_expansion = has_expansion or char in '$`'
            text += char
            index += 1
    if in_word:
        items.append((text, has_expansion))
    return items


def post_calls(items):
    """Yield (subcommand, args, user_approved) for each gh pr review or gh pr comment call.
    Words before gh, such as GH_TOKEN=..., are not args. user_approved is True when they hold the approval marker."""
    segment = []
    for item in [*items, ('\n', None)]:
        if item[1] is not None or item[0] not in CONTROL_OPERATORS:
            segment.append(item)
            continue
        words = [text for text, _ in segment]
        for start, word in enumerate(words[:-2]):
            if Path(word).name == 'gh' and words[start + 1] == 'pr' and words[start + 2] in POST_SUBCOMMANDS:
                yield words[start + 2], segment[start + 3:], USER_APPROVAL_MARKER in words[:start]
                break
        segment = []


def body_flag(args):
    """Return (kind, text, has_expansion) of the last body flag, or None."""
    found = None
    for position, (word, has_expansion) in enumerate(args):
        if word.startswith('--'):
            name, equals, inline_value = word.partition('=')
        elif word[:2] in BODY_TEXT_FLAGS + BODY_FILE_FLAGS and len(word) > 2:
            name, equals, inline_value = word[:2], '=', word[2:]  # attached short form: -bText, -Ffile
        else:
            name, equals, inline_value = word, '', ''
        if name not in BODY_TEXT_FLAGS + BODY_FILE_FLAGS:
            continue
        if equals:
            value = (inline_value, has_expansion)
        elif position + 1 < len(args):
            value = args[position + 1]
        else:
            continue
        found = ('text' if name in BODY_TEXT_FLAGS else 'file', *value)
    return found


def read_body(flag, heredocs, cwd):
    if flag is None:
        return ''
    kind, text, has_expansion = flag
    if has_expansion:
        raise Unreadable(f'the body {"text" if kind == "text" else "file path"} uses a shell expansion')
    for number, (heredoc_body, heredoc_expands) in enumerate(heredocs):
        placeholder = HEREDOC_PLACEHOLDER.format(number)
        if placeholder in text:
            if heredoc_expands:
                raise Unreadable("the heredoc delimiter is not quoted and the body holds $ or a backtick. Quote it: <<'EOF'")
            text = text.replace(placeholder, heredoc_body)
    if kind == 'text':
        return text
    if text == '-':
        raise Unreadable('the body comes from standard input')
    path = Path(os.path.expanduser(text))
    path = path if path.is_absolute() else Path(cwd) / path
    try:
        return path.read_text(encoding='utf-8')
    except (OSError, UnicodeDecodeError) as error:
        raise Unreadable(f'cannot read the body file {text}: {getattr(error, "strerror", None) or error}') from error


def footer_problems(body):
    return [f'the body has {name}' for pattern, name in FOOTERS if pattern.search(body)]


def reply_problems(body):
    problems, item_count, in_fence = [], 0, False
    for line in body.strip().splitlines()[1:]:
        if FENCE.match(line):
            in_fence = not in_fence
        elif in_fence:
            continue
        elif HEADING.match(line):
            problems.append(f'the heading "{line.strip()}" is not allowed in a reply')
        elif item := NUMBERED_ITEM.match(line):
            item_count += 1
            if not REPLY_STATUS.match(line[item.end():].lstrip()):
                problems.append(f'item {item.group(1)} does not start with "**Fixed** in <commit>: ..." or "**Not fixed**: ..."')
    if not item_count:
        problems.append('the reply has no numbered item')
    return problems + footer_problems(body)


def style_problems(body):
    if not body.strip():
        return []
    problems, seen_sections, text_before, in_fence = [], [], False, False
    for line in body.splitlines():
        if FENCE.match(line):
            in_fence = not in_fence
        elif not in_fence and HEADING.match(line):
            heading = line.strip()
            if heading not in SECTIONS:
                problems.append(f'the heading "{heading}" is not allowed')
            elif SECTIONS.index(heading) in seen_sections:
                problems.append(f'"{heading}" appears more than once')
            elif seen_sections and SECTIONS.index(heading) < max(seen_sections):
                problems.append(f'"{heading}" is out of order')
            if heading in SECTIONS:
                seen_sections.append(SECTIONS.index(heading))
            continue
        elif not in_fence and seen_sections and (item := NUMBERED_ITEM.match(line)):
            item_text = line[item.end():].strip()
            bold_claim = BOLD_CLAIM.match(item_text)
            claim = bold_claim.group(1) if bold_claim else item_text  # no bold start: the whole first line
            if claim.rstrip().endswith(QUESTION_MARKS):
                section = SECTIONS[seen_sections[-1]]
                problems.append(f'item {item.group(1)} under "{section}" is a question')
        text_before = text_before or (bool(line.strip()) and not seen_sections)
    if text_before:
        problems.insert(0, 'there is text before the first section')
    return problems + footer_problems(body)


def deny_reasons(command, cwd):
    command, heredocs = take_heredocs(command)
    reasons = []
    for subcommand, args, user_approved in post_calls(split_words(command)):
        if user_approved:
            continue
        try:
            body = read_body(body_flag(args), heredocs, cwd)
        except Unreadable as error:
            reasons.append(f'code-reviewer: the hook cannot read the body of this gh pr {subcommand} call: {error}. {READ_RULE} {ASK_RULE}')
            continue
        is_reply = subcommand == 'comment' and body.strip().split('\n')[0].strip() == REPLY_HEADING
        problems = reply_problems(body) if is_reply else style_problems(body)
        if problems:
            style, rule = ('reply', REPLY_RULE) if is_reply else ('review', f'{STYLE_RULE} {REPLY_RULE}')
            reasons.append(f'code-reviewer: the gh pr {subcommand} body breaks the {style} style: {"; ".join(problems)}. {rule} {ASK_RULE}')
    return reasons


def main():
    try:
        event = json.load(sys.stdin)
        command = event.get('tool_input', {}).get('command', '')
    except (json.JSONDecodeError, AttributeError):
        return 0
    if event.get('tool_name') != 'Bash' or not isinstance(command, str) or 'gh' not in command:
        return 0
    try:
        reasons = deny_reasons(command, event.get('cwd') or os.getcwd())
    except ValueError:
        return 0  # an open quote fails in bash too, so gh never runs
    if reasons:
        print(json.dumps({'hookSpecificOutput': {
            'hookEventName': 'PreToolUse',
            'permissionDecision': 'deny',
            'permissionDecisionReason': '\n'.join(reasons),
        }}))
    return 0


if __name__ == '__main__':
    sys.exit(main())

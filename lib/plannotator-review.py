#!/usr/bin/env python3
"""Show the findings of a review round in the Plannotator review window.

usage: plannotator-review.py comments <review-dir> [--only <finding id>...]
       plannotator-review.py open <review-dir> [--only <finding id>...]

comments prints the comments that open sends, as JSON.
open starts `plannotator review` on <review-dir>/pr.diff, sends each finding as a
comment on its diff line, waits until the user ends the review, and prints
DECISION=<decision>. For the decision "annotated" it writes
<review-dir>/replies/plannotator-<n>.json and prints ANSWERS_FILE=<path>.

Exit 1: bad input. Exit 2: Plannotator did not start. Exit 3: Plannotator
refused the comments. Each prints one "error: ..." line.
"""

import importlib.util
import json
import os
import re
import select
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

LIB_DIR = Path(__file__).resolve().parent
sys.dont_write_bytecode = True  # the plugin folder stays clean
_spec = importlib.util.spec_from_file_location('review_page', LIB_DIR / 'build-review-page.py')
review_page = importlib.util.module_from_spec(_spec)
sys.modules['review_page'] = review_page
_spec.loader.exec_module(review_page)

SOURCE = 'code-reviewer'
REVIEW_TAG = '[review]'
CALL_WORDS = review_page.CALL_LABELS
READY_LINE = re.compile(r'session ready: (http://\S+)')
HUNK_HEADER = re.compile(r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@')
FIRST_WORD = re.compile(r'^\W*(\w+)')
CLOSING_TEXT_GAP = '\n\n\n\n'
EXIT_BAD_INPUT, EXIT_NOT_STARTED, EXIT_REFUSED = 1, 2, 3
# Plannotator 0.29 shows a line comment in the diff only when the comment arrives after the page loaded.
# A comment that is there before the page loads shows only in the comments panel. So the script waits.
PAGE_LOAD_WAIT_SECONDS = float(os.environ.get('CODE_REVIEWER_PLANNOTATOR_WAIT', '4'))
# While the window is open, the script reads the comments back at this interval. The last read says which
# comments the user kept, with their last text.
READ_BACK_SECONDS = 0.5
HOW_TO_ANSWER = '\n'.join([
    'How to answer:',
    '- Keep a comment to send it to the author. Its first word is the call: Block, Suggest, Nit, or Skip.',
    '- Edit the first word to change the call. Write Discuss and your question to talk it over first.',
    '- Delete a comment to skip the finding.',
    '- Add your own comments on any line.',
    '- Press Send Feedback when you are done.',
    '- The comments panel at the top right lists every comment.',
])


class ReviewError(Exception):
    def __init__(self, message, exit_code=EXIT_BAD_INPUT):
        super().__init__(message)
        self.exit_code = exit_code


def read_json(path):
    try:
        return json.loads(path.read_text())
    except FileNotFoundError:
        raise ReviewError(f'{path} is missing. The window needs the page data of the round.')
    except json.JSONDecodeError as problem:
        raise ReviewError(f'{path} is not JSON: {problem}')


def load_round(review_dir):
    report = review_dir / 'report.md'
    verdict = re.search(r'^## Verdict: (\w+)', report.read_text(), re.MULTILINE) if report.is_file() else None
    diff_file = review_dir / 'pr.diff'
    if not diff_file.is_file():
        raise ReviewError(f'{diff_file} is missing.')
    round_number = re.fullmatch(r'round-(\d+)', review_dir.name)
    return {
        'dir': review_dir,
        'pr': read_json(review_dir / 'pr.json'),
        'findings': read_json(review_dir / 'findings.json'),
        'page': read_json(review_dir / 'page.json'),
        'diff_lines': diff_file.read_text().splitlines(),
        'verdict': verdict.group(1) if verdict else 'unknown',
        'round': int(round_number.group(1)) if round_number else 1,
    }


def diff_path(header_line):
    path = header_line[4:].strip()
    return None if path == '/dev/null' else path[2:] if path[:2] in ('a/', 'b/') else path


def index_diff(diff_lines):
    """Return {path: {'new': {line numbers}, 'removed': [(old line number, text)]}} for each file of the diff."""
    files, current, old_path = {}, None, None
    old_number = new_number = old_left = new_left = 0
    for line in diff_lines:
        in_hunk = old_left > 0 or new_left > 0
        if in_hunk and current is not None and line[:1] in ('-', '+', ' '):
            if line[0] != '+':
                if line[0] == '-':
                    current['removed'].append((old_number, line[1:]))
                old_number, old_left = old_number + 1, old_left - 1
            if line[0] != '-':
                current['new'].add(new_number)
                new_number, new_left = new_number + 1, new_left - 1
        elif in_hunk:
            continue  # "\ No newline at end of file"
        elif line.startswith('--- '):
            old_path = diff_path(line)
        elif line.startswith('+++ '):
            path = diff_path(line) or old_path  # a deleted file has +++ /dev/null
            current = files.setdefault(path, {'new': set(), 'removed': []}) if path else None
        elif header := HUNK_HEADER.match(line):
            old_number, new_number = int(header.group(1)), int(header.group(3))
            old_left, new_left = int(header.group(2) or 1), int(header.group(4) or 1)
    return files


def place(finding, diff_index):
    """Return where the comment of a finding goes: on a line, on its file, or on the whole review."""
    changed = diff_index.get(finding['file'])
    if changed is None:
        return {'scope': 'general'}
    evidence = finding.get('evidence', '')
    if evidence.startswith('-'):
        deleted_text = evidence[1:].strip()
        old_lines = [number for number, text in changed['removed'] if text.strip() == deleted_text]
        if old_lines:
            nearest = min(old_lines, key=lambda number: abs(number - finding['line']))
            return {'scope': 'line', 'filePath': finding['file'], 'lineStart': nearest, 'lineEnd': nearest, 'side': 'old'}
    if finding['line'] in changed['new']:
        return {'scope': 'line', 'filePath': finding['file'], 'lineStart': finding['line'], 'lineEnd': finding['line'], 'side': 'new'}
    return {'scope': 'file', 'filePath': finding['file']}


def suggested_call(finding, decisions):
    stored = decisions.get(finding['id'], {}).get('call')
    if stored in CALL_WORDS and stored != review_page.DISCUSS_CALL:
        return stored
    return review_page.SUGGESTED_CALL[finding['severity']]


def chosen_fix(entry, decision):
    fixes = entry.get('fixes', [])
    if not fixes:
        return None, []
    chosen = next((fix for fix in fixes if fix.get('id') == decision.get('fix')), fixes[0])
    return chosen, [fix for fix in fixes if fix is not chosen]


def comment_text(finding, entry, call, placement, fix, other_fixes):
    points = {point['label']: point['text'] for point in entry.get('points', [])}
    where = f' (`{finding["file"]}` line {finding["line"]})' if placement['scope'] != 'line' else ''
    parts = [f'**{call}** [{finding["id"]}] {entry["title"]}{where}']
    if points.get('What happens'):
        parts.append(points['What happens'])
    if points.get('Why it matters'):
        parts.append(f'**Why:** {points["Why it matters"]}')
    if fix:
        detail = f' {fix["detail"]}' if fix.get('detail') else ''
        parts.append(f'**Fix:** {fix["label"]}{detail}')
    if other_fixes:
        options = ' '.join(f'{other["id"]}) {other["label"]}' for other in other_fixes)
        parts.append(f'Other fixes: {options} To pick one, write its letter.')
    return '\n\n'.join(parts)


def top_note(review, shown_count):
    pr = review['pr']
    lines = [f'**Review of PR {pr["number"]}: {pr.get("title", "")}** {REVIEW_TAG}',
             f'Verdict: {review["verdict"]}. {shown_count} findings in this window.']
    followup = review['page'].get('followup', [])
    if followup:
        counts = [f'{sum(item["status"] == status for item in followup)} {label}'
                  for status, label in (('fixed', 'fixed'), ('partly', 'partly fixed'), ('open', 'still open'), ('moot', 'no longer apply'))]
        lines.append(f'Since the last review: {", ".join(counts)}.')
    page_file = review['dir'] / f'pr{pr["number"]}-review.html'
    lines += [HOW_TO_ANSWER, f'The evidence of each finding is on the review page: file://{page_file}']
    return {'source': SOURCE, 'scope': 'general', 'text': '\n\n'.join(lines)}


def build_comments(review, only_ids):
    """Return (comments, sent): the batch for Plannotator, with the top note first, and the sent text of each finding id."""
    diff_index = index_diff(review['diff_lines'])
    decisions = review['page'].get('decisions', {})
    entries = review['page'].get('findings', {})
    shown = [finding for finding in review['findings'] if not only_ids or finding['id'] in only_ids]
    missing = [finding['id'] for finding in shown if finding['id'] not in entries]
    if missing:
        raise ReviewError(f'page.json has no entry for: {", ".join(missing)}')
    comments, sent = [top_note(review, len(shown))], {}
    for finding in shown:
        placement = place(finding, diff_index)
        call = suggested_call(finding, decisions)
        entry = entries[finding['id']]
        fix, other_fixes = chosen_fix(entry, decisions.get(finding['id'], {}))
        text = comment_text(finding, entry, call, placement, fix, other_fixes)
        kind = 'concern' if call == 'Block' else 'comment'
        comments.append({'source': SOURCE, 'author': SOURCE, 'type': kind, **placement, 'text': text})
        sent[finding['id']] = text
    return comments, sent


def call_word(text):
    """Return the first word of a comment when it is a call word, or None."""
    word = FIRST_WORD.match(text)
    return word.group(1) if word and word.group(1) in CALL_WORDS else None


def record_holds(comments, text, scope):
    """Say whether the record holds this text as one whole comment, with no other text above it.

    A line comment and a file comment stand right under their heading. A top note has no heading of its own,
    so text that the user adds above it in the last moment is not seen.
    """
    before = r'(?:\A|\n\n)' if scope == 'general' else r'^### [^\n]*\n'
    return re.search(before + re.escape(text.strip()) + r'(?:\n\n|\Z)', comments, re.MULTILINE) is not None


def read_answers(message, comment_ids, last_texts):
    """Return the call word and the last text of each kept finding, the removed ids, and the comments without the closing text of Plannotator.

    comment_ids maps each finding id to the id that Plannotator gave its comment and to the scope of that comment.
    last_texts maps each comment id that was still in the window at the last read to its text. A comment that is
    gone is a deleted finding. The call word is the first word of the last text. When the record does not hold
    that text as one whole comment, the user changed the comment after the last read, so the finding gets no call.
    """
    last_heading = max(message.rfind('\n## '), message.rfind('\n### '))
    closing_at = message.find(CLOSING_TEXT_GAP, max(last_heading, 0))
    comments = (message[:closing_at] if closing_at != -1 else message).rstrip()
    kept, texts, removed = {}, {}, []
    for finding_id, comment in comment_ids.items():
        text = last_texts.get(comment['id'])
        if text is None:
            removed.append(finding_id)
            continue
        texts[finding_id] = text
        kept[finding_id] = call_word(text) if record_holds(comments, text, comment['scope']) else None
    return {'kept': kept, 'removed': removed, 'texts': texts, 'comments': comments}


def send_comments(session_url, comments):
    """Send the comments in one batch, and return the id that Plannotator gave each one, in the same order."""
    request = urllib.request.Request(
        f'{session_url}/api/external-annotations', method='POST',
        data=json.dumps({'annotations': comments}).encode(), headers={'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            status, body = response.status, response.read()
    except urllib.error.HTTPError as problem:
        status, body = problem.code, b''
    except OSError as problem:  # no connection, or no answer in time
        raise ReviewError(f'plannotator did not take the comments: {problem}. Use the review page.', EXIT_REFUSED)
    if status != 201:
        raise ReviewError(f'plannotator refused the comments with HTTP {status}. Use the review page.', EXIT_REFUSED)
    try:
        ids = json.loads(body)['ids']
    except (json.JSONDecodeError, KeyError, TypeError):
        ids = []
    if len(ids) != len(comments):
        raise ReviewError('plannotator gave no id for each comment. Use the review page.', EXIT_REFUSED)
    return ids


def read_back(session_url):
    """Return {comment id: text} for each comment in the window now, or None when the session does not answer."""
    try:
        with urllib.request.urlopen(f'{session_url}/api/external-annotations', timeout=5) as response:
            return {comment['id']: comment.get('text', '') for comment in json.loads(response.read())['annotations']}
    except (OSError, json.JSONDecodeError, KeyError, TypeError):
        return None


def wait_for_address(window):
    for line in window.stdout:
        ready = READY_LINE.search(line)
        if ready:
            return ready.group(1).rstrip('/')
    raise ReviewError('plannotator printed no session address.', EXIT_NOT_STARTED)


def wait_for_decision(window, session_url):
    """Read the comments back until the command prints its record. Return the record and the last read."""
    record, last_texts = None, read_back(session_url)
    while True:
        readable, _, _ = select.select([window.stdout], [], [], READ_BACK_SECONDS)
        if not readable:
            current = read_back(session_url)
            if current is not None:  # an empty window is a good read: the user deleted every comment
                last_texts = current
            continue
        line = window.stdout.readline()
        if not line:
            break
        if line.lstrip().startswith('{"decision"'):
            try:
                record = json.loads(line)
            except json.JSONDecodeError:
                raise ReviewError('plannotator printed a decision that is not JSON. Use the review page.', EXIT_NOT_STARTED)
    if record is None:
        raise ReviewError('plannotator ended with no decision.', EXIT_NOT_STARTED)
    return record, last_texts


def run_window(review, comments):
    """Start the window and send the comments. Return the record, the id of each comment, and the last read of the window."""
    if shutil.which('plannotator') is None:
        raise ReviewError('plannotator is not installed. Use the review page.', EXIT_NOT_STARTED)
    pr = review['pr']
    title = f'PR {pr["number"]} review, round {review["round"]}'
    window = subprocess.Popen(['plannotator', 'review', '--patch-file', str(review['dir'] / 'pr.diff'), '--json', '--title', title],
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        session_url = wait_for_address(window)
        time.sleep(PAGE_LOAD_WAIT_SECONDS)
        ids = send_comments(session_url, comments)
        print(f'WINDOW={session_url}', flush=True)
        record, last_texts = wait_for_decision(window, session_url)
    finally:
        if window.poll() is None:
            window.terminate()
        window.wait()
    return record, ids, last_texts


def open_window(review, only_ids):
    comments, sent = build_comments(review, only_ids)
    record, ids, last_texts = run_window(review, comments)
    print(f'DECISION={record["decision"]}')
    if record['decision'] != 'annotated':
        return
    if last_texts is None:
        raise ReviewError('plannotator did not give the comments back. Use the review page.', EXIT_REFUSED)
    comment_ids = {finding_id: {'id': comment_id, 'scope': comment['scope']}  # the top note is the first comment
                   for finding_id, comment_id, comment in zip(sent, ids[1:], comments[1:])}
    replies_dir = review['dir'] / 'replies'
    replies_dir.mkdir(exist_ok=True)
    number = len(list(replies_dir.glob('plannotator-*.json'))) + 1
    answers_file = replies_dir / f'plannotator-{number}.json'
    answers = {'decision': record['decision'], **read_answers(record.get('message', ''), comment_ids, last_texts), 'sent': sent}
    answers_file.write_text(json.dumps(answers, indent=2) + '\n')
    print(f'ANSWERS_FILE={answers_file}')


def main(arguments):
    if len(arguments) < 2 or arguments[0] not in ('comments', 'open'):
        print(__doc__.strip(), file=sys.stderr)
        return EXIT_BAD_INPUT
    only_ids = arguments[3:] if arguments[2:3] == ['--only'] else []
    try:
        review = load_round(Path(arguments[1]).resolve())
        if arguments[0] == 'comments':
            print(json.dumps(build_comments(review, only_ids)[0], indent=2))
        else:
            open_window(review, only_ids)
    except ReviewError as problem:
        print(f'error: {problem}')
        return problem.exit_code
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))

#!/usr/bin/env python3
"""Fetch the input of a review and print it as KEY=value lines.

usage: prepare-review.py <pr-number> <review-dir> [--base <latest base sha>] [--prior <round dir>]

The context is the text in <review-dir>/context.txt, then that of the last round, then the PR title.

Writes pr.json, pr.diff, files.txt, drift.json and prep.json to <review-dir>.
With --prior, DIFF_FILE holds only the files whose PR diff changed since that round,
and FULL_DIFF_FILE holds the whole PR diff. A rebase or a merge of the base changes
line numbers only, so it does not count as a change.
Run it in the repository. It changes no branch and no repository file.
"""

import argparse
import json
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

REVIEWERS = tuple(f'{scope}-reviewer' for scope in ('correctness', 'test', 'security', 'ops', 'simplicity'))
LIB_DIR = Path(__file__).resolve().parent
PR_FIELDS = 'number,title,body,url,author,headRefName,baseRefName,headRefOid,additions,deletions,changedFiles'
NOT_REVIEWED = re.compile(
    r'(package-lock\.json|yarn\.lock|pnpm-lock\.yaml|\.min\.(js|css)|\.(png|jpe?g|gif|svg|pdf|lock))$')
FILE_HEADER = re.compile(r'(?m)^(?=diff --git )')
HUNK_HEADER = re.compile(r'(?m)^@@ -\S+ \+\S+ @@.*$')
PATH_IN_HEADER = r'(?:"[ab]/(?P<quoted{0}>.+)"|[ab]/(?P<plain{0}>.+?))\t?'
SIDE_LINE = re.compile(r'(?m)^(?P<side>---|\+\+\+) ' + PATH_IN_HEADER.format('') + '$')
DIFF_LINE = re.compile('diff --git ' + PATH_IN_HEADER.format('_old') + ' ' + PATH_IN_HEADER.format('_new') + '$', re.M)
INDEX_LINE = re.compile(r'(?m)^index [0-9a-f]+\.\.[0-9a-f]+.*\n')


class PrepareError(Exception):
    pass


def output_of(command, allowed_codes=(0,)):
    result = subprocess.run(command, capture_output=True, text=True, errors='replace')
    if result.returncode not in allowed_codes:
        reason = result.stderr.strip() or f'exit {result.returncode}'
        raise PrepareError(f'{" ".join(command[:3])} failed: {reason}')
    return result


def unquoted(quoted_path):
    """git writes a path with a non-ASCII letter or a quote as a C string with octal bytes."""
    def raw_byte(match):
        code = match[1]
        return bytes([int(code, 8)]) if len(code) == 3 else {b't': b'\t', b'n': b'\n', b'r': b'\r'}.get(code, code)

    return re.sub(rb'\\([0-3][0-7]{2}|.)', raw_byte, quoted_path.encode()).decode('utf-8', 'replace')


def path_of(match, suffix=''):
    return unquoted(match[f'quoted{suffix}']) if match[f'quoted{suffix}'] else match[f'plain{suffix}']


def diff_by_file(diff_text):
    """Map the path of each changed file to its part of the diff. A deleted file keeps its old path."""
    parts = {}
    for part in FILE_HEADER.split(diff_text):
        if not part.startswith('diff --git '):
            continue
        header = part.split('\n@@ ', 1)[0]
        sides = {match['side']: path_of(match) for match in SIDE_LINE.finditer(header)}
        # A binary file, a mode change, or a pure rename has no --- and +++ lines.
        first_line = DIFF_LINE.match(header)
        path = sides.get('+++') or sides.get('---') or (first_line and path_of(first_line, '_new'))
        if not path:
            raise PrepareError(f'cannot read the path of this file in the diff: {header.splitlines()[0]}')
        parts[path] = part
    return parts


def without_positions(diff_part):
    return HUNK_HEADER.sub('@@', INDEX_LINE.sub('', diff_part))


def changed_since(prior_dir, parts):
    prior_file = prior_dir / 'pr.diff'
    if not prior_file.is_file():
        raise PrepareError(f'{prior_file} is missing, so there is no diff to compare with')
    prior = diff_by_file(prior_file.read_text(encoding='utf-8', errors='replace'))
    return [path for path, part in parts.items()
            if path not in prior or without_positions(prior[path]) != without_positions(part)]


def last_round_covers(prior_dir, head, agents):
    """Say whether each file of the last round was read by every agent of this round.
    If not, a file with no change still needs a review. The same head again means that the user asked for a new review."""
    prep_file, pr_file = prior_dir / 'prep.json', prior_dir / 'pr.json'
    if not prep_file.is_file() or not pr_file.is_file():
        return False
    prep = json.loads(prep_file.read_text(encoding='utf-8'))
    prior_head = json.loads(pr_file.read_text(encoding='utf-8'))['headRefOid']
    return prior_head != head and prep.get('failed_agents') == [] and set(agents) <= set(prep.get('covered_by', []))


def context_of(review_dir, prior_dir, pr_title):
    """The context comes from files, because a shell command would run a $(...) in a PR title."""
    own_file = review_dir / 'context.txt'
    if own_file.is_file() and own_file.read_text(encoding='utf-8').strip():
        return own_file.read_text(encoding='utf-8')
    if prior_dir and (prior_dir / 'report.md').is_file():
        saved = re.search(r'(?m)^> Context: (.+)$', (prior_dir / 'report.md').read_text(encoding='utf-8'))
        if saved:
            return saved.group(1)
    return pr_title


def policy_dir():
    result = subprocess.run(['bash', str(LIB_DIR / 'resolve-policy-dir.sh')], capture_output=True, text=True)
    return (result.stdout.strip(), '') if result.returncode == 0 else ('', result.stderr.strip())


def prepare(options):
    review_dir = options.review_dir.resolve()
    review_dir.mkdir(parents=True, exist_ok=True)
    started_at = datetime.now(timezone.utc).isoformat(timespec='seconds')
    pr = json.loads(output_of(['gh', 'pr', 'view', options.pr, '--json', PR_FIELDS]).stdout)
    diff_text = output_of(['gh', 'pr', 'diff', options.pr]).stdout
    parts = diff_by_file(diff_text)
    if not parts:
        raise PrepareError(f'the diff of PR {options.pr} is empty')
    repo_root = output_of(['git', 'rev-parse', '--show-toplevel']).stdout.strip()
    head = pr['headRefOid']
    head_local = output_of(['git', 'cat-file', '-e', f'{head}^{{commit}}'], (0, 1, 128)).returncode == 0
    drift_text = output_of(['bash', str(LIB_DIR / 'check-base-drift.sh'), repo_root, options.base, head]).stdout
    policy, policy_off_reason = policy_dir()

    agents = list(REVIEWERS) + (['policy-reviewer'] if policy else [])
    changed = changed_since(options.prior, parts) if options.prior else list(parts)
    in_scope = changed if options.prior and last_round_covers(options.prior, head, agents) else list(parts)
    # A PR that changes only lock files or images still gets a review.
    reviewed = [path for path in in_scope if not NOT_REVIEWED.search(path)] or in_scope
    diff_file = review_dir / 'pr.diff'
    diff_file.write_text(diff_text, encoding='utf-8')
    if options.prior:
        diff_file = review_dir / 'new.diff'
        diff_file.write_text(''.join(parts[path] for path in reviewed), encoding='utf-8')
    files_file = review_dir / 'files.txt'
    files_file.write_text(''.join(f'{path}\n' for path in reviewed), encoding='utf-8')
    (review_dir / 'pr.json').write_text(json.dumps(pr, indent=1), encoding='utf-8')
    (review_dir / 'drift.json').write_text(drift_text, encoding='utf-8')
    prep = {
        'started_at': started_at,
        'context': context_of(review_dir, options.prior, pr['title']),
        'repo_root': repo_root,
        'local_sha': output_of(['git', 'rev-parse', 'HEAD']).stdout.strip(),
        'head_local': head_local,
        'policy_dir': policy,
        'policy_off_reason': policy_off_reason,
        'agents': agents if reviewed else [],
        'excluded': [path for path in in_scope if path not in reviewed],
        'reviewed': reviewed,
        'covered_by': agents,
        'unchanged': [path for path in parts if path not in in_scope],
        'prior_dir': str(options.prior.resolve()) if options.prior else '',
    }
    (review_dir / 'prep.json').write_text(json.dumps(prep, indent=1), encoding='utf-8')
    return {
        'PLUGIN_ROOT': LIB_DIR.parent,
        'REVIEW_DIR': review_dir,
        'DIFF_FILE': diff_file,
        'FULL_DIFF_FILE': review_dir / 'pr.diff',
        'FILES_FILE': files_file,
        'REPO_ROOT': repo_root,
        'HEAD_SHA': head,
        'HEAD_LOCAL': 'yes' if head_local else 'no',
        'MERGED_TREE': json.loads(drift_text).get('merged_tree', ''),
        'POLICY_DIR': policy,
        'CONTEXT': ' '.join(prep['context'].split()),
        'AGENTS': ' '.join(prep['agents']) or 'none',
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('pr')
    parser.add_argument('review_dir', type=Path)
    parser.add_argument('--base', default='')
    parser.add_argument('--prior', type=Path)
    try:
        values = prepare(parser.parse_args())
    except (PrepareError, json.JSONDecodeError, FileNotFoundError) as error:
        print(f'error: {error}', file=sys.stderr)
        return 1
    print('\n'.join(f'{key}={value}' for key, value in values.items()))
    return 0


if __name__ == '__main__':
    sys.exit(main())

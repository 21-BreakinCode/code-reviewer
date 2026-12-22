#!/usr/bin/env python3
"""Fetch the input of a review and print it as KEY=value lines.

usage: prepare-review.py <pr-number> <review-dir> [--base <latest base sha>] [--prior <round dir>] [--context <text>]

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
INDEX_LINE = re.compile(r'(?m)^index [0-9a-f]+\.\.[0-9a-f]+.*\n')


class PrepareError(Exception):
    pass


def output_of(command, allowed_codes=(0,)):
    result = subprocess.run(command, capture_output=True, text=True, errors='replace')
    if result.returncode not in allowed_codes:
        reason = result.stderr.strip() or f'exit {result.returncode}'
        raise PrepareError(f'{" ".join(command[:3])} failed: {reason}')
    return result


def diff_by_file(diff_text):
    """Map the path of each changed file to its part of the diff. A deleted file keeps its old path."""
    parts = {}
    for part in FILE_HEADER.split(diff_text):
        if not part.startswith('diff --git '):
            continue
        header = part.split('\n@@ ', 1)[0]
        paths = dict(re.findall(r'(?m)^(---|\+\+\+) [ab]/(.+?)\t?$', header))
        renamed_or_binary = re.match(r'diff --git a/.+ b/(.+)', header).group(1)
        parts[paths.get('+++') or paths.get('---') or renamed_or_binary] = part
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

    in_scope = changed_since(options.prior, parts) if options.prior else list(parts)
    reviewed = [path for path in in_scope if not NOT_REVIEWED.search(path)]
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
        'context': options.context or pr['title'],
        'repo_root': repo_root,
        'local_sha': output_of(['git', 'rev-parse', 'HEAD']).stdout.strip(),
        'head_local': head_local,
        'policy_dir': policy,
        'policy_off_reason': policy_off_reason,
        'agents': (list(REVIEWERS) if reviewed else []) + (['policy-reviewer'] if reviewed and policy else []),
        'excluded': [path for path in in_scope if NOT_REVIEWED.search(path)],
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
    parser.add_argument('--context', default='')
    try:
        values = prepare(parser.parse_args())
    except (PrepareError, json.JSONDecodeError, FileNotFoundError) as error:
        print(f'error: {error}', file=sys.stderr)
        return 1
    print('\n'.join(f'{key}={value}' for key, value in values.items()))
    return 0


if __name__ == '__main__':
    sys.exit(main())

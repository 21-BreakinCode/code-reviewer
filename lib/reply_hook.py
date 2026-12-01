#!/usr/bin/env python3
"""UserPromptSubmit hook. When the prompt is a reply pasted from a code-reviewer
review page, print which stored review it belongs to and which steps to follow.
Claude Code adds that text to the context. Any other prompt prints nothing.

The page title is "<owner>/<repo> PR <n> review, round <r>, version <v>", and
the reply of the page starts with "# Re: <title>".
"""

import json
import re
import sys
from pathlib import Path

REPLY_TITLE = re.compile(r'^# Re: ([\w.-]+)/([\w.-]+) PR (\d+) review, round (\d+), version (\d+)[ \t]*$', re.MULTILINE)
REVIEWS_ROOT = Path.home() / '.claude' / 'code-reviewer' / 'reviews'
REPLY_STEPS = Path(__file__).resolve().parent.parent / 'references' / 'reply-loop.md'


def newest_number(paths, pattern):
    numbers = [int(match.group(1)) for path in paths if (match := re.fullmatch(pattern, path.name))]
    return max(numbers, default=0)


def context_for(owner, repo, number, round_number, version):
    pr_dir = REVIEWS_ROOT / owner / repo / f'pr-{number}'
    review_dir = pr_dir / f'round-{round_number}'
    if not review_dir.is_dir():
        return [
            f'code-reviewer: this prompt is a reply from the review page of {owner}/{repo} PR {number}, '
            f'round {round_number}, but {review_dir} does not exist. Tell the user. '
            f'A new review starts with /code-reviewer:review-pr {number}.'
        ]
    lines = [
        f'code-reviewer: this prompt is a reply from the review page of {owner}/{repo} PR {number}, '
        f'page version {version}. REVIEW_DIR={review_dir}',
        f'Read {REPLY_STEPS} and follow it with this REVIEW_DIR.',
    ]
    rounds_with_a_page = [path for path in pr_dir.iterdir() if (path / 'page.json').is_file()]
    newest_round = newest_number(rounds_with_a_page, r'round-(\d+)')
    newest_version = newest_number((review_dir / 'history').glob('v*.page.json'), r'v(\d+)\.page\.json')
    if newest_round > round_number:
        lines.append(f'Round {newest_round} is newer than this reply. Ask the user whether to use this older reply.')
    elif newest_version > version:
        lines.append(f'Page version {newest_version} is newer than this reply. Ask the user whether to use this older reply.')
    return lines


def main():
    try:
        prompt = json.load(sys.stdin).get('prompt', '')
    except (json.JSONDecodeError, AttributeError):
        return 0
    match = REPLY_TITLE.search(prompt) if isinstance(prompt, str) else None
    if match:
        owner, repo, number, round_number, version = match.groups()
        print('\n'.join(context_for(owner, repo, number, int(round_number), int(version))))
    return 0


if __name__ == '__main__':
    sys.exit(main())

#!/usr/bin/env python3
"""Write the tokens and the time of each agent of a review round to <review-dir>/usage.json.

usage: review-usage.py <review-dir> [session-id]   (default: $CLAUDE_CODE_SESSION_ID)

It reads the transcripts that Claude Code keeps for the session, and counts each code-reviewer
agent that started after prepare-review.py began the round. The main session is not counted.
"""

import json
import os
import sys
from datetime import datetime
from pathlib import Path

AGENT_PREFIX = 'code-reviewer:'
TOKEN_KEYS = {
    'input': 'input_tokens', 'cache_write': 'cache_creation_input_tokens',
    'cache_read': 'cache_read_input_tokens', 'output': 'output_tokens',
}


def config_dir():
    return Path(os.environ.get('CLAUDE_CONFIG_DIR') or Path.home() / '.claude')


def agent_usage(transcript):
    """Sum one transcript. A model reply can span several lines with the same id, so each id counts once."""
    replies, models, times = {}, set(), []
    for line in transcript.read_text(encoding='utf-8', errors='replace').splitlines():
        try:
            entry = json.loads(line)
        except json.JSONDecodeError:
            continue  # the last line can be cut while the session still writes
        if entry.get('timestamp'):
            times.append(datetime.fromisoformat(entry['timestamp'].replace('Z', '+00:00')))
        message = entry.get('message') or {}
        if entry.get('type') == 'assistant' and message.get('usage'):
            replies[message.get('id')] = message['usage']
            models.add(message.get('model'))
    if not times:
        return None
    return {
        'started_at': min(times), 'seconds': round((max(times) - min(times)).total_seconds()),
        'model': ', '.join(sorted(models)), 'calls': len(replies),
        **{name: sum(usage.get(key) or 0 for usage in replies.values()) for name, key in TOKEN_KEYS.items()},
    }


def round_usage(session_id, round_started_at):
    agents = []
    for meta_file in config_dir().glob(f'projects/*/{session_id}/subagents/**/agent-*.meta.json'):
        name = json.loads(meta_file.read_text(encoding='utf-8')).get('agentType') or ''
        transcript = meta_file.with_name(meta_file.name.replace('.meta.json', '.jsonl'))
        usage = agent_usage(transcript) if name.startswith(AGENT_PREFIX) and transcript.is_file() else None
        if usage and usage['started_at'] >= round_started_at:
            agents.append({'agent': name.removeprefix(AGENT_PREFIX), **usage, 'started_at': usage['started_at'].isoformat()})
    return sorted(agents, key=lambda agent: agent['started_at'])


def main(argv):
    session_id = argv[2] if len(argv) == 3 else os.environ.get('CLAUDE_CODE_SESSION_ID', '')
    if len(argv) not in (2, 3) or not session_id:
        print('usage: review-usage.py <review-dir> [session-id]', file=sys.stderr)
        return 64
    review_dir = Path(argv[1])
    prep_file = review_dir / 'prep.json'
    if not prep_file.is_file():
        print(f'error: {prep_file} is missing', file=sys.stderr)
        return 1
    agents = round_usage(session_id, datetime.fromisoformat(json.loads(prep_file.read_text(encoding='utf-8'))['started_at']))
    if not agents:
        print(f'error: no code-reviewer agent in the transcripts of session {session_id}', file=sys.stderr)
        return 1
    totals = {name: sum(agent[name] for agent in agents) for name in TOKEN_KEYS}
    (review_dir / 'usage.json').write_text(json.dumps({'agents': agents, 'total': totals}, indent=1), encoding='utf-8')
    for agent in agents:
        print(f'{agent["agent"]}: {agent["calls"]} calls, {agent["output"]} output tokens, {agent["seconds"]} s')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))

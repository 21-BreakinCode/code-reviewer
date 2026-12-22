#!/usr/bin/env python3
"""Run a review on planted-bug cases and count the bugs that it finds.

usage: run.sh --arm <name>=<plugin>[:<flow>] ... [--case <case>] ... [--runs <n>] [--out <dir>]

<plugin> is a git ref of this repository, or a plugin folder. <flow> is the way the
command starts the review: "orchestrator" for 3.12.1 and older, "scripted" for later versions.
Every arm sees the same repository, the same diff, and the same stand-in for gh.
Each run writes findings.json, cost.json and grade.json to <out>/<arm>/<case>/run-<n>/.
"""

import argparse
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

EVAL_DIR = Path(__file__).resolve().parent
PLUGIN_ROOT = EVAL_DIR.parents[1]
CASES_DIR = EVAL_DIR / 'cases'
PR_NUMBER = 7
REPO_SLUG = 'acme/eval'
DRIVER_MODEL = 'haiku'  # it only starts the review, so it adds little to the cost
JUDGE_MODEL = 'sonnet'
RUN_BUDGET_USD = '12'
RUN_TIMEOUT_SECONDS = 1800
PARALLEL_RUNS = 2  # more at once distorts the time of each run
COMMIT_ENV = {
    'GIT_AUTHOR_NAME': 'eval', 'GIT_AUTHOR_EMAIL': 'eval@example.test', 'GIT_AUTHOR_DATE': '2026-03-01T00:00:00Z',
    'GIT_COMMITTER_NAME': 'eval', 'GIT_COMMITTER_EMAIL': 'eval@example.test', 'GIT_COMMITTER_DATE': '2026-03-01T00:00:00Z',
}
ORCHESTRATOR_PROMPT = """Launch the agent code-reviewer:pr-review-orchestrator with the Agent tool, in the foreground, with exactly the prompt between the lines. When it returns, answer with the one word done.
---
Review PR #{number}

PR metadata:
{metadata}

User context: "{context}"
REVIEW_DIR={review_dir}
LATEST_BASE={base}
GH_LOGIN=
PRIOR_FINDINGS=

Run Phase 1 to Phase 6 and emit the report.
---"""
SCRIPTED_PROMPT = """Read {plugin}/references/find-step.md and follow it with these values. Do nothing after its last step. Then answer with the one word done.
PR_NUMBER={number}
REVIEW_DIR={review_dir}
LATEST_BASE={base}
GH_LOGIN=
CONTEXT={context}
PRIOR_DIR="""
FLOWS = {'orchestrator': ORCHESTRATOR_PROMPT, 'scripted': SCRIPTED_PROMPT}
JUDGE_PROMPT = """You grade a code review. DEFECTS lists the real bugs of a pull request. FINDINGS lists what the review reported.
For each defect, name the finding that reports it. A finding reports a defect only when it names the same root cause in the same code. A finding on the same line about another problem does not count. A finding that names several problems can match several defects.
Answer with one JSON object and no other text. Each defect id maps to the index of the finding, or to null.

DEFECTS
{defects}

FINDINGS
{findings}"""


def run(command, **options):
    return subprocess.run(command, check=True, capture_output=True, text=True, **options).stdout


def write_side(case, pr, side, repo):
    """A planted case has the folders base/ and head/. A history case names two commits of this repository.
    The commits go in without their history, so no review can read the later fix."""
    if 'refs' not in pr:
        shutil.copytree(CASES_DIR / case / side, repo, dirs_exist_ok=True)
        return
    for path in repo.iterdir() if repo.is_dir() else []:
        if path.name != '.git':
            shutil.rmtree(path) if path.is_dir() else path.unlink()
    unpack(pr['refs'][side], repo)


def unpack(ref, target):
    target.mkdir(parents=True, exist_ok=True)
    archive = subprocess.run(['git', '-C', str(PLUGIN_ROOT), 'archive', ref], check=True, capture_output=True).stdout
    subprocess.run(['tar', '-x', '-C', str(target)], input=archive, check=True)


def make_case_repo(case, target):
    """Build the repository of a case: main holds the base side, and the PR branch the head side."""
    repo, gh_dir = target / 'repo', target / 'gh'
    gh_dir.mkdir(parents=True)
    env = {**os.environ, **COMMIT_ENV}
    git = lambda *args: run(['git', '-C', str(repo), *args], env=env)
    pr = json.loads((CASES_DIR / case / 'pr.json').read_text())
    write_side(case, pr, 'base', repo)
    git('init', '-q', '-b', 'main')
    git('add', '-A')
    git('commit', '-q', '-m', 'main')
    base = git('rev-parse', 'HEAD').strip()
    git('switch', '-q', '-c', pr['headRefName'])
    write_side(case, pr, 'head', repo)
    git('add', '-A')
    git('commit', '-q', '-m', pr['title'])
    head = git('rev-parse', 'HEAD').strip()
    added, removed = 0, 0
    files = []
    for line in git('diff', '--numstat', base, head).splitlines():
        plus, minus, path = line.split('\t')
        added, removed = added + int(plus), removed + int(minus)
        files.append({'path': path, 'additions': int(plus), 'deletions': int(minus)})
    metadata = {
        'number': PR_NUMBER, 'title': pr['title'], 'body': pr['body'],
        'url': f'https://github.com/{REPO_SLUG}/pull/{PR_NUMBER}', 'author': {'login': pr['author']},
        'headRefName': pr['headRefName'], 'baseRefName': 'main', 'headRefOid': head, 'state': 'OPEN',
        'additions': added, 'deletions': removed, 'changedFiles': len(files), 'files': files,
    }
    (gh_dir / 'pr.json').write_text(json.dumps(metadata))
    (gh_dir / 'pr.diff').write_text(git('diff', base, head))
    (gh_dir / 'files.txt').write_text(''.join(f'{file["path"]}\n' for file in files))
    (gh_dir / 'base_sha').write_text(base)
    return repo, gh_dir, base, metadata, pr['context']


def make_plugin(source, target):
    """Copy the plugin without eval/, so no review can read the answers."""
    folder = Path(source)
    if folder.is_dir():
        shutil.copytree(folder, target, ignore=shutil.ignore_patterns('.git', 'eval', '__pycache__'))
        return
    unpack(source, target)
    shutil.rmtree(target / 'eval', ignore_errors=True)


def claude(prompt, cwd, env=None, extra=()):
    command = ['claude', '-p', '--setting-sources', '', '--strict-mcp-config', '--output-format', 'json', *extra]
    result = subprocess.run(command, input=prompt, cwd=cwd, env=env, capture_output=True, text=True, timeout=RUN_TIMEOUT_SECONDS)
    try:
        return json.loads(result.stdout)
    except json.JSONDecodeError as error:
        raise RuntimeError(f'claude gave no JSON: {result.stdout[-400:]} {result.stderr[-400:]}') from error


def review(plugin, flow, case, work, out):
    repo, gh_dir, base, metadata, context = make_case_repo(case, work)
    review_dir = work / 'review'
    review_dir.mkdir()
    prompt = FLOWS[flow].format(
        number=PR_NUMBER, metadata=json.dumps(metadata), context=context, review_dir=review_dir, base=base, plugin=plugin)
    env = {key: value for key, value in os.environ.items() if key != 'CODE_REVIEWER_POLICY_DIR'}
    env |= {'PATH': f'{EVAL_DIR / "bin"}:{env["PATH"]}', 'FAKE_GH_DIR': str(gh_dir)}
    started = time.monotonic()
    answer = claude(prompt, repo, env, (
        '--model', DRIVER_MODEL, '--plugin-dir', str(plugin), '--permission-mode', 'bypassPermissions',
        '--max-budget-usd', RUN_BUDGET_USD))
    cost = {
        'usd': answer['total_cost_usd'], 'seconds': round(time.monotonic() - started),
        'models': {model: usage['costUSD'] for model, usage in answer['modelUsage'].items()}, 'session': answer['session_id'],
    }
    (out / 'cost.json').write_text(json.dumps(cost, indent=1))
    for name in ('findings.json', 'report.md'):
        if (review_dir / name).is_file():
            shutil.copy(review_dir / name, out / name)
    if not (out / 'findings.json').is_file():
        raise RuntimeError(f'the review wrote no findings.json: {answer.get("result", "")[-400:]}')


def grade(case, out):
    defects = json.loads((CASES_DIR / case / 'defects.json').read_text())
    findings = json.loads((out / 'findings.json').read_text())
    shown = [{'index': i, **{key: finding.get(key) for key in ('severity', 'file', 'line', 'summary', 'evidence', 'why', 'fix')}}
             for i, finding in enumerate(findings)]
    questions = [{key: defect[key] for key in ('id', 'file', 'lines', 'what')} for defect in defects]
    prompt = JUDGE_PROMPT.format(defects=json.dumps(questions, indent=1), findings=json.dumps(shown, indent=1))
    with tempfile.TemporaryDirectory() as empty_dir:
        answer = claude(prompt, empty_dir, None, ('--model', JUDGE_MODEL, '--tools', ''))
    matches = json.loads(re.search(r'\{.*\}', answer['result'], re.DOTALL).group(0))
    unknown = set(matches) ^ {defect['id'] for defect in defects}
    if unknown:
        raise RuntimeError(f'the judge named other defects: {sorted(unknown)}')
    matched = {index for index in matches.values() if index is not None}
    result = {
        'found': sorted(fid for fid, index in matches.items() if index is not None),
        'missed': sorted(fid for fid, index in matches.items() if index is None),
        'findings': len(findings),
        'other_findings': [f'{f["severity"]}: {f["summary"]}' for i, f in enumerate(findings) if i not in matched],
        'judge_usd': answer['total_cost_usd'],
    }
    (out / 'grade.json').write_text(json.dumps(result, indent=1))


def run_one(arm, plugin, flow, case, number, out_root):
    out = out_root / arm / case / f'run-{number}'
    out.mkdir(parents=True, exist_ok=True)
    try:
        with tempfile.TemporaryDirectory(prefix='review-eval-') as work:
            review(plugin, flow, case, Path(work).resolve(), out)
        grade(case, out)
    except (RuntimeError, subprocess.SubprocessError, json.JSONDecodeError, AttributeError) as error:
        (out / 'error.txt').write_text(str(error))
        return f'{arm} {case} run-{number}: error: {error}'
    cost, result = (json.loads((out / name).read_text()) for name in ('cost.json', 'grade.json'))
    return f'{arm} {case} run-{number}: found {len(result["found"])} of {len(result["found"]) + len(result["missed"])}, ' \
           f'{result["findings"]} findings, ${cost["usd"]:.2f}, {cost["seconds"]} s'


def summary(out_root):
    """Read every graded run in <out>, so arms of several calls land in one table."""
    arms = {}
    for file in sorted(out_root.glob('*/*/run-*/grade.json')):
        arm, case = file.parts[-4], file.parts[-3]
        result, cost = json.loads(file.read_text()), json.loads((file.parent / 'cost.json').read_text())
        arms.setdefault(arm, []).append((case, result, cost))
    planted = {case.name: {d['id'] for d in json.loads((case / 'defects.json').read_text())} for case in CASES_DIR.iterdir()}
    table = {}
    for arm, runs in arms.items():
        ever = {(case, fid) for case, result, _ in runs for fid in result['found']}
        table[arm] = {
            'runs': len(runs), 'found_total': sum(len(result['found']) for _, result, _ in runs),
            'planted_total': sum(len(planted[case]) for case, _, _ in runs),
            'never_found': sorted(f'{case}/{fid}' for case in {case for case, _, _ in runs} for fid in planted[case] if (case, fid) not in ever),
            'other_findings': sum(len(result['other_findings']) for _, result, _ in runs),
            'mean_usd': round(statistics.mean(cost['usd'] for _, _, cost in runs), 2),
            'mean_seconds': round(statistics.mean(cost['seconds'] for _, _, cost in runs)),
        }
    return table


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--arm', action='append', default=[], help='<name>=<git ref or folder>[:<flow>]')
    parser.add_argument('--case', action='append', help='default: every case')
    parser.add_argument('--runs', type=int, default=1)
    parser.add_argument('--first-run', type=int, default=1, help='number of the first run, to add runs to an old --out')
    parser.add_argument('--out', type=Path, required=True)
    options = parser.parse_args()
    cases = options.case or sorted(path.name for path in CASES_DIR.iterdir())
    options.out.mkdir(parents=True, exist_ok=True)
    jobs = []
    with tempfile.TemporaryDirectory(prefix='review-eval-plugins-') as plugins:
        for arm in options.arm:
            name, _, source = arm.partition('=')
            source, _, flow = source.partition(':')
            plugin = Path(plugins).resolve() / name
            make_plugin(source, plugin)
            for case in cases:
                for number in range(options.first_run, options.first_run + options.runs):
                    jobs.append((name, plugin, flow or 'scripted', case, number, options.out))
        with ThreadPoolExecutor(PARALLEL_RUNS) as pool:
            lines = list(pool.map(lambda job: run_one(*job), jobs))
    print('\n'.join(lines))
    print(json.dumps(summary(options.out), indent=1))
    return 1 if any(': error:' in line for line in lines) else 0


if __name__ == '__main__':
    sys.exit(main())

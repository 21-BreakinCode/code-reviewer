#!/usr/bin/env python3
"""Turn the raw findings of the reviewers into findings.json and report.md.

usage: assemble-report.py check <review-dir> <raw file>   a reviewer checks its own file
       assemble-report.py build <review-dir> [--merge <kept id>=<other id>]... [--order <first id>=<second id>]... [--disagree <id>=<id>]...
                                                          set the verdict, write the report

A reviewer writes <review-dir>/raw/<agent>.json:
  {"findings": [{id, severity, tag, file, line, summary, evidence, refs, why, fix}], "done_well": ["..."]}
The policy reviewer adds "scrutiny" and "coverage".

--merge puts two findings with one root cause into the kept one. --order says which fix comes first. --disagree marks two fixes that exclude each other.

The script looks up each quoted line in git. A quote at another line gets the right line number.
A quote that git does not have marks the finding "unverified location". The script never drops a finding.
"""

import importlib.util
import json
import re
import sys
from pathlib import Path

LIB_DIR = Path(__file__).resolve().parent
sys.dont_write_bytecode = True  # the plugin folder stays clean
_spec = importlib.util.spec_from_file_location('review_page', LIB_DIR / 'build-review-page.py')
review_page = importlib.util.module_from_spec(_spec)
sys.modules['review_page'] = review_page
_spec.loader.exec_module(review_page)
PageError, SEVERITIES = review_page.PageError, review_page.SEVERITIES

TEXT_FIELDS = ('id', 'tag', 'file', 'summary', 'evidence', 'why', 'fix')
UNVERIFIED = 'unverified location'
FOLLOWUP_FAILED = 'Follow-up check: error, no result. An earlier finding can be fixed or still open.'
STILL_OPEN = ('open', 'partly')
SECTION_TITLES = {'critical': 'Critical', 'important': 'Important', 'suggestion': 'Suggestions'}
COMMENT_SECTIONS = (('## Blocker', ('critical', 'important')), ('## Suggestion', ('suggestion',)))


def finding_errors(where, finding):
    if not isinstance(finding, dict):
        return [f'{where}: write an object']
    errors = [error for key in TEXT_FIELDS for error in review_page.text_errors(f'{where}.{key}', finding.get(key))]
    if not re.fullmatch(review_page.ID_PATTERN, str(finding.get('id'))) or len(str(finding.get('id'))) > review_page.MAX_ID_LENGTH:
        errors.append(f'{where}.id: use kebab-case, at most {review_page.MAX_ID_LENGTH} characters')
    if finding.get('severity') not in SEVERITIES:
        errors.append(f'{where}.severity: use one of {", ".join(SEVERITIES)}')
    if not isinstance(finding.get('line'), int):
        errors.append(f'{where}.line: write a number')
    refs = finding.get('refs')
    if not isinstance(refs, list) or not refs or not all(isinstance(ref, str) for ref in refs):
        errors.append(f'{where}.refs: write at least one evidence ref')
    return errors


def raw_errors(raw):
    if not isinstance(raw, dict) or not isinstance(raw.get('findings'), list):
        return ['write one object with a "findings" list. With no findings, the list is empty']
    errors = [error for i, finding in enumerate(raw['findings']) for error in finding_errors(f'findings[{i}]', finding)]
    ids = [finding.get('id') for finding in raw['findings'] if isinstance(finding, dict)]
    errors += [f'findings: id {fid} is used more than once' for fid in sorted({str(i) for i in ids if ids.count(i) > 1})]
    if not isinstance(raw.get('done_well', []), list):
        errors.append('done_well: write a list of texts')
    return errors


def load_review(review_dir, prep):
    pr = review_page.read_pr(review_dir / 'pr.json')
    drift = review_page.read_drift(review_dir / 'drift.json')
    repo = Path(prep['repo_root'])
    diff_text = (review_dir / 'pr.diff').read_text(encoding='utf-8', errors='replace')
    try:
        merge_base = review_page.find_merge_base(repo, pr, drift) if prep['head_local'] else ''
    except PageError:  # the target branch is not in the clone, so only the @base refs cannot be read
        merge_base = ''
    return review_page.Review(
        repo=repo, pr=pr, drift=drift, diff_hunks=review_page.split_diff(diff_text), merge_base=merge_base)


def quoted_text(evidence):
    """The quoted line without the diff sign and the spaces around it."""
    first_line = evidence.strip().splitlines()[0]
    return first_line.strip().strip('`').lstrip('+-').strip()


def line_of(review, finding, quote):
    """The line of the PR head that holds the quote, the one nearest to the line of the finding, or None."""
    shown = review_page.git(review.repo, 'show', f'{review.pr["head"]}:{finding["file"]}', allowed_codes=(0, 128))
    if shown.returncode:
        return None
    hits = [number for number, text in enumerate(shown.stdout.split('\n'), 1) if quote in text]
    return min(hits, key=lambda number: abs(number - finding['line'])) if hits else None


def located(review, prep, finding):
    """Return the finding with a checked line, and the problems of its evidence."""
    quote = quoted_text(finding['evidence'])
    in_diff = any(quote in hunk for hunk in review.diff_hunks.get(finding['file'], []))
    if not prep['head_local']:
        return (finding if in_diff else {**finding, 'flag': UNVERIFIED}), []
    problems, shown_by_refs = [], []
    for ref in finding['refs']:
        try:
            shown_by_refs += review_page.resolve_ref(review, ref)['lines']
        except PageError as error:
            problems.append(f'ref {ref!r}: {error}')
    line = line_of(review, finding, quote)
    if line is not None:
        return {**finding, 'line': line}, problems
    if in_diff or any(quote in text for text in shown_by_refs):
        return finding, problems
    problems.append(f'evidence is not in {finding["file"]}, in its diff, or in the output of a ref: {quote!r}')
    return {**finding, 'flag': UNVERIFIED}, problems


def check(review_dir, raw_file):
    raw = review_page.read_json(raw_file)
    errors = raw_errors(raw)
    if errors:
        raise PageError(*errors)
    prep = review_page.read_json(review_dir / 'prep.json')
    review = load_review(review_dir, prep)
    problems = [f'{finding["id"]}: {problem}' for finding in raw['findings'] for problem in located(review, prep, finding)[1]]
    if problems:
        raise PageError(*problems)
    print(f'ok: {len(raw["findings"])} findings')


def drift_finding(review):
    conflicts = review.drift.get('conflicts', [])
    if not conflicts:
        return []
    target, count = review.pr['target'], len(conflicts)
    return [{
        'id': 'drift-conflict', 'severity': 'important', 'sources': ['drift:conflict'], 'file': conflicts[0], 'line': 1,
        'summary': f'The PR conflicts with the latest {target} in {count} files: {", ".join(conflicts)}',
        'evidence': conflicts[0], 'refs': ['merge-tree'],
        'why': f'GitHub cannot merge the PR until the {count} files are resolved, and the resolve can change the code that this review read.',
        'fix': f'Merge or rebase the latest {target} into the PR branch, then resolve the {count} files.',
    }]


def prior_findings(prep):
    prior = review_page.read_json(Path(prep['prior_dir']) / 'findings.json') if prep['prior_dir'] else []
    return {finding['id']: finding for finding in prior if 'drift:conflict' not in finding['sources']}


def read_followup(review_dir):
    """Map each finding of the last round to its status, or None when the follow-up check left no result."""
    followup_file = review_dir / 'followup.json'
    if not followup_file.is_file():
        return None
    try:
        return {item['id']: item['status'] for item in review_page.read_json(followup_file)}
    except (PageError, KeyError, TypeError):
        return None


def carried_findings(prior, status, prep, new_ids):
    """Findings of the last round that still hold and that this round did not report again.
    The follow-up check decides. Without it, a finding holds when no reviewer read its file again."""
    def still_holds(finding):
        if status is None:
            return finding['file'] not in prep['reviewed']
        return status.get(finding['id'], 'open') in STILL_OPEN

    return [{**finding, 'carried': True} for fid, finding in prior.items() if fid not in new_ids and still_holds(finding)]


def unique_id(wanted, agent, taken):
    if wanted not in taken:
        return wanted
    suffixes = [f'-{agent}', *(f'-{agent}-{number}' for number in range(2, len(taken) + 3))]
    candidates = (wanted[:review_page.MAX_ID_LENGTH - len(suffix)].rstrip('-') + suffix for suffix in suffixes)
    return next(candidate for candidate in candidates if candidate not in taken)


def merged(findings, pairs, prior):
    """Join each pair. A kept id of the last round takes the new text, so the page still shows the earlier call for it."""
    by_id = {finding['id']: finding for finding in findings}
    for kept_id, other_id in pairs:
        if kept_id == other_id or other_id not in by_id or kept_id not in {*by_id, *prior}:
            raise PageError(f'--merge {kept_id}={other_id}: name two different ids that are not merged yet')
        other = by_id.pop(other_id)
        kept = by_id.get(kept_id)
        if kept is None or kept.get('carried'):
            by_id[kept_id] = {**other, 'id': kept_id}
            continue
        by_id[kept_id] = {
            **kept, 'severity': min(kept['severity'], other['severity'], key=SEVERITIES.index),
            **{key: list(dict.fromkeys(kept[key] + other[key])) for key in ('sources', 'refs')},
            'why': f'{kept["why"]} {other["why"]}',
        }
    return list(by_id.values())


def check_pairs(option, findings, pairs):
    ids = {finding['id'] for finding in findings}
    for pair in pairs:
        if pair[0] == pair[1] or not set(pair) <= ids:
            raise PageError(f'{option} {"=".join(pair)}: name two different ids that are not merged')


def with_fix_order(findings, pairs):
    check_pairs('--order', findings, pairs)
    first_of = {second: first for first, second in pairs}
    return [{**finding, 'fix': f'After the fix of {first_of[finding["id"]]}: {finding["fix"]}'} if finding['id'] in first_of else finding
            for finding in findings]


def with_disagreements(findings, pairs):
    check_pairs('--disagree', findings, pairs)
    marked = {fid for pair in pairs for fid in pair}
    return [{**finding, 'summary': f'{finding["summary"].rstrip(".")} (reviewers disagree)'} if finding['id'] in marked else finding
            for finding in findings]


def verdict_of(findings, incomplete):
    severities = {finding['severity'] for finding in findings}
    if 'critical' in severities:
        return 'REQUEST_CHANGES'
    return 'NEEDS_DISCUSSION' if incomplete or 'important' in severities else 'APPROVE'


def read_raw_files(review_dir, agents):
    """Map each agent to its raw output. "error" names what is wrong. The valid findings of a broken file still count."""
    results = {}
    for agent in agents:
        try:
            raw = review_page.read_json(review_dir / 'raw' / f'{agent}.json')
            errors = raw_errors(raw)
            listed = raw.get('findings') if isinstance(raw, dict) else None
            done_well = raw.get('done_well') if isinstance(raw, dict) else None
            results[agent] = {
                **(raw if isinstance(raw, dict) else {}), 'error': '; '.join(errors),
                'findings': [finding for finding in listed if not finding_errors('', finding)] if isinstance(listed, list) else [],
                'done_well': [text for text in done_well if isinstance(text, str)] if isinstance(done_well, list) else [],
            }
        except PageError as error:
            results[agent] = {'error': str(error), 'findings': [], 'done_well': []}
    return results


def finding_block(finding):
    marks = [text for text, shown in (
        (f'({UNVERIFIED})', finding.get('flag')), ('(from the last review)', finding.get('carried'))) if shown]
    return [
        ' '.join([f'- [{" + ".join(finding["sources"])}] {finding["summary"]}', *marks]),
        f'  Id: {finding["id"]}',
        f'  File: {finding["file"]}:{finding["line"]}',
        f'  Evidence: {" ".join(finding["evidence"].split())}',
        *[f'  Ref: {ref}' for ref in finding['refs']],
        f'  Why: {finding.get("why", "")}',
        f'  Fix: {finding["fix"]}',
    ]


def comment_lines(findings):
    lines = []
    for heading, severities in COMMENT_SECTIONS:
        items = [finding for finding in findings if finding['severity'] in severities]
        if not items:
            continue
        lines += [heading, '']
        lines += [f'{n}. **{item["summary"].rstrip(".")}.** `{item["file"]}:{item["line"]}`. {item.get("why", "")} Fix: {item["fix"]}'
                  for n, item in enumerate(items, 1)]
        lines.append('')
    return lines[:-1] or ['none']


def report_text(review, review_dir, prep, results, findings, verdict, followup_failed):
    pr, drift = review.pr, review.drift
    counts = ' '.join(f'{agent}={"error" if raw["error"] else len(raw["findings"])}' for agent, raw in results.items())
    policy = results.get('policy-reviewer')
    policy_line = f'Policy: on ({prep["policy_dir"]}): {policy.get("coverage", "no coverage line")}' if policy and not policy['error'] \
        else prep['policy_off_reason'] or 'Policy: on, not run'
    if drift['status'] != 'checked':
        drift_text = f'off: {drift["reason"]}'
    else:
        conflicts = len(drift['conflicts'])
        drift_text = f'{pr["target"]} {drift["base"][:7]}: ' + (f'{conflicts} conflicted files' if conflicts else 'merges cleanly')
    head_read = 'local' if prep['head_local'] else 'not local: diff only'
    lines = [
        f'# PR #{pr["number"]} Review: {pr["title"]}', '',
        f'> Context: {" ".join(prep["context"].split())}',
        f'> Branch: {pr["branch"]} -> {pr["target"]}   Changes: {pr["files"]} files (+{pr["additions"]}/-{pr["deletions"]})   Author: {pr["author"]}',
        f'> Code reads: PR head {pr["head"][:7]} ({head_read}) | local HEAD {prep["local_sha"][:7]}',
        f'> Agents: {counts or "none"}',
        f'> {policy_line}',
        f'> Base drift: {drift_text}',
        *([f'> Same as in the last review, not read again: {", ".join(prep["unchanged"])}'] if prep['unchanged'] else []),
        f'> Review files: {review_dir} (repo {prep["repo_root"]})',
    ]
    lines += [f'> Error of {agent}: {raw["error"]}' for agent, raw in results.items() if raw['error']]
    lines += [f'> {FOLLOWUP_FAILED}'] if followup_failed else []
    lines += ['', '## Findings']
    for severity in SEVERITIES:
        blocks = [finding_block(finding) for finding in findings if finding['severity'] == severity]
        if blocks:
            lines += ['', f'### {SECTION_TITLES[severity]}', *[line for block in blocks for line in block]]
    scrutiny = policy.get('scrutiny', []) if policy and not policy['error'] else []
    if scrutiny:
        lines += ['', '### Scrutiny', *[f'- {line}' for line in scrutiny]]
    if prep['excluded']:
        lines += ['', '### Excluded files', *[f'- excluded: {path} (generated, binary, or lock file)' for path in prep['excluded']]]
    done_well = [text for raw in results.values() for text in raw['done_well']]
    lines += ['', f'## Verdict: {verdict}', '', '### Done well', *([f'- {text}' for text in done_well] or ['none'])]
    return '\n'.join([*lines, '', '### PR comment (ready to paste)', *comment_lines(findings)]) + '\n'


def build(review_dir, pairs):
    prep = review_page.read_json(review_dir / 'prep.json')
    review = load_review(review_dir, prep)
    results = read_raw_files(review_dir, prep['agents'])
    prior, status = prior_findings(prep), read_followup(review_dir)
    followup_failed = bool(prior) and status is None
    findings, ids = [], set()
    for agent, raw in results.items():
        for finding in raw['findings']:
            finding, _ = located(review, prep, finding)
            other_files = {fid for fid, earlier in prior.items() if earlier['file'] != finding['file']}
            fid = unique_id(finding['id'], agent, ids | other_files)
            ids.add(fid)
            findings.append({**{key: value for key, value in finding.items() if key != 'tag'},
                             'id': fid, 'sources': [finding['tag'] if ':' in finding['tag'] else f'{agent}:{finding["tag"]}']})
    findings += drift_finding(review)
    findings += [located(review, prep, finding)[0] for finding in carried_findings(prior, status, prep, ids)]
    findings = merged(findings, pairs['--merge'], prior)
    findings = with_disagreements(with_fix_order(findings, pairs['--order']), pairs['--disagree'])
    findings.sort(key=lambda finding: SEVERITIES.index(finding['severity']))
    failed = [agent for agent, raw in results.items() if raw['error']]
    verdict = verdict_of(findings, bool(failed) or followup_failed)
    (review_dir / 'findings.json').write_text(json.dumps(findings, indent=1, ensure_ascii=False), encoding='utf-8')
    # The next round reads this. After a failed agent, it reviews every file again.
    (review_dir / 'prep.json').write_text(json.dumps({**prep, 'failed_agents': failed}, indent=1), encoding='utf-8')
    # report.md marks a finished round for review-store.sh, so it is the last file.
    (review_dir / 'report.md').write_text(report_text(review, review_dir, prep, results, findings, verdict, followup_failed), encoding='utf-8')
    print(f'VERDICT={verdict}')
    for finding in findings:
        print(f'{finding["severity"]}  {finding["id"]}  {finding["file"]}:{finding["line"]}  {finding["summary"]}'
              + (f'  ({finding["flag"]})' if finding.get('flag') else '') + ('  (from the last review)' if finding.get('carried') else ''))
        print(f'    fix: {" ".join(finding["fix"].split())}')
    shown_ids = {finding['id'] for finding in findings}
    for fid, finding in prior.items():
        if fid not in shown_ids:
            print(f'last review  {fid}  {finding["file"]}:{finding["line"]}  {finding["summary"]}  ({(status or {}).get(fid, "not checked")})')
    if followup_failed:
        print(FOLLOWUP_FAILED)
    for agent in failed:
        print(f'error of {agent}: {results[agent]["error"]}')
    print(f'REPORT_FILE={review_dir / "report.md"}')


def id_pairs(options):
    """Read the options after the folder. Return the pairs of each option, or None for a wrong call."""
    pairs = {'--merge': [], '--order': [], '--disagree': []}
    if len(options) % 2:
        return None
    for option, value in zip(options[::2], options[1::2]):
        ids = value.split('=')
        if option not in pairs or len(ids) != 2 or not all(ids):
            return None
        pairs[option].append(ids)
    return pairs


def main(argv):
    try:
        pairs = id_pairs(argv[3:]) if len(argv) >= 3 and argv[1] == 'build' else None
        if len(argv) == 4 and argv[1] == 'check':
            check(Path(argv[2]).resolve(), Path(argv[3]))
        elif pairs:
            build(Path(argv[2]).resolve(), pairs)
        else:
            print(__doc__.split('\n\n')[1], file=sys.stderr)
            return 64
    except PageError as error:
        for message in error.messages:
            print(f'error: {message}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))

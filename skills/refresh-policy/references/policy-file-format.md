# OKF concept format (v0.2)

A policy bundle is an OKF v0.2 directory tree. Each mined entry is ONE
concept `.md` file with YAML frontmatter, grouped in a role subdir. Reserved
files `index.md` (listing) and `log.md` (history) carry no `type`/`sources`.

## Concept schema

```yaml
---
type: Pitfall                 # REQUIRED. RedFlag|Pitfall|Hotspot|DomainTrap|ReviewPattern|Convention
title: <short imperative title>
status: stable                # stable | deprecated
stale_after: <YYYY-MM-DD>     # generated date + 6 months
sources:                      # >=1 REQUIRED. No source -> drop the entry.
  - resource: <PR url | commit sha | comment url>
    title: <optional label>
generated: { by: refresh-policy/<model>, at: <ISO-8601> }
verified: [ { by: human:<id>, at: <YYYY-MM-DD> } ]   # stamped on approval
---
**What:** one line.

**Why it matters:** one line.
```

## Role -> type -> directory

| Signal | type | directory |
|---|---|---|
| reverts/hotfixes/blocked-then-fixed | RedFlag | red-flags/ |
| bug clusters across >=2 PRs | Pitfall | pitfalls/ |
| high-churn files | Hotspot | hotspots/ |
| domain gotchas that caused change | DomainTrap | domain-traps/ |
| repeated reviewer asks | ReviewPattern | review-patterns/ |
| convention asks that caused change | Convention | conventions/ |

## Reader priority

`load-policy.sh` emits role dirs in this order (most merge-blocking first):
red-flags -> pitfalls -> hotspots -> domain-traps -> review-patterns ->
conventions -> index.md. The index contains `okf_version` (v0.2) and grouped
listing. It skips `status: deprecated`, flags entries past `stale_after` as
`[STALE]`, and marks each concept `[human-reviewed]` or `[machine-confirmed]`.

## Budget

The loader emits concepts until the next one would pass the character budget,
and it lists each dropped file under `Truncated for context budget`. The
budget is the loader's cap argument, else `budget:` in the `index.md`
frontmatter, else 30000. A `budget:` value that is not a positive whole number
stops the loader with exit 65.

```yaml
---
okf_version: "0.2"
budget: 40000
---
```

## Conformance

Every non-reserved `.md`: parseable frontmatter + non-empty `type` +
>=1 `sources[].resource`. See `tests/test_principle_format.sh`.

#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/_assert.sh"
SUT="$DIR/../lib/load-policy.sh"

# Build a tiny bundle: one red-flag (stale, verified), one pitfall (fresh,
# machine-confirmed), one deprecated pitfall that must be skipped.
B="$(mktemp -d)"
mkdir -p "$B/red-flags" "$B/pitfalls"

cat > "$B/red-flags/old-blocker.md" <<'EOF'
---
type: RedFlag
title: old blocker
status: stable
stale_after: 2000-01-01
sources:
  - resource: https://example.com/pr/1
verified: [ { by: human:whung, at: 2026-08-07 } ]
---
**What:** an old red flag.
EOF

cat > "$B/pitfalls/fresh-pitfall.md" <<'EOF'
---
type: Pitfall
title: fresh pitfall
status: stable
stale_after: 2999-01-01
sources:
  - resource: https://example.com/pr/2
---
**What:** a fresh pitfall.
EOF

cat > "$B/pitfalls/gone.md" <<'EOF'
---
type: Pitfall
title: gone
status: deprecated
sources:
  - resource: https://example.com/pr/3
---
**What:** should be skipped.
EOF

cat > "$B/pitfalls/no-src.md" <<'EOF'
---
type: Pitfall
title: no source pitfall
status: stable
---
**What:** should be skipped for missing sources.
EOF

cat > "$B/index.md" <<'EOF'
---
okf_version: "0.2"
---
# Overview — testrepo
Curated note lives here.
EOF

OUT="$(bash "$SUT" "$B")"

echo "Test: red-flag emitted before pitfall (priority order)"
assert "red-flag precedes pitfall" '[ "$(printf "%s" "$OUT" | grep -m1 -n "old blocker" | cut -d: -f1)" -lt "$(printf "%s" "$OUT" | grep -m1 -n "fresh pitfall" | cut -d: -f1)" ]'

echo "Test: stale entry flagged"
assert "old blocker marked STALE" 'printf "%s" "$OUT" | grep -q "old blocker \[STALE\]"'

echo "Test: header carries bundle-relative path for citation"
assert "red-flag header includes path" 'printf "%s" "$OUT" | grep -q "(red-flags/old-blocker.md)"'

echo "Test: trust tiers surfaced"
assert "red-flag human-reviewed" 'printf "%s" "$OUT" | grep -q "\[human-reviewed\]"'
assert "pitfall machine-confirmed" 'printf "%s" "$OUT" | grep -q "\[machine-confirmed\]"'

echo "Test: deprecated entry skipped"
assert "gone not emitted" '! printf "%s" "$OUT" | grep -q "should be skipped"'

echo "Test: index body emitted last"
assert "curated note present" 'printf "%s" "$OUT" | grep -q "Curated note lives here"'

echo "Test: footer reports skipped-deprecated"
assert "footer notes deprecated" 'printf "%s" "$OUT" | grep -qi "deprecated"'

echo "Test: no-sources entry skipped and labeled distinctly"
assert "no-src body not emitted" '! printf "%s" "$OUT" | grep -q "skipped for missing sources"'
assert "footer notes skipped-no-sources, not deprecated" 'printf "%s" "$OUT" | grep -q "Skipped (no sources)" && ! printf "%s" "$OUT" | grep "Skipped deprecated" | grep -q "no-src.md"'

echo "Test: footer uses the policy name"
assert "footer header renamed" 'printf "%s" "$OUT" | grep -q "^=== Policy Coverage ===$"'

echo "Test: a bundle without a budget uses the default cap"
assert "default cap is 30000" 'printf "%s" "$OUT" | grep -q "/ cap 30000$"'

echo "Test: the budget in index.md sets the cap when no cap argument is given"
G="$(mktemp -d)"
mkdir -p "$G/pitfalls"
for n in 1 2 3; do
  printf -- '---\ntype: Pitfall\ntitle: pitfall %s\nsources:\n  - resource: https://example.com/pr/%s\n---\n%s\n' \
    "$n" "$n" "$(printf 'x%.0s' $(seq 1 400))" > "$G/pitfalls/p$n.md"
done
printf -- '---\nokf_version: "0.2"\nbudget: 1000\n---\n# Overview\n' > "$G/index.md"
GOUT="$(bash "$SUT" "$G")"
assert "footer names the index budget" 'printf "%s" "$GOUT" | grep -q "/ cap 1000$"'
assert "entries past the index budget are truncated" 'printf "%s" "$GOUT" | grep -q "^Truncated for context budget"'
GARG="$(bash "$SUT" "$G" 99999)"
assert "a cap argument wins over the index budget" 'printf "%s" "$GARG" | grep -q "/ cap 99999$" && ! printf "%s" "$GARG" | grep -q "^Truncated"'
printf -- '---\nokf_version: "0.2"\nbudget: lots\n---\n# Overview\n' > "$G/index.md"
GERR="$(bash "$SUT" "$G" 2>&1 >/dev/null)" && GEXIT=0 || GEXIT=$?
assert "a budget that is not a positive integer fails with exit 65" '[ "$GEXIT" -eq 65 ]'
assert "the failure names the budget value" 'printf "%s" "$GERR" | grep -q "budget: lots"'
rm -rf "$G"

echo "Test: bundle with no concepts (Review Focus 4)"
E="$(mktemp -d)"
printf -- '---\nokf_version: "0.2"\n---\n# Overview — empty\n' > "$E/index.md"
EOUT="$(bash "$SUT" "$E")"
assert "empty bundle includes only index.md" 'printf "%s" "$EOUT" | grep -q "^Included (1): index.md$"'
rm -rf "$E"

rm -rf "$B"
finish

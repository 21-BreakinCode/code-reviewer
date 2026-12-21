#!/usr/bin/env bash
# The impact map of a PR for /code-reviewer:walkthrough.
# Usage: pr-impact.sh <repo> <base> <head>
#
# Prints tab-separated lines:
#   merge_base: <sha>
#   file	<status A|M|D|T>	<added>	<removed>	<code|test|doc|config>	<path>
#   reference	<changed path>	<path outside the diff at the head that names it>
#   reference_more	<changed path>	<count of references past the cap>
# Code is named by its stem, as an import names a module. Other files are named by their full file name.
# The reference lines are a starting point: a name can mean something else.
set -euo pipefail

MAX_REFERENCES_PER_FILE=20
EXIT_USAGE=64
EXIT_BAD_REF=65

if [ "$#" -ne 3 ]; then
  echo "usage: pr-impact.sh <repo> <base> <head>" >&2
  exit "$EXIT_USAGE"
fi
repo="$1"
base="$2"
head="$3"

for ref in "$base" "$head"; do
  if ! git -C "$repo" rev-parse --verify --quiet "$ref^{commit}" >/dev/null; then
    echo "error: git cannot read the ref $ref in $repo" >&2
    exit "$EXIT_BAD_REF"
  fi
done
head_sha="$(git -C "$repo" rev-parse "$head^{commit}")"
merge_base="$(git -C "$repo" merge-base "$base" "$head_sha")"
echo "merge_base: $merge_base"

kind_of() {
  local path="$1" name="${1##*/}"
  case "$path" in
    test/* | tests/* | spec/* | */test/* | */tests/* | */spec/* | */__tests__/*) echo test; return ;;
  esac
  case "$name" in
    test_* | *_test.* | *.test.* | *.spec.*) echo test; return ;;
    *.md | *.txt | *.rst | *.adoc) echo doc; return ;;
    *.yml | *.yaml | *.json | *.toml | *.ini | *.cfg | *.conf | Dockerfile | Makefile) echo config; return ;;
  esac
  case "$path" in
    docs/* | doc/*) echo doc ;;
    .github/*) echo config ;;
    *) echo code ;;
  esac
}

# A rename shows as a delete and an add, so the callers of the old name show up too.
# Both lists come from one diff, so their lines are in the same path order.
changed_paths=()
while IFS="$(printf '\t')" read -r added removed path status _; do
  printf 'file\t%s\t%s\t%s\t%s\t%s\n' "$status" "$added" "$removed" "$(kind_of "$path")" "$path"
  changed_paths+=("$path")
done < <(paste \
  <(git -C "$repo" diff --no-renames --numstat "$merge_base" "$head_sha") \
  <(git -C "$repo" diff --no-renames --name-status "$merge_base" "$head_sha"))

[ "${#changed_paths[@]}" -gt 0 ] || exit 0
outside_the_diff=()
for path in "${changed_paths[@]}"; do
  outside_the_diff+=(":(exclude,literal)$path")
done

for path in "${changed_paths[@]}"; do
  name="${path##*/}"
  search_name="$name"
  [ "$(kind_of "$path")" != code ] || search_name="${name%.*}"
  [ -n "$search_name" ] || continue
  references="$(git -C "$repo" grep -l -I -w -F -e "$search_name" "$head_sha" -- . "${outside_the_diff[@]}" | sed "s|^$head_sha:||" || true)"
  [ -n "$references" ] || continue
  count="$(wc -l <<<"$references" | tr -d ' ')"
  head -n "$MAX_REFERENCES_PER_FILE" <<<"$references" | while IFS= read -r reference; do
    printf 'reference\t%s\t%s\n' "$path" "$reference"
  done
  if [ "$count" -gt "$MAX_REFERENCES_PER_FILE" ]; then
    printf 'reference_more\t%s\t%s\n' "$path" "$((count - MAX_REFERENCES_PER_FILE))"
  fi
done

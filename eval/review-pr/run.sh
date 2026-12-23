#!/usr/bin/env bash
# Eval of the finding step of a review. See EVAL.md. Usage: eval/review-pr/run.sh --help
exec python3 "$(dirname "${BASH_SOURCE[0]}")/run.py" "$@"

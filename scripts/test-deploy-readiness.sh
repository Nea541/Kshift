#!/bin/zsh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
python3 -m unittest discover -s deploy/tests -p 'test_*.py' -v
zsh deploy/tests/test_lib.sh

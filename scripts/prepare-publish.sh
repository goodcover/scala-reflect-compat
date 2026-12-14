#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

ARTIFACTS="${1:?usage: prepare-publish.sh <artifact directory>}"
[[ "$ARTIFACTS" == /* ]] || { echo 'Use an absolute artifact directory' >&2; exit 2; }
[[ "$REVISION" =~ ^[0-9a-f]{40}$ ]] || exit 2
[[ "$(git rev-parse HEAD)" == "$REVISION" ]] || exit 2

if [[ "$EVENT_TYPE" == push ]]; then
  [[ "$TARGET_BRANCH" == master || "$TARGET_BRANCH" == refs/heads/master ]] || exit 2
elif [[ "$EVENT_TYPE" != pull_request && "$EVENT_TYPE" != manual-snapshot ]]; then
  exit 2
fi
[[ ! -e "$ARTIFACTS/maven" ]] || { echo 'Artifact directory must be empty' >&2; exit 2; }

python3 -B -m unittest discover -s scripts -p 'test_publish.py'
./scripts/build.sh "$ARTIFACTS"
./scripts/test.sh "$ARTIFACTS"
python3 scripts/publish.py "$ARTIFACTS" --prepare
cp scripts/publish.py "$ARTIFACTS/publish.py"

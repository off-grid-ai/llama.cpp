#!/usr/bin/env bash
# Bring upstream llama.cpp into the Off Grid AI fork: merge the newest bNNNN tag, build, test, and with
# --push publish the branch, tag it bNNNN-ogaiN and start the release workflow.
# Run in a clean checkout of the `ogai` branch. Stops, changing nothing upstream, on a conflict or a failed test.
#   scripts/ogai-upstream.sh [--push]
set -euo pipefail
cd "$(dirname "$0")/.."
PUSH="${1:-}"
FORK=https://github.com/off-grid-ai/llama.cpp
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo 'Commit or discard local changes first' >&2; exit 1; }

git fetch --quiet --tags https://github.com/ggml-org/llama.cpp master
TAG=$(git tag --list 'b[0-9]*' --sort=-v:refname | awk '/^b[0-9]+$/ && !tag { tag = $0 } END { print tag }')
if git merge-base --is-ancestor "$TAG" HEAD; then echo "Already on $TAG"; exit 0; fi
echo "Merging $TAG"
if ! git merge --no-edit "$TAG"; then
  echo 'Conflicts, to resolve by hand:' >&2; git diff --name-only --diff-filter=U >&2
  git merge --abort; exit 1
fi

cmake -B build-ogai-check -DCMAKE_BUILD_TYPE=Release -DLLAMA_BUILD_TESTS=ON > /dev/null
cmake --build build-ogai-check -j "${JOBS:-$(nproc)}" --target test-quantize-fns test-quantize-perf test-backend-ops llama-server
build-ogai-check/bin/test-quantize-fns
build-ogai-check/bin/test-backend-ops test -b CPU -o MUL_MAT

N=1; while git ls-remote --exit-code --tags "$FORK" "$TAG-ogai$N" > /dev/null; do N=$((N + 1)); done
NEW="$TAG-ogai$N"
if [ "$PUSH" != --push ]; then echo "Merged and tested. Publish with: git push, tag $NEW, ogai-release.yml"; exit 0; fi
git push "$(git remote get-url ogai)" HEAD:ogai
git tag "$NEW"; git push "$(git remote get-url ogai)" "$NEW"
gh workflow run ogai-release.yml -R off-grid-ai/llama.cpp --ref ogai -f tag="$NEW"
echo "Releasing $NEW"

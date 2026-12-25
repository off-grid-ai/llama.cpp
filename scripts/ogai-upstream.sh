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
released() { gh release list -R off-grid-ai/llama.cpp --limit 50 --json tagName -q '.[].tagName' | grep -q "^$TAG-ogai"; }
if git merge-base --is-ancestor "$TAG" HEAD && released; then echo "Already on $TAG, released"; exit 0; fi
echo "Merging $TAG"
START=$(git rev-parse HEAD)
if ! git merge --no-edit "$TAG"; then
  echo 'Conflicts, to resolve by hand:' >&2; git diff --name-only --diff-filter=U >&2
  git merge --abort; exit 1
fi

# A failed build or test undoes the local merge, so the next run tries again instead of calling it done.
trap 'echo "Build or test failed on $TAG: merge undone, nothing published" >&2; git reset --quiet --hard "$START"' ERR
cmake -B build-ogai-check -DCMAKE_BUILD_TYPE=Release -DLLAMA_BUILD_TESTS=ON > /dev/null
cmake --build build-ogai-check -j "${JOBS:-$(nproc)}" --target test-quantize-fns test-quantize-perf test-backend-ops test-nvq2 llama-server
build-ogai-check/bin/test-quantize-fns
build-ogai-check/bin/test-nvq2
build-ogai-check/bin/test-backend-ops test -b CPU -o MUL_MAT
# The caller's own check (the nightly job: every engine built on this ggml, each doing one real job).
if [ -n "${OGAI_EXTRA_CHECK:-}" ]; then ENGINE_SRC="$PWD" "$OGAI_EXTRA_CHECK"; fi
trap - ERR

N=1; while git ls-remote --exit-code --tags "$FORK" "$TAG-ogai$N" > /dev/null; do N=$((N + 1)); done
NEW="$TAG-ogai$N"
if [ "$PUSH" != --push ]; then echo "Merged and tested. Publish with: git push, tag $NEW, ogai-release.yml"; exit 0; fi
git push "$(git remote get-url ogai)" HEAD:ogai
git tag "$NEW"; git push "$(git remote get-url ogai)" "$NEW"
gh workflow run ogai-release.yml -R off-grid-ai/llama.cpp --ref ogai -f tag="$NEW"
echo "Releasing $NEW"

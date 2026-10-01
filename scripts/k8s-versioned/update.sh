#!/bin/bash
# Copyright © 2026 Apple Inc. and the container project authors.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#   https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Prepare a reviewable upstream merge. Never rewrite or push branch history.
set -euo pipefail
repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$repo_root"
if [[ $# != 1 || ! $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf 'Usage: bash scripts/k8s-versioned/update.sh RELEASE_TAG (for example 1.5.0)\n' >&2
    exit 1
fi
version=$1
if [[ $(git branch --show-current) != k8s-versioned || -n $(git status --porcelain) ]]; then
    printf 'Start from a clean k8s-versioned branch, including untracked files.\n' >&2
    exit 1
fi
if ! git remote get-url upstream >/dev/null 2>&1; then
    git remote add upstream https://github.com/apple/container.git
fi
upstream_url=$(git remote get-url upstream)
case "$upstream_url" in
    https://github.com/apple/container|https://github.com/apple/container.git|git@github.com:apple/container.git) ;;
    *) printf 'Unexpected upstream remote: %s\n' "$upstream_url" >&2; exit 1 ;;
esac
git fetch upstream "refs/tags/$version:refs/tags/$version"
if git merge-base --is-ancestor "$version" HEAD; then
    printf 'Release %s is already an ancestor of this branch.\n' "$version"
    exit 0
fi
backup="codex/k8s-versioned-before-${version}-$(date -u +%Y%m%dT%H%M%SZ)"
git branch "$backup"
printf 'Recovery branch: %s\nReview: https://github.com/apple/container/releases/tag/%s\n' "$backup" "$version"
if ! git merge --no-commit --no-ff "$version"; then
    printf 'Resolve the merge using docs/k8s-versioned.md, then set scripts/k8s-versioned/upstream-version to %s.\n' "$version" >&2
    exit 1
fi
printf '%s\n' "$version" > scripts/k8s-versioned/upstream-version
printf 'Merge prepared, not committed. Follow docs/k8s-versioned.md: review, test, install, validate, commit and push.\n'

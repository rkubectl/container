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

# Exercise the host's build plugins and retain a short-named native test image.
set -euo pipefail
repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$repo_root"
if [[ $# != 0 ]]; then
    printf 'Usage: bash scripts/k8s-versioned/build-smoke.sh\n' >&2
    if [[ $# == 1 && $1 == --help ]]; then exit 0; fi
    exit 2
fi
for tool in container jq; do command -v "$tool" >/dev/null; done
upstream_version=$(< scripts/k8s-versioned/upstream-version)
client_version=$(container --version | awk '{print $4}')
server_version=$(container system status | awk '$1 == "server.version" {print $2}')
[[ "$client_version" == "$upstream_version" && "$server_version" == "$upstream_version" ]] || { printf 'Expected Container CLI/server %s, found %s/%s\n' "$upstream_version" "$client_version" "$server_version" >&2; exit 1; }
rosetta=$(container system property list | awk '/^\[/{in_build=($0=="[build]")} in_build && $1=="rosetta" {print $3}')
[[ "$rosetta" == false ]] || { printf 'Native build requires build.rosetta=false; no settings were changed.\n' >&2; exit 1; }
builder_snapshot() { container list --all --format json | jq -c '[.[] | select(.id == "buildkit")]'; }
initial_state=$(builder_snapshot | jq -r 'if length == 0 then "missing" else .[0].status.state end')
assert_native_builder() {
    builder_snapshot | jq -e 'length == 1 and (.[0].configuration | .rosetta == false and .platform.os == "linux" and .platform.architecture == "arm64")' >/dev/null
}
if [[ "$initial_state" != missing ]]; then assert_native_builder; fi
cleanup() {
    local result=$?
    trap - EXIT
    set +e
    if [[ "$initial_state" != running && $(builder_snapshot | jq -r '.[0].status.state') == running ]]; then
        container builder stop || result=1
    fi
    exit "$result"
}
trap cleanup EXIT
image=k8s-versioned-validation:local
container build --platform linux/arm64 --progress plain --tag "$image" scripts/k8s-versioned/build-context
assert_native_builder
container run --rm --arch arm64 "$image" sh -ec \
    'test "$(uname -m)" = aarch64 && test "$(cat /usr/local/share/k8s-versioned-marker)" = k8s-versioned-ok'
printf 'PASS Container %s: native build/COPY/RUN and execution of %s.\n' "$upstream_version" "$image"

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

# Send SIGTERM only to the CLI child started here; prove guest trap delivery.
set -euo pipefail
repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$repo_root"
if [[ $# != 0 ]]; then
    printf 'Usage: bash scripts/k8s-versioned/signal-smoke.sh (run build-smoke.sh first)\n' >&2
    if [[ $# == 1 && $1 == --help ]]; then exit 0; fi
    exit 2
fi
for tool in container jq; do command -v "$tool" >/dev/null; done
upstream_version=$(< scripts/k8s-versioned/upstream-version)
client_version=$(container --version | awk '{print $4}')
server_version=$(container system status | awk '$1 == "server.version" {print $2}')
[[ "$client_version" == "$upstream_version" && "$server_version" == "$upstream_version" ]] || { printf 'Container CLI/server must match %s.\n' "$upstream_version" >&2; exit 1; }
profile="cluster-signal-$$"
snapshot() { container list --all --format json | jq -c --arg id "$profile" '[.[] | select(.id == $id)]'; }
snapshot | jq -e 'length == 0' >/dev/null
signal_tmp=$(mktemp -d -t cluster-signal)
client_pid=""
cleanup() {
    local result=$?
    trap - EXIT
    set +e
    if [[ -n "$client_pid" ]] && kill -0 "$client_pid" 2>/dev/null; then
        kill -KILL "$client_pid" 2>/dev/null
        wait "$client_pid" 2>/dev/null
    fi
    if [[ $(snapshot | jq -r '.[0].status.state') == running ]]; then container stop "$profile" || result=1; fi
    if [[ $result != 0 ]]; then cat "$signal_tmp/client.log" >&2; fi
    rm -f "$signal_tmp/client.log"
    rmdir "$signal_tmp"
    exit "$result"
}
trap cleanup EXIT
container run --rm --arch arm64 --name "$profile" k8s-versioned-validation:local \
    sh -ec 'trap "echo cluster-signal-forwarded; exit 42" TERM; touch /tmp/cluster-signal-ready; while :; do sleep 1; done' \
    > "$signal_tmp/client.log" 2>&1 &
client_pid=$!
ready=false
for attempt in $(seq 1 60); do
    if container exec "$profile" test -f /tmp/cluster-signal-ready >/dev/null 2>&1; then ready=true; break; fi
    sleep 1
done
[[ "$ready" == true ]] || { printf 'Signal probe did not become ready.\n' >&2; exit 1; }
snapshot | jq -e 'length == 1 and (.[0].configuration | .platform.architecture == "arm64" and .rosetta == false)' >/dev/null
kill -TERM "$client_pid"
for attempt in $(seq 1 30); do
    if ! kill -0 "$client_pid" 2>/dev/null; then break; fi
    sleep 1
done
if kill -0 "$client_pid" 2>/dev/null; then printf 'Signal-forwarding client did not exit.\n' >&2; exit 1; fi
set +e
wait "$client_pid"
result=$?
set -e
client_pid=""
[[ $result == 42 ]] || { printf 'Expected guest trap exit 42, found %s.\n' "$result" >&2; exit 1; }
grep -q '^cluster-signal-forwarded$' "$signal_tmp/client.log"
printf 'PASS Container %s: CLI SIGTERM reached the native guest trap (exit 42).\n' "$upstream_version"

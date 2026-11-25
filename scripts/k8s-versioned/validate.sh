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

# Opt-in: creates/reuses two development profiles and exercises real restarts.
# No DRA checkout or shared host kubeconfig is needed. See docs/k8s-versioned.md.
set -euo pipefail
repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$repo_root"
helper_command=${K8S_VERSIONED_COMMAND:-cluster-versioned}
[[ "$helper_command" == cluster-versioned || "$helper_command" == k8s-versioned ]] || { printf 'Unsupported helper command: %s\n' "$helper_command" >&2; exit 2; }
validation_version=both
if [[ $# != 0 ]]; then
    if [[ $# != 2 || $1 != --kubernetes-version || ( $2 != v1.36.1 && $2 != v1.36.4 && $2 != v1.37.0 ) ]]; then
        printf 'Usage: bash scripts/k8s-versioned/validate.sh [--kubernetes-version v1.36.1|v1.36.4|v1.37.0]\n' >&2
        exit 2
    fi
    validation_version=$2
fi
for tool in container kubectl jq; do command -v "$tool" >/dev/null; done
upstream_version=$(< scripts/k8s-versioned/upstream-version)
client_version=$(container --version | awk '{print $4}')
server_version=$(container system status | awk '$1 == "server.version" {print $2}')
[[ "$client_version" == "$upstream_version" && "$server_version" == "$upstream_version" ]] || { printf 'Expected Container CLI/server %s, found %s/%s\n' "$upstream_version" "$client_version" "$server_version" >&2; exit 1; }
helper_version=$(container "$helper_command" --version | awk '{print $3}')
[[ "$helper_version" == "${upstream_version}-k8s-versioned" ]] || { printf 'Rebuild helper for Container %s; found %s\n' "$upstream_version" "$helper_version" >&2; exit 1; }
container "$helper_command" start --help >/dev/null
version136=v1.36.4
default_profile136=k8s-versioned-validation-1364
if [[ "$validation_version" == v1.36.1 ]]; then
    version136=v1.36.1
    default_profile136=k8s-versioned-validation-136
fi
profile136=${K8S_VERSIONED_V136_CLUSTER:-$default_profile136}
profile137=${K8S_VERSIONED_V137_CLUSTER:-k8s-versioned-validation-137}
[[ "$profile136" != "$profile137" ]] || { printf 'Profile names must differ.\n' >&2; exit 1; }
ns=k8s-versioned-validation
image=docker.io/library/busybox:1.36.1
# A short name exercises CRI normalization, including locally built image names.
probe_image=${K8S_VERSIONED_PROBE_IMAGE:-busybox:1.36.1}

snapshot() {
    container "$helper_command" list --format json | jq -c --arg id "$1" '[.[] | select(.id == $id)]'
}
state() { snapshot "$1" | jq -r 'if length == 0 then "missing" else .[0].status.state end'; }
assert_native() {
    snapshot "$1" | jq -e 'length == 1 and (.[0].configuration |
        .rosetta == false and .platform.os == "linux" and .platform.architecture == "arm64" and
        (.labels["com.apple.container.plugin"] == "cluster" or .labels["com.apple.container.plugin"] == "k8s" or .labels["com.apple.container.plugin"] == "rosettaless-k8s") and
        .labels["com.apple.container.resource.role"] == "control-plane,worker")' >/dev/null
}
stop_profile() {
    if [[ $(state "$1") == running ]]; then container "$helper_command" stop --name "$1"; fi
}
# Never stop an unrelated running Kubernetes profile to make room for a test.
other_running=$(container "$helper_command" list --format json | jq -r --arg p136 "$profile136" --arg p137 "$profile137" '
    .[] | select(.status.state == "running" and .id != $p136 and .id != $p137) |
    select(.configuration.labels["com.apple.container.plugin"] == "cluster" or .configuration.labels["com.apple.container.plugin"] == "k8s" or .configuration.labels["com.apple.container.plugin"] == "rosettaless-k8s") | .id')
[[ -z "$other_running" ]] || { printf 'Stop unrelated Kubernetes profiles explicitly before validation: %s\n' "$other_running" >&2; exit 1; }
initial136=$(state "$profile136")
initial137=$(state "$profile137")
for profile in "$profile136" "$profile137"; do
    if [[ $(state "$profile") != missing ]]; then assert_native "$profile"; fi
done
validation_tmp=$(mktemp -d -t k8s-versioned-validation)
export KUBECONFIG="$validation_tmp/kubeconfig"
cleanup() {
    local result=$?
    local restore_result=0
    trap - EXIT
    set +e
    stop_profile "$profile137" || restore_result=1
    stop_profile "$profile136" || restore_result=1
    if [[ "$initial136" == running ]]; then container "$helper_command" start --name "$profile136" || restore_result=1; fi
    if [[ "$initial137" == running ]]; then container "$helper_command" start --name "$profile137" || restore_result=1; fi
    rm -f "$validation_tmp/kubeconfig"
    rmdir "$validation_tmp"
    if [[ $result == 0 && $restore_result != 0 ]]; then result=1; fi
    exit "$result"
}
trap cleanup EXIT
container image pull --platform linux/arm64 "$image"

kube() { kubectl --context "$active_profile" --request-timeout=190s "$@"; }
check_network() {
    local probe="restart-probe-$(date -u +%s)-$RANDOM"
    kube -n "$ns" run "$probe" --image="$probe_image" --image-pull-policy=Never --restart=Never \
        --overrides='{"spec":{"activeDeadlineSeconds":75}}' \
        --command -- sh -ec '
            for attempt in $(seq 1 30); do
                if [ "$(wget -T 2 -qO- http://restart-server.k8s-versioned-validation.svc.cluster.local:8080)" = k8s-versioned-ok ]; then exit 0; fi
                sleep 2
            done
            exit 1'
    if ! kube -n "$ns" wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$probe" --timeout=90s; then
        kube -n "$ns" logs "$probe" || true
        return 1
    fi
    kube -n "$ns" delete "pod/$probe" --wait=true
}
check_profile() {
    local profile=$1 expected=$2 other=$3
    local marker_uid current_uid actual cycle patch
    active_profile=$profile
    stop_profile "$other"
    if [[ $(state "$profile") == missing ]]; then
        container "$helper_command" create --name "$profile" --kubernetes-version "$expected" --cpus 2 --memory 4g
    fi
    assert_native "$profile"
    container "$helper_command" start --name "$profile"
    actual=$(kube version -o json | jq -r '.serverVersion.gitVersion')
    [[ "$actual" == "$expected" ]] || { printf '%s: expected %s, found %s\n' "$profile" "$expected" "$actual" >&2; exit 1; }
    container "$helper_command" load-image --name "$profile" "$image"
    container "$helper_command" load-image --name "$profile" "$probe_image"
    kube apply -f scripts/k8s-versioned/workload.yaml
    if ! kube -n "$ns" get configmap restart-marker >/dev/null 2>&1; then
        kube -n "$ns" create configmap restart-marker --from-literal=purpose=preserve-cluster-across-restarts
    fi
    marker_uid=$(kube -n "$ns" get configmap restart-marker -o jsonpath='{.metadata.uid}')
    kube -n "$ns" rollout status deployment/restart-server --timeout=180s
    check_network
    for cycle in 1 2; do
        if [[ $cycle == 2 ]]; then
            # Force the stale-endpoint case even if the VM gets the same IP.
            patch=$(kube -n kube-system get configmap kube-proxy -o json | jq -ce '
                {metadata: {resourceVersion: .metadata.resourceVersion}, data: {"kubeconfig.conf":
                (.data["kubeconfig.conf"] | sub("https://[0-9.]+:6443"; "https://192.0.2.1:6443"))}}')
            kube -n kube-system patch configmap kube-proxy --type=merge -p "$patch"
        fi
        stop_profile "$profile"
        container "$helper_command" start --name "$profile"
        assert_native "$profile"
        actual=$(kube version -o json | jq -r '.serverVersion.gitVersion')
        [[ "$actual" == "$expected" ]]
        current_uid=$(kube -n "$ns" get configmap restart-marker -o jsonpath='{.metadata.uid}')
        [[ "$current_uid" == "$marker_uid" ]] || { printf 'Cluster marker changed across restart.\n' >&2; exit 1; }
        kube -n "$ns" rollout status deployment/restart-server --timeout=180s
        check_network
        printf 'PASS %s %s restart cycle %s: native, persistent marker, DNS and Service traffic\n' "$profile" "$expected" "$cycle"
    done
    # An already-running start must also succeed without recreating the cluster.
    container "$helper_command" start --name "$profile"
    stop_profile "$profile"
}
if [[ "$validation_version" == both || "$validation_version" == "$version136" ]]; then
    check_profile "$profile136" "$version136" "$profile137"
fi
if [[ "$validation_version" == both || "$validation_version" == v1.37.0 ]]; then
    check_profile "$profile137" v1.37.0 "$profile136"
fi
printf 'PASS Container %s (%s): image loading, two restart cycles per selected profile, stale-endpoint recovery and idempotent start.\n' "$upstream_version" "$validation_version"

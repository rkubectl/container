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

set -euo pipefail
repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$repo_root"
upstream_version=$(< scripts/k8s-versioned/upstream-version)
for tool in swift brew container codesign; do command -v "$tool" >/dev/null; done
installed_version=$(container --version | awk '{print $4}')
server_version=$(container system status | awk '$1 == "server.version" {print $2}')
if [[ "$installed_version" != "$upstream_version" || "$server_version" != "$upstream_version" ]]; then
    printf 'Expected Container CLI and running server %s; found CLI %s, server %s. Upgrade/restart the host runtime separately.\n' \
        "$upstream_version" "$installed_version" "$server_version" >&2
    exit 1
fi
export RELEASE_VERSION="${upstream_version}-k8s-versioned"
export GIT_COMMIT
GIT_COMMIT=$(git rev-parse HEAD)
swift build -c release --force-resolved-versions --product k8s
build_bin=$(swift build -c release --force-resolved-versions --show-bin-path)
plugin_root="$(brew --prefix container)/libexec/container-plugins/k8s-versioned"
mkdir -p "$plugin_root/bin" "$plugin_root/resources"
install -m 755 "$build_bin/k8s" "$plugin_root/bin/k8s-versioned"
install -m 644 Sources/Plugins/K8s/config.toml "$plugin_root/config.toml"
install -m 644 Sources/Plugins/K8s/Resources/kindnet.yaml "$plugin_root/resources/kindnet.yaml"
codesign --force --sign - --timestamp=none "$plugin_root/bin/k8s-versioned"
container k8s-versioned --version
container k8s-versioned start --help
printf 'Installed %s (source %s).\n' "$plugin_root" "$GIT_COMMIT"

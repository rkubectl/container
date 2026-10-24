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
swift build -c release --force-resolved-versions --product cluster
build_bin=$(swift build -c release --force-resolved-versions --show-bin-path)
plugins_root="$(brew --prefix container)/libexec/container-plugins"
plugin_root="$plugins_root/cluster-versioned"
alias_root="$plugins_root/k8s-versioned"
staging_root=$(mktemp -d "$plugins_root/.cluster-versioned-stage.XXXXXX")
mkdir -p "$staging_root/bin" "$staging_root/resources"
install -m 755 "$build_bin/cluster" "$staging_root/bin/cluster-versioned"
install -m 644 Sources/Plugins/Cluster/config.toml "$staging_root/config.toml"
install -m 644 Sources/Plugins/Cluster/Resources/kindnet.yaml "$staging_root/resources/kindnet.yaml"
ln -s cluster-versioned "$staging_root/bin/k8s-versioned"
codesign --force --sign - --timestamp=none "$staging_root/bin/cluster-versioned"
codesign --verify --strict "$staging_root/bin/cluster-versioned"
# Preserve previous extensions outside the Homebrew Cellar before replacing
# our command. Never touch bundled cluster. Backups are git-ignored.
backup_parent="$repo_root/.local/cluster-plugin-backups"
mkdir -p "$backup_parent"
backup_root=$(mktemp -d "$backup_parent/${upstream_version}.XXXXXX")
if [[ -e "$plugin_root" || -L "$plugin_root" ]]; then mv "$plugin_root" "$backup_root/cluster-versioned"; fi
if [[ -e "$alias_root" || -L "$alias_root" ]]; then
    if [[ ! -L "$alias_root" || $(readlink "$alias_root") != cluster-versioned ]]; then
        mv "$alias_root" "$backup_root/k8s-versioned"
    fi
fi
mv "$staging_root" "$plugin_root"
if [[ ! -L "$alias_root" ]]; then ln -s cluster-versioned "$alias_root"; fi
primary_version=$(container cluster-versioned --version)
alias_version=$(container k8s-versioned --version)
[[ "$primary_version" == "$alias_version" ]] || { printf 'Primary and alias versions differ.\n' >&2; exit 1; }
printf '%s\n' "$primary_version"
container cluster-versioned start --help
container k8s-versioned --version
container k8s-versioned start --help
printf 'Installed %s (source %s); legacy alias %s.\nPreserved previous plugins at %s.\n' "$plugin_root" "$GIT_COMMIT" "$alias_root" "$backup_root"

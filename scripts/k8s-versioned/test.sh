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
test_flags=()
# The swiftbuild backend can miss TestingMacros with standalone CLT.
# Load the installed library explicitly; no global toolchain change is needed.
swift_bin=$(xcrun --find swift)
testing_macros="$(dirname -- "$swift_bin")/../lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ $(xcode-select -p) == /Library/Developer/CommandLineTools && -f "$testing_macros" ]]; then
    testing_macros="$(CDPATH= cd -- "$(dirname -- "$testing_macros")" && pwd)/libTestingMacros.dylib"
    test_flags=(-Xswiftc -load-plugin-library -Xswiftc "$testing_macros")
fi
swift test -c release --force-resolved-versions --filter 'ClusterPluginTests|ContainerAPIClientTests' ${test_flags[@]+"${test_flags[@]}"}

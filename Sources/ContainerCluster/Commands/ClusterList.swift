//===----------------------------------------------------------------------===//
// Copyright © 2026 Apple Inc. and the container project authors.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//   https://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//===----------------------------------------------------------------------===//

import ArgumentParser
import ContainerAPIClient
import ContainerLog
import ContainerResource
import Logging

// `ListFormat` lives in `ContainerResource`, which doesn't depend on ArgumentParser.
// ArgumentParser provides a free `init?(argument:)` for `RawRepresentable where RawValue == String`.
extension ListFormat: ExpressibleByArgument {}

public struct ClusterList: AsyncParsableCommand {
    public init() {}

    public static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "List clusters",
        aliases: ["ls"]
    )

    @Option(name: .long, help: "Format of the output")
    var format: ListFormat = .table

    @Flag(name: .shortAndLong, help: "Only output node names")
    var quiet = false

    public func run() async throws {
        LoggingSystem.bootstrap { _ in StderrLogHandler() }

        let client = ContainerClient()
        var snapshots: [ContainerSnapshot] = []
        for pluginName in [ClusterHelper.pluginName, "k8s", "rosettaless-k8s"] {
            snapshots += try await client.list(filters: ContainerListFilters().withPlugin(pluginName))
        }
        let rows = ClusterHelper.buildClusterRows(from: snapshots)
        let containers = snapshots.map { ManagedContainer($0) }
        try Output.render(payload: containers, format: format) {
            if quiet { return rows.map(\.quietValue).joined(separator: "\n") }
            return ClusterHelper.renderTable(rows)
        }
    }

}

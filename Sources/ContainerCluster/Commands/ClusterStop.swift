// Copyright © 2026 Apple Inc. and the container project authors.
// Licensed under the Apache License, Version 2.0.
import ArgumentParser
import ContainerAPIClient
import ContainerResource
import Logging

public struct ClusterStop: AsyncParsableCommand {
    public init() {}
    public static let configuration = CommandConfiguration(
        commandName: "stop", abstract: "Stop a pinned native single-node development cluster")

    @Option(name: .long, help: "Cluster name")
    var name: String = ClusterHelper.defaultName

    public func run() async throws {
        let client = ContainerClient()
        let snapshot = try await client.get(id: name)
        _ = try ClusterHelper.validateRestartConfiguration(snapshot.configuration)
        if snapshot.status == .running { try await client.stop(id: name) }
        print(name)
    }
}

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

import ContainerAPIClient
import ContainerResource
import ContainerizationError
import Foundation
import Logging
import Yams

extension ClusterHelper {
    /// Upstream removed general restart support. This fork supports only the
    /// native, digest-pinned, single-node profiles validated in this repository.
    static func validateRestartConfiguration(_ config: ContainerConfiguration) throws -> String {
        guard ownsCluster(pluginLabel: config.labels[ResourceLabelKeys.plugin]),
            Set((config.labels[ResourceLabelKeys.role] ?? "").split(separator: ",").map(String.init))
                == Set([controlPlaneRoleName, workerRoleName]),
            config.platform.os == "linux", config.platform.architecture == "arm64", !config.rosetta,
            config.image.reference.hasPrefix("docker.io/kindest/node@sha256:")
                || config.image.reference.hasPrefix("docker.io/kindest/node:v")
        else {
            throw ContainerizationError(.invalidArgument, message: "restart requires a native single-node k8s-versioned profile with rosetta=false")
        }
        for (version, image) in supportedNodeImages {
            if image.split(separator: "@").last.map(String.init) == config.image.digest {
                return version
            }
        }
        throw ContainerizationError(.invalidArgument, message: "restart requires a supported pinned node-image digest; see docs/k8s-versioned.md")
    }

    struct RestartNodeList: Decodable {
        struct Node: Decodable {
            struct Metadata: Decodable { let name: String }
            struct Status: Decodable {
                struct Address: Decodable {
                    let type: String
                    let address: String
                }
                struct Condition: Decodable {
                    let type: String
                    let status: String
                }
                let addresses: [Address]
                let conditions: [Condition]
            }
            let metadata: Metadata
            let status: Status
        }
        let items: [Node]
    }

    /// Require current node status, rather than accepting a persisted Ready
    /// condition while kind's entrypoint is still updating its IP addresses.
    static func restartedNodeMatches(_ json: String, containerId: String, address: String) throws -> Bool {
        let nodes = try JSONDecoder().decode(RestartNodeList.self, from: Data(json.utf8))
        guard nodes.items.count == 1, let node = nodes.items.first, node.metadata.name == containerId else {
            throw ContainerizationError(.invalidArgument, message: "restart supports exactly one node named \(containerId)")
        }
        return node.status.addresses.contains { $0.type == "InternalIP" && $0.address == address }
            && node.status.conditions.contains { $0.type == "Ready" && $0.status == "True" }
    }

    /// Legacy kind entrypoints omit admin.conf; 1.6.0's entrypoint updates it.
    /// Keep an idempotent repair for both without replacing kubeadm credentials.
    static func restartedAdminArguments(_ config: KubeConfig, address: String) throws -> [String] {
        guard config.clusters.count == 1, config.clusters.first?.name == "kubernetes" else {
            throw ContainerizationError(.invalidArgument, message: "unexpected admin.conf cluster shape; refusing restart repair")
        }
        return ["--kubeconfig", kubeconfigPath, "config", "set-cluster", "kubernetes", "--server", "https://\(address):6443"]
    }

    /// Patch only kube-proxy's kubeconfig, with a resourceVersion precondition.
    /// Return nil if the endpoint is already current, so repeated starts avoid a rollout.
    static func kubeProxyRestartPatch(_ json: String, address: String) throws -> String? {
        guard let configMap = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
            let metadata = configMap["metadata"] as? [String: Any], let version = metadata["resourceVersion"] as? String,
            let data = configMap["data"] as? [String: String], let yaml = data["kubeconfig.conf"],
            var config = try Yams.load(yaml: yaml) as? [String: Any],
            var clusters = config["clusters"] as? [[String: Any]], clusters.count == 1,
            var cluster = clusters[0]["cluster"] as? [String: Any], let server = cluster["server"] as? String
        else {
            throw ContainerizationError(.invalidArgument, message: "unexpected kube-proxy ConfigMap or kubeconfig shape; refusing restart repair")
        }
        let endpoint = "https://\(address):6443"
        guard server != endpoint else { return nil }
        cluster["server"] = endpoint
        clusters[0]["cluster"] = cluster
        config["clusters"] = clusters
        let patch: [String: Any] = [
            "metadata": ["resourceVersion": version],
            "data": ["kubeconfig.conf": try Yams.dump(object: config)],
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: patch), as: UTF8.self)
    }

    static func recoverRestartedNode(containerId: String, expectedVersion: String, client: ContainerClient, log: Logger) async throws {
        let persisted = try await execCapture(
            containerId: containerId, executable: "/bin/sh",
            arguments: ["-c", "test -s /kind/kubeadm.conf && test -s /etc/kubernetes/admin.conf"], client: client)
        guard persisted.code == 0 else {
            throw ContainerizationError(.invalidArgument, message: "missing persisted kind restart configuration; recreate this development profile explicitly")
        }

        var previousAddress: String?
        var stableSamples = 0
        var currentAddress: String?
        for _ in 0..<90 {
            let snapshot = try await client.get(id: containerId)
            guard snapshot.status == .running else {
                throw ContainerizationError(.internalError, message: "cluster stopped during restart recovery")
            }
            if let address = snapshot.networks.first?.ipv4Address.address.description {
                let node = try await execCapture(
                    containerId: containerId, executable: kubectlPath,
                    arguments: ["--kubeconfig", kubeconfigPath, "--server=https://127.0.0.1:6443", "--request-timeout=5s", "get", "nodes", "-o", "json"], client: client)
                if try node.code == 0 && restartedNodeMatches(node.output, containerId: containerId, address: address) {
                    stableSamples = address == previousAddress ? stableSamples + 1 : 1
                    previousAddress = address
                    if stableSamples >= 3 {
                        currentAddress = address
                        break
                    }
                } else {
                    stableSamples = 0
                    previousAddress = nil
                }
            } else {
                stableSamples = 0
                previousAddress = nil
            }
            try await Task.sleep(for: .seconds(2))
        }
        guard let address = currentAddress else {
            throw ContainerizationError(.timeout, message: "node did not become Ready at its current VM address during restart")
        }

        let version = try await checkedRestartKubectl(["version", "-o", "json"], containerId: containerId, client: client)
        let versionJSON = try JSONSerialization.jsonObject(with: Data(version.utf8)) as? [String: Any]
        let server = versionJSON?["serverVersion"] as? [String: Any]
        guard server?["gitVersion"] as? String == expectedVersion else {
            throw ContainerizationError(.invalidArgument, message: "running Kubernetes version does not match the pinned restart profile")
        }

        let admin = try await fetchConfig(containerId: containerId, client: client, log: log)
        let adminRepair = try await execCapture(
            containerId: containerId, executable: kubectlPath,
            arguments: restartedAdminArguments(admin, address: address), client: client)
        guard adminRepair.code == 0 else {
            throw ContainerizationError(.internalError, message: "failed to repair admin.conf API endpoint after restart")
        }

        let configMap = try await checkedRestartKubectl(
            ["-n", "kube-system", "get", "configmap", "kube-proxy", "-o", "json"], containerId: containerId, client: client)
        if let patch = try kubeProxyRestartPatch(configMap, address: address) {
            log.info("Repairing kube-proxy API endpoint after VM address change", metadata: ["node": "\(containerId)", "address": "\(address)"])
            _ = try await checkedRestartKubectl(
                ["-n", "kube-system", "patch", "configmap", "kube-proxy", "--type=merge", "-p", patch], containerId: containerId, client: client)
            _ = try await checkedRestartKubectl(
                ["-n", "kube-system", "rollout", "restart", "daemonset/kube-proxy"], containerId: containerId, client: client)
        }
        _ = try await checkedRestartKubectl(
            ["-n", "kube-system", "rollout", "status", "daemonset/kube-proxy", "--timeout=180s"], containerId: containerId, client: client)
    }

    private static func checkedRestartKubectl(_ arguments: [String], containerId: String, client: ContainerClient) async throws -> String {
        let result = try await execCapture(
            containerId: containerId, executable: kubectlPath,
            arguments: ["--kubeconfig", kubeconfigPath, "--server=https://127.0.0.1:6443", arguments.contains("rollout") ? "--request-timeout=190s" : "--request-timeout=15s"]
                + arguments,
            client: client)
        guard result.code == 0 else {
            throw ContainerizationError(.internalError, message: "restart recovery kubectl \(arguments.prefix(3).joined(separator: " ")) failed (exit \(result.code))")
        }
        return result.output
    }
}

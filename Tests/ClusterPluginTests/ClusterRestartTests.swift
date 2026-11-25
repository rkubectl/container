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

import ContainerResource
import Foundation
import Testing
import Yams

@testable import ContainerCluster

@Suite("K8s restart safety")
struct ClusterRestartTests {
    private func configuration(version: String = "v1.36.1") throws -> ContainerConfiguration {
        let image = try ClusterHelper.nodeImage(for: version)
        let digest = String(try #require(image.split(separator: "@").last))
        let json = """
            {"id":"dev","image":{"reference":"docker.io/kindest/node@\(digest)",
            "descriptor":{"mediaType":"","digest":"\(digest)","size":0}},
            "labels":{"com.apple.container.plugin":"k8s","com.apple.container.resource.role":"control-plane,worker"},
            "platform":{"architecture":"arm64","os":"linux"},"rosetta":false,
            "initProcess":{"executable":"/bin/sh","arguments":[],"environment":[],"workingDirectory":"/",
            "terminal":false,"user":{"id":{"uid":0,"gid":0}},"supplementalGroups":[],"rlimits":[]}}
            """
        return try JSONDecoder().decode(ContainerConfiguration.self, from: Data(json.utf8))
    }

    @Test(arguments: ["v1.36.1", "v1.36.4", "v1.37.0"])
    func supportedPinnedProfiles(version: String) throws {
        #expect(try ClusterHelper.validateRestartConfiguration(configuration(version: version)) == version)
    }

    @Test func refusesUnownedContainers() throws {
        var config = try configuration()
        config.labels[ResourceLabelKeys.plugin] = "unrelated"
        #expect(throws: (any Error).self) { try ClusterHelper.validateRestartConfiguration(config) }
    }

    @Test func refusesWorkerOnlyOrControlPlaneOnly() throws {
        for role in ["worker", "control-plane"] {
            var config = try configuration()
            config.labels[ResourceLabelKeys.role] = role
            #expect(throws: (any Error).self) { try ClusterHelper.validateRestartConfiguration(config) }
        }
    }

    @Test func refusesRosettaNodes() throws {
        var config = try configuration()
        config.rosetta = true
        #expect(throws: (any Error).self) { try ClusterHelper.validateRestartConfiguration(config) }
    }

    @Test func refusesUnsupportedDigest() throws {
        var config = try configuration()
        let digest = "sha256:" + String(repeating: "a", count: 64)
        config.image = ImageDescription(reference: "docker.io/kindest/node@\(digest)", descriptor: .init(mediaType: "", digest: digest, size: 0))
        #expect(throws: (any Error).self) { try ClusterHelper.validateRestartConfiguration(config) }
    }

    @Test func refusesNonNativePlatform() throws {
        var config = try configuration()
        config.platform = try .init(from: "linux/amd64")
        #expect(throws: (any Error).self) { try ClusterHelper.validateRestartConfiguration(config) }
    }

    private func nodeJSON(address: String, ready: String = "True", name: String = "dev") -> String {
        """
        {"items":[{"metadata":{"name":"\(name)"},"status":{
        "addresses":[{"type":"InternalIP","address":"\(address)"}],
        "conditions":[{"type":"Ready","status":"\(ready)"}]}}]}
        """
    }

    @Test func ignoresPersistedReadyAtOldAddress() throws {
        #expect(try !ClusterHelper.restartedNodeMatches(nodeJSON(address: "192.168.64.2"), containerId: "dev", address: "192.168.64.3"))
        #expect(try !ClusterHelper.restartedNodeMatches(nodeJSON(address: "192.168.64.3", ready: "False"), containerId: "dev", address: "192.168.64.3"))
        #expect(try ClusterHelper.restartedNodeMatches(nodeJSON(address: "192.168.64.3"), containerId: "dev", address: "192.168.64.3"))
    }

    @Test func refusesDifferentOrMultipleNodes() throws {
        #expect(throws: (any Error).self) {
            try ClusterHelper.restartedNodeMatches(nodeJSON(address: "192.168.64.3", name: "other"), containerId: "dev", address: "192.168.64.3")
        }
        let object = try #require(JSONSerialization.jsonObject(with: Data(nodeJSON(address: "192.168.64.3").utf8)) as? [String: Any])
        let nodes = try #require(object["items"] as? [Any])
        let multiple = String(decoding: try JSONSerialization.data(withJSONObject: ["items": nodes + nodes]), as: UTF8.self)
        #expect(throws: (any Error).self) { try ClusterHelper.restartedNodeMatches(multiple, containerId: "dev", address: "192.168.64.3") }
    }

    @Test func adminRepairChangesOnlyKnownClusterServer() throws {
        var config = KubeConfig()
        config.clusters = [NamedCluster(name: "kubernetes", cluster: Cluster(server: "https://192.168.64.2:6443"))]
        #expect(
            try ClusterHelper.restartedAdminArguments(config, address: "192.168.64.3") == [
                "--kubeconfig", "/etc/kubernetes/admin.conf", "config", "set-cluster", "kubernetes", "--server", "https://192.168.64.3:6443",
            ])
        #expect(config.clusters[0].cluster.server == "https://192.168.64.2:6443")
    }

    @Test func adminRepairRefusesUnexpectedClusterShape() throws {
        var config = KubeConfig()
        #expect(throws: (any Error).self) { try ClusterHelper.restartedAdminArguments(config, address: "192.168.64.3") }
        config.clusters = [NamedCluster(name: "other", cluster: Cluster(server: "https://192.168.64.2:6443"))]
        #expect(throws: (any Error).self) { try ClusterHelper.restartedAdminArguments(config, address: "192.168.64.3") }
        config.clusters = [NamedCluster(name: "kubernetes", cluster: Cluster(server: "https://192.168.64.2:6443"))]
        config.clusters += config.clusters
        #expect(throws: (any Error).self) { try ClusterHelper.restartedAdminArguments(config, address: "192.168.64.3") }
    }

    private func configMap(address: String) throws -> String {
        let yaml = """
            apiVersion: v1
            clusters:
            - name: default
              cluster:
                server: https://\(address):6443
                certificate-authority: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
            users:
            - name: default
              user:
                tokenFile: /var/run/secrets/kubernetes.io/serviceaccount/token
            """
        let object: [String: Any] = ["metadata": ["resourceVersion": "42"], "data": ["kubeconfig.conf": yaml, "config.conf": "mode: iptables"]]
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    @Test func endpointRepairPreservesCredentialsAndUsesConcurrencyPrecondition() throws {
        let candidate = try ClusterHelper.kubeProxyRestartPatch(configMap(address: "192.168.64.2"), address: "192.168.64.3")
        let patch = try #require(candidate)
        let object = try #require(JSONSerialization.jsonObject(with: Data(patch.utf8)) as? [String: Any])
        #expect((object["metadata"] as? [String: String])?["resourceVersion"] == "42")
        let data = try #require(object["data"] as? [String: String])
        #expect(data.count == 1)
        let preservedYAML = try #require(data["kubeconfig.conf"])
        let config = try YAMLDecoder().decode(KubeConfig.self, from: preservedYAML)
        #expect(config.clusters[0].cluster.server == "https://192.168.64.3:6443")
        #expect(config.clusters[0].cluster.certificateAuthority == "/var/run/secrets/kubernetes.io/serviceaccount/ca.crt")
        // Inspect the original YAML spelling: client-go uses tokenFile, while
        // the upstream host kubeconfig model currently spells it token-file.
        // Restart repair deliberately preserves arbitrary YAML fields.
        let parsedYAML = try Yams.load(yaml: preservedYAML)
        let yamlObject = try #require(parsedYAML as? [String: Any])
        let users = try #require(yamlObject["users"] as? [[String: Any]])
        let user = try #require(users[0]["user"] as? [String: String])
        #expect(user["tokenFile"] == "/var/run/secrets/kubernetes.io/serviceaccount/token")
    }

    @Test func currentEndpointNeedsNoRepair() throws {
        #expect(try ClusterHelper.kubeProxyRestartPatch(configMap(address: "192.168.64.3"), address: "192.168.64.3") == nil)
    }

    @Test func malformedConfigMapIsRejected() {
        #expect(throws: (any Error).self) { try ClusterHelper.kubeProxyRestartPatch("{}", address: "192.168.64.3") }
    }
}

# Native versioned Kubernetes plugin

The `k8s-versioned` branch maintains a local Apple Container plugin for the
native arm64 DRA validation matrix. It is intentionally separate from the
upstream `container k8s` plugin because that plugin provisions Kubernetes nodes
with Rosetta enabled in Container 1.4.1.

`container k8s-versioned create` always provisions with Rosetta disabled. It
supports pinned `kindest/node` images for Kubernetes v1.36.1 and v1.37.0,
passes the selected version to kubeadm, persists the kubeadm configuration for
restarts, and adds the CRI alias needed for short local image names.

## Build and install

Build the plugin from this branch with the Xcode version required by
[`BUILDING.md`](../BUILDING.md):

```sh
swift build -c release --product k8s
```

Install the resulting executable and its resources beside the Homebrew
Container plugins. The install is intentionally repeatable because every
Homebrew Container upgrade replaces its versioned plugin directory.

```sh
plugin_root="$(brew --prefix container)/libexec/container-plugins/k8s-versioned"
mkdir -p "$plugin_root/bin" "$plugin_root/resources"
install -m 755 .build/release/k8s "$plugin_root/bin/k8s-versioned"
install -m 644 Sources/Plugins/K8s/config.toml "$plugin_root/config.toml"
install -m 644 Sources/Plugins/K8s/Resources/kindnet.yaml "$plugin_root/resources/kindnet.yaml"
codesign --force --sign - --timestamp=none "$plugin_root/bin/k8s-versioned"
```

Verify the installed command before creating a cluster:

```sh
container k8s-versioned create --help
```

## Supported validation profiles

```sh
container k8s-versioned create --name dra-validation --kubernetes-version v1.36.1
container k8s-versioned create --name dra-validation-137 --kubernetes-version v1.37.0
```

Only run one profile at a time. Use `container stop <name>` and
`container k8s-versioned start --name <name>` to switch profiles.

## Updating from upstream

Keep the branch based on an Apple Container release tag. On each upstream
release, rebase or replay this branch's commits, rebuild the plugin, then verify
both profiles are native arm64 with `rosetta=false` before adopting the update.
Do not merge an upstream release into a validated local toolchain without that
check.

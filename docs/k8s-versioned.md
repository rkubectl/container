# Native versioned Kubernetes plugin

The `k8s-versioned` branch maintains a native arm64 Kubernetes development
helper alongside Apple's upstream `container k8s` plugin. Its upstream baseline
is **Container 1.5.0**, recorded in
[`scripts/k8s-versioned/upstream-version`](../scripts/k8s-versioned/upstream-version).
The maintained command is **`container k8s-versioned`**. Upstream 1.5.0 still
provisions nodes with Rosetta enabled.

`container k8s-versioned create` always provisions with Rosetta disabled. It
supports pinned `kindest/node` images for Kubernetes v1.36.1 and v1.37.0,
passes the selected version to kubeadm, persists the kubeadm configuration for
restarts, and adds the CRI alias needed for short local image names. Upstream
1.5.0's custom CNI option, configured iptables backend, actual-image version
parser and kubeconfig security fix are incorporated.

## Why this fork keeps start

Apple [removed general `k8s start` support in 1.5.0](https://github.com/apple/container/pull/2290)
after restart failures and while reconsidering the experimental plugin's UX.
Upstream's supported recovery is to delete and recreate a stopped cluster.
This does not remove the underlying Container runtime's ability to restart a VM.

We keep **`container k8s-versioned start`** because development switches
serially between two pinned Kubernetes versions. Recreating a cluster discards
its Kubernetes objects, locally imported images and validation state. Restart
lets us preserve and test that state across sessions.

This is a narrower contract, not a claim that arbitrary clusters are
restart-safe: a local single-node control-plane/worker, native linux/arm64,
default kindnet, and one of the two pinned image digests. It is suitable for
disposable development, not production or high-availability recovery.

The implementation addresses the specific hazards rather than simply
restoring upstream's deleted wrapper:

1. **Restricted target:** before booting, `start` requires a recognized ownership
   label, combined control-plane/worker role, linux/arm64, `rosetta=false`, and a
   supported image digest. Unrelated nodes and unsupported images are rejected.
2. **Preserved configuration:** creation writes the selected kubeadm configuration
   to `/kind/kubeadm.conf` and `/etc/kubernetes/kubeadm-config.yaml`. The pinned
   kind entrypoint uses the former when updating configuration after a VM IP
   change. Restart checks that it and `admin.conf` exist.
3. **Current node status:** a persisted `Ready` condition alone is insufficient.
   Exactly one node must have the expected name, `Ready=True`, and an InternalIP
   matching the VM's current address for three observations. Probes use the
   guest's TLS-verified loopback endpoint because kind's IP fixup omits
   `admin.conf`. Its running Kubernetes version must match the pinned profile;
   only then is the known `kubernetes` cluster's server in guest `admin.conf`
   updated using `kubectl config set-cluster`, preserving its credentials.
4. **Service network recovery:** kube-proxy can retain an old API endpoint in its
   ConfigMap. The helper changes only `kubeconfig.conf`, with a `resourceVersion`
   precondition, restarts kube-proxy when the endpoint changes, and waits for
   rollout. It then checks node readiness and CoreDNS availability.
5. **Host configuration safety:** host kubeconfig refresh uses upstream's
   allowlist transformation, rejecting executable credentials. The
   [1.5.0 security fix](https://github.com/apple/container/security/advisories/GHSA-44v5-vx46-ghv6)
   must be present in the helper binary; upgrading only the host CLI is
   insufficient. Restart fails if sanitized host configuration cannot be written.
6. **Repeatable evidence:** live validation preserves an object's UID across two
   stop/start cycles per version, proves DNS and Service traffic, deliberately
   injects a stale kube-proxy endpoint, and tests an already-running `start`.
   Every upstream update must repeat these checks.

Those guards and a passing live validation are required to justify keeping
restart for this bounded workflow. A failed or unexecuted live gate is not
confirmation of compatibility; see the recorded status below. The guards do
not guarantee recovery from filesystem corruption,
certificate expiry, a changed image, arbitrary CNI, additional workers, or
future Container releases. Failures leave the development cluster available
for diagnosis; `start` does not delete data or silently recreate it. Inspect
`container logs NAME` and node/pod state, then explicitly recreate a disposable
profile if necessary.

## Build and install

Use an Apple silicon Mac and the toolchain described in
[`BUILDING.md`](../BUILDING.md). The host CLI and running server must match
`scripts/k8s-versioned/upstream-version`. From this repository alone:

```sh
bash scripts/k8s-versioned/test.sh
bash scripts/k8s-versioned/install.sh
container k8s-versioned create --help
container k8s-versioned start --help
```

The installer builds only the helper, preserves locked Swift dependencies,
sets version/source metadata, installs its executable/configuration/kindnet
resource beside the Homebrew plugins, and ad-hoc signs the executable. It does
not replace the CLI or background services. **Every Homebrew Container upgrade
replaces its versioned plugin directory**, so repeat installation after upgrading.
Do not reinstall an old 1.4.1 helper on a 1.5.0 host merely to restore the command.

`test.sh` runs the Kubernetes helper tests, including upstream kubeconfig
security regressions. With standalone Command Line Tools, it explicitly loads
the installed Swift Testing macro library when available to work around Swift
Testing macro discovery. It does not change global toolchain settings.

## Create and switch profiles

```sh
container k8s-versioned create --name my-k8s-136 --kubernetes-version v1.36.1
container stop my-k8s-136
container k8s-versioned create --name my-k8s-137 --kubernetes-version v1.37.0
container stop my-k8s-137
container k8s-versioned start --name my-k8s-136
```

Run one development profile at a time on small hosts. Use the helper's `start`
for readiness, endpoint repair and sanitized host kubeconfig refresh; raw
`container start` only boots the VM. Custom `--node-image` and `--cni` remain
available for creation but fall outside the validated restart contract.
Unsupported image digests are rejected by `start`.

## Standalone live validation

```sh
bash scripts/k8s-versioned/validate.sh
```

This needs only this repository, the installed helper, `container`, `kubectl`,
`jq`, image-registry access and sufficient memory. It creates or reuses
`k8s-versioned-validation-136` and `k8s-versioned-validation-137` serially
with 2 CPUs/4 GiB each. Fixtures in `k8s-versioned-validation` comprise a
persistent marker ConfigMap, an HTTP Deployment/Service and temporary probes.
The script uses a temporary kubeconfig; the shared host kubeconfig and selected
context are unaffected.

It tests fresh creation when absent, loading an arm64 image, two stop/start
cycles per profile, preserved marker UID, DNS and Service traffic after each
restart, stale kube-proxy endpoint recovery, and idempotent start. New profiles
and fixtures are retained **stopped** for reruns. Existing profiles' original
running/stopped states are restored on exit. Unrelated running Kubernetes
profiles must be stopped explicitly; validation refuses to stop them for you.

To validate one pinned version independently (for example, while diagnosing a
failure in the other profile):

```sh
bash scripts/k8s-versioned/validate.sh --kubernetes-version v1.37.0
bash scripts/k8s-versioned/validate.sh --kubernetes-version v1.36.1
```

Both versions must pass before recording full two-version compatibility. The
default command runs both; a targeted run reports only the selected version.

To test existing disposable profiles instead:

```sh
K8S_VERSIONED_V136_CLUSTER=my-k8s-136 \
K8S_VERSIONED_V137_CLUSTER=my-k8s-137 \
bash scripts/k8s-versioned/validate.sh
```

Validation adds its namespace and temporarily changes the tested profiles'
kube-proxy endpoint during fault injection. This tests the helper/runtime, not
a DRA driver. No other checkout or Beads database is required.

If host `kubectl` reports a connection reset while guest loopback probes work,
inspect `container system logs --last 5m`. A forwarding backend reporting
`No route to host` despite a valid VM route can indicate macOS Local Network
Privacy blocking; this is also reported in
[upstream issue #2029](https://github.com/apple/container/issues/2029).
Check System Settings > Privacy & Security > Local Network for
`container-runtime-linux` and the calling terminal/app. Do not silently disable
privacy controls or treat guest-only success as a passing host-network test.
Repeat the complete validation after resolving the host access problem.

## Updating from an upstream release

Start from a clean `k8s-versioned` branch and use an explicit release tag. Merge
upstream to preserve existing patch history without a force-push. All steps
below run from this repository, with no previous conversation needed.

```sh
git switch k8s-versioned
git status --short
git fetch origin k8s-versioned
git merge --ff-only origin/k8s-versioned
previous=$(cat scripts/k8s-versioned/upstream-version)
bash scripts/k8s-versioned/update.sh 1.5.0  # substitute the NEW_TAG
git diff "$previous" NEW_TAG -- Sources/ContainerK8s Sources/Plugins/K8s \
  Tests/K8sPluginTests Package.swift Package.resolved
git diff --name-only --diff-filter=U
```

`update.sh` checks the clean branch and upstream URL, fetches the exact tag,
creates a timestamped `codex/k8s-versioned-before-...` recovery branch, and
prepares a merge without committing or pushing. It stops on conflicts. An
already-merged release makes no changes. Read the upstream release notes
before resolving conflicts. After a conflicted merge, set
`scripts/k8s-versioned/upstream-version` to the new tag; a conflict-free merge
sets it automatically.

Review these invariants explicitly:

- Incorporate upstream kubeconfig sanitization and its tests; do not resolve
  conflicts by retaining the older credential merge path.
- Keep `rosetta: false`, pinned profiles, legacy ownership compatibility,
  canonical CRI image aliases and persisted `/kind/kubeadm.conf`.
- If upstream deletes `K8sStart.swift`, retain our guarded implementation and
  registration in `Sources/Plugins/K8s/K8sCommand.swift`.
- Use upstream's actual-image version parser. Our default-image test expects
  v1.36.1, not upstream's v1.35.5. Resolve bootstrap signatures without a
  duplicate `nodeImage` argument or losing the custom CNI option.
- Preserve restart endpoint repair and failure checks. Reconsider the approach
  when upstream changes kind bootstrap, networking, schema or plugin discovery.
- Review `Package.resolved` against the release; avoid updating unrelated
  dependencies while compiling. Scripts use `--force-resolved-versions`.

Then run the gates:

```sh
git diff --check
bash -n scripts/k8s-versioned/{update,install,test,validate}.sh
bash scripts/k8s-versioned/test.sh
# Upgrade the Homebrew host separately if CLI/server is still older.
# Inspect `container system status`; service restarts can affect other VMs.
bash scripts/k8s-versioned/install.sh
bash scripts/k8s-versioned/validate.sh
```

Record the upstream tag/commit, toolchain, host version, actual unit/live
results and limitations below. Stage resolved source, scripts and evidence,
then commit the merge and push normally:

```sh
git add Sources/ContainerK8s Sources/Plugins/K8s Tests/K8sPluginTests \
  scripts/k8s-versioned docs/k8s-versioned.md AGENTS.md
git status
git commit -m "Merge Container NEW_TAG and validate native Kubernetes restarts"
git push origin k8s-versioned
# Rebuild after committing so installed metadata names that commit.
bash scripts/k8s-versioned/install.sh
git status --short
```

Do not claim compatibility or push a completed update while conflicts or
failed checks remain. To cancel an uncommitted merge, `git merge --abort` is
available after preserving any new work needed. Keep the recovery branch;
do not reset or force-push the maintained branch to roll back an adopted release.

## Recorded validation

### Container 1.5.0 — 2026-10-01, both pinned versions passed

- Upstream tag `1.5.0`: `d265d669ecae041bf338cb3b39c4118316d138f0`.
  The release's locked dependencies are preserved, including Containerization
  0.47.0 (`bc994b88df46207fad7775b0eabc51947e315881`).
- Environment: native arm64, macOS 27.0.1 (26A434), Container CLI/server 1.5.0,
  standalone Command Line Tools, Apple Swift 6.4 (swiftlang-6.4.0.34.1).
- Unit gate: **69 tests in 15 suites passed**, including upstream kubeconfig
  security regressions and the new restart target, current-address, admin
  endpoint and kube-proxy patch tests. Targeted Swift formatting and shell
  syntax checks passed.
- The release helper built and installed successfully against Container 1.5.0
  and the release's locked dependencies.
- Live gates: both version-specific invocations below completed successfully.
  v1.37.0 was freshly created; v1.36.1 reused the validation profile created
  earlier that day. Both used 2 CPUs/4 GiB, linux/arm64 and `rosetta=false`.
- Each version passed exact server-version checks, arm64 image loading, an HTTP
  Deployment/Service, two stop/start cycles, a preserved marker ConfigMap UID,
  DNS and Service traffic before and after restart, deliberate stale kube-proxy
  endpoint injection/recovery, and an already-running `start`.
- The v1.37.0 VM changed from 192.168.64.5 to .6 and .7; the v1.36.1 VM used
  .8, .9 and .10 during its successful run. Guest admin/proxy endpoint repair,
  current-address readiness and sanitized host kubeconfig refresh worked.
- Earlier attempts were blocked by host connection resets and forwarding
  backend `No route to host` errors despite a valid bridge route. Host API
  access was working for the successful final runs. Local Network Privacy was
  suspected, but its role was not confirmed; no privacy controls or host
  network settings were changed by these maintenance scripts.
- Inspection during the earlier attempts also confirmed that the pinned kind
  entrypoint omits `admin.conf` from its IP fixup. The implemented repair is
  covered by two unit regressions and the successful real IP-changing restarts.
- Existing `dra-validation`, `dra-validation-137` and `buildkit` remained
  stopped and unchanged. Both `k8s-versioned-validation-136` and
  `k8s-versioned-validation-137` are retained stopped with their fixtures for
  rerunning the checks; no cluster was deleted.

```sh
bash scripts/k8s-versioned/validate.sh --kubernetes-version v1.37.0
bash scripts/k8s-versioned/validate.sh --kubernetes-version v1.36.1
```

These results validate the bounded development contract above, not production,
arbitrary CNI/images, multi-node recovery or future Container releases.

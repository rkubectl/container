# Native versioned Kubernetes plugin

The `k8s-versioned` branch maintains a native arm64 Kubernetes development
helper alongside Apple's upstream `container cluster` plugin. Its upstream baseline
is **Container 1.8.0**, recorded in
[`scripts/k8s-versioned/upstream-version`](../scripts/k8s-versioned/upstream-version).
The primary command is **`container cluster-versioned`**, following upstream's
1.6.1 and later terminology without overriding its bundled `container cluster` command.
**`container k8s-versioned` remains a compatibility alias** to the same
binary and resources. Upstream 1.8.0 still
provisions nodes with Rosetta enabled.

`container cluster-versioned create` always provisions with Rosetta disabled. It
defaults to the pinned `kindest/node` image for Kubernetes v1.36.4. It also
supports the pinned v1.36.1 and v1.37.0 images,
passes the selected version to kubeadm, persists the kubeadm configuration for
restarts, and incorporates upstream's normalized image export for short local
image names. Upstream's CNI options, configured iptables backend, actual-image
version parser and kubeconfig security fix are incorporated.

## Container 1.8.0

[Container 1.8.0](https://github.com/apple/container/releases/tag/1.8.0)
pins Containerization 0.60.1. Cluster creation now falls back to legacy
iptables when the nft mangle table is unavailable and checks for existing
TCPMSS rules before adding them. Validate fresh nodes as well as saved nodes.

Creation, guarded restart and config export use upstream's kubeconfig merge.
It accepts blank files and writes the merged config atomically with mode
`0600`, addressing [GHSA-wjrx-pwwp-2xw3](https://github.com/apple/container/security/advisories/GHSA-wjrx-pwwp-2xw3).
The same permissions apply when removing a cluster entry. Installing the
helper alone leaves existing kubeconfig files untouched.

## Container 1.6.1 relevance and command migration

[Container 1.6.1](https://github.com/apple/container/releases/tag/1.6.1) renames
the upstream CLI to `container cluster` and the Swift module/product/test target
to `ContainerCluster`, `cluster`, and `ClusterPluginTests`. We follow that
convention while preserving the fork's pinned versions and guarded `start`.
The historical Git branch, maintenance directory and version suffix remain
`k8s-versioned`; the public-command migration does not require renaming them.

The loader discovers commands by plugin installation name, not just
ArgumentParser aliases. Installation therefore registers `cluster-versioned` and links
the `k8s-versioned` installation/executable to it. Both names resolve to the
same signed executable and shared kindnet resources. Old scripts can continue
using the alias; new documentation uses `container cluster-versioned`. Both retain our
existing default cluster name `k8s-dev`; use `--name` explicitly to avoid
ambiguity with upstream's `cluster-dev` default. No saved VM is renamed.

Other relevant changes:

- Cluster creation serializes host-port selection and cleans up a node after
  bootstrap failure. New profiles use the upstream `cluster` ownership label
  and port-lock namespace, while the helper accepts old `k8s` and
  `rosettaless-k8s` labels for list/start/config/image operations.
- Process signals are now sent as Linux-compatible names, rather than the
  previous numeric wire value. Rebuilding the client-facing helper is important
  even though its external subcommands mostly look unchanged.
- Image platform/runtime inference changes, and Containerization advances to
  0.53.0. Keep explicit native arm64 provisioning and repeat build/image-load
  and fresh-profile tests with the release's exact lockfile.
- The test script now runs both `ClusterPluginTests` and
  `ContainerAPIClientTests`, including upstream signal and platform regressions.

The installer stages and signs the extension before activating it. The bundled
`cluster` command is left untouched. Previous `cluster-versioned` installations
(and any real legacy `k8s-versioned` installation)
are moved to the printed `.local/cluster-plugin-backups/<version>.../` path in
this repository, outside Homebrew's Cellar. These git-ignored backups are
recoverable; no previous extension executable is silently discarded. To restore
a saved extension, first preserve the currently active `cluster-versioned`
folder, then move the selected backup's `cluster-versioned` folder back into
the printed installation path.
Reinstalling the fork re-creates its alias. Host CLI, services and build plugins
are not replaced.

## Container 1.6.0 relevance

[Container 1.6.0](https://github.com/apple/container/releases/tag/1.6.0) was
released on 2026-10-20. The changes relevant to this fork are:

- **Image integrity:** Containerization 0.52.1 fixes
  [digest-pinned pulls trusting a registry-supplied digest](https://github.com/apple/containerization/security/advisories/GHSA-vgrw-36j7-r93w).
  This matters directly to our pinned node images. Rebuild against the release
  lockfile and use the matching host runtime; a digest in an old image's name
  alone is not proof of its contents. The advisory's read-only cached-image
  audit should be repeated; investigate any mismatches before deleting images.
  The name-based audit does not cover entries stored only by tag; compare any
  such node-image descriptor to `supportedNodeImages` too. Metadata comparisons
  are not a cryptographic rehash of all cached blobs.
- **Build security and packaging:** a
  [build-context symlink race](https://github.com/apple/container/security/advisories/GHSA-fqxg-rrf3-358v)
  is fixed. `container build` and `container builder` are now separate host
  plugins, and the default builder shim changes to 0.13.2. Installing our helper
  must not replace those plugins or the host services. A native build smoke test
  exercises the normal build path, not a security-race reproduction.
- **Restart bootstrap:** upstream now installs an
  [Apple Container-specific node entrypoint](https://github.com/apple/container/pull/2289)
  instead of kind's default. It reconciles component addresses, `admin.conf`,
  `/root/.kube/config` and the API certificate using
  `/etc/kubernetes/kubeadm-config.yaml`. Existing VMs keep their original saved
  entrypoint; installing a new helper does not migrate them. Validate both
  existing profiles and fresh profiles after this release.
- **Image import:** upstream fixes normalized export/import of locally built
  images, making our extra CRI retag operation redundant. Retain upstream's
  implementation and test short-name, `imagePullPolicy: Never` workloads.
- **Optional features:** multi-worker clusters, `--cni NONE`, per-node image
  loading, DNS aliases and `container commit` are incorporated upstream but do
  not expand this fork's restart contract. Multi-worker/custom-CNI recovery,
  DNS aliases and snapshot/commit workflows are not validated here.

We still need the fork: upstream enables Rosetta and has no guarded `start`
command or our pinned-version selection. The 1.6.1 command rename does not
change those requirements. Its new restart fix is useful but does not
replace our current-address/version guards, kube-proxy repair, readiness checks
and repeatable live restart gate.

## Why this fork keeps start

Apple [removed general `k8s start` support in 1.5.0](https://github.com/apple/container/pull/2290)
after restart failures and while reconsidering the experimental plugin's UX.
Upstream's supported recovery is to delete and recreate a stopped cluster.
This does not remove the underlying Container runtime's ability to restart a VM.

We keep **`container cluster-versioned start`** because development switches
serially between pinned Kubernetes profiles. Recreating a cluster discards
its Kubernetes objects, locally imported images and validation state. Restart
lets us preserve and test that state across sessions.

This is a narrower contract, not a claim that arbitrary clusters are
restart-safe: a local single-node control-plane/worker, native linux/arm64,
default kindnet, and one of the pinned image digests. It is suitable for
disposable development, not production or high-availability recovery.

The implementation addresses the specific hazards rather than simply
restoring upstream's deleted wrapper:

1. **Restricted target:** before booting, `start` requires a recognized ownership
   label, combined control-plane/worker role, linux/arm64, `rosetta=false`, and a
   supported image digest. Unrelated nodes and unsupported images are rejected.
2. **Preserved configuration:** creation writes the selected kubeadm configuration
   to `/kind/kubeadm.conf` and `/etc/kubernetes/kubeadm-config.yaml`. Legacy
   kind entrypoints use the former; freshly created 1.6.0 profiles use upstream's
   custom entrypoint and the latter to update addresses/certificates on restart.
   Both are kept so existing profiles remain supported. Restart checks for the
   persisted configuration and `admin.conf` before proceeding.
3. **Current node status:** a persisted `Ready` condition alone is insufficient.
   Exactly one node must have the expected name, `Ready=True`, and an InternalIP
   matching the VM's current address for three observations. Probes use the
   guest's TLS-verified loopback endpoint because legacy kind IP fixup omits
   `admin.conf` (the new 1.6.0 entrypoint updates it). Its running Kubernetes
   version must match the pinned profile;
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
container cluster-versioned create --help
container cluster-versioned start --help
```

The installer builds only the helper, preserves locked Swift dependencies,
sets version/source metadata, and installs its executable/configuration/kindnet
resource as the `cluster-versioned` CLI plugin with the compatibility alias. It ad-hoc
signs/verifies the executable and preserves the previous plugin in the backup
location described above. It does not replace the host CLI, background
services or builder plugins. **Every Homebrew Container upgrade
replaces its versioned plugin directory**, so repeat installation after upgrading.
Rebuild for the matching release rather than reinstalling the old helper merely
to restore the command.

`test.sh` runs the Kubernetes helper tests, including upstream kubeconfig
security regressions, and client API tests for signal/platform behavior. With
standalone Command Line Tools, it explicitly loads
the installed Swift Testing macro library when available to work around Swift
Testing macro discovery. It does not change global toolchain settings.

## Create and switch profiles

```sh
container cluster-versioned create --name my-k8s-136 --kubernetes-version v1.36.4
container cluster-versioned stop --name my-k8s-136
container cluster-versioned create --name my-k8s-137 --kubernetes-version v1.37.0
container cluster-versioned stop --name my-k8s-137
container cluster-versioned start --name my-k8s-136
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
`k8s-versioned-validation-1364` and `k8s-versioned-validation-137` serially
with 2 CPUs/4 GiB each. Fixtures in `k8s-versioned-validation` comprise a
persistent marker ConfigMap, an HTTP Deployment/Service and temporary probes.
The script uses a temporary kubeconfig; the shared host kubeconfig and selected
context are unaffected.

Pass `--kubernetes-version v1.36.1` to exercise the legacy profile separately.
Its image digest remains supported by `start` so saved profiles can restart.

The probes use a short image name with `imagePullPolicy: Never`, so a successful
probe also verifies CRI name normalization. To exercise the 1.6.0 host build
plugins and loading a locally built short-name image:

```sh
bash scripts/k8s-versioned/build-smoke.sh
bash scripts/k8s-versioned/signal-smoke.sh
K8S_VERSIONED_PROBE_IMAGE=k8s-versioned-validation:local \
  bash scripts/k8s-versioned/validate.sh
```

After VM boot, a persisted CoreDNS `Available` condition can precede working
DNS/Service routing. The probe retries real HTTP-over-Service-DNS requests up
to 30 times, with a 75-second Pod deadline and a 90-second external wait.
Persistent failures still fail validation and print the probe logs; a readiness
condition alone is never accepted as a successful traffic test.

`build-smoke.sh` requires `build.rosetta=false`, checks the builder's native
configuration, builds an arm64 COPY/RUN fixture, and executes it. It restores
an initially stopped builder to stopped, retaining the image for Kubernetes
tests. Container itself may automatically replace an obsolete builder VM when
starting a build; on this update it replaced shim 0.13.1 with 0.13.2. No builder
or image is explicitly deleted by the script; old builder cache may need to be
rebuilt after Container performs that replacement.

`signal-smoke.sh` starts its own disposable native container from that image,
sends SIGTERM only to its own CLI child, and requires the guest trap marker and
exit code 42. It has bounded startup/exit waits and removes the temporary
container normally with `--rm`; it never signals an unrelated process.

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

To exercise the old command alias through the complete gate, set
`K8S_VERSIONED_COMMAND=k8s-versioned`. The default is `cluster-versioned`.

To test existing disposable profiles instead:

```sh
K8S_VERSIONED_V136_CLUSTER=my-k8s-136 \
K8S_VERSIONED_V137_CLUSTER=my-k8s-137 \
bash scripts/k8s-versioned/validate.sh
```

Validation adds its namespace and temporarily changes the tested profiles'
kube-proxy endpoint during fault injection. This tests the helper/runtime, not
a DRA driver. No other checkout or Beads database is required.

For a release that changes provisioning, also test new profiles without
deleting or migrating the existing profiles:

```sh
K8S_VERSIONED_V136_CLUSTER=k8s-versioned-160-validation-136 \
K8S_VERSIONED_V137_CLUSTER=k8s-versioned-160-validation-137 \
K8S_VERSIONED_PROBE_IMAGE=k8s-versioned-validation:local \
  bash scripts/k8s-versioned/validate.sh
```

Choose unused names to prove fresh creation. Retain them stopped for diagnosis
or explicitly delete only those disposable profiles when no longer needed.

If host `kubectl` reports a connection reset while guest loopback probes work,
inspect `container system logs --last 5m`. A forwarding backend reporting
`No route to host` despite a valid VM route can indicate macOS Local Network
Privacy blocking; this is also reported in
[upstream issue #2029](https://github.com/apple/container/issues/2029).
Check System Settings > Privacy & Security > Local Network for
`container-runtime-linux` and the calling terminal/app. Do not silently disable
privacy controls or treat guest-only success as a passing host-network test.
Repeat the complete validation after resolving the host access problem.

### Kubernetes v1.36.4 validation (2026-11-25)

Container 1.7.1 from Homebrew `1.7.1_2` passed 376 Swift tests and installed
the arm64 helper from source `fa684ee032ae8351c3dc018d4f21ea2f04aace28`.
Both aliases resolved to the same signed binary and reported v1.36.4 as the
creation default. The installer backed up the previous helper at
`.local/cluster-plugin-backups/1.7.1.xjeSMC`.

The retained `k8s-versioned-171-validation-136` profile restarted as v1.36.1
through the `k8s-versioned` alias. The primary alias created a fresh
`dra-validation-1364` profile with `rosetta=false` and passed
`validate.sh --kubernetes-version v1.36.4`. The gate covered image loading,
two restarts with persistent workload state, DNS and Service traffic,
stale kube-proxy endpoint recovery, and an already-running `start`. Logs
are under `.local/1.36.4-adoption-20261125/`.

The separate device-plugin lifecycle matrix passed on v1.36.4 and v1.37.0.
The new profile was left stopped. The original profile states, builder,
runtime properties, selected kubeconfig context, and bundled `cluster` file
hashes matched the preflight inventory.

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
next=1.8.0  # substitute the NEW_TAG
bash scripts/k8s-versioned/update.sh "$next"
git diff "$previous" "$next" -- Sources/ContainerCluster Sources/Plugins/Cluster \
  Tests/ClusterPluginTests Package.swift Package.resolved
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
  canonical CRI image names and persisted kubeadm configurations. In 1.6.0,
  prefer upstream's normalized image export over our obsolete retag workaround;
  prove this with short-name and locally built image probes.
- If upstream deletes `ClusterStart.swift`, retain our guarded implementation and
  registration in `Sources/Plugins/Cluster/ClusterCommand.swift`.
- After a module/command rename, move the fork-only restart implementation and
  tests as well as adopting upstream's renamed files. Update installer product,
  resource paths and test filters. Keep `cluster-versioned` primary with the
  legacy alias; never replace upstream `cluster`. Preserve previous versions
  of our extension before installing a replacement.
- Use upstream's actual-image version parser. Our default-image test expects
  v1.36.4. Resolve bootstrap signatures without a
  duplicate `nodeImage` argument or losing the custom CNI option.
- Preserve restart endpoint repair and failure checks. Reconsider the approach
  when upstream changes kind bootstrap, networking, schema or plugin discovery.
- For 1.6.0, preserve upstream's custom entrypoint for fresh VMs and legacy
  entrypoint compatibility for saved profiles. Do not claim new provisioning
  works by testing only existing VMs. Multi-worker and no-CNI features remain
  outside the restart contract.
- Review `Package.resolved` against the release; avoid updating unrelated
  dependencies while compiling. Scripts use `--force-resolved-versions`.

Then run the gates:

```sh
git diff --check "$next"
for script in scripts/k8s-versioned/*.sh; do bash -n "$script" || exit 1; done
bash scripts/k8s-versioned/test.sh
# install.sh embeds HEAD. Commit the reviewed source locally before building.
git add Sources/ContainerCluster Sources/Plugins/Cluster Tests/ClusterPluginTests \
  scripts/k8s-versioned docs/k8s-versioned.md AGENTS.md
git status
git commit -m "Merge Container $next for native versioned Kubernetes"
# Upgrade the Homebrew host separately if CLI/server is still older.
# Inspect `container system status`; service restarts can affect other VMs.
bash scripts/k8s-versioned/install.sh
bash scripts/k8s-versioned/build-smoke.sh
bash scripts/k8s-versioned/signal-smoke.sh
K8S_VERSIONED_PROBE_IMAGE=k8s-versioned-validation:local \
  bash scripts/k8s-versioned/validate.sh
# Repeat with fresh profile names when provisioning changes (example above).
```

Record the upstream tag and commit, toolchain, host version, actual unit and
live results, and limitations below. Keep the installed source commit in the
record. Rebuild and repeat affected checks if any compiled sources change.

```sh
git add docs/k8s-versioned.md
git commit -m "Record Container $next native validation"
git push origin k8s-versioned
git status --short
```

Do not claim compatibility or push a completed update while conflicts or
failed checks remain. To cancel an uncommitted merge, `git merge --abort` is
available after preserving any new work needed. Keep the recovery branch;
do not reset or force-push the maintained branch to roll back an adopted release.

## Recorded validation

### Container 1.8.0 — 2026-12-17

Upstream tag `1.8.0` at `762220b3d13518565d5388996175ecc41b05d2f7` was
merged into `k8s-versioned` at `7b8465daf82f8fd7b1643e382574e71eb2d602ae`.
The release manifest and lockfile match upstream. The host ran macOS 27.3
(26C62), arm64, Swift 6.4.4 and Homebrew Container 1.8.0 (CLI and server).

- `test.sh` passed 133 cluster and 270 API client tests. The fork diff
  passed whitespace checks. Two trailing spaces in the upstream welcome
  workflow were left as released.
- `install.sh` installed the helper under
  `/opt/homebrew/libexec/container-plugins/cluster-versioned` through the
  Homebrew symlink. The previous helper is in
  `.local/cluster-plugin-backups/1.8.0.B8qA1R/cluster-versioned`.
  Both commands discovered `start` and reported `1.8.0-k8s-versioned`
  (`7b8465d`). They share one arm64 executable that passed strict
  signature verification. The bundled Apple cluster plugin hashes matched.
- On the first `build-smoke.sh` run, Container recreated the stopped builder
  and the client timed out waiting for `containerCreate`. Once the new
  builder was present, the native COPY/RUN and execution checks passed.
  `signal-smoke.sh` delivered SIGTERM to the guest trap (exit 42).
  The builder retained shim 0.13.3. Its 4 CPUs and 5 GiB were restored
  after creation at 2 CPUs and 2 GiB. The old `--debug` flag stayed off
  per the 1.8.0 default. Builder cache reuse was not verified.

All `validate.sh` runs used `K8S_VERSIONED_PROBE_IMAGE=k8s-versioned-validation:local`
and explicit profile names. Each row passed local image loading, two restarts
with a stable marker UID, DNS and Service traffic, forced stale kube-proxy
recovery and already-running start.

| Command | Profile | Kubernetes | Initial state |
| --- | --- | --- | --- |
| `cluster-versioned` | `k8s-versioned-180-validation-1364` | v1.36.4 | New |
| `cluster-versioned` | `k8s-versioned-180-validation-137` | v1.37.0 | New |
| `k8s-versioned` | `k8s-versioned-180-validation-1364` | v1.36.4 | Reused |
| `k8s-versioned` | `k8s-versioned-171-validation-137` | v1.37.0 | Saved from 1.7.1 |
| `cluster-versioned` | `k8s-versioned-171-validation-136` | v1.36.1 | Saved from 1.7.1 |

The last run used `--kubernetes-version v1.36.1`. The host's `kubectl` v1.38.0
warned that v1.36 servers exceed its supported one-minor skew. These are
observed results with that client. The fresh v1.36.4 temporary kubeconfig
had mode `0600`.

All six original profiles, both new test profiles and the builder ended
stopped on linux/arm64 with Rosetta disabled. Machine inventory, runtime
properties and selected context `dra-validation-advanced-137` were unchanged.
DRA and other workload profiles were left alone. These checks cover the
single-node helper only. Logs and inventories are in `.local/1.8.0.VXE3BR/`.

### Container 1.6.1 — 2026-10-24, primary command and alias passed

- Upstream tag `1.6.1`: commit
  `aa8d76b44a834eee3ebf6a0bc577e376f65f6361`. The release lockfile is
  unchanged, including Containerization 0.53.0 at
  `f79e412d7c31b00c65c8a6f80dd0b0bb55f6a4f7`.
- Environment: Container CLI/server 1.6.1, native arm64, macOS 27.0.1
  (26A434), Apple Swift 6.4 (swiftlang-6.4.0.34.1), standalone Command Line
  Tools. The rebuilt helper exposes `cluster-versioned` and `k8s-versioned`
  against the same signed binary and resources.
- **334 tests passed:** 85 helper tests in 18 suites and 249 client-API tests
  in 12 suites. This includes legacy ownership/pinned images, guarded restart,
  kubeconfig security, forwarded signal encoding and platform/runtime
  resolution. Targeted Swift formatting, shell syntax and diff checks passed.
- Native build/COPY/RUN and execution passed using builder shim 0.13.2. The
  live signal smoke sent SIGTERM to its own CLI child and received the guest
  trap marker and exit code 42. Its disposable container was removed normally.
- **Existing profiles via `cluster-versioned`:**
  `k8s-versioned-validation-136` and `k8s-versioned-validation-137` passed the
  full v1.36.1/v1.37.0 image/workload/restart matrix with old `k8s` labels and
  saved kind entrypoints.
- **Fresh profiles via the `k8s-versioned` alias:** previously unused
  `k8s-versioned-161-validation-136` and `k8s-versioned-161-validation-137`
  were created successfully with `cluster` labels and the custom entrypoint.
  This also exercises alias-based resource discovery and fresh port selection.
- All four profiles passed exact pinned server versions, locally built
  short-name image loading, workload rollout, two stop/start cycles each,
  preserved marker UID, DNS/Service HTTP traffic, deliberately stale kube-proxy
  endpoint recovery, and already-running `start`. All used 2 CPUs/4 GiB,
  linux/arm64 and `rosetta=false`.
- The initial host API attempt reset with forwarding-backend `No route to
  host` errors. A diagnostic rerun verified a live bridge route, ARP entry,
  guest readiness and a successful published-port readiness response. The
  complete primary-command and alias matrices then passed. No host network,
  privacy or Rosetta settings were changed; the transient failure is not
  counted as a passing gate or asserted to have a confirmed cause.
- During command-name review, an interim fork installation under `cluster`
  was replaced by the exact backed-up bundled plugin. Byte comparison confirmed
  the restored upstream executable is unchanged. The final installer only
  installs `cluster-versioned` and its legacy alias; it never replaces upstream
  `cluster`. The original and interim installations were preserved in ignored
  `.local/cluster-plugin-backups/` directories.
- Existing DRA profiles, including `dra-validation-advanced-137`, remained
  stopped and unchanged. Older validation profiles and the builder were
  restored to stopped, and both new profiles are retained stopped. No saved
  Kubernetes profile was deleted, renamed or migrated.

Reproduce the same primary/alias matrix entirely from this repository:

```sh
bash scripts/k8s-versioned/test.sh
bash scripts/k8s-versioned/install.sh
bash scripts/k8s-versioned/build-smoke.sh
bash scripts/k8s-versioned/signal-smoke.sh
K8S_VERSIONED_PROBE_IMAGE=k8s-versioned-validation:local \
  bash scripts/k8s-versioned/validate.sh
K8S_VERSIONED_COMMAND=k8s-versioned \
K8S_VERSIONED_V136_CLUSTER=k8s-versioned-161-validation-136 \
K8S_VERSIONED_V137_CLUSTER=k8s-versioned-161-validation-137 \
K8S_VERSIONED_PROBE_IMAGE=k8s-versioned-validation:local \
  bash scripts/k8s-versioned/validate.sh
```

Use new names to prove fresh creation on a subsequent run. This is a bounded
single-node native helper/runtime gate, not a new DRA validation, concurrency
stress test or multi-worker/custom-CNI recovery guarantee.

### Container 1.6.0 — 2026-10-23, legacy and fresh profiles passed

- Upstream tag `1.6.0` points to commit
  `ca4884f8f3a13b62c90ea2fb3834f214d61fb91c`. The release's `Package.resolved`
  is unchanged, including Containerization 0.52.1 at
  `836080dd4b8090372035882116a264053a22ff04`.
- Environment: Container CLI/server 1.6.0, native arm64, macOS 27.0.1 (26A434),
  Apple Swift 6.4 (swiftlang-6.4.0.34.1), standalone Command Line Tools.
- **85 unit tests in 18 suites passed**, including upstream's new tests and
  our pinned-version, restart, legacy-ownership and kubeconfig security tests.
  Targeted Swift formatting, shell syntax and merge whitespace checks passed.
- The helper was rebuilt and installed for 1.6.0. The separate host build
  plugins successfully built the arm64 COPY/RUN fixture and executed it. The
  normal build command automatically replaced the previously stopped shim
  0.13.1 builder with 0.13.2; the smoke script returned the builder to stopped.
  The short-named image `k8s-versioned-validation:local` was retained and used
  for the Kubernetes traffic probes.
- **Legacy profiles:** `k8s-versioned-validation-136` and
  `k8s-versioned-validation-137` retained `/usr/local/bin/entrypoint`. Both
  passed exact pinned server-version checks, image loading, workload rollout,
  two stop/start cycles, preserved marker UID, real DNS/Service traffic,
  injected stale kube-proxy endpoint recovery and already-running `start`.
- **Fresh profiles:** previously unused `k8s-versioned-160-validation-136` and
  `k8s-versioned-160-validation-137` were created successfully with `/bin/sh`
  and upstream's custom entrypoint (including its last-IP marker). Both passed
  the same complete live gate. All four profiles used 2 CPUs/4 GiB,
  linux/arm64 and `rosetta=false`.
- An initial one-shot probe on legacy v1.37.0 exited immediately with a DNS
  lookup error, so waiting for its success could never recover. The test now
  gives actual DNS/Service traffic a bounded convergence window rather than
  accepting stale readiness metadata or retrying a failed test indefinitely.
  Legacy v1.37.0 and the complete fresh matrix then passed all checks. The
  initial failure is recorded here rather than counted as a passing run.
- The advisory's literal digest-name audit reported no mismatches, but also
  no digest-named image-list entries. The cached v1.37.0 tagged descriptor
  matched the supported pin; startup also enforces pinned profile descriptors.
  This is limited metadata evidence, not a full cached-content security audit
  or an exploit reproduction.
- All four validation profiles and the builder were left stopped. Existing
  `dra-validation` and `dra-validation-137` remained stopped and unchanged.
  No Kubernetes profile was deleted or migrated, and no host network/privacy
  settings or Rosetta configuration were changed. Failed probes are retained
  for diagnosis; successful probes are removed normally.

The legacy matrix passed v1.36.1 before the initial v1.37.0 probe failure;
v1.37.0 was rerun independently after bounding probe convergence. The fresh
matrix then passed in one complete two-version invocation. To reproduce all
checks with the current scripts:

```sh
bash scripts/k8s-versioned/test.sh
bash scripts/k8s-versioned/install.sh
bash scripts/k8s-versioned/build-smoke.sh
K8S_VERSIONED_PROBE_IMAGE=k8s-versioned-validation:local \
  bash scripts/k8s-versioned/validate.sh
K8S_VERSIONED_V136_CLUSTER=k8s-versioned-160-validation-136 \
K8S_VERSIONED_V137_CLUSTER=k8s-versioned-160-validation-137 \
K8S_VERSIONED_PROBE_IMAGE=k8s-versioned-validation:local \
  bash scripts/k8s-versioned/validate.sh
```

For a fresh-creation gate on a subsequent run, choose two new, unused names.
These are helper/runtime checks, not a new DRA driver validation or proof of
multi-node/custom-CNI compatibility.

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

### Container 1.7.1 — 2026-11-08, fresh and retained validation profiles passed

Upstream tag `1.7.1` resolves to `a15b46097aa4c2325da13c1fb5192b9274aab083`.
Its cluster service owns newly created cluster records, while profiles created
before 1.7 have no such record. The versioned helper retains snapshot-based
listing for all recognized ownership labels and `load-image` for existing
profiles and DRA workflows. Use `container cluster-versioned stop --name NAME`
for pinned single-node profiles: the 1.7.1 `container stop` hides nodes with the
`cluster` label. The DRA runner must use versioned `list --format json` and
`stop --name` in place of `container list` and `container stop` for those
nodes. This adaptation has not been applied to the DRA checkout.

The Homebrew 1.7.1 installation inspected on macOS 27.2 lacked the upstream
`container-core-clusters` and `cluster-hoststore` plugins. Its bundled `cluster`
resource directory also lacked `cluster-shim`. `container cluster ls --nodes`
failed with an unavailable XPC service even after restarting Container. The
isolated upstream service candidates were subsequently installed and verified
as described in the live evidence below. The default (non-shared) image path
continues to use `load-image`; `--shared-image-store` requires the additional
Linux arm64 shim, which has not been built or validated.

#### Live validation — 2026-11-08

- The reviewed merge is local commit `307d502af35ed3b6e9b535ceb5729ba3888ad2f0`,
  with upstream tag 1.7.1 at `a15b46097aa4c2325da13c1fb5192b9274aab083`.
  The helper was built and installed from that commit; both command names
  report `1.7.1-k8s-versioned` and commit `307d502`.
- The isolated, ad-hoc-signed upstream core-clusters and cluster-hoststore
  candidates were installed into previously absent Homebrew plugin paths.
  Backup receipts are in `.local/cluster-plugin-backups/1.7.1-services.HRuR9l`;
  the helper installer backup `.local/cluster-plugin-backups/1.7.1.1s5ExP` was empty because no old helper was installed in that Cellar.
  An earlier helper remains in `.local/cluster-plugin-backups/1.6.1.1lb6tF`.
  After a service restart, upstream cluster listing worked and the host-store
  socket existed. The bundled `cluster` files matched their pre-install hashes.
- Host: macOS 27.2 (26B123), CLI/server 1.7.1, Apple Swift 6.4.2,
  native arm64 and `build.rosetta=false`. The unit gate passed 118 helper
  tests and 258 client tests. Native build/COPY/RUN and SIGTERM forwarding
  passed; the latter reached the guest trap and returned 42. Container replaced
  the stopped builder shim 0.13.2 with 0.13.3 during the build; it was returned
  to stopped, and old builder cache may need rebuilding.
- Fresh `k8s-versioned-171-validation-136` and `-137` profiles passed the full
  primary-command gate for v1.36.1 and v1.37.0, respectively. A second complete
  gate through `k8s-versioned` reused those retained profiles. Each gate loaded
  the locally built short-name image, checked workload rollout, DNS and Service
  traffic, two restart cycles with an unchanged marker UID, forced stale
  kube-proxy recovery, and already-running start. All four runs verified native
  linux/arm64 and `rosetta=false`.
- The pre-existing `dra-upgrade-348-136` and `dra-upgrade-348-137` profiles
  remained stopped and were not used for the fixture or restart gates. Their
  existence, stopped state, architecture and `rosetta=false` were checked
  before and after. They were created before this update, but their live
  restart/image-load compatibility was not exercised to preserve their DRA
  workloads. Thus the retained-profile runs above prove reuse of freshly
  created 1.7.1 profiles, not live migration or restart of a pre-1.7 profile.
- The selected context remained `dra-validation-advanced-137`, no machines were
  present, and all four profiles plus the builder ended stopped. No DRA driver
  acceptance, shared-image-store shim, multi-worker, or custom-CNI recovery was
  tested. Live evidence covers the bounded single-node helper contract only.

#### VM-free source and build evidence — 2026-11-08

- Host: macOS 27.2 (26B123), native arm64, Apple Swift 6.4.2,
  Container CLI/server reported 1.7.1, `build.rosetta=false`.
- `bash scripts/k8s-versioned/test.sh` passed 118 cluster-helper tests in
  24 suites and 258 client API tests in 12 suites after the final changes.
  An initial build failed on the removed `detectFQDN` API; restart now uses
  the 1.7.1 system-configuration lookup and the reruns passed.
- The release `cluster`, `container-core-clusters`, and `cluster-hoststore`
  products built for arm64 with the release lockfile. Staged copies under
  `.local/171-review` passed `codesign --verify --strict`. Their SHA-256 hashes
  are respectively `3f635ef7c250365d9b78d38d558592a4c1708aa130f799c467bdefd25f95b9cc`,
  `a05b4ae62310a508ec0a56c1184deef2f3186a8be7a25ee3738dd99e315af6df`, and
  `e53182d0f2d63c059c0aac3fd45b0b69a82a5754c477767de0b084b7d68072ee`.
  The helper identifies its source as an uncommitted merge. The service builds
  embed upstream 1.7.1 commit metadata, but both came from the merged checkout;
  notably `cluster-hoststore` depends on fork-modified `ContainerCluster`.
  Thus that version string is not proof of pristine upstream provenance. These
  copies are review artifacts and must not be used as the upstream repair.
- Shell syntax and fork-only whitespace checks passed. The complete merge
  whitespace check reports trailing whitespace already present in upstream
  generated `cluster-shim` files; these were left unchanged. No live build,
  signal, profile, alias-discovery, image-load, or restart gate had passed at
  this point; the later live evidence is recorded below.

#### Isolated upstream service candidates — 2026-11-08

The earlier `.local/171-review/cluster-hoststore` candidate was built from the
merged fork and links the fork's `ContainerCluster` target. It is retained for
audit, not for the proposed service repair. Instead, an isolated source tree
was extracted with `git archive 1.7.1` into `.local/upstream-1.7.1-source`.
All 622 tagged blobs and executable modes matched the tag both before and after
building. `swift build -c release --force-resolved-versions --product` built
`container-core-clusters` and `cluster-hoststore` there. All 35 resolved pins
matched their checkout revisions and every dependency checkout was clean.
The locked Containerization revision is `baf212e5a8e432e539beee325050aa26443a154d`
(0.54.0). The resulting arm64 candidates under `.local/171-upstream-services`
are ad-hoc signed and passed strict signature verification:

| Candidate | Binary SHA-256 | Config SHA-256 |
| --- | --- | --- |
| `container-core-clusters` | `7bdfadd34b78118d6c0cf5bf75e44a4320266643d158230c25ebb55572eaa674` | `4e5ebbf17304c1041f86abb6b4b411a2fa02f15b097c0d6a1c8b1868b280df7c` |
| `cluster-hoststore` | `f5af4d6eec935789da38eb2ae5d96b58feb231b26c54ff37ede1ba41274d5d14` | `fb1599108273254fa63338822887ac6e673feef1ac86cec345db96c7e063901f` |

Both report release 1.7.1 and commit `a15b460`; the matching configuration
files compare byte-for-byte with the isolated tag. These are locally compiled
artifacts, not Apple-signed release binaries. The source evidence verifies
inputs and native build/signature, not reproducibility against an official
package. Installation and live checks are recorded above.

#### Host repair plan reviewed before installation

1. Prefer a corrected official 1.7.1 package containing all three artifacts. If
   building a temporary local repair, use the exact upstream tag and locked
   dependencies to build native macOS arm64 `container-core-clusters` and
   `cluster-hoststore`. Record source commit, toolchain, binary architectures,
   SHA-256 hashes, and `codesign --verify --strict` results before installing.
2. Inspect the active install root and plugin directories immediately before
   mutation. Stage and sign each binary plus its matching upstream `config.toml`
   outside the active plugin directory. The 1.7.1 loader discovers
   `<install-root>/libexec/container-plugins/<name>/config.toml` and
   `<name>/bin/<name>`; for this host the install root was
   `/opt/homebrew/Cellar/container/1.7.1`. Preserve any pre-existing destinations
   in a timestamped backup outside the Cellar, then atomically install only
   `container-core-clusters` and `cluster-hoststore`. Do not modify the bundled
   `cluster` directory. These core service plugins are host runtime changes,
   separate from the versioned helper installation.
3. Before restarting services, inventory *all* nodes using the existing 1.6
   versioned helper and ordinary containers separately, capture their states and
   the selected kubeconfig context, and confirm no running workloads would be
   interrupted. A service restart can stop nodes. Start the repaired services,
   verify service discovery and `container cluster ls --nodes`, and compare
   saved node states and context with the inventory. The new service only lists
   recorded 1.7 clusters; the versioned snapshot list is needed for old nodes.
4. Install the rebuilt versioned helper using the existing backup-preserving
   installer, verify the bundled `cluster` tree is byte-for-byte unchanged, and
   run the documented unit, native build, signal, existing-profile and fresh
   two-version gates, including the alias. Restore initial states and context.
   Roll back by stopping services only after checking workloads, preserving the
   repair artifacts, restoring any backed-up plugin directories (or removing
   only newly added directories), and restarting the previous service set.

The two core service candidates were installed after review, as recorded below.
Installing a shim into Apple's bundled cluster would change that protected tree
and was not done; shared-image-store requires a separate reviewed approach.

The following is the reviewed repair procedure for the observed Homebrew
layout, retained for audit. It is not a general-purpose installer. Recheck all paths, signed artifact hashes, installed package,
all cluster and machine/container states, and selected Kubernetes context at
execution time. Do not restart Container while any workload is running. If
someone has installed either service in the meantime, stop and review it; do
not replace it with this procedure. Run with no concurrent package or plugin
installation operations. Save a checksum inventory of the bundled
`cluster` tree before any action and compare it afterward.

```sh
# Illustrative procedure; repeat all preflight checks before any future use.
plugin_root=/opt/homebrew/Cellar/container/1.7.1/libexec/container-plugins
artifact_root="$PWD/.local/171-upstream-services"
backup_parent="$PWD/.local/cluster-plugin-backups"
for service in container-core-clusters cluster-hoststore; do
  test ! -e "$plugin_root/$service" && test ! -L "$plugin_root/$service" || exit 1
  codesign --verify --strict "$artifact_root/$service/bin/$service" || exit 1
  lipo -verify_arch arm64 "$artifact_root/$service/bin/$service" || exit 1
done
printf '%s  %s\n' \
  7bdfadd34b78118d6c0cf5bf75e44a4320266643d158230c25ebb55572eaa674 "$artifact_root/container-core-clusters/bin/container-core-clusters" \
  f5af4d6eec935789da38eb2ae5d96b58feb231b26c54ff37ede1ba41274d5d14 "$artifact_root/cluster-hoststore/bin/cluster-hoststore" \
  4e5ebbf17304c1041f86abb6b4b411a2fa02f15b097c0d6a1c8b1868b280df7c "$artifact_root/container-core-clusters/config.toml" \
  fb1599108273254fa63338822887ac6e673feef1ac86cec345db96c7e063901f "$artifact_root/cluster-hoststore/config.toml" | shasum -a 256 -c || exit 1
backup_dir=$(mktemp -d "$backup_parent/1.7.1-services.XXXXXX")
stage_dir=$(mktemp -d "$plugin_root/.service-repair.XXXXXX")
printf 'backup: %s\nstage: %s\n' "$backup_dir" "$stage_dir"
printf '%s\n' "$backup_dir" > "$stage_dir/backup-location"
printf '%s\n' absent > "$backup_dir/container-core-clusters.before"
printf '%s\n' absent > "$backup_dir/cluster-hoststore.before"
for service in container-core-clusters cluster-hoststore; do
  ditto "$artifact_root/$service" "$stage_dir/$service"
  codesign --verify --strict "$stage_dir/$service/bin/$service" || exit 1
done
# Recheck both destination paths are still absent immediately before moving.
for service in container-core-clusters cluster-hoststore; do
  test ! -e "$plugin_root/$service" && test ! -L "$plugin_root/$service" || exit 1
done
for service in container-core-clusters cluster-hoststore; do
  mv -n "$stage_dir/$service" "$plugin_root/$service" || exit 1
  test ! -e "$stage_dir/$service" || exit 1
done
```

Record the printed backup and staging paths. If either move or subsequent
verification fails, preserve both the original `absent` receipts and any
installed candidate in that backup directory. After ensuring no workloads
are running, stop services while the candidate plugins are still discoverable,
move each installed candidate directory into the backup rather than deleting
it, and start the prior service set. Check all saved states, the selected
context, and the bundled `cluster` checksum inventory. A change to either
pre-existing destination, or any running workload, invalidates this recipe and
requires a fresh review.

The current `install.sh` embeds `git rev-parse HEAD`. During an uncommitted
merge that is the *pre-merge* commit, so do not use it to label the new helper.
After source review, first create the merge commit and rebuild with that clean
commit as metadata, or explicitly label a dirty build and record a cryptographic
source tree/diff digest. Do not install a helper falsely identifying the old
commit as its complete source. The staged review helper already uses the
explicit `uncommitted-merge` label; it is not an installation or live proof.

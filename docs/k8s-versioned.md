# Native versioned Kubernetes plugin

The `k8s-versioned` branch maintains a native arm64 Kubernetes development
helper alongside Apple's upstream `container k8s` plugin. Its upstream baseline
is **Container 1.6.0**, recorded in
[`scripts/k8s-versioned/upstream-version`](../scripts/k8s-versioned/upstream-version).
The maintained command is **`container k8s-versioned`**. Upstream 1.6.0 still
provisions nodes with Rosetta enabled.

`container k8s-versioned create` always provisions with Rosetta disabled. It
supports pinned `kindest/node` images for Kubernetes v1.36.1 and v1.37.0,
passes the selected version to kubeadm, persists the kubeadm configuration for
restarts, and incorporates upstream's normalized image export for short local
image names. Upstream's CNI options, configured iptables backend, actual-image
version parser and kubeconfig security fix are incorporated.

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

We still need the fork: upstream enables Rosetta and has no `k8s start` command
or our pinned-version selection. Its new restart fix is useful but does not
replace our current-address/version guards, kube-proxy repair, readiness checks
and repeatable live restart gate.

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
container k8s-versioned create --help
container k8s-versioned start --help
```

The installer builds only the helper, preserves locked Swift dependencies,
sets version/source metadata, installs its executable/configuration/kindnet
resource beside the Homebrew plugins, and ad-hoc signs the executable. It does
not replace the CLI or background services. **Every Homebrew Container upgrade
replaces its versioned plugin directory**, so repeat installation after upgrading.
Rebuild for the matching release rather than reinstalling the old helper merely
to restore the command.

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

The probes use a short image name with `imagePullPolicy: Never`, so a successful
probe also verifies CRI name normalization. To exercise the 1.6.0 host build
plugins and loading a locally built short-name image:

```sh
bash scripts/k8s-versioned/build-smoke.sh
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
next=1.6.0  # substitute the NEW_TAG
bash scripts/k8s-versioned/update.sh "$next"
git diff "$previous" "$next" -- Sources/ContainerK8s Sources/Plugins/K8s \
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
  canonical CRI image names and persisted kubeadm configurations. In 1.6.0,
  prefer upstream's normalized image export over our obsolete retag workaround;
  prove this with short-name and locally built image probes.
- If upstream deletes `K8sStart.swift`, retain our guarded implementation and
  registration in `Sources/Plugins/K8s/K8sCommand.swift`.
- Use upstream's actual-image version parser. Our default-image test expects
  v1.36.1, not upstream's v1.35.5. Resolve bootstrap signatures without a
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
git diff --check
bash -n scripts/k8s-versioned/{update,install,test,build-smoke,validate}.sh
bash scripts/k8s-versioned/test.sh
# Upgrade the Homebrew host separately if CLI/server is still older.
# Inspect `container system status`; service restarts can affect other VMs.
bash scripts/k8s-versioned/install.sh
bash scripts/k8s-versioned/build-smoke.sh
K8S_VERSIONED_PROBE_IMAGE=k8s-versioned-validation:local \
  bash scripts/k8s-versioned/validate.sh
# Repeat with fresh profile names when provisioning changes (example above).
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

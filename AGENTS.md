# Maintaining the k8s-versioned fork

This repository carries a native Apple Container Kubernetes development helper.
The primary command is `container cluster-versioned`; `container k8s-versioned` is its
compatibility alias. Keep both on the same executable/resources, preserving
the previous extension under `.local/cluster-plugin-backups/` before replacing
it. Never overwrite the bundled upstream `container cluster` plugin. The Git
branch and maintenance directory remain `k8s-versioned`.
Before updating it, read [docs/k8s-versioned.md](docs/k8s-versioned.md), including
the restart contract and update checklist. All maintenance commands and live
fixtures are under `scripts/k8s-versioned/`; no other repository is required.

- Work on `k8s-versioned`. Preserve its history by merging an explicit upstream
  release tag; do not force-push or reset the maintained branch.
- The current upstream baseline is in `scripts/k8s-versioned/upstream-version`.
- Keep Rosetta disabled. Preserve pinned v1.36.1/v1.36.4/v1.37.0 profiles,
  both persisted configs (`/kind/kubeadm.conf` and
  `/etc/kubernetes/kubeadm-config.yaml`), canonical CRI image names, and
  upstream kubeconfig sanitization and owner-only writes.
  Retain `start` only with its restricted restart contract.
- Run `bash scripts/k8s-versioned/test.sh`, install the matching helper, and run
  `bash scripts/k8s-versioned/validate.sh` before claiming a release compatible.
  These live checks change only the named local development profiles.
- After provisioning changes, validate fresh profiles as well as existing ones;
  a rebuilt helper does not migrate saved VM entrypoints. For build/image-load
  changes, run `build-smoke.sh` and repeat validation with
  `K8S_VERSIONED_PROBE_IMAGE=k8s-versioned-validation:local`.
- After signal/client changes, run `signal-smoke.sh` after `build-smoke.sh`.
  Validate the old command alias with `K8S_VERSIONED_COMMAND=k8s-versioned`.
- Record the actual test environment and results in the validation section of
  `docs/k8s-versioned.md`; failed or skipped checks are not successful evidence.
- This fork does not use Beads. Record maintenance decisions and evidence here.

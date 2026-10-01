# Maintaining the k8s-versioned fork

This repository carries a native Apple Container Kubernetes development helper.
Before updating it, read [docs/k8s-versioned.md](docs/k8s-versioned.md), including
the restart contract and update checklist. All maintenance commands and live
fixtures are under `scripts/k8s-versioned/`; no other repository is required.

- Work on `k8s-versioned`. Preserve its history by merging an explicit upstream
  release tag; do not force-push or reset the maintained branch.
- The current upstream baseline is in `scripts/k8s-versioned/upstream-version`.
- Keep Rosetta disabled. Preserve pinned v1.36.1/v1.37.0 profiles, the persisted
  `/kind/kubeadm.conf`, canonical CRI image aliases, and upstream kubeconfig
  sanitization. Retain `start` only with its restricted restart contract.
- Run `bash scripts/k8s-versioned/test.sh`, install the matching helper, and run
  `bash scripts/k8s-versioned/validate.sh` before claiming a release compatible.
  These live checks change only the named local development profiles.
- Record the actual test environment and results in the validation section of
  `docs/k8s-versioned.md`; failed or skipped checks are not successful evidence.
- This fork does not use Beads. Record maintenance decisions and evidence here.

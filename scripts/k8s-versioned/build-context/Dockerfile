# Copyright © 2026 Apple Inc. and the container project authors.
# Licensed under the Apache License, Version 2.0.
FROM docker.io/library/busybox:1.36.1
COPY marker /usr/local/share/k8s-versioned-marker
RUN test "$(uname -m)" = aarch64 && test "$(cat /usr/local/share/k8s-versioned-marker)" = k8s-versioned-ok

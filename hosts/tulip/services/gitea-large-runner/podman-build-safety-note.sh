#!/usr/bin/env bash
set -euo pipefail

cat <<'EON'
This runner intentionally uses act_runner host mode.
Do not run the act_runner daemon itself inside Podman/Docker in Tulip.
If a workflow needs to build container images, prefer Buildah with explicit
vfs/chroot settings inside the host-mode job, for example:

  export STORAGE_DRIVER=vfs
  buildah bud --isolation=chroot --storage-driver=vfs -f Containerfile -t "$IMAGE_REF" .

Avoid docker buildx / persistent buildx_buildkit containers in this CT.
EON

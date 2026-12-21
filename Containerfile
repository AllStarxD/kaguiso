# KaguISO - the owner's custom bootc image for ThinkPad L14 Gen 1 AMD
# Niri + Dux Shell, Firefox and Dux Files baked in. No KDE/GNOME.
#
# Base image note (verified 2026-12-21): ghcr.io/ublue-os/base-main was
# RETIRED on 2026-12-14 (ublue-os/main README notice). Existing tags remain
# but are no longer updated, so building on it would freeze the OS.
# Universal Blue's own recommendation for a minimal image without a desktop
# is quay.io/fedora/fedora-bootc. That is what we use.
# Tradeoff: fedora-bootc is more minimal than base-main was (no uBlue
# codecs/udev extras pre-applied), so build.sh installs the desktop
# plumbing explicitly. See README.md "Base image decision".

# Allow build scripts to be referenced without being copied into the final image
FROM scratch AS ctx
COPY build_files /
COPY system_files /system_files

# Base Image: Fedora 45 bootc (standard content set: kernel, systemd,
# NetworkManager, podman, rpm-ostree, dnf5, linux-firmware, shim/bootupd)
FROM quay.io/fedora/fedora-bootc:45

### MODIFICATIONS
RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=cache,dst=/var/cache \
    --mount=type=cache,dst=/var/log \
    --mount=type=tmpfs,dst=/tmp \
    bash /ctx/build.sh

### LINTING
RUN bootc container lint

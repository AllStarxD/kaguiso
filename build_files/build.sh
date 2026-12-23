#!/bin/bash
# KaguISO build script. Runs inside the image build (see Containerfile).
# Package sources verified 2026-12-21; see README.md for the full table
# and anything still marked UNVERIFIED.

set -ouex pipefail
# Surface failing line as a GitHub Actions annotation (logs are sign-in gated)
trap 'echo "::error::build.sh failed at line $LINENO: $BASH_COMMAND"' ERR

# Copy system_files/ (greetd config, portal prefs, niri defaults, presets)
cp -avf "/ctx/system_files"/. /

### opencascade note (2026-12-21): the CAD packages in this image are
# hard deps via sonames, NOT orphans: howdy -> python3-opencv ->
# opencv-viz -> vtk -> opencascade-ocaf -> visualization -> draw
# (libTKDraw). Excluding any of them breaks the howdy transaction
# (runs 50869788858, 50871779204). rpm --whatrequires shows nothing
# because the requires are sonames. The only fixable annoyance is
# opencascade-draw's desktop entry in the launcher; removed near the
# end of this script.

### COPRs: Dux Labs only.
# duxlabs/dux-repo = dependencies + apps (dux-files, dux-greeter, dux-search,
#   dux-gop, quickshell/dux-qt-runtime...)
# duxlabs/dms      = DMS stable channel (dms, dms-cli)
# Both publish Fedora 43/44/45 builds. Niri comes from Fedora's own repos
# (26.04 in F45 updates, same version Zirconium shipped), NOT yalter/niri,
# to keep the COPR count down. Tradeoff: Fedora niri lags upstream releases
# by a bit; if a niri feature is ever needed early, enable yalter/niri here.
# fedora-bootc base is minimal: dnf5 copr/config-manager subcommands live
# in dnf5-plugins, which base-main used to pre-include. Install first.
dnf5 install -y dnf5-plugins
dnf5 -y copr enable duxlabs/dux-repo
dnf5 -y copr enable duxlabs/dms
# Howdy + IR emitter: NOT in Fedora repos. Unofficial COPRs.
# alvarogarinf/howdy: verified 2026-12-21, ships real fc45 builds
# (howdy 3.0.2-1.fc45 + python3-dlib providing python3dist(dlib)).
# principis/howdy-beta was tried first: its f45 chroot only contains
# an fc43 build needing python(abi)=3.14/dlib, unsatisfiable on F45.
# IR emitter helper: NOT from COPR anymore. mochaa's package was
# v4.5.0 and its configure crashed on this laptop ("Unable to obtain
# the /dev/videoX path", 2026-12-21). Upstream v7.0.0 (Rust rewrite,
# rootless) is installed from a pinned, sha256-verified tarball below.
# Risk: single-maintainer COPR; if it breaks, image build breaks.
# Mitigation: howdy baked but NOT PAM-activated (see below), so
# dropping it later is a one-line removal with no auth impact.
dnf5 -y copr enable alvarogarinf/howdy

### Codecs: ALL of them (the owner, 2026-12-21). RPM Fusion free+nonfree.
# Ryzen 4450U = AMD iGPU, so mesa-va-drivers-freeworld is the key swap
# (Fedora's mesa-va-drivers omits H.264/H.265 VA-API decode). Full ffmpeg
# replaces ffmpeg-free. Names verified for F45 2026-12-21.
dnf5 install -y \
    "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-$(rpm -E %fedora).noarch.rpm" \
    "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-$(rpm -E %fedora).noarch.rpm"
# ORDER MATTERS: codecs go in BEFORE the desktop stack. The
# --allowerasing installs below erase conflicting packages; when this
# ran after the desktop install, dnf erased niri to resolve them
# (run #11). Early, there is nothing important to erase yet.
dnf5 install -y --allowerasing mesa-va-drivers-freeworld
dnf5 install -y --allowerasing ffmpeg
dnf5 install -y --allowerasing \
    gstreamer1-plugins-bad-freeworld \
    gstreamer1-plugins-ugly \
    gstreamer1-plugins-good \
    gstreamer1-plugin-libav \
    gstreamer1-vaapi \
    libva-utils
# OpenH264 from Fedora's Cisco repo (mozilla-openh264 for Firefox).
dnf5 config-manager setopt fedora-cisco-openh264.enabled=1 || true
dnf5 install -y openh264 mozilla-openh264 gstreamer1-plugin-openh264 || true
# Disable RPM Fusion + Cisco repos on final image, same rationale as COPRs:
# updates arrive via image builds. Tradeoff: no on-device dnf installs
# from these repos; re-enable manually if ever needed (layering warning).
dnf5 config-manager setopt 'rpmfusion-*.enabled=0' || true
dnf5 config-manager setopt fedora-cisco-openh264.enabled=0 || true

### Desktop stack
# Fedora niri Recommends alacritty/fuzzel/swaylock/waybar; DMS provides
# bar/launcher/lock and foot is the terminal, so exclude weak deps here.
dnf5 install -y --setopt=install_weak_deps=False \
    niri \
    dms \
    dms-cli \
    dux-greeter \
    dux-files-git \
    dux-edit-git \
    dux-calendar-git \
    dux-search \
    dux-icons \
    dux-gop \
    material-symbols-fonts \
    matugen \
    xwayland-satellite \
    xorg-x11-server-Xwayland

### Login / session plumbing (borrowed from Zirconium's package choices)
dnf5 install -y \
    greetd \
    greetd-selinux \
    polkit \
    gnome-keyring \
    gnome-keyring-pam \
    gcr \
    xdg-desktop-portal \
    xdg-desktop-portal-gtk \
    xdg-desktop-portal-gnome \
    xdg-user-dirs \
    udisks2 \
    gvfs \
    gvfs-mtp \
    gvfs-smb \
    gvfs-nfs \
    gvfs-gphoto2

### Audio / networking / hardware (fedora-bootc base is minimal; be explicit)
dnf5 install -y \
    NetworkManager-wifi \
    NetworkManager-bluetooth \
    bluez \
    pipewire \
    pipewire-pulseaudio \
    pipewire-alsa \
    wireplumber \
    alsa-sof-firmware \
    amd-gpu-firmware \
    iwlwifi-mvm-firmware \
    mesa-dri-drivers \
    fwupd \
    bolt

### Power profiles: tuned + tuned-ppd so DMS power-profile switching works
### out of the box. DMS talks to the net.hadess.PowerProfiles D-Bus API;
### tuned-ppd provides it, translating to tuned profiles via
### /etc/tuned/ppd.conf. power-profiles-daemon provides the same API and
### conflicts with tuned-ppd, do NOT install it (asserted below).
###
### Zirconium lesson (2026-12-16): tuned-ppd was dead on fresh install
### because /var/log/tuned was labeled var_log_t, not tuned_log_t, and
### tuned-ppd crashed opening its log. The tuned RPM only owns that dir
### as %ghost, so it is created at runtime inheriting the parent label.
### The fix shipped in this image is a tmpfiles.d entry
### (system_files/usr/lib/tmpfiles.d/kaguiso-tuned.conf: `d` + recursive
### `Z` relabel, runs early every boot). Build-time restorecon alone
### would NOT fix deployed systems: image /var is only materialized on
### initial install (bootc switch/upgrade keeps existing /var), and this
### build mounts a cache over /var/log anyway. We still attempt/log it
### below for build-log visibility, non-fatally.
dnf5 install -y \
    tuned \
    tuned-ppd

# The tuned-ppd package default /etc/tuned/ppd.conf already carries the
# exact mapping we want (verified 2026-12-21 against Fedora docs):
#   default=balanced, battery_detection=true, sysfs_acpi_monitor=true
#   power-saver=powersave, balanced=balanced,
#   performance=throughput-performance, battery: balanced=balanced-battery
# So do NOT ship a duplicate config in system_files; instead assert the
# package default at build time so an upstream change fails loudly here
# rather than silently changing laptop behavior.
grep -qx 'default=balanced' /etc/tuned/ppd.conf
grep -qx 'battery_detection=true' /etc/tuned/ppd.conf
grep -qx 'power-saver=powersave' /etc/tuned/ppd.conf
grep -qx 'balanced=balanced' /etc/tuned/ppd.conf
grep -qx 'performance=throughput-performance' /etc/tuned/ppd.conf
grep -qx 'balanced=balanced-battery' /etc/tuned/ppd.conf
# The tuned profiles those names map to must actually exist.
for p in powersave balanced balanced-battery throughput-performance; do
    test -d "/usr/lib/tuned/profiles/$p"
done
# power-profiles-daemon must not be present (same D-Bus API, conflicts).
if rpm -q power-profiles-daemon >/dev/null 2>&1; then
    echo "ERROR: power-profiles-daemon installed; tuned-ppd must own the PowerProfiles API" >&2
    exit 1
fi
# Best-effort build-time label fix + visibility. Non-fatal: SELinux
# tooling/policy may be absent or unlabeled in the build container, and
# /var/log is a cache mount here. The tmpfiles.d entry above is the
# mechanism that actually guarantees labeling on the deployed system.
mkdir -p /var/log/tuned || true
if command -v restorecon >/dev/null 2>&1; then
    restorecon -Rv /var/log/tuned || \
        echo "WARN: restorecon /var/log/tuned failed in build env (tmpfiles.d handles it at boot)"
else
    echo "WARN: restorecon not available in build env (tmpfiles.d handles labeling at boot)"
fi
ls -Zd /var/log/tuned || true
test -f /usr/lib/tmpfiles.d/kaguiso-tuned.conf

### Apps the owner actually wants baked in (the whole point of this image)
# upower: DMS battery panel + charge-limit setting (UPower
# EnableChargeThreshold -> sysfs charge_control_end_threshold; ThinkPad
# supports thresholds). fprintd deliberately ABSENT: this L14 has no
# fingerprint reader (confirmed 2026-12-21), it has an IR Windows Hello
# camera instead.
# howdy: IR face unlock, package ONLY. linux-enable-ir-emitter v7
# is installed from the pinned upstream tarball further below.
# Do NOT wire Howdy into any PAM stack in the image. Enrollment
# (sudo howdy add) + PAM edits are a manual user step, and only for
# sudo + the DMS lock screen custom service. NOT the greeter: the
# owner explicitly does not want greeter face unlock (2026-12-22).
# Convenience-grade security, never sole auth. If the howdy package
# ships a pam.d snippet, it must not be referenced by
# system-auth/greetd/sudo stacks by default.
# v4l-utils: v4l2-ctl for camera debugging (was missing on-device).
# git: brew (owner's CLI tool source) needs it; was missing on laptop.
# cava + kf6-kimageformats: DMS optional deps (system check), audio
# visualizer + extra Qt image formats. cups-pk-helper/printing
# deliberately skipped (owner, 2026-12-23).
dnf5 install -y \
    firefox \
    foot \
    tailscale \
    brightnessctl \
    playerctl \
    grim \
    slurp \
    upower \
    howdy \
    v4l-utils \
    cava \
    kf6-kimageformats \
    fastfetch \
    flatpak \
    distrobox \
    just \
    git \
    wl-clipboard \
    fish \
    glibc-langpack-en \
    glibc-langpack-es \
    xdg-terminal-exec

### Fonts: Adwaita Mono for Foot (NO Maple Mono), Adwaita Sans + Noto emoji
dnf5 install -y \
    adwaita-mono-fonts \
    adwaita-sans-fonts \
    default-fonts \
    default-fonts-core-emoji \
    google-noto-color-emoji-fonts

### TPM2 LUKS auto-unlock support.
# Secure Boot verified working on the L14 2026-12-21. Owner enrolls
# after this build lands:
#   systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7+14 /dev/nvme0n1p3
# (no PIN; passphrase slot stays as fallback). systemd-cryptsetup's
# TPM2 plugin ships in the systemd package; it needs tpm2-tss libs in
# the initramfs, which the dracut drop-in (system_files) now adds via
# the tpm2-tss dracut module. tpm2-tools is for on-device debugging
# (tpm2_pcrread etc.), harmless to bake.
dnf5 install -y tpm2-tss tpm2-tools

### Desktop defaults the fedora-bootc appliance base lacks (audit
### 2026-12-23, owner approved same day).
# firewalld: base ships NO firewall; Silverblue/Workstation enable it.
# Laptop runs sshd + tailnet, untrusted WiFi must not reach inbound.
# Default zone public (ssh allowed, set explicitly in Services below);
# tailscale0 falls in default zone, ssh service covers tailnet SSH,
# tailscaled manages its own nft rules alongside firewalld.
# zram-generator-defaults: Fedora desktop zram swap (min(ram/2, 8G));
# base had generator but no config, so Swap 0B and oomd killed apps.
dnf5 install -y \
    firewalld \
    zram-generator-defaults

### Plymouth graphical boot splash.
# Packages + spinner theme, dracut drop-in (system_files) adds the
# plymouth module, initramfs regenerated for the image kernel, and
# rhgb/quiet kargs via system_files/usr/lib/bootc/kargs.d/.
dnf5 install -y plymouth plymouth-system-theme plymouth-theme-spinner || dnf5 install -y plymouth plymouth-system-theme
plymouth-set-default-theme spinner || plymouth-set-default-theme bgrt || true
kver=$(cd /usr/lib/modules && echo *)
dracut -vf "/usr/lib/modules/$kver/initramfs.img" "$kver"
# Verify TPM2 support actually landed in the initramfs; without it
# TPM2 LUKS unlock silently falls back to passphrase at boot.
if command -v lsinitrd >/dev/null 2>&1; then
    # Capture first: lsinitrd | grep -q under pipefail dies on SIGPIPE
    # and reports false even when tpm2 is present (run 50874744411).
    lsinitrd "/usr/lib/modules/$kver/initramfs.img" > /tmp/lsinitrd.txt || true
    if grep -qi 'libtss2\|tpm2' /tmp/lsinitrd.txt; then
        echo "ok: tpm2 present in initramfs"
        grep -i 'libtss2\|tpm2' /tmp/lsinitrd.txt | head -5 || true
    else
        echo "::error::no tpm2 in initramfs; TPM2 LUKS unlock would not work"
        exit 1
    fi
else
    echo "WARN: lsinitrd unavailable in build env; initramfs tpm2 unverified"
fi

# Disable COPRs so they don't stay enabled on the final image.
# (Packages stay installed; updates arrive via new image builds.)
dnf5 -y copr disable duxlabs/dux-repo
dnf5 -y copr disable duxlabs/dms
dnf5 -y copr disable alvarogarinf/howdy

### linux-enable-ir-emitter v7.0.0, pinned upstream tarball.
# Replaces the mochaa COPR v4.5.0 package, whose configure crashed
# on this laptop (2026-12-21). v7 is a rootless rewrite: configure
# runs as the normal user, config lives in
# ~/.config/linux-enable-ir-emitter.toml, and Howdy integration is a
# pam_exec line added manually before pam_howdy in sudo + DMS lock
# custom service only (never greeter, see above). Tarball verified
# 2026-12-22: single x86-64 ELF binary, glibc-only deps, runs
# --version fine. Pinned sha256; build fails on mismatch.
IR_EMITTER_VERSION=7.0.0
IR_EMITTER_SHA256=b5ea03b8a058b4d028d7c54dbd307b4bac2159a32cd2999da06cadc692907375
curl -fsSL -o /tmp/linux-enable-ir-emitter.tar.gz \
    "https://github.com/EmixamPP/linux-enable-ir-emitter/releases/download/${IR_EMITTER_VERSION}/linux-enable-ir-emitter-${IR_EMITTER_VERSION}-release-x86-64.tar.gz"
echo "${IR_EMITTER_SHA256}  /tmp/linux-enable-ir-emitter.tar.gz" | sha256sum -c -
tar -xzf /tmp/linux-enable-ir-emitter.tar.gz -C /tmp linux-enable-ir-emitter
install -m 0755 /tmp/linux-enable-ir-emitter /usr/bin/linux-enable-ir-emitter
rm -f /tmp/linux-enable-ir-emitter.tar.gz /tmp/linux-enable-ir-emitter
linux-enable-ir-emitter --version | grep -qx "linux-enable-ir-emitter ${IR_EMITTER_VERSION}"

### Services
# greetd is the display manager; its config (system_files/etc/greetd/)
# points at dms-greeter running under niri.
# greetd's unit only has [Install] Alias=display-manager.service;
# systemctl enable fails in the build container (run #9, 2026-12-21).
# Create the alias symlink directly; graphical.target wants it.
ln -sf /usr/lib/systemd/system/greetd.service /etc/systemd/system/display-manager.service
systemctl set-default graphical.target

systemctl enable tuned.service
systemctl enable tuned-ppd.service
systemctl enable NetworkManager.service
systemctl enable bluetooth.service
# bootc-fetch-apply-updates.timer (Fedora bootc default) auto-applies
# updates and forcibly reboots; it rebooted the laptop unannounced on
# 2026-12-23. Mask it: updates are manual (bootc upgrade + reboot),
# notification over forced reboot.
test -f /usr/lib/systemd/system/bootc-fetch-apply-updates.timer
systemctl mask bootc-fetch-apply-updates.timer
# Firewall on, desktop-style. Explicit default zone + ssh so enabling
# it cannot lock out SSH (LAN or tailnet) on first boot after upgrade.
systemctl enable firewalld.service
# firewall-offline-cmd exits nonzero on ZONE_ALREADY_SET /
# ALREADY_ENABLED; assertions below verify the end state instead.
firewall-offline-cmd --set-default-zone=public || true
firewall-offline-cmd --zone=public --add-service=ssh || true
# Trim appliance/server units with no matching hardware/use on this
# laptop (audit 2026-12-23): no WWAN, no RAID/LVM, no clevis, homed
# deferred, sssd enabled-but-absent, wait-online only delays boot.
# Mask (not just disable) so presets cannot re-enable them.
# Kept deliberately: avahi (mDNS, desktop-normal), kmsconvt@
# (console fallback, harmless), countme timer (owner choice, pending).
for unit in ModemManager.service mdmonitor.service raid-check.timer \
            lvm2-monitor.service irqbalance.service systemd-homed.service \
            clevis-luks-askpass.path NetworkManager-wait-online.service \
            sssd.service; do
    systemctl mask "$unit"
done
# Flathub-only policy: Fedora Flatpak remote must not appear on
# reinstall (marker file currently suppresses it on the laptop).
systemctl mask flatpak-add-fedora-repos.service
# fwupd is D-Bus activated and ships no [Install] section; enable fails.
systemctl enable fwupd.service || echo "fwupd: D-Bus activated, no enable needed"
# dms.service: user preset does not apply to pre-existing users (first
# boot 2026-12-21: preset enabled, unit disabled). Ship the wants
# symlink directly so DMS starts with the niri session for every user.
mkdir -p /etc/systemd/user/niri.service.wants
ln -sf /usr/lib/systemd/user/dms.service /etc/systemd/user/niri.service.wants/dms.service

# User services are enabled via preset file:
# system_files/usr/lib/systemd/user-preset/01-kaguiso.preset
# (dms.service, gnome-keyring-daemon, pipewire/wireplumber sockets are
# normally preset-enabled by their packages; the preset makes it explicit.)

# Flathub remote, system-wide, so Flatpaks work out of the box.
# Desktop reference (fedoradesktop, queried 2026-12-21): dms/dms-cli 2.2.0,
# dux-edit-git + dux-files-git, dux-icons, matugen 4.2.0, quickshell 0.3.2.
# KaguISO uses -git variants where they exist (files/edit/calendar) to
# match desktop; greeter/search/icons/gop have release-only or desktop
# runs release. Terminal: foot only (laptop, lightweight; kitty dropped).
# Tailscale: package only, NOT enabled/authed in image. No separate
# Headscale client exists; `tailscale up --login-server=<headscale>` is it.
# NectarLink (AppImage), Kagu Video, DMS plugins: user-level in home,
# deliberately NOT baked. Howdy/IR-emitter: baked, NOT PAM-activated.
# UNVERIFIED: exact mechanism on fedora-bootc base; uBlue images ship a
# flatpak-add-flathub-repos.service. This direct remote-add is the simple
# equivalent but must be confirmed on first boot (see README open items).
flatpak remote-add --system --if-not-exists flathub \
    https://dl.flathub.org/repo/flathub.flatpakrepo || true

# Sanity checks: fail the build loudly if key binaries are missing,
# instead of discovering it at the login screen.
# (command -v niri failed run #10 despite /usr/bin/niri in the package;
# check paths directly and annotate what is actually present.)
for bin in niri dms dms-greeter dfiles firefox foot tailscale ffmpeg \
           tuned-adm tuned-ppd howdy linux-enable-ir-emitter v4l2-ctl cava upower fish plymouth git \
           systemd-cryptenroll tpm2_pcrread; do
    if [ ! -x "/usr/bin/$bin" ] && [ ! -x "/usr/sbin/$bin" ]; then
        echo "::error::missing binary $bin (PATH=$PATH; rpm: $(rpm -q "$bin" 2>&1 | head -1); ls /usr/bin/$bin: $(ls -la "/usr/bin/$bin" 2>&1))"
        exit 1
    fi
    echo "ok: $bin"
done
# Howdy must not be auto-wired into PAM stacks by the package:
if grep -rqs howdy /etc/pam.d/system-auth /etc/pam.d/password-auth /etc/pam.d/greetd /etc/pam.d/sudo 2>/dev/null; then
    echo "ERROR: howdy found in a PAM stack; activation is a first-boot user step" >&2
    exit 1
fi
for pkg in alacritty fuzzel swaylock waybar; do
    if rpm -q "$pkg" >/dev/null 2>&1; then echo "::error::$pkg present; weak-dep exclusion failed"; exit 1; fi
done
# opencascade packages stay (hard deps, see note at top); hide the
# Draw shell from the launcher by removing its desktop entry.
rm -f /usr/share/applications/*[Cc]ascade*.desktop \
      /usr/share/applications/*[Dd]raw*.desktop
if ls /usr/share/applications/ | grep -qi cascade; then
    echo "::error::opencascade desktop entry still present"
    exit 1
fi
echo "ok: no opencascade desktop entry"
test -f /etc/niri/local.kdl
test -L /etc/systemd/user/niri.service.wants/dms.service
test -f /etc/greetd/config.toml
test -f /etc/tuned/ppd.conf
test -f /usr/lib/tmpfiles.d/kaguiso-tuned.conf
# tuned + tuned-ppd must be enabled so power profiles work first boot.
# systemctl is-enabled works offline against the image root; fall back
# to checking the enablement symlink if it ever needs a running systemd.
for unit in tuned.service tuned-ppd.service; do
    if ! systemctl is-enabled "$unit" >/dev/null 2>&1; then
        ls /etc/systemd/system/*.target.wants/"$unit" >/dev/null
    fi
    echo "$unit enabled"
done
# Auto-update timer must stay masked (see Services section).
if [ "$(systemctl is-enabled bootc-fetch-apply-updates.timer 2>/dev/null)" != "masked" ]; then
    echo "::error::bootc-fetch-apply-updates.timer is not masked"
    exit 1
fi
echo "ok: bootc-fetch-apply-updates.timer masked"
# Audit batch 2026-12-23 assertions.
if ! systemctl is-enabled firewalld.service >/dev/null 2>&1; then
    echo "::error::firewalld.service not enabled"
    exit 1
fi
grep -qx 'DefaultZone=public' /etc/firewalld/firewalld.conf
# ssh may come from package zone file if add-service was a no-op.
grep -qs '<service name="ssh"/>' /etc/firewalld/zones/public.xml \
    /usr/lib/firewalld/zones/public.xml || {
    echo "::error::ssh not allowed in public zone"
    exit 1
}
echo "ok: firewalld enabled, public zone, ssh allowed"
# zram config from zram-generator-defaults must be present.
if [ ! -f /usr/lib/systemd/zram-generator.conf ] && [ ! -f /etc/systemd/zram-generator.conf ]; then
    echo "::error::no zram-generator.conf; zram swap would not be created"
    exit 1
fi
echo "ok: zram-generator config present"
grep -qx 'AutomaticUpdatePolicy=none' /etc/rpm-ostreed.conf
echo "ok: rpm-ostree AutomaticUpdatePolicy=none"
grep -qx 'SystemMaxUse=500M' /etc/systemd/journald.conf.d/10-kaguiso.conf
echo "ok: journal SystemMaxUse cap shipped"
for unit in ModemManager.service mdmonitor.service raid-check.timer \
            lvm2-monitor.service irqbalance.service systemd-homed.service \
            clevis-luks-askpass.path NetworkManager-wait-online.service \
            sssd.service flatpak-add-fedora-repos.service; do
    if [ "$(systemctl is-enabled "$unit" 2>/dev/null)" != "masked" ]; then
        echo "::error::$unit is not masked"
        exit 1
    fi
done
echo "ok: server-ish units + flatpak-add-fedora-repos masked"

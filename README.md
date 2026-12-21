# KaguISO

Personal bootc image for a ThinkPad L14 Gen 1 AMD. Personal usage, not a distro.

## Includes

- Fedora 45 bootc base
- Niri + Dux Shell (DMS, Dux Files/Edit/Calendar/Search, greeter)
- Firefox, Foot terminal
- Full codecs (RPM Fusion, freeworld VA-API, ffmpeg, OpenH264)
- tuned + tuned-ppd power profiles
- Tailscale client, Flatpak with Flathub, Distrobox
- Howdy + IR emitter packages (not PAM-activated)

## Switch / install

From an existing Fedora Atomic / bootc system:

```bash
sudo bootc switch ghcr.io/allstarxd/kaguiso:latest
```

Then reboot. ISO/disk images can be built with the `build-disk` workflow.

## Verify image signature

```bash
cosign verify --key cosign.pub ghcr.io/allstarxd/kaguiso:latest
```

## Build

GitHub Actions builds and signs the image on push to `main` and daily.
Local build: `just build`.

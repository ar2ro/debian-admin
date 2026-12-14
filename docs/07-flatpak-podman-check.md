# 07 · Flatpak and Podman check (step `apps_check`)

Flatpak and Podman were installed and configured in [06](06-clean-snapshot-and-kde.md). This only verifies them. Both are ready after you have logged out and in again.

```bash
command -v podman flatpak                  # both paths are printed
flatpak remotes                            # flathub is listed
flatpak override --user --show             # contains filesystems=/data
podman info | grep -i graphroot            # must be inside your home
```

`graphroot` must start with your home folder (for example `/home/you/.local/share/containers/storage`). Rootless Podman then keeps its images in your own subvolume, which a rollback does not touch. If it points anywhere else, stop and look at `podman info`.

Rollbacks do not touch Flatpak or Podman data: they live in `@flatpak`, `@containers` and `@home`.

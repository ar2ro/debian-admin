# 07 · Flatpak and Podman (steps `flatpak`, `podman` and `apps_check`)

Parts `flatpak` and `podman`. Each is installed by its own step, and `apps_check` verifies whichever you chose. Both are ready to use after you have logged out and in again. Rollbacks do not touch their data: it lives in `@flatpak`, `@containers` and `@home`.

## Flatpak (step `flatpak`)

```bash
sudo apt install flatpak
sudo apt install plasma-discover-backend-flatpak      # only if you also installed KDE
flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak override --user --filesystem=/data            # gives ALL Flatpak apps access to /data
```

## Podman (step `podman`)

```bash
sudo apt install podman
```

## Check (step `apps_check`)

For Flatpak:

```bash
command -v flatpak                         # a path is printed
flatpak remotes                            # flathub is listed
flatpak override --user --show             # contains filesystems=/data
```

For Podman:

```bash
command -v podman                          # a path is printed
podman info | grep -i graphroot            # must be inside your home
```

`graphroot` must start with your home folder (for example `/home/you/.local/share/containers/storage`). Rootless Podman then keeps its images in your own subvolume, which a rollback does not touch. If it points anywhere else, stop and look at `podman info`.

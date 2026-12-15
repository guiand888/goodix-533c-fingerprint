# Goodix 533c Fingerprint Sensor Driver

[![standard-readme compliant](https://img.shields.io/badge/readme%20style-standard-brightgreen.svg?style=flat-square)](https://github.com/RichardLitt/standard-readme)

Build and install the Goodix 27c6:533c fingerprint reader driver (Dell XPS 13 9300) on Fedora and openSUSE.

Builds libfprint with TOD support in a per-distro podman container, then installs it with the proprietary Goodix 53xc module, fprintd and PAM integration. Targets Fedora 44 and openSUSE Tumbleweed.

## Table of Contents

- [Install](#install)
- [Usage](#usage)
- [Maintenance](#maintenance)
- [License](#license)

## Install

Requirements on the host: `git`, `podman`, and `sudo`. Optionally `nix` + `direnv` for lint tooling.

```sh
git clone --recurse-submodules <repo-url> fingerprint
cd fingerprint
direnv allow        # optional: or `nix develop`
```

Already cloned without submodules: `git submodule update --init`.

## Usage

Build, then install:

```sh
./build.sh          # output goes to ./output/<distro>/
./install.sh        # prompts before overwriting existing files
```

Then enroll and test:

```sh
fprintd-enroll
fprintd-verify
```

| Script       | Flag                      | Effect                                        |
| ------------ | ------------------------- | --------------------------------------------- |
| `build.sh`   | `--distro fedora\|opensuse` | Target distro (default: detected from host)   |
| `build.sh`   | `--no-cache`              | Rebuild the container image from scratch      |
| `install.sh` | `--distro fedora\|opensuse` | Install this distro's build (default: detected) |
| `install.sh` | `--yes`                   | Overwrite without prompting                   |
| `install.sh` | `--dry-run`               | Print actions, change nothing                 |

`install.sh` installs fprintd, copies the build, reloads udev, restores SELinux contexts, blocks distro libfprint upgrades (a dnf drop-in, `/etc/dnf/libdnf5.conf.d/90-goodix-libfprint.conf`, or zypper locks on `libfprint-2-2` and `libfprint-2-tod1`), restarts fprintd, and enables fingerprint authentication in PAM.

On Fedora, PAM is set up with authselect's `with-fingerprint` feature. On openSUSE, `pam_fprintd` is added to `sudo`, `sudo -i` and polkit only, through copies of the vendor files in `/etc/pam.d`. It is kept out of `common-auth`, which GDM's password login includes and would then wait on the reader. The GNOME lock screen needs no change, as it uses GDM's own `gdm-fingerprint` service. TTY login and the first GNOME login stay password only. Tumbleweed's `sudo` asks for root's password by default, so it offers the fingerprint only with `Defaults:<user> !targetpw`.

## Maintenance

- **After a distro libfprint update or reinstall:** re-run `./install.sh`.
- **PAM overrides (openSUSE):** the `sudo`, `sudo-i` and `polkit-1` files in `/etc/pam.d` replace the vendor files in `/usr/lib/pam.d`, so later vendor changes do not reach them.
- **Set up with v1.0.1 or earlier (openSUSE):** `pam_fprintd` is still in `common-auth`; re-run `./install.sh`, then run `sudo pam-config -d --fprintd` once.
- **Set up with v1.1.0 or earlier (Fedora):** if `/etc/dnf/dnf.conf` already had an `excludepkgs=` line, `libfprint` was not excluded; re-run `./install.sh`.
- **Bump versions:** check out a new tag/commit in `vendor/libfprint` or `vendor/libfprint-2-tod1-goodix`, commit the updated submodule pointer, re-run both scripts. Pins: libfprint `v1.95.2+tod1`, Goodix module `ubuntu/jammy-devel` (53xc 0.0.6).
- **Driver does not load:** pin libfprint to `v1.94.10+tod1`, then `v1.94.5+tod1`; check `journalctl -u fprintd`.
- **Revert to stock:** delete `/etc/dnf/libdnf5.conf.d/90-goodix-libfprint.conf`, and any `excludepkgs=libfprint*` line that v1.1.0 or earlier left in `/etc/dnf/dnf.conf` (or `zypper rl libfprint-2-2 libfprint-2-tod1`), then `dnf reinstall libfprint` / `zypper in -f libfprint-2-2 libfprint-2-tod1`. On openSUSE, also delete the `pam_fprintd` line from `/etc/pam.d/sudo`, `sudo-i` and `polkit-1`; keep the files if they hold other edits.

## License

The scripts and configuration in this repository are licensed under [AGPL-3.0-only](LICENSE).

Vendored components keep their own terms and are not covered by the AGPL:

- `vendor/libfprint`: LGPL-2.1+.
- `vendor/libfprint-2-tod1-goodix`: the Goodix 53xc TOD module is proprietary and not owned by this project. It is redistributed unmodified from the upstream repository under Goodix's terms (see `vendor/libfprint-2-tod1-goodix/debian/copyright`).

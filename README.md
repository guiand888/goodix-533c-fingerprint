# Goodix 27c6:533c fingerprint reader (Dell XPS 13 9300)

Builds [libfprint with TOD support](https://gitlab.freedesktop.org/3v1n0/libfprint) and installs it
together with Dell/Canonical's proprietary Goodix 53xc TOD module (`ubuntu/jammy-devel`, v0.0.6).
Targets Fedora 44 and openSUSE Tumbleweed.

```
direnv allow          # or: nix develop   (git, shellcheck, shfmt)
./build.sh            # podman build for this host's distro -> ./output/<distro>/
./install.sh          # prompts before overwriting existing files; --yes / --dry-run available
fprintd-enroll
```

- Builds run in a per-distro container (`containers/`) so binaries match the host glibc;
  Nix only provides tooling. `podman` must come from the host.
- Pins: `vendor/libfprint` @ `v1.95.2+tod1`, `vendor/libfprint-2-tod1-goodix` @ `ubuntu/jammy-devel`.
  If the blob fails to load, fall back to `v1.94.10+tod1`, then `v1.94.5+tod1`.
- The distro's libfprint is excluded from upgrades (dnf `excludepkgs`, zypper lock). Re-run
  `./install.sh` after any forced reinstall.

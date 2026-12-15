#!/usr/bin/env bash
# Install the output of build.sh onto this host (Fedora / openSUSE Tumbleweed).
# Existing, differing files are shown and overwritten only after confirmation.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"

usage() {
  cat <<USAGE
Usage: ./install.sh [--distro fedora|opensuse] [--yes] [--dry-run]

  --distro   which ./output/<distro> to install (default: auto-detect)
  --yes      overwrite existing files without prompting
  --dry-run  show what would be done, change nothing
USAGE
}

distro=""
assume_yes=0
dry=0
while [ $# -gt 0 ]; do
  case "$1" in
    --distro) distro=${2:?--distro needs a value}; shift 2 ;;
    --yes | -y) assume_yes=1; shift ;;
    --dry-run) dry=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done
distro=${distro:-$(detect_distro)}
OUT=$ROOT/output/$distro
[ -f "$OUT/MANIFEST" ] || die "$OUT/MANIFEST not found; run ./build.sh --distro $distro first"

if [ "$dry" -eq 0 ] && [ "$EUID" -ne 0 ]; then
  log "Re-running with sudo"
  exec sudo -- "$0" "$@"
fi

run() {
  if [ "$dry" -eq 1 ]; then printf '  [dry-run] %s\n' "$*"; else "$@"; fi
}

confirm() {
  if [ "$assume_yes" -eq 1 ] || [ "$dry" -eq 1 ]; then
    [ "$dry" -eq 1 ] && printf '  [dry-run] would ask: %s\n' "$1"
    return 0
  fi
  local ans=""
  # Probe the terminal separately: read -p prompts on stderr, so it must not be redirected.
  { : </dev/tty; } 2>/dev/null || die "no terminal to confirm on; re-run with --yes"
  read -r -p "$1 [y/N] " ans </dev/tty || die "no answer; re-run with --yes"
  [[ $ans =~ ^[Yy]$ ]]
}

if [ "$distro" = opensuse ]; then
  # Container images track Tumbleweed's latest; a host behind it may lack newer libs.
  warn "Built against current Tumbleweed; if the host is older, run 'zypper dup' first."
fi

# ---------------------------------------------------------------- packages
log "Installing fprintd and runtime libraries"
case "$distro" in
  fedora)
    run dnf install -y fprintd fprintd-pam glib2 libgusb libgudev pixman nss libusb1 ;;
  opensuse)
    run zypper --non-interactive install fprintd fprintd-pam glib2-tools libgusb2 libgudev-1_0-0 libpixman-1-0 mozilla-nss libusb-1_0-0 ;;
esac

# ---------------------------------------------------------------- files
log "Installing files"
installed=()
while IFS=$'\t' read -r kind mode path extra; do
  dest=/$path
  case "$kind" in
    f)
      if [ -e "$dest" ] || [ -L "$dest" ]; then
        if [ -f "$dest" ] && [ "$(sha256sum "$dest" | cut -d' ' -f1)" = "$extra" ]; then
          continue
        fi
        confirm "Overwrite existing $dest?" || { warn "skipped $dest"; continue; }
      fi
      run install -Dm"$mode" "$OUT/root/$path" "$dest" ;;
    l)
      if [ -e "$dest" ] || [ -L "$dest" ]; then
        [ "$(readlink "$dest" 2>/dev/null || true)" = "$extra" ] && continue
        confirm "Replace existing $dest?" || { warn "skipped $dest"; continue; }
      fi
      run mkdir -p "$(dirname "$dest")"
      run ln -sfn "$extra" "$dest" ;;
  esac
  installed+=("$dest")
done <"$OUT/MANIFEST"

run mkdir -p /var/lib/fprint/goodix

# ---------------------------------------------------------------- system integration
log "Refreshing linker cache and udev"
run ldconfig
run udevadm control --reload
run udevadm trigger --subsystem-match=usb --attr-match=idVendor=27c6

if command -v selinuxenabled >/dev/null && selinuxenabled && [ "${#installed[@]}" -gt 0 ]; then
  log "Restoring SELinux contexts"
  run restorecon -RF /usr/lib64/libfprint-2 /usr/lib64/libfprint-2.so* /usr/lib/udev/rules.d /var/lib/fprint
fi

log "Preventing the distro from replacing libfprint"
case "$distro" in
  fedora)
    # A drop-in, not dnf.conf: a second excludepkgs= line in one file replaces the first, while
    # settings from separate files are added together.
    run install -Dm644 /dev/stdin /etc/dnf/libdnf5.conf.d/90-goodix-libfprint.conf <<'CONF'
[main]
excludepkgs=libfprint*
CONF
    # grep reads all of dnf's output (no -q), so pipefail cannot turn a match into a failure.
    [ "$dry" -eq 1 ] || dnf --dump-main-config 2>/dev/null | grep '^excludepkgs = .*libfprint' >/dev/null ||
      warn "dnf is not excluding libfprint; check for an empty excludepkgs= line in its configuration" ;;
  opensuse)
    # The build overwrites files of both packages; updating either one alone breaks fprintd.
    for pkg in libfprint-2-2 libfprint-2-tod1; do
      zypper locks 2>/dev/null | grep -q "| $pkg " || run zypper --non-interactive addlock "$pkg"
    done ;;
esac

log "Enabling fprintd"
run systemctl daemon-reload
run systemctl unmask fprintd.service
run systemctl restart fprintd.service || warn "fprintd did not start; see: journalctl -u fprintd"

log "Enabling fingerprint authentication in PAM"
case "$distro" in
  fedora)
    if authselect current >/dev/null 2>&1; then
      run authselect enable-feature with-fingerprint
      run authselect apply-changes
    else
      warn "no authselect profile active; enable fingerprint auth manually"
    fi ;;
  opensuse)
    # Not `pam-config -a --fprintd`: it edits common-auth, which GDM's password login includes, so
    # that login waits on the reader. GDM already has its own gdm-fingerprint service.
    active='^[[:space:]]*auth[[:space:]].*pam_fprintd'
    for svc in sudo sudo-i polkit-1; do
      pam=/etc/pam.d/$svc
      if [ ! -e "$pam" ]; then
        [ -e "/usr/lib/pam.d/$svc" ] || { warn "no PAM file for $svc, skipped"; continue; }
        run install -m644 "/usr/lib/pam.d/$svc" "$pam"
      fi
      grep -qs "$active" "$pam" && continue
      run sed -i '/^auth[[:space:]]\+include[[:space:]]\+common-auth/i auth     sufficient     pam_fprintd.so max-tries=1 timeout=10' "$pam"
      [ "$dry" -eq 1 ] || grep -qs "$active" "$pam" || warn "could not add pam_fprintd to $pam, add it by hand"
    done
    if grep -qs "$active" /etc/pam.d/common-auth; then
      warn "pam_fprintd is in common-auth, which delays GDM password logins; remove it with: pam-config -d --fprintd"
    fi ;;
esac

cat <<MSG

Done. Next:  fprintd-enroll   then   fprintd-verify
Note: distro updates of libfprint are now blocked (zypper locks / dnf excludepkgs).
If you lift that block and update or reinstall libfprint, re-run ./install.sh afterwards.
MSG

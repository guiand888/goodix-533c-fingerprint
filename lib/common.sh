# shellcheck shell=bash
# Shared helpers for build.sh / install.sh.

log() { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33mwarn:\033[0m %s\n' "$*" >&2; }
die() {
  printf '\033[1;31merror:\033[0m %s\n' "$*" >&2
  exit 1
}

# Echo "fedora" or "opensuse" for the running host, die otherwise.
detect_distro() {
  local ID=""
  # shellcheck disable=SC1091
  . /etc/os-release
  case "$ID" in
    fedora) echo fedora ;;
    opensuse-tumbleweed) echo opensuse ;;
    *) die "unsupported distro '$ID' (supported: Fedora, openSUSE Tumbleweed); use --distro" ;;
  esac
}

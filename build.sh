#!/usr/bin/env bash
# Build libfprint (TOD fork) in a per-distro podman container and stage the
# result, together with the Goodix 53xc TOD module, into ./output/<distro>/.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"

usage() {
  cat <<USAGE
Usage: ./build.sh [--distro fedora|opensuse] [--no-cache]

  --distro   target distro (default: auto-detect from /etc/os-release)
  --no-cache rebuild the build container image from scratch
USAGE
}

distro=""
cache_flag=()
while [ $# -gt 0 ]; do
  case "$1" in
    --distro) distro=${2:?--distro needs a value}; shift 2 ;;
    --no-cache) cache_flag=(--no-cache); shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done
distro=${distro:-$(detect_distro)}
case "$distro" in fedora | opensuse) ;; *) die "unknown distro: $distro" ;; esac

command -v podman >/dev/null || die "podman not found (install it from your distro; the nix shell does not provide it)"
command -v git >/dev/null || die "git not found"

log "Initialising submodules"
git -C "$ROOT" submodule update --init --recursive

LIBFPRINT=$ROOT/vendor/libfprint
GOODIX=$ROOT/vendor/libfprint-2-tod1-goodix
BLOB_REL=usr/lib/x86_64-linux-gnu/libfprint-2/tod-1/libfprint-tod-goodix-53xc-0.0.6.so
RULES_REL=lib/udev/rules.d/60-libfprint-2-tod1-goodix.rules
[ -f "$GOODIX/$BLOB_REL" ] || die "Goodix 53xc module missing in submodule ($BLOB_REL)"
[ -f "$GOODIX/$RULES_REL" ] || die "Goodix udev rules missing in submodule ($RULES_REL)"

OUT=$ROOT/output/$distro
STAGE=$OUT/root
rm -rf "$OUT"
mkdir -p "$STAGE"

IMAGE=localhost/fingerprint-build-$distro
log "Building container image $IMAGE"
podman build "${cache_flag[@]}" -t "$IMAGE" -f "$ROOT/containers/Containerfile.$distro" "$ROOT/containers"

log "Compiling libfprint (TOD) in container"
# Build dir lives in the container's /tmp, so nothing is written into the
# submodule. The source tree is mounted read-only.
podman run --rm \
  -v "$LIBFPRINT:/src:ro,Z" \
  -v "$STAGE:/stage:Z" \
  "$IMAGE" bash -euxc '
    meson setup /tmp/build /src \
      --prefix=/usr --libdir=lib64 --buildtype=release \
      -Dtod=true -Ddrivers=default -Dintrospection=true \
      -Dgtk-examples=false -Ddoc=false -Dinstalled-tests=false \
      -Dudev_rules_dir=/usr/lib/udev/rules.d \
      -Dudev_hwdb_dir=/usr/lib/udev/hwdb.d
    meson compile -C /tmp/build
    meson install -C /tmp/build --destdir /stage
  '

log "Staging Goodix 53xc TOD module and udev rules"
# TOD_DRIVERS_DIR is compiled in as <prefix>/<libdir>/libfprint-2/tod-1.
TOD_DIR=$STAGE/usr/lib64/libfprint-2/tod-1
install -Dm755 "$GOODIX/$BLOB_REL" "$TOD_DIR/$(basename "$BLOB_REL")"
install -Dm644 "$GOODIX/$RULES_REL" "$STAGE/usr/lib/udev/rules.d/$(basename "$RULES_REL")"

# Runtime only: the host does not need dev headers or pkg-config files.
rm -rf "$STAGE/usr/include" "$STAGE/usr/lib64/pkgconfig"

log "Writing manifest"
(
  cd "$STAGE"
  find . \( -type f -o -type l \) -print0 | sort -z | while IFS= read -r -d '' f; do
    f=${f#./}
    if [ -L "$f" ]; then
      printf 'l\t-\t%s\t%s\n' "$f" "$(readlink "$f")"
    else
      printf 'f\t%s\t%s\t%s\n' "$(stat -c %a "$f")" "$f" "$(sha256sum "$f" | cut -d' ' -f1)"
    fi
  done
) >"$OUT/MANIFEST"

{
  echo "distro=$distro"
  echo "libfprint=$(git -C "$LIBFPRINT" describe --tags --always) $(git -C "$LIBFPRINT" rev-parse HEAD)"
  echo "goodix=$(git -C "$GOODIX" rev-parse HEAD)"
  echo "image_base=$(sed -n 's/^FROM //p' "$ROOT/containers/Containerfile.$distro")"
  echo "built=$(date -u +%FT%TZ)"
} >"$OUT/BUILD_INFO"

if grep -rIl '/nix/store' "$STAGE" >/dev/null 2>&1; then
  die "staged output references /nix/store"
fi

log "Done: $OUT ($(wc -l <"$OUT/MANIFEST") entries)"

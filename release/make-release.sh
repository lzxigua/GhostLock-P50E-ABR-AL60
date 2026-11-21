#!/usr/bin/env bash
# Assemble the release bundle: one archive, every supported exploit, the
# kernel-string manifest and the shared KernelSU payload.
#
# Binaries are NOT kept in git (see .gitignore). Put the prebuilt files under
# release/prebuilt/ (or point ARTIFACTS at a directory):
#
#   release/prebuilt/exploits/<ver>/exploit   per-firmware exploit binaries
#   release/prebuilt/kernelsu.ko              HarmonyOS 4.x module
#   release/prebuilt/modules/3.0.0.205/kernelsu.ko   HarmonyOS 3 module
#   release/prebuilt/ksud  release/prebuilt/mkappid
#
# Usage: make-release.sh
set -eu
cd "$(dirname "$0")/.."

ART="${ARTIFACTS:-release/prebuilt}"
VERSIONS="3.0.0.205 4.0.0.132 4.2.0.211"
OUT=build/release/ghostlock

[ -d "$ART" ] || { echo "no artifacts dir: $ART"; exit 1; }
rm -rf "$OUT"
mkdir -p "$OUT/exploits" "$OUT/modules/3.0.0.205"

for VER in $VERSIONS; do
  BIN="$ART/exploits/$VER/exploit"
  [ -f "$BIN" ] || { echo "missing $BIN"; exit 1; }
  mkdir -p "$OUT/exploits/$VER"
  cp "$BIN" "$OUT/exploits/$VER/exploit"
  chmod 755 "$OUT/exploits/$VER/exploit"
done

cp release/setup.sh release/run.sh release/manifest \
   release/ksu_loader.tmpl release/kmsg_dumper.sh "$OUT/"
cp "$ART/kernelsu.ko" "$OUT/kernelsu.ko"
cp "$ART/modules/3.0.0.205/kernelsu.ko" "$OUT/modules/3.0.0.205/kernelsu.ko"
cp "$ART/ksud" "$ART/mkappid" "$OUT/"
chmod 755 "$OUT/setup.sh" "$OUT/run.sh" "$OUT/ksud" "$OUT/mkappid"

# Pairing guard: the chain passes bootid_lo/bootid_hi to init_module; a module
# built without those parameters fails the load, and a module that has them
# but is passed none silently leaves the hijacked boot_id behind. Keep the two
# sides in sync.
for p in bootid_lo bootid_hi bootid_buf selinux_state_va; do
  grep -aq "$p" "$OUT/kernelsu.ko" \
    || { echo "exploit passes -$p- but kernelsu.ko does not define it"; exit 1; }
done

tar -C build/release -czf build/release/ghostlock.tar.gz ghostlock
if command -v shasum >/dev/null 2>&1; then
  ( cd build/release && shasum -a 256 ghostlock.tar.gz > ghostlock.tar.gz.sha256 )
else
  ( cd build/release && sha256sum ghostlock.tar.gz > ghostlock.tar.gz.sha256 )
fi
echo "built: build/release/ghostlock.tar.gz ($(ls "$OUT/exploits" | wc -l) targets)"

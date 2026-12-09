#!/usr/bin/env bash
# Rebuild Xiaomi-Pad7-Keyboard-Fix-All-in-One.zip (the Magisk module) from
# tracked sources:
#   device/*.sh + device/*.idc     upstream fix scripts (JohnnyFFM)
#   module/*.sh, module.prop …     Magisk module scaffolding + installer
#   module/binaries/*              pinned vendor binaries (sha256-verified)
#
# The module's lifecycle guard (skip when the module is disabled/removed)
# is injected into copies of the upstream service.d / post-fs-data.d
# scripts at build time, exactly as in the hand-assembled bundle this
# replaces. Payload scripts otherwise come from device/ unchanged.
#
# Binary provenance (all sha256-verified below, build fails on mismatch):
#   tokenhelper   JohnnyFFM/xiaomi-keyboard-fix v3.1.2 release asset
#                 (source: src/tokenhelper.cpp in that repo)
#   midevauthd, libmidevauth.so,
#   vendor.xiaomi.hardware.aidl.midevauth-V1-ndk_platform.so
#                 extracted from stock HyperOS; hashes are the known-good
#                 set confirmed in JohnnyFFM/xiaomi-keyboard-fix#1
#
# Usage: bash scripts/build-all-in-one.sh
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
OUT="$ROOT/Xiaomi-Pad7-Keyboard-Fix-All-in-One.zip"
STAGE="$ROOT/module/.build"
rm -rf "$STAGE"
mkdir -p "$STAGE/payload/kbdauth" "$STAGE/payload/service.d" \
         "$STAGE/payload/post-fs-data.d" "$STAGE/system/etc/idc" \
         "$STAGE/original-basicfix"
trap 'rm -rf "$STAGE"' EXIT

# --- verify pinned binaries --------------------------------------------------
verify() { # verify <file> <expected-sha256>
  echo "$2  $1" | sha256sum -c - >/dev/null \
    || { echo "ERROR: sha256 mismatch for $1" >&2; exit 1; }
}
B=module/binaries
verify "$B/tokenhelper" 9fa97141c64e2faf3284079b7033a9387f49b87cb2f0d4d95667f87badf3cdd5
verify "$B/midevauthd" 978fe6479fe7e1908b2def301eb807261650ccc1f0f0fd513b6b48a4be0ead26
verify "$B/libmidevauth.so" 976f544df8061870dd2e103e222bece6ffe1faaef268c694e16c0052e1ddad7b
verify "$B/vendor.xiaomi.hardware.aidl.midevauth-V1-ndk_platform.so" ccc1299db1de2da388926a30104e705a8402d90887b364ad617f15788a3bd7dc
echo "binary pins verified"

# --- module scaffolding (verbatim) -------------------------------------------
for f in customize.sh module.prop post-fs-data.sh service.sh \
         repair-permissions.sh uninstall.sh files.list; do
  cp "module/$f" "$STAGE/$f"
done
cp module/original-basicfix/* "$STAGE/original-basicfix/"
cp README.md "$STAGE/README.md"

# --- payload: upstream scripts from device/ -----------------------------------
cp device/kbd_auth.sh device/kbd_leds.sh device/xiaomi_kbd_service.sh \
   device/service.d-kbdauth.sh "$STAGE/payload/kbdauth/"
cp device/Vendor_15d9_Product_00a3.idc "$STAGE/payload/kbdauth/Vendor_15d9_Product_00a3.idc.txt"
cp device/xiaomi_kbd_service.sh "$STAGE/payload/service.d/xiaomi_kbd_service.sh"

# Guarded copies: lifecycle guard injected after the shebang (as in the
# original hand-built bundle), logic otherwise unchanged.
guarded() { # guarded <src> <dst>
  {
    head -n 1 "$1"
    cat <<'GUARD'
# Bundle lifecycle guard; original keyboard logic below is unchanged.
KBD_MODULE=/data/adb/modules/basicfix_pad7
[ -f "$KBD_MODULE/module.prop" ] || exit 0
[ ! -e "$KBD_MODULE/disable" ] || exit 0
[ ! -e "$KBD_MODULE/remove" ] || exit 0
GUARD
    tail -n +2 "$1"
  } > "$2"
}
guarded device/service.d-kbdauth.sh "$STAGE/payload/service.d/kbdauth.sh"
guarded device/post-fs-data-kbd-idc.sh "$STAGE/payload/post-fs-data.d/kbd_idc.sh"
guarded device/post-fs-data-kbd-idc.sh "$STAGE/payload/post-fs-data.d/post-fs-data-kbd-idc.sh"
guarded device/kbd_no_toucheventcheck.sh "$STAGE/payload/post-fs-data.d/kbd_no_toucheventcheck.sh"

# --- payload: pinned binaries (single tokenhelper copy) -----------------------
cp "$B/tokenhelper" "$B/midevauthd" "$B/libmidevauth.so" \
   "$B/vendor.xiaomi.hardware.aidl.midevauth-V1-ndk_platform.so" \
   "$STAGE/payload/kbdauth/"

# --- system IDC shipped in the module (preserved from original BasicFix) -----
cat > "$STAGE/system/etc/idc/Vendor_15d9_Product_00a3.idc" <<'IDC'
keyboard.layout = Vendor_15d9_Product_00a3
keyboard.characterMap = Generic
keyboard.orientationAware = 0
keyboard.builtIn = 0
device.internal = 0
touch.deviceType = pointer
touch.orientationAware = 0
IDC

# --- provenance manifest over installed payload paths -------------------------
python3 - "$STAGE" > "$STAGE/source-sha256.json" <<'PY'
import hashlib, json, os, sys
stage = sys.argv[1]
out = {}
with open(os.path.join(stage, "files.list")) as f:
    for line in f:
        line = line.strip()
        if not line:
            continue
        rel = line.split(None, 1)[1]
        p = os.path.join(stage, "payload", rel)
        out["adb/" + rel] = hashlib.sha256(open(p, "rb").read()).hexdigest()
print(json.dumps(out, indent=2, sort_keys=True))
PY

# --- modes + deterministic zip -------------------------------------------------
chmod 755 "$STAGE"/*.sh "$STAGE/payload/kbdauth/"*.sh \
          "$STAGE/payload/service.d/"*.sh "$STAGE/payload/post-fs-data.d/"*.sh \
          "$STAGE/payload/kbdauth/tokenhelper" "$STAGE/payload/kbdauth/midevauthd" \
          "$STAGE/original-basicfix/"*.sh
chmod 644 "$STAGE/payload/kbdauth/libmidevauth.so" \
          "$STAGE/payload/kbdauth/vendor.xiaomi.hardware.aidl.midevauth-V1-ndk_platform.so" \
          "$STAGE/payload/kbdauth/Vendor_15d9_Product_00a3.idc.txt" \
          "$STAGE/system/etc/idc/Vendor_15d9_Product_00a3.idc"
rm -f "$OUT"
# Deterministic zip via python3 stdlib (no `zip` binary needed; fixed
# 2026-01-01 timestamps, sorted entries, modes from the staging tree).
python3 - "$STAGE" "$OUT" <<'PYEOF'
import os, sys, zipfile
stage, out = sys.argv[1], sys.argv[2]
files = []
for root, dirs, names in os.walk(stage):
    dirs.sort()
    for n in sorted(names):
        files.append(os.path.join(root, n))
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for path in files:
        arc = os.path.relpath(path, stage)
        info = zipfile.ZipInfo(arc, date_time=(2026, 1, 1, 0, 0, 0))
        info.external_attr = (os.stat(path).st_mode & 0xFFFF) << 16
        info.compress_type = zipfile.ZIP_DEFLATED
        z.writestr(info, open(path, "rb").read())
PYEOF
echo "built $OUT"
python3 -c "import zipfile,sys; [print(i.filename) for i in zipfile.ZipFile(sys.argv[1]).infolist()]" "$OUT"
sha256sum "$OUT"

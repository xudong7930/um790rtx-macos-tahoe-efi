#!/bin/bash
# Local A/B switch for UM790 PhxGPU Metal driver (RADV bundle vs PhxNativeMetal v64).
# Layout (adapted from wujie14 switch_metal_driver.sh):
#   active path : /Library/GPUBundles/NVMTLDriver.bundle -> symlink
#   RADV bundle : /Library/GPUBundles/NVMTL-RADV.bundle   (our merged NVMTLDriver + AV1 enc/dec registration)
#   Native      : /Library/GPUBundles/NVMTL-Native.bundle (PhxNativeMetal v64, zero Vulkan)
#   staging src : /Users/Shared/gpu/phx-native-v64/NVMTLDriver.bundle
# Safety gates (native bundle itself reads these):
#   /Users/Shared/gpu/phx-native-off           global kill switch (native returns nil for every process)
#   /Users/Shared/gpu/phx-native-windowserver  REQUIRED before reboot: WindowServer crashes with nil device if missing
set -euo pipefail

G="/Library/GPUBundles"
LINK="${G}/NVMTLDriver.bundle"
RADV="${G}/NVMTL-RADV.bundle"
NATIVE="${G}/NVMTL-Native.bundle"
SRC_SYS="/Users/Shared/gpu/phx-native-v64/NVMTLDriver.bundle"
SRC_REPO="/tmp/wj14/mechrevo-wujie14-macos-tahoe-main/scripts/macos/build-out/native-metal/NVMTLDriver.bundle"
WS_FLAG="/Users/Shared/gpu/phx-native-windowserver"
KILL_FLAG="/Users/Shared/gpu/phx-native-off"

die() { echo "ERROR: $*" >&2; exit 1; }
require_root() { [[ "$(id -u)" -eq 0 ]] || die "run with sudo/root"; }

verify_bundle_hygiene() {
    local b="$1" bin plist pc exe libs syms expected uuid
    [[ ! -L "$b" && -d "$b" ]] || die "bundle missing or symlink: $b"
    bin="$b/Contents/MacOS/NVMTLDriver"
    plist="$b/Contents/Info.plist"
    [[ ! -L "$bin" && -f "$bin" ]] || die "binary missing: $bin"
    [[ ! -L "$plist" && -f "$plist" ]] || die "Info.plist missing: $plist"
    pc=$(/usr/libexec/PlistBuddy -c 'Print :NSPrincipalClass' "$plist")
    exe=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist")
    [[ "$pc" == "NVMTLDevice" ]] || die "NSPrincipalClass != NVMTLDevice: $pc"
    [[ "$exe" == "NVMTLDriver" ]] || die "CFBundleExecutable != NVMTLDriver: $exe"
    otool -l "$bin" | grep -A4 LC_BUILD_VERSION | grep -q "minos 15.0" || die "binary not minos 15.0"
    libs=$(otool -L "$bin")
    echo "$libs" | grep -qE "libvulkan|libLLVM|libnvmtl_translate" && die "native links forbidden lib (Vulkan/LLVM/translator)"
    codesign --verify --strict "$b" || die "codesign verify failed: $b"
    syms=$(nm -gU "$bin" | awk '{print $3}' | grep -v '^$' | sort)
    expected=$(printf '_OBJC_CLASS_$_NVMTLDevice\n_OBJC_METACLASS_$_NVMTLDevice')
    [[ "$syms" == "$expected" ]] || die "unexpected exports: $syms"
    uuid=$(dwarfdump --uuid "$bin" | awk '{print $2}' | head -1)
    echo "verified $b (UUID=$uuid)"
}

atomic_relink() {
    local target="$1" tmp
    if [[ -e "$LINK" && ! -L "$LINK" ]]; then
        die "refusing to replace non-symlink: $LINK"
    fi
    tmp="$(mktemp "${G}/.nvmtl_link.XXXXXX")"
    rm -f "$tmp"
    ln -s "$target" "$tmp"
    mv -fh "$tmp" "$LINK"
}

cmd_status() {
    local cur="(missing)"
    [[ -L "$LINK" ]] && cur="$(readlink "$LINK")"
    echo "Active   : $LINK -> $cur"
    case "$cur" in
        "$RADV")   echo "Mode     : RADV (merged perf pack + AV1 enc/dec)" ;;
        "$NATIVE") echo "Mode     : PhxNativeMetal v64 (zero Vulkan)" ;;
        *)         echo "Mode     : UNKNOWN" ;;
    esac
    echo "RADV sig : $(codesign --verify --strict "$RADV" 2>/dev/null && echo OK || echo INVALID)"
    echo "Native   : $(codesign --verify --strict "$NATIVE" 2>/dev/null && echo OK || echo NOT_INSTALLED)"
    echo "WS flag  : $([[ -f "$WS_FLAG" ]] && echo ENABLED || echo OFF) ($WS_FLAG)"
    echo "Kill sw  : $([[ -f "$KILL_FLAG" ]] && echo ACTIVE || echo OFF) ($KILL_FLAG)"
}

cmd_install() {
    require_root
    local src="$SRC_SYS"
    [[ -d "$src" ]] || src="$SRC_REPO"
    [[ -d "$src" && ! -L "$src" ]] || die "native staging bundle not found: $SRC_SYS / $SRC_REPO"
    local tmp="${G}/.NVMTL-Native.new.$$" old="${G}/.NVMTL-Native.old.$$"
    rm -rf "$tmp" "$old"
    ditto --noqtn "$src" "$tmp"
    chown -R root:wheel "$tmp"
    chmod 0755 "$tmp" "$tmp/Contents" "$tmp/Contents/MacOS" "$tmp/Contents/MacOS/NVMTLDriver"
    chmod 0644 "$tmp/Contents/Info.plist"
    codesign --force --sign - "$tmp" >/dev/null 2>&1
    verify_bundle_hygiene "$tmp"
    if [[ -d "$NATIVE" ]]; then mv "$NATIVE" "$old"; fi
    mv "$tmp" "$NATIVE"
    rm -rf "$old"
    echo "OK: installed native bundle at $NATIVE"
}

cmd_native() {
    require_root
    verify_bundle_hygiene "$NATIVE"
    codesign --verify --strict "$RADV" || die "RADV bundle invalid: $RADV"
    rm -f "$WS_FLAG" "$KILL_FLAG"
    atomic_relink "$NATIVE"
    echo "OK: switched to PhxNativeMetal (apps-only live mode; WindowServer opt-in OFF)."
    echo "WARNING: before reboot run: sudo bash $0 --native-windowserver (or use --upgrade-ws)"
    echo "Rollback: sudo bash $0 --radv"
}

cmd_radv() {
    require_root
    codesign --verify --strict "$RADV" || die "RADV bundle invalid: $RADV"
    rm -f "$WS_FLAG"
    atomic_relink "$RADV"
    echo "OK: restored RADV ($RADV)"
}

cmd_native_ws() {
    require_root
    [[ -L "$LINK" && "$(readlink "$LINK")" == "$NATIVE" ]] || die "not in native mode; run --native first"
    verify_bundle_hygiene "$NATIVE"
    install -m 0644 -o root -g wheel /dev/null "$WS_FLAG"
    echo "OK: WindowServer native opt-in ENABLED ($WS_FLAG)"
    echo "Recovery if black screen after reboot: from SSH/Ubuntu run:"
    echo "  sudo bash $0 --radv   (or delete $NATIVE link target and relink RADV) ; reboot"
}

cmd_upgrade_ws() {
    require_root
    cmd_install
    cmd_radv
    cmd_native
    cmd_native_ws
    rm -rf /Library/Caches/com.apple.iconservices.store 2>/dev/null || true
    find /var/folders -maxdepth 4 \( -name "com.apple.iconservices" -o -name "com.apple.dock.iconcache" \) \
        -exec rm -rf {} + 2>/dev/null || true
    killall -9 iconservicesagent iconservicesd com.apple.dock.extra Dock 2>/dev/null || true
    killall com.apple.WebKit.GPU VTDecoderXPCService VTEncoderXPCService 2>/dev/null || true
    echo "OK: upgraded to PhxNativeMetal + WS opt-in; icon/video XPC refreshed."
}

case "${1:-}" in
    --status)              cmd_status ;;
    --install)             cmd_install ;;
    --native)              cmd_native ;;
    --radv)                cmd_radv ;;
    --native-windowserver) cmd_native_ws ;;
    --upgrade-ws)          cmd_upgrade_ws ;;
    --off)                 touch "$KILL_FLAG"; echo "kill switch on: $KILL_FLAG" ;;
    *) echo "Usage: $0 {--status|--install|--native|--radv|--native-windowserver|--upgrade-ws|--off}" >&2; exit 2 ;;
esac
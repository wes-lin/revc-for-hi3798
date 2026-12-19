#!/usr/bin/env bash
# Guard the packaged reVC port: the engine and its four libraries must ship
# together, the SDL2 copy must carry the 540p display-mode patch, and no
# build-host path may leak into the binary.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$SCRIPT_DIR/scripts/env.sh"
[[ "$HISTB_TARGET" == mv200 ]] || exit 0
root=${1:-$HISTB_WORK_ROOT/staging/ports/revc}
port="$root"
[[ -x "$port/reVC" ]] || { echo "missing reVC engine: $port/reVC" >&2; exit 1; }
for file in revc.sh lib/libSDL2-2.0.so.0 lib/libopenal.so.1 \
            lib/libmpg123.so.0 lib/libatomic.so.1; do
    [[ -f "$port/$file" ]] || {
        echo "missing reVC runtime file: $port/$file" >&2
        exit 1
    }
done
[[ -f "$root/licenses/BUILD-INFO" ]] || {
    echo "missing reVC build info: $root/licenses/BUILD-INFO" >&2
    exit 1
}
"$HISTB_WORKSPACE_ROOT/scripts/check-elf-abi.sh" "$port/reVC"

# The private SDL2 must be the patched one: reVC asks for 960x540 and the Mali
# backend only reports the panel mode unless this patch is present.
if ! grep -aq 'HISTB_REVC_FULLSCREEN_720' "$port/lib/libSDL2-2.0.so.0"; then
    echo 'reVC SDL2 lacks the 540p display-mode patch' >&2
    exit 1
fi

# OpenAL without its ALSA backend builds and loads, then fails at startup with
# "ALContext != NULL"; catch it at packaging time instead of on the TV.
if ! grep -aq 'ALCplaybackAlsa' "$port/lib/libopenal.so.1"; then
    echo 'reVC OpenAL was built without the ALSA backend' >&2
    exit 1
fi

# A build-host path in RPATH or a DT_NEEDED entry breaks on the device.
if grep -aq "${HISTB_WORK_ROOT}" "$port/reVC" ||
   grep -aq "${HISTB_SDK_ROOT}" "$port/reVC"; then
    echo 'reVC binary still names a build-host path' >&2
    exit 1
fi

# The port must copy cleanly to FAT/exFAT: no symlinks, and no second copy of a
# library under its versioned name.
if find "$port" -type l -print -quit | grep -q .; then
    echo 'reVC port contains symlinks; it must stay copyable to FAT/exFAT' >&2
    exit 1
fi
for versioned in libSDL2-2.0.so.0.9.0 libopenal.so.1.19.1 libmpg123.so.0.47.0; do
    if [[ -e "$port/lib/$versioned" ]]; then
        echo "reVC port ships a duplicate versioned library: $versioned" >&2
        exit 1
    fi
done

expected=$(sed -n 's/^binary_sha256=//p' "$root/licenses/BUILD-INFO")
[[ "$expected" == "$(sha256sum "$port/reVC" | awk '{print $1}')" ]] || {
    echo 'reVC BUILD-INFO hash does not match the staged binary' >&2
    exit 1
}
echo 'reVC engine/libraries/SDL2/OpenAL/ABI gate passed'

if [[ -f "$root/package.json" ]]; then python3 "$HISTB_WORKSPACE_ROOT/scripts/port-package.py" verify "$root"; fi

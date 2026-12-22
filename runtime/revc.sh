#!/bin/sh
# Grand Theft Auto: Vice City (reVC native rebuild).
#
# This folder is self-contained: the engine, its four shared libraries and this
# launcher move together, so the whole directory can be copied to another
# EmuELEC device.  The 1.5 GB of Vice City game data is NOT bundled here; this
# script looks for it next to the port, and falls back to the classic location
# so existing installs keep working.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
ENGINE=$HERE/reVC
LIBDIR=$HERE/lib

[ -x "$ENGINE" ] || { echo "reVC engine is missing: $ENGINE" >&2; exit 1; }

STORAGE_ROOT=${HISTB_STORAGE_ROOT:-/storage}
case "$STORAGE_ROOT" in
    /|'') echo 'refusing unsafe storage root' >&2; exit 2 ;;
    /*) ;;
    *) echo 'storage root must be absolute' >&2; exit 2 ;;
esac

# Game data: a bundled copy wins, then the historical ports/gtavc directory.
if [ -n "${1:-}" ] && [ -d "$1" ]; then
    GAME_DIR=$1
    shift
elif [ -d "$HERE/gamedata/models" ]; then
    GAME_DIR=$HERE/gamedata
else
    GAME_DIR=$STORAGE_ROOT/roms/ports/gtavc
fi

if [ ! -r "$GAME_DIR/models/gta3.img" ]; then
    echo "Missing Vice City game data: $GAME_DIR/models/gta3.img" >&2
    echo "把罪恶都市 PC 版的数据放进 $HERE/gamedata/ 或 $STORAGE_ROOT/roms/ports/gtavc/" >&2
    exit 2
fi

# Settings and saves stay outside the folder so replacing the port keeps them.
HOME_DIR=$STORAGE_ROOT/ee/config/revc
mkdir -p "$HOME_DIR" 2>/dev/null || true
export HOME=$HOME_DIR

# The engine keeps its ini in the working directory, so it must be the game
# directory; seed the shipped defaults on first run only.
if [ ! -f "$GAME_DIR/reVC.ini" ]; then
    printf '[VideoMode]\nWidth=960\nHeight=540\nDepth=32\nSubsystem=0\nWindowed=0\n' >"$GAME_DIR/reVC.ini" 2>/dev/null || true
fi

# The Mali fbdev backend only exposes the panel mode, so reVC has to take the
# fullscreen path instead of asking for a 960x540 mode it cannot find.
export HISTB_REVC_FULLSCREEN_720=1
export SDL_VIDEODRIVER=${SDL_VIDEODRIVER:-mali}
export SDL_AUDIODRIVER=${SDL_AUDIODRIVER:-alsa}
export ALSOFT_DRIVERS=${ALSOFT_DRIVERS:-alsa}
EE_ROOT=${HISTB_EE_ROOT:-/opt/emuelec}
# The package ships its own ALSA configuration; fall back to the firmware's
# copy if this folder was installed without it.
if [ -r "$HERE/share/alsa/alsa.conf" ]; then
    export ALSA_CONFIG_DIR="$HERE/share/alsa" ALSA_CONFIG_PATH="$HERE/share/alsa/alsa.conf"
elif [ -r "$EE_ROOT/share/alsa/alsa.conf" ]; then
    export ALSA_CONFIG_PATH="$EE_ROOT/share/alsa/alsa.conf"
fi

# The Ports dispatcher (ports-launch.sh) owns the shared session guards: the
# flock on /var/run/histb-retroarch.lock, the PCM handover wait, the controller
# database and the framebuffer alpha restore.  It exports HISTB_PORT_DISPATCHER=1
# before running the entry, so under it this launcher must not repeat the flock
# (a second flock on the same file would block until the timeout).  The guards
# below are the fallback kept for direct/manual invocation.
if [ "${HISTB_PORT_DISPATCHER:-}" != 1 ]; then
    if [ -x "$EE_ROOT/bin/histb-controller-db-select" ]; then
        db=$(HISTB_EE_ROOT="$EE_ROOT" HISTB_STORAGE_ROOT="$STORAGE_ROOT" \
            "$EE_ROOT/bin/histb-controller-db-select" 2>/dev/null || true)
        if [ -n "$db" ]; then
            export SDL_GAMECONTROLLERCONFIG_FILE="$db" HISTB_GAMECONTROLLERDB="$db"
        fi
    fi

    # One PCM is shared with RetroArch, PPSSPP and the frontend.
    if command -v flock >/dev/null 2>&1; then
        # Group the redirect so stderr is not left pointing at /dev/null for
        # the rest of the script (the diagnostics below write to stderr).
        { exec 9>>/var/run/histb-retroarch.lock; } 2>/dev/null || true
        waited=0
        while ! flock -n 9 2>/dev/null; do
            [ "$waited" -lt 10 ] || { echo 'A game session is already running' >&2; exit 3; }
            sleep 1; waited=$((waited + 1))
        done
    fi
    waited=0
    while [ -r /proc/asound/card0/pcm0p/sub0/status ] &&
          ! head -1 /proc/asound/card0/pcm0p/sub0/status | grep -q closed; do
        [ "$waited" -lt 8 ] || { echo 'reVC: 音频设备被占用，请先退出当前游戏' >&2; exit 3; }
        sleep 1; waited=$((waited + 1))
    done

    # The Mali framebuffer needs to be opaque or the picture can come out washed
    # out; restore whatever the frontend had when the game exits.
    FB_ALPHA=$EE_ROOT/bin/histb-fb-alpha
    ALPHA=
    if [ -x "$FB_ALPHA" ]; then
        ALPHA=$("$FB_ALPHA" get 2>/dev/null || true)
        if [ -n "$ALPHA" ]; then
            trap '"$FB_ALPHA" restore "$ALPHA" >/dev/null 2>&1 || true' EXIT
            "$FB_ALPHA" opaque >/dev/null 2>&1 || true
        fi
    fi
fi

cd "$GAME_DIR"

# Prefer the bundled libraries; the engine has no rpath, so hand the loader an
# explicit search path.  The runtime's own lib directory comes next: installs
# created before the package shipped libasound rely on /opt/emuelec/lib, which
# is not in ld.so.conf, and OpenAL loads libasound with dlopen.  The system
# directories at the end provide libMali.so.
# The engine runs as a child (not exec) so the EXIT trap above restores the
# framebuffer alpha once it returns; a stop signal is passed on to it so the
# launcher never leaves an orphaned engine behind.
LOADER=/lib/ld-linux-aarch64.so.1
if [ -d "$LIBDIR" ] && [ -x "$LOADER" ]; then
    "$LOADER" --library-path "$LIBDIR:$EE_ROOT/lib:/usr/lib64:/lib64:/lib" "$ENGINE" "$@" &
else
    "$ENGINE" "$@" &
fi
child=$!
trap 'kill "$child" 2>/dev/null || true' HUP INT TERM
rc=0
wait "$child" || rc=$?
while kill -0 "$child" 2>/dev/null; do
    wait "$child" || rc=$?
done
exit "$rc"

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
[ -r "$HERE/share/alsa/alsa.conf" ] && export ALSA_CONFIG_DIR="$HERE/share/alsa" ALSA_CONFIG_PATH="$HERE/share/alsa/alsa.conf"

cd "$GAME_DIR"

# Prefer the bundled libraries; the engine has no rpath, so hand the loader an
# explicit search path that ends with the system directories for libMali.so.
LOADER=/lib/ld-linux-aarch64.so.1
if [ -d "$LIBDIR" ] && [ -x "$LOADER" ]; then
    exec "$LOADER" --library-path "$LIBDIR:/usr/lib64:/lib64:/lib" "$ENGINE" "$@"
fi
exec "$ENGINE" "$@"

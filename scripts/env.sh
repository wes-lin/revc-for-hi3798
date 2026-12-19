#!/bin/bash
workspace=${HISTB_WORKSPACE_ROOT:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)}
if [[ -n "${HISTB_PORT_PROFILE:-}" ]]; then source "$HISTB_PORT_PROFILE";
else source "$workspace/scripts/target-env.sh"; fi
[[ -f "$HISTB_RUNTIME_PREFIX/include/SDL2/SDL.h" ]] || { echo 'Missing shared runtime; run make runtime in the workspace' >&2; return 1; }

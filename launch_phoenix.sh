#!/bin/bash
# launch_phoenix.sh - Launcher script that auto-detects latest Phoenix build
# and launches it with LD_PRELOAD gate bypass.
#
# Usage:
#   ./launch_phoenix.sh
#   Or set as Exec= in .desktop file:
#     Exec=/home/modz/.config/discordcanary/launch_phoenix.sh %u

CONFIG_DIR="$HOME/.config/discordcanary"
PATCH_LIB="$CONFIG_DIR/libphoenix_patch.so"

# Find the latest Phoenix build directory
PHOENIX_DIR=$(ls -d "$CONFIG_DIR"/phoenix-*/ 2>/dev/null | sort -V | tail -1)

if [ -z "$PHOENIX_DIR" ]; then
    echo "ERROR: No Phoenix build found in $CONFIG_DIR"
    echo "Please open Discord Canary once to download Phoenix."
    exit 1
fi

PHOENIX_BIN="$PHOENIX_DIR/bin/discord-phoenix"

if [ ! -x "$PHOENIX_BIN" ]; then
    echo "ERROR: Phoenix binary not found at $PHOENIX_BIN"
    exit 1
fi

if [ ! -f "$PATCH_LIB" ]; then
    echo "ERROR: Patch library not found at $PATCH_LIB"
    echo "Please run ./patch.sh first to generate it."
    exit 1
fi

# Launch with LD_PRELOAD
exec env LD_PRELOAD="$PATCH_LIB" "$PHOENIX_BIN" "$@"
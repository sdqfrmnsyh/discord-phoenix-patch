#!/bin/bash
# discord-phoenix-patch launcher for Linux (fully automatic)
# 1. Creates/updates launcher_settings.toml to distribution = "phoenix"
# 2. Fixes handoff.toml (prevent Discord from switching back to app)
# 3. Copies discord.png icon to config dir
# 4. Copies libphoenix_patch.so to config dir
# 5. Finds the latest Phoenix build directory
# 6. Patches Discord .desktop shortcuts with LD_PRELOAD wrapper
# 7. Launches Discord Phoenix with LD_PRELOAD
#
# The binary is NEVER modified on disk, so this patch survives Discord updates.

set -e

cd "$(dirname "$0")"

SCRIPT_DIR="$(dirname "$0")"
PY=""
if command -v python3 >/dev/null 2>&1; then
    PY=python3
elif command -v python >/dev/null 2>&1; then
    PY=python
fi

if [ -z "$PY" ]; then
    echo
    echo "Python was not found."
    echo "Install Python 3.8 or newer, then run this file again."
    echo
    exit 1
fi

CONFIG_DIR="$HOME/.config/discordcanary"
LAUNCHER_TOML="$CONFIG_DIR/launcher_settings.toml"

# ---------------------------------------------------------------------------
# Step 1: Create/update launcher_settings.toml to distribution = "phoenix"
# ---------------------------------------------------------------------------
echo "Configuring launcher_settings.toml..."

if [ ! -d "$CONFIG_DIR" ]; then
    echo "Creating directory: $CONFIG_DIR"
    mkdir -p "$CONFIG_DIR"
fi

if [ ! -f "$LAUNCHER_TOML" ]; then
    echo "Creating new file: $LAUNCHER_TOML"
    echo 'distribution = "phoenix"' > "$LAUNCHER_TOML"
    echo "  Created with distribution = \"phoenix\""
else
    if ! grep -q 'distribution = "phoenix"' "$LAUNCHER_TOML"; then
        echo "Changing distribution to \"phoenix\"..."
        if [ ! -f "$LAUNCHER_TOML.bak" ]; then
            cp "$LAUNCHER_TOML" "$LAUNCHER_TOML.bak"
            echo "  Backup created: $LAUNCHER_TOML.bak"
        fi
        sed -i 's/distribution = "app"/distribution = "phoenix"/' "$LAUNCHER_TOML"
        echo "  Successfully changed to distribution = \"phoenix\""
    else
        echo "Already set to distribution = \"phoenix\""
    fi
fi

# ---------------------------------------------------------------------------
# Step 1.5: Fix handoff.toml (prevent Discord from switching back to app)
# ---------------------------------------------------------------------------
HANDOFF_TOML="$CONFIG_DIR/install-state/handoff.toml"
if [ -f "$HANDOFF_TOML" ]; then
    echo "Checking launcher_settings.toml handoff.toml..."
    if ! grep -q 'to = "phoenix"' "$HANDOFF_TOML"; then
        echo "Fixing handoff.toml: distribution -> phoenix, trigger -> ''"
        if [ ! -f "$HANDOFF_TOML.bak" ]; then
            cp "$HANDOFF_TOML" "$HANDOFF_TOML.bak"
            echo "  Backup created: $HANDOFF_TOML.bak"
        fi
        sed -i 's/to = "app"/to = "phoenix"/' "$HANDOFF_TOML"
        sed -i 's/trigger = "access_gate_switch_back"/trigger = ""/' "$HANDOFF_TOML"
        echo "  handoff.toml fixed"
    else
        echo "handoff.toml already ok"
    fi
else
    echo "handoff.toml not found (will be created by Discord if needed)"
fi

# ---------------------------------------------------------------------------
# Step 1.6: Copy discord.png icon to config dir (if exists in project dir)
# ---------------------------------------------------------------------------
if [ -f "$SCRIPT_DIR/discord.png" ]; then
    if [ ! -f "$CONFIG_DIR/discord.png" ]; then
        echo "Copying discord.png icon to config dir..."
        cp "$SCRIPT_DIR/discord.png" "$CONFIG_DIR/discord.png"
        echo "  Copied to: $CONFIG_DIR/discord.png"
    else
        echo "Icon discord.png already exists in config dir."
    fi
fi

# ---------------------------------------------------------------------------
# Step 1.7: Copy libphoenix_patch.so to config dir (if exists in project dir)
# ---------------------------------------------------------------------------
if [ -f "$SCRIPT_DIR/libphoenix_patch.so" ]; then
    if [ ! -f "$CONFIG_DIR/libphoenix_patch.so" ]; then
        echo "Copying libphoenix_patch.so to config dir..."
        cp "$SCRIPT_DIR/libphoenix_patch.so" "$CONFIG_DIR/libphoenix_patch.so"
        echo "  Copied to: $CONFIG_DIR/libphoenix_patch.so"
    else
        echo "libphoenix_patch.so already exists in config dir."
    fi
fi

# ---------------------------------------------------------------------------
# Step 2: Find the latest Phoenix build (MUST be before patching .desktop)
# ---------------------------------------------------------------------------
echo ""
echo "Finding Phoenix build..."

PHOENIX_DIR=$(ls -d "$CONFIG_DIR"/phoenix-*/ 2>/dev/null | sort -V | tail -1)

if [ -n "$PHOENIX_DIR" ] && [ -f "${PHOENIX_DIR}bin/discord-phoenix" ]; then
    PHOENIX_BIN="${PHOENIX_DIR}bin/discord-phoenix"
    echo "Phoenix build found: $(basename "$PHOENIX_DIR")"
else
    echo "ERROR: No Phoenix build found in $CONFIG_DIR"
    echo "Please open Discord Canary once to download Phoenix, then run this again."
    exit 1
fi

PATCH_LIB="$CONFIG_DIR/libphoenix_patch.so"

if [ ! -f "$PATCH_LIB" ]; then
    echo "ERROR: Patch library not found: $PATCH_LIB"
    echo "Please compile it first: gcc -shared -fPIC -o libphoenix_patch.so patch_phoenix.c"
    exit 1
fi

# ---------------------------------------------------------------------------
# Step 3: Patch Discord .desktop shortcuts with LD_PRELOAD
# ---------------------------------------------------------------------------
echo ""
echo "Patching Discord .desktop shortcuts..."

PHOENIX_BIN_ABS="$PHOENIX_BIN"
PATCH_LIB_ABS="$CONFIG_DIR/libphoenix_patch.so"
ICON_ABS="$CONFIG_DIR/discord.png"

patch_desktop_file() {
    local desktop_file="$1"
    local backup="${desktop_file}.bak"

    # Backup original if not already backed up
    if [ ! -f "$backup" ]; then
        cp "$desktop_file" "$backup" && echo "  Backup: $(basename "$desktop_file")"
    fi

    # Create new .desktop content
    cat > /tmp/discord_phoenix.desktop << EOF
[Desktop Entry]
Name=Discord Phoenix
Exec=$SCRIPT_DIR/launch_phoenix.sh %u
Icon=$ICON_ABS
Type=Application
Categories=Network;InstantMessaging;
Comment=Discord Phoenix
EOF

    # Copy patched .desktop to target location
    cp /tmp/discord_phoenix.desktop "$desktop_file" && echo "  Patched: $(basename "$desktop_file")"
    rm -f /tmp/discord_phoenix.desktop
}

# Search for Discord .desktop files in standard locations
DESKTOP_DIRS=(
    "$HOME/.local/share/applications"
    "/usr/local/share/applications"
    "/usr/share/applications"
)

FOUND_ANY=0
for d in "${DESKTOP_DIRS[@]}"; do
    if [ -d "$d" ]; then
        for f in "$d"/discord*.desktop; do
            [ -f "$f" ] || continue
            FOUND_ANY=1
            echo "Found: $f"
            patch_desktop_file "$f"
        done
    fi
done

if [ "$FOUND_ANY" -eq 0 ]; then
    echo "  No Discord .desktop shortcuts found."
fi

echo ""

# ---------------------------------------------------------------------------
# Step 4: Launch Discord Phoenix with LD_PRELOAD
# ---------------------------------------------------------------------------
echo ""
echo "Launching Discord Phoenix with gate bypass..."
echo "Binary: $PHOENIX_BIN"
echo "Patch lib: $PATCH_LIB"
echo ""

exec env LD_PRELOAD="$PATCH_LIB" "$PHOENIX_BIN" "$@"
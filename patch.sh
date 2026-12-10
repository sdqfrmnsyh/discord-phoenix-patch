#!/bin/bash
# discord-phoenix-patch launcher for Linux (fully automatic)
# 1. Creates/updates launcher_settings.toml to distribution = "phoenix"
# 2. Copies discord.png icon to config dir
# 3. Opens Discord Canary and waits for update to complete (via log output)
# 4. Closes Discord Canary
# 5. Runs the binary patch (gate bypass + launcher config)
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
# Step 1.5: Copy discord.png icon to config dir (if exists in project dir)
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
# Step 2: Open Discord Canary and wait for update to complete (via log output)
# ---------------------------------------------------------------------------
echo ""
echo "Opening Discord Canary to run Phoenix update..."

# Try common commands to launch Discord Canary on Linux
LAUNCH_CMD=""
for cmd in discord-canary discord flatpak-run com.discordapp.DiscordCanary; do
    if command -v "$cmd" >/dev/null 2>&1; then
        LAUNCH_CMD="$cmd"
        break
    fi
done

if [ -z "$LAUNCH_CMD" ]; then
    echo "No command found to launch Discord Canary."
    echo "Please open Discord Canary manually, wait for update to complete,"
    echo "then close it and run: ./patch.sh --force"
    exit 1
fi

echo "Launching: $LAUNCH_CMD"
LOG_FILE="/tmp/discord-phoenix-patch-update.log"
$LAUNCH_CMD > "$LOG_FILE" 2>&1 &
DISCORD_PID=$!

# Wait until "Bootstrap complete" appears in log (max 180 seconds)
echo "Waiting for Discord Canary update to complete..."
WAITED=0
UPDATED=0
while [ $WAITED -lt 180 ]; do
    # Check if Discord is still running
    if ! kill -0 "$DISCORD_PID" 2>/dev/null; then
        echo "Discord Canary already closed."
        break
    fi

    # Check if "Bootstrap complete" appears in log
    if grep -q "Bootstrap complete" "$LOG_FILE" 2>/dev/null; then
        echo "Update complete: Bootstrap complete"
        UPDATED=1
        break
    fi

    # Show last log line for progress feedback
    LAST_LINE=$(tail -1 "$LOG_FILE" 2>/dev/null)
    if [ -n "$LAST_LINE" ]; then
        echo "  $LAST_LINE"
    fi

    sleep 3
    WAITED=$((WAITED + 3))
done

if [ "$UPDATED" -eq 0 ]; then
    echo "Warning: 'Bootstrap complete' not detected within 180 seconds."
    echo "Proceeding with patch anyway."
fi

# Close Discord Canary
echo "Closing Discord Canary..."
kill "$DISCORD_PID" 2>/dev/null || true
sleep 2
# Force kill if still running
kill -9 "$DISCORD_PID" 2>/dev/null || true
# Also pkill to ensure all related processes are closed
pkill -f "DiscordCanary" 2>/dev/null || true
pkill -f "discord-phoenix" 2>/dev/null || true
echo "Discord Canary closed."

# Clean up log file
rm -f "$LOG_FILE"

# ---------------------------------------------------------------------------
# Step 3: Run patch_phoenix_linux.py (without kill again)
# ---------------------------------------------------------------------------
echo ""
echo "Running binary patch..."
$PY patch_phoenix_linux.py --no-kill "$@"
EXITCODE=$?
if [ $EXITCODE -ne 0 ]; then
    echo "Binary patch failed (exit code $EXITCODE)."
    exit $EXITCODE
fi
echo "Binary patch completed."

echo ""
echo "=============================================="
echo "DONE! Discord Phoenix is ready to use."
echo "Launch Discord Phoenix via Discord Canary launcher."
echo "=============================================="

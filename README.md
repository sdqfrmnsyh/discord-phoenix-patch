<p align="center">
  <img src="discord-phoenix.png" width="180" alt="Discord Phoenix logo">
</p>

# discord-phoenix-patch (Linux)

Bypass the Discord Phoenix access gate (native Rust client on Linux) and force the launcher to open Phoenix. No Wine needed — native ELF patch.

![platform](https://img.shields.io/badge/platform-Linux-green) ![python](https://img.shields.io/badge/Python-3.8%2B-3776AB)

## The Problem

Phoenix is rolled out gradually. If your account is not in the `2026-12-phoenix-app-access-desktop` experiment, you get the lockout screen:

> **No Access** — This account does not have access to Phoenix. Switch back to keep using Discord.

The lock is **client-side**: the server accepts the connection fine (logs show gateway `READY` and messages loading); it's the app itself (`access_gate.rs` → `is_access_gate_blocked`) that checks your experiment variant and, when you're not in the allowed bucket, swaps the UI for the "No Access" screen and fires the `desktop_access_gate_blocked` analytics event.

## What This Script Does

1. **Auto-detect** the Phoenix build directory (`~/.config/discordcanary/phoenix-*/`)
2. **Auto-backup** — `discord-phoenix` binary backed up to `.orig`, and `launcher_settings.toml` backed up to `.bak` (only once)
3. **Dynamically patch the gate** — finds the string `desktop_access_gate_blocked`, traces its xref, locates the `is_access_gate_blocked` function, and replaces its first bytes with `xor eax,eax; ret` (always returns "not blocked"). **No hardcoded offsets** — works across builds.
4. **Changes launcher config** — `launcher_settings.toml`: `distribution = "app"` → `"phoenix"` so the launcher always opens Phoenix.
5. **Copies icon** — copies `discord.png` from project folder to config dir automatically.
6. **Patches `.desktop` shortcuts** — updates `Exec` to the patched binary, `Icon` to `discord.png`, `Name` to "Discord Phoenix", and creates a new "Discord Phoenix.desktop" shortcut.

## Usage

```bash
# Show what would be done (recommended first)
python3 patch_phoenix_linux.py --dry-run

# Run the full automatic patch (recommended)
./patch.sh

# Or step by step:
./patch.sh          # does everything automatically
```

## After Patch

Launch Discord Phoenix directly:

```bash
/home/modz/.config/discordcanary/phoenix-*/bin/discord-phoenix
```

Or open Discord Canary — the launcher will now open Phoenix by default.

## Revert

```bash
# Restore original binary
cp ~/.config/discordcanary/phoenix-*/bin/discord-phoenix.orig \
   ~/.config/discordcanary/phoenix-*/bin/discord-phoenix

# Restore launcher settings
cp ~/.config/discordcanary/launcher_settings.toml.bak \
   ~/.config/discordcanary/launcher_settings.toml
```

## Important Notes

- **Every Discord Phoenix update overwrites the binary and removes the patch.** Run this script again after each update.
- If the script reports `gate: NOT found`, the function structure changed in the new build and the script needs remapping.
- Modifying the Discord client may violate **Discord Terms of Service**. Use at your own risk. Not affiliated with Discord Inc.

## Files in Repo

| File | Description |
|------|-------------|
| `patch_phoenix_linux.py` | Main patch script (native ELF, Python 3.8+) |
| `patch.sh` | Automatic launcher (fully automated workflow) |
| `README.md` | This documentation |

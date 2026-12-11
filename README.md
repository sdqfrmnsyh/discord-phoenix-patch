<p align="center">
  <img src="discord-phoenix.png" width="180" alt="Discord Phoenix logo">
</p>

# Discord Phoenix Patch (Linux)

Bypass the Discord Phoenix access gate (native Rust client on Linux) using LD_PRELOAD — **no binary modification, survives Discord updates**.

![platform](https://img.shields.io/badge/platform-Linux-green) ![python](https://img.shields.io/badge/Python-3.8%2B-3776AB)

## The Problem

Phoenix is rolled out gradually. If your account is not in the `2026-12-phoenix-app-access-desktop` experiment, you get the lockout screen:

> **No Access** — This account does not have access to Phoenix. Switch back to keep using Discord.

The lock is **client-side**: the server accepts the connection fine (logs show gateway `READY` and messages loading); it's the app itself (`access_gate.rs` → `is_access_gate_blocked`) that checks your experiment variant and, when you're not in the allowed bucket, swaps the UI for the "No Access" screen and fires the `desktop_access_gate_blocked` analytics event.

## What This Script Does

1. **Auto-detect** the Phoenix build directory (`~/.config/discordcanary/phoenix-*/`)
2. **Set launcher_settings.toml** → `distribution = "phoenix"` so launcher opens Phoenix
3. **Fix handoff.toml** — prevent Discord from switching back to app due to access gate
4. **Copy `discord.png` icon** to config dir
5. **Launch Phoenix with LD_PRELOAD** — loads `libphoenix_patch.so` which scans memory at runtime and bypasses ALL `is_access_gate_blocked` checks by patching `jne` → `jmp` in memory

## How It Works

Instead of patching the binary file on disk (which gets overwritten on every Discord update), this script uses **LD_PRELOAD** to load a small shared library (`libphoenix_patch.so`) into Phoenix's memory space at startup. The library scans `.text` section for the access gate check pattern (`cmp dword [reg+0x118], 3` followed by `jne`) and patches `jne` → `jmp` in memory.

**This means:**
- The binary `.exe` file is **never modified** on disk
- Discord updates won't wipe the patch
- Just run `./patch.sh` again after any Discord update

## Usage

```bash
# Run the patch (automatically handles everything)
./patch.sh

# Or run Phoenix directly with LD_PRELOAD:
LD_PRELOAD=/path/to/libphoenix_patch.so /home/modz/.config/discordcanary/phoenix-*/bin/discord-phoenix
```

## After Patch

**IMPORTANT: Do NOT launch via Discord Canary** — the Electron launcher has its own access gate check and will show "No Access" even after patching.

Instead, launch Discord Phoenix **directly**:

```bash
# Option 1: Use the patch script (recommended)
./patch.sh

# Option 2: Run directly
/home/modz/.config/discordcanary/phoenix-*/bin/discord-phoenix
```

## Revert

Since the binary is never modified on disk, there's nothing to revert on the binary side. Just stop using `patch.sh` and launch Discord normally if you want to revert:

```bash
# Restore launcher settings
cp ~/.config/discordcanary/launcher_settings.toml.bak \
   ~/.config/discordcanary/launcher_settings.toml

# Restore handoff.toml
cp ~/.config/discordcanary/install-state/handoff.toml.bak \
   ~/.config/discordcanary/install-state/handoff.toml
```

## Important Notes

- **Survives Discord updates** — the binary is never modified, so updates won't remove the patch. Just run `./patch.sh` again after any update.
- **Do not launch via Discord Canary** — the Electron launcher (`app-1.0.2572/DiscordCanary`) has its own separate gate check. Always launch Phoenix directly using `./patch.sh`.
- **modes**: Works on Linux x86-64 only.
- Modifying the Discord client may violate **Discord Terms of Service**. Use at your own risk. Not affiliated with Discord Inc.

## Files in Repo

| File | Description |
|------|-------------|
| `patch_phoenix.c` | LD_PRELOAD patch source (C) |
| `libphoenix_patch.so` | Compiled shared library |
| `patch.sh` | Automatic launcher (fully automated workflow) |
| `README.md` | This documentation |
| `discord-phoenix.png` | Icon for shortcuts |
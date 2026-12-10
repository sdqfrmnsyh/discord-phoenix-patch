#!/usr/bin/env python3
"""
discord-phoenix-patch for Linux (native ELF)
============================================

Bypasses the Discord Phoenix access gate on Linux and forces the launcher to
open Phoenix. Works natively on Linux (no Wine needed).

What it does:
  1. Auto-detects the installed Phoenix build directory (~/.config/discordcanary/phoenix-*/)
  2. Backs up the discord-phoenix binary to <binary>.orig (once)
  3. Dynamically locates is_access_gate_blocked in the ELF binary:
     - Finds the string `desktop_access_gate_blocked`
     - Traces the RIP-relative LEA that references it
     - Finds the function containing that LEA
     - Scans calls inside that function for the gate target whose prologue
       is `cmp dword [reg+0x118], 3` (the access check)
     - Patches the target to always return 0 (not blocked)
  4. Changes launcher_settings.toml: distribution = "app" -> "phoenix"

Usage:
  python3 patch_phoenix_linux.py            # apply patch
  python3 patch_phoenix_linux.py --dry-run   # show what would be done
  python3 patch_phoenix_linux.py --no-kill   # do not close Discord first
  python3 patch_phoenix_linux.py --config-dir /path/to/discordcanary

Risk: modifying the client may violate Discord ToS; use at your own risk.
Backups are created automatically. To revert, restore the .orig backup.
"""

import argparse
import os
import re
import shutil
import struct
import subprocess
import sys

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

DEFAULT_CONFIG_DIR = os.path.expanduser("~/.config/discordcanary")
PHOENIX_EXE_NAME = "discord-phoenix"
GATE_STRING = b"desktop_access_gate_blocked"
GATE_PATCH = bytes.fromhex("31c0c3")  # xor eax, eax; ret
PATCH_PAD = b"\x90" * 5                 # NOP-pad remaining original bytes

DRY = False


# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------

def log(*a):
    print(*a, flush=True)


# ---------------------------------------------------------------------------
# ELF helpers
# ---------------------------------------------------------------------------

def read_elf_sections(data):
    """Parse ELF64 section headers. Returns list of (name, addr, offset, size)."""
    if data[:4] != b"\x7fELF":
        return None
    ei_class = data[4]
    if ei_class != 2:
        log("  [error] not an ELF64 file")
        return None

    e_shoff = struct.unpack_from("<Q", data, 0x28)[0]
    e_shentsize = struct.unpack_from("<H", data, 0x3A)[0]
    e_shnum = struct.unpack_from("<H", data, 0x3C)[0]
    e_shstrndx = struct.unpack_from("<H", data, 0x3E)[0]

    sections = []
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        sh_name = struct.unpack_from("<I", data, off)[0]
        sh_type = struct.unpack_from("<I", data, off + 4)[0]
        sh_addr = struct.unpack_from("<Q", data, off + 16)[0]
        sh_offset = struct.unpack_from("<Q", data, off + 24)[0]
        sh_size = struct.unpack_from("<Q", data, off + 32)[0]
        sh_link = struct.unpack_from("<I", data, off + 40)[0]
        sections.append({
            "name_off": sh_name,
            "type": sh_type,
            "addr": sh_addr,
            "offset": sh_offset,
            "size": sh_size,
            "link": sh_link,
        })

    # Read section name string table
    if e_shstrndx >= len(sections):
        return None
    strtab_sec = sections[e_shstrndx]
    strtab_data = data[strtab_sec["offset"]:strtab_sec["offset"] + strtab_sec["size"]]

    def get_name(sec):
        end = strtab_data.find(b"\x00", sec["name_off"])
        if end < 0:
            return ""
        return strtab_data[sec["name_off"]:end].decode("utf-8", errors="replace")

    result = []
    for sec in sections:
        result.append((get_name(sec), sec["addr"], sec["offset"], sec["size"]))
    return result


def find_section(sections, name):
    for sname, addr, off, size in sections:
        if sname == name:
            return addr, off, size
    return None


def va_to_offset(text_addr, text_off, text_size, va):
    if va < text_addr or va >= text_addr + text_size:
        return None
    return text_off + (va - text_addr)


# ---------------------------------------------------------------------------
# Gate detection (dynamic, works across builds)
# ---------------------------------------------------------------------------

def find_gate_patch_offset(data, text_addr, text_off, text_size):
    """
    Dynamically locate is_access_gate_blocked in the ELF binary.

    Strategy:
      1. Find string `desktop_access_gate_blocked` in .rodata.
      2. Find RIP-relative LEA (48 8d XX ...) in .text that references it.
      3. Find the function containing that LEA (scan back for push rbx / sub rsp).
      4. Inside that function, find CALL (E8 rel32) instructions.
      5. For each call target, check if its first bytes match:
         83 ?? 18 01 00 00 03   (cmp dword [reg+0x118], 3)
      6. Return (file_offset, status).
    """
    # Locate the gate string
    str_off = data.find(GATE_STRING)
    if str_off < 0:
        return None, None
    # String VA is approximately its file offset for .rodata (1:1 mapping in PIE)
    str_va = str_off

    text_data = data[text_off:text_off + text_size]

    # Find RIP-relative LEA referencing the string
    xref_insn_off = None
    for i in range(len(text_data) - 7):
        if text_data[i] == 0x48 and text_data[i + 1] == 0x8d:
            modrm = text_data[i + 2]
            if modrm & 0xC7 != 0x05:  # mod=00, reg=000, r/m=101 (RIP-relative)
                continue
            disp = struct.unpack_from("<i", text_data, i + 3)[0]
            insn_end_va = text_addr + i + 7
            if insn_end_va + disp == str_va:
                xref_insn_off = i
                break

    if xref_insn_off is None:
        return None, None

    # Find function start by scanning backwards for a prologue
    fn_start = None
    for i in range(xref_insn_off, max(0, xref_insn_off - 3000), -1):
        # Common function prologues: push rbx; sub rsp, XX; or push rbp; mov rbp, rsp
        if text_data[i] == 0x53 and text_data[i + 1:i + 3] == bytes.fromhex("48 83 ec"):
            fn_start = text_addr + i
            break
        if text_data[i] == 0x55 and text_data[i + 1] == 0x48 and text_data[i + 2] == 0x89 and text_data[i + 3] == 0xe5:
            fn_start = text_addr + i
            break

    if fn_start is None:
        # Fallback: scan a window around the xref
        fn_start = text_addr + max(0, xref_insn_off - 500)

    fn_start_off = va_to_offset(text_addr, text_off, text_size, fn_start)
    if fn_start_off is None:
        return None, None

    # Scan forward from function start for CALL instructions
    # fn_start_off is a file offset; convert to text_data index
    scan_start_idx = fn_start_off - text_off
    scan_end = min(len(text_data), xref_insn_off + 2000)
    i = scan_start_idx
    while i < scan_end - 5:
        if text_data[i] == 0xE8:  # CALL rel32
            rel = struct.unpack_from("<i", text_data, i + 1)[0]
            call_va = text_addr + i
            target_va = call_va + 5 + rel
            target_off = va_to_offset(text_addr, text_off, text_size, target_va)
            if target_off is None:
                i += 1
                continue
            # Check if target starts with cmp dword [reg+0x118], 3 (unpatched)
            # or xor eax,eax; ret (already patched)
            if target_off + 7 <= len(data):
                b = data[target_off]
                if b == 0x83:
                    modrm = data[target_off + 1]
                    if 0x80 <= modrm <= 0xBF:  # mod=10 (disp32)
                        disp = struct.unpack_from("<i", data, target_off + 2)[0]
                        imm = data[target_off + 6]
                        if disp == 0x118 and imm == 0x03:
                            return target_off, "found"
                elif data[target_off:target_off + 3] == bytes.fromhex("31c0c3"):
                    return target_off, "already"
        i += 1

    return None, None


# ---------------------------------------------------------------------------
# Path discovery
# ---------------------------------------------------------------------------

def find_phoenix_build(config_dir):
    """Find the latest phoenix-* build directory."""
    if not os.path.isdir(config_dir):
        return None
    builds = []
    for d in os.listdir(config_dir):
        full = os.path.join(config_dir, d)
        if re.match(r"^phoenix-\d+\.\d+\.\d+$", d) and os.path.isdir(full):
            try:
                ver = tuple(int(x) for x in d.split("-")[1].split("."))
            except ValueError:
                continue
            builds.append((ver, full))
    if not builds:
        return None
    builds.sort(key=lambda x: x[0])
    return builds[-1][1]


def find_phoenix_exe(build_dir):
    """Find the discord-phoenix executable inside a build directory."""
    candidates = [
        os.path.join(build_dir, "bin", PHOENIX_EXE_NAME),
        os.path.join(build_dir, PHOENIX_EXE_NAME),
    ]
    for c in candidates:
        if os.path.isfile(c):
            return c
    # Search bin/ recursively
    bin_dir = os.path.join(build_dir, "bin")
    if os.path.isdir(bin_dir):
        for d in os.listdir(bin_dir):
            full = os.path.join(bin_dir, d)
            if d == PHOENIX_EXE_NAME and os.path.isfile(full):
                return full
    return None


# ---------------------------------------------------------------------------
# Backup / write helpers
# ---------------------------------------------------------------------------

def backup_once(path):
    bak = path + ".orig"
    if os.path.exists(bak):
        return bak
    if DRY:
        log(f"  [dry] backup -> {bak}")
        return bak
    shutil.copy2(path, bak)
    log(f"  backup -> {bak}")
    return bak


def write_bytes(path, data_bytes):
    if DRY:
        log(f"  [dry] would write {path} ({len(data_bytes)} bytes)")
        return
    with open(path, "wb") as f:
        f.write(data_bytes)


# ---------------------------------------------------------------------------
# Discord process handling
# ---------------------------------------------------------------------------

def kill_discord():
    log("Closing DiscordCanary / Discord (if open)...")
    for cmd in (
        ["pkill", "-f", "DiscordCanary"],
        ["pkill", "-f", "discord-phoenix"],
        ["killall", "DiscordCanary"],
        ["killall", "discord"],
    ):
        try:
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
            if r.returncode == 0:
                log("  closed.")
                return
        except (FileNotFoundError, subprocess.TimeoutExpired):
            continue
    log("  nothing to close (or no permission).")


# ---------------------------------------------------------------------------
# Launcher settings
# ---------------------------------------------------------------------------

def patch_launcher_toml(config_dir):
    toml_path = os.path.join(config_dir, "launcher_settings.toml")
    if not os.path.exists(toml_path):
        log(f"  launcher: {toml_path} not found (skipping)")
        return False
    with open(toml_path) as f:
        content = f.read()
    new_content = content.replace('distribution = "app"', 'distribution = "phoenix"')
    if new_content == content:
        if 'distribution = "phoenix"' in content:
            log("  launcher: already distribution = \"phoenix\"")
        else:
            log("  launcher: no distribution = \"app\" found (skipping)")
        return False
    log("  launcher: distribution = \"app\" -> \"phoenix\"")
    if not DRY:
        bak = toml_path + ".bak"
        if not os.path.exists(bak):
            shutil.copy2(toml_path, bak)
            log(f"  backup -> {bak}")
        with open(toml_path, "w") as f:
            f.write(new_content)
    else:
        log("  [dry] launcher_settings.toml would be updated")
    return True


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main():
    global DRY
    ap = argparse.ArgumentParser(
        description="Patch Discord Phoenix Linux gate + launcher"
    )
    ap.add_argument("--dry-run", action="store_true", help="only show what would be done")
    ap.add_argument("--no-kill", action="store_true", help="do not close Discord")
    ap.add_argument("--config-dir", default=DEFAULT_CONFIG_DIR,
                    help=f"DiscordCanary config dir (default: {DEFAULT_CONFIG_DIR})")
    args = ap.parse_args()
    DRY = args.dry_run

    config_dir = args.config_dir
    log(f"Config dir: {config_dir}")

    # Find Phoenix build
    build_dir = find_phoenix_build(config_dir)
    if build_dir is None:
        print(f"No Phoenix build found in {config_dir}")
        print("Expected a directory like phoenix-<version>/")
        return 2

    exe_path = find_phoenix_exe(build_dir)
    if exe_path is None:
        print(f"discord-phoenix binary not found in {build_dir}")
        return 2

    log(f"Phoenix build: {os.path.basename(build_dir)}")
    log(f"Phoenix binary: {exe_path}")
    if DRY:
        log("(dry-run: nothing will be written)")

    if not args.no_kill and not DRY:
        kill_discord()

    # --- Patch the binary ---
    data = open(exe_path, "rb").read()
    sections = read_elf_sections(data)
    if sections is None:
        print("Not a valid ELF64 file")
        return 1

    text_info = None
    for sname, addr, off, size in sections:
        if sname == ".text":
            text_info = (addr, off, size)
            break
    if text_info is None:
        print(".text section not found")
        return 1
    text_addr, text_off, text_size = text_info

    fo, status = find_gate_patch_offset(data, text_addr, text_off, text_size)

    gate_status = status
    out = bytearray(data)

    if status == "found":
        log(f"  gate: is_blocked @ file offset {hex(fo)} -> xor eax,eax; ret")
        if not DRY:
            patch_len = len(GATE_PATCH) + len(PATCH_PAD)
            out[fo:fo + patch_len] = GATE_PATCH + PATCH_PAD
        else:
            log("  [dry] gate patch would be applied")
    elif status == "already":
        log("  gate: already patched (ok)")
    else:
        log("  gate: NOT found (this build may have a different gate structure)")

    # --- Patch launcher settings ---
    patch_launcher_toml(config_dir)

    # --- Write patched binary ---
    if not DRY:
        backup_once(exe_path)
        write_bytes(exe_path, bytes(out))
        log("  binary written.")
    else:
        log("  [dry] binary would be rewritten")

    log("")
    log("Summary:")
    log(f"  gate:   {gate_status if gate_status else 'NOT FOUND'}")
    log("  launcher: distribution -> phoenix")
    if gate_status is None:
        log("")
        log("WARNING: gate was NOT patched. You may still see the No Access screen.")
        return 1
    log("")
    log("Done! Launch Discord Phoenix. It should open without the gate.")
    return 0


if __name__ == "__main__":
    sys.exit(main())

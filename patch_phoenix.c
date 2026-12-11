/*
 * patch_phoenix.c - LD_PRELOAD library to bypass Discord Phoenix access gate
 *
 * Compile: gcc -shared -fPIC -o libphoenix_patch.so patch_phoenix.c
 * Usage:   LD_PRELOAD=./libphoenix_patch.so ./discord-phoenix
 *
 * Strategy: scan /proc/self/maps for executable+readable memory regions,
 * then scan each region for the pattern:
 *   cmp dword [reg+0x118], 3   (83 ?? 18 01 00 00 03)
 *   jne +offset                 (75 xx)
 * Patch jne (0x75) -> jmp (0xEB) so the gate always passes.
 *
 * This modifies memory only, never the file on disk.
 * Survives Discord updates automatically.
 */

#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <sys/mman.h>
#include <unistd.h>

static int patched = 0;

/* Try to mprotect + patch one byte at addr if it's jne (0x75) */
static void try_patch(unsigned char *addr) {
    if (addr[0] != 0x75) return; /* not jne */

    long pagesize = sysconf(_SC_PAGESIZE);
    unsigned char *page = (unsigned char *)((uintptr_t)addr & ~(pagesize - 1));

    if (mprotect(page, pagesize, PROT_READ | PROT_WRITE | PROT_EXEC) != 0)
        return;

    addr[0] = 0xEB; /* jne -> jmp (always jump = gate bypassed) */
    patched++;
}

/* Scan a memory region for the gate-check pattern */
static void scan_region(unsigned char *start, size_t len) {
    for (size_t i = 0; i + 7 < len; i++) {
        /* 83 ?? 18 01 00 00 03 = cmp dword [reg+0x118], 3 */
        if (start[i] == 0x83 &&
            (start[i+1] & 0xC7) == 0x05 &&   /* mod=10, disp32 */
            start[i+2] == 0x18 &&
            start[i+3] == 0x01 &&
            start[i+4] == 0x00 &&
            start[i+5] == 0x00 &&
            start[i+6] == 0x03) {

            /* Next byte should be jne (0x75) */
            if (start[i+7] == 0x75)
                try_patch(&start[i+7]);
        }
    }
}

/* Constructor: auto-run when library is loaded */
__attribute__((constructor))
static void patch_phoenix(void) {
    FILE *f = fopen("/proc/self/maps", "r");
    if (!f) return;

    char line[256];
    while (fgets(line, sizeof(line), f)) {
        unsigned long start, end;
        char perms[16] = {0};

        if (sscanf(line, "%lx-%lx %15s", &start, &end, perms) != 3)
            continue;

        /* Only scan readable + executable memory */
        if (strchr(perms, 'r') == NULL || strchr(perms, 'x') == NULL)
            continue;

        scan_region((unsigned char *)start, (size_t)(end - start));
    }
    fclose(f);

    if (patched > 0)
        fprintf(stderr, "[phoenix-patch] %d gate check(s) bypassed\n", patched);
}
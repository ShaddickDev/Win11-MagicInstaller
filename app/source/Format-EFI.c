/* Format-EFI.c - w11m-fat32.exe: writes an empty FAT32 file system onto the new EFI partition itself.
 *
 *   w11m-fat32 S:          test the drive with real writes, then format S: as FAT32 (label SYSTEM)
 *   w11m-fat32 W: --test   only the write test (S: or W: must be new: it overwrites 3 MB of the partition)
 *   w11m-fat32 W: --ntfs   the write test, then an empty 64 MB NTFS (label Windows) at the start of W:.
 *                          diskpart's "extend filesystem" then grows it to the whole partition.
 *   w11m-fat32 W: --boot   tell the PC's firmware to start the Windows on W:, next time and from then on. bcdboot /s
 *                          doesn't, and a PC that tries USB sticks first then starts the installer again.
 *                          Changes nothing on the drive.
 *
 * autowipe.cmd uses it when Windows' own formatters fail. Some NVMe drives (seen: DIGIERA CNV300512) answer
 * "Incorrect function" to a command those formatters send. This uses plain reads and writes only.
 * When formatting, it refuses any volume that holds a file system other than FAT, and formats only partitions of 256 MB to 1 GB.
 * Written from Microsoft's FAT32 specification (fatgen103). Needs only kernel32, advapi32 and msvcrt,
 * which Windows PE has.
 * The NTFS is a ready-made empty one (ntfs-template.py makes ntfs-template.h with mkntfs), because NTFS has no public
 * specification to write one from.
 *
 *   python3 app/source/ntfs-template.py app/source/ntfs-template.h
 *   x86_64-w64-mingw32-gcc -O2 -s -static -Wall -Wextra -o app/bin/w11m-fat32.exe app/source/Format-EFI.c
 *
 * Exit codes: 0 done, 1 wrong use or refused, 2 could not open or lock, 3 the drive refused a read or write,
 * 4 the drive returned different data from what was written, 5 written but Windows does not see the file system.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winioctl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define MB (1024u * 1024u)
struct ntfs_run { int first, count, what; };      /* in 4 KB blocks; what: -1 zeros, -2 0xFF, else a block number */
#include "ntfs-template.h"
static HANDLE vol = INVALID_HANDLE_VALUE;
static BYTE *buf, *back;

static int fail(int code, const char *what)
{
    DWORD e = GetLastError();
    char msg[256] = "";
    FormatMessageA(FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS, NULL, e, 0, msg, sizeof msg, NULL);
    msg[strcspn(msg, "\r\n")] = 0;
    printf("error: %s failed with %lu %s\n", what, e, msg);
    return code;
}

static BOOL seek(uint64_t at)
{
    LARGE_INTEGER p;
    p.QuadPart = (LONGLONG)at;
    return SetFilePointerEx(vol, p, NULL, FILE_BEGIN);
}
static BOOL put(uint64_t at, const void *data, DWORD n)
{
    DWORD done = 0;
    return seek(at) && WriteFile(vol, data, n, &done, NULL) && done == n;
}
static BOOL get(uint64_t at, void *data, DWORD n)
{
    DWORD done = 0;
    return seek(at) && ReadFile(vol, data, n, &done, NULL) && done == n;
}

/* 1 MB of changing data at the start, middle and end, read back and compared */
static int write_test(uint64_t size)
{
    uint64_t at[3] = { 0, size / 2 / MB * MB, (size / MB - 1) * MB };
    uint32_t seed = GetTickCount() | 1;
    for (int pass = 0; pass < 2; pass++) {
        uint32_t x = seed;
        for (int i = 0; i < 3; i++) {
            for (DWORD k = 0; k < MB / 4; k++) { x ^= x << 13; x ^= x >> 17; x ^= x << 5; ((uint32_t *)buf)[k] = x; }
            if (pass == 0) {
                if (!put(at[i], buf, MB)) return fail(3, "write test: writing");
            } else {
                if (!get(at[i], back, MB)) return fail(3, "write test: reading back");
                if (memcmp(buf, back, MB)) { printf("error: write test: the drive returned different data at %llu MB\n", (unsigned long long)(at[i] / MB)); return 4; }
            }
        }
        if (pass == 0 && !FlushFileBuffers(vol)) fail(0, "write test: flush (going on)");
    }
    printf("write test passed: the drive stores plain writes\n");
    return 0;
}

static void w16(BYTE *p, uint32_t v) { p[0] = (BYTE)v; p[1] = (BYTE)(v >> 8); }
static void w32(BYTE *p, uint32_t v) { w16(p, v); w16(p + 2, v >> 16); }

static int format_fat32(uint64_t size, uint64_t start, uint32_t bps)
{
    const uint32_t spc = bps >= 4096 ? 1 : 4096 / bps;     /* 4 KB clusters */
    const uint32_t total = (uint32_t)(size / bps), fats = 2, unit = 4096 / bps ? 4096 / bps : 1;
    uint32_t reserved = 32, fatsz, clusters;
    /* entries needed for every cluster, plus the two reserved ones, rounded up to whole 4 KB */
    fatsz = ((total / spc + 2) * 4 + bps - 1) / bps;
    fatsz = (fatsz + unit - 1) / unit * unit;
    const uint32_t data = reserved + fats * fatsz;
    clusters = (total - data) / spc;
    if (clusters < 65525) { printf("error: too few clusters for FAT32 (%lu)\n", (unsigned long)clusters); return 1; }

    /* everything before the files, and the root folder's cluster, starts as zeros */
    uint64_t end = (uint64_t)(data + spc) * bps;
    memset(buf, 0, MB);
    for (uint64_t at = 0; at < end; at += MB) {
        DWORD n = end - at < MB ? (DWORD)(end - at) : MB;
        if (!put(at, buf, n)) return fail(3, "clearing the FAT area");
    }

    /* the first entries of each FAT: media type, end mark, root folder (one cluster) */
    w32(buf, 0x0FFFFFF8); w32(buf + 4, 0x0FFFFFFF); w32(buf + 8, 0x0FFFFFFF);
    for (uint32_t f = 0; f < fats; f++)
        if (!put((uint64_t)(reserved + f * fatsz) * bps, buf, bps)) return fail(3, "writing the FAT");

    /* the root folder holds only the volume label */
    memset(buf, 0, MB);
    memcpy(buf, "SYSTEM     ", 11);
    buf[11] = 0x08;
    if (!put((uint64_t)data * bps, buf, bps)) return fail(3, "writing the root folder");

    /* free space record, and its backup */
    memset(buf, 0, MB);
    w32(buf, 0x41615252); w32(buf + 484, 0x61417272); w32(buf + 488, clusters - 1); w32(buf + 492, 3); w32(buf + 508, 0xAA550000);
    if (!put((uint64_t)1 * bps, buf, bps) || !put((uint64_t)7 * bps, buf, bps)) return fail(3, "writing the free space record");

    /* boot sector, backup first: the partition only counts as FAT32 once the last write is done */
    memset(buf, 0, MB);
    buf[0] = 0xEB; buf[1] = 0x58; buf[2] = 0x90;
    memcpy(buf + 3, "MSDOS5.0", 8);
    w16(buf + 11, bps); buf[13] = (BYTE)spc; w16(buf + 14, reserved); buf[16] = (BYTE)fats;
    buf[21] = 0xF8; w16(buf + 24, 63); w16(buf + 26, 255); w32(buf + 28, (uint32_t)(start / bps)); w32(buf + 32, total);
    w32(buf + 36, fatsz); w32(buf + 44, 2); w16(buf + 48, 1); w16(buf + 50, 6);
    buf[64] = 0x80; buf[66] = 0x29; w32(buf + 67, GetTickCount() * 2654435761u);
    memcpy(buf + 71, "SYSTEM     FAT32   ", 19);
    buf[90] = 0xEB; buf[91] = 0xFE;                         /* never started: UEFI does not run boot sectors */
    buf[510] = 0x55; buf[511] = 0xAA;
    if (!put((uint64_t)6 * bps, buf, bps) || !put(0, buf, bps)) return fail(3, "writing the boot sector");
    if (!FlushFileBuffers(vol)) fail(0, "flush (going on)");
    if (!get(0, back, bps)) return fail(3, "reading the boot sector back");
    if (memcmp(buf, back, bps)) { printf("error: the boot sector did not stay on the drive\n"); return 4; }
    printf("wrote FAT32: %lu MB, %lu-byte sectors, %lu clusters\n", (unsigned long)(size / MB), (unsigned long)bps, (unsigned long)clusters);
    return 0;
}

/* the ready-made NTFS, with this partition's place and a new serial number in its boot sector and the copy of it */
static int format_ntfs(uint64_t start, uint32_t bps)
{
    const uint64_t size = 64ull * MB;
    const struct ntfs_run *r = bps == 512 ? ntfs_runs_512 : ntfs_runs_4096;
    static BYTE boot[4096];
    LARGE_INTEGER t;
    QueryPerformanceCounter(&t);
    const uint64_t serial = ((uint64_t)GetTickCount() << 32) ^ ((uint64_t)t.QuadPart * 0x9E3779B97F4A7C15ull);
    for (uint64_t at = 0; at < size; at += MB) {
        for (uint32_t i = 0; i < 256; i++) {
            const int block = (int)(at / 4096 + i);
            while (block >= r->first + r->count) r++;
            if (r->what < 0) memset(buf + i * 4096, r->what == -1 ? 0 : 0xFF, 4096);
            else memcpy(buf + i * 4096, ntfs_blocks[r->what], 4096);
        }
        if (at == 0) {
            w16(buf + 24, 63); w16(buf + 26, 255); w32(buf + 28, (uint32_t)(start / bps));
            w32(buf + 72, (uint32_t)serial); w32(buf + 76, (uint32_t)(serial >> 32));
            memcpy(boot, buf, bps);
            memset(buf, 0, bps);        /* the partition only counts as NTFS once the last write is done */
        }
        if (at + MB == size) memcpy(buf + MB - bps, boot, bps);
        if (!put(at, buf, MB)) return fail(3, "writing NTFS");
    }
    memset(buf, 0, MB);
    memcpy(buf, boot, bps);
    if (!FlushFileBuffers(vol)) fail(0, "flush (going on)");
    if (!put(0, buf, bps)) return fail(3, "writing the boot sector");
    if (!get(0, back, bps)) return fail(3, "reading the boot sector back");
    if (memcmp(buf, back, bps)) { printf("error: the boot sector did not stay on the drive\n"); return 4; }
    printf("wrote a 64 MB NTFS, %lu-byte sectors\n", (unsigned long)bps);
    return 0;
}

/* ---- the firmware's list of what to start (UEFI specification, "Boot Manager") */
static const char EFI_VARS[] = "{8BE4DF61-93CA-11D2-AA0D-00E098032B8C}";
static const GUID EFI_PART = { 0xC12A7328, 0xF81F, 0x11D2, { 0xBA, 0x4B, 0x00, 0xA0, 0xC9, 0x3E, 0xC9, 0x3B } };

static DWORD wide(BYTE *p, const char *t)       /* plain letters to UTF-16, with the closing 0; returns bytes */
{
    DWORD n = 0;
    do { p[n++] = (BYTE)*t; p[n++] = 0; } while (*t++);
    return n;
}

static int boot_entry(const char *dev)
{
    static BYTE raw[65536], entry[1024], old[4096], order[4096], list[4096 + 2];
    STORAGE_DEVICE_NUMBER disk;
    DISK_GEOMETRY_EX geo;
    DWORD n, len = 0;
    char name[40];

    HANDLE h = CreateFileA(dev, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return fail(2, "opening the partition");
    if (!DeviceIoControl(h, IOCTL_STORAGE_GET_DEVICE_NUMBER, NULL, 0, &disk, sizeof disk, &n, NULL)) return fail(2, "finding the drive");
    CloseHandle(h);
    snprintf(name, sizeof name, "\\\\.\\PhysicalDrive%lu", (unsigned long)disk.DeviceNumber);
    h = CreateFileA(name, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, 0, NULL);
    if (h == INVALID_HANDLE_VALUE) return fail(2, "opening the drive");
    if (!DeviceIoControl(h, IOCTL_DISK_GET_DRIVE_GEOMETRY_EX, NULL, 0, &geo, sizeof geo, &n, NULL)) return fail(2, "reading the drive's geometry");
    if (!DeviceIoControl(h, IOCTL_DISK_GET_DRIVE_LAYOUT_EX, NULL, 0, raw, sizeof raw, &n, NULL)) return fail(2, "reading the partitions");
    CloseHandle(h);
    const DRIVE_LAYOUT_INFORMATION_EX *lay = (const void *)raw;
    const PARTITION_INFORMATION_EX *efi = NULL;
    for (DWORD i = 0; lay->PartitionStyle == PARTITION_STYLE_GPT && i < lay->PartitionCount && !efi; i++)
        if (!memcmp(&lay->PartitionEntry[i].Gpt.PartitionType, &EFI_PART, sizeof EFI_PART)) efi = &lay->PartitionEntry[i];
    if (!efi) { printf("error: the drive has no EFI partition\n"); return 1; }

    HANDLE token;
    TOKEN_PRIVILEGES priv = { 1, { { { 0, 0 }, SE_PRIVILEGE_ENABLED } } };
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES, &token) ||
        !LookupPrivilegeValueA(NULL, "SeSystemEnvironmentPrivilege", &priv.Privileges[0].Luid) ||
        !AdjustTokenPrivileges(token, FALSE, &priv, 0, NULL, NULL) || GetLastError() != ERROR_SUCCESS) return fail(2, "getting access to the firmware settings");

    /* the entry, the same as Windows' own "Windows Boot Manager" so that Windows takes it over instead of adding one */
    w32(entry, 1);                                          /* active */
    len = 6 + wide(entry + 6, "Windows Boot Manager");
    BYTE *hd = entry + len;                                 /* which partition */
    hd[0] = 4; hd[1] = 1; w16(hd + 2, 42); w32(hd + 4, efi->PartitionNumber);
    const uint64_t first = (uint64_t)efi->StartingOffset.QuadPart / geo.Geometry.BytesPerSector, count = (uint64_t)efi->PartitionLength.QuadPart / geo.Geometry.BytesPerSector;
    memcpy(hd + 8, &first, 8); memcpy(hd + 16, &count, 8); memcpy(hd + 24, &efi->Gpt.PartitionId, 16);
    hd[40] = 2; hd[41] = 2;
    BYTE *file = hd + 42;                                   /* which file */
    file[0] = 4; file[1] = 4;
    DWORD filelen = 4 + wide(file + 4, "\\EFI\\Microsoft\\Boot\\bootmgfw.efi");
    w16(file + 2, filelen);
    BYTE *end = file + filelen;
    w32(end, 0x0004FF7F);
    w16(entry + 4, (uint32_t)(end + 4 - hd));
    BYTE *own = end + 4;                                    /* what Windows' tools know it by */
    memcpy(own, "WINDOWS", 8); w32(own + 8, 1); w32(own + 12, 136); w32(own + 16, 120);
    wide(own + 20, "BCDOBJECT={9dea862c-5cdd-4e70-acc1-f32b344d4795}");
    w32(own + 120, 1); w32(own + 124, 16); w32(own + 128, 4); w32(own + 132, 0x0004FF7F);
    len = (DWORD)(own + 136 - entry);

    /* its number: the one that already points at this partition, or the first free one */
    int id = -1, unused = -1;
    for (int i = 0; i < 256 && id < 0; i++) {
        snprintf(name, sizeof name, "Boot%04X", i);
        n = GetFirmwareEnvironmentVariableA(name, EFI_VARS, old, sizeof old);
        if (!n) {
            if (GetLastError() == ERROR_INVALID_FUNCTION) return fail(2, "reading the firmware settings (not started in UEFI mode)");
            if (GetLastError() == ERROR_ENVVAR_NOT_FOUND && unused < 0) unused = i;
            continue;
        }
        for (DWORD at = 6; at + 42 <= n; at += 2)
            if (!memcmp(old + at, hd, 4) && !memcmp(old + at + 24, hd + 24, 16)) { id = i; break; }
    }
    if (id < 0 && unused < 0) { printf("error: the firmware's list is full\n"); return 3; }
    if (id < 0) id = unused;
    snprintf(name, sizeof name, "Boot%04X", id);
    if (!SetFirmwareEnvironmentVariableA(name, EFI_VARS, entry, len)) return fail(3, "writing the firmware's entry");

    /* first in the list, the others behind it in the order they had */
    n = GetFirmwareEnvironmentVariableA("BootOrder", EFI_VARS, order, sizeof order);
    DWORD size = 2;
    w16(list, (uint32_t)id);
    for (DWORD i = 0; i + 2 <= n; i += 2)
        if (order[i] + order[i + 1] * 256 != id) { memcpy(list + size, order + i, 2); size += 2; }
    if (!SetFirmwareEnvironmentVariableA("BootOrder", EFI_VARS, list, size)) fail(0, "writing the start order (going on)");
    if (!SetFirmwareEnvironmentVariableA("BootNext", EFI_VARS, list, 2)) return fail(3, "choosing what starts next");
    printf("the PC starts Windows on drive %lu next (%s)\n", (unsigned long)disk.DeviceNumber, name);
    return 0;
}

int main(int argc, char **argv)
{
    BOOL test = argc == 3 && !strcmp(argv[2], "--test"), ntfs = argc == 3 && !strcmp(argv[2], "--ntfs"), boot = argc == 3 && !strcmp(argv[2], "--boot");
    if (argc < 2 || argc > 3 || (argc == 3 && !test && !ntfs && !boot) || strlen(argv[1]) != 2 || argv[1][1] != ':') {
        printf("use: w11m-fat32 S: [--test | --ntfs | --boot]\n");
        return 1;
    }
    char root[] = "?:\\", dev[] = "\\\\.\\?:", fs[32] = "";
    root[0] = dev[4] = argv[1][0];
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOOPENFILEERRORBOX);
    if (GetDriveTypeA(root) != DRIVE_FIXED) { printf("error: %s is not a partition on an internal drive\n", argv[1]); return 1; }
    if (boot) return boot_entry(dev);
    if (GetVolumeInformationA(root, NULL, 0, NULL, NULL, NULL, fs, sizeof fs) && strncmp(fs, "FAT", 3) && strcmp(fs, "RAW")) {
        printf("error: %s already holds a %s file system; it is left alone\n", argv[1], fs);
        return 1;
    }
    vol = CreateFileA(dev, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING,
                      FILE_FLAG_NO_BUFFERING | FILE_FLAG_WRITE_THROUGH, NULL);
    if (vol == INVALID_HANDLE_VALUE) return fail(2, "opening the partition");

    DWORD n;
    DISK_GEOMETRY_EX geo;
    PARTITION_INFORMATION_EX part;
    if (!DeviceIoControl(vol, IOCTL_DISK_GET_DRIVE_GEOMETRY_EX, NULL, 0, &geo, sizeof geo, &n, NULL)) return fail(2, "reading the drive's geometry");
    if (!DeviceIoControl(vol, IOCTL_DISK_GET_PARTITION_INFO_EX, NULL, 0, &part, sizeof part, &n, NULL)) return fail(2, "reading the partition's place");
    uint64_t size = (uint64_t)part.PartitionLength.QuadPart;
    uint32_t bps = geo.Geometry.BytesPerSector;
    if (size < 8ull * MB || (bps != 512 && bps != 4096)) { printf("error: unexpected size or sector size (%lu)\n", (unsigned long)bps); return 1; }
    if (ntfs && size < 1024ull * MB) { printf("error: %s is too small for Windows\n", argv[1]); return 1; }
    if (!test && !ntfs && (size < 256ull * MB || size > 1024ull * MB)) { printf("error: %s is %llu MB, not a boot partition\n", argv[1], (unsigned long long)(size / MB)); return 1; }

    DeviceIoControl(vol, FSCTL_ALLOW_EXTENDED_DASD_IO, NULL, 0, NULL, 0, &n, NULL);
    BOOL locked = FALSE;
    for (int i = 0; i < 20 && !locked; i++) {
        locked = DeviceIoControl(vol, FSCTL_LOCK_VOLUME, NULL, 0, NULL, 0, &n, NULL);
        if (!locked) Sleep(500);
    }
    if (!locked) return fail(2, "locking the partition");
    DeviceIoControl(vol, FSCTL_DISMOUNT_VOLUME, NULL, 0, NULL, 0, &n, NULL);

    buf = VirtualAlloc(NULL, 2 * MB, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!buf) return fail(2, "getting memory");
    back = buf + MB;
    int r = write_test(size);
    if (!r && ntfs) r = format_ntfs((uint64_t)part.StartingOffset.QuadPart, bps);
    else if (!r && !test) r = format_fat32(size, (uint64_t)part.StartingOffset.QuadPart, bps);
    DeviceIoControl(vol, FSCTL_DISMOUNT_VOLUME, NULL, 0, NULL, 0, &n, NULL);
    DeviceIoControl(vol, FSCTL_UNLOCK_VOLUME, NULL, 0, NULL, 0, &n, NULL);
    CloseHandle(vol);
    if (r || test) return r;
    const char *want = ntfs ? "NTFS" : "FAT32";
    for (int i = 0; i < 10; i++) {
        if (GetVolumeInformationA(root, NULL, 0, NULL, NULL, NULL, fs, sizeof fs) && !strcmp(fs, want)) { printf("Windows sees %s as %s\n", argv[1], want); return 0; }
        Sleep(500);
    }
    return fail(5, "opening the new partition");
}

/* Format-EFI.c - w11m-fat32.exe: writes an empty FAT32 file system onto the new EFI partition itself.
 *
 *   w11m-fat32 S:          test the drive with real writes, then format S: as FAT32 (label SYSTEM)
 *   w11m-fat32 W: --test   only the write test (S: or W: must be new: it overwrites 3 MB of the partition)
 *
 * autowipe.cmd uses it when Windows' own formatters fail. Some NVMe drives (seen: DIGIERA CNV300512) answer
 * "Incorrect function" to a command those formatters send. This uses plain reads and writes only.
 * It refuses any volume that holds a file system other than FAT, and formats only partitions of 256 MB to 1 GB.
 * Written from Microsoft's FAT32 specification (fatgen103). Needs only kernel32 and msvcrt, which Windows PE has.
 *
 *   x86_64-w64-mingw32-gcc -O2 -s -static -Wall -Wextra -o app/bin/w11m-fat32.exe app/source/Format-EFI.c
 *
 * Exit codes: 0 done, 1 wrong use or refused, 2 could not open or lock, 3 the drive refused a read or write,
 * 4 the drive returned different data from what was written, 5 written but Windows does not see FAT32.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winioctl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define MB (1024u * 1024u)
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

int main(int argc, char **argv)
{
    BOOL test = argc == 3 && !strcmp(argv[2], "--test");
    if (argc < 2 || argc > 3 || (argc == 3 && !test) || strlen(argv[1]) != 2 || argv[1][1] != ':') {
        printf("use: w11m-fat32 S: [--test]\n");
        return 1;
    }
    char root[] = "?:\\", dev[] = "\\\\.\\?:", fs[32] = "";
    root[0] = dev[4] = argv[1][0];
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOOPENFILEERRORBOX);
    if (GetDriveTypeA(root) != DRIVE_FIXED) { printf("error: %s is not a partition on an internal drive\n", argv[1]); return 1; }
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
    if (!test && (size < 256ull * MB || size > 1024ull * MB)) { printf("error: %s is %llu MB, not a boot partition\n", argv[1], (unsigned long long)(size / MB)); return 1; }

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
    if (!r && !test) r = format_fat32(size, (uint64_t)part.StartingOffset.QuadPart, bps);
    DeviceIoControl(vol, FSCTL_DISMOUNT_VOLUME, NULL, 0, NULL, 0, &n, NULL);
    DeviceIoControl(vol, FSCTL_UNLOCK_VOLUME, NULL, 0, NULL, 0, &n, NULL);
    CloseHandle(vol);
    if (r || test) return r;
    for (int i = 0; i < 10; i++) {
        if (GetVolumeInformationA(root, NULL, 0, NULL, NULL, NULL, fs, sizeof fs) && !strcmp(fs, "FAT32")) { printf("Windows sees %s as FAT32\n", argv[1]); return 0; }
        Sleep(500);
    }
    return fail(5, "opening the new FAT32 partition");
}

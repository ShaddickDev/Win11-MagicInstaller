/*
 * linux_launcher.c - Self-extracting native ELF x86_64 launcher for Win11-Magic-Install.run.
 * Compiled with -no-pie (and -static via musl-gcc in CI) so Linux file managers recognize it as
 * application/x-executable and launch the GTK 4 app directly on double-click.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <limits.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include <dirent.h>
#include <libgen.h>

#define MAGIC "W11M_PAYLOAD_V1!"
#define MAGIC_LEN 16

typedef struct __attribute__((packed)) {
    uint64_t offset;
    uint64_t size;
    char version[32];
    char hash[65];
    char magic[MAGIC_LEN];
} Footer;

static int read_footer(const char *self_path, Footer *out) {
    FILE *f = fopen(self_path, "rb");
    if (!f) return -1;
    if (fseeko(f, -(off_t)sizeof(Footer), SEEK_END) != 0) { fclose(f); return -1; }
    if (fread(out, 1, sizeof(Footer), f) != sizeof(Footer)) { fclose(f); return -1; }
    fclose(f);
    if (memcmp(out->magic, MAGIC, MAGIC_LEN) != 0) return -1;
    out->version[31] = '\0';
    out->hash[64] = '\0';
    return 0;
}

static int mkdir_p(const char *dir) {
    char tmp[PATH_MAX];
    snprintf(tmp, sizeof(tmp), "%s", dir);
    size_t len = strlen(tmp);
    if (len == 0) return -1;
    if (tmp[len - 1] == '/') tmp[len - 1] = '\0';
    for (char *p = tmp + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            mkdir(tmp, 0755);
            *p = '/';
        }
    }
    if (mkdir(tmp, 0755) != 0 && errno != EEXIST) return -1;
    return 0;
}

static char *read_small_file(const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    if (sz <= 0 || sz > 1048576) { fclose(f); return NULL; }
    rewind(f);
    char *buf = (char *)malloc((size_t)sz + 1);
    if (!buf) { fclose(f); return NULL; }
    size_t n = fread(buf, 1, (size_t)sz, f);
    buf[n] = '\0';
    fclose(f);
    return buf;
}

static int write_small_file(const char *path, const char *data) {
    FILE *f = fopen(path, "wb");
    if (!f) return -1;
    size_t n = strlen(data);
    int ok = (fwrite(data, 1, n, f) == n) ? 0 : -1;
    fclose(f);
    return ok;
}

static int extract_payload(const char *self_path, const Footer *ft, const char *dest) {
    if (mkdir_p(dest) != 0) return -1;

    char winget_path[PATH_MAX];
    snprintf(winget_path, sizeof(winget_path), "%s/Apps/winget.txt", dest);
    char *saved_winget = read_small_file(winget_path);

    int pipefd[2];
    if (pipe(pipefd) != 0) { free(saved_winget); return -1; }

    pid_t pid = fork();
    if (pid < 0) {
        close(pipefd[0]); close(pipefd[1]); free(saved_winget); return -1;
    }
    if (pid == 0) {
        dup2(pipefd[0], STDIN_FILENO);
        close(pipefd[0]);
        close(pipefd[1]);
        execlp("tar", "tar", "-xzf", "-", "-C", dest, (char *)NULL);
        _exit(127);
    }
    close(pipefd[0]);

    FILE *f = fopen(self_path, "rb");
    if (!f) { close(pipefd[1]); waitpid(pid, NULL, 0); free(saved_winget); return -1; }
    if (fseeko(f, (off_t)ft->offset, SEEK_SET) != 0) {
        fclose(f); close(pipefd[1]); waitpid(pid, NULL, 0); free(saved_winget); return -1;
    }

    unsigned char buf[65536];
    uint64_t remaining = ft->size;
    int write_err = 0;
    while (remaining > 0) {
        size_t chunk = remaining > sizeof(buf) ? sizeof(buf) : (size_t)remaining;
        size_t n = fread(buf, 1, chunk, f);
        if (n == 0) { write_err = 1; break; }
        size_t written = 0;
        while (written < n) {
            ssize_t w = write(pipefd[1], buf + written, n - written);
            if (w < 0 && errno == EINTR) continue;
            if (w <= 0) { write_err = 1; break; }
            written += (size_t)w;
        }
        if (write_err) break;
        remaining -= n;
    }
    fclose(f);
    close(pipefd[1]);

    int status = 0;
    waitpid(pid, &status, 0);

    if (saved_winget && saved_winget[0] != '\0') {
        char apps_dir[PATH_MAX];
        snprintf(apps_dir, sizeof(apps_dir), "%s/Apps", dest);
        mkdir_p(apps_dir);
        write_small_file(winget_path, saved_winget);
    }
    free(saved_winget);

    return (!write_err && WIFEXITED(status) && WEXITSTATUS(status) == 0) ? 0 : -1;
}

/* "v2.9.7" or "v2.9.7-3-gabc" as one comparable number; 0 when it isn't a version */
static long version_number(const char *v) {
    int a = 0, b = 0, c = 0;
    if (!v || sscanf(v, "v%d.%d.%d", &a, &b, &c) != 3) return 0;
    return a * 1000000L + b * 1000L + c;
}

static void link_nearby_isos(const char *self_dir, const char *install_dir) {
    DIR *d = opendir(self_dir);
    if (!d) return;
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        const char *name = ent->d_name;
        size_t len = strlen(name);
        if (len < 5) continue;
        const char *ext = name + len - 4;
        if (strcasecmp(ext, ".iso") != 0 && strcasecmp(ext, ".esd") != 0) continue;
        if (len >= 11 && strcasecmp(name + len - 11, "-custom.iso") == 0) continue;
        char src[PATH_MAX], dst[PATH_MAX];
        snprintf(src, sizeof(src), "%s/%s", self_dir, name);
        snprintf(dst, sizeof(dst), "%s/%s", install_dir, name);
        struct stat st, lst;
        if (stat(src, &st) == 0 && S_ISREG(st.st_mode)) {
            if (lstat(dst, &lst) == 0 && S_ISLNK(lst.st_mode) && stat(dst, &st) != 0)
                unlink(dst); /* remove dangling symlink */
            if (lstat(dst, &lst) != 0) {
                if (symlink(src, dst) != 0) { /* ignore */ }
            }
        }
    }
    closedir(d);
}

static void migrate_legacy(const char *home, const char *install_dir) {
    const char *xdg = getenv("XDG_DATA_HOME");
    char legacy[PATH_MAX];
    if (xdg && xdg[0]) snprintf(legacy, sizeof(legacy), "%s/win11-custom", xdg);
    else snprintf(legacy, sizeof(legacy), "%s/.local/share/win11-custom", home);
    struct stat st;
    if (stat(legacy, &st) != 0 || !S_ISDIR(st.st_mode)) return;

    const char *files[] = { "profile.json", "pc-check.json" };
    for (int i = 0; i < 2; i++) {
        char src[PATH_MAX], dst[PATH_MAX];
        snprintf(src, sizeof(src), "%s/%s", legacy, files[i]);
        snprintf(dst, sizeof(dst), "%s/%s", install_dir, files[i]);
        if (stat(src, &st) == 0 && stat(dst, &st) != 0) {
            char *data = read_small_file(src);
            if (data) { write_small_file(dst, data); free(data); }
        }
    }
}

int main(int argc, char **argv) {
    signal(SIGPIPE, SIG_IGN);
    char self_path[PATH_MAX];
    ssize_t slen = readlink("/proc/self/exe", self_path, sizeof(self_path) - 1);
    if (slen <= 0) {
        fprintf(stderr, "Failed to locate executable path.\n");
        return 1;
    }
    self_path[slen] = '\0';

    Footer ft;
    if (read_footer(self_path, &ft) != 0) {
        fprintf(stderr, "Corrupt or missing embedded payload.\n");
        return 1;
    }

    if (argc >= 2 && (strcmp(argv[1], "--version") == 0 || strcmp(argv[1], "-v") == 0)) {
        printf("Win11 Magic Install %s (%s)\n", ft.version, ft.hash);
        return 0;
    }

    if (argc >= 2 && strcmp(argv[1], "--extract") == 0) {
        const char *dest = (argc >= 3) ? argv[2] : "./win11-magic-install";
        if (extract_payload(self_path, &ft, dest) != 0) {
            fprintf(stderr, "Extraction failed.\n");
            return 1;
        }
        printf("Extracted Win11 Magic Install (%s) to: %s\n", ft.version, dest);
        return 0;
    }

    const char *home = getenv("HOME");
    if (!home || !home[0]) { fprintf(stderr, "HOME is not set.\n"); return 1; }

    char install_dir[PATH_MAX];
    const char *override = getenv("W11M_DIR");
    const char *xdg = getenv("XDG_DATA_HOME");
    if (override && override[0]) snprintf(install_dir, sizeof(install_dir), "%s", override);
    else if (xdg && xdg[0]) snprintf(install_dir, sizeof(install_dir), "%s/win11-magic-install", xdg);
    else snprintf(install_dir, sizeof(install_dir), "%s/.local/share/win11-magic-install", home);

    char hash_path[PATH_MAX];
    snprintf(hash_path, sizeof(hash_path), "%s/.payload-hash", install_dir);
    char *cur_hash = read_small_file(hash_path);
    int need_extract = 1;
    if (cur_hash) {
        size_t hl = strlen(cur_hash);
        while (hl > 0 && (cur_hash[hl - 1] == '\n' || cur_hash[hl - 1] == '\r')) cur_hash[--hl] = '\0';
        if (strcmp(cur_hash, ft.hash) == 0) need_extract = 0;
        free(cur_hash);
    }

    char launcher[PATH_MAX];
    snprintf(launcher, sizeof(launcher), "%s/win11-magic-install", install_dir);
    struct stat st;
    if (stat(launcher, &st) != 0) need_extract = 1;

    /* An old download opened by mistake must not replace a newer copy: it would put old files on the stick. */
    if (need_extract && stat(launcher, &st) == 0 && !getenv("W11M_ALLOW_OLDER")) {
        char ver_path[PATH_MAX];
        snprintf(ver_path, sizeof(ver_path), "%s/.version", install_dir);
        char *cur_ver = read_small_file(ver_path);
        if (cur_ver) cur_ver[strcspn(cur_ver, "\r\n")] = '\0';
        if (version_number(cur_ver) > version_number(ft.version)) {
            fprintf(stderr, "This file is %s, but the newer %s is already installed, so that one is opened.\n"
                            "Delete this old file. (W11M_ALLOW_OLDER=1 installs it anyway.)\n", ft.version, cur_ver);
            need_extract = 0;
        }
        free(cur_ver);
    }

    if (need_extract) {
        if (extract_payload(self_path, &ft, install_dir) != 0) {
            fprintf(stderr, "Failed to unpack Win11 Magic Install to %s\n", install_dir);
            return 1;
        }
        char hash_line[80];
        snprintf(hash_line, sizeof(hash_line), "%s\n", ft.hash);
        write_small_file(hash_path, hash_line);

        char bin_dir[PATH_MAX], link1[PATH_MAX], link2[PATH_MAX];
        snprintf(bin_dir, sizeof(bin_dir), "%s/.local/bin", home);
        mkdir_p(bin_dir);
        snprintf(link1, sizeof(link1), "%s/win11-magic-install", bin_dir);
        snprintf(link2, sizeof(link2), "%s/win11-custom", bin_dir);
        unlink(link1); if (symlink(launcher, link1) != 0) {}
        unlink(link2); if (symlink(launcher, link2) != 0) {}
    }

    migrate_legacy(home, install_dir);

    char self_copy[PATH_MAX];
    snprintf(self_copy, sizeof(self_copy), "%s", self_path);
    const char *self_dir = dirname(self_copy);
    link_nearby_isos(self_dir, install_dir);

    if (argc >= 2 && strcmp(argv[1], "--cli") == 0) {
        char script[PATH_MAX];
        snprintf(script, sizeof(script), "%s/app/linux/make-usb.sh", install_dir);
        char **nargv = (char **)calloc((size_t)argc + 2, sizeof(char *));
        nargv[0] = "bash";
        nargv[1] = script;
        for (int i = 2; i < argc; i++) nargv[i] = argv[i];
        execvp("bash", nargv);
        return 127;
    }

    if (argc >= 2 && (strcmp(argv[1], "--check-pc") == 0 || strcmp(argv[1], "--pc-check") == 0)) {
        char rust_cli[PATH_MAX];
        snprintf(rust_cli, sizeof(rust_cli), "%s/app/linux/win11-magic-cli", install_dir);
        if (access(rust_cli, X_OK) == 0) {
            char **nargv = (char **)calloc((size_t)argc + 2, sizeof(char *));
            nargv[0] = rust_cli;
            nargv[1] = "pc-check";
            for (int i = 2; i < argc; i++) nargv[i] = argv[i];
            execv(rust_cli, nargv);
            return 127;
        }
        char script[PATH_MAX];
        snprintf(script, sizeof(script), "%s/app/linux/w11c.py", install_dir);
        char **nargv = (char **)calloc((size_t)argc + 4, sizeof(char *));
        nargv[0] = "python3";
        nargv[1] = "-I";
        nargv[2] = script;
        nargv[3] = "pc-check";
        for (int i = 2; i < argc; i++) nargv[i + 2] = argv[i];
        execvp("python3", nargv);
        return 127;
    }

    char **nargv = (char **)calloc((size_t)argc + 2, sizeof(char *));
    nargv[0] = launcher;
    for (int i = 1; i < argc; i++) nargv[i] = argv[i];
    execv(launcher, nargv);
    perror("execv");
    return 127;
}

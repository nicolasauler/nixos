// Guest-only faults. Stop the actual tool at a chosen write, rather than
// hoping a sleep hits the right hotzone or filesystem transition.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fs.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <unistd.h>

static int target(int fd, const char *device) {
    struct stat file, disk;
    return fstat(fd, &file) == 0 && S_ISBLK(file.st_mode) &&
           stat(device, &disk) == 0 && file.st_rdev == disk.st_rdev;
}

static const char *grow_device;

static void interrupt_open(void) {
    // The real command has returned from activation but has not exited yet.
    dprintf(STDERR_FILENO, "interrupting activated mapping\n");
    kill(0, SIGINT);
    _exit(1);
}

__attribute__((constructor)) static void fault(int argc, char **argv) {
    const char *cut = getenv("CUT");
    if (argc == 2 && strcmp(program_invocation_short_name, "resize2fs") == 0)
        grow_device = argv[1];
    if (!cut || strcmp(cut, "activate") != 0 || argc < 2 ||
        strcmp(program_invocation_short_name, "cryptsetup") != 0)
        return;
    if (strcmp(argv[1], "open") == 0)
        atexit(interrupt_open);
    if (strcmp(argv[1], "close") == 0) {
        dprintf(STDERR_FILENO, "interrupting supervisor during close\n");
        kill(getppid(), SIGINT);
        // Outlast subprocess's 250 ms grace after KeyboardInterrupt. Without
        // the supervisor's signal mask it would kill us before the real close.
        sleep(1);
    }
}

ssize_t read(int fd, void *buf, size_t count) {
    ssize_t (*original)(int, void *, size_t) = dlsym(RTLD_NEXT, "read");
    const char *cut = getenv("CUT");
    if (cut && strcmp(cut, "swap-error") == 0 &&
        strcmp(program_invocation_short_name, "blkid") == 0 && target(fd, "/dev/vdb3")) {
        dprintf(STDERR_FILENO, "injected swap probe EIO\n");
        errno = EIO;
        return -1;
    }
    return original(fd, buf, count);
}

int fsync(int fd) {
    int (*original)(int) = dlsym(RTLD_NEXT, "fsync");
    const char *cut = getenv("CUT");
    if (cut && strcmp(cut, "swap-flush") == 0 &&
        strcmp(program_invocation_short_name, "sync") == 0 && target(fd, "/dev/vdb3")) {
        dprintf(STDERR_FILENO, "injected swap flush EIO\n");
        errno = EIO;
        return -1;
    }
    return original(fd);
}

static void freeze(off_t offset, size_t count) {
    int marker = open("/run/cut", O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (marker < 0)
        return;
    dprintf(marker, "%d %ld %zu\n", getpid(), offset, count);
    close(marker);
    raise(SIGSTOP);
}

ssize_t write(int fd, const void *buf, size_t count) {
    ssize_t (*original)(int, const void *, size_t) = dlsym(RTLD_NEXT, "write");
    const char *cut = getenv("CUT");
    if (!cut || !target(fd, "/dev/vdb2"))
        return original(fd, buf, count);

    off_t offset = lseek(fd, 0, SEEK_CUR);
    off_t start, bytes;
    size_t length;
    if (sscanf(cut, "%ld:%zu", &start, &length) == 2 && offset == start && count == length)
        freeze(offset, count);

    if (count == (1 << 20) && ioctl(fd, BLKGETSIZE64, &bytes) == 0 &&
        offset == bytes - (16 << 20)) {
        if (strcmp(cut, "wipe-error") == 0) {
            errno = EIO;
            return -1;
        }
        if (strcmp(cut, "wipe-cut") == 0) {
            ssize_t result = original(fd, buf, count);
            if (result == (ssize_t)count && fsync(fd) == 0)
                freeze(offset, count);
            return result;
        }
    }
    return original(fd, buf, count);
}

static void after_write(int fd, off_t offset, ssize_t result) {
    static unsigned writes;
    const char *cut = getenv("CUT");
    if (!cut || result <= 0 || strcmp(program_invocation_short_name, "resize2fs") != 0)
        return;

    // Shrink: wait for EXT2_ERROR_FS in the primary ext4 superblock.
    // Growth: interrupt after several additional metadata writes.
    unsigned char state;
    if (strcmp(cut, "shrink") == 0 && target(fd, "/dev/vdb2") &&
        pread(fd, &state, 1, 1024 + 58) == 1 && (state & 2) && fsync(fd) == 0)
        freeze(offset, result);
    if (strcmp(cut, "grow") == 0 && grow_device && target(fd, grow_device) &&
        ++writes == 5 && fsync(fd) == 0)
        freeze(offset, result);
}

ssize_t pwrite64(int fd, const void *buf, size_t count, off64_t offset) {
    ssize_t (*original)(int, const void *, size_t, off64_t) = dlsym(RTLD_NEXT, "pwrite64");
    ssize_t result = original(fd, buf, count, offset);
    after_write(fd, offset, result);
    return result;
}

ssize_t pwrite(int fd, const void *buf, size_t count, off_t offset) {
    ssize_t (*original)(int, const void *, size_t, off_t) = dlsym(RTLD_NEXT, "pwrite");
    ssize_t result = original(fd, buf, count, offset);
    after_write(fd, offset, result);
    return result;
}

int execv(const char *path, char *const argv[]) {
    int (*original)(const char *, char *const[]) = dlsym(RTLD_NEXT, "execv");
    const char *cut = getenv("CUT");
    if (cut && strcmp(cut, "short-shrink") == 0 && strcmp(argv[0], "resize2fs") == 0 &&
        argv[1] && argv[2] && strcmp(argv[2], "458752K") == 0) {
        char *changed[] = {argv[0], argv[1], "500M", NULL};
        return original(path, changed);
    }
    return original(path, argv);
}

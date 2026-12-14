// Only loaded inside the interruption VM. Stop the actual tool in a write,
// rather than hoping a sleep hits a particular 16 MiB chunk. Also inject
// a real wipe I/O error and make resize2fs leave too little space.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int target(int fd, const char *device) {
    struct stat file, disk;
    return fstat(fd, &file) == 0 && S_ISBLK(file.st_mode) &&
           stat(device, &disk) == 0 && file.st_rdev == disk.st_rdev;
}

static void freeze(off_t offset) {
    int marker = open("/run/cut", O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (marker < 0)
        return;
    dprintf(marker, "%d %ld\n", getpid(), offset);
    close(marker);
    raise(SIGSTOP);
}

ssize_t write(int fd, const void *buf, size_t count) {
    ssize_t (*original)(int, const void *, size_t) = dlsym(RTLD_NEXT, "write");
    const char *cut = getenv("CUT");
    if (cut && count == (1 << 20) && target(fd, "/dev/vdb2") &&
        lseek(fd, 0, SEEK_CUR) == (496 << 20)) {
        if (strcmp(cut, "wipe-error") == 0) {
            errno = EIO;
            return -1;
        }
        if (strcmp(cut, "wipe-cut") == 0) {
            ssize_t result = original(fd, buf, count);
            if (result == (ssize_t)count && fsync(fd) == 0)
                freeze(496 << 20);
            return result;
        }
    }
    if (cut && atol(cut) > 0 && count == (16 << 20) && target(fd, "/dev/vdb2")) {
        off_t offset = lseek(fd, 0, SEEK_CUR);
        if (offset == (atol(cut) << 20))
            freeze(offset);
    }
    return original(fd, buf, count);
}

// Interrupt growth after the initial dirty superblock and several writes
// to filesystem metadata, rather than at entry to resize2fs.
static void after_write(int fd, off_t offset, ssize_t result) {
    static unsigned writes;
    const char *cut = getenv("CUT");
    if (cut && strcmp(cut, "0") == 0 && result > 0 &&
        strcmp(program_invocation_short_name, "resize2fs") == 0 &&
        target(fd, "/dev/mapper/root") && ++writes == 5 && fsync(fd) == 0)
        freeze(offset);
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

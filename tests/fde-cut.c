// Only loaded inside the interruption VM. Stop the actual tool in a write,
// rather than hoping a sleep hits a particular 16 MiB chunk. No write or
// return value is synthesized: the driver cuts power or sends SIGINT.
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
    if (cut && atol(cut) > 0 && count == (16 << 20) && target(fd, "/dev/vdb2")) {
        off_t offset = lseek(fd, 0, SEEK_CUR);
        if (offset == (atol(cut) << 20))
            freeze(offset);
    }
    return original(fd, buf, count);
}

// resize2fs marks the filesystem unclean before changing its geometry.
// Stop after that first superblock write has reached the disk.
static void after_write(int fd, off_t offset, ssize_t result) {
    if (result > 0 && strcmp(program_invocation_short_name, "resize2fs") == 0 &&
        target(fd, "/dev/mapper/root") && fsync(fd) == 0)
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

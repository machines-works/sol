// timens_exec — helper to run a command inside a time namespace with a monotonic clock offset.
// Used by sol to restore CRIU checkpoints with correct CLOCK_MONOTONIC values,
// preventing libuv/Node.js timer assertions after process restore.
//
// Build: gcc -o timens_exec timens_exec.c
// Usage: timens_exec <monotonic_offset_seconds> <command> [args...]
//
// The child process sees CLOCK_MONOTONIC = real_monotonic + offset.

#define _GNU_SOURCE
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/wait.h>

int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "Usage: timens_exec <mono_offset_sec> <cmd> [args...]\n");
        return 1;
    }

    long offset = atol(argv[1]);

    // Create new time namespace (current process stays in the old one)
    if (unshare(CLONE_NEWTIME) != 0) {
        perror("unshare CLONE_NEWTIME");
        return 1;
    }

    // Write monotonic offset BEFORE any child enters the namespace
    int fd = open("/proc/self/timens_offsets", O_WRONLY);
    if (fd < 0) {
        perror("open timens_offsets");
        return 1;
    }
    char buf[64];
    int n = snprintf(buf, sizeof(buf), "monotonic %ld 0\n", offset);
    if (write(fd, buf, n) != n) {
        perror("write timens_offsets");
        close(fd);
        return 1;
    }
    close(fd);

    // Fork — child inherits the new time namespace with offset applied
    pid_t pid = fork();
    if (pid < 0) {
        perror("fork");
        return 1;
    }
    if (pid == 0) {
        execvp(argv[2], &argv[2]);
        perror("execvp");
        return 1;
    }

    int status;
    waitpid(pid, &status, 0);
    return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}

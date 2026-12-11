#include <libproc.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>

static int running_executables(const char *executable) {
    struct stat expected;
    if (stat(executable, &expected) != 0) {
        perror("Could not identify the MacWheels executable");
        return 1;
    }

    int pid;
    while (scanf("%d", &pid) == 1) {
        char path[PROC_PIDPATHINFO_MAXSIZE];
        struct stat actual;
        if (pid > 0 && proc_pidpath(pid, path, sizeof(path)) > 0 &&
            stat(path, &actual) == 0 && actual.st_dev == expected.st_dev && actual.st_ino == expected.st_ino) {
            printf("%d\n", pid);
        }
    }
    return ferror(stdin) ? 1 : 0;
}

int main(int argc, char *argv[]) {
    if (argc == 3 && strcmp(argv[1], "running") == 0) {
        return running_executables(argv[2]);
    }
    if (argc != 4 || (strcmp(argv[1], "install") != 0 && strcmp(argv[1], "replace") != 0)) {
        fprintf(stderr, "Usage: %s install|replace staged-app destination\n", argv[0]);
        return 2;
    }

    unsigned int flags = strcmp(argv[1], "replace") == 0 ? RENAME_SWAP : RENAME_EXCL;
    if (renamex_np(argv[2], argv[3], flags) != 0) {
        perror("Could not publish MacWheels.app");
        return 1;
    }
    return 0;
}

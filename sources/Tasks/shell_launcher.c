 // This function runs the user's shell, replacing the current process with the shell, and
// inserting a "-" at the start of argv[0] to make it think it's a login shell. Unfortunately,
// Apple's login(1) doesn't let you preserve the working directory and also start a login shell,
// which iTerm2 needs to be able to do. This is meant to be run this way:
//   /usr/bin/login -fpl $USER /full/path/to/ShellLauncher --launch_shell

#include "shell_launcher.h"

#include <err.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <unistd.h>

static const char *UnprefixedCustomShell(const char *shell) {
    if (shell == NULL) {
        return NULL;
    }
    const char *prefix = "SHELL=";
    const size_t len = strlen(prefix);
    if (!strncmp(shell, prefix, len)) {
        return shell + len;
    }
    return NULL;
}

int launch_shell(const char *customShell, int num_extra_args, const char **extra_args) {
    const char *shell = UnprefixedCustomShell(customShell) ? : getenv("SHELL");
    if (!shell) {
        err(1, "SHELL environment variable not set");
    }
    if (customShell) {
        extern const char **environ;
        for (int i = 0; environ[i] != NULL; i++) {
            if (!strncmp(environ[i], "SHELL=", strlen("SHELL="))) {
                environ[i] = customShell;
                break;
            }
        }
    }
    char *slash = strrchr(shell, '/');
    char *argv0;
    int len;
    if (slash) {
        len = asprintf(&argv0, "-%s", slash + 1);
    } else {
        len = asprintf(&argv0, "-%s", shell);
    }
    if (!argv0) {
        err(1, "asprintf returned NULL (out of memory?)");
    }
    if (len <= 0) {
        err(1, "failed to format shell's argv[0]");
    }
    if (len >= MAXPATHLEN) {
        errx(1, "shell path is too long");
    }

    char *argv[num_extra_args + 2];
    argv[0] = argv0;
    int i;
    for (i = 0; i < num_extra_args; i++) {
        argv[i + 1] = strdup(extra_args[i]);
    }
    argv[i + 1] = NULL;

    execvp(shell, argv);
    err(1, "Failed to exec %s with arg %s", shell, argv0);
}

// Runs a command that a program reported with OSC 7577 (Program Resume Protocol). iTerm2 types
// `ShellLauncher --resume FILE` at the restored shell's first prompt, so the command runs as a
// job of the user's interactive shell, after its startup files have set up PATH and the rest of
// the environment. FILE holds the working directory followed by each argument, every one ended
// by a NUL byte. It is read once and removed, so nothing can run it again and no shell parses
// any of it: execvp gets the arguments exactly as reported, and looks the program up on PATH,
// bypassing the shell's aliases, functions, and builtins.
int resume_program(const char *path) {
    const int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) {
        err(1, "Can't open %s", path);
    }
    struct stat sb;
    if (fstat(fd, &sb) != 0) {
        err(1, "Can't stat %s", path);
    }
    // Only a file this user wrote and nobody else can change may say what to run.
    if (!S_ISREG(sb.st_mode) || sb.st_uid != getuid() || (sb.st_mode & 077) != 0) {
        errx(1, "%s must be a regular file owned by you and readable only by you", path);
    }
    if (unlink(path) != 0) {
        err(1, "Can't remove %s", path);
    }
    const off_t limit = 1024 * 1024;
    if (sb.st_size <= 0 || sb.st_size > limit) {
        errx(1, "%s has an unexpected size", path);
    }
    char *buffer = malloc((size_t)sb.st_size + 1);
    if (!buffer) {
        err(1, "Out of memory");
    }
    size_t total = 0;
    while (total < (size_t)sb.st_size) {
        const ssize_t n = read(fd, buffer + total, (size_t)sb.st_size - total);
        if (n < 0 && errno == EINTR) {
            continue;
        }
        if (n < 0) {
            err(1, "Can't read %s", path);
        }
        if (n == 0) {
            errx(1, "%s is shorter than expected", path);
        }
        total += (size_t)n;
    }
    close(fd);
    if (buffer[total - 1] != '\0') {
        errx(1, "%s is malformed", path);
    }
    // Count the NUL-terminated strings: a directory, then at least one argument.
    int count = 0;
    for (size_t i = 0; i < total; i++) {
        if (buffer[i] == '\0') {
            count++;
        }
    }
    if (count < 2) {
        errx(1, "%s names no program", path);
    }
    char **strings = calloc((size_t)count + 1, sizeof(char *));
    if (!strings) {
        err(1, "Out of memory");
    }
    char *p = buffer;
    for (int i = 0; i < count; i++) {
        strings[i] = p;
        p += strlen(p) + 1;
    }
    const char *directory = strings[0];
    char **argv = strings + 1;
    if (directory[0] != '\0' && chdir(directory) != 0) {
        err(1, "Can't change to %s", directory);
    }
    if (argv[0][0] == '\0') {
        errx(1, "%s names an empty program", path);
    }
    execvp(argv[0], argv);
    err(127, "Can't run %s", argv[0]);
}

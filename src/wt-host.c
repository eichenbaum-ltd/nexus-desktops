// Copyright (c) Eichenbaum Limited. Licensed under the MIT licence (see LICENSE).

// Runs a program in the user's own WSL distribution from inside the bundled
// desktop runtime, which sees that distribution at /host. With no arguments,
// starts the user's login shell there.
//
// Installed setuid root, because chroot needs it. Privileges are dropped
// before anything of the caller's runs. The runtime's folder is mode 0700, so
// only processes already inside the runtime can reach this; and outside its
// private mount namespace there is no /host for it to enter.

#define _GNU_SOURCE
#include <limits.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>

static void die(const char* what)
{
    perror(what);
    exit(127);
}

// fgetpwent rather than getpwuid: a static binary mustn't use NSS, and this
// reads the distribution's own passwd.
static struct passwd* find_user(const uid_t uid)
{
    FILE* const file = fopen("/etc/passwd", "r");
    struct passwd* entry = NULL;
    if (file)
    {
        while ((entry = fgetpwent(file)) && entry->pw_uid != uid)
        {
        }
        fclose(file);
    }
    return entry;
}

int main(int argc, char** argv)
{
    const uid_t uid = getuid();
    const gid_t gid = getgid();

    char cwd[PATH_MAX];
    if (!getcwd(cwd, sizeof(cwd)))
    {
        strcpy(cwd, "/");
    }

    if (chroot("/host") != 0)
    {
        die("wt-host: chroot");
    }
    if (setresgid(gid, gid, gid) != 0 || setresuid(uid, uid, uid) != 0)
    {
        die("wt-host: dropping privileges");
    }

    const struct passwd* const user = find_user(uid);

    if (chdir(cwd) != 0 && (!user || chdir(user->pw_dir) != 0) && chdir("/") != 0)
    {
        die("wt-host: chdir");
    }

    // The desktop's own, which mean nothing to the distribution's programs.
    unsetenv("XDG_CONFIG_HOME");
    unsetenv("XDG_CONFIG_DIRS");
    unsetenv("XDG_DATA_DIRS");
    unsetenv("LIBGL_ALWAYS_SOFTWARE");
    unsetenv("GALLIUM_DRIVER");
    unsetenv("LD_LIBRARY_PATH");

    setenv("PATH", "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games", 1);

    if (argc > 1)
    {
        execvp(argv[1], argv + 1);
        die(argv[1]);
    }

    const char* const shell = user && user->pw_shell && *user->pw_shell ? user->pw_shell : "/bin/sh";
    const char* const slash = strrchr(shell, '/');
    char login[PATH_MAX];
    snprintf(login, sizeof(login), "-%s", slash ? slash + 1 : shell);
    execl(shell, login, (char*)NULL);
    die(shell);
}

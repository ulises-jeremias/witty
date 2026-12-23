#ifndef WITTY_UI_SIGNAL_NIX_H
#define WITTY_UI_SIGNAL_NIX_H

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <unistd.h>

static int witty_sigusr2_pipe[2] = {-1, -1};
static int witty_sigusr2_ready_pipe[2] = {-1, -1};
static volatile sig_atomic_t witty_sigusr2_stopping = 0;

static void witty_sigusr2_handler(int sig) {
    (void)sig;
    int saved_errno = errno;
    int wfd = witty_sigusr2_pipe[1];
    if (wfd >= 0) {
        char byte = 1;
        ssize_t written;
        do {
            written = write(wfd, &byte, 1);
        } while (written < 0 && errno == EINTR);
        (void)written;
    }
    errno = saved_errno;
}

static inline int witty_sigusr2_set_nonblock_cloexec(int fd) {
    int flags = fcntl(fd, F_GETFD, 0);
    if (flags >= 0) {
        (void)fcntl(fd, F_SETFD, flags | FD_CLOEXEC);
    }
    int status = fcntl(fd, F_GETFL, 0);
    if (status < 0) {
        return -1;
    }
    return fcntl(fd, F_SETFL, status | O_NONBLOCK);
}

static inline void witty_sigusr2_close_pair(int fds[2]) {
    if (fds[0] >= 0) {
        close(fds[0]);
        fds[0] = -1;
    }
    if (fds[1] >= 0) {
        close(fds[1]);
        fds[1] = -1;
    }
}

static inline void witty_sigusr2_close_pipes(void) {
    witty_sigusr2_close_pair(witty_sigusr2_pipe);
    witty_sigusr2_close_pair(witty_sigusr2_ready_pipe);
}

static inline int witty_sigusr2_open_pipe(int dst[2]) {
    int fds[2] = {-1, -1};
    if (pipe(fds) != 0) {
        return -1;
    }
    if (witty_sigusr2_set_nonblock_cloexec(fds[0]) != 0 ||
        witty_sigusr2_set_nonblock_cloexec(fds[1]) != 0) {
        close(fds[0]);
        close(fds[1]);
        return -1;
    }
    dst[0] = fds[0];
    dst[1] = fds[1];
    return 0;
}

static inline int witty_sigusr2_init(void) {
    witty_sigusr2_close_pipes();
    witty_sigusr2_stopping = 0;

    if (witty_sigusr2_open_pipe(witty_sigusr2_pipe) != 0) {
        return -1;
    }
    if (witty_sigusr2_open_pipe(witty_sigusr2_ready_pipe) != 0) {
        witty_sigusr2_close_pipes();
        return -1;
    }

    struct sigaction sa;
    sa.sa_handler = witty_sigusr2_handler;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_RESTART;
    if (sigaction(SIGUSR2, &sa, NULL) != 0) {
        witty_sigusr2_close_pipes();
        return -1;
    }
    return 0;
}

static inline int witty_sigusr2_wait(void) {
    for (;;) {
        if (witty_sigusr2_stopping != 0) {
            return 0;
        }
        int rfd = witty_sigusr2_pipe[0];
        if (rfd < 0) {
            return 0;
        }
        struct pollfd pfd;
        pfd.fd = rfd;
        pfd.events = POLLIN;
        pfd.revents = 0;
        int rc = poll(&pfd, 1, -1);
        if (rc < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (witty_sigusr2_stopping != 0) {
            return 0;
        }
        char drain[64];
        int saw_signal = 0;
        for (;;) {
            ssize_t n = read(rfd, drain, sizeof(drain));
            if (n <= 0) {
                break;
            }
            for (ssize_t i = 0; i < n; i++) {
                if (drain[i] == 1) {
                    saw_signal = 1;
                    break;
                }
            }
        }
        if (saw_signal) {
            int ready_fd = witty_sigusr2_ready_pipe[1];
            if (ready_fd >= 0) {
                char byte = 1;
                ssize_t written;
                do {
                    written = write(ready_fd, &byte, 1);
                } while (written < 0 && errno == EINTR);
                (void)written;
            }
            return 1;
        }
    }
}

static inline void witty_sigusr2_stop(void) {
    struct sigaction sa;
    sa.sa_handler = SIG_DFL;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = 0;
    (void)sigaction(SIGUSR2, &sa, NULL);

    witty_sigusr2_stopping = 1;
    int wfd = witty_sigusr2_pipe[1];
    if (wfd >= 0) {
        char byte = 0;
        ssize_t written;
        do {
            written = write(wfd, &byte, 1);
        } while (written < 0 && errno == EINTR);
        (void)written;
    }
}

static inline void witty_sigusr2_cleanup(void) {
    witty_sigusr2_close_pipes();
}

static inline bool witty_sigusr2_take_pending(void) {
    int rfd = witty_sigusr2_ready_pipe[0];
    if (rfd < 0) {
        return false;
    }
    char drain[64];
    bool pending = false;
    for (;;) {
        ssize_t n = read(rfd, drain, sizeof(drain));
        if (n <= 0) {
            break;
        }
        pending = true;
    }
    return pending;
}

#endif

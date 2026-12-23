#ifndef WITTY_UI_SIGNAL_NIX_H
#define WITTY_UI_SIGNAL_NIX_H

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <unistd.h>

static int witty_sigusr2_pipe[2] = {-1, -1};
static int witty_sigusr2_pending = 0;
static int witty_sigusr2_reload_ready = 0;
static int witty_sigusr2_stopping = 0;

static void witty_sigusr2_handler(int sig) {
    (void)sig;
    int saved_errno = errno;
    __atomic_store_n(&witty_sigusr2_pending, 1, __ATOMIC_RELEASE);
    int wfd = __atomic_load_n(&witty_sigusr2_pipe[1], __ATOMIC_ACQUIRE);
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

static inline void witty_sigusr2_close_pipes(void) {
    int rfd = __atomic_exchange_n(&witty_sigusr2_pipe[0], -1, __ATOMIC_ACQ_REL);
    int wfd = __atomic_exchange_n(&witty_sigusr2_pipe[1], -1, __ATOMIC_ACQ_REL);
    if (rfd >= 0) close(rfd);
    if (wfd >= 0) close(wfd);
}

static inline int witty_sigusr2_init(void) {
    witty_sigusr2_close_pipes();
    __atomic_store_n(&witty_sigusr2_pending, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&witty_sigusr2_reload_ready, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&witty_sigusr2_stopping, 0, __ATOMIC_RELEASE);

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
    __atomic_store_n(&witty_sigusr2_pipe[0], fds[0], __ATOMIC_RELEASE);
    __atomic_store_n(&witty_sigusr2_pipe[1], fds[1], __ATOMIC_RELEASE);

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
        if (__atomic_load_n(&witty_sigusr2_stopping, __ATOMIC_ACQUIRE) != 0) {
            return 0;
        }
        int rfd = __atomic_load_n(&witty_sigusr2_pipe[0], __ATOMIC_ACQUIRE);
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
        if (__atomic_load_n(&witty_sigusr2_stopping, __ATOMIC_ACQUIRE) != 0) {
            return 0;
        }
        char drain[64];
        while (read(rfd, drain, sizeof(drain)) > 0) {}
        if (__atomic_exchange_n(&witty_sigusr2_pending, 0, __ATOMIC_ACQ_REL) != 0) {
            __atomic_store_n(&witty_sigusr2_reload_ready, 1, __ATOMIC_RELEASE);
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

    __atomic_store_n(&witty_sigusr2_stopping, 1, __ATOMIC_RELEASE);
    int wfd = __atomic_load_n(&witty_sigusr2_pipe[1], __ATOMIC_ACQUIRE);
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
    __atomic_store_n(&witty_sigusr2_pending, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&witty_sigusr2_reload_ready, 0, __ATOMIC_RELEASE);
}

static inline bool witty_sigusr2_take_pending(void) {
    return __atomic_exchange_n(&witty_sigusr2_reload_ready, 0, __ATOMIC_ACQ_REL) != 0;
}

#endif

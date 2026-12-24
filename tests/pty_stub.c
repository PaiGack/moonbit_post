/*
 * 一个最小伪终端 stub：给 pty 单测用（`tests/pty_tui_test.mbt`）。
 *
 * 为什么自己写：`moon test` 里要测「加载 collection → 选一条 → 按 Enter →
 * 响应显示出来」「q 退出后终端干净」「ESC 序列与鼠标事件路径」，这些都要求
 * 被测程序跑在**一个有 controlling terminal 的 pty 上**。
 *
 * 实现与 moonbit core 的 `async/test_programs/pty` 同一套口径（open /dev/ptmx +
 * grantpt + unlockpt + ptsname + fork + setsid + TIOCSCTTY），但只留本项目要用的
 * 那一档：spawn 一个程序、把 master 的两端交出来读 / 写、拿 pid、关掉。
 * 非 Windows：Windows 上没有 pty，单测整份用 #cfg 跳过。
 */
#ifdef _WIN32

#include <stdint.h>
#include <moonbit.h>

struct mbt_pty {
  int32_t error;
  int32_t pid;
};

MOONBIT_FFI_EXPORT
struct mbt_pty *mbt_pty_spawn(moonbit_bytes_t path, moonbit_bytes_t arg,
                              int32_t rows, int32_t cols) {
  (void)path;
  (void)arg;
  (void)rows;
  (void)cols;
  struct mbt_pty *pty = calloc(1, sizeof(struct mbt_pty));
  pty->error = 1;
  return pty;
}

MOONBIT_FFI_EXPORT int32_t mbt_pty_take_input(struct mbt_pty *pty) {
  (void)pty;
  return -1;
}
MOONBIT_FFI_EXPORT int32_t mbt_pty_take_output(struct mbt_pty *pty) {
  (void)pty;
  return -1;
}
MOONBIT_FFI_EXPORT int32_t mbt_pty_error(struct mbt_pty *pty) { return pty->error; }
MOONBIT_FFI_EXPORT int32_t mbt_pty_pid(struct mbt_pty *pty) { return pty->pid; }
MOONBIT_FFI_EXPORT void mbt_pty_close(struct mbt_pty *pty) { free(pty); }

#else

#define _XOPEN_SOURCE 700
#ifndef __APPLE__
#define _DEFAULT_SOURCE
#endif

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>
#include <moonbit.h>

struct mbt_pty {
  int32_t error;
  int32_t pid;
  int input;
  int output;
};

static int pty_resize_terminal(int fd, int32_t rows, int32_t cols) {
  struct winsize size = {0};
  size.ws_row = (unsigned short)rows;
  size.ws_col = (unsigned short)cols;
  return ioctl(fd, TIOCSWINSZ, &size) == 0;
}

MOONBIT_FFI_EXPORT
struct mbt_pty *mbt_pty_spawn(moonbit_bytes_t path, moonbit_bytes_t arg,
                              int32_t rows, int32_t cols) {
  struct mbt_pty *pty = calloc(1, sizeof(struct mbt_pty));
  if (!pty) {
    fputs("pty: out of memory\n", stderr);
    exit(1);
  }
  int exec_status[2] = {-1, -1};
  pid_t child = -1;
  char *argv[] = {(char *)path, (char *)arg, NULL};
  pty->input = pty->output = -1;
  int master = open("/dev/ptmx", O_RDWR | O_NOCTTY | O_CLOEXEC | O_NONBLOCK);
  if (master < 0 || grantpt(master) < 0 || unlockpt(master) < 0 ||
      (pty->input = fcntl(master, F_DUPFD_CLOEXEC, 0)) < 0)
    goto fail;
  pty->output = master;
  char *name = ptsname(master);
  int slave = -1;
  if (!name || (slave = open(name, O_RDWR | O_NOCTTY | O_CLOEXEC)) < 0 ||
      !pty_resize_terminal(master, rows, cols) || pipe(exec_status) < 0 ||
      fcntl(exec_status[0], F_SETFD, FD_CLOEXEC) < 0 ||
      fcntl(exec_status[1], F_SETFD, FD_CLOEXEC) < 0)
    goto fail;
  child = fork();
  if (child < 0)
    goto fail;
  if (child == 0) {
    // child: 只做 async-signal-safe 的事
    sigset_t empty;
    sigemptyset(&empty);
    sigprocmask(SIG_SETMASK, &empty, NULL);
    if (setsid() < 0 || ioctl(slave, TIOCSCTTY, 0) < 0)
      _exit(127);
    for (int fd = 0; fd < 3; fd++) {
      if (dup2(slave, fd) < 0)
        _exit(127);
    }
    execv(argv[0], argv);
    int error = errno;
    ssize_t ignored = write(exec_status[1], &error, sizeof(error));
    (void)ignored;
    _exit(127);
  }
  close(exec_status[1]);
  exec_status[1] = -1;
  int child_error = 0;
  ssize_t n = read(exec_status[0], &child_error, sizeof(child_error));
  if (n != 0) {
    if (n > 0)
      errno = child_error;
    goto fail;
  }
  close(exec_status[0]);
  close(slave);
  pty->pid = (int32_t)child;
  return pty;

fail:
  pty->error = errno;
  if (child > 0) {
    kill(child, SIGKILL);
    waitpid(child, NULL, 0);
  }
  if (exec_status[0] >= 0) close(exec_status[0]);
  if (exec_status[1] >= 0) close(exec_status[1]);
  if (pty->input >= 0) close(pty->input);
  if (pty->output >= 0) close(pty->output);
  return pty;
}

MOONBIT_FFI_EXPORT
int32_t mbt_pty_take_input(struct mbt_pty *pty) {
  int input = pty->input;
  pty->input = -1;
  return input;
}

MOONBIT_FFI_EXPORT
int32_t mbt_pty_take_output(struct mbt_pty *pty) {
  int output = pty->output;
  pty->output = -1;
  return output;
}

MOONBIT_FFI_EXPORT
int32_t mbt_pty_error(struct mbt_pty *pty) { return pty->error; }

MOONBIT_FFI_EXPORT
int32_t mbt_pty_pid(struct mbt_pty *pty) { return pty->pid; }

MOONBIT_FFI_EXPORT
void mbt_pty_close(struct mbt_pty *pty) { free(pty); }

#endif

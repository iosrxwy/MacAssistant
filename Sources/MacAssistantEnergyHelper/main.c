/*
 * 能耗模式与电池 SMC 充电控制的常驻 root 辅助进程。
 * 父进程只在第一次需要提权操作时通过 osascript 把它拉起来，之后只往 Unix 套接字写一行白名单指令。
 * 这里不跑 shell：
 *   - pmset 只接受六种固定电源模式指令（-b/-c 0/1/2）
 *   - AppleSMC 只允许写入已知安全的电池充电/适配器/MagSafe 指示灯键，且退出时自动恢复被切断的适配器供电。
 */

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <IOKit/IOKitLib.h>

#define HELPER_PROTOCOL_VERSION "2"
#define DAEMON_CLIENT_READ_TIMEOUT_MS 30000

extern char **environ;

/* AppleSMC kernel call ABI (必须精确为 80 字节，arm64 与 x86_64 通用) */
typedef struct {
    char major;
    char minor;
    char build;
    char reserved[1];
    UInt16 release;
} SMCKeyData_vers_t;

typedef struct {
    UInt16 version;
    UInt16 length;
    UInt32 cpuPLimit;
    UInt32 gpuPLimit;
    UInt32 memPLimit;
} SMCKeyData_pLimitData_t;

typedef struct {
    UInt32 dataSize;
    UInt32 dataType;
    char dataAttributes;
} SMCKeyData_keyInfo_t;

typedef struct {
    UInt32 key;
    SMCKeyData_vers_t vers;
    SMCKeyData_pLimitData_t pLimitData;
    SMCKeyData_keyInfo_t keyInfo;
    char result;
    char status;
    char data8;
    UInt32 data32;
    uint8_t bytes[32];
} SMCKeyData_t;

_Static_assert(sizeof(SMCKeyData_t) == 80, "SMCKeyData_t must be 80 bytes");

enum {
    kSMCSelector = 2,
    kSMCReadKey = 5,
    kSMCWriteKey = 6,
    kSMCGetKeyInfo = 9
};

static volatile sig_atomic_t g_should_exit = 0;
static int g_adapter_inhibited = 0;

static void handle_stop_signal(int sig) {
    (void)sig;
    g_should_exit = 1;
}

static UInt32 smc_fourcc(const char key[4]) {
    return ((UInt32)(uint8_t)key[0] << 24)
         | ((UInt32)(uint8_t)key[1] << 16)
         | ((UInt32)(uint8_t)key[2] << 8)
         | ((UInt32)(uint8_t)key[3]);
}

static int smc_open(io_connect_t *conn) {
    io_service_t service = IOServiceGetMatchingService(
        kIOMainPortDefault,
        IOServiceMatching("AppleSMC")
    );
    if (service == IO_OBJECT_NULL) {
        return 0;
    }
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, conn);
    IOObjectRelease(service);
    return kr == KERN_SUCCESS;
}

static void smc_close(io_connect_t conn) {
    if (conn != IO_OBJECT_NULL) {
        IOServiceClose(conn);
    }
}

static int smc_get_key_info(io_connect_t conn, const char key[4], SMCKeyData_keyInfo_t *out_info) {
    SMCKeyData_t input;
    SMCKeyData_t output;
    size_t out_size = sizeof(output);
    memset(&input, 0, sizeof(input));
    memset(&output, 0, sizeof(output));
    input.key = smc_fourcc(key);
    input.data8 = kSMCGetKeyInfo;

    kern_return_t kr = IOConnectCallStructMethod(
        conn, kSMCSelector, &input, sizeof(input), &output, &out_size
    );
    if (kr != KERN_SUCCESS || output.result != 0) {
        return 0;
    }
    if (output.keyInfo.dataSize == 0 || output.keyInfo.dataSize > 32) {
        return 0;
    }
    if (out_info != NULL) {
        *out_info = output.keyInfo;
    }
    return 1;
}

static int smc_write_key(io_connect_t conn, const char key[4], const uint8_t *bytes, uint32_t len) {
    SMCKeyData_keyInfo_t info;
    if (!smc_get_key_info(conn, key, &info)) {
        return 0;
    }
    if (info.dataSize != len || len == 0 || len > 32) {
        return 0;
    }
    SMCKeyData_t input;
    SMCKeyData_t output;
    size_t out_size = sizeof(output);
    memset(&input, 0, sizeof(input));
    memset(&output, 0, sizeof(output));
    input.key = smc_fourcc(key);
    input.keyInfo.dataSize = info.dataSize;
    input.data8 = kSMCWriteKey;
    memcpy(input.bytes, bytes, len);

    kern_return_t kr = IOConnectCallStructMethod(
        conn, kSMCSelector, &input, sizeof(input), &output, &out_size
    );
    return kr == KERN_SUCCESS && output.result == 0;
}

/* 写入 CHTE（按固件实际字节宽度写 4 字节小端 ui32 或 1 字节） */
static int smc_write_chte(io_connect_t conn, int pause) {
    SMCKeyData_keyInfo_t info;
    if (!smc_get_key_info(conn, "CHTE", &info)) {
        return 0;
    }
    uint8_t payload[4] = {0, 0, 0, 0};
    if (pause) {
        payload[0] = 0x01;
    }
    if (info.dataSize == 4) {
        return smc_write_key(conn, "CHTE", payload, 4);
    }
    if (info.dataSize == 1) {
        return smc_write_key(conn, "CHTE", payload, 1);
    }
    return 0;
}

static int smc_restore_adapter(io_connect_t conn) {
    uint8_t zero = 0x00;
    int any = 0;
    int ok = 1;
    if (smc_get_key_info(conn, "CHIE", NULL)) {
        any = 1;
        ok = smc_write_key(conn, "CHIE", &zero, 1) && ok;
    }
    if (smc_get_key_info(conn, "CH0I", NULL)) {
        any = 1;
        ok = smc_write_key(conn, "CH0I", &zero, 1) && ok;
    }
    if (any && ok) {
        g_adapter_inhibited = 0;
        return 1;
    }
    return 0;
}

static void restore_adapter_failsafe(void) {
    if (!g_adapter_inhibited) {
        return;
    }
    io_connect_t conn = IO_OBJECT_NULL;
    if (smc_open(&conn)) {
        (void)smc_restore_adapter(conn);
        smc_close(conn);
    }
    g_adapter_inhibited = 0;
}

static int parse_strict_uint(const char *s, int min_val, int max_val, int *out) {
    if (s == NULL || *s == '\0') {
        return 0;
    }
    int value = 0;
    for (const char *p = s; *p != '\0'; ++p) {
        if (*p < '0' || *p > '9') {
            return 0;
        }
        value = value * 10 + (*p - '0');
        if (value > max_val) {
            return 0;
        }
    }
    if (value < min_val || value > max_val) {
        return 0;
    }
    *out = value;
    return 1;
}

static int parse_strict_uid(const char *s, uid_t *out) {
    if (s == NULL || *s == '\0') {
        return 0;
    }
    for (const char *p = s; *p != '\0'; ++p) {
        if (*p < '0' || *p > '9') {
            return 0;
        }
    }
    errno = 0;
    char *end = NULL;
    unsigned long val = strtoul(s, &end, 10);
    if (errno != 0 || end == NULL || *end != '\0') {
        return 0;
    }
    if (val >= (unsigned long)UINT32_MAX) {
        return 0;
    }
    *out = (uid_t)val;
    return 1;
}

static int write_all(int fd, const char *text) {
    size_t length = strlen(text);
    size_t sent = 0;
    while (sent < length) {
        ssize_t count = write(fd, text + sent, length - sent);
        if (count < 0) {
            if (errno == EINTR) {
                continue;
            }
            return -1;
        }
        if (count == 0) {
            return -1;
        }
        sent += (size_t)count;
    }
    return 0;
}

/* 1 读到一行，0 对端关闭或超时，-1 出错或一行长得不像协议。timeout_ms < 0 表示不设超时。 */
static int read_line_timeout(int fd, char *buffer, size_t capacity, int timeout_ms) {
    size_t used = 0;
    struct timespec start;
    if (capacity == 0) {
        return -1;
    }
    if (timeout_ms >= 0) {
        clock_gettime(CLOCK_MONOTONIC, &start);
    }
    while (used + 1 < capacity) {
        if (g_should_exit) {
            return 0;
        }
        if (timeout_ms >= 0) {
            struct timespec now;
            clock_gettime(CLOCK_MONOTONIC, &now);
            long elapsed_ms = (now.tv_sec - start.tv_sec) * 1000L
                            + (now.tv_nsec - start.tv_nsec) / 1000000L;
            long remaining_ms = (long)timeout_ms - elapsed_ms;
            if (remaining_ms <= 0) {
                return 0;
            }
            int slice_ms = remaining_ms > 500 ? 500 : (int)remaining_ms;
            struct pollfd pfd;
            pfd.fd = fd;
            pfd.events = POLLIN;
            pfd.revents = 0;
            int ready = poll(&pfd, 1, slice_ms);
            if (ready == 0) {
                continue;
            }
            if (ready < 0) {
                if (errno == EINTR) {
                    if (g_should_exit) {
                        return 0;
                    }
                    continue;
                }
                return -1;
            }
            if ((pfd.revents & (POLLERR | POLLNVAL)) != 0) {
                return -1;
            }
        }
        char byte = 0;
        ssize_t count = read(fd, &byte, 1);
        if (count == 0) {
            return 0;
        }
        if (count < 0) {
            if (errno == EINTR) {
                if (g_should_exit) {
                    return 0;
                }
                continue;
            }
            return -1;
        }
        if (byte == '\n') {
            buffer[used] = '\0';
            return 1;
        }
        if (byte != '\r') {
            buffer[used++] = byte;
        }
    }
    return -1;
}

static int read_line(int fd, char *buffer, size_t capacity) {
    return read_line_timeout(fd, buffer, capacity, -1);
}

static int run_pmset(const char *flag, const char *mode) {
    char arg0[] = "/usr/bin/pmset";
    char arg2[] = "powermode";
    char flag_buf[4];
    char mode_buf[4];
    char *argv[5];
    posix_spawn_file_actions_t actions;
    pid_t pid = 0;
    int status = 0;
    int devnull = -1;
    int rc;

    if (snprintf(flag_buf, sizeof(flag_buf), "%s", flag) < 0) {
        return 0;
    }
    if (snprintf(mode_buf, sizeof(mode_buf), "%s", mode) < 0) {
        return 0;
    }
    argv[0] = arg0;
    argv[1] = flag_buf;
    argv[2] = arg2;
    argv[3] = mode_buf;
    argv[4] = NULL;

    if (posix_spawn_file_actions_init(&actions) != 0) {
        return 0;
    }
    devnull = open("/dev/null", O_RDWR);
    if (devnull < 0) {
        posix_spawn_file_actions_destroy(&actions);
        return 0;
    }
    if (posix_spawn_file_actions_adddup2(&actions, devnull, STDIN_FILENO) != 0
        || posix_spawn_file_actions_adddup2(&actions, devnull, STDOUT_FILENO) != 0
        || posix_spawn_file_actions_adddup2(&actions, devnull, STDERR_FILENO) != 0
        || posix_spawn_file_actions_addclose(&actions, devnull) != 0) {
        posix_spawn_file_actions_destroy(&actions);
        close(devnull);
        return 0;
    }
    rc = posix_spawn(&pid, arg0, &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    close(devnull);
    if (rc != 0) {
        return 0;
    }
    pid_t waited;
    do {
        waited = waitpid(pid, &status, 0);
    } while (waited < 0 && errno == EINTR);
    if (waited < 0) {
        return 0;
    }
    return WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

static int apply_smc_line(const char *line, char *reply, size_t reply_size) {
    io_connect_t conn = IO_OBJECT_NULL;

    if (strcmp(line, "smc probe") == 0) {
        if (!smc_open(&conn)) {
            return 0;
        }
        int has_bclm = smc_get_key_info(conn, "BCLM", NULL);
        int has_chte = smc_get_key_info(conn, "CHTE", NULL);
        int has_ch0b = smc_get_key_info(conn, "CH0B", NULL);
        int has_ch0c = smc_get_key_info(conn, "CH0C", NULL);
        int has_chie = smc_get_key_info(conn, "CHIE", NULL);
        int has_ch0i = smc_get_key_info(conn, "CH0I", NULL);
        int has_aclc = smc_get_key_info(conn, "ACLC", NULL);
        smc_close(conn);
        snprintf(
            reply, reply_size,
            "ok bclm=%d chte=%d ch0b=%d ch0c=%d chie=%d ch0i=%d aclc=%d\n",
            has_bclm, has_chte, has_ch0b, has_ch0c, has_chie, has_ch0i, has_aclc
        );
        return 1;
    }

    if (strcmp(line, "smc charge pause") == 0) {
        if (!smc_open(&conn)) {
            return 0;
        }
        int ok = 0;
        if (smc_get_key_info(conn, "CHTE", NULL)) {
            ok = smc_write_chte(conn, 1);
        } else if (smc_get_key_info(conn, "CH0B", NULL)) {
            uint8_t inhibit = 0x02;
            ok = smc_write_key(conn, "CH0B", &inhibit, 1);
            if (ok && smc_get_key_info(conn, "CH0C", NULL)) {
                (void)smc_write_key(conn, "CH0C", &inhibit, 1);
            }
        }
        smc_close(conn);
        return ok;
    }

    if (strcmp(line, "smc charge resume") == 0) {
        if (!smc_open(&conn)) {
            return 0;
        }
        int any = 0;
        int ok = 1;
        uint8_t zero = 0x00;
        if (smc_get_key_info(conn, "CHTE", NULL)) {
            any = 1;
            ok = smc_write_chte(conn, 0) && ok;
        }
        if (smc_get_key_info(conn, "CH0B", NULL)) {
            any = 1;
            ok = smc_write_key(conn, "CH0B", &zero, 1) && ok;
        }
        if (smc_get_key_info(conn, "CH0C", NULL)) {
            any = 1;
            ok = smc_write_key(conn, "CH0C", &zero, 1) && ok;
        }
        smc_close(conn);
        return any && ok;
    }

    if (strcmp(line, "smc adapter disable") == 0) {
        if (!smc_open(&conn)) {
            return 0;
        }
        int ok = 0;
        if (smc_get_key_info(conn, "CHIE", NULL)) {
            uint8_t cut = 0x08;
            ok = smc_write_key(conn, "CHIE", &cut, 1);
        } else if (smc_get_key_info(conn, "CH0I", NULL)) {
            uint8_t cut = 0x01;
            ok = smc_write_key(conn, "CH0I", &cut, 1);
        }
        smc_close(conn);
        if (ok) {
            g_adapter_inhibited = 1;
        }
        return ok;
    }

    if (strcmp(line, "smc adapter enable") == 0) {
        if (!smc_open(&conn)) {
            return 0;
        }
        int ok = smc_restore_adapter(conn);
        smc_close(conn);
        return ok;
    }

    if (strncmp(line, "smc bclm ", 9) == 0) {
        int limit = 0;
        if (!parse_strict_uint(line + 9, 20, 100, &limit)) {
            return -1;
        }
        if (!smc_open(&conn)) {
            return 0;
        }
        uint8_t byte = (uint8_t)limit;
        int ok = smc_write_key(conn, "BCLM", &byte, 1);
        smc_close(conn);
        return ok;
    }

    if (strncmp(line, "smc led ", 8) == 0) {
        uint8_t led = 0x00;
        if (strcmp(line + 8, "auto") == 0) {
            led = 0x00;
        } else if (strcmp(line + 8, "off") == 0) {
            led = 0x01;
        } else if (strcmp(line + 8, "green") == 0) {
            led = 0x03;
        } else if (strcmp(line + 8, "amber") == 0) {
            led = 0x04;
        } else {
            return -1;
        }
        if (!smc_open(&conn)) {
            return 0;
        }
        int ok = smc_write_key(conn, "ACLC", &led, 1);
        smc_close(conn);
        return ok;
    }

    if (strcmp(line, "smc reset") == 0) {
        if (!smc_open(&conn)) {
            return 0;
        }
        uint8_t zero = 0x00;
        uint8_t full = 0x64;
        int any = 0;
        int ok = 1;
        int adapter_any = 0;
        int adapter_ok = 1;
        if (smc_get_key_info(conn, "CHIE", NULL)) {
            any = 1;
            adapter_any = 1;
            int wrote = smc_write_key(conn, "CHIE", &zero, 1);
            adapter_ok = wrote && adapter_ok;
            ok = wrote && ok;
        }
        if (smc_get_key_info(conn, "CH0I", NULL)) {
            any = 1;
            adapter_any = 1;
            int wrote = smc_write_key(conn, "CH0I", &zero, 1);
            adapter_ok = wrote && adapter_ok;
            ok = wrote && ok;
        }
        if (smc_get_key_info(conn, "CHTE", NULL)) {
            any = 1;
            ok = smc_write_chte(conn, 0) && ok;
        }
        if (smc_get_key_info(conn, "CH0B", NULL)) {
            any = 1;
            ok = smc_write_key(conn, "CH0B", &zero, 1) && ok;
        }
        if (smc_get_key_info(conn, "CH0C", NULL)) {
            any = 1;
            ok = smc_write_key(conn, "CH0C", &zero, 1) && ok;
        }
        if (smc_get_key_info(conn, "BCLM", NULL)) {
            any = 1;
            ok = smc_write_key(conn, "BCLM", &full, 1) && ok;
        }
        if (smc_get_key_info(conn, "ACLC", NULL)) {
            (void)smc_write_key(conn, "ACLC", &zero, 1);
        }
        if (adapter_any && adapter_ok) {
            g_adapter_inhibited = 0;
        }
        smc_close(conn);
        return any ? ok : 1;
    }

    return -1;
}

/* 1 已切换，0 执行失败，-1 不是允许的指令。 */
static int apply_line(const char *line, char *reply, size_t reply_size) {
    reply[0] = '\0';
    if (strcmp(line, "ping") == 0) {
        snprintf(reply, reply_size, "ok\n");
        return 1;
    }
    if (strcmp(line, "version") == 0) {
        snprintf(reply, reply_size, "ok %s\n", HELPER_PROTOCOL_VERSION);
        return 1;
    }
    if (strcmp(line, "-b 0") == 0) return run_pmset("-b", "0");
    if (strcmp(line, "-b 1") == 0) return run_pmset("-b", "1");
    if (strcmp(line, "-b 2") == 0) return run_pmset("-b", "2");
    if (strcmp(line, "-c 0") == 0) return run_pmset("-c", "0");
    if (strcmp(line, "-c 1") == 0) return run_pmset("-c", "1");
    if (strcmp(line, "-c 2") == 0) return run_pmset("-c", "2");
    if (strncmp(line, "smc ", 4) == 0) return apply_smc_line(line, reply, reply_size);
    return -1;
}

static int connect_socket(const char *path) {
    struct sockaddr_un addr;
    struct stat parent_st;
    struct stat st;
    char parent[sizeof(addr.sun_path)];
    const char *slash;
    size_t length;
    size_t dir_length;
    uid_t peer_uid = (uid_t)-1;
    gid_t peer_gid = (gid_t)-1;
    int fd;
    int nosigpipe = 1;

    if (path == NULL || path[0] != '/') {
        return -1;
    }
    length = strlen(path);
    if (length == 0 || length >= sizeof(addr.sun_path) || strchr(path, '\n') != NULL) {
        return -1;
    }
    slash = strrchr(path, '/');
    if (slash == NULL || slash == path || slash[1] == '\0') {
        return -1;
    }
    dir_length = (size_t)(slash - path);
    if (dir_length >= sizeof(parent)) {
        return -1;
    }
    memcpy(parent, path, dir_length);
    parent[dir_length] = '\0';

    if (lstat(parent, &parent_st) != 0) {
        return -1;
    }
    if (S_ISLNK(parent_st.st_mode) || !S_ISDIR(parent_st.st_mode) || (parent_st.st_mode & 0022) != 0) {
        return -1;
    }

    if (lstat(path, &st) != 0) {
        return -1;
    }
    if (S_ISLNK(st.st_mode) || !S_ISSOCK(st.st_mode)) {
        return -1;
    }

    fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        return -1;
    }
    if (fcntl(fd, F_SETFD, FD_CLOEXEC) < 0) {
        close(fd);
        return -1;
    }
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, sizeof(nosigpipe));
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    addr.sun_len = (unsigned char)sizeof(addr);
    memcpy(addr.sun_path, path, length);
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        return -1;
    }
    if (getpeereid(fd, &peer_uid, &peer_gid) != 0 || peer_uid != st.st_uid) {
        close(fd);
        return -1;
    }
    return fd;
}

static void unlink_if_socket(const char *path) {
    struct stat st;
    if (path != NULL && lstat(path, &st) == 0 && !S_ISLNK(st.st_mode) && S_ISSOCK(st.st_mode)) {
        (void)unlink(path);
    }
}

static int listen_daemon_socket(const char *path, uid_t allowed_uid) {
    struct sockaddr_un addr;
    struct stat parent_st;
    struct stat st;
    char parent[sizeof(addr.sun_path)];
    const char *slash;
    size_t length;
    size_t dir_length;
    int server_fd;
    int nosigpipe = 1;

    if (path == NULL || path[0] != '/') {
        return -1;
    }
    length = strlen(path);
    if (length == 0 || length >= sizeof(addr.sun_path) || strchr(path, '\n') != NULL) {
        return -1;
    }
    slash = strrchr(path, '/');
    if (slash == NULL || slash == path || slash[1] == '\0') {
        return -1;
    }
    dir_length = (size_t)(slash - path);
    if (dir_length >= sizeof(parent)) {
        return -1;
    }
    memcpy(parent, path, dir_length);
    parent[dir_length] = '\0';

    if (lstat(parent, &parent_st) != 0) {
        return -1;
    }
    if (S_ISLNK(parent_st.st_mode) || !S_ISDIR(parent_st.st_mode)) {
        return -1;
    }

    if (lstat(path, &st) == 0) {
        if (S_ISLNK(st.st_mode) || !S_ISSOCK(st.st_mode)) {
            return -1;
        }
        if (unlink(path) != 0) {
            return -1;
        }
    } else if (errno != ENOENT) {
        return -1;
    }

    server_fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (server_fd < 0) {
        return -1;
    }
    if (fcntl(server_fd, F_SETFD, FD_CLOEXEC) < 0) {
        close(server_fd);
        return -1;
    }
    setsockopt(server_fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, sizeof(nosigpipe));

    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    addr.sun_len = (unsigned char)sizeof(addr);
    memcpy(addr.sun_path, path, length);

    mode_t old_umask = umask(0177);
    int bound = bind(server_fd, (struct sockaddr *)&addr, sizeof(addr));
    umask(old_umask);
    if (bound != 0) {
        close(server_fd);
        return -1;
    }

    if (chmod(path, 0600) != 0) {
        close(server_fd);
        unlink_if_socket(path);
        return -1;
    }
    if (chown(path, allowed_uid, 0) != 0 && geteuid() == 0) {
        close(server_fd);
        unlink_if_socket(path);
        return -1;
    }
    if (listen(server_fd, 8) != 0) {
        close(server_fd);
        unlink_if_socket(path);
        return -1;
    }
    return server_fd;
}

static void serve_daemon_client(int client_fd) {
    char line[128];
    char reply[160];
    int nosigpipe = 1;

    (void)fcntl(client_fd, F_SETFD, FD_CLOEXEC);
    setsockopt(client_fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, sizeof(nosigpipe));

    while (!g_should_exit) {
        int got = read_line_timeout(client_fd, line, sizeof(line), DAEMON_CLIENT_READ_TIMEOUT_MS);
        int applied;
        if (got <= 0) {
            break;
        }
        if (strcmp(line, "quit") == 0) {
            break;
        }
        applied = apply_line(line, reply, sizeof(reply));
        if (applied == 1) {
            const char *out = reply[0] != '\0' ? reply : "ok\n";
            if (write_all(client_fd, out) != 0) {
                break;
            }
        } else {
            if (write_all(client_fd, "no\n") != 0) {
                break;
            }
        }
    }
}

static int run_daemon_mode(const char *socket_path, const char *uid_arg) {
    uid_t allowed_uid = 0;
    int server_fd;

    if (!parse_strict_uid(uid_arg, &allowed_uid)) {
        return 2;
    }
    server_fd = listen_daemon_socket(socket_path, allowed_uid);
    if (server_fd < 0) {
        return 1;
    }

    while (!g_should_exit) {
        struct pollfd pfd;
        pfd.fd = server_fd;
        pfd.events = POLLIN;
        pfd.revents = 0;
        int ready = poll(&pfd, 1, 500);
        if (ready == 0) {
            continue;
        }
        if (ready < 0) {
            if (errno == EINTR) {
                continue;
            }
            break;
        }
        if ((pfd.revents & (POLLERR | POLLNVAL)) != 0) {
            break;
        }
        int client_fd = accept(server_fd, NULL, NULL);
        if (client_fd < 0) {
            if (errno == EINTR || errno == EAGAIN || errno == ECONNABORTED) {
                continue;
            }
            break;
        }
        uid_t peer_uid = (uid_t)-1;
        gid_t peer_gid = (gid_t)-1;
        if (getpeereid(client_fd, &peer_uid, &peer_gid) != 0
            || (peer_uid != allowed_uid && peer_uid != 0)) {
            close(client_fd);
            continue;
        }
        serve_daemon_client(client_fd);
        close(client_fd);
    }

    restore_adapter_failsafe();
    close(server_fd);
    unlink_if_socket(socket_path);
    return 0;
}

int main(int argc, char **argv) {
    int fd;
    char line[128];
    char reply[160];
    struct sigaction sa;

    signal(SIGPIPE, SIG_IGN);
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = handle_stop_signal;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);

    if (argc == 5 && strcmp(argv[1], "--daemon") == 0 && strcmp(argv[3], "--uid") == 0) {
        return run_daemon_mode(argv[2], argv[4]);
    }
    if (argc != 2) {
        return 2;
    }
    fd = connect_socket(argv[1]);
    if (fd < 0) {
        return 1;
    }
    for (;;) {
        int got = read_line(fd, line, sizeof(line));
        int applied;
        if (got <= 0) {
            break;
        }
        if (strcmp(line, "quit") == 0) {
            break;
        }
        applied = apply_line(line, reply, sizeof(reply));
        if (applied == 1) {
            const char *out = reply[0] != '\0' ? reply : "ok\n";
            if (write_all(fd, out) != 0) {
                break;
            }
        } else {
            if (write_all(fd, "no\n") != 0) {
                break;
            }
        }
    }
    restore_adapter_failsafe();
    close(fd);
    return 0;
}

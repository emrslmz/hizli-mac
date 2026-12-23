// HizliMac helper. Runs as root (LaunchDaemon) and understands only a few fixed words:
//   fan-modu   : "oto" = Apple controls the fans, "tam" = full speed
//   ekran-modu : "oto" = automatic graphics switching, "entegre" = integrated only
// It never takes numbers, paths or commands from the user. Full speed is always the
// maximum the hardware itself reports.
#include "smc.h"
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define DIR "/Library/Application Support/HizliMac/"
#define FAN_FILE DIR "fan-modu"
#define GPU_FILE DIR "ekran-modu"
static volatile sig_atomic_t stop;
static void on_signal(int s) { (void)s; stop = 1; }

static bool is_word(const char *s, const char *word) {
    size_t n = strcspn(s, "\r\n");
    return n == strlen(word) && !memcmp(s, word, n);
}
static bool parse_full(const char *s) { return is_word(s, "tam"); }
/// pmset gpuswitch value: 0 integrated, 2 automatic, -1 leave alone.
static int parse_gpu(const char *s) { return is_word(s, "entegre") ? 0 : is_word(s, "oto") ? 2 : -1; }

/// Reads the first 15 bytes of a settings file, or an empty string. Optionally returns its change time.
static void read_word(const char *path, char b[16], struct timespec *changed) {
    memset(b, 0, 16);
    int f = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (f < 0) return;
    struct stat st;
    if (read(f, b, 15) < 0) b[0] = 0;
    if (changed && fstat(f, &st) == 0) *changed = st.st_mtimespec;
    close(f);
}

static void set_gpu(int v) {
    char *argv[] = {"pmset", "-a", "gpuswitch", v ? "2" : "0", NULL}, *env[] = {NULL};
    pid_t p;
    if (posix_spawn(&p, "/usr/bin/pmset", NULL, NULL, argv, env) == 0) waitpid(p, NULL, 0);
}

static void set_fans(int fans, bool full) {
    for (int i = 0; i < fans; i++) {
        char mode[5], max[5], target[5];
        double hi;
        snprintf(mode, 5, "F%dMd", i);
        snprintf(max, 5, "F%dMx", i);
        snprintf(target, 5, "F%dTg", i);
        // If anything goes wrong, hand the fan back to Apple
        if (!full || !smc_read(max, &hi) || hi <= 0 || !smc_write(mode, 1) || !smc_write(target, hi)) smc_write(mode, 0);
    }
}

static int test(void) {
    int bad = 0;
#define T(n, c) do { int ok = (c); printf("%s %s\n", ok ? "OK  " : "FAIL", n); bad += !ok; } while (0)
    T("fan words", parse_full("tam\n") && !parse_full("oto\n"));
    T("bad fan input means automatic", !parse_full("") && !parse_full("tamx") && !parse_full("9999"));
    T("graphics words", parse_gpu("entegre\n") == 0 && parse_gpu("oto\n") == 2);
    T("bad graphics input is ignored", parse_gpu("") == -1 && parse_gpu("1; rm") == -1);
    double n = 0, hi = 0;
    if (!smc_read("FNum", &n) || n < 1) { puts("SKIP no fans on this Mac"); return bad != 0; }
    T("fan count", n <= 4);
    T("maximum speed is plausible", smc_read("F0Mx", &hi) && hi > 1000 && hi < 10000);
    return bad != 0;
}

int main(int argc, char **argv) {
    if (argc > 1 && !strcmp(argv[1], "--test")) return test();
    if (geteuid() != 0) { fputs("must run as root\n", stderr); return 1; }
    double n = 0;
    smc_read("FNum", &n);
    int fans = n > 4 ? 4 : (int)n;
    signal(SIGTERM, on_signal);
    signal(SIGINT, on_signal);
    signal(SIGHUP, on_signal);

    char w[16];
    struct timespec seen = {0}, now;
    read_word(GPU_FILE, w, &seen);  // only act on choices made from now on
    bool full = true;               // so the first pass in "oto" hands control to Apple
    while (!stop) {
        now = seen;
        read_word(GPU_FILE, w, &now);
        if (now.tv_sec != seen.tv_sec || now.tv_nsec != seen.tv_nsec) {
            seen = now;
            int g = parse_gpu(w);
            if (g >= 0) set_gpu(g);
        }
        read_word(FAN_FILE, w, NULL);
        bool want = parse_full(w);
        if (want || full) set_fans(fans, want);  // full: rewritten every pass so it survives sleep
        full = want;
        sleep(3);                                // a signal wakes it immediately
    }
    if (full) set_fans(fans, false);
    return 0;
}

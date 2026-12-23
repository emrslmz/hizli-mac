#include "smc.h"
#include <IOKit/IOKitLib.h>
#include <math.h>
#include <string.h>

typedef struct { uint32_t size, type; uint8_t attr; } Info;
typedef struct {
    uint32_t key;
    struct { uint8_t major, minor, build, reserved; uint16_t release; } vers;
    struct { uint16_t version, length; uint32_t cpu, gpu, mem; } limit;
    Info info;
    uint8_t result, status, data8;
    uint32_t data32;
    uint8_t bytes[32];
} Msg;
_Static_assert(sizeof(Msg) == 80, "SMC struct must be 80 bytes");

enum { SELECTOR = 2, READ = 5, WRITE = 6, KEY_AT = 8, INFO = 9 };
#define CC(a, b, c, d) ((uint32_t)(a) << 24 | (uint32_t)(b) << 16 | (uint32_t)(c) << 8 | (uint32_t)(d))
static io_connect_t conn;

bool smc_open(void) {
    if (conn) return true;
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!s) return false;
    kern_return_t r = IOServiceOpen(s, mach_task_self(), 0, &conn);
    IOObjectRelease(s);
    return r == KERN_SUCCESS;
}

static bool call(Msg *in, Msg *out) {
    size_t n = sizeof *out;
    memset(out, 0, n);
    return smc_open() && IOConnectCallStructMethod(conn, SELECTOR, in, sizeof *in, out, &n) == KERN_SUCCESS && out->result == 0;
}

static bool info(const char *k, Msg *in) {
    Msg out;
    if (strlen(k) != 4) return false;
    memset(in, 0, sizeof *in);
    in->key = CC(k[0], k[1], k[2], k[3]);
    in->data8 = INFO;
    if (!call(in, &out) || out.info.size > 32) return false;
    in->info = out.info;
    return true;
}

bool smc_read(const char *key, double *v) {
    Msg in, out;
    if (!info(key, &in)) return false;
    in.data8 = READ;
    if (!call(&in, &out)) return false;
    const uint8_t *b = out.bytes;
    switch (in.info.type) {
        case CC('f', 'l', 't', ' '): { float f; memcpy(&f, b, 4); *v = f; break; }
        case CC('s', 'p', '7', '8'): *v = (int16_t)(b[0] << 8 | b[1]) / 256.0; break;
        case CC('f', 'p', 'e', '2'): *v = (b[0] << 8 | b[1]) / 4.0; break;
        case CC('u', 'i', '8', ' '): *v = b[0]; break;
        case CC('u', 'i', '1', '6'): *v = b[0] << 8 | b[1]; break;
        case CC('u', 'i', '3', '2'): *v = (double)CC(b[0], b[1], b[2], b[3]); break;
        default: return false;
    }
    return isfinite(*v);
}

bool smc_write(const char *key, double v) {
    Msg in, out;
    if (!isfinite(v) || v < 0 || !info(key, &in)) return false;
    in.data8 = WRITE;
    switch (in.info.type) {
        case CC('f', 'l', 't', ' '): { float f = (float)v; memcpy(in.bytes, &f, 4); break; }
        case CC('f', 'p', 'e', '2'): { uint16_t x = (uint16_t)(v * 4); in.bytes[0] = x >> 8; in.bytes[1] = x & 255; break; }
        case CC('u', 'i', '8', ' '): in.bytes[0] = (uint8_t)v; break;
        default: return false;
    }
    return call(&in, &out);
}

static double hottest(const char *const *keys, int n) {
    double best = 0, v;
    for (int i = 0; i < n; i++)
        if (smc_read(keys[i], &v) && v > 0 && v < 125 && v > best) best = v;
    return best;
}

#if defined(__arm64__)
// Sensor names differ between M-series chips, so list the SMC's keys once and keep the
// CPU ones: Tp.. (performance cores) and Te.. (efficiency cores).
double smc_cpu_temp(void) {
    static char names[96][5];
    static const char *keys[96];
    static int count = -1;
    if (count < 0) {
        double total = 0;
        count = 0;
        smc_read("#KEY", &total);
        for (uint32_t i = 0; i < total && i < 10000 && count < 96; i++) {
            Msg in = {0}, out;
            in.data8 = KEY_AT;
            in.data32 = i;
            if (!call(&in, &out)) continue;
            uint32_t k = out.key;
            char second = (char)(k >> 16);
            if ((k >> 24) != 'T' || (second != 'p' && second != 'e')) continue;
            for (int j = 0; j < 4; j++) names[count][j] = (char)(k >> (24 - 8 * j));
            keys[count] = names[count];
            count++;
        }
    }
    return hottest(keys, count);
}
#else
double smc_cpu_temp(void) {
    static const char *cores[] = {"TC1C", "TC2C", "TC3C", "TC4C", "TC5C", "TC6C", "TC7C", "TC8C"};
    static const char *package[] = {"TCXC", "TC0F", "TC0E", "TC0D", "TC0P"};
    double t = hottest(cores, 8);
    return t > 0 ? t : hottest(package, 5);
}
#endif

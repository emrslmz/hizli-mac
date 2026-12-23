// Access to AppleSMC (temperatures and fans). Reading is open to everyone, writing needs root.
#pragma once
#include <stdbool.h>
bool smc_open(void);
/// Numeric value of a key; false if the key is missing or unreadable.
bool smc_read(const char *key, double *out);
/// Writes the value in the key's own type (ui8, flt, fpe2).
bool smc_write(const char *key, double value);
/// Hottest CPU core in C, or 0 if it can't be read.
double smc_cpu_temp(void);

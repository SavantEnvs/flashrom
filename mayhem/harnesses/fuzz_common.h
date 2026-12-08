/* Shared setup for the flashrom libFuzzer harnesses (savantenvs mayhem layer). */
#ifndef FUZZ_COMMON_H
#define FUZZ_COMMON_H
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "libflashrom.h"

/* Logging is a process-global setting; it is set once to a silent sink and never changed. */
static int fuzz_quiet_log(enum flashrom_log_level level, const char *fmt, va_list ap)
{
	(void)level; (void)fmt; (void)ap;
	return 0;
}

static int fuzz_stderr_log(enum flashrom_log_level level, const char *fmt, va_list ap)
{
	(void)level;
	return vfprintf(stderr, fmt, ap);
}

static void fuzz_init_flashrom(void)
{
	static int done;
	if (done)
		return;
	done = 1;
	flashrom_init(0);
	flashrom_set_log_callback(getenv("FUZZ_VERBOSE") ? fuzz_stderr_log : fuzz_quiet_log);
}
#endif

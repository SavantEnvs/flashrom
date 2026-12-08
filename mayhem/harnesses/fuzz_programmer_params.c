/*
 * Programmer parameter strings (the text after `-p dummy:` on the CLI) through the public API:
 *   flashrom_programmer_init("dummy", params) -> extract_programmer_param_str parsing and
 *   dummyflasher init (bus, emulate, size, spi_status, hwwp, freq, chunk sizes, blacklists ...),
 *   then a probe over all chips and the write-protect queries (writeprotect.c, spi25_statusreg.c).
 * The input is NUL-terminated. Any `image=` parameter is rejected (-1): it names a file the
 * dummy programmer reads at init and WRITES at shutdown, which would make one input's result
 * depend on files outside the scratch dir (and write arbitrary paths).
 */
#include "fuzz_common.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	fuzz_init_flashrom();
	if (size > 4096)
		return -1;
	char *params = malloc(size + 1);
	if (!params)
		return 0;
	memcpy(params, data, size);
	params[size] = '\0';
	if (strstr(params, "image")) {
		free(params);
		return -1;
	}

	struct flashrom_programmer *prog = NULL;
	if (flashrom_programmer_init(&prog, "dummy", params) == 0) {
		struct flashrom_flashctx *flash = NULL;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
		int pr = flashrom_flash_probe(&flash, prog, NULL);
#pragma clang diagnostic pop
		if (pr == 0 && flash) {
			struct flashrom_wp_cfg *cfg = NULL;
			if (flashrom_wp_cfg_new(&cfg) == FLASHROM_WP_OK) {
				flashrom_wp_read_cfg(cfg, flash);
				flashrom_wp_cfg_release(cfg);
			}
			struct flashrom_wp_ranges *ranges = NULL;
			if (flashrom_wp_get_available_ranges(&ranges, flash) == FLASHROM_WP_OK) {
				size_t n = flashrom_wp_ranges_get_count(ranges);
				for (size_t i = 0; i < n; i++) {
					size_t s, l;
					flashrom_wp_ranges_get_range(&s, &l, ranges, i);
				}
				flashrom_wp_ranges_release(ranges);
			}
			flashrom_flash_release(flash);
		}
		flashrom_programmer_shutdown(prog);
	}
	free(params);
	return 0;
}

/*
 * Flash contents read back from a chip: the input becomes the contents of a 64 KiB emulated
 * SPI chip (dummy programmer, emulate=VARIABLE_SIZE, image=<tmpfile>), then the public API
 * reads the Intel Firmware Descriptor and an FMAP from that chip:
 *   flashrom_layout_read_from_ifd(flash, dump=input)  -> read_flash + layout_from_ich_descriptors
 *       (ich_descriptors.c read_ich_descriptors_from_dump, chipset guessing) on the chip AND on
 *       the dump buffer, then the region compare;
 *   flashrom_layout_read_fmap_from_rom(flash, 0, size) -> fmap_read_from_rom (bsearch/lsearch
 *       over SPI reads).
 * Inputs shorter than the chip are padded with 0xff (erased flash); longer ones are cut to the
 * chip size. The image file lives in TMPDIR and is rewritten every input, and the programmer is
 * initialised and shut down per input, so no state carries over.
 */
#include "fuzz_common.h"
#include <fcntl.h>

#define CHIP_SIZE (64 * 1024)

static char image_path[4096];
static char params[4200];

static void setup_image_path(void)
{
	if (image_path[0])
		return;
	const char *tmp = getenv("TMPDIR");
	if (!tmp || !*tmp)
		tmp = "/tmp";
	snprintf(image_path, sizeof(image_path), "%s/flashrom_fuzz_XXXXXX", tmp);
	int fd = mkstemp(image_path);
	if (fd < 0) {
		perror("mkstemp");
		abort();
	}
	close(fd);
	snprintf(params, sizeof(params), "bus=prog,emulate=VARIABLE_SIZE,size=%d,image=%s",
		 CHIP_SIZE, image_path);
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	static uint8_t chip[CHIP_SIZE];
	fuzz_init_flashrom();
	setup_image_path();

	memset(chip, 0xff, sizeof(chip));
	memcpy(chip, data, size < CHIP_SIZE ? size : CHIP_SIZE);
	FILE *f = fopen(image_path, "wb");
	if (!f || fwrite(chip, 1, sizeof(chip), f) != sizeof(chip)) {
		perror("write image");
		abort();
	}
	fclose(f);

	struct flashrom_programmer *prog = NULL;
	if (flashrom_programmer_init(&prog, "dummy", params))
		abort(); /* fixed, valid parameters: a failure here is a harness bug */
	struct flashrom_flashctx *flash = NULL;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	int pr = flashrom_flash_probe(&flash, prog, "Opaque flash chip");
#pragma clang diagnostic pop
	if (pr == 0 && flash) {
		struct flashrom_layout *layout = NULL;
		if (flashrom_layout_read_from_ifd(&layout, flash, data, size) == 0)
			flashrom_layout_release(layout);
		layout = NULL;
		if (flashrom_layout_read_fmap_from_rom(&layout, flash, 0, CHIP_SIZE) == 0)
			flashrom_layout_release(layout);
		flashrom_flash_release(flash);
	} else {
		abort(); /* the emulated chip must always probe */
	}
	flashrom_programmer_shutdown(prog);
	return 0;
}

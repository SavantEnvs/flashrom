/*
 * SFDP (Serial Flash Discoverable Parameters) tables as a flash chip returns them.
 *
 * SFDP data comes from the chip over the SPI bus, so it is untrusted device input. flashrom
 * receives device replies through a programmer's spi_master.command() callback; this harness
 * registers an SPI master whose command() plays the chip, the same way upstream's own
 * tests/sfdp.c emulates one (emu_read_sfdp): the fuzz input is the chip's SFDP address space
 * (bytes past its end read as 0xff, like unused SFDP space), every other opcode reads 0xff.
 * The master is registered next to a real programmer (dummy, bus=prog: it registers no SPI
 * master of its own), because probing reports through the active programmer's entry.
 * Then the public API probes for the generic SFDP chip:
 *   flashrom_flash_probe(.., "SFDP-capable chip") -> probe_flash -> probe_spi_sfdp (sfdp.c:
 *   SFDP header, parameter headers, JEDEC basic flash parameter table -> erasers, 4BA modes).
 * flashrom_programmer_shutdown() clears the registered masters after every input, and the
 * probed context is released, so no state carries over.
 */
#include "fuzz_common.h"
#include "flash.h"
#include "programmer.h"
#include "spi.h"

struct sfdp_input {
	const uint8_t *data;
	size_t len;
};

static int fuzz_spi_command(const struct flashctx *flash, unsigned int writecnt, unsigned int readcnt,
			    const unsigned char *writearr, unsigned char *readarr)
{
	const struct sfdp_input *in = flash->mst->spi.data;
	memset(readarr, 0xff, readcnt);
	if (writecnt >= 4 && writearr[0] == JEDEC_SFDP && readcnt >= 1) {
		const uint32_t addr = (writearr[1] << 16) | (writearr[2] << 8) | writearr[3];
		/* The dummy byte after the address is read back as the first byte. */
		for (unsigned int i = 0; i < readcnt - 1; i++)
			if (addr + i < in->len)
				readarr[i + 1] = in->data[addr + i];
	}
	return 0;
}

static const struct spi_master fuzz_spi_master = {
	.max_data_read = MAX_DATA_UNSPECIFIED,
	.max_data_write = MAX_DATA_UNSPECIFIED,
	.command = fuzz_spi_command,
	.read = default_spi_read,
	.write_256 = default_spi_write_256,
};

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	fuzz_init_flashrom();
	struct sfdp_input in = { .data = data, .len = size };
	struct flashrom_programmer *prog = NULL;
	if (flashrom_programmer_init(&prog, "dummy", "bus=prog"))
		abort(); /* fixed, valid parameters: a failure here is a harness bug */
	if (register_spi_master(&fuzz_spi_master, &in))
		abort(); /* fixed, complete master definition: a failure here is a harness bug */
	struct flashrom_flashctx *flash = NULL;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	if (flashrom_flash_probe(&flash, prog, "SFDP-capable chip") == 0)
		flashrom_flash_release(flash);
#pragma clang diagnostic pop
	flashrom_programmer_shutdown(prog);
	return 0;
}

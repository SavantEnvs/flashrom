/*
 * FMAP parser through the public libflashrom API:
 *   flashrom_layout_read_fmap_from_buffer() -> fmap_read_from_buffer() (fmap_lsearch,
 *   is_valid_fmap) -> flashrom_layout_parse_fmap() -> flashrom_layout_add_region().
 * The input is a flash image (any bytes) searched for an FMAP. flashctx may be NULL
 * (flashrom_layout_parse_fmap only uses it for the layout of a chip, which we don't pass).
 */
#include "fuzz_common.h"

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	fuzz_init_flashrom();
	struct flashrom_layout *layout = NULL;
	if (flashrom_layout_read_fmap_from_buffer(&layout, NULL, data, size) == 0)
		flashrom_layout_release(layout);
	return 0;
}

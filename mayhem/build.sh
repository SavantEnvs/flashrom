#!/usr/bin/env bash
# mayhem/build.sh — build flashrom's fuzz harnesses (sanitized) and its unit tests + CLI (normal flags).
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
: "${STANDALONE_FUZZ_MAIN:=/opt/mayhem/StandaloneFuzzTargetMain.c}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"
M="$SRC/mayhem"
COMMON_OPTS=(-Ddefault_library=static -Dman-pages=disabled -Ddocumentation=disabled
             -Dbash_completion=disabled -Dich_descriptors_tool=enabled -Duse_git_version=disabled
             -Dgenerate_authors_list=disabled -Dwrap_mode=nodownload)

# 1) Sanitized + SanCov-instrumented flashrom (libflashrom.a, CLI, ich_descriptors_tool).
# One UBSan check is relaxed for the library: shift-base (signed left-shift overflow). flashrom's
# BIT(x) is (1<<(x)), and sfdp.c tests BIT(31) on every SFDP basic parameter table, which would
# halt every fuzz_sfdp input before the table parser. ASan and every other UBSan check still halt.
FUZZ_CFLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link"
[ -z "$SANITIZER_FLAGS" ] || FUZZ_CFLAGS="$FUZZ_CFLAGS -fno-sanitize=shift-base"
# The LSan-off hook is linked into every binary, including the file-input CLI/tool meson links.
mkdir -p "$M/build-hook"
$CXX $SANITIZER_FLAGS $DEBUG_FLAGS -c "$M/lsan_off.cc" -o "$M/build-hook/lsan_off.o"
if [ ! -f "$M/build-fuzz/build.ninja" ]; then
  meson setup "$M/build-fuzz" "${COMMON_OPTS[@]}" -Dprogrammer=dummy -Drpmc=disabled \
    -Dtests=disabled -Dbuildtype=plain \
    -Dc_args="$FUZZ_CFLAGS" -Dc_link_args="$SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link $M/build-hook/lsan_off.o"
fi
meson compile -C "$M/build-fuzz" -j "$MAYHEM_JOBS"

# 2) Harnesses: libFuzzer binary + standalone reproducer each.
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$M/build-fuzz/standalone_main.o"
for h in fuzz_fmap_buffer fuzz_flash_image fuzz_programmer_params fuzz_sfdp; do
  $CC $SANITIZER_FLAGS $DEBUG_FLAGS -I"$SRC/include" -c "$M/harnesses/$h.c" -o "$M/build-fuzz/$h.o"
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE "$M/build-fuzz/$h.o" "$M/build-hook/lsan_off.o" \
    "$M/build-fuzz/libflashrom.a" -o "/mayhem/$h"
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS "$M/build-fuzz/standalone_main.o" "$M/build-fuzz/$h.o" \
    "$M/build-hook/lsan_off.o" "$M/build-fuzz/libflashrom.a" -o "/mayhem/$h-standalone"
done
# File-input targets: the sanitized, SanCov-instrumented ich_descriptors_tool and flashrom CLI
# (both exit() on bad input, so they are fuzzed as whole programs, not in-process).
cp "$M/build-fuzz/util/ich_descriptors_tool/ich_descriptors_tool" /mayhem/ich_descriptors_tool
cp "$M/build-fuzz/flashrom" /mayhem/flashrom-fuzz

# 3) Upstream unit tests (cmocka) + a normal CLI/tool for the KAT probes, project's normal flags.
#    -Dprogrammer=all: every programmer this platform supports (upstream CI's `auto` set, whose
#    libpci/libusb/libftdi/libjaylink/libcrypto come from apt in mayhem/Dockerfile) plus `fault`,
#    which `auto` leaves out. Each programmer's unit tests are skip() stubs unless it is built; they
#    only call --wrap mocks, so no hardware is needed.
if [ ! -f "$M/build-test/build.ninja" ]; then
  env -u CFLAGS -u LDFLAGS meson setup "$M/build-test" "${COMMON_OPTS[@]}" -Dprogrammer=all \
    -Drpmc=enabled -Dtests=enabled \
    -Dc_args="$COVERAGE_FLAGS" -Dc_link_args="$COVERAGE_FLAGS"
fi
meson compile -C "$M/build-test" -j "$MAYHEM_JOBS"

#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

B="$SRC/mayhem/build-test"
D="$SRC/mayhem/test-data"
passed=0; failed=0; skipped=0
ok()   { echo "PASS: $1"; passed=$((passed+1)); }
bad()  { echo "FAIL: $1"; failed=$((failed+1)); }

# 1) Upstream cmocka suites (built by build.sh). Count cmocka's own per-suite summaries, so a
#    runner that never ran prints nothing and counts as a failure.
for t in flashrom_unit_tests flashrom_client_tests; do
  if [ ! -x "$B/tests/$t" ]; then bad "$t missing"; continue; fi
  out=$("$B/tests/$t" 2>&1); rc=$?
  p=$(printf '%s\n' "$out" | sed -n 's/^\[  PASSED  \] \([0-9]*\) test(s)\./\1/p' | awk '{s+=$1} END {print s+0}')
  f=$(printf '%s\n' "$out" | sed -n 's/^\[  FAILED  \] \([0-9]*\) test(s).*/\1/p' | awk '{s+=$1} END {print s+0}')
  s=$(printf '%s\n' "$out" | sed -n 's/^\[  SKIPPED \] \([0-9]*\) test(s).*/\1/p' | awk '{s+=$1} END {print s+0}')
  echo "$t: rc=$rc passed=$p failed=$f skipped=$s"
  passed=$((passed+p)); failed=$((failed+f)); skipped=$((skipped+s))
  if [ "$p" -eq 0 ] || [ "$rc" -ne 0 ]; then bad "$t (rc=$rc, $p passed)"; fi
done

# 2) Known-answer probes through the built tools.
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
out=$("$B/util/ich_descriptors_tool/ich_descriptors_tool" -f "$D/ifd_fmap_64k.bin" 2>&1)
grep -qx 'FLMAP0   0x04040003' <<<"$out" && ok "ifd FLMAP0" || bad "ifd FLMAP0"
grep -q "Assuming chipset '5 series Ibex Peak'" <<<"$out" && ok "ifd chipset guess" || bad "ifd chipset guess"
grep -qx 'FLREG1   0x000f0008' <<<"$out" && ok "ifd FLREG1" || bad "ifd FLREG1"

cp "$D/ifd_fmap_64k.bin" "$tmp/chip.bin"
P="dummy:bus=prog,emulate=VARIABLE_SIZE,size=65536,image=$tmp/chip.bin"
"$B/flashrom" -p "$P" -c "Opaque flash chip" --fmap -i RW_A -r "$tmp/fmap_read.bin" >"$tmp/log1" 2>&1
if cmp -s <(dd if="$tmp/fmap_read.bin" bs=4096 skip=2 count=6 2>/dev/null) \
          <(dd if="$D/ifd_fmap_64k.bin" bs=4096 skip=2 count=6 2>/dev/null) \
   && [ "$(stat -c %s "$tmp/fmap_read.bin")" -eq 65536 ]; then ok "fmap region RW_A read"; else bad "fmap region RW_A read"; cat "$tmp/log1"; fi

printf '0000:0fff desc\n2000:7fff data\n8000:ffff bios\n' > "$tmp/layout.txt"
"$B/flashrom" -p "$P" -c "Opaque flash chip" -l "$tmp/layout.txt" -i data -r "$tmp/layout_read.bin" >"$tmp/log2" 2>&1
if cmp -s <(dd if="$tmp/layout_read.bin" bs=4096 skip=2 count=6 2>/dev/null) \
          <(dd if="$D/ifd_fmap_64k.bin" bs=4096 skip=2 count=6 2>/dev/null); then ok "layout region read"; else bad "layout region read"; cat "$tmp/log2"; fi

"$B/flashrom" -p "$P" -c "Opaque flash chip" --ifd -i bios -r "$tmp/ifd_read.bin" >"$tmp/log3" 2>&1
if cmp -s <(dd if="$tmp/ifd_read.bin" bs=4096 skip=8 count=8 2>/dev/null) \
          <(dd if="$D/ifd_fmap_64k.bin" bs=4096 skip=8 count=8 2>/dev/null) \
   && grep -q 'bios' "$tmp/log3"; then ok "ifd region bios read"; else bad "ifd region bios read"; cat "$tmp/log3"; fi

emit_ctrf "cmocka+kat" "$passed" "$failed" "$skipped"

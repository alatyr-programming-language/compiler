# scripts/shared_build.sh — sourced, never run: the one answer to "is this the build job's checked
# Stage1?" (#2073). gate.yml's `build` job runs `full.sh --shared-build DIR` once and writes DIR as
# `alatyr`, `alatyr.sha256`, `object` (the commit it built) and `self-test.rc`; a part run with
# ALATYR_FULL_SHARED_BUILD=DIR takes that Stage1 after the checks below. `scripts/full.sh` sources this
# file for every part, and `scripts/sweeps.sh` for the compiler it hands to the sweeps, progen and the
# container matrix (#2117), so the check lives in one place. Its self-test is full.sh's
# `_full_shared_build_self_test`.

## full_sha256 FILE -> stdout: the file's sha256, hex only
full_sha256() { { sha256sum "$1" 2>/dev/null || shasum -a 256 "$1" 2>/dev/null; } | awk 'NR == 1 { print $1 }'; }

## full_shared_build_bad DIR OBJECT -> stdout: why DIR is not a usable shared build of OBJECT; nothing
## when it is one (the self-test passed there, and the binary is the one the build job recorded)
full_shared_build_bad() {
  local d="$1" obj="$2" want got
  [ -d "$d" ] || { echo "no shared build directory '$d'"; return 0; }
  got="$(cat "$d/object" 2>/dev/null)"
  [ -n "$obj" ] && [ "$got" = "$obj" ] || { echo "the shared build is of object '$got', this part gates '$obj'"; return 0; }
  got="$(cat "$d/self-test.rc" 2>/dev/null)"
  [ "$got" = 0 ] || { echo "the build job's full gate self-test did not pass (self-test.rc='$got')"; return 0; }
  [ -s "$d/alatyr" ] || { echo "the shared build holds no Stage1 binary ($d/alatyr)"; return 0; }
  want="$(awk 'NR == 1 { print $1 }' "$d/alatyr.sha256" 2>/dev/null)"; got="$(full_sha256 "$d/alatyr")"
  [ -n "$want" ] && [ "$want" = "$got" ] || echo "the shared Stage1 hashes to '$got', the build job recorded '$want'"
  return 0
}

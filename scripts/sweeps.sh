#!/usr/bin/env bash
# scripts/sweeps.sh — run the a64/rv64/wasm sweeps CONDITIONALLY, and say exactly what it decided.
#
# The three sweeps (qemu-run of the corpus on aarch64/riscv64 + wasmtime) used to be the slow part of
# the gate (measured 4 m 10 s). Each is ~640 INDEPENDENT emit+assemble+link+emulate chains, so each
# sweep now runs its corpus on `$(nproc)` workers (`ALATYR_JOBS=<n>`; 1 = strict corpus order, for
# reproducing a confusing failure in sequence). The parallelism is INSIDE each sweep, where the
# independent work is; the three still run one after another so the per-backend
# `match/trap/reject` reports stay in a fixed order and one backend's failure output cannot be
# interleaved with another's. See `sweep_run_corpus` and `sweep_selftest` in scripts/sweep_common.sh —
# the latter is the gate of the gate for the parallel driver and runs before every sweep.
#
# They only need to run when a change can affect NON-x86 output. A change confined to the
# x86 code-emit files below provably cannot change what aarch64.al/riscv64.al/wat.al produce, so the
# sweeps are SKIPPED (correctly, not just for speed). Any other sweep-relevant change — front-end
# (parser/sema/ast/comptime/lexrt/lower_layout), the non-x86 backends, the runtime, the driver, `lib/`,
# the manifest, or the e2e table that IS the sweep corpus — runs them.
#
# ## Why the skip decision is now spelled out
#
# This script used to compare against `HEAD` by default. `git diff HEAD` sees only UNCOMMITTED work, so
# the moment a lane committed its change — or an integrator cherry-picked one onto `main` — the very
# change the gate exists to police became invisible and the script printed
#     sweeps: SKIPPED (no src/*.al change → no codegen change).
# on a tree whose backend files had just changed. A false FAIL is annoying; a false SKIP is a hole in
# the authoritative gate, because `full.sh` then reports GREEN having exercised no backend at all.
# (The old `^src/.*\.al$` filter also never matched `lib/`, though its own header promised it would.)
#
# The rules now are:
#   • the base is RESOLVED EXPLICITLY and PRINTED, so a reader can judge whether the answer means anything;
#   • an implicit base is `git merge-base HEAD <integration ref>` (default `main`) — that sees a lane's
#     COMMITTED work, which is the case that broke;
#   • if no meaningful base exists (HEAD is contained in the integration ref — e.g. an integrator on
#     `main`, where committed work is indistinguishable from the branch itself), the sweeps RUN. Fail
#     safe: never skip on an answer we cannot trust. Pass an explicit base ref to opt into a fast skip.
#   • a SKIP is announced as "NOT RUN … the backends were NOT exercised", never as a pass.
#
# ## Usage (inside `nix develop`)
#   bash scripts/sweeps.sh [--force] [<base-ref>]
#     --force      run the sweeps regardless of the diff
#     <base-ref>   compare against this ref explicitly (+ working tree + untracked)
#   SWEEPS_INTEGRATION_REF=<ref>   override the implicit base's integration ref (default `main`)
#   ALATYR_JOBS=<n>                workers inside each sweep (default `nproc`; 1 = serial)
#
# ## Output contract
#   `sweeps: STATUS=RAN|SKIPPED|REGRESSION` — one machine-readable line, always printed.
#   Exit 0 = ran clean OR skipped; 1 = a sweep regressed. (Unchanged, so `full.sh || fail=1` still
#   holds; `full.sh` additionally reads the STATUS line so a SKIP cannot read as a pass.)
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; cd "$ROOT" || exit 1
. "$ROOT/scripts/sweep_common.sh"
. "$ROOT/scripts/shared_build.sh"

## sweeps_cc_is_shared CC DIR -> 0 when CC is byte for byte the Stage1 the build job recorded in DIR;
## otherwise says why on stdout and returns 1
sweeps_cc_is_shared() {
  local want got
  want="$(awk 'NR == 1 { print $1 }' "$2/alatyr.sha256" 2>/dev/null)"; got="$(full_sha256 "$1")"
  [ -n "$want" ] && [ "$got" = "$want" ] && return 0
  echo "FAIL: sweeps: the compiler under test $1 hashes to '$got'; the build job's checked Stage1 is '$want'"
  echo "  (a swapped, rebuilt or corrupted binary; progen and the container matrix would measure it too)"
  return 1
}
## sweeps_take_shared ROOT DIR -> 0 with SWEEP_CC set to ROOT/target/debug/alatyr when DIR is the build
## job's checked Stage1 of HEAD (scripts/shared_build.sh) and that binary is the one installed there;
## installs it when nothing is. Otherwise says why on stdout and returns 1. Never builds from the seed.
sweeps_take_shared() {
  local root="$1" d="$2" why cc="$1/target/debug/alatyr"
  why="$(full_shared_build_bad "$d" "$(git -C "$root" rev-parse HEAD 2>/dev/null)")"
  if [ -n "$why" ]; then
    echo "FAIL: sweeps: ALATYR_FULL_SHARED_BUILD is not a usable shared build: $why"
    return 1
  fi
  if [ ! -e "$cc" ]; then
    mkdir -p "$root/target/debug" && cp "$d/alatyr" "$cc" && chmod 755 "$cc" ||
      { echo "FAIL: sweeps: could not install the shared Stage1 as $cc"; return 1; }
  fi
  sweeps_cc_is_shared "$cc" "$d" || return 1
  [ -x "$cc" ] || { echo "FAIL: sweeps: $cc is the checked Stage1 but not executable"; return 1; }
  SWEEP_CC="$cc"
  echo "sweeps: compiler under test is the build job's checked Stage1, sha256 $(full_sha256 "$cc") (ALATYR_FULL_SHARED_BUILD, no seed rebuild)"
  return 0
}

## The planted-defect self-test (#2117, epic #2070 criterion 5): this very script, copied into a scratch
## tree whose seed build and three sweeps are stubs that log what they ran on. Unset or empty, the
## seed builds and all three sweeps run on its binary; given the shared build, all three run on the
## checked Stage1 and the seed never builds; a swapped, corrupted or foreign binary is refused before
## any sweep, and one clobbered during the sweeps is refused after them.
sweeps_self_test() {
  local t rc=0 n=0 out src="$ROOT/scripts" want
  t="$(mktemp -d)" || return 1
  ck() { n=$((n + 1)); [ "$2" = "$3" ] || { echo "FAIL sweeps self-test: $1: got [$2], want [$3]" >&2; rc=1; }; }
  mkdir -p "$t/w/scripts" "$t/s"
  cp "$src/sweeps.sh" "$src/shared_build.sh" "$t/w/scripts/"
  cat > "$t/w/scripts/sweep_common.sh" <<'EOF'
sweep_build_compiler() { echo seed-build >> "$1/target/events"; mkdir -p "$1/target/debug"; printf 'rebuilt\n' > "$1/target/debug/alatyr"; chmod 755 "$1/target/debug/alatyr"; }
sweep_select_compiler() { SWEEP_CC="$1/target/debug/alatyr"; }
EOF
  for s in a64 rv64 wasm; do
    cat > "$t/w/scripts/${s}_sweep.sh" <<EOF
r="\$(cd "\$(dirname "\$0")/.." && pwd)"
echo "$s \$(cat "\$ALATYR_SWEEP_CC")" >> "\$r/target/events"
[ ! -e "\$r/target/clobber" ] || printf 'clobbered\n' > "\$r/target/debug/alatyr"
echo "${s}_sweep: compiler \$ALATYR_SWEEP_CC"
echo "*** ${s}_sweep: no silent miscompiles ***"
EOF
  done
  git -C "$t/w" init -q && git -C "$t/w" add -A &&
    git -C "$t/w" -c user.name=t -c user.email=t@t commit -qm t || { rm -rf "$t"; return 1; }
  ## shared DIR as the build job writes it, of the scratch HEAD; target/debug/alatyr as full.sh installs it
  good() { rm -rf "$t/s" "$t/w/target"; mkdir -p "$t/s" "$t/w/target/debug"; printf 'checked\n' > "$t/s/alatyr"
    full_sha256 "$t/s/alatyr" > "$t/s/alatyr.sha256"; git -C "$t/w" rev-parse HEAD > "$t/s/object"
    echo 0 > "$t/s/self-test.rc"; cp "$t/s/alatyr" "$t/w/target/debug/alatyr"; chmod 755 "$t/w/target/debug/alatyr"; }
  run() { out="$(bash "$t/w/scripts/sweeps.sh" --force 2>&1 < /dev/null; echo "rc=$?")"; }
  ev() { cat "$t/w/target/events" 2>/dev/null | tr '\n' ',' ; }
  status() { printf '%s\n' "$out" | grep -oE '^sweeps: STATUS=[A-Z]+|^rc=[0-9]+' | tr '\n' ' '; }

  good; run_unset() { out="$(env -u ALATYR_FULL_SHARED_BUILD bash "$t/w/scripts/sweeps.sh" --force 2>&1 < /dev/null; echo "rc=$?")"; }
  run_unset; ck "control: unset, the seed builds and all three sweeps run on its binary" "$(ev)|$(status)" \
    "seed-build,a64 rebuilt,rv64 rebuilt,wasm rebuilt,|sweeps: STATUS=RAN rc=0 "
  good; ALATYR_FULL_SHARED_BUILD= run; ck "control: empty (full.sh took no shared build) is unset" "$(ev)|$(status)" \
    "seed-build,a64 rebuilt,rv64 rebuilt,wasm rebuilt,|sweeps: STATUS=RAN rc=0 "
  good; ALATYR_FULL_SHARED_BUILD="$t/s" run; ck "control: shared, all three sweeps run on the checked Stage1, no seed build" \
    "$(ev)|$(status)" "a64 checked,rv64 checked,wasm checked,|sweeps: STATUS=RAN rc=0 "
  ck "control: shared, the binary left for progen and the container matrix is the checked Stage1" \
    "$(cat "$t/w/target/debug/alatyr")" "checked"
  good; rm "$t/w/target/debug/alatyr"; ALATYR_FULL_SHARED_BUILD="$t/s" run
  ck "control: shared, nothing installed: the checked Stage1 is installed, not rebuilt" "$(ev)|$(status)" \
    "a64 checked,rv64 checked,wasm checked,|sweeps: STATUS=RAN rc=0 "
  good; printf 'rebuilt\n' > "$t/w/target/debug/alatyr"; ALATYR_FULL_SHARED_BUILD="$t/s" run
  ck "plant: a swapped compiler under test is refused before any sweep" "$(ev)|$(status)" "|sweeps: STATUS=REGRESSION rc=1 "
  want="$(full_sha256 "$t/s/alatyr")"
  ck "plant: the refusal names the checked Stage1's hash" "$(printf '%s\n' "$out" | grep -c "checked Stage1 is '$want'")" 1
  good; printf 'x' >> "$t/w/target/debug/alatyr"; ALATYR_FULL_SHARED_BUILD="$t/s" run
  ck "plant: a corrupted compiler under test is refused before any sweep" "$(ev)|$(status)" "|sweeps: STATUS=REGRESSION rc=1 "
  good; printf 'x' >> "$t/s/alatyr"; ALATYR_FULL_SHARED_BUILD="$t/s" run
  ck "plant: a shared Stage1 that is not the recorded one is refused" "$(ev)|$(status)" "|sweeps: STATUS=REGRESSION rc=1 "
  good; echo fedcba98 > "$t/s/object"; ALATYR_FULL_SHARED_BUILD="$t/s" run
  ck "plant: a shared build of another object is refused" "$(ev)|$(status)" "|sweeps: STATUS=REGRESSION rc=1 "
  good; ALATYR_FULL_SHARED_BUILD="$t/missing" run
  ck "plant: a missing shared build is refused, not rebuilt" "$(ev)|$(status)" "|sweeps: STATUS=REGRESSION rc=1 "
  good; touch "$t/w/target/clobber"; ALATYR_FULL_SHARED_BUILD="$t/s" run
  ck "plant: a compiler under test clobbered during the sweeps is refused after them" "$(ev)|$(status)" \
    "a64 checked,rv64 clobbered,wasm clobbered,|sweeps: STATUS=REGRESSION rc=1 "
  rm -rf "$t"
  [ "$rc" = 0 ] && echo "ok   sweeps self-test: the sweeps run on the build job's checked Stage1 or the seed's, never on another binary ($n checks, #2117)"
  return "$rc"
}
if [ "${1:-}" = "--self-test" ]; then sweeps_self_test; exit $?; fi

FORCE=0
if [ "${1:-}" = "--force" ]; then FORCE=1; shift; fi
BASE_ARG="${1:-}"
INTEGRATION_REF="${SWEEPS_INTEGRATION_REF:-main}"

# x86-emit-only files: a change confined to these cannot alter non-x86 codegen.
X86_ONLY="src/lower.al src/regalloc.al src/lower_asm.al"
# Everything whose change CAN alter what the sweeps observe: the compiler, the shipped stdlib, the
# manifest, and scripts/e2e.sh — which is not merely a test runner, it is the sweep CORPUS.
RELEVANT_RE='^(src/.*\.al|lib/.*\.al|package\.al|scripts/e2e\.sh)$'

## Resolve the base. Sets `base_sha`, `base_desc`, and `base_ok` (0 = no trustworthy base).
resolve_base() {
  base_sha=""; base_desc=""; base_ok=0
  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    base_desc="not a git work tree"
    return 0
  fi
  if [ -n "$BASE_ARG" ]; then
    if ! base_sha="$(git rev-parse --verify --quiet "${BASE_ARG}^{commit}")"; then
      base_desc="explicit base ref '$BASE_ARG' does not resolve"
      return 0
    fi
    base_desc="explicit base ref '$BASE_ARG' = $(git rev-parse --short "$base_sha")"
    base_ok=1
    return 0
  fi
  if ! git rev-parse --verify --quiet "${INTEGRATION_REF}^{commit}" >/dev/null; then
    base_desc="integration ref '$INTEGRATION_REF' does not exist"
    return 0
  fi
  if ! base_sha="$(git merge-base HEAD "$INTEGRATION_REF" 2>/dev/null)"; then
    base_desc="HEAD has no merge base with '$INTEGRATION_REF'"
    return 0
  fi
  if [ "$base_sha" = "$(git rev-parse HEAD)" ]; then
    base_desc="HEAD is contained in '$INTEGRATION_REF' — committed work here is indistinguishable from the branch itself"
    base_sha=""
    return 0
  fi
  base_desc="merge-base with '$INTEGRATION_REF' = $(git rev-parse --short "$base_sha")"
  base_ok=1
  return 0
}

## Everything sweep-relevant that differs from the base: committed (base..HEAD), staged, unstaged and
## untracked — `git diff <base>` already spans commits AND the working tree.
changed_paths() {
  { git diff --name-only "$base_sha" 2>/dev/null
    git ls-files --others --exclude-standard 2>/dev/null
  } | grep -E "$RELEVANT_RE" | sort -u
}

run=1
reason=""
resolve_base
if [ "$FORCE" = 1 ]; then
  echo "sweeps: base=n/a (--force)"
  reason="--force"
elif [ "$base_ok" = 0 ]; then
  echo "sweeps: base=UNDETERMINED ($base_desc)"
  reason="no trustworthy base to diff against — running rather than guessing (pass an explicit base ref for a fast skip)"
else
  echo "sweeps: base=$base_desc"
  changed="$(changed_paths)"
  if [ -z "$changed" ]; then
    echo "sweeps: changed (sweep-relevant): none"
    run=0
    reason="no sweep-relevant change vs $base_desc"
  else
    echo "sweeps: changed (sweep-relevant): $(printf '%s' "$changed" | tr '\n' ' ')"
    only_x86=1
    while IFS= read -r f; do
      [ -z "$f" ] && continue
      hit=0; for w in $X86_ONLY; do [ "$f" = "$w" ] && hit=1; done
      [ "$hit" = 0 ] && only_x86=0
    done <<< "$changed"
    if [ "$only_x86" = 1 ]; then
      run=0
      reason="x86-emit-only change vs $base_desc: $(printf '%s' "$changed" | tr '\n' ' ')"
    else
      reason="sweep-relevant change vs $base_desc"
    fi
  fi
fi

if [ "$run" = 0 ]; then
  echo "sweeps: STATUS=SKIPPED"
  echo "*** sweeps: NOT RUN ($reason). The aarch64/riscv64/wasm backends were NOT exercised. Use --force to run. ***"
  exit 0
fi
echo "sweeps: RUNNING ($reason)"

## Build the compiler under test ONCE and hand the SAME binary to all three sweeps via
## `ALATYR_SWEEP_CC`. Each sweep used to rebuild `target/debug/alatyr` from the seed itself, so one gate run
## did that same build three times, each on top of the previous sweep's artifacts. The state the three
## sweeps share is now explicit, built once, and verified once — here, where a failure can be reported
## properly instead of surfacing as a bare `FAIL: seed build` from whichever sweep hit it.
##
## In a gate part (#2117) `full.sh` passes ALATYR_FULL_SHARED_BUILD, non-empty only when it took the
## build job's checked Stage1 and installed it as target/debug/alatyr. The sweeps then run on that
## binary instead of rebuilding it from the seed (~741 s on the runner), and so do progen and the
## container matrix after them, which read target/debug/alatyr. A compiler under test that is not
## byte for byte the checked Stage1 is refused, before any sweep and again after the last one.
if [ -n "${ALATYR_FULL_SHARED_BUILD:-}" ]; then
  if ! sweeps_take_shared "$ROOT" "$ALATYR_FULL_SHARED_BUILD"; then
    echo "sweeps: STATUS=REGRESSION"
    echo "*** sweeps: REGRESSION (the compiler under test is not the build job's checked Stage1 — see above) ***"
    exit 1
  fi
else
if ! sweep_build_compiler "$ROOT" sweeps; then
  echo "sweeps: STATUS=REGRESSION"
  echo "*** sweeps: REGRESSION (could not build the compiler under test — see the diagnosis above) ***"
  exit 1
fi
if ! sweep_select_compiler "$ROOT"; then
  echo "sweeps: STATUS=REGRESSION"
  echo "*** sweeps: REGRESSION (seed created no usable compiler-under-test) ***"
  exit 1
fi
fi
export ALATYR_SWEEP_CC="$SWEEP_CC"
echo "sweeps: compiler under test = $ALATYR_SWEEP_CC ($(wc -c < "$ALATYR_SWEEP_CC") bytes)"

fail=0
failed=""
run_sweep() {
  script="$1"; tag="$2"
  out="$(bash "$script" 2>&1 < /dev/null)"; rc=$?
  ## The individual sweep owns the environment contract: a missing optional
  ## cross-toolchain is a successful skip, while an executed sweep must report
  ## that it found no silent miscompiles. Do not turn the former into a gate
  ## regression merely because the wrapper only inspected the last line.
  if printf '%s\n' "$out" | grep -q "no silent miscompiles"; then
    printf '%s\n' "$out" | grep -E "^${tag}_sweep: (compiler|selftest|match)"
    printf '%s\n' "$out" | tail -1
    return 0
  fi
  if printf '%s\n' "$out" | grep -qE '^skip .* (absent)$'; then
    printf '%s\n' "$out" | tail -1
    return 0
  fi
  ## A genuine failure: print EVERYTHING the sweep said. The old wrapper printed the last two lines and
  ## discarded the rest, which is how `rv64_sweep: FAIL: seed build` became the entire public record of
  ## a failure whose real cause sat several lines above it.
  echo "--- ${tag}_sweep FAILED (exit $rc) — full output follows ---"
  printf '%s\n' "$out"
  echo "--- end of ${tag}_sweep output ---"
  return 1
}
echo "=== a64_sweep ===";  run_sweep scripts/a64_sweep.sh  a64  || { fail=1; failed="$failed a64"; }
echo "=== rv64_sweep ==="; run_sweep scripts/rv64_sweep.sh rv64 || { fail=1; failed="$failed rv64"; }
echo "=== wasm_sweep ==="; run_sweep scripts/wasm_sweep.sh wasm || { fail=1; failed="$failed wasm"; }
## progen and the container matrix run on target/debug/alatyr next: it must still be the checked Stage1
if [ -n "${ALATYR_FULL_SHARED_BUILD:-}" ] && ! sweeps_cc_is_shared "$SWEEP_CC" "$ALATYR_FULL_SHARED_BUILD"; then
  fail=1; failed="$failed shared-stage1"
fi

if [ "$fail" = 0 ]; then
  echo "sweeps: STATUS=RAN"
  echo "*** sweeps: all clean (no silent miscompiles) ***"
else
  echo "sweeps: STATUS=REGRESSION"
  echo "*** sweeps: REGRESSION (failed:$failed) ***"
fi
exit "$fail"

#!/usr/bin/env bash
# scripts/e2e.sh — the AUTHORITATIVE end-to-end gate for the self-hosted compiler.
#
# Each `test/<name>.al` is a single-file program with a `main -> u64`; the self-built compiler
# builds+links it to a static binary, runs it, and the exit code is checked against the FIXTURE
# TABLE below. Run inside the dev shell (`nix develop`) so `as`/`ld` are on PATH. Builds Stage1 from
# the committed seed. Exit 0 = all green.
#
# ## How this file is organised (read this before editing it)
#
#   1. this prologue                — Stage1, the compiler snapshot, the driver's configuration
#   2. the HELPERS                  — one function per assertion KIND (`run`, `check_accept`, …)
#   3. `_e2e_arm`                   — the driver arms every helper (see below)
#   4. the FIXTURE TABLE            — ~1500 one-line rows, each a call to a helper
#   5. the DRIVER                   — schedules the rows, runs them, prints them, reports
#
# **Adding a fixture** is unchanged: append a `run …` / `check_accept …` / `build_reject_has …` line
# to the table wherever it belongs. **Adding a new KIND** means adding a helper function, and the
# helper must be defined in region 2 — *above* `_e2e_arm` — or the gate fails loudly and says so
# (`_e2e_check_armed`). Its call sites can be anywhere in the table.
#
# ## The rows run in PARALLEL
#
# Every row is independent — it compiles one program and inspects the result — so the suite is
# embarrassingly parallel, and it used to run entirely serially: 4 m 40 s measured on 12 cores, of
# which one row (`ext_test env_size_test`) is 83 s by itself. `$(nproc)` workers now execute the
# rows; `ALATYR_JOBS=1` puts it back in strict table order, which is what to use when a failure is
# confusing and you want it reproduced in sequence.
#
# The mechanism is deliberately indirect, because the fixture table must NOT have to change:
#
#   * `_e2e_arm` CLONES every helper `f` to `t_f` (via `declare -f`, so the clone is bash's own
#     serialisation of the original — byte-identical, verified by `_e2e_selftest`) and replaces `f`
#     with a one-line stub that calls `_dispatch f "$@"`.
#   * The table then executes with `E2E_PHASE=record`: every row RECORDS its own command line
#     (`printf %q`, so quoting survives) instead of running. Recording cannot skip a row — a row IS
#     a function call, and every helper is armed — which is the property the old fast runner did not
#     have: it re-derived the table with a `grep` for 7 of the 30+ kinds and silently covered ~92%.
#   * The driver then runs the recorded rows on `$JOBS` workers, each in its own subshell with its
#     own scratch directory `$T`, and prints the collected output in TABLE ORDER — never completion
#     order — so two runs of the same tree produce byte-identical logs.
#   * A helper called at row time reaches `t_f` through the same stub (`E2E_PHASE=run`), so helpers
#     that call other helpers (`fmt_test_has` -> `fmt_test`) keep working.
#
# ## Per-row isolation (the two hazards this cost us)
#
#   * Artifacts are keyed by the ROW, not by the fixture name: `$T` is `target/e2e/s/<row>/`. Two
#     rows naming the same fixture are common (`run named_args 42` is registered twice, and dozens
#     of names appear under several kinds), and with name-keyed artifacts they would overwrite each
#     other's binaries mid-run. Nothing in the helpers writes to a fixed path outside `$T` any more
#     — in particular `fmt_test` used to copy through `/tmp/fmtrun.al`, a path SHARED by every
#     worktree on the machine (AGENTS.md: fixed paths in /tmp are shared).
#   * The compiler under test is an immutable SNAPSHOT of Stage1, not `target/debug/alatyr` itself:
#     `ext_test env_size_test` rebuilds its package fixture artifacts in place 8 times (that is what it tests),
#     and rewriting the binary that 12 workers are executing is a race — `ld` gets ETXTBSY, or a
#     worker execs a half-written file. The snapshot keeps the required layout, because the compiler
#     resolves its stdlib as `dirname(/proc/self/exe)/../lib` (AGENTS.md: never move a built
#     compiler out of a directory that has `../lib`).
#
# ## Proof of work
#
# A green run prints its counts (`rows=`, `executed=`, `assertions=`, `missing=`, `failed=`) and
# fails if any row produced no result, so a runner that quietly dropped rows cannot report green.
# `_e2e_selftest` runs first and proves, every time, that the machinery still FAILS when it should.
#
# ## Environment
#
#   ALATYR_JOBS=<n>            workers (default `nproc`); 1 = strict serial, in table order
#   ALATYR_E2E_FILTER=<sub>    run only rows whose command contains <sub> (iteration; NOT the gate)
#   ALATYR_E2E_FILTER_FILE=<f> run only rows whose command contains ANY line of <f> (scripts/pre_gate.sh;
#                              NOT the gate); an unreadable or empty file, or both filters set, fails
#   ALATYR_E2E_REBUILD=stale   rebuild Stage1 only when older than src//lib/ (iteration)
#   ALATYR_E2E_TEST_DIR=<dir>  fixture root (default `test/`; used by the self-test)
#   ALATYR_E2E_RUNTIME_TIMEOUT=<dur>  per-attempt deadline for a child this runner EXECUTES
#                                     (default `10s`; a `timeout` duration, so `1s`/`500ms` are legal)
#   ALATYR_E2E_RUNTIME_RETRIES=<n>    extra observations of a child that breaches that deadline
#                                     (default 1). `0` reproduces the pre-#537 one-observation
#                                     behaviour on purpose and says so; a gate never sets it.
#   ALATYR_E2E_LIST_ROWS=1     print every recorded row (`printf %q`-quoted, one per line, table order)
#                              and exit 0, WITHOUT building or running anything. This is the table as
#                              the driver itself sees it — loops and `_`-prefixed wrappers already
#                              expanded — so a reader of the registrations (scripts/fixture_expect.sh,
#                              #1126) parses the rows rather than re-deriving them with a grep.
#   ALATYR_E2E_SHARD=<k>/<n>   run only shard k of n (#2073: gate.yml's e2e shard jobs, through
#                              `scripts/full.sh --e2e-shard`). The j-th row of E2E_SHARD_ALONE takes
#                              shard j alone; every other row goes round-robin over the rest. The
#                              shard writes `target/e2e/shard-rows.tsv` (table index, TAB, row) and the
#                              e2e part judges the union of all n against the whole table. With
#                              ALATYR_E2E_LIST_ROWS it prints that shard's `index<TAB>row` lines instead.
#                              Never together with a filter.
set -u
# AGENTS.md: "Run everything with `ulimit -c 0` — fail-loud traps drop 8 MB core dumps." Several
# fixtures trap ON PURPOSE (that IS the assertion), so the suite must set this itself rather than
# trust whoever invoked it; the sweeps already do.
ulimit -c 0 2>/dev/null || true
# C locale: `sort` order and numeric formatting must not depend on the invoking shell, or the log is
# not comparable between runs. (`EPOCHREALTIME`'s separator is locale-dependent — see `_row_exec`.)
export LC_ALL=C
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

JOBS="${ALATYR_JOBS:-$(nproc 2>/dev/null || echo 4)}"
case "$JOBS" in ''|*[!0-9]*) echo "FAIL: ALATYR_JOBS must be a positive integer, got '$JOBS'"; exit 1 ;; esac
[ "$JOBS" -ge 1 ] || { echo "FAIL: ALATYR_JOBS must be >= 1, got '$JOBS'"; exit 1; }
FILTER="${ALATYR_E2E_FILTER:-}"
FILTER_SUBS=()
if [ -n "${ALATYR_E2E_FILTER_FILE:-}" ]; then
  [ -z "$FILTER" ] || { echo "FAIL: set ALATYR_E2E_FILTER or ALATYR_E2E_FILTER_FILE, not both"; exit 1; }
  [ -r "$ALATYR_E2E_FILTER_FILE" ] || { echo "FAIL: ALATYR_E2E_FILTER_FILE '$ALATYR_E2E_FILTER_FILE' is not readable"; exit 1; }
  mapfile -t FILTER_SUBS < <(grep -v '^[[:space:]]*$' "$ALATYR_E2E_FILTER_FILE")
  [ "${#FILTER_SUBS[@]}" -gt 0 ] || { echo "FAIL: ALATYR_E2E_FILTER_FILE '$ALATYR_E2E_FILTER_FILE' names no substring"; exit 1; }
  FILTER="file:$ALATYR_E2E_FILTER_FILE (${#FILTER_SUBS[@]} substrings)"
fi
SHARD="${ALATYR_E2E_SHARD:-}"
SHARD_K=0; SHARD_N=0
if [ -n "$SHARD" ]; then
  [ -z "$FILTER" ] || { echo "FAIL: ALATYR_E2E_SHARD and a filter select rows two ways; set one"; exit 1; }
  case "$SHARD" in
    [1-9]*/[1-9]*) SHARD_K="${SHARD%%/*}"; SHARD_N="${SHARD#*/}" ;;
    *) echo "FAIL: ALATYR_E2E_SHARD must be <k>/<n> with 1 <= k <= n, got '$SHARD'"; exit 1 ;;
  esac
  case "$SHARD_K$SHARD_N" in *[!0-9]*) echo "FAIL: ALATYR_E2E_SHARD must be <k>/<n> with 1 <= k <= n, got '$SHARD'"; exit 1 ;; esac
  [ "$SHARD_K" -le "$SHARD_N" ] || { echo "FAIL: ALATYR_E2E_SHARD must be <k>/<n> with 1 <= k <= n, got '$SHARD'"; exit 1; }
fi
## The rows that each take a shard alone (#2073, #2110): the j-th line takes shard j. On omen's cost
## file (target/e2e_cost.tsv) env_size_test and osplit were 3120 of the suite's 4809 row-seconds:
## `ext_test env_size_test` ran 8 concurrent self-builds (1852 s; 34-43 min on a gate runner). As two
## rows of 4 its shards took 870-1975 s on gate runs 48818961907..49158862041 while osplit's took
## 390-740 s and all the rest 120-250 s, so it is four rows of 2 (`part-1-of-4`..`part-4-of-4`), each
## alone. `ext_test osplit_arena_mode_test` (one process, 688 s alone on omen) is not on this list: it
## shares the last shard with every other row, whose 4 workers finish those in about the time it runs.
## Every other row goes round-robin over the remaining shards. With n no larger than this list, the list
## is ignored and every row goes round-robin over all n. Which shard a row runs in decides only where it
## runs: the e2e part checks that the n shards ran every row of the table exactly once, whatever this
## list says. One row per line, as spelled in the table (a recorded row's trailing space is dropped).
E2E_SHARD_ALONE='ext_test env_size_test part-1-of-4
ext_test env_size_test part-2-of-4
ext_test env_size_test part-3-of-4
ext_test env_size_test part-4-of-4'
E2E_SHARD_ALONE_N=0
while IFS= read -r _e2e_alone; do [ -n "$_e2e_alone" ] && E2E_SHARD_ALONE_N=$((E2E_SHARD_ALONE_N + 1)); done <<< "$E2E_SHARD_ALONE"
## _e2e_shard_of INDEX ROW N -> E2E_SHARD_OF: the shard (1..N) that runs table row INDEX (no subshell:
## it is asked once per row)
_e2e_shard_of() {
  local r="${2% }" a="$E2E_SHARD_ALONE_N" j=0 line
  if [ "$3" -gt "$a" ]; then
    case $'\n'"$E2E_SHARD_ALONE"$'\n' in
      *$'\n'"$r"$'\n'*)
        while IFS= read -r line; do
          [ -n "$line" ] || continue
          j=$((j + 1))
          [ "$line" = "$r" ] && { E2E_SHARD_OF=$j; return; }
        done <<< "$E2E_SHARD_ALONE" ;;
    esac
    E2E_SHARD_OF=$(( a + 1 + $1 % ($3 - a) ))
  else
    E2E_SHARD_OF=$(( 1 + $1 % $3 ))
  fi
}
E2E_TEST="${ALATYR_E2E_TEST_DIR:-$ROOT/test}"
WORK="$ROOT/target/e2e"

## ALATYR_E2E_LIST_ROWS needs no compiler: skip the build, the snapshot and the subtree copies (and the
## `rm -rf "$WORK"` among them, so listing never disturbs an e2e run's scratch). Not indented, so that
## the block it guards keeps its lines byte for byte.
if [ -z "${ALATYR_E2E_LIST_ROWS:-}" ]; then
STAGE1="$ROOT/target/debug/alatyr"
if [ ! -x "$STAGE1" ] && [ -x "$ROOT/target/alatyr" ]; then STAGE1="$ROOT/target/alatyr"; fi
rebuild=1
if [ "${ALATYR_E2E_REBUILD:-always}" = stale ]; then
  rebuild=0
  [ -x "$STAGE1" ] || rebuild=1
  if [ "$rebuild" = 0 ] && [ -n "$(find src lib -newer "$STAGE1" -print -quit 2>/dev/null)" ]; then rebuild=1; fi
fi
if [ "$rebuild" = 1 ]; then
  echo "=== building Stage1 (seed builds the current tree) ==="
  rm -f "$ROOT/target/alatyr" "$ROOT/target/alatyr.s" "$ROOT/target/alatyr.o"
  rm -f "$ROOT/target/debug/alatyr" "$ROOT/target/debug/alatyr.s" "$ROOT/target/debug/alatyr.o"
  "$ROOT/seed/alatyr" build "$ROOT/package.al" >/dev/null 2>&1
  seed_rc=$?
  [ "$seed_rc" = 0 ] || { echo "FAIL: seed build (rc=$seed_rc)"; exit 1; }
  if [ -x "$ROOT/target/debug/alatyr" ]; then
    STAGE1="$ROOT/target/debug/alatyr"
  elif [ -x "$ROOT/target/alatyr" ]; then
    STAGE1="$ROOT/target/alatyr"
    echo "bootstrap transition: e2e used legacy target/alatyr; fixpoint remains the reseed decision"
  else
    echo "FAIL: seed created neither target/debug/alatyr nor legacy target/alatyr"; exit 1
  fi
fi
[ -x "$STAGE1" ] || { echo "FAIL: no self-host compiler at $STAGE1"; exit 1; }
mkdir -p target

# The immutable compiler snapshot (see "Per-row isolation" above). `$ROOT/lib` is symlinked, not
# copied, so the stdlib under test is the tree's own.
rm -rf "$WORK"
mkdir -p "$WORK/cc/bin" "$WORK/out" "$WORK/rc" "$WORK/s"
cp "$STAGE1" "$WORK/cc/bin/alatyr" || { echo "FAIL: could not snapshot $STAGE1"; exit 1; }
ln -sfn "$ROOT/lib" "$WORK/cc/lib" || { echo "FAIL: could not link the stdlib next to the snapshot"; exit 1; }
CC="$WORK/cc/bin/alatyr"
cmp -s "$STAGE1" "$CC" || { echo "FAIL: the compiler snapshot is not byte-identical to $STAGE1"; exit 1; }

# PRISTINE copies of the two fixture subtrees that rows BUILD IN. `test/package/<d>` and
# `test/link/<d>` are not read-only fixtures: ~20 rows (plus scripts/package_cli_test.sh, which this
# suite runs as a row) build inside them and `rm -rf` their `target/` afterwards. Concurrently that
# is a race, and it was measured as `root_package(dep_declared/package.al): run got 19` — a spawn
# failure, because another row had just deleted the directory under it. Each row copies what it needs
# out of these snapshots (`_fixture_tree`), so no row writes into the repository's own `test/` and
# the gate no longer leaves `test/package/*/target/` behind. The whole SUBTREE is copied, not the one
# package, because path dependencies are relative (`DepSource.Path("../dep_lib")`).
mkdir -p "$WORK/tree"
for _sub in package link; do
  if [ -d "$E2E_TEST/$_sub" ]; then
    cp -r "$E2E_TEST/$_sub" "$WORK/tree/$_sub" || { echo "FAIL: could not snapshot $E2E_TEST/$_sub"; exit 1; }
    find "$WORK/tree/$_sub" -type d -name target -prune -exec rm -rf {} + 2>/dev/null
  fi
done
unset _sub
fi # ALATYR_E2E_LIST_ROWS

# `$T` is the CURRENT ROW's private scratch directory; the driver sets it per row. Assigning it here
# (rather than leaving it unset) keeps `set -u` from turning a stray direct helper call into an
# obscure unbound-variable abort instead of a legible path.
T="$WORK/s/unassigned"
mkdir -p "$T"
fail=0

# Every produced target that this runner executes goes through one finite deadline.  The wrapper
# shell writes the child's status only after the child has returned; when the marker is absent, the
# timeout killed the wrapper before it could report completion.  This deliberately does not use
# timeout's status alone: a legal target exit of 124 (or 137) must remain a target result, not become
# a false timeout.  The one-second kill grace bounds a child that ignores TERM without touching the
# longer-running external scripts below.
#
# The ceiling is there to bound a child that does not terminate.  It is NOT a stopwatch on the machine,
# and on a shared machine wall-clock time has no upper bound: `fmt_large_input` failed this row with
# `runtime timeout after 10s` at load average 33.8 while another gate was running, and passed alone on
# both trees under test (issue #537).  Measured on this tree, the row's timed child — `alatyr run` over
# the 1.2 MB generated source — is 1.77 s unloaded, so the margin is 5.6x, the tightest in the gate.
# Raising the number only moves the load at which the false failure returns, so a child that hits the
# ceiling is RE-OBSERVED instead: the deadline still bounds every attempt, and only a child that
# breaches it on every attempt is reported.  Cost when nothing breaches: zero.  Cost for a genuine hang:
# one extra ceiling, once, per affected row.
#
# The re-observation is safe because it only ever repeats a child that was KILLED part-way: whatever
# that child had done is already half-done, so repeating it cannot lose an observation that was
# completed.  Every caller runs either a produced program or a fresh `alatyr` invocation, both of which
# rebuild what they need.
E2E_RUNTIME_TIMEOUT="${ALATYR_E2E_RUNTIME_TIMEOUT:-10s}"
E2E_RUNTIME_KILL_AFTER=1s
E2E_RUNTIME_RETRIES="${ALATYR_E2E_RUNTIME_RETRIES:-1}"
case "$E2E_RUNTIME_RETRIES" in
  ''|*[!0-9]*) echo "FAIL: ALATYR_E2E_RUNTIME_RETRIES must be a non-negative integer, got '$E2E_RUNTIME_RETRIES'"; exit 1 ;;
esac
E2E_RUNTIME_STATE=not-run
E2E_RUNTIME_ATTEMPTS=0
## The deadline that was ACTUALLY applied to the last child. `_e2e_runtime_failure` used to print
## `$E2E_RUNTIME_TIMEOUT` instead, which is only right for a caller that took the default: the
## self-test's own bounded probes name a different duration, and a verdict must state the number it
## was measured against.
E2E_RUNTIME_DEADLINE=none

## Re-observe a ceiling breach up to $E2E_RUNTIME_RETRIES times and report the LAST observation.  Rows
## run in subshells, so the accounting cannot be a variable: each breach appends one line to a file the
## driver reads back after the suite.
_e2e_exec_timed() { # duration, command ...
  local _e2e_duration="$1"
  shift
  local _e2e_try=0 _e2e_rc
  E2E_RUNTIME_DEADLINE="$_e2e_duration"
  while : ; do
    _e2e_exec_once "$_e2e_duration" "$@"
    _e2e_rc=$?
    E2E_RUNTIME_ATTEMPTS=$((_e2e_try + 1))
    [ "$E2E_RUNTIME_STATE" = timeout ] || return "$_e2e_rc"
    [ "$_e2e_try" -lt "$E2E_RUNTIME_RETRIES" ] || return "$_e2e_rc"
    _e2e_try=$((_e2e_try + 1))
    printf '%s\t%s\t%s\t%s\n' "${T##*/}" "$_e2e_duration" "$_e2e_try" "$1" \
      >> "$WORK/runtime-reobserved" 2>/dev/null || true
  done
}

_e2e_exec_once() { # duration, command ...
  local _e2e_duration="$1" _e2e_marker _e2e_timeout_rc _e2e_child_rc
  shift
  _e2e_marker="$T/.runtime-${BASHPID}-${RANDOM}"
  rm -f "$_e2e_marker"
  timeout --kill-after="$E2E_RUNTIME_KILL_AFTER" "$_e2e_duration" \
    bash -c '
      _e2e_status_file=$1
      shift
      "$@"
      _e2e_child_rc=$?
      printf "%s\n" "$_e2e_child_rc" > "$_e2e_status_file"
      exit "$_e2e_child_rc"
    ' _ "$_e2e_marker" "$@"
  _e2e_timeout_rc=$?
  if [ -s "$_e2e_marker" ]; then
    IFS= read -r _e2e_child_rc < "$_e2e_marker"
    rm -f "$_e2e_marker"
    case "$_e2e_child_rc" in
      ''|*[!0-9]*)
        E2E_RUNTIME_STATE=runner-error
        return 125
        ;;
    esac
    E2E_RUNTIME_STATE=exited
    return "$_e2e_child_rc"
  fi
  rm -f "$_e2e_marker"
  if [ "$_e2e_timeout_rc" = 124 ] || [ "$_e2e_timeout_rc" = 137 ]; then
    E2E_RUNTIME_STATE=timeout
    return 124
  fi
  E2E_RUNTIME_STATE=runner-error
  return "$_e2e_timeout_rc"
}

_e2e_exec() {
  _e2e_exec_timed "$E2E_RUNTIME_TIMEOUT" "$@"
}

_e2e_exec_capture() { # stdout-file, command ...
  local _e2e_stdout="$1"
  shift
  _e2e_exec "$@" >"$_e2e_stdout"
}

_e2e_exec_capture_combined() { # stdout+stderr-file, command ...
  local _e2e_output="$1"
  shift
  _e2e_exec "$@" >"$_e2e_output" 2>&1
}

_e2e_exec_in() { # directory, command ...
  local _e2e_dir="$1" _e2e_saved_pwd="$PWD" _e2e_rc
  shift
  cd "$_e2e_dir" || { E2E_RUNTIME_STATE=runner-error; return 125; }
  _e2e_exec "$@"
  _e2e_rc=$?
  cd "$_e2e_saved_pwd" || { E2E_RUNTIME_STATE=runner-error; return 125; }
  return "$_e2e_rc"
}

_e2e_exec_capture_in() { # stdout-file, directory, command ...
  local _e2e_stdout="$1" _e2e_dir="$2" _e2e_saved_pwd="$PWD" _e2e_rc
  shift 2
  cd "$_e2e_dir" || { E2E_RUNTIME_STATE=runner-error; return 125; }
  _e2e_exec_capture "$_e2e_stdout" "$@"
  _e2e_rc=$?
  cd "$_e2e_saved_pwd" || { E2E_RUNTIME_STATE=runner-error; return 125; }
  return "$_e2e_rc"
}

_e2e_runtime_failure() { # label, observed-status
  local _e2e_label="$1" _e2e_rc="$2" _e2e_state="${3:-$E2E_RUNTIME_STATE}"
  case "$_e2e_state" in
    timeout)
      ## The attempt count is part of the verdict: `after 10s` alone reads as a stopwatch reading, and
      ## the reader cannot tell it from the starvation this row used to report (issue #537).
      echo "FAIL $_e2e_label: runtime timeout after $E2E_RUNTIME_DEADLINE on each of $E2E_RUNTIME_ATTEMPTS attempt(s)"
      fail=1
      return 0
      ;;
    runner-error)
      echo "FAIL $_e2e_label: runtime wrapper failed (rc=$_e2e_rc)"
      fail=1
      return 0
      ;;
  esac
  return 1
}

## A row-private copy of a fixture subtree that this row is going to BUILD in (see the snapshot note
## in the prologue). Echoes the row-private root; the copy is made once per row, on first use.
_fixture_tree() { # subtree: package | link
  if [ ! -d "$T/tree/$1" ]; then
    mkdir -p "$T/tree"
    cp -r "$WORK/tree/$1" "$T/tree/$1" || { echo "FAIL: could not copy the $1 fixture subtree into $T"; return 1; }
  fi
  printf '%s' "$T/tree/$1"
}

# name -> expected exit code
run() { # name, want
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  out="$T/e2e_$1.out"
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL $1: compile/link"; fail=1; return; }
  _e2e_exec "$out" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "$1" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   $1: $got"; else echo "FAIL $1: got $got want $2"; fail=1; fi
}

# MOD §6.3 (@export): build+run (exit-code check) AND assert the EXACT linker symbol is present as a
# global in the binary (nm). x86_64-only (not matched by the sweeps' `^run [a-z]` grep).
check_export() { # name, want-exit, symbol
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  out="$T/e2e_$1.out"
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL $1: compile/link"; fail=1; return; }
  _e2e_exec "$out" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "$1" "$got"; then return; fi
  if [ "$got" != "$2" ]; then echo "FAIL $1: got $got want $2"; fail=1; return; fi
  if nm "$out" 2>/dev/null | grep -qE " T $3\$"; then echo "ok   $1: $got + exported $3"; else echo "FAIL $1: symbol $3 not a global"; fail=1; fi
}

# Declarations §2.3 / Codegen §3.5 — a value-position @inline must be substituted at its direct call
# site rather than silently falling back to an ordinary call.
check_inline_value() { # name, callee-symbol
  src="$E2E_TEST/$1.al"
  gas="$T/e2e_$1_inline.s"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  "$CC" "$src" > "$gas" 2>/dev/null || { echo "FAIL $1(inline): emit"; fail=1; return; }
  if grep -qE "call[[:space:]]+$2$" "$gas"; then
    echo "FAIL $1(inline): emitted call to $2"; fail=1; return
  fi
  echo "ok   $1(inline): substituted call"
}

## #1074 — the same rule on every backend that emits from the shared IR: the `x86-ir` dump and the aarch64,
## riscv64 and wasm text hold no call to any `@inline` callee named after the fixture (a bare, mangled or
## `$`-prefixed symbol). The `x86-ir` leg also requires the caller `main`, or `exported` where the fixture
## has one, to be selected from the IR, so a declined function cannot pass by the legacy emitter's own
## substitution. `check_inline_value` stays the legacy x86 path's row.
check_inline_subst_ir() { # name, inline-callee...
  local name="$1" caller="main" b s re cal
  shift
  src="$E2E_TEST/$name.al"
  [ -f "$src" ] || { echo "MISS $name: no $src"; fail=1; return; }
  re="$(printf '%s|' "$@")"; re="${re%|}"
  grep -q '^exported := ' "$src" && caller="exported"
  for b in x86-ir aarch64 riscv64 wat; do
    s="$T/e2e_${name}_subst.$b"
    "$CC" "$b" "$src" > "$s" 2>/dev/null || { echo "FAIL $name(inline-ir): $b emit"; fail=1; return; }
    if grep -Eq "^[[:space:]]*(call|bl)[[:space:]]+\\\$?([A-Za-z0-9_]*__)?($re)([[:space:]]|\$)" "$s"; then
      cal="$(grep -Em1 "^[[:space:]]*(call|bl)[[:space:]]+\\\$?([A-Za-z0-9_]*__)?($re)([[:space:]]|\$)" "$s" | sed 's/^[[:space:]]*//')"
      echo "FAIL $name(inline-ir): $b emitted \`$cal\` to an @inline callee"; fail=1; return
    fi
  done
  ## Selected: a marker comes after the previous function's last `ret` and before the caller's label.
  if ! awk -v c="${name}__${caller}:" '/^# ir: selected from the shared IR$/ { s = 1 } /^[[:space:]]*ret$/ { s = 0 } $0 == c { f = s } END { exit !f }' "$T/e2e_${name}_subst.x86-ir"; then
    echo "FAIL $name(inline-ir): x86-ir did not select $caller from the IR"; fail=1; return
  fi
  echo "ok   $name(inline-ir): no call to an @inline callee on x86-ir, aarch64, riscv64, wasm"
}

# x86_64-ONLY build+run (same as run, but NOT matched by the sweeps' `^run [a-z]` grep — for raw-asm
# fixtures whose register/syscall surface is x86_64-specific; other-arch register surfaces are follow-ups).
run_x86() { # name, want
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  out="$T/e2e_$1.out"
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL $1: compile/link"; fail=1; return; }
  _e2e_exec "$out" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "$1" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   $1: $got"; else echo "FAIL $1: got $got want $2"; fail=1; fi
}

# Control Flow §2.1–§2.3 / x86_64 appendix §3 — a direct code-point transfer must be a GAS jump to
# the named local target, not an ordinary call or an unresolved symbol. The target prefix is compiler
# generated, so pair the one emitted `done` label with its transfer rather than asserting a pointer-derived
# spelling. This row is x86-only: the non-x86/WAT follow-ups are deliberately outside issue #207.
check_x86_gas() { # name
  src="$E2E_TEST/$1.al"
  gas="$T/e2e_$1.gas"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  "$CC" "$src" > "$gas" 2>/dev/null || { echo "FAIL $1(gas): emit"; fail=1; return; }
  label="$(grep -E '^\.Lcp_[^:]*_done:$' "$gas" | sed 's/:$//' | sed -n '1p')"
  [ -n "$label" ] || { echo "FAIL $1(gas): named local target missing"; fail=1; return; }
  if grep -qE "^[[:space:]]+jmp[[:space:]]+$label$" "$gas"; then
    echo "ok   $1(gas): direct jmp to $label"
  else
    echo "FAIL $1(gas): direct jmp to $label missing"; fail=1
  fi
}

# x86_64-only build+run with a checked-in exact stdout golden and exit code.
run_x86_out() { # name, want-exit; expected output is test/<name>.out
  src="$E2E_TEST/$1.al"
  want="$E2E_TEST/$1.out"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  [ -f "$want" ] || { echo "MISS $1: no $want"; fail=1; return; }
  out="$T/e2e_$1.out"
  gotout="$T/e2e_$1.stdout"
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL $1: compile/link"; fail=1; return; }
  _e2e_exec_capture "$gotout" "$out" 2>/dev/null; got=$?
  if _e2e_runtime_failure "$1" "$got"; then return; fi
  if [ "$got" = "$2" ] && cmp -s "$gotout" "$want"; then
    echo "ok   $1: exact stdout + $got"
  else
    echo "FAIL $1: exit=$got want=$2 or stdout mismatch"
    fail=1
  fi
}

# x86_64-only expected runtime trap. Disable core dumps so the acceptance path never litters the
# checkout; 128+signal is the shell-visible status (SIGILL = 132 for the compiler's checked trap).
run_x86_trap() { # name, want-status
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  out="$T/e2e_$1.out"
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL $1: compile/link"; fail=1; return; }
  _e2e_exec "$out" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "$1" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   $1: trapped $got"; else echo "FAIL $1: got $got want trap $2"; fail=1; fi
}

# `alatyr run` must report the SAME status as build+execute for a TRAPPING program (128 + signal).
# Guards cli::wexit's wait4-status decode: an unconditional WEXITSTATUS reported a SIGNAL-terminated child
# as exit 0, so `alatyr run` called a trapping program a clean success — a trap-detection hole in the
# user-facing command, and a trap for any verification loop built on it. (The rest of this harness builds
# and executes, which is why it never noticed.)
run_cli_trap() { # name, want-status
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS cli_run_$1: no $src"; fail=1; return; }
  _e2e_exec "$CC" run "$src" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "cli_run_$1" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   cli_run_$1: run reported trap $got"; else echo "FAIL cli_run_$1: got $got want $2"; fail=1; fi
}

# `run <source> -- <args…>` separates the compiler's source-path list from the program's argv. The
# target reads argv through the spec-defined std::os::args surface; a source-path leak would try to
# compile `--`/the value and fail before the target starts.
run_cli_args() { # name, want-status
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS cli_run_$1: no $src"; fail=1; return; }
  _e2e_exec "$CC" run "$src" -- "cli-arg-0" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "cli_run_$1" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   cli_run_$1: forwarded program argv"; else echo "FAIL cli_run_$1: got $got want $2"; fail=1; fi
}

# `std::os::args` must keep reading when one argument crosses its initial staging chunk. Generate the
# payload here so the fixture can assert exact length and bytes without storing a giant source literal.
run_cli_args_sized() { # name, argument-length, fill-byte, want-status, optional trailing argument
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS cli_run_$1: no $src"; fail=1; return; }
  long_arg="$(awk -v n="$2" -v c="$3" 'BEGIN { for (i = 0; i < n; i++) printf "%s", c }')"
  if [ "$#" -ge 5 ]; then
    _e2e_exec "$CC" run "$src" -- "$long_arg" "$5" >/dev/null 2>&1; got=$?
  else
    _e2e_exec "$CC" run "$src" -- "$long_arg" >/dev/null 2>&1; got=$?
  fi
  if _e2e_runtime_failure "cli_run_$1" "$got"; then return; fi
  if [ "$got" = "$4" ]; then echo "ok   cli_run_$1: complete argv across read chunk"; else echo "FAIL cli_run_$1: got $got want $4"; fail=1; fi
}

# `std::os::env` must keep reading when one VALUE crosses its staging boundary. The value is generated
# here (no giant source literal), and the fixture is compiled to its own binary so the measured program
# can be launched under `env -i`: the target's environment is then EXACTLY the one probe variable, so
# the verdict cannot depend on the environment of whoever runs the gate (a compile through `run` would
# have to inherit the ambient PATH/NIX_* the assembler and linker need).
run_env_sized() { # name, value-length, fill-byte, want-status
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  bin="$T/$1.bin"
  rm -f "$bin"
  "$CC" -o "$bin" "$src" >/dev/null 2>&1 || { echo "FAIL $1: compile"; fail=1; return; }
  [ -x "$bin" ] || { echo "FAIL $1: no artifact $bin"; fail=1; return; }
  env_value="$(awk -v n="$2" -v c="$3" 'BEGIN { for (i = 1; i < n; i++) printf "%s", c; printf "Z" }')"
  _e2e_exec env -i "ALATYR_ENV_PROBE=$env_value" "$bin" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "$1" "$got"; then return; fi
  if [ "$got" = "$4" ]; then echo "ok   $1: complete environment value across the staging boundary"; else echo "FAIL $1: got $got want $4"; fail=1; fi
}

# `std::os::env` under an EXPLICIT environment, so ordering, an `=` inside a value, an empty value and
# an absent name are all properties of the ROW rather than of whoever runs the gate. The entries are
# given literally, in order, after `<filler-count>` generated `ALATYR_FILL_<i>` entries of
# `<filler-bytes>` each: that is how a row puts a SMALL value past a staging boundary without a giant
# argv literal, and `<filler-count> 0` gives the same fixture its no-filler control. Same `env -i` and
# own-binary discipline as `run_env_sized`.
run_env_entries() { # name, filler-count, filler-bytes, want-status, entry…
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  bin="$T/$1.bin"
  rm -f "$bin"
  "$CC" -o "$bin" "$src" >/dev/null 2>&1 || { echo "FAIL $1: compile"; fail=1; return; }
  [ -x "$bin" ] || { echo "FAIL $1: no artifact $bin"; fail=1; return; }
  env_label="$1"; env_fill_n="$2"; env_fill_b="$3"; env_want="$4"
  shift 4
  env_pad="$(awk -v n="$env_fill_b" 'BEGIN { for (i = 0; i < n; i++) printf "F" }')"
  env_argv=()
  env_i=0
  while [ "$env_i" -lt "$env_fill_n" ]; do
    env_argv+=("ALATYR_FILL_$env_i=$env_pad")
    env_i=$((env_i + 1))
  done
  env_argv+=("$@")
  _e2e_exec env -i "${env_argv[@]}" "$bin" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "$env_label" "$got"; then return; fi
  if [ "$got" = "$env_want" ]; then
    echo "ok   $env_label: lookup matrix behind $env_fill_n x $env_fill_b filler bytes"
  else
    echo "FAIL $env_label: got $got want $env_want (filler $env_fill_n x $env_fill_b)"; fail=1
  fi
}

# `std::os::env` must never fold an allocator failure into `None`. The row runs the fixture under
# `env -i` with the probe variable PRESENT, so `None` would be a wrong answer about a variable that
# exists, and asserts BOTH the exit status and the runtime DIAGNOSTIC on stderr: a bare nonzero exit
# is also what the fixture's own "it answered None" code produces, so the status alone would accept
# the very outcome being ruled out. The needle is a row argument and is deliberately absent from the
# fixture's own comments.
run_env_loud() { # name, want-status, stderr-needle
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  bin="$T/$1.bin"; errf="$T/$1.err"
  rm -f "$bin" "$errf"
  "$CC" -o "$bin" "$src" >/dev/null 2>&1 || { echo "FAIL $1: compile"; fail=1; return; }
  [ -x "$bin" ] || { echo "FAIL $1: no artifact $bin"; fail=1; return; }
  _e2e_exec env -i "ALATYR_ENV_PROBE=present" "$bin" >/dev/null 2>"$errf"; got=$?
  if _e2e_runtime_failure "$1" "$got"; then return; fi
  if [ "$got" != "$2" ]; then echo "FAIL $1: got $got want $2"; fail=1; return; fi
  if grep -qF -- "$3" "$errf"; then
    echo "ok   $1: exhausted allocator is loud [$3] and exits $got"
  else
    echo "FAIL $1: exit $got but stderr does not contain [$3]"; fail=1
  fi
}

# FFI (spec 150 §FN-9, C-ABI foreign calls): link an Alatyr program `test/ffi/<name>.al` against a
# PURE-ARITHMETIC C stub `test/ffi/<name>.c` (no libc). The C stub compiles to an object (`cc -c`);
# the Alatyr program emits GAS ("$CC test/ffi/<name>.al" to stdout), assembles (`as`), and BOTH
# objects link with `ld` (the Alatyr program provides its own `_start` and exits via raw syscall, so
# no libc/crt is needed as long as the stub is pure arithmetic). Run the binary, check the exit code.
# x86_64-ONLY (the C ABI is arch-specific) — named `run_ffi`, so NOT matched by the sweeps' `^run
# [a-z]` grep. Requires `cc` (stdenv, in the nix devShell); if absent, SKIPS (an env gap is not a
# test failure).
run_ffi() { # name, want
  command -v cc >/dev/null 2>&1 || { echo "skip $1(ffi): cc absent"; return; }
  src="$E2E_TEST/ffi/$1.al"; cstub="$E2E_TEST/ffi/$1.c"
  [ -f "$src" ] || { echo "MISS $1(ffi): no $src"; fail=1; return; }
  [ -f "$cstub" ] || { echo "MISS $1(ffi): no $cstub"; fail=1; return; }
  cobj="$T/e2e_ffi_$1_c.o"; asm="$T/e2e_ffi_$1.s"
  alobj="$T/e2e_ffi_$1_al.o"; bin="$T/e2e_ffi_$1.bin"
  # -fno-stack-protector: the stubs link against NO libc, so a stack canary's `__stack_chk_fail` ref
  # would be an undefined symbol at `ld` (a struct-returning stub trips the canary on some toolchains).
  cc -fno-stack-protector -c -o "$cobj" "$cstub" >/dev/null 2>&1 || { echo "FAIL $1(ffi): cc -c"; fail=1; return; }
  "$CC" "$src" > "$asm" 2>/dev/null || { echo "FAIL $1(ffi): emit"; fail=1; return; }
  as "$asm" -o "$alobj" >/dev/null 2>&1 || { echo "FAIL $1(ffi): as"; fail=1; return; }
  ld "$alobj" "$cobj" -o "$bin" >/dev/null 2>&1 || { echo "FAIL $1(ffi): ld"; fail=1; return; }
  _e2e_exec "$bin" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "$1(ffi)" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   $1(ffi): $got"; else echo "FAIL $1(ffi): got $got want $2"; fail=1; fi
}

# MOD-9 (Modules §7.5 / Manifest appendix §3.5) — manifest-driven foreign-library LINKING via a
# package's `libs`/`linker_flags`. `run_link`: a package that opts a library into DYNAMIC linking
# (`Lib(name=…, link=LinkMode.dynamic)`) → the toolchain links it with `cc -nostartfiles <obj> -o
# <out> -l<name>` (dynamic PIE, keeps the program's own `_start`); the committed `test/link/<name>/`
# {package.al,src/main.al} call libm `sqrt`. `run_link_static`: the HERMETIC-STATIC default — a C stub is
# compiled to a LOCAL `.a` archive and absorbed by `ld -static <obj> -o <out> -L<dir> -l<name>` (this
# nix env has no system static libs on cc's default path); the package.al is GENERATED with the
# archive's absolute dir (machine-specific → gitignored). x86_64-only. SKIPS when cc / ar is absent
# (an env gap is not a test failure). `run_link*` is NOT matched by the sweeps' `^run [a-z]` grep.
run_link() { # name, want   (DYNAMIC: committed package.al, -l<name> via cc)
  command -v cc >/dev/null 2>&1 || { echo "skip $1(link): cc absent"; return; }
  pkg="$(_fixture_tree link)/$1/package.al"
  [ -f "$pkg" ] || { echo "MISS $1(link): no $pkg"; fail=1; return; }
  "$CC" build "$pkg" >/dev/null 2>&1 || { echo "FAIL $1(link): build"; fail=1; return; }
  bin="$(_fixture_tree link)/$1/target/debug/$1"
  [ -x "$bin" ] || { echo "FAIL $1(link): no artifact $bin"; fail=1; return; }
  _e2e_exec "$bin" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "$1(link)" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   $1(link): $got"; else echo "FAIL $1(link): got $got want $2"; fail=1; fi
}

run_link_static() { # name, want   (STATIC: local .a archive absorbed by ld -static -L<dir>)
  command -v cc >/dev/null 2>&1 && command -v ar >/dev/null 2>&1 || { echo "skip $1(link-static): cc/ar absent"; return; }
  d="$(_fixture_tree link)/$1"
  [ -f "$d/stub.c" ] || { echo "MISS $1(link-static): no $d/stub.c"; fail=1; return; }
  [ -f "$d/src/main.al" ] || { echo "MISS $1(link-static): no $d/src/main.al"; fail=1; return; }
  cc -fno-stack-protector -c -o "$d/stub.o" "$d/stub.c" >/dev/null 2>&1 || { echo "FAIL $1(link-static): cc -c"; fail=1; return; }
  ar rcs "$d/libstub.a" "$d/stub.o" >/dev/null 2>&1 || { echo "FAIL $1(link-static): ar"; fail=1; return; }
  # package.al carries the archive's ABSOLUTE dir (machine-specific) — generated here, gitignored.
  cat > "$d/package.al" <<EOF
app := Package(
    version = "0.1.0",
    target_dir = "target",
    libs = [
        Lib(name = "stub"),
    ],
    linker_flags = ["-L$d"],
    targets = [
        Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "$1"),
    ]
)
EOF
  "$CC" build "$d/package.al" >/dev/null 2>&1 || { echo "FAIL $1(link-static): build"; fail=1; return; }
  bin="$d/target/debug/$1"
  [ -x "$bin" ] || { echo "FAIL $1(link-static): no artifact $bin"; fail=1; return; }
  _e2e_exec "$bin" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "$1(link-static)" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   $1(link-static): $got"; else echo "FAIL $1(link-static): got $got want $2"; fail=1; fi
}

# Tooling §2.2 / Manifest §3.2 — non-executable package artifacts. `object` stops after `as`;
# `static_lib` archives that same deterministic object with `ar`. Both artifacts must retain the
# public API plus its private transitive helper, omit the package's private `main`, keep private code
# and immutable table storage local/read-only, and link an external Alatyr consumer through the exact
# module-qualified public symbol.
run_library_target() { # package name, kind, expected exit
  command -v as >/dev/null 2>&1 && command -v ld >/dev/null 2>&1 && command -v nm >/dev/null 2>&1 && command -v readelf >/dev/null 2>&1 || { echo "skip $1($2): as/ld/nm/readelf absent"; return; }
  if [ "$2" = "static_lib" ]; then
    command -v ar >/dev/null 2>&1 || { echo "skip $1($2): ar absent"; return; }
  fi
  _lt="$(_fixture_tree link)/$1"
  if [ "$2" = "static_lib" ]; then artifact="$_lt/target/debug/libanswer.a"; else artifact="$_lt/target/debug/libanswer.o"; fi
  pkg="$_lt/package.al"
  "$CC" build "$pkg" >/dev/null 2>&1 || { echo "FAIL $1($2): build"; fail=1; return; }
  [ -f "$artifact" ] || { echo "FAIL $1($2): no artifact $artifact"; fail=1; return; }
  nm "$artifact" 2>/dev/null | grep -qE ' T codec__answer$' || { echo "FAIL $1($2): public API symbol missing"; fail=1; return; }
  nm "$artifact" 2>/dev/null | grep -qE ' t codec__helper$' || { echo "FAIL $1($2): private text helper is not local"; fail=1; return; }
  nm "$artifact" 2>/dev/null | grep -qE ' t codec__leaf$' || { echo "FAIL $1($2): private scalar-leaf helper is not local"; fail=1; return; }
  nm "$artifact" 2>/dev/null | grep -qE ' r codec__TABLE$' || { echo "FAIL $1($2): immutable private table is not local read-only data"; fail=1; return; }
  if nm -g "$artifact" 2>/dev/null | grep -qE ' codec__(helper|leaf|TABLE)$'; then
    echo "FAIL $1($2): private implementation symbol leaked globally"; fail=1; return
  fi
  readelf -sW "$artifact" 2>/dev/null | grep -qE 'LOCAL.*codec__helper$' || { echo "FAIL $1($2): helper ELF binding is not local"; fail=1; return; }
  readelf -sW "$artifact" 2>/dev/null | grep -qE 'LOCAL.*codec__leaf$' || { echo "FAIL $1($2): scalar-leaf ELF binding is not local"; fail=1; return; }
  readelf -sW "$artifact" 2>/dev/null | grep -qE 'LOCAL.*codec__TABLE$' || { echo "FAIL $1($2): table ELF binding is not local"; fail=1; return; }
  if nm "$artifact" 2>/dev/null | grep -qE ' T codec__main$'; then
    echo "FAIL $1($2): executable main leaked into library artifact"; fail=1; return
  fi
  consumer="$E2E_TEST/link/library_consumer.al"
  gas="$T/e2e_$1_consumer.s"
  obj="$T/e2e_$1_consumer.o"
  bin="$T/e2e_$1_consumer.bin"
  "$CC" "$consumer" > "$gas" 2>/dev/null || { echo "FAIL $1($2): consumer emit"; fail=1; return; }
  as "$gas" -o "$obj" >/dev/null 2>&1 || { echo "FAIL $1($2): consumer assemble"; fail=1; return; }
  ld "$obj" "$artifact" -o "$bin" >/dev/null 2>&1 || { echo "FAIL $1($2): consumer link"; fail=1; return; }
  _e2e_exec "$bin" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "$1($2)" "$got"; then return; fi
  if [ "$got" = "$3" ]; then echo "ok   $1($2): $got"; else echo "FAIL $1($2): got $got want $3"; fail=1; fi
}

# TOOL-5 production boundary — the normal build may parse @test declarations but must not emit their
# bodies. The dedicated `test` path is exercised by the native_test_runner checks below; this probe
# locks the complementary nm surface on a production executable.
production_test_dce() {
  src="$E2E_TEST/package/tool5_contract/src/main.al"
  out="$T/e2e_tool5_production"
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL production_test_dce: build"; fail=1; return; }
  if nm "$out" 2>/dev/null | grep -qE '__test|test[0-9]'; then
    echo "FAIL production_test_dce: @test body leaked into executable"; fail=1
  else
    echo "ok   production_test_dce: production executable omits @test bodies"
  fi
}

# Production reachability for bodyless @abi(syscall) declarations: a retained API call keeps its
# private local trampoline in both the inspectable object and the static archive, while a declaration
# referenced only by an @test body is absent from both. The dedicated test artifact must still link
# and run the test-only syscall, proving TOOL-5 roots retain its kind-4 declaration.
abi_reachability_dce() {
  p="$(_fixture_tree package)/abi_reachability"
archive="$p/target/debug/libabi-reachability.a"
  object="$archive.o"
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL abi_reachability_dce: build"; fail=1; return; }
  for artifact in "$object" "$archive"; do
    [ -f "$artifact" ] || { echo "FAIL abi_reachability_dce: missing $artifact"; fail=1; continue; }
    nm "$artifact" 2>/dev/null | grep -qE ' t std__os__sys_mmap$' || { echo "FAIL abi_reachability_dce: retained qualified @abi is missing or not local in $artifact"; fail=1; }
    if nm -g "$artifact" 2>/dev/null | grep -qE ' std__os__sys_mmap$'; then
      echo "FAIL abi_reachability_dce: private retained @abi leaked globally into $artifact"
      fail=1
    fi
    if nm "$artifact" 2>/dev/null | grep -qE ' [Tt] main__sys_mmap$'; then
      echo "FAIL abi_reachability_dce: test-only @abi leaked into $artifact"
      fail=1
    else
      echo "ok   abi_reachability_dce: test-only @abi omitted from $(basename "$artifact")"
    fi
  done
  report_file="$T/abi_reachability.test.out"
  _e2e_exec_capture_combined "$report_file" "$CC" test -k "$p/package.al"; got=$?
  report="$(<"$report_file")"
  if _e2e_runtime_failure "abi_reachability_dce(test)" "$got"; then return; fi
  if [ "$got" = 0 ] && case "$report" in *"test test-only abi remains in dedicated test artifact: ok"*) true ;; *) false ;; esac; then
    echo "ok   abi_reachability_dce: dedicated test retains and runs test-only @abi"
  else
    echo "FAIL abi_reachability_dce: test rc=$got output=$report"
    fail=1
  fi
}

# Proposal #11 / Tooling §2.2 — a static library's root set is the package's public API, not every
# `pub` helper in the injected `base`/`alloc`/`std` modules. The fixture's excluded `main` calls
# `std::io::print`; the archive must still contain exactly one text symbol, `lib__go`.
library_dce_scope() {
  p="$(_fixture_tree package)/library_dce_scope"
archive="$p/target/debug/library-dce-scope.a"
  ( cd "$p" && "$CC" check package.al ) >/dev/null 2>&1 || { echo "FAIL library_dce_scope: check"; fail=1; return; }
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL library_dce_scope: build"; fail=1; return; }
  [ -f "$archive" ] || { echo "FAIL library_dce_scope: missing archive"; fail=1; return; }
  nm_out="$(nm "$archive" 2>/dev/null)" || { echo "FAIL library_dce_scope: nm"; fail=1; return; }
  text_symbols="$(printf '%s\n' "$nm_out" | awk '$2 == "T" { print $3 }')"
  text_count="$(printf '%s\n' "$text_symbols" | awk 'NF { n++ } END { print n + 0 }')"
  if [ "$text_count" = 1 ] && [ "$text_symbols" = "lib__go" ]; then
    echo "ok   library_dce_scope: 1/1 text symbol (lib__go)"
  else
    echo "FAIL library_dce_scope: got $text_count text symbols: $text_symbols"
    fail=1
  fi
}

# #801: a package of 300 module files. The driver sorts the discovered module paths, and the sort
# collected them into two 256-entry arrays and dropped every path past the 256th: `main.al` sorts after
# `m000.al`..`m299.al`, so it was lost and the package did not build. The package is generated here
# (300 one-line modules would be noise in test/): `mNNN::answer()` returns NNN, main calls the first,
# the middle and the last. Parent: the build failed.
many_modules_package() {
  p="$T/many_modules"
  rm -rf "$p"; mkdir -p "$p/src"
  sed 's/output = "flat-modules"/output = "many-modules"/' "$E2E_TEST/package/flat_modules/package.al" > "$p/package.al"
  for i in $(seq 0 299); do
    printf 'pub answer := fn() -> u64 {\n  return %d\n}\n' "$i" > "$p/src/m$(printf '%03d' "$i").al"
  done
  printf 'main := fn() -> u64 {\n  return m000::answer() + m150::answer() + m299::answer() - 407\n}\n' > "$p/src/main.al"
  _e2e_exec_in "$p" "$CC" run package.al >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure many_modules_package "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   many_modules_package: 300 modules, run 42"; else echo "FAIL many_modules_package: run got $got want 42"; fail=1; fi
}

# (WASM→WAT): emit `test/<name>.al` to WAT, assemble with wat2wasm (structural + type
# validation), run under wasmtime, check the exit code. Requires wat2wasm + wasmtime (flake
# devShell); if either is absent this SKIPS (an env gap is not a test failure) but says so.
run_wat() { # name, want
  command -v wat2wasm >/dev/null 2>&1 && command -v wasmtime >/dev/null 2>&1 || { echo "skip $1: wat2wasm/wasmtime absent"; return; }
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  wat="$T/e2e_$1.wat"; wasm="$T/e2e_$1.wasm"
  "$CC" wat "$src" > "$wat" 2>/dev/null || { echo "FAIL $1(wat): emit"; fail=1; return; }
  wat2wasm "$wat" -o "$wasm" 2>/dev/null || { echo "FAIL $1(wat): wat2wasm"; fail=1; return; }
  _e2e_exec wasmtime "$wasm" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "$1(wat)" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   $1(wat): $got"; else echo "FAIL $1(wat): got $got want $2"; fail=1; fi
}

# WASM print: emit to WAT, run under wasmtime, check BOTH captured stdout and exit code
# (a print program's output is its point). want-out uses $'\n' for newlines. Soft-skips.
run_wat_out() { # name, want-out, want-exit
  command -v wat2wasm >/dev/null 2>&1 && command -v wasmtime >/dev/null 2>&1 || { echo "skip $1: wat2wasm/wasmtime absent"; return; }
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  wat="$T/e2e_$1.wat"; wasm="$T/e2e_$1.wasm"
  "$CC" wat "$src" > "$wat" 2>/dev/null || { echo "FAIL $1(wat-out): emit"; fail=1; return; }
  wat2wasm "$wat" -o "$wasm" 2>/dev/null || { echo "FAIL $1(wat-out): wat2wasm"; fail=1; return; }
  _e2e_exec_capture "$T/e2e_$1.wat.stdout" wasmtime "$wasm" 2>/dev/null; ec=$?
  got="$(<"$T/e2e_$1.wat.stdout")"
  if _e2e_runtime_failure "$1(wat-out)" "$ec"; then return; fi
  if [ "$got" = "$2" ] && [ "$ec" = "$3" ]; then echo "ok   $1(wat-out): out+exit"; else echo "FAIL $1(wat-out): out=[$got] exit=$ec want=[$2]/$3"; fail=1; fi
}

# MOD §6.3/§7.2 (WAT @export/@extern): emit `test/<name>.al` to WAT, assert wat2wasm ACCEPTS it
# (the module is structurally valid) AND that the emitted WAT contains the fixed string $2 (the
# `(export "…"` entry or the `(import "env" "…"` FFI import). Does NOT run it — an @extern's host
# import is unsatisfied under wasmtime, so this checks emission fidelity, not execution. Soft-skips
# when wat2wasm is absent (checks nothing but the emit then).
check_wat_has() { # name, needle
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  wat="$T/e2e_$1.wat"
  "$CC" wat "$src" > "$wat" 2>/dev/null || { echo "FAIL $1(wat-has): emit"; fail=1; return; }
  if ! grep -qF "$2" "$wat"; then echo "FAIL $1(wat-has): missing [$2]"; fail=1; return; fi
  if command -v wat2wasm >/dev/null 2>&1; then
    wat2wasm "$wat" -o "$T/e2e_$1.wasm" 2>/dev/null || { echo "FAIL $1(wat-has): wat2wasm rejected a valid module"; fail=1; return; }
  fi
  echo "ok   $1(wat-has): [$2]"
}

# Control Flow §5.4 / #673 — an OR-pattern arm's body is emitted once per ALTERNATIVE, and a
# `.rodata` cell is a DEFINITION, so N alternatives defined ONE `.Lstr<m>_<n>` N times and `as`
# refused the object while `check` still said rc 0. Read the emitted x86_64 GAS, not only the exit
# code, because the walk can be wrong in two directions that fail at two different tools and a
# plain `run` row reports both as "compile/link": too many definitions is an ASSEMBLER refusal
# (the defect), while de-duplicating too eagerly drops a cell the text still references and is a
# LINKER undefined symbol (the over-fire). Asserting the text says which one happened, and names
# the label it happened on.
#
# The invariant asserted is exactly the one `as` + `ld` need: every `.Lstr`/`.Lflt` cell is defined
# AT MOST once, and every such label the text references is defined AT LEAST once. It quotes no
# literal text, so no wording in the fixture's own comments can satisfy it. Then build, run, and
# check BOTH stdout and the exit code — a print program's output is the point of the shared body.
check_arm_rodata_labels() { # name, want-out, want-exit
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  asm="$T/e2e_$1_rodata.s"; defs="$T/e2e_$1_rodata.defs"; refs="$T/e2e_$1_rodata.refs"
  "$CC" "$src" > "$asm" 2>/dev/null || { echo "FAIL $1(rodata-labels): emit"; fail=1; return; }
  dup="$(grep -oE '^\.L(str|flt)[0-9_]+:' "$asm" | sort | uniq -d | tr -d ':' | tr '\n' ' ')"
  if [ -n "$dup" ]; then
    echo "FAIL $1(rodata-labels): defined more than once: $dup"; fail=1; return
  fi
  grep -oE '^\.L(str|flt)[0-9_]+'  "$asm" | sort -u > "$defs"
  grep -oE  '\.L(str|flt)[0-9_]+'  "$asm" | sort -u > "$refs"
  undef="$(comm -13 "$defs" "$refs" | tr '\n' ' ')"
  if [ -n "$undef" ]; then
    echo "FAIL $1(rodata-labels): referenced but never defined: $undef"; fail=1; return
  fi
  out="$T/e2e_$1_rodata.out"; gotout="$T/e2e_$1_rodata.stdout"
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL $1(rodata-labels): compile/link"; fail=1; return; }
  _e2e_exec_capture "$gotout" "$out" 2>/dev/null; got=$?
  if _e2e_runtime_failure "$1(rodata-labels)" "$got"; then return; fi
  text="$(<"$gotout")"
  if [ "$text" = "$2" ] && [ "$got" = "$3" ]; then
    echo "ok   $1(rodata-labels): $(wc -l < "$defs") cell(s), each defined once; out+exit"
  else
    echo "FAIL $1(rodata-labels): out=[$text] exit=$got want=[$2]/$3"; fail=1
  fi
}

# backend emission must be reproducible even when the AST arena moves between
# processes. Loop/control-flow labels are an implementation detail, but pointer-derived names make
# byte comparison (and any future content-addressed cache) meaningless. Run both a While and a Loop
# shape twice for each affected backend and require byte-identical output.
check_backend_determinism() {
  for backend in riscv64 wat; do
    for name in wasm_loop_sum loop_expr_labels; do
      src="$E2E_TEST/$name.al"
      a="$T/determinism_${backend}_${name}.a"
      b="$T/determinism_${backend}_${name}.b"
      [ -f "$src" ] || { echo "MISS $name: no $src"; fail=1; continue; }
      "$CC" "$backend" "$src" > "$a" 2>/dev/null || { echo "FAIL $backend/$name: first emit"; fail=1; continue; }
      "$CC" "$backend" "$src" > "$b" 2>/dev/null || { echo "FAIL $backend/$name: second emit"; fail=1; continue; }
      if cmp -s "$a" "$b"; then
        echo "ok   $backend/$name: deterministic emit"
      else
        echo "FAIL $backend/$name: nondeterministic emit"
        fail=1
      fi
    done
  done
}

# #814 — a program's SIZE is not a limit. `compile_files_mode` used to reserve 56 bytes per source byte
# (decl vector 8, enum-name table 16, struct-literal table 32) inside one 512 MiB arena, so ~7 MB of
# source aborted with `rt: arena overflow (bump past cap)` — which is how the frozen seed stopped being
# able to build the compiler's own next tree. The two PASS-1 tables are now sized from PASS 1's own
# counts. The source is generated (8 MB of comment lines plus a one-line `main`), so the corpus
# manifest gains no row. On the parent compiler this build exits 1 with the arena overflow.
check_large_source() {
  local d="$T/large_source" rc
  mkdir -p "$d"
  awk 'BEGIN { for (i = 0; i < 90000; i++) printf "## filler line %d: the compile arena used to reserve 56 bytes for every source byte.....\n", i; print "main := fn() -> u64 { 42 }" }' > "$d/big.al"
  "$CC" -o "$d/big" "$d/big.al" > "$d/build.log" 2>&1; rc=$?
  if [ "$rc" != 0 ]; then echo "FAIL large_source: an 8 MB program did not build (rc=$rc): $(head -c 120 "$d/build.log")"; fail=1; return; fi
  _e2e_exec "$d/big" >/dev/null 2>&1; rc=$?
  if [ "$rc" = 42 ]; then echo "ok   large_source: an 8 MB program builds and runs to 42"
  else echo "FAIL large_source: ran to $rc, want 42"; fail=1; fi
}

# `docs/ir.md` slice 0a — the shared IR's dev verb (D5: a CLI verb listed in `alatyr help`, never an
# environment switch). Inert by construction: nothing is lowered through the IR, so these checks read
# only the verb's own output. The self-test builds and prints IR by hand and plants one violation per
# verifier rule (V1–V10); a verifier that refused nothing would fail it. The report checks read an
# EXISTING corpus program, so the corpus manifest gains no row. On the parent compiler `ir` is an
# unknown argument (rc 40, no stdout), so every check below fails there.
# docs/ir-slice-1.md §2 (slice 1b): the builder builds and verifies real programs. The eight golden builds
# of `ir --self-test` (src/ir/golden.al: arithmetic and its traps, logic, control flow, shifts, calls,
# literal-only folding (1c), syscall trampolines and pointer scalars (2a, docs/ir-slice-2.md), struct locals
# (3a, docs/ir-slice-3.md), pointer places (3b), refusals) compare the verb's whole report with a reviewed text; their programs live in the compiler,
# not under test/, so the corpus manifest gains no row. NotYet names the first construct outside the
# subset with its location, and a refused function falls back (nothing is emitted from the IR yet).
check_ir_build() {
  local out="$T/ir_golden.out" rep="$T/ir_build.out" rc g ok=1
  "$CC" ir --self-test > "$out" 2>&1; rc=$?
  for g in ig_arith ig_logic ig_flow ig_shift ig_call ig_litfold ig_sys ig_agg ig_place ig_aggret ig_aggwhy ig_notyet ig_callwhy ig_asgwhy; do
    grep -q "^ok   golden $g: " "$out" || ok=0
  done
  if [ "$rc" = 0 ] && [ "$ok" = 1 ] && [ "$(grep -c '^ok   golden ' "$out")" = 14 ]; then
    echo "ok   ir golden builds: 14 programs built, verified and printed exactly as reviewed"
  else
    echo "FAIL ir golden builds: rc=$rc"; grep -E '^(FAIL|ok   golden)' "$out" | head -15 | sed 's/^/     /'; fail=1
  fi
  ## A struct LOCAL builds since slice 3a; a struct PARAMETER (read through the address the caller
  ## passed) and a struct ARGUMENT (the address of a caller-owned copy) since 3d step 1.
  "$CC" ir "$E2E_TEST/wasm_struct_param.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -q '^fn wasm_struct_param::sum Built$' "$rep" && grep -q '^fn wasm_struct_param::main Built$' "$rep" && grep -q 'verify_failed=0$' "$rep"; then
    echo "ok   ir wasm_struct_param: a struct parameter and a struct argument build (slice 3d step 1)"
  else echo "FAIL ir wasm_struct_param: rc=$rc"; fail=1; fi
  ## #973: an `if` in value position gives its own recorded type to its branches, so a bare literal
  ## branch no longer refuses. This asserts the function is BUILT, not merely that it runs: the wrong
  ## value lived in the FALLBACK, so a row that only checked the exit code would pass again the moment
  ## the gap reopened on a backend whose legacy path happens to answer right.
  "$CC" ir "$E2E_TEST/issue973_if_branch_context.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -q '^fn issue973_if_branch_context::g13 Built$' "$rep" \
     && grep -q '^fn issue973_if_branch_context::g17 Built$' "$rep" \
     && grep -q 'verify_failed=0$' "$rep"; then
    echo "ok   ir issue973_if_branch_context: the if-in-argument function builds through the IR (no fallback)"
  else echo "FAIL ir issue973_if_branch_context: rc=$rc"; grep -E 'NotYet|verify_failed' "$rep" | head -4 | sed 's/^/     /'; fail=1; fi
  ## #977: a struct literal's field types are the context of its arguments, as a call's parameters and an
  ## enum payload's types already were. `sema_gaps=0` is asserted by name: a literal left `VcLit` inside
  ## a field is exactly what made the function fall back, and the fallback is where the value went wrong.
  "$CC" ir "$E2E_TEST/issue977_struct_lit_field_ctx.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -q '^fn issue977_struct_lit_field_ctx::g13 Built$' "$rep" \
     && grep -q 'sema_gaps=0 verify_failed=0$' "$rep"; then
    echo "ok   ir issue977_struct_lit_field_ctx: the struct-literal field literal builds through the IR, no sema gap"
  else echo "FAIL ir issue977_struct_lit_field_ctx: rc=$rc"; grep -E 'NotYet|sema_gaps|verify_failed' "$rep" | head -4 | sed 's/^/     /'; fail=1; fi
  ## #1861: `bytes(s)` is the `[u8]` view of the `str`'s own pair (Stdlib appendix §3.6). The program runs
  ## to its value on the legacy path too, so only Built proves the IR took it: on the parent each of the
  ## three functions was refused at its `bytes` call.
  "$CC" ir "$E2E_TEST/ir_bytes_view.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -q '^fn ir_bytes_view::count_in Built$' "$rep" \
     && grep -q '^fn ir_bytes_view::raw_sum Built$' "$rep" \
     && grep -q '^fn ir_bytes_view::lit_len Built$' "$rep" \
     && grep -q 'verify_failed=0$' "$rep"; then
    echo "ok   ir ir_bytes_view: a bytes(s) view, bound, read and passed, builds through the IR"
  else echo "FAIL ir ir_bytes_view: rc=$rc"; grep -E 'NotYet|verify_failed' "$rep" | head -4 | sed 's/^/     /'; fail=1; fi
  ## #1626/#1632: an array parameter holds an address whatever its direction. Since #1632 the AST keeps
  ## the direction: an element write through an `in` one is refused by the checker (Memory §3.1/§3.4,
  ## test/reject_issue1632_in_array_elem_write.al), and one through an `out` / `in out` one is the
  ## caller's place (Functions §2.1), so the builder builds it. Before #1632 it refused every such write
  ## (`put_io` was NotYet at its store), because it could not tell the `in` case apart. Written here,
  ## not under test/, so the corpus manifest gains no row.
  local wd="$T/ir1626_write"; mkdir -p "$wd"
  cat > "$wd/ir1626_write.al" <<'EOF'
rd := fn(xs : [u64; 3]) -> u64 { xs[0] + xs[2] }
put_io := fn(in out xs : [u64; 3]) {
  xs[1] = 30
}
main := fn() -> u8 {
  mut a : [u64; 3] = [2, 0, 10]
  put_io(a)
  u8(rd(a) + a[1])
}
EOF
  "$CC" ir "$wd/ir1626_write.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -q '^fn ir1626_write::rd Built$' "$rep" \
     && grep -q '^fn ir1626_write::put_io Built$' "$rep" && grep -q '^fn ir1626_write::main Built$' "$rep"; then
    echo "ok   ir #1626 array-param write: reads build, an element write through an in out parameter builds (#1632)"
  else echo "FAIL ir #1626 array-param write: rc=$rc"; grep -E '^fn ' "$rep" | head -6 | sed 's/^/     /'; fail=1; fi
  ## #1641's second review (B1, N1, N2): a fixed-array parameter function reached by a call the source
  ## does not write — the driver's index desugar (`w[0] = v`, `w[v]`, `w[a..b]`), a `@convert` (`W(v)`),
  ## or a function VALUE called wherever it travels — is held to legacy on every target, and `alatyr ir`
  ## says so beside its verdict. Measured on `f1d31328`: the first four were IR-built behind a legacy
  ## caller and answered 139 on aarch64 and riscv64. Each route is its own function, so one route
  ## losing its hold turns this check red even while the runtime fixtures trap on an earlier one. `rd`,
  ## reached only by a direct call, keeps the per-target rule.
  local wa="$T/ir1641_hold"; mkdir -p "$wa"
  cat > "$wa/ir1641_hold.al" <<'EOF'
W := struct { k : u64 }
S := struct { tag : u64, arr : [u64; 3] }
index_set := fn(w : W, i : u64, xs : [u64; 3]) -> u64 { w.k + i + xs[0] }
at := fn(w : W, xs : [u64; 3]) -> u64 { w.k + xs[0] }
index_range := fn(w : W, xs : [u64; 3], ys : [u64; 3]) -> u64 { w.k + xs[0] + ys[0] }
to_w := @convert fn(xs : [u64; 3]) -> W { W(k = xs[0]) }
fv := fn(xs : [u64; 3]) -> u64 { xs[1] }
take := fn(f : fn([u64; 3]) -> u64) -> u64 { 0 }
rd := fn(xs : [u64; 3]) -> u64 { xs[2] }
main := fn() -> u8 {
  s := S(tag = 1, arr = [0, 4, 2])
  u8(rd(s.arr) + take(fv))
}
EOF
  "$CC" ir "$wa/ir1641_hold.al" > "$rep" 2>/dev/null; rc=$?
  local held=0 h
  for h in index_set at index_range to_w fv; do
    grep -q "^## ir1641_hold::$h: held to legacy on every target " "$rep" && held=$((held + 1))
  done
  if [ "$rc" = 0 ] && [ "$held" = 5 ] && grep -q '^## ir1641_hold::rd: IR-selected on a target only when every caller is ' "$rep" \
     && grep -q '^fn ir1641_hold::rd Built$' "$rep"; then
    echo "ok   ir #1641 array-param holds: index desugar, @convert and function value held; a direct callee keeps the per-target rule"
  else echo "FAIL ir #1641 array-param holds: rc=$rc held=$held/5"; grep -E '^## ir1641_hold::' "$rep" | head -8 | sed 's/^/     /'; fail=1; fi
  ## #1577: a declaration whose `when` guard folds false is absent, so a name declared as `when`
  ## alternatives has one declaration on the target, in the builder's pick and in sema's record alike.
  ## On the parent both readers refused at the name read and fell back to the legacy emitter.
  "$CC" ir "$E2E_TEST/issue1577_when_const_pair.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -q '^fn issue1577_when_const_pair::k Built$' "$rep" \
     && grep -q '^fn issue1577_when_const_pair::j Built$' "$rep" \
     && grep -q 'sema_gaps=0 verify_failed=0$' "$rep"; then
    echo "ok   ir issue1577_when_const_pair: a module const read through its target's when alternative builds"
  else echo "FAIL ir issue1577_when_const_pair: rc=$rc"; grep -E 'NotYet|sema_gaps|verify_failed' "$rep" | head -4 | sed 's/^/     /'; fail=1; fi
  ## #1577, the qualified read: `std::sysno::MMAP` names a two-row library table. The `ir` verb now folds
  ## the guards before the prune, as the twins do, so the path is rewritten to its one row and kept.
  ## Inline, not a corpus fixture: wasm has no sysno row, so the program has no target-neutral result.
  ## A read through a root alias (`sysno := std::sysno`) is refused with or without `when`: #1667.
  local q="$T/ir_issue1577_sysno.al"
  cat > "$q" <<'EOF'
mm := fn() -> usize { std::sysno::MMAP }
mu := fn() -> usize { std::sysno::MUNMAP }
main := fn() -> u64 { if mm() == 9 and mu() == 11 { return 42 } 1 }
EOF
  "$CC" ir "$q" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -q '^fn ir_issue1577_sysno::mm Built$' "$rep" \
     && grep -q '^fn ir_issue1577_sysno::mu Built$' "$rep" \
     && grep -q '^  %0 = const.u i64 9$' "$rep" && grep -q 'sema_gaps=0 verify_failed=0$' "$rep"; then
    echo "ok   ir issue1577 std::sysno::MMAP: a qualified read of a two-row table builds as its x86_64 row"
  else echo "FAIL ir issue1577 std::sysno::MMAP: rc=$rc"; grep -E 'NotYet|sema_gaps|verify_failed' "$rep" | head -4 | sed 's/^/     /'; fail=1; fi
  ## #1576 / #1676: the parser decodes `\u{E9}` as the letter `u` and four plain bytes, and accepts an
  ## escape Grammar §2.4 does not list (`\q`) as its byte, so the builder refuses a `str` literal with
  ## either, at the literal; building it would turn the twins' StrLit trap (#1184) into that wrong length.
  ## Every escape §2.4 lists builds. Inline, not a corpus fixture: the program's answer is the wrong one
  ## until #1676 is fixed. On `271a7116` all three functions were Built.
  local se="$T/ir_str_escape.al"
  cat > "$se" <<'EOF'
u_esc := fn() -> usize {
  s := "\u{E9}"
  s.len
}
q_esc := fn() -> usize {
  s := "a\qb"
  s.len
}
ok_esc := fn() -> usize {
  s := "\x41\n\t\r\0\\\'\"é"
  s.len
}
main := fn() -> usize { u_esc() + q_esc() + ok_esc() }
EOF
  "$CC" ir "$se" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -qE '^fn ir_str_escape::u_esc NotYet\(.*ir_str_escape\.al:2:9\)$' "$rep" \
     && grep -qE '^fn ir_str_escape::q_esc NotYet\(.*ir_str_escape\.al:6:9\)$' "$rep" \
     && grep -q '^fn ir_str_escape::ok_esc Built$' "$rep" && grep -q 'verify_failed=0$' "$rep"; then
    echo "ok   ir #1676 str escapes: a literal with \\u{…} or an unlisted escape refuses at the literal; the listed ones build"
  else echo "FAIL ir #1676 str escapes: rc=$rc"; grep -E '^fn ir_str_escape::' "$rep" | head -4 | sed 's/^/     /'; fail=1; fi
  ## #1723: `deref(p)` read whole. A pointee the operand's declaration spells, an enum in the shared layout
  ## or a struct laid out one word per field (IR-37: narrow fields too, `word`, and a narrow field written
  ## through the pointer, `fieldw`), is built. The parent refused it as a bare `expr Deref`. Every other
  ## cause names its own refusal: a byte-layout or `@packed` struct (`tier`, `packed`), an enum the
  ## builder does not lay out (a `str` component), a scalar narrower than a word. IR-38 (#1786): a pointer
  ## with no spelled type (a payload binding) takes the pointee sema recorded for the `deref` node, so
  ## `recorded` is built. IR-39 (#1786): a struct with an enum field of scalar components (`nested`) is
  ## built; a sub-word scalar inside a nested struct (`nestn`), an enum field whose payload is an
  ## aggregate (`nestagg`) and a by-value parameter with a signed narrow field beside an aggregate one
  ## (`pn`) each name their own refusal.
  local dw="$T/ir_deref_why.al"
  cat > "$dw" <<'EOF'
P := struct { a : u64, b : [u8; 2] }
U := enum { A(str), B }
Q := enum { A, B(u64) }
tier := fn(p : ptr(P)) -> u64 {
  v : P = deref(p)
  v.a
}
unlaid := fn(p : ptr(U)) -> u64 {
  match deref(p) { U.A(s) => { return 1 }; U.B => { return 2 } }
}
recorded := fn(o : Option(ptr(Q))) -> u64 {
  match o {
    Some(q) => { match deref(q) { Q.A => { return 1 }; Q.B(x) => { return x } } }
    None => { return 0 }
  }
}
narrow := fn(p : ptr(u8)) -> u8 { deref(p) }
whole := fn(p : ptr(Q)) -> u64 {
  match deref(p) { Q.A => { return 1 }; Q.B(x) => { return x } }
}
W := struct { a : u64, b : u8 }
word := fn(p : ptr(W)) -> u64 {
  v : W = deref(p)
  v.a
}
M := struct { a : u64, q : Q }
nested := fn(p : ptr(M)) -> u64 {
  v : M = deref(p)
  v.a
}
K := @packed struct { a : u8, b : u16 }
packed := fn(p : ptr(K)) -> u64 { v : K = deref(p); 0 }
fieldw := fn(p : ptr(mut W)) { p.b = 7 }
I8 := struct { q : u8, r : u64 }
N := struct { a : u64, i : I8 }
nestn := fn(p : ptr(N)) -> u64 {
  v : N = deref(p)
  v.a
}
V := struct { x : u64 }
G := struct { a : u64, o : Option(V) }
nestagg := fn(p : ptr(G)) -> u64 {
  v : G = deref(p)
  v.a
}
SN := struct { k : i8, q : Q }
pn := fn(s : SN) -> u64 { 0 }
main := fn() -> u64 { 0 }
EOF
  "$CC" ir "$dw" > "$rep" 2>/dev/null; rc=$?
  ## #1998: `tier` reads a BYTE-tier pointee whole, a copy of its §6.1 image, so it is built; `packed` stays refused.
  if [ "$rc" = 0 ] && grep -q '^fn ir_deref_why::tier Built$' "$rep" \
     && grep -q '^fn ir_deref_why::word Built$' "$rep" && grep -q '^fn ir_deref_why::fieldw Built$' "$rep" \
     && grep -qE '^fn ir_deref_why::packed NotYet\(expr Deref: @packed or byte-layout struct pointee, .*ir_deref_why\.al:32:49\)$' "$rep" \
     && grep -q '^fn ir_deref_why::nested Built$' "$rep" \
     && grep -qE '^fn ir_deref_why::nestn NotYet\(expr Deref: struct pointee with a sub-word scalar in a nested aggregate field, .*ir_deref_why\.al:37:17\)$' "$rep" \
     && grep -qE '^fn ir_deref_why::nestagg NotYet\(expr Deref: struct pointee with an enum field holding an aggregate payload, .*ir_deref_why\.al:43:17\)$' "$rep" \
     && grep -qE '^fn ir_deref_why::pn NotYet\(signature: struct parameter with an aggregate field and a signed or nested sub-word scalar, .*ir_deref_why\.al:47:1\)$' "$rep" \
     && grep -qE '^fn ir_deref_why::unlaid NotYet\(expr Deref: pointee aggregate the builder does not lay out, .*ir_deref_why\.al:9:15\)$' "$rep" \
     && grep -q '^fn ir_deref_why::recorded Built$' "$rep" \
     && grep -q '^fn ir_deref_why::narrow Built$' "$rep" \
     && grep -q '^fn ir_deref_why::whole Built$' "$rep" && grep -q 'verify_failed=0$' "$rep"; then
    echo "ok   ir #1723 deref read whole: built for a spelled or recorded enum pointee, a word-per-field struct (read and narrow write), a struct with a scalar-enum field (IR-39), a BYTE-tier struct (#1998) and a narrow scalar read (#1995); each other cause names its refusal"
  else echo "FAIL ir #1723 deref read whole: rc=$rc"; grep -E '^fn ir_deref_why::' "$rep" | head -5 | sed 's/^/     /'; fail=1; fi
  ## #1723: an enum with a niche-folded `Option(ptr(T))` component. x86_64's legacy emitter lays the
  ## component out as the IR does, one pointer word (#852), so x86_64 selects `walk` from the IR. The
  ## aarch64 and riscv64 legacy emitters lay it out otherwise. There an IR-built `walk` reading nodes that
  ## legacy `lg_run` built died with SIGSEGV where the parent trapped (133, measured), so their selectors
  ## leave it to the legacy emitter (`ir::fn_folded_comp`). The row asks where `walk` came from on each.
  local fw="$T/ir1723_fold.al"
  cat > "$fw" <<'EOF'
L := enum { Nil, Cons(u64, Option(ptr(L))) }
walk := fn(p : ptr(L)) -> u64 {
  match deref(p) {
    L.Nil => { return 0 }
    L.Cons(v, nx) => {
      match nx { Some(q) => { return v + walk(q) }; None => { return v } }
    }
  }
}
lg_run := fn() -> u64 {
  w := 1.5
  n3 := L.Cons(5, Option(ptr(L)).None)
  n2 := L.Cons(7, Option(ptr(L)).Some(ptr(n3)))
  n1 := L.Cons(30, Option(ptr(L)).Some(ptr(n2)))
  walk(ptr(n1))
}
main := fn() -> u64 { lg_run() }
EOF
  local fsel='{ if ($0 ~ /^(ir1723_fold__)?walk:$/) { print ((p1 ~ /ir: selected/ || p2 ~ /ir: selected/) ? "ir" : "legacy"); exit } p2 = p1; p1 = $0 }'
  "$CC" "$fw" > "$T/ir1723_fold.x86.s" 2>/dev/null; local f1=$?
  "$CC" aarch64 "$fw" > "$T/ir1723_fold.a64.s" 2>/dev/null; local f2=$?
  "$CC" riscv64 "$fw" > "$T/ir1723_fold.rv.s" 2>/dev/null; local f3=$?
  local fwhere="$(awk "$fsel" "$T/ir1723_fold.x86.s") $(awk "$fsel" "$T/ir1723_fold.a64.s") $(awk "$fsel" "$T/ir1723_fold.rv.s")"
  if [ "$f1$f2$f3" = 000 ] && [ "$fwhere" = "ir legacy legacy" ]; then
    echo "ok   ir #1723 folded component: x86_64 selects it from the IR; aarch64 and riscv64 keep it legacy"
  else echo "FAIL ir #1723 folded component: rc=$f1$f2$f3 where (x86 a64 rv64) = $fwhere"; fail=1; fi
  ## #1723: the fixtures' newly built shapes. The parent refused every one of these functions at its
  ## `deref` (or at the folded component), and its x86_64 legacy emitter answered 42 for both programs.
  local df1="$E2E_TEST/ir_deref_agg_read.al" df2="$E2E_TEST/ir_deref_folded_comp.al" dok=1
  "$CC" ir "$df1" > "$rep" 2>/dev/null || dok=0
  "$CC" ir "$df2" > "$rep.2" 2>/dev/null || dok=0
  for fnm in tag copy_then_write folded; do grep -q "^fn ir_deref_agg_read::$fnm Built\$" "$rep" || dok=0; done
  for fnm in walk count mk mk_last; do grep -q "^fn ir_deref_folded_comp::$fnm Built\$" "$rep.2" || dok=0; done
  grep -q 'verify_failed=0$' "$rep" && grep -q 'verify_failed=0$' "$rep.2" || dok=0
  if [ "$dok" = 1 ]; then
    echo "ok   ir #1723 deref fixtures: the read-whole and folded-component functions are built"
  else echo "FAIL ir #1723 deref fixtures:"; grep -hE '^fn ir_deref_(agg_read|folded_comp)::' "$rep" "$rep.2" | sed 's/^/     /'; fail=1; fi
  ## #1711: a niche-folded `Option(ptr(T))` whose enum declares `Some` FIRST (as `src/ast.al` does) is
  ## the one-word folded shape too (Types §6.2), so a function with it in a parameter, a result or a
  ## local is BUILT — read over each package's modules, as the census reads `src/`. The parent refused
  ## every one (`signature: parameter type names no struct or enum resolvable here`). The values are
  ## the packages' own `## expect:` directives; `ir1711_some_first_u64` (not folded) stays Built.
  local k f ok1711=1 bad1711=""
  for k in cross:rd cross:rd_none_first cross:mk cross:main local:main try:rd try:fwd try:main \
           u64:mk u64:rd u64:rd_none_first u64:main; do
    f="${k#*:}"; k="${k%%:*}"
    "$CC" ir --modules "$E2E_TEST/package/ir1711_some_first_$k/src/opt.al" "$E2E_TEST/package/ir1711_some_first_$k/src/main.al" \
      > "$rep" 2>/dev/null; rc=$?
    if [ "$rc" != 0 ] || ! grep -q "^fn main::$f Built\$" "$rep" || ! grep -q 'verify_failed=0$' "$rep"; then
      ok1711=0; bad1711="$bad1711 $k:$f(rc=$rc)"
    fi
  done
  if [ "$ok1711" = 1 ]; then
    echo "ok   ir #1711 Some-first folded option: parameter, result, local, match in both orders and ? build"
  else echo "FAIL ir #1711 Some-first folded option: not Built:$bad1711"; fail=1; fi
  ## #1662: two callers the text attributes to another declaration. (a) A call inside a HOF `hof` that
  ## the driver clones for a capturing closure (`__hoflam<N>`) is also the clone's call, so `rd` is held
  ## on every target; the parent left it to the per-target rule. (b) x86's legacy emitter expands an
  ## `@inline` body into each legacy caller, so x86 keeps `zr_rd`, called only from `@inline zr_mid`,
  ## legacy; `zr_rd2`, called from a plain `zr_mid2`, stays IR-selected. The parent selected `zr_rd`.
  local wh="$T/ir1662_hold"; mkdir -p "$wh"
  cat > "$wh/ir1662_hof.al" <<'EOF'
rd := fn(xs : [u64; 3]) -> u64 { xs[2] }
hof := fn(g : fn(u64) -> u64, v : u64) -> u64 {
  a : [u64; 3] = [0, 4, v]
  g(rd(a))
}
main := fn() -> u8 {
  c : u64 = 2
  f := fn(n : u64) -> u64 { return n + c }
  u8(hof(f, 40))
}
EOF
  cat > "$wh/ir1662_inl.al" <<'EOF'
zr_rd := fn(xs : [u64; 3]) -> u64 { xs[1] + xs[2] }
@inline zr_mid := fn(k : u64) -> u64 { zr_rd([0, 4, k]) }
zr_rd2 := fn(xs : [u64; 3]) -> u64 { xs[1] + xs[2] }
zr_mid2 := fn(k : u64) -> u64 { zr_rd2([0, 4, k]) }
main := fn() -> u8 {
  mut s : u64 = 0
  for i in 0..2 { s = s + u64(i) }
  u8(zr_mid(37 + s) + zr_mid2(0) - 4)
}
EOF
  "$CC" ir "$wh/ir1662_hof.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -q '^## ir1662_hof::rd: held to legacy on every target ' "$rep" && grep -q '^fn ir1662_hof::__hoflam' "$rep"; then
    echo "ok   ir #1662 array-param hold: a callee of a cloned HOF is held on every target"
  else echo "FAIL ir #1662 array-param hold: rc=$rc"; grep -E '^(## |fn )ir1662_hof::' "$rep" | head -6 | sed 's/^/     /'; fail=1; fi
  local asm="$wh/ir1662_inl.s" sel
  "$CC" x86-ir "$wh/ir1662_inl.al" > "$asm" 2>/dev/null; rc=$?
  sel="$(awk '/^# ir: selected from the shared IR$/ { s = 1; next } /^[[:space:]]*ret$/ { s = 0 } /^ir1662_inl__[a-z_0-9]+:$/ { if (s) print substr($0, 13, length($0) - 13); s = 0 }' "$asm" | sort | tr '\n' ' ')"
  if [ "$rc" = 0 ] && [ "$sel" = "main zr_mid zr_mid2 zr_rd2 " ]; then
    echo "ok   ir #1662 x86 @inline caller: zr_rd stays legacy behind an @inline caller; zr_rd2 is IR-selected"
  else echo "FAIL ir #1662 x86 @inline caller: rc=$rc selected=[$sel], want [main zr_mid zr_mid2 zr_rd2 ]"; fail=1; fi
  ## #1675: the plan's caller edges come from the tree the emitters see, not only from the text. The
  ## driver clones `hof` for the capturing closure `f` and names the clone `__hoflam<N>`; that clone has
  ## no text of its own, so `ap_scan` sees the call to `rd` only in `hof`'s source. `ap_walk` walks the
  ## clone's tree, finds it there, and says so on a line of its own beside the verdict — which stands:
  ## `rd` stays held on every target (#1662) and the program still answers 42. The parent printed no such
  ## line, and deleting `ap_walk` takes it away. Written here, not under test/, so the corpus manifest
  ## gains no row.
  local wtree="$T/ir20_tree"; mkdir -p "$wtree"
  cat > "$wtree/ir20_tree.al" <<'EOF'
rd := fn(xs : [u64; 3]) -> u64 { xs[2] }
hof := fn(g : fn(u64) -> u64, v : u64) -> u64 {
  a : [u64; 3] = [0, 4, v]
  g(rd(a))
}
main := fn() -> u8 {
  c : u64 = 2
  f := fn(n : u64) -> u64 { return n + c }
  u8(hof(f, 40))
}
EOF
  "$CC" ir "$wtree/ir20_tree.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -q '^## ir20_tree::rd: held to legacy on every target ' "$rep" \
     && grep -q '^## ir20_tree::rd: the tree names a caller the text does not (a driver clone or lifted lambda; ir::ap_walk)$' "$rep" \
     && grep -q '^fn ir20_tree::__hoflam' "$rep"; then
    echo "ok   ir #1675 tree callers: the walk names the clone's call the text cannot; the verdict stands"
  else echo "FAIL ir #1675 tree callers: rc=$rc"; grep -E '^## ir20_tree::' "$rep" | head -4 | sed 's/^/     /'; fail=1; fi
  "$CC" -o "$wtree/ir20_tree" "$wtree/ir20_tree.al" >/dev/null 2>&1
  _e2e_exec "$wtree/ir20_tree" >/dev/null 2>&1; rc=$?
  if [ "$rc" = 42 ]; then echo "ok   ir #1675 tree callers: the program runs to 42 behind the held callee"
  else echo "FAIL ir #1675 tree callers: ran to $rc, want 42"; fail=1; fi
}

check_ir_dev_verb() {
  local out="$T/ir_selftest.out" rc
  "$CC" ir --self-test > "$out" 2>&1; rc=$?
  if [ "$rc" = 0 ] && grep -qx 'ir self-test: 31 passed, 0 failed' "$out" \
    && [ "$(grep -c '^ok   planted #' "$out")" = 14 ]; then
    echo "ok   ir --self-test: storage, verify, print, 14 planted violations each refused by its rule"
  else
    echo "FAIL ir --self-test: rc=$rc"; sed 's/^/     /' "$out" | head -30; fail=1
  fi
  local src="$E2E_TEST/wasm_call.al" rep="$T/ir_report.out"
  [ -f "$src" ] || { echo "MISS wasm_call: no $src"; fail=1; return; }
  "$CC" ir "$src" > "$rep" 2>"$T/ir_report.err"; rc=$?
  if [ "$rc" = 0 ] && grep -qx 'fn wasm_call::add Built' "$rep" \
    && grep -qx '  %2 = add.chk.u i64 %0, %1 overflow  @[0-9]*' "$rep" \
    && grep -qx 'ir: functions=2 built=2 notyet=0 sema_gaps=0 verify_failed=0' "$rep" && [ ! -s "$T/ir_report.err" ]; then
    echo "ok   ir wasm_call: both functions built and verified (slice 1b)"
  else
    echo "FAIL ir wasm_call: rc=$rc"; sed 's/^/     /' "$rep" | head -10; fail=1
  fi
  # The same check-before-emit contract as `alatyr aarch64|riscv64|wat`: an ill-typed program is
  # refused with its located diagnostic and the builder never runs.
  "$CC" ir "$E2E_TEST/reject_bool_int_arith.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 1 ] && [ ! -s "$rep" ]; then echo "ok   ir reject_bool_int_arith: refused by check, nothing reported"
  else echo "FAIL ir reject_bool_int_arith: rc=$rc (want 1, empty stdout)"; fail=1; fi
  "$CC" ir > "$rep" 2>&1; rc=$?
  if [ "$rc" = 40 ] && grep -q '^alatyr: config: ir requires' "$rep"; then echo "ok   ir (no operand): invocation-level Config diagnostic, rc 40"
  else echo "FAIL ir (no operand): rc=$rc"; fail=1; fi
  "$CC" ir --modules "$ROOT/lib/std/math.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -q '^ir: functions=[1-9][0-9]* built=[0-9]* notyet=[0-9]* sema_gaps=[0-9]* verify_failed=0$' "$rep"; then echo "ok   ir --modules lib/std/math.al: every function reported, none pruned"
  else echo "FAIL ir --modules lib/std/math.al: rc=$rc"; fail=1; fi
  # #1028 — the `ir` verb's record walk does not stop at a refusal. Before, sema's first refusal on a
  # raw module list left every later declaration without records, so each parameter use was counted
  # `sema-gap absent: expr Var`. (1) The issue's repro: two files that are both module `h` (a
  # duplicate, refused) — the second body is still checked, so it still has records. (2) The `src/`
  # shape: a module refused for a name it cannot resolve (as `cli` is for the manifest's `app`), and a
  # LATER module whose function only reads its parameters.
  local w1028="$T/ir1028"; mkdir -p "$w1028/a" "$w1028/b"
  printf 'streq := fn(src : ptr(u8), a : usize, n : usize) -> bool { return a != n }\n' > "$w1028/a/h.al"
  printf 'streq := fn(src : ptr(u8), a : usize, n : usize) -> bool { return a == n }\n' > "$w1028/b/h.al"
  "$CC" ir --modules "$w1028/a/h.al" "$w1028/b/h.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && [ "$(grep -cx 'fn h::streq Built' "$rep")" = 2 ] && ! grep -q 'sema-gap' "$rep"; then
    echo "ok   ir --modules #1028 duplicate: both declarations of h::streq built"
  else echo "FAIL ir --modules #1028 duplicate: rc=$rc"; grep '^fn ' "$rep" | sed 's/^/     /'; fail=1; fi
  printf 'pick := fn() -> u64 { return app.version }\n' > "$w1028/a/aref.al"
  printf 'add := fn(x : u64, y : u64) -> u64 { return x + y }\n' > "$w1028/b/later.al"
  "$CC" ir --modules "$w1028/a/aref.al" "$w1028/b/later.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -qx 'fn later::add Built' "$rep"; then
    echo "ok   ir --modules #1028 refusal: a later module's function still has its records"
  else echo "FAIL ir --modules #1028 refusal: rc=$rc"; grep '^fn ' "$rep" | sed 's/^/     /'; fail=1; fi
  # #2121: the driver edits the declaration list after the check — here it appends the lifted lambda and
  # drops `_start`, so the count is unchanged and every later index moves. sema's name index of the check
  # must not answer for the edited list: `W` would name nothing and `f` would not build.
  printf '_start := fn() { }\nW := u32\nf := fn(x : W) -> W { x }\ng := fn() -> u64 {\n  h := fn(a : u64) -> u64 { a + 1 }\n  h(2)\n}\n' > "$w1028/stale.al"
  "$CC" ir --modules "$w1028/stale.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -qx 'fn stale::f Built' "$rep"; then
    echo "ok   ir --modules #2121: an alias resolves after the driver edited the declaration list"
  else echo "FAIL ir --modules #2121 edited declaration list: rc=$rc"; grep '^fn ' "$rep" | sed 's/^/     /'; fail=1; fi
  # #1744: a module-path callee (`m::add(…)`) is resolved by x86's own resolver
  # (`lower::resolve_callee_idx`), so the caller builds. Since #1737 a callee whose signature names a
  # type both modules declare (`m::get(s : S)`) builds too: its `S` is resolved in `m`, which spells it.
  # One of an overload set (`m::pick`) stays refused by its named cause. Before #1744 every one of these
  # callers answered `qualified callee … no function here`.
  local q1744="$E2E_TEST/package/issue1744_qualified_callee_ir/src" o1744="$E2E_TEST/package/issue1744_qualified_overload_ir/src"
  "$CC" ir --modules "$q1744/main.al" "$q1744/m.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -qx 'fn main::sum Built' "$rep" && grep -qx 'fn main::fields Built' "$rep" \
     && grep -qx 'fn main::theirs Built' "$rep" \
     && grep -q 'verify_failed=0$' "$rep"; then
    echo "ok   ir --modules #1744 qualified callee: m::add, m::mkq and m::get (a colliding signature type) callers built"
  else echo "FAIL ir --modules #1744 qualified callee: rc=$rc"; grep '^fn main::' "$rep" | sed 's/^/     /'; fail=1; fi
  "$CC" ir --modules "$o1744/main.al" "$o1744/m.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -q '^fn main::wide NotYet(call: several functions of that name' "$rep" \
     && grep -qx 'fn main::main Built' "$rep"; then
    echo "ok   ir --modules #1744 qualified overload: a module-path call into an overload set stays refused by name"
  else echo "FAIL ir --modules #1744 qualified overload: rc=$rc"; grep '^fn main::' "$rep" | sed 's/^/     /'; fail=1; fi
  # #1744, review of PR #1748 (B2), and #1737: `m::sum(t : T)` with `T := Inner`, a `Box` field and an `E`
  # payload after the first reach a name both modules declare. Each is resolved in `m`, which spells it,
  # so no caller is refused for it any more (the interim guard that did, until #1737, is deleted):
  # `use` and `payload` are built, and `boxed` is built or refused by a cause of its own (at the PR's
  # head, the argument convention: `call: argument to a parameter whose type or mode the convention
  # does not pass`). The package fixture runs them, due 42.
  local s1744="$E2E_TEST/package/issue1744_sig_alias_ir/src" c ok
  "$CC" ir --modules "$s1744/main.al" "$s1744/m.al" > "$rep" 2>/dev/null; rc=$?
  ok=1
  for c in use payload; do
    grep -qx "fn main::$c Built" "$rep" || ok=0
  done
  grep -qE '^fn main::boxed (Built$|NotYet\(call: )' "$rep" || ok=0
  grep -q 'signature names a type declared more than once' "$rep" && ok=0
  if [ "$rc" = 0 ] && [ "$ok" = 1 ] && grep -q 'verify_failed=0$' "$rep"; then
    echo "ok   ir --modules #1744 signature types: no caller is refused because its callee reaches a twice-declared type (alias, field, later payload)"
  else echo "FAIL ir --modules #1744 signature types: rc=$rc"; grep '^fn main::' "$rep" | sed 's/^/     /'; fail=1; fi
  # #1772: a bare callee whose name several modules declare is the one the calling module's own scope
  # binds (Modules §4.1, §4.1.1, §5) — its own `twice`, the alias `step := a::step`, the projection
  # `(half, dec) := b`, and `b`'s own `twice` inside `b::useb`. A bare call into the module's own
  # overload set (`pick`) stays refused by that cause. On the parent each of the first three callers
  # answered `several functions of that name (an overload set)`.
  local b1772="$E2E_TEST/package/issue1772_bare_callee_ir/src"
  "$CC" ir --modules "$b1772/main.al" "$b1772/a.al" "$b1772/b.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -qx 'fn main::mine Built' "$rep" && grep -qx 'fn main::imported Built' "$rep" \
     && grep -qx 'fn b::useb Built' "$rep" && grep -q '^fn main::over NotYet(call: several functions of that name' "$rep" \
     && grep -q 'verify_failed=0$' "$rep"; then
    echo "ok   ir --modules #1772 bare callee: own, aliased and projected names built, an own overload set refused"
  else echo "FAIL ir --modules #1772 bare callee: rc=$rc"; grep -E '^fn (main|b)::' "$rep" | sed 's/^/     /'; fail=1; fi
  # #1772, the shapes left out, asked of the builder directly (`ir --modules` does not stop at the
  # checker): a name the calling module `v` neither declares nor imports, which x86's resolver would
  # answer with another module's `helper`, and a parameter named like `u`'s own `helper` (it shadows
  # it, Declarations §6.1; the checker would refuse calling a `u64`). Each is refused by its own cause,
  # never built as a call to one of the declared functions; `u::user` beside them is built.
  local w1772="$T/ir1772"; mkdir -p "$w1772"
  printf 'helper := fn(x : u64) -> u64 { x + 1 }\n' > "$w1772/p.al"
  printf 'helper := fn(x : u64) -> u64 { x + 2 }\n' > "$w1772/q.al"
  printf 'helper := fn(x : u64) -> u64 { x + 5 }\nuser := fn(x : u64) -> u64 { helper(x) }\napply := fn(helper : u64, x : u64) -> u64 { helper(x) }\n' > "$w1772/u.al"
  printf 'stray := fn(x : u64) -> u64 { helper(x) }\n' > "$w1772/v.al"
  "$CC" ir --modules "$w1772/u.al" "$w1772/v.al" "$w1772/p.al" "$w1772/q.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && grep -qx 'fn u::user Built' "$rep" \
     && grep -q '^fn v::stray NotYet(call: bare name the calling module neither declares nor imports' "$rep" \
     && grep -q '^fn u::apply NotYet(call: callee is a value rather than a function declaration' "$rep"; then
    echo "ok   ir --modules #1772 bare callee: an unbound name and a shadowing parameter stay refused by name"
  else echo "FAIL ir --modules #1772 bare callee refusals: rc=$rc"; grep -E '^fn (u|v)::' "$rep" | sed 's/^/     /'; fail=1; fi
  "$CC" help > "$rep" 2>&1; rc=$?
  if [ "$rc" = 0 ] && grep -q '^  ir       ' "$rep"; then echo "ok   help: lists the \`ir\` dev verb (D5, TOOL-21)"
  else echo "FAIL help: no \`ir\` line"; fail=1; fi
  # The slice-9 flip (#980): help names which x86 path is the default, and lists the escape verb in
  # the line shape `scripts/ir_diff.sh` reads to decide its sides.
  if grep -q '^  x86-ir   .*(the default' "$rep" && grep -q '^  x86-legacy ' "$rep"; then
    echo "ok   help: x86-ir is named the default and x86-legacy is listed (#980, D5)"
  else echo "FAIL help: x86-ir not named the default, or no x86-legacy line"; fail=1; fi
  "$CC" x86-legacy > "$rep" 2>&1; rc=$?
  if [ "$rc" = 40 ] && grep -q '^alatyr: config: x86-legacy requires' "$rep"; then echo "ok   x86-legacy (no operand): invocation-level Config diagnostic, rc 40"
  else echo "FAIL x86-legacy (no operand): rc=$rc"; fail=1; fi
}

# `docs/ir.md` slice 0a — every trap a twin emits names what it traps on: the construct a catch-all arm
# does not lower (`unsupported expr StructLit`, …, §7.2 "catch-all share") or the check it guards
# (`overflow`, `bounds`, … §3.6), so `xbackend_diff.sh --sites` attributes a trap row on every backend
# instead of borrowing aarch64's cause for riscv64's bare `ebreak`. Reads existing fixtures only.
check_trap_names() {
  local src="$E2E_TEST/agg_from_branch_arg.al" out="$T/trap_names" rc
  [ -f "$src" ] || { echo "MISS agg_from_branch_arg: no $src"; fail=1; return; }
  "$CC" aarch64 "$src" > "$out.a64" 2>/dev/null
  "$CC" riscv64 "$src" > "$out.rv" 2>/dev/null
  "$CC" wat "$E2E_TEST/accept_ann_str_binding.al" > "$out.wat" 2>/dev/null
  "$CC" aarch64 "$E2E_TEST/ambient_strbuf.al" > "$out.a64b" 2>/dev/null
  "$CC" riscv64 "$E2E_TEST/ambient_strbuf.al" > "$out.rvb" 2>/dev/null
  if grep -q 'brk #0 // unsupported expr StructLit$' "$out.a64" && grep -q 'ebreak # unsupported expr StructLit$' "$out.rv" \
    && grep -q '(; unsupported expr StrLit ;)' "$out.wat" \
    && ! grep -q '^  brk #0$' "$out.a64" "$out.a64b" && ! grep -q '^  ebreak$' "$out.rv" "$out.rvb" \
    && grep -q 'ebreak # overflow$' "$out.rvb"; then
    echo "ok   trap_names: catch-all traps name their construct, guard traps their kind, no bare trap"
  else
    echo "FAIL trap_names: a twin emitted a trap that names nothing (or the named catch-all is missing)"; fail=1
  fi
}

# `docs/ir.md` §3.8 / slice 0a — sema's side table of value types and the signedness census channel
# (fd 97). The probe program is generated, so the corpus manifest gains no row. It holds #764's
# literal-only dividend (`x : i64 = (0 - 7) % 9`, whose type comes only from its annotation), a signed
# call-result dividend and a `u64` ordering; sema must type all three, and the x86_64 and aarch64
# emitters must each report their own decision for every site. With fd 97 closed the same compilation
# writes nothing extra. On the parent compiler fd 97 receives nothing.
# From IR slice 1c a function the shared IR builds is selected from its IR on the twins, where every
# signedness is sema's and no emitter decides one by shape, so the legacy aarch64 emitter reports only
# the functions it still emits. The probe's `main` keeps a FLOAT local (`w : f64`, slice 8's — outside
# what the builder takes) so the builder refuses it and the legacy emitter's report stays exercised.
# It was a fixed array until slice 3c and an enum local until slice 4a taught the builder each: the
# anchor must name a construct no landed slice builds, and moves to a later slice's construct when one
# lands.
check_sign_census() {
  local d="$T/sign_census" rc
  mkdir -p "$d"
  printf '%s\n' 'f := fn() -> i64 { return 0 - 7 }' 'main := fn() -> u64 {' '  w : f64 = 1.0' '  a : i64 = f()' \
    '  x : i64 = (0 - 7) % 9' '  q := a / 7' '  u : u64 = 5' '  if u < 3 { return 1 }' '  if x < 0 { return 42 }' '  7' '}' > "$d/p.al"
  "$CC" "$d/p.al" > "$d/x86.s" 2>/dev/null 97> "$d/x86.rows"; rc=$?
  "$CC" aarch64 "$d/p.al" > /dev/null 2>/dev/null 97> "$d/a64.rows"
  "$CC" "$d/p.al" > "$d/x86_closed.s" 2>/dev/null
  if [ "$rc" = 0 ] && grep -q '^#sign sema 29 14 23 s |  x : i64 = (0 - 7) % 9$' "$d/x86.rows" \
    && grep -q '^#sign sema 19 8 12 s |  q := a / 7$' "$d/x86.rows" \
    && grep -q '^#sign sema 24 6 10 u |  if u < 3 { return 1 }$' "$d/x86.rows" \
    && grep -q '^#sign x86_64 29 14 23 [su] |' "$d/x86.rows" && grep -q '^#sign aarch64 24 6 10 [su] |' "$d/a64.rows" \
    && cmp -s "$d/x86.s" "$d/x86_closed.s"; then
    echo "ok   sign_census: sema types the sites (literal by context), each emitter reports, emission unchanged"
  else
    echo "FAIL sign_census: rc=$rc"; sed 's/^/     /' "$d/x86.rows" | head -12; fail=1
  fi
}

# `docs/ir.md` §3.8.6 — sema RECORDS library bodies whenever records are wanted (here: fd 97 open), and
# the verdict on them stays TRUST. The generated probe reaches `std::io::print_uint`, whose `n / 10`
# (`n : u64`) lives only in `lib/std/io.al`: before the record pass sema never typed it, so no
# `#sign sema` row named it. The probe declares no root name a library local could be captured by
# (#882), so no library body it loads may be reported refused; and with fd 97 open the emitted GAS is
# the GAS of the closed run.
check_sema_lib_bodies() {
  local d="$T/sema_lib_bodies" rc
  mkdir -p "$d"
  printf '%s\n' 'main := fn() -> u64 {' '  n : i64 = -42' '  w := std::io::print_int(n)' '  if w == 3 { return 42 }' '  1' '}' > "$d/p.al"
  "$CC" "$d/p.al" > "$d/open.s" 2>/dev/null 97> "$d/rows"; rc=$?
  "$CC" "$d/p.al" > "$d/closed.s" 2>/dev/null
  if [ "$rc" = 0 ] && grep -qF '#sign sema 19 16 20 u |    print_uint(n / 10)' "$d/rows" \
    && ! grep -q '^#semalib refused ' "$d/rows" && cmp -s "$d/open.s" "$d/closed.s"; then
    echo "ok   sema_lib_bodies: a library body's site carries sema's record, nothing refused, emission unchanged"
  else
    echo "FAIL sema_lib_bodies: rc=$rc"; grep -E '^#semalib|print_uint\(n / 10\)' "$d/rows" | sed 's/^/     /' | head -12; fail=1
  fi
}

# `docs/ir.md` §3.8.8 — sema records the SPELLING of each value's type and reads a field, a pointee, an
# element, a payload, a generic callee's result and a lambda capture through it. Before it every one of
# these seven ordering sites had a `#sign sema … ?` row (sema could not type the operand); after it each
# answers its declared signedness, and with fd 97 open the program emits the GAS of the closed run.
check_sema_spell_records() {
  local d="$T/sema_spell_records" rc
  mkdir -p "$d"
  printf '%s\n' 'P := struct { x : u64, y : i64 }' 'E := enum { A(u64), B }' 'get := fn(T : type, p : ptr(T)) -> ptr(T) { p }' \
    'f := fn(xs : [u64; 2], t : (u64, i64)) -> u64 {' '  if xs[1] > 1 { return 1 }' '  if t.1 < 0 { return 2 }' '  0' '}' \
    'main := fn() -> u64 {' '  mut q := P(x = 5, y = 0 - 3)' '  pp := ptr(mut q)' '  mut r : u64 = 0' \
    '  if deref(get(P, pp)).x > 3 { r = r + 10 }' '  if deref(pp).y < 0 { r = r + 10 }' '  e := E.A(7)' \
    '  match e { A(v) => { if v > 6 { r = r + 10 } } B => {} }' '  k := loop { break 9 }' '  if k < 10 { r = r + 10 }' \
    '  c : u64 = 4' '  g := fn(n : u64) -> u64 { if n > c { return n } c }' '  r = r + g(2) - 4 + f([3, 0], (1, 1))' '  r + 2' '}' > "$d/p.al"
  "$CC" "$d/p.al" > "$d/open.s" 2>/dev/null 97> "$d/rows"; rc=$?
  "$CC" "$d/p.al" > "$d/closed.s" 2>/dev/null
  local miss=0 w
  for w in 'u |  if xs[1] > 1 ' 's |  if t.1 < 0 ' 'u |  if deref(get(P, pp)).x > 3 ' 's |  if deref(pp).y < 0 ' \
    'u |  match e { A(v) => { if v > 6 ' 's |  if k < 10 ' 'u |  g := fn(n : u64) -> u64 { if n > c '; do
    grep -E '^#sign sema [0-9]+ [0-9]+ [0-9]+ ' "$d/rows" | grep -qF -- " $w" || { echo "     missing: $w"; miss=1; }
  done
  local got=x
  if "$CC" -o "$d/p.out" "$d/p.al" >/dev/null 2>&1; then _e2e_exec "$d/p.out" >/dev/null 2>&1; got=$?; fi
  if [ "$rc" = 0 ] && [ "$miss" = 0 ] && cmp -s "$d/open.s" "$d/closed.s" && [ "$got" = 42 ]; then
    echo "ok   sema_spell_records: fields, pointees, elements, payloads, generic results and captures carry sema's records"
  else
    echo "FAIL sema_spell_records: rc=$rc run=$got"; grep -E '^#sign sema' "$d/rows" | sed 's/^/     /' | head -12; fail=1
  fi
}

# `docs/ir.md` §3.8.7 — sema RECORDS the code it does not check: a `comptime for` body (lower unrolls it),
# a `comptime if` branch (lower selects it) and the receiver of `r.expect(m)` (desugared to
# `expect(r, m)`, whose implicit type parameter used to swallow it). Before the records walk none of the
# three sites had a `#sign sema` row. The query fixture's `compiles(…)` sits in a `comptime for` body and
# is answered per field by lower; the walk must not fold it into the tree, so with fd 97 open both
# programs emit the GAS of the closed run.
check_sema_ct_records() {
  local d="$T/sema_ct_records" rc q="$E2E_TEST/query_typeinfo_field_projection.al"
  mkdir -p "$d"
  printf '%s\n' 'g := fn(n : u64) -> Option(u64) { Option.Some(n) }' 'main := fn() -> u64 {' '  w : [u64; 2] = [1, 2]' \
    '  u : u64 = 9' '  mut s : i64 = 0' '  comptime for i in 0 .. 2 { s = s + (0 - 7) / 3 }' \
    '  comptime if target.arch == Arch.x86_64 { s = s % 5 }' '  x := g(u / 3).expect("m")' '  if s < 0 { return 42 }' '  x' '}' > "$d/p.al"
  "$CC" "$d/p.al" > "$d/open.s" 2>/dev/null 97> "$d/rows"; rc=$?
  "$CC" "$d/p.al" > "$d/closed.s" 2>/dev/null
  "$CC" "$q" > "$d/q_open.s" 2>/dev/null 97> /dev/null
  "$CC" "$q" > "$d/q_closed.s" 2>/dev/null
  if [ "$rc" = 0 ] && grep -qF '#sign sema 19 39 48 s |  comptime for i in 0 .. 2 { s = s + (0 - 7) / 3 }' "$d/rows" \
    && grep -qF '#sign sema 29 48 52 s |  comptime if target.arch == Arch.x86_64 { s = s % 5 }' "$d/rows" \
    && grep -qF '#sign sema 19 10 14 u |  x := g(u / 3).expect("m")' "$d/rows" \
    && ! grep -q '^#semact refused ' "$d/rows" && cmp -s "$d/open.s" "$d/closed.s" \
    && [ -s "$d/q_closed.s" ] && cmp -s "$d/q_open.s" "$d/q_closed.s"; then
    echo "ok   sema_ct_records: comptime bodies and an implicit-type receiver carry sema's records, emission unchanged"
  else
    echo "FAIL sema_ct_records: rc=$rc"; grep -E '^#semact|comptime (for|if)|expect' "$d/rows" | sed 's/^/     /' | head -12; fail=1
  fi
}

# `docs/ir.md` slice 0b — a twin emit verb over a PACKAGE manifest takes the package pipeline `-o` takes
# (module and dependency discovery, the `main` module as entry). It used to compile the manifest file
# itself as the program, so `_start` called a `main` nothing defined: link failure on aarch64/riscv64,
# a wat2wasm refusal on wasm, for every package fixture (§2.2: 138 LINK + 70 ASSEMBLE rows). Both
# packages exit 42 on x86_64; the second one reaches its code through a path dependency.
check_twin_package() {
  local d="$T/twin_pkg" name got
  mkdir -p "$d"
  for name in nested_modules dep_alias_use; do
    local pkg="$E2E_TEST/package/$name/package.al"
    [ -f "$pkg" ] || { echo "MISS twin_package: no $pkg"; fail=1; continue; }
    if command -v aarch64-unknown-linux-gnu-as >/dev/null 2>&1 && command -v qemu-aarch64 >/dev/null 2>&1; then
      if "$CC" aarch64 "$pkg" > "$d/$name.a64.s" 2>/dev/null && aarch64-unknown-linux-gnu-as "$d/$name.a64.s" -o "$d/$name.a64.o" 2>/dev/null \
        && aarch64-unknown-linux-gnu-ld "$d/$name.a64.o" -o "$d/$name.a64.elf" 2>/dev/null; then
        _e2e_exec qemu-aarch64 "$d/$name.a64.elf" >/dev/null 2>&1; got=$?
        if [ "$got" = 42 ]; then echo "ok   twin_package $name(a64): 42"; else echo "FAIL twin_package $name(a64): got $got want 42"; fail=1; fi
      else echo "FAIL twin_package $name(a64): emit/as/ld"; fail=1; fi
    fi
    if command -v wat2wasm >/dev/null 2>&1 && command -v wasmtime >/dev/null 2>&1; then
      if "$CC" wat "$pkg" > "$d/$name.wat" 2>/dev/null && wat2wasm "$d/$name.wat" -o "$d/$name.wasm" 2>/dev/null; then
        _e2e_exec wasmtime "$d/$name.wasm" >/dev/null 2>&1; got=$?
        if [ "$got" = 42 ]; then echo "ok   twin_package $name(wat): 42"; else echo "FAIL twin_package $name(wat): got $got want 42"; fail=1; fi
      else echo "FAIL twin_package $name(wat): emit/wat2wasm"; fail=1; fi
    fi
  done
}

# #1578 — a twin emit verb over a package keeps the manifest's Linux env and replaces its arch. A musl
# x86_64 manifest therefore composes a supported aarch64 target (that row admits musl) and an
# unsupported riscv64 one (that row is gnu alone, per-arch appendix §1). The riscv64 verb must refuse
# with the located Config diagnostic and emit nothing; the aarch64 verb is the control and must emit.
check_twin_package_env() {
  local pkg="$E2E_TEST/package/issue1578_twin_rv64_musl/package.al" d="$T/twin_pkg_env" rc
  mkdir -p "$d"
  [ -f "$pkg" ] || { echo "MISS twin_package_env: no $pkg"; fail=1; return; }
  "$CC" riscv64 "$pkg" > "$d/rv.s" 2> "$d/rv.err"; rc=$?
  # located at the manifest's `env = …` field (line 18), not at the file's first line
  if [ "$rc" != 0 ] && [ ! -s "$d/rv.s" ] && grep -q "has an unsupported Env for this Arch at line 18 " "$d/rv.err"; then
    echo "ok   twin_package_env(rv64): refused rc=$rc"
  else
    echo "FAIL twin_package_env(rv64): rc=$rc, stdout $(wc -c < "$d/rv.s") bytes, due a refusal"; sed 's/^/     /' "$d/rv.err" | head -4; fail=1
  fi
  "$CC" aarch64 "$pkg" > "$d/a64.s" 2> "$d/a64.err"; rc=$?
  if [ "$rc" = 0 ] && [ -s "$d/a64.s" ]; then
    echo "ok   twin_package_env(a64): emitted"
  else
    echo "FAIL twin_package_env(a64): rc=$rc, due an emitted program"; sed 's/^/     /' "$d/a64.err" | head -4; fail=1
  fi
}

# `docs/ir.md` slice 0b — the twins fold a `comptime if build.<flag>` with x86's own function
# (`lower::ctfold::closed_cond_fold`), so a flag the selected profile does not carry is refused alike on
# every backend; before, the twins left the `comptime if` unfolded and trapped at run time.
check_twin_build_flag() {
  local pkg="$E2E_TEST/package/profile_cli/package.al" b rc
  [ -f "$pkg" ] || { echo "MISS twin_build_flag: no $pkg"; fail=1; return; }
  for b in aarch64 riscv64 wat; do
    "$CC" "$b" "$pkg" > /dev/null 2> "$T/twin_flag.err"; rc=$?
    if [ "$rc" != 0 ] && grep -q 'build.<name> — flag not declared' "$T/twin_flag.err"; then echo "ok   twin_build_flag($b): refused as x86 refuses"
    else echo "FAIL twin_build_flag($b): rc=$rc"; fail=1; fi
  done
}

# Modules §4.3 — ordinary one-hop module re-export. The source keeps `facade` and the entry module
# in one focused front-end input so the non-x86 resolver sees `pub math := std::math`; the check is
# structural because the WAT backend is the consumer of driver::d_qual_target. A missing rewrite
# leaves the qualified callee unresolved and emits the existing trap path instead of `$floor`.
check_reexport_wat() {
  src="$E2E_TEST/import_reexport.al"
  [ -f "$src" ] || { echo "MISS import_reexport: no $src"; fail=1; return; }
  wat="$T/e2e_import_reexport.wat"
  "$CC" wat "$src" > "$wat" 2>/dev/null || { echo "FAIL import_reexport(wat): emit"; fail=1; return; }
  grep -qF '(call $floor ' "$wat" || { echo "FAIL import_reexport(wat): re-export call was not normalized to $floor"; fail=1; return; }
  echo "ok   import_reexport(wat): one pub module re-export reaches floor"
}

# (aarch64): emit `test/<name>.al` to AArch64 GAS, assemble+link with the cross binutils
# (aarch64-unknown-linux-gnu-{as,ld}), run under qemu-aarch64, check the exit code — the same verify
# loop as the native x86_64 / wasmtime paths. Requires the cross toolchain + qemu-aarch64 (flake
# devShell); if absent this SKIPS (an env gap is not a failure) but says so.
run_a64() { # name, want
  command -v aarch64-unknown-linux-gnu-as >/dev/null 2>&1 && command -v qemu-aarch64 >/dev/null 2>&1 || { echo "skip $1: aarch64 toolchain absent"; return; }
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  s="$T/e2e_$1.s"; o="$T/e2e_$1.o"; elf="$T/e2e_$1.elf"
  "$CC" aarch64 "$src" > "$s" 2>/dev/null || { echo "FAIL $1(a64): emit"; fail=1; return; }
  aarch64-unknown-linux-gnu-as "$s" -o "$o" 2>/dev/null || { echo "FAIL $1(a64): as"; fail=1; return; }
  aarch64-unknown-linux-gnu-ld "$o" -o "$elf" 2>/dev/null || { echo "FAIL $1(a64): ld"; fail=1; return; }
  _e2e_exec qemu-aarch64 "$elf" >/dev/null 2>&1; got=$?   # ulimit -c 0 is set in the prologue; a brk trap must not dump a core
  if _e2e_runtime_failure "$1(a64)" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   $1(a64): $got"; else echo "FAIL $1(a64): got $got want $2"; fail=1; fi
}

# Issue #41 / Modules §6.1–§7.2 — a qualified AArch64 call must execute and its named, non-generic
# definitions must carry their module-qualified labels. The symbol arguments are deliberately not
# searched in the fixture comments: this assertion reads the linked ELF produced from the emitted GAS.
run_a64_symbols() { # name, want, symbol…
  command -v aarch64-unknown-linux-gnu-as >/dev/null 2>&1 && command -v aarch64-unknown-linux-gnu-ld >/dev/null 2>&1 \
    && command -v qemu-aarch64 >/dev/null 2>&1 && command -v nm >/dev/null 2>&1 \
    || { echo "skip $1(a64-symbols): aarch64 toolchain or nm absent"; return; }
  local name="$1" want="$2"; shift 2
  local src="$E2E_TEST/$name.al"
  [ -f "$src" ] || { echo "MISS $name(a64-symbols): no $src"; fail=1; return; }
  local s="$T/e2e_$name.symbols.s" o="$T/e2e_$name.symbols.o" elf="$T/e2e_$name.symbols.elf" nmout="$T/e2e_$name.symbols.nm"
  "$CC" aarch64 "$src" > "$s" 2>/dev/null || { echo "FAIL $name(a64-symbols): emit"; fail=1; return; }
  aarch64-unknown-linux-gnu-as "$s" -o "$o" 2>/dev/null || { echo "FAIL $name(a64-symbols): as"; fail=1; return; }
  aarch64-unknown-linux-gnu-ld "$o" -o "$elf" 2>/dev/null || { echo "FAIL $name(a64-symbols): ld"; fail=1; return; }
  _e2e_exec qemu-aarch64 "$elf" >/dev/null 2>&1; local got=$?
  if [ "$got" != "$want" ]; then echo "FAIL $name(a64-symbols): got $got want $want"; fail=1; return; fi
  nm "$elf" > "$nmout" 2>/dev/null || { echo "FAIL $name(a64-symbols): nm"; fail=1; return; }
  local symbol missing=0
  for symbol in "$@"; do
    if ! grep -qE " [tT] $symbol$" "$nmout"; then
      echo "FAIL $name(a64-symbols): missing $symbol"
      missing=1
    fi
  done
  if [ "$missing" = 0 ]; then echo "ok   $name(a64-symbols): $got + nm $# module-qualified symbols"; else fail=1; fi
}

# §8.2 aarch64 print: emit, assemble+link, run under qemu-aarch64, check BOTH stdout and exit code.
run_a64_out() { # name, want-out, want-exit
  command -v aarch64-unknown-linux-gnu-as >/dev/null 2>&1 && command -v qemu-aarch64 >/dev/null 2>&1 || { echo "skip $1: aarch64 toolchain absent"; return; }
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  s="$T/e2e_$1.s"; o="$T/e2e_$1.o"; elf="$T/e2e_$1.elf"
  "$CC" aarch64 "$src" > "$s" 2>/dev/null || { echo "FAIL $1(a64-out): emit"; fail=1; return; }
  aarch64-unknown-linux-gnu-as "$s" -o "$o" 2>/dev/null || { echo "FAIL $1(a64-out): as"; fail=1; return; }
  aarch64-unknown-linux-gnu-ld "$o" -o "$elf" 2>/dev/null || { echo "FAIL $1(a64-out): ld"; fail=1; return; }
  _e2e_exec_capture "$T/e2e_$1.a64.stdout" qemu-aarch64 "$elf" 2>/dev/null; ec=$?   # ulimit -c 0: no core litter on a trap
  got="$(<"$T/e2e_$1.a64.stdout")"
  if _e2e_runtime_failure "$1(a64-out)" "$ec"; then return; fi
  if [ "$got" = "$2" ] && [ "$ec" = "$3" ]; then echo "ok   $1(a64-out): out+exit"; else echo "FAIL $1(a64-out): out=[$got] exit=$ec want=[$2]/$3"; fail=1; fi
}

# (riscv64): emit `test/<name>.al` to RISC-V64 GAS, assemble+link with the cross binutils
# (riscv64-unknown-linux-gnu-{as,ld}), run under qemu-riscv64, check the exit code. SKIPS if the cross
# toolchain + qemu-riscv64 are absent. ulimit -c 0 so an ebreak trap dumps no core into the repo.
run_rv64() { # name, want
  command -v riscv64-unknown-linux-gnu-as >/dev/null 2>&1 && command -v qemu-riscv64 >/dev/null 2>&1 || { echo "skip $1: riscv64 toolchain absent"; return; }
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  s="$T/e2e_rv_$1.s"; o="$T/e2e_rv_$1.o"; elf="$T/e2e_rv_$1.elf"
  "$CC" riscv64 "$src" > "$s" 2>/dev/null || { echo "FAIL $1(rv64): emit"; fail=1; return; }
  riscv64-unknown-linux-gnu-as "$s" -o "$o" 2>/dev/null || { echo "FAIL $1(rv64): as"; fail=1; return; }
  riscv64-unknown-linux-gnu-ld "$o" -o "$elf" 2>/dev/null || { echo "FAIL $1(rv64): ld"; fail=1; return; }
  _e2e_exec qemu-riscv64 "$elf" >/dev/null 2>&1
  got=$?
  if _e2e_runtime_failure "$1(rv64)" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   $1(rv64): $got"; else echo "FAIL $1(rv64): got $got want $2"; fail=1; fi
}

# §8.3 riscv64 print: run under qemu-riscv64, check BOTH stdout and exit code.
run_rv64_out() { # name, want-out, want-exit
  command -v riscv64-unknown-linux-gnu-as >/dev/null 2>&1 && command -v qemu-riscv64 >/dev/null 2>&1 || { echo "skip $1: riscv64 toolchain absent"; return; }
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  s="$T/e2e_rv_$1.s"; o="$T/e2e_rv_$1.o"; elf="$T/e2e_rv_$1.elf"
  "$CC" riscv64 "$src" > "$s" 2>/dev/null || { echo "FAIL $1(rv64-out): emit"; fail=1; return; }
  riscv64-unknown-linux-gnu-as "$s" -o "$o" 2>/dev/null || { echo "FAIL $1(rv64-out): as"; fail=1; return; }
  riscv64-unknown-linux-gnu-ld "$o" -o "$elf" 2>/dev/null || { echo "FAIL $1(rv64-out): ld"; fail=1; return; }
  _e2e_exec_capture "$T/e2e_$1.rv64.stdout" qemu-riscv64 "$elf" 2>/dev/null; ec=$?
  got="$(<"$T/e2e_$1.rv64.stdout")"
  if _e2e_runtime_failure "$1(rv64-out)" "$ec"; then return; fi
  if [ "$got" = "$2" ] && [ "$ec" = "$3" ]; then echo "ok   $1(rv64-out): out+exit"; else echo "FAIL $1(rv64-out): out=[$got] exit=$ec want=[$2]/$3"; fail=1; fi
}

check_reject() { # name
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  "$CC" check "$src" >/dev/null 2>&1; got=$?
  if [ "$got" = 1 ]; then echo "ok   $1: rejected"; else echo "FAIL $1: check rc=$got want 1"; fail=1; fi
}

# Assert the CHECK-path diagnostic as well as its non-zero verdict. This is the check-subcommand twin
# of `build_reject_has`; a shared pre-emission fence must not only reject but retain its source location
# and intended wording on the type-check-only surface.
check_reject_has() { # name, needle
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  out="$T/e2e_$1.checkout"; err="$T/e2e_$1.checkerr"
  "$CC" check "$src" >"$out" 2>"$err"; got=$?
  if [ "$got" = 0 ]; then echo "FAIL $1: check accepted, want a located reject"; fail=1; return; fi
  if [ -s "$out" ]; then echo "FAIL $1: check rc=$got but $(wc -c < "$out") bytes reached stdout"; fail=1; return; fi
  if grep -qF "$2" "$err"; then echo "ok   $1: check rejected with the diagnostic"
  else echo "FAIL $1: check rc=$got but the diagnostic is missing [$2]"; fail=1; fi
}

check_accept() { # name
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  "$CC" check "$src" >/dev/null 2>&1; got=$?
  if [ "$got" = 0 ]; then echo "ok   $1: accepted"; else echo "FAIL $1: check rc=$got want 0"; fail=1; fi
}

# Assert the BUILD (lower) FAILS LOUD — for a construct the lean lower rejects with a panic that sema
# (`check`) does not model, so it can't use check_reject. A non-zero build rc = the fail-loud we want
# (the alternative, a valid binary with a wrong result, would be the forbidden silent miscompile).
build_reject() { # name
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  out="$T/e2e_$1.out"
  "$CC" -o "$out" "$src" >/dev/null 2>&1; got=$?
  if [ "$got" = 0 ]; then echo "FAIL $1: build succeeded, want fail-loud"; fail=1; return; fi
  if [ -e "$out" ]; then echo "FAIL $1: rejected but left an output artifact"; fail=1; return; fi
  echo "ok   $1: build rejected"
}

# Assert the BUILD fails with a SPECIFIC diagnostic — stronger than `build_reject`, which a fail-loud
# ACCIDENT also satisfies: before `require_reservation`, `reject_narrow_slot_rebind` killed the compiler
# with an internal overflow trap (SIGILL, core dumped, EMPTY stderr) and a bare `build_reject` would have
# called that a pass. The needle is what gives such a fixture teeth.
# The three EMIT-to-stdout surfaces (`alatyr wat|aarch64|riscv64 <file>`) must run the same check the `-o`
# build path runs BEFORE emitting: an ill-typed program must exit non-zero with the SAME located
# `alatyr: check: …` diagnostic and emit NOTHING. Measured before that landed, these surfaces exited 0 and
# printed 34/44/54 lines of code for a program `-o` rejects — three of the four emit entry points handing a
# user machine code for a program the compiler knows is wrong. All three facts are asserted separately: a
# bare non-zero exit is also what a crash gives, and a non-zero exit after a partial emit would still have
# leaked code to stdout. No existing helper can express this: `run_wat`/`check_wat_has` treat a non-zero emit
# as a HARNESS failure, `build_reject*` drives `-o`, and `check_reject` drives `check`.
emit_reject_has() { # backend, name, needle
  src="$E2E_TEST/$2.al"
  [ -f "$src" ] || { echo "MISS $2: no $src"; fail=1; return; }
  out="$T/e2e_$2.$1.emit"; err="$T/e2e_$2.$1.emiterr"
  "$CC" "$1" "$src" > "$out" 2>"$err"; got=$?
  if [ "$got" = 0 ]; then echo "FAIL $2($1-reject): exit 0 with $(wc -c < "$out") bytes emitted, want a located reject"; fail=1; return; fi
  if [ -s "$out" ]; then echo "FAIL $2($1-reject): rc=$got but $(wc -c < "$out") bytes reached stdout"; fail=1; return; fi
  if ! grep -qF "$3" "$err"; then echo "FAIL $2($1-reject): rc=$got, nothing emitted, but the diagnostic is missing [$3]"; fail=1; return; fi
  echo "ok   $2($1-reject): rejected, nothing emitted"
}

build_reject_has() { # name, needle
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  key="${1//\//_}"
  out="$T/e2e_$key.out"
  err="$T/e2e_$key.err"
  "$CC" -o "$out" "$src" >/dev/null 2>"$err"; got=$?
  if [ "$got" = 0 ]; then echo "FAIL $1: build succeeded, want a located reject"; fail=1; return; fi
  if [ -e "$out" ]; then echo "FAIL $1: rejected but left an output artifact"; fail=1; return; fi
  if grep -qF "$2" "$err"; then echo "ok   $1: build rejected with the diagnostic"
  else echo "FAIL $1: rc=$got but the diagnostic is missing [$2]"; fail=1; fi
}

## `build_reject_has` on the LEGACY x86_64 emitter (`x86-legacy`): a fence the shared IR lifted on the
## default route but the legacy emitter keeps, located (IR-39, #1786; no legacy-x86 fixes, #980).
legacy_reject_has() { # name, needle
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  key="${1//\//_}"
  out="$T/e2e_$key.legacy.out"
  err="$T/e2e_$key.legacy.err"
  "$CC" x86-legacy -o "$out" "$src" >/dev/null 2>"$err"; got=$?
  if [ "$got" = 0 ]; then echo "FAIL $1(x86-legacy): build succeeded, want a located reject"; fail=1; return; fi
  if [ -e "$out" ]; then echo "FAIL $1(x86-legacy): rejected but left an output artifact"; fail=1; return; fi
  if grep -qF "$2" "$err"; then echo "ok   $1(x86-legacy): build rejected with the diagnostic"
  else echo "FAIL $1(x86-legacy): rc=$got but the diagnostic is missing [$2]"; fail=1; fi
}

## Issue #426, the manifest half. `d_manifest_pub_diag` (512 bytes) and `d_manifest_duplicate_diag`
## (768) render two Config/Semantic manifest rejections, and BOTH quote paths the user chose — the
## manifest path, and for the duplicate the conflicting child module's path too. Measured on the
## parent compiler, a package whose manifest sits 611 characters deep printed `rt: StrBuf overflow`
## instead of either diagnostic. The tree is generated in this row's private scratch directory, so
## the four-backend corpus oracle gains no row for a case whose whole point is the LENGTH of a path.
## The `rt: StrBuf overflow` assertion is the load-bearing one: both messages also exit non-zero when
## the compiler aborts, so only the presence of the text distinguishes a refusal from a crash.
issue426_manifest_diag_depth_test() {
  d="$T/issue426_manifest_diag_depth"
  deep="$d"
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    deep="$deep/dircomponent_of_forty_characters_len_$i"
  done
  mkdir -p "$deep/src"
  printf '%s\n' 'main := fn() -> u64 { 0 }' > "$deep/src/main.al"

  issue426_manifest_case() { # case-name, binding text, needle
    case_name="$1"; bind="$2"; needle="$3"
    printf '%s\n' \
      "$bind := Package(version = \"0.1.0\", targets = [" \
      '  Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf,' \
      '         entry = "_start", output = "deepapp"),' \
      '])' > "$deep/package.al"
    err="$d/$case_name.err"; out="$d/$case_name.out"
    ( cd "$deep" && "$CC" build "$deep/package.al" ) >"$out" 2>"$err"; rc=$?
    if [ "$rc" = 0 ]; then
      echo "FAIL issue426_manifest/$case_name: build accepted, want a manifest rejection"; fail=1; return
    fi
    if grep -qF "rt: StrBuf overflow" "$err"; then
      echo "FAIL issue426_manifest/$case_name: rc=$rc but the compiler ABORTED instead of printing the diagnostic"; fail=1; return
    fi
    if ! grep -qF "$needle" "$err"; then
      echo "FAIL issue426_manifest/$case_name: rc=$rc but the diagnostic is missing [$needle]"; fail=1; return
    fi
    if ! grep -qF "$deep/package.al" "$err"; then
      echo "FAIL issue426_manifest/$case_name: rc=$rc but the ${#deep} character manifest path was not printed"; fail=1; return
    fi
    echo "ok   issue426_manifest/$case_name: $(wc -c < "$err") byte diagnostic printed, not an overflow abort"
  }

  ## `pub` on the Package handle — the Config rejection, and the shorter of the two buffers.
  issue426_manifest_case pub_app "pub app" "must be private; \`pub\` is not allowed on a Package handle in"
  ## the binding name collides with `src/main.al` — the Semantic rejection, which additionally quotes
  ## the child module's own path, so two long paths decide the length.
  issue426_manifest_case name_collides_with_child main "conflicts with child module"
}

# Issue #174 / Declarations §1.2 + Grammar §3.1 — every value expression is name-checked even when
# its result is discarded, and a known struct's field name is checked on both reads and writes. The
# sources are generated in this row's private scratch directory so the regression does not add rows to
# the four-backend corpus oracle. Each negative case proves check/build parity, a located diagnostic, and
# no output artifact; the positive cases preserve valid pointless expressions and the corresponding good
# names. This is intentionally stronger than a bare non-zero assertion: a crash or a partial build is not
# a semantic refusal.
issue174_name_resolution_test() {
  d="$T/issue174_name_resolution"
  mkdir -p "$d"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  mut count : u64 = 0' \
    '  cout = 5' \
    '  return count' \
    '}' > "$d/assignment.al"
  printf '%s\n' \
    'S := struct {' \
    '  a : u64' \
    '}' \
    'main := fn() -> u64 {' \
    '  s := S(a = 7)' \
    '  return s.nope' \
    '}' > "$d/field_read.al"
  printf '%s\n' \
    'S := struct {' \
    '  a : u64' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut s := S(a = 0)' \
    '  s.nope = 5' \
    '  return s.a' \
    '}' > "$d/field_write.al"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  if missing_condition { return 1 }' \
    '  return 42' \
    '}' > "$d/condition.al"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  foo()' \
    '  return 42' \
    '}' > "$d/call.al"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  missing_name' \
    '  return 42' \
    '}' > "$d/bare.al"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  mut count : u64 = 0' \
    '  count = 5' \
    '  return count' \
    '}' > "$d/assignment_ok.al"
  printf '%s\n' \
    'S := struct { a : u64 }' \
    'main := fn() -> u64 {' \
    '  mut s := S(a = 0)' \
    '  s.a = 5' \
    '  return s.a' \
    '}' > "$d/field_ok.al"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  present := true' \
    '  if present { return 42 }' \
    '  return 0' \
    '}' > "$d/condition_ok.al"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  value := 7' \
    '  5' \
    '  value' \
    '  return 42' \
    '}' > "$d/pointless_ok.al"

  issue174_reject() { # name, source line
    n="$1"; want_line="$2"; src="$d/$n.al"
    co="$d/$n.check.out"; ce="$d/$n.check.err"
    "$CC" check "$src" >"$co" 2>"$ce"; crc=$?
    if [ "$crc" != 1 ] || [ -s "$co" ] || ! grep -qF "unbound name" "$ce" || ! grep -qF "at line $want_line" "$ce"; then
      echo "FAIL issue174/$n(check): rc=$crc or output/diagnostic mismatch [$(<"$ce")]"; fail=1; return
    fi
    bo="$d/$n.bin"; be="$d/$n.build.err"
    "$CC" -o "$bo" "$src" >"$d/$n.build.out" 2>"$be"; brc=$?
    if [ "$brc" != 1 ] || [ -e "$bo" ] || ! grep -qF "unbound name" "$be" || ! grep -qF "at line $want_line" "$be"; then
      echo "FAIL issue174/$n(build): rc=$brc or artifact/diagnostic mismatch [$(<"$be")]"; fail=1; return
    fi
    echo "ok   issue174/$n: check/build rejected with located unbound-name diagnostic"
  }
  issue174_run() { # name, expected exit
    n="$1"; want="$2"; src="$d/$n.al"; out="$d/$n.bin"
    "$CC" -o "$out" "$src" >"$d/$n.run.out" 2>"$d/$n.run.err" || { echo "FAIL issue174/$n: compile/link"; fail=1; return; }
    _e2e_exec "$out" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "issue174/$n" "$got"; then return; fi
    if [ "$got" = "$want" ]; then echo "ok   issue174/$n: $got"; else echo "FAIL issue174/$n: got $got want $want"; fail=1; fi
  }

  issue174_reject assignment 3
  issue174_reject field_read 6
  issue174_reject field_write 6
  issue174_reject condition 2
  issue174_reject call 2
  issue174_reject bare 2
  issue174_run assignment_ok 5
  issue174_run field_ok 5
  issue174_run condition_ok 42
  issue174_run pointless_ok 42
}

## Issue #298 / Declarations §3.1 + Memory §1.6 — path stores must use the root binding's mutability,
## not only the bare-name re-assignment path. These generated fixtures stay in the gate's private scratch
## directory: the five negative forms and one positive control exercise check/build without changing the
## per-file corpus oracle. The negative sources contain no diagnostic wording, so the needle cannot pass
## by matching fixture documentation.
## Issue #411 / Memory §1.6 + Grammar §3.3 — a str LITERAL element is not an assignable place, and the
## refusal must not widen to the writable neighbours. Both edges of the fence are proved from the gate's
## private scratch directory, so they cost the per-file corpus oracle nothing: the runtime-index and
## compound spellings of the same non-place target must be refused WHERE THEY ARE WRITTEN on both check
## and build, while a legal array-element write standing next to two literal byte READS must still run.
## The negative sources quote no diagnostic wording, so the needle cannot pass by matching fixture text.
issue411_literal_elem_assign_test() {
  local d="$T/issue411_literal_elem_assign"
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue411_literal_elem_assign: scratch"; fail=1; return; }
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  i := 1' \
    '  "abc"[i] = 65' \
    '  7' \
    '}' > "$d/runtime_index.al"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  "abc"[0] += 1' \
    '  7' \
    '}' > "$d/compound.al"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  mut a : [u64; 3] = [11, 22, 33]' \
    '  a[1] = 44' \
    '  if a[0] != 11 { return 100 }' \
    '  if a[1] != 44 { return 101 }' \
    '  if a[2] != 33 { return 102 }' \
    '  if u64("abc"[0]) != 97 { return 103 }' \
    '  if u64("abc"[2]) != 99 { return 104 }' \
    '  return 73' \
    '}' > "$d/writable_neighbours.al"

  issue411_reject() { # name, source line
    local n="$1" want_line="$2" src="$d/$1.al"
    local co="$d/$1.check.out" ce="$d/$1.check.err"
    "$CC" check "$src" >"$co" 2>"$ce"; crc=$?
    if [ "$crc" != 1 ] || [ -s "$co" ] || ! grep -qF "cannot assign to an element of a string literal" "$ce" || ! grep -qF "at line $want_line" "$ce"; then
      echo "FAIL issue411/$n(check): rc=$crc or output/diagnostic mismatch [$(<"$ce")]"; fail=1; return
    fi
    local bo="$d/$1.bin" be="$d/$1.build.err"
    "$CC" -o "$bo" "$src" >"$d/$1.build.out" 2>"$be"; brc=$?
    if [ "$brc" != 1 ] || [ -e "$bo" ] || ! grep -qF "cannot assign to an element of a string literal" "$be" || ! grep -qF "at line $want_line" "$be"; then
      echo "FAIL issue411/$n(build): rc=$brc or artifact/diagnostic mismatch [$(<"$be")]"; fail=1; return
    fi
    echo "ok   issue411/$n: refused at line $want_line on check and build, no artifact"
  }

  issue411_reject runtime_index 3
  issue411_reject compound 2

  local wo="$d/writable_neighbours.bin"
  if ! "$CC" -o "$wo" "$d/writable_neighbours.al" >"$d/writable_neighbours.build.out" 2>"$d/writable_neighbours.build.err"; then
    echo "FAIL issue411/writable_neighbours: a legal element write was rejected [$(<"$d/writable_neighbours.build.err")]"; fail=1; return
  fi
  "$wo" >/dev/null 2>&1; local wrc=$?
  if [ "$wrc" != 73 ]; then
    echo "FAIL issue411/writable_neighbours: exit $wrc want 73 - an array element write beside two literal byte reads"; fail=1; return
  fi
  echo "ok   issue411/writable_neighbours: array element write and literal byte reads unchanged (exit 73)"
}

issue298_immutable_places_test() {
  local d="$T/issue298_immutable_places"
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue298_immutable_places: scratch"; fail=1; return; }
  printf '%s\n' \
    'S := struct {' \
    '  f : u64' \
    '}' \
    'main := fn() -> u64 {' \
    '  s := S(f = 1)' \
    '  s.f = 9' \
    '  return s.f' \
    '}' > "$d/field.al"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  a := [1, 2, 3]' \
    '  a[0] = 9' \
    '  return a[0]' \
    '}' > "$d/array.al"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  a := [1, 2, 3]' \
    '  s := a[0..3]' \
    '  s[0] = 9' \
    '  return s[0]' \
    '}' > "$d/slice.al"
  printf '%s\n' \
    'G : u64 = 1' \
    'main := fn() -> u64 {' \
    '  G = 9' \
    '  return G' \
    '}' > "$d/global.al"
  printf '%s\n' \
    'Inner := struct { f : u64 }' \
    'Outer := struct { inner : Inner }' \
    'main := fn() -> u64 {' \
    '  s := Outer(inner = Inner(f = 1))' \
    '  s.inner.f = 9' \
    '  return s.inner.f' \
    '}' > "$d/nested.al"
  printf '%s\n' \
    'Inner := struct { f : u64 }' \
    'Outer := struct { inner : Inner }' \
    'mut G : u64 = 1' \
    'main := fn() -> u64 {' \
    '  mut s := Outer(inner = Inner(f = 1))' \
    '  s.inner.f = 9' \
    '  mut a : [u64; 3] = [1, 2, 3]' \
    '  a[0] = 7' \
    '  mut view := a[0..3]' \
    '  view[1] = 6' \
    '  G = 5' \
    '  return s.inner.f + a[0] + view[1] + G' \
    '}' > "$d/mutable.al"
  printf '%s\n' \
    'Inner := struct { f : u64 }' \
    'Outer := struct { inner : Inner }' \
    'main := fn() -> u64 {' \
    '  s : Outer' \
    '  s.inner.f = 9' \
    '  a : [u64; 2]' \
    '  a[0] = 8' \
    '  return s.inner.f + a[0]' \
    '}' > "$d/first_write.al"

  issue298_reject() { # name, source line
    local n="$1" want_line="$2" src="$d/$1.al"
    local co="$d/$1.check.out" ce="$d/$1.check.err"
    "$CC" check "$src" >"$co" 2>"$ce"; crc=$?
    if [ "$crc" != 1 ] || [ -s "$co" ] || ! grep -qF "immutable binding" "$ce" || ! grep -qF "at line $want_line" "$ce"; then
      echo "FAIL issue298/$n(check): rc=$crc or output/diagnostic mismatch [$(<"$ce")]"; fail=1; return
    fi
    local bo="$d/$1.bin" be="$d/$1.build.err"
    "$CC" -o "$bo" "$src" >"$d/$1.build.out" 2>"$be"; brc=$?
    if [ "$brc" != 1 ] || [ -e "$bo" ] || ! grep -qF "immutable binding" "$be" || ! grep -qF "at line $want_line" "$be"; then
      echo "FAIL issue298/$n(build): rc=$brc or artifact/diagnostic mismatch [$(<"$be")]"; fail=1; return
    fi
    echo "ok   issue298/$n: check/build rejected with located immutable-binding diagnostic"
  }
  issue298_reject field 6
  issue298_reject array 3
  issue298_reject slice 4
  issue298_reject global 3
  issue298_reject nested 5

  local src="$d/mutable.al" out="$d/mutable.bin"
  "$CC" check "$src" >/dev/null 2>&1 || { echo "FAIL issue298/mutable: check"; fail=1; return; }
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL issue298/mutable: build"; fail=1; return; }
  _e2e_exec "$out" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "issue298/mutable" "$got"; then return; fi
  if [ "$got" = 27 ]; then echo "ok   issue298/mutable: mut field/path/index/slice/global writes run 27"; else echo "FAIL issue298/mutable: got $got want 27"; fail=1; fi

  src="$d/first_write.al"; out="$d/first_write.bin"
  "$CC" check "$src" >/dev/null 2>&1 || { echo "FAIL issue298/first_write: check"; fail=1; return; }
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL issue298/first_write: build"; fail=1; return; }
  _e2e_exec "$out" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "issue298/first_write" "$got"; then return; fi
  if [ "$got" = 17 ]; then echo "ok   issue298/first_write: immutable field/index first writes run 17"; else echo "FAIL issue298/first_write: got $got want 17"; fail=1; fi
}

## Issue #299 / Types §4.1 + §5.4 — direct user brands carry nominal identity in sema. These generated
## sources stay in the row's private scratch directory: the negative branch must fail only after the
## resolver stops returning UNKNOWN for the two declared brands, while the same-brand control remains
## accepted. No conversion-lattice, generic-payload, alias, wrapper, lowering, or oracle behavior is
## asserted here. The control converts explicitly (`u64(if … { a } else { a })`): returning the brand
## `A` from a `u64` function is §4.2's implicit brand -> underlying crossing, refused once
## `check_expr`'s `If` arm reports the join's type (#716); it was accepted only while that arm never ran.
issue299_brand_identity_test() {
  local d="$T/issue299_brand_identity"
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue299_brand_identity: scratch"; fail=1; return; }
  printf '%s\n' \
    'A := brand(u64)' \
    'B := brand(u64)' \
    'main := fn() -> u64 {' \
    '  a : A = A(1)' \
    '  b : B = B(2)' \
    '  return if true { a } else { b }' \
    '}' > "$d/sibling.al"
  printf '%s\n' \
    'A := brand(u64)' \
    'main := fn() -> u64 {' \
    '  a : A = A(1)' \
    '  return u64(if true { a } else { a })' \
    '}' > "$d/same.al"

  local src="$d/sibling.al" co="$d/sibling.check.out" ce="$d/sibling.check.err"
  "$CC" check "$src" >"$co" 2>"$ce"; crc=$?
  if [ "$crc" = 0 ] || [ -s "$co" ] || ! grep -qF "type mismatch" "$ce" || ! grep -qF "at line 6" "$ce"; then
    echo "FAIL issue299/sibling(check): rc=$crc or diagnostic mismatch [$(<"$ce")]"; fail=1
  else
    echo "ok   issue299/sibling(check): distinct brands rejected at line 6"
  fi
  local bo="$d/sibling.bin" be="$d/sibling.build.err"
  "$CC" -o "$bo" "$src" >"$d/sibling.build.out" 2>"$be"; brc=$?
  if [ "$brc" = 0 ] || [ -e "$bo" ] || ! grep -qF "type mismatch" "$be" || ! grep -qF "at line 6" "$be"; then
    echo "FAIL issue299/sibling(build): rc=$brc or artifact/diagnostic mismatch [$(<"$be")]"; fail=1
  else
    echo "ok   issue299/sibling(build): distinct brands rejected at line 6 without artifact"
  fi

  src="$d/same.al"; bo="$d/same.bin"
  "$CC" check "$src" >/dev/null 2>"$d/same.check.err"; crc=$?
  "$CC" -o "$bo" "$src" >/dev/null 2>"$d/same.build.err"; brc=$?
  if [ "$crc" != 0 ] || [ "$brc" != 0 ] || [ ! -x "$bo" ]; then
    echo "FAIL issue299/same: check=$crc build=$brc"; fail=1; return
  fi
  _e2e_exec "$bo" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "issue299/same" "$got"; then return; fi
  if [ "$got" = 1 ]; then echo "ok   issue299/same: same brand remains accepted"; else echo "FAIL issue299/same: got $got want 1"; fail=1; fi
}

## Issue #299 / #544 stage 0 — the brand-identity CENSUS instrument in `src/sema.al` must be
## NON-EMPTY and BEHAVIOUR-NEUTRAL, and both halves are asserted here because either one alone is
## worthless. A census that counts nothing proves nothing about the cost of the coming refusal
## (#507: an instrumented build can report confidently and wrongly), and a census that changed what
## the compiler accepts would be the refusal it is explicitly not allowed to be yet.
##
## The instrument writes to file descriptor 99. An ordinary invocation does not have it open, so the
## `write` fails with EBADF and nothing is emitted anywhere; a census run redirects it to a file. The
## planted program below carries exactly one of each Types §4.2/§4.3/§5.4 class — B1 (a named raw base
## type into a brand annotation), B1R (a brand into a raw annotation), B2 (a sibling brand at a call
## argument), B3 (a brand over a different block), B4 (one operator over two brands). Its twin
## declares no brand and must produce no row at all.
##
## UPDATED when the REFUSAL landed. When this row was written every one of those five crossings was
## ACCEPTED, and asserting that was the whole point: the cost of refusing had to be measured before it
## could be paid. The census answered zero over the tree, the refusal followed, and the same planted
## program is now REJECTED — so the assertions move from "counted and still runs" to "counted AND
## refused", and the run/accept half is carried by an EXPLICIT twin instead. The instrument itself is
## unchanged and still classifies every crossing; that is what these rows still prove, and it is why
## the rows are asserted at all: a classifier that stopped seeing a crossing would make the next
## census read zero for the wrong reason.
## Issue #299 / Types §4.2-§4.3 + §5.4 — the NESTED field STORE sink, `s.t.y = b`. PR #593 refused
## the FLAT spelling (`s.x = b`) and its fixture called that "the LAST unhooked way to launder a
## sibling into a brand-typed slot". It was not the last one: the nested path reaches the identical
## `A`-typed slot through `Stmt::FieldPathAssign`, whose conformance runs through a different walker
## (`sema_nested_field_path_value_bad`) that ends in `ty_compat`, where every tag-8 brand is
## compatible with every other. Measured on `main` ee65ac7 the parent compiled this program at rc 0
## and it RAN TO 2 — the sibling `B(2)` written into the `A`-typed leaf and read back out.
##
## The program is written in this row's scratch directory, not under `test/`, for the reason #310's
## row above gives: a tracked fixture would add four rows to `scripts/corpus.manifest`, which is a
## maintainer-owned oracle and a lane never touches. What it costs is the manifest's per-file row for
## this shape, and that is the oracle's own coverage question, not a reason to skip the refusal.
##
## It checks BOTH directions and the instrument beside them, because a refusal with no control passes
## on a fence that refuses everything: the crossing must be refused and LOCATED, the same path written
## explicitly must still build and RUN, and the census must COUNT the nested sink it now reaches —
## zero rows here is what #688 calls a blind instrument.
issue299_nested_field_store_test() {
  local d="$T/issue299_nested_field_store"
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue299_nested_field_store: scratch"; fail=1; return; }
  ## Line 8 is the crossing; the diagnostic must point there and not at the root `s` two tokens away.
  printf '%s\n' \
    'A := brand(u64)' \
    'B := brand(u64)' \
    'Inner := struct { y : A }' \
    'Outer := struct { t : Inner }' \
    'main := fn() -> u64 {' \
    '  b : B = B(2)' \
    '  mut s := Outer(t = Inner(y = A(4)))' \
    '  s.t.y = b' \
    '  return u64(s.t.y)' \
    '}' > "$d/nested.al"
  printf '%s\n' \
    'A := brand(u64)' \
    'Inner := struct { y : A }' \
    'Outer := struct { t : Inner }' \
    'main := fn() -> u64 {' \
    '  mut s := Outer(t = Inner(y = A(4)))' \
    '  s.t.y = A(6)' \
    '  return u64(s.t.y)' \
    '}' > "$d/nested_legal.al"

  ## (1) the refusal, located at the crossing.
  local co="$d/nested.check.out" ce="$d/nested.check.err"
  "$CC" check "$d/nested.al" >"$co" 2>"$ce"; local crc=$?
  if [ "$crc" = 0 ] || [ -s "$co" ] || ! grep -qF "implicit brand conversion" "$ce" || ! grep -qF "at line 8" "$ce"; then
    echo "FAIL issue299/nested-store(check): rc=$crc or diagnostic mismatch [$(<"$ce")]"; fail=1
  else
    echo "ok   issue299/nested-store(check): a sibling brand into a nested brand field is refused at line 8"
  fi

  ## (2) all four backends REFUSE it. The rule is decided in `check` and is target-independent, so an
  ## x86-only refusal would prove one surface and name four; the emitted stream must stay empty.
  local b be rc
  for b in wat aarch64 riscv64; do
    be="$d/nested.$b.emit.err"
    "$CC" "$b" "$d/nested.al" >"$d/nested.$b.emit.out" 2>"$be"; rc=$?
    if [ "$rc" = 0 ] || [ -s "$d/nested.$b.emit.out" ] || ! grep -qF "implicit brand conversion" "$be"; then
      echo "FAIL issue299/nested-store($b): rc=$rc emitted=$(wc -c <"$d/nested.$b.emit.out") bytes [$(<"$be")]"; fail=1
    else
      echo "ok   issue299/nested-store($b): rejected, nothing emitted"
    fi
  done

  ## (3) the CONTROL, both directions. A fence that refuses every nested store passes (1) and (2) too,
  ## so the explicit spelling must BUILD and RUN to its own value — 6, which is not 4, proving the
  ## store happened — and must count ZERO census rows.
  local bo="$d/nested_legal.bin"
  "$CC" -o "$bo" "$d/nested_legal.al" >/dev/null 2>"$d/nested_legal.build.err"; local lrc=$?
  if [ "$lrc" != 0 ] || [ ! -x "$bo" ]; then
    echo "FAIL issue299/nested-store(legal-build): rc=$lrc [$(<"$d/nested_legal.build.err")]"; fail=1; return
  fi
  _e2e_exec "$bo" >/dev/null 2>&1; local got=$?
  if _e2e_runtime_failure "issue299/nested-store" "$got"; then return; fi
  if [ "$got" != 6 ]; then echo "FAIL issue299/nested-store(legal-run): got $got want 6"; fail=1; else
    echo "ok   issue299/nested-store: the explicit same-brand store still builds, runs and writes 6"
  fi

  ## (4) the census reaches the sink it was blind to (#688): the refused crossing still produces one
  ## B2 row naming the nested store, and the legal program produces none while its `sinks=` counter
  ## proves the nested sink was VISITED and judged clean. Without that counter the two zeros —
  ## "nothing crossed" and "nothing was ever looked at" — are the same number.
  "$CC" check "$d/nested.al" 99>"$d/nested.rows" >/dev/null 2>&1
  local nrows; nrows=$(grep '^#299 ' "$d/nested.rows" | grep -vc ' SUMMARY ')
  if [ "$nrows" != 1 ] || ! grep -qF '#299 B2' "$d/nested.rows" || ! grep -qF 's.t.y = b' "$d/nested.rows"; then
    echo "FAIL issue299/nested-store(census): rows=$nrows want 1 class B2 [$(<"$d/nested.rows")]"; fail=1
  else
    echo "ok   issue299/nested-store(census): the nested field store produces one counted B2 row"
  fi
  "$CC" check "$d/nested_legal.al" 99>"$d/nested_legal.rows" >/dev/null 2>&1
  local lrows lsinks
  lrows=$(grep '^#299 ' "$d/nested_legal.rows" | grep -vc ' SUMMARY ')
  lsinks=$(sed -n 's/^#299 SUMMARY .* sinks=\([0-9]*\) .*/\1/p' "$d/nested_legal.rows" | tail -1)
  if [ "$lrows" != 0 ] || [ -z "$lsinks" ] || [ "$lsinks" -lt 1 ]; then
    echo "FAIL issue299/nested-store(census-legal): rows=$lrows sinks=${lsinks:-none} want rows=0 sinks>=1 [$(<"$d/nested_legal.rows")]"; fail=1
  else
    echo "ok   issue299/nested-store(census-legal): zero rows with sinks=$lsinks visited, so the zero means clean"
  fi
}

issue299_brand_probe_census_test() {
  local d="$T/issue299_brand_probe"
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue299_brand_probe: scratch"; fail=1; return; }
  printf '%s\n' \
    'A := brand(u64)' \
    'B := brand(u64)' \
    'C := brand(u8)' \
    'takeA := fn(x : A) -> u64 { u64(x) }' \
    'main := fn() -> u64 {' \
    '  p : A = u64(1)' \
    '  q : u64 = A(2)' \
    '  r := takeA(B(3))' \
    '  s := takeA(C(4))' \
    '  t : u64 = A(5) + B(6)' \
    '  return 42' \
    '}' > "$d/all.al"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  p : u64 = 1' \
    '  q : u64 = p + 2' \
    '  return 42' \
    '}' > "$d/none.al"

  ## (1) the census channel CLOSED — the ordinary invocation. Not one census row may reach a stream
  ## the caller can see, and the verdict must be the refusal's own: rc 1, empty stdout, the brand
  ## class on stderr. That the instrument is silent is the load-bearing half; the row would also pass
  ## on a compiler that printed rows to stderr if only the exit status were checked.
  "$CC" check "$d/all.al" >"$d/closed.out" 2>"$d/closed.err"; local crc=$?
  if [ "$crc" = 0 ] || [ -s "$d/closed.out" ] || ! grep -qF "implicit brand conversion" "$d/closed.err"; then
    echo "FAIL issue299/probe(closed): rc=$crc out=$(wc -c <"$d/closed.out") err=[$(<"$d/closed.err")]"; fail=1; return
  fi
  if grep -qF "#299 " "$d/closed.err"; then
    echo "FAIL issue299/probe(closed): a census row reached stderr [$(grep -F '#299 ' "$d/closed.err")]"; fail=1; return
  fi
  echo "ok   issue299/probe: with fd 99 closed the instrument writes nothing and the sinks are refused"

  ## (2) the census channel OPEN — one row per class, and the classes are the ones §4.2 separates.
  "$CC" check "$d/all.al" 99>"$d/rows" >"$d/open.out" 2>"$d/open.err"; local orc=$?
  if [ "$orc" != "$crc" ] || ! cmp -s "$d/open.out" "$d/closed.out" || ! cmp -s "$d/open.err" "$d/closed.err"; then
    echo "FAIL issue299/probe(open): opening the census channel moved rc or a diagnostic (rc=$orc)"; fail=1; return
  fi
  local miss=0 k n
  for k in B1 B1R B2 B3 B4; do
    n=$(awk -v c="$k" '$2 == c' "$d/rows" | wc -l)
    [ "$n" = 1 ] || { echo "FAIL issue299/probe: class $k appears $n times, want 1"; miss=1; }
  done
  [ "$miss" = 0 ] || { fail=1; return; }
  ## and NO summary: `brand_probe_summary` sits on `check_program`'s accepting exit, so a run that
  ## prints rows but no SUMMARY is a run that was refused before the walk ended — which is exactly
  ## what a counted-and-refused crossing looks like, and is the receipt the instrument was given.
  if grep -qF ' SUMMARY ' "$d/rows"; then
    echo "FAIL issue299/probe: the refused program still reached the accepting exit [$(grep SUMMARY "$d/rows")]"; fail=1; return
  fi
  echo "ok   issue299/probe: five refused brand crossings still counted, one per §4.2 class, and no accepting receipt"

  ## (3) the ZERO control — a program with no brand declaration must yield no row, so a future census
  ## reading 0 means "nothing to count", not "the instrument stopped working".
  "$CC" check "$d/none.al" 99>"$d/none.rows" >/dev/null 2>&1; local nrc=$?
  local nrows; nrows=$(grep -c -v ' SUMMARY ' "$d/none.rows")
  if [ "$nrc" != 0 ] || [ "$nrows" != 0 ] || ! grep -qF '#299 SUMMARY brands=0 prelude=0 sinks=0 hits=0 lost=0' "$d/none.rows"; then
    echo "FAIL issue299/probe(zero): rc=$nrc rows=$nrows [$(<"$d/none.rows")]"; fail=1; return
  fi
  echo "ok   issue299/probe: a brandless program produces zero rows"

  ## (4) the EXPLICIT twin: the same five crossings written the way §4.2 requires. It must build,
  ## run to 42, and produce ZERO census rows — the instrument agreeing with the refusal on both
  ## sides is what makes "the cost of the refusal is zero" a measurement rather than a hope.
  printf '%s\n' \
    'A := brand(u64)' \
    'B := brand(u64)' \
    'C := brand(u8)' \
    'takeA := fn(x : A) -> u64 { u64(x) }' \
    'main := fn() -> u64 {' \
    '  p : A = A(u64(1))' \
    '  q : u64 = u64(A(2))' \
    '  r := takeA(A(u64(B(3))))' \
    '  s := takeA(A(u64(u8(C(4)))))' \
    '  t : u64 = u64(A(5)) + u64(B(6))' \
    '  return 42' \
    '}' > "$d/explicit.al"
  local bo="$d/explicit.bin"
  "$CC" -o "$bo" "$d/explicit.al" >/dev/null 2>"$d/explicit.build.err"; local brc=$?
  if [ "$brc" != 0 ] || [ ! -x "$bo" ]; then
    echo "FAIL issue299/probe(explicit-build): rc=$brc [$(<"$d/explicit.build.err")]"; fail=1; return
  fi
  "$CC" check "$d/explicit.al" 99>"$d/explicit.rows" >/dev/null 2>&1
  local erows; erows=$(grep -c -v ' SUMMARY ' "$d/explicit.rows")
  if [ "$erows" != 0 ] || ! grep -qF '#299 SUMMARY brands=3 prelude=0' "$d/explicit.rows"; then
    echo "FAIL issue299/probe(explicit-census): rows=$erows [$(<"$d/explicit.rows")]"; fail=1; return
  fi
  _e2e_exec "$bo" >/dev/null 2>&1; local got=$?
  if _e2e_runtime_failure "issue299/probe" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   issue299/probe: the EXPLICIT twin of all five classes counts zero rows, builds and runs to 42"
  else echo "FAIL issue299/probe: explicit twin got $got want 42"; fail=1; fi
}

## Issue #299 — the REFUSAL matrix. #561 counted the Types §4.2/§4.3/§5.4 brand crossings and refused
## nothing; the census came back ZERO over `src/`, `lib/` and every tracked fixture, so the refusal
## follows with no tree-preparation stage between them. This row is where the refusal's COVERAGE is
## stated: one case per (class × sink), each asserted on BOTH semantic entry points, with the located
## line, plus the controls that prove it is not over-reach.
##
## Every value is built with `A(1)`/`B(2)`/`C(3)`, never as an annotated integer literal. Written the
## way #299's own table wrote them (`b : B = 2`), five of its six rows used to come back refused by a
## DIFFERENT defect (#563) that fired before the sink was judged; #563 is fixed, and the `lit_mask`
## row below asserts that a literal at its own brand annotation stays accepted.
##
## The programs live in this row's private scratch directory, so the four-backend corpus oracle gains
## no row for a matrix whose whole point is one `check`-level verdict per shape. The tracked
## `reject_brand_sibling_sink` / `accept_brand_*` fixtures carry the four-backend witness.
issue299_brand_refusal_matrix_test() {
  local d="$T/issue299_brand_refusal"
  local nfail=0 nok=0
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue299_brand_refusal: scratch"; fail=1; return; }

  ## the shared prologue every case is written against. Three brands over two blocks, and one
  ## consumer of each of `A` and raw `u64`, so both directions of §4.2's brand class have a sink.
  local pro='A := brand(u64)
B := brand(u64)
C := brand(u8)
take_a := fn(x : A) -> u64 { u64(x) }
take_r := fn(x : u64) -> u64 { x }'

  ## REFUSED: `check` and `-o` must both exit non-zero, write the brand diagnostic located at
  ## `$3`, leave stdout empty and produce no artifact. The needle is the diagnostic's own class
  ## wording; a bare non-zero exit is also what a crash gives, which is why the text is asserted.
  ## `$4` names the diagnostic CLASS expected; it defaults to this refusal's own. Two sinks are
  ## refused by an OLDER fence that runs first — `expr_has_unbound`'s per-argument tag compare, whose
  ## wording ("unbound name") names nothing unbound, a diagnostic-quality defect of the #563 family.
  ## Those rows pass the older needle explicitly rather than being left out: the VERDICT is correct
  ## there, only the class wording is wrong, and asserting it pins today's behaviour so a later
  ## re-classification is a decision somebody makes rather than a silent drift. #716 made it for
  ## `brand_into_raw_arg`: that compare now reports a located `type mismatch` at the argument. #726
  ## made it for the sibling laundered through `A(b)`: once `check_expr`'s `Call` arm runs, the nested
  ## constructor is checked as an expression and the brand refusal reports it, at the same line.
  _brand_reject() { # case, body, want-line [, needle]
    local n="$1" body="$2" line="$3" ndl="${4:-implicit brand conversion}"
    local src="$d/$n.al" co="$d/$n.co" ce="$d/$n.ce" bo="$d/$n.bin" be="$d/$n.be"
    printf '%s\n%s\n' "$pro" "$body" > "$src"
    "$CC" check "$src" >"$co" 2>"$ce"; local crc=$?
    "$CC" -o "$bo" "$src" >/dev/null 2>"$be"; local brc=$?
    if [ "$crc" = 0 ] || [ "$brc" = 0 ] || [ -s "$co" ] || [ -e "$bo" ]; then
      echo "FAIL issue299/refuse/$n: check=$crc build=$brc out=$(wc -c <"$co") artifact=$([ -e "$bo" ] && echo yes || echo no)"
      nfail=$((nfail+1)); return
    fi
    if ! grep -qF "$ndl" "$ce" || ! grep -qF "$ndl" "$be"; then
      echo "FAIL issue299/refuse/$n: rejected, but not by [$ndl]: [$(head -c 120 "$ce")]"
      nfail=$((nfail+1)); return
    fi
    if ! grep -qF "at line $line in" "$ce" || ! grep -qF "at line $line in" "$be"; then
      echo "FAIL issue299/refuse/$n: unlocated or wrong line, want $line [$(head -c 200 "$ce")]"
      nfail=$((nfail+1)); return
    fi
    nok=$((nok+1))
  }

  ## ACCEPTED: both entry points accept, the artifact runs, and it returns `$3`.
  _brand_accept() { # case, body, want-exit
    local n="$1" body="$2" want="$3"
    local src="$d/$n.al" bo="$d/$n.bin"
    printf '%s\n%s\n' "$pro" "$body" > "$src"
    "$CC" check "$src" >/dev/null 2>"$d/$n.ce"; local crc=$?
    "$CC" -o "$bo" "$src" >/dev/null 2>"$d/$n.be"; local brc=$?
    if [ "$crc" != 0 ] || [ "$brc" != 0 ] || [ ! -x "$bo" ]; then
      echo "FAIL issue299/accept/$n: check=$crc build=$brc [$(head -c 200 "$d/$n.ce")$(head -c 200 "$d/$n.be")]"
      nfail=$((nfail+1)); return
    fi
    _e2e_exec "$bo" >/dev/null 2>&1; local got=$?
    if _e2e_runtime_failure "issue299/accept/$n" "$got"; then nfail=$((nfail+1)); return; fi
    if [ "$got" != "$want" ]; then
      echo "FAIL issue299/accept/$n: got $got want $want"; nfail=$((nfail+1)); return
    fi
    nok=$((nok+1))
  }

  ## ---- B2, a SIBLING brand (§5.4: siblings share only the block, never each other) --------------
  _brand_reject sibling_bind 'main := fn() -> u64 {
  b : B = B(2)
  a : A = b
  return u64(a)
}' 8
  _brand_reject sibling_reassign 'main := fn() -> u64 {
  mut a : A = A(1)
  b : B = B(2)
  a = b
  return u64(a)
}' 9
  _brand_reject sibling_arg 'main := fn() -> u64 {
  b : B = B(2)
  return take_a(b)
}' 8
  _brand_reject sibling_ufcs 'main := fn() -> u64 {
  b : B = B(2)
  return b.take_a()
}' 8
  _brand_reject sibling_tail_result 'mk := fn() -> A {
  b : B = B(2)
  b
}
main := fn() -> u64 { return u64(mk()) }' 8
  _brand_reject sibling_early_return 'mk := fn(f : u64) -> A {
  b : B = B(2)
  if f == 1 { return b }
  A(1)
}
main := fn() -> u64 { return u64(mk(1)) }' 8
  _brand_reject sibling_struct_field 'S := struct { x : A }
main := fn() -> u64 {
  b : B = B(2)
  s := S(x = b)
  return u64(s.x)
}' 9
  _brand_reject sibling_nested_struct_field 'T := struct { y : A }
S := struct { t : T }
main := fn() -> u64 {
  b : B = B(2)
  s := S(t = T(y = b))
  return u64(s.t.y)
}' 10
  _brand_reject sibling_ctor_arg 'main := fn() -> u64 {
  b : B = B(2)
  a : A = A(b)
  return u64(a)
}' 8

  ## ---- the two FIELD sinks: a place-path STORE, and a value READ out of a branded field --------
  ## `sibling_struct_field` above is the struct-literal FIELD, judged when the value is CONSTRUCTED.
  ## These are the other two halves of the same surface: writing into an already-built struct, and
  ## taking a value back out of one. Every §4.2 class is put through the store, because the store's
  ## `dst` is the field's declared type and therefore covers the whole classifier, not just B2.
  _brand_reject field_store_sibling 'S := struct { x : A }
main := fn() -> u64 {
  b : B = B(2)
  mut s := S(x = A(4))
  s.x = b
  return u64(s.x)
}' 10
  ## B1 at the store is refused by the OLDER fence that runs first: the field's declared type is
  ## tag 8 and a raw local is tag 1, so `sema_direct_place_value_bad`'s `tag_compat` already says no
  ## — MEASURED on the parent (`main` b61bfa4), where this program is `type mismatch at line 6`
  ## while the sibling and cross-domain twins compile clean. The row passes that needle explicitly
  ## rather than being left out: the verdict is right, and pinning today's wording makes a later
  ## re-classification somebody's decision instead of silent drift.
  _brand_reject field_store_raw 'S := struct { x : A }
main := fn() -> u64 {
  r : u64 = 3
  mut s := S(x = A(4))
  s.x = r
  return u64(s.x)
}' 10 'type mismatch'
  _brand_reject field_store_cross_domain 'S := struct { x : A }
main := fn() -> u64 {
  c : C = C(3)
  mut s := S(x = A(4))
  s.x = c
  return u64(s.x)
}' 10
  _brand_reject field_read_into_raw 'S := struct { x : A }
main := fn() -> u64 {
  s := S(x = A(4))
  fld : u64 = s.x
  return fld
}' 9
  _brand_reject field_read_into_sibling 'S := struct { x : A }
main := fn() -> u64 {
  s := S(x = A(4))
  b : B = s.x
  return u64(b)
}' 9
  _brand_reject field_read_arg 'S := struct { y : B }
main := fn() -> u64 {
  s := S(y = B(2))
  return take_a(s.y)
}' 9
  _brand_reject field_read_binop 'S := struct { y : B }
main := fn() -> u64 {
  a : A = A(1)
  s := S(y = B(2))
  t := a + s.y
  return u64(t)
}' 10

  ## ---- the MODULE-LEVEL value declaration sink ------------------------------------------------
  ## Every sink above is inside a function body. A module-level annotated binding is the one value
  ## sink `check_stmts` never walks: a module binding carries no dedicated type field, so its `: T`
  ## is recovered from source at the DECL site (the way `global_type_span` does), and the §3.1
  ## assignability checks that already run there compare LITERAL tags rather than two typed values.
  ## Every §4.2 class is put through it, because the decl's `dst` is the annotation itself and
  ## therefore covers the whole classifier, not just B2.
  _brand_reject module_global_sibling 'G : A = B(1)
main := fn() -> u64 { return u64(G) }' 6
  _brand_reject module_global_cross_domain 'G : A = C(3)
main := fn() -> u64 { return u64(G) }' 6
  _brand_reject module_global_raw_ctor 'G : A = u64(3)
main := fn() -> u64 { return u64(G) }' 6
  _brand_reject module_global_b1r 'H : u64 = A(1)
main := fn() -> u64 { return H }' 6
  ## …and the two shapes that prove the decl hook is not keyed on the spelling of one line: a `mut`
  ## module binding, and an initializer whose identity comes from a DECLARED CALLEE result rather
  ## than a constructor.
  _brand_reject module_global_mut_sibling 'mut G : A = B(1)
main := fn() -> u64 { return u64(G) }' 6
  _brand_reject module_global_from_call 'mk := fn() -> B { B(2) }
G : A = mk()
main := fn() -> u64 { return u64(G) }' 7

  ## ---- B1 / B1R, the two directions of §4.2's brand class (always explicit) ---------------------
  _brand_reject raw_into_brand_bind 'main := fn() -> u64 {
  r : u64 = 3
  a : A = r
  return u64(a)
}' 8
  _brand_reject raw_into_brand_arg 'main := fn() -> u64 {
  r : u64 = 3
  return take_a(r)
}' 8
  _brand_reject brand_into_raw_bind 'main := fn() -> u64 {
  a : A = A(1)
  r : u64 = a
  return r
}' 8
  ## the same B1R crossing at a CALL ARGUMENT, and a sibling laundered through the constructor at
  ## one: the first is refused by the older per-argument fence that runs first (see `_brand_reject`),
  ## the second by the brand refusal itself since #726.
  _brand_reject brand_into_raw_arg 'main := fn() -> u64 {
  a : A = A(1)
  return take_r(a)
}' 8 'type mismatch'
  _brand_reject sibling_ctor_arg_in_call 'main := fn() -> u64 {
  b : B = B(2)
  return take_a(A(b))
}' 8
  _brand_reject raw_into_brand_tail_result 'mk := fn() -> A {
  r : u64 = 3
  r
}
main := fn() -> u64 { return u64(mk()) }' 8

  ## ---- B3, a brand over a DIFFERENT block — not even a brand conversion ------------------------
  _brand_reject cross_domain_bind 'main := fn() -> u64 {
  c : C = C(3)
  a : A = c
  return u64(a)
}' 8
  _brand_reject cross_domain_arg 'main := fn() -> u64 {
  c : C = C(3)
  return take_a(c)
}' 8
  _brand_reject cross_domain_ctor_arg 'main := fn() -> u64 {
  c : C = C(3)
  a : A = A(c)
  return u64(a)
}' 8

  ## ---- B4, one operator over two brands (§5.4 gives each brand its own operation set) ----------
  _brand_reject sibling_add 'main := fn() -> u64 {
  a : A = A(1)
  b : B = B(2)
  s := a + b
  return u64(s)
}' 9
  _brand_reject sibling_compare_stmt 'main := fn() -> u64 {
  a : A = A(1)
  b : B = B(2)
  if a == b { return 1 }
  return 0
}' 9
  _brand_reject sibling_compare_tail_if 'main := fn() -> u64 {
  a : A = A(1)
  b : B = B(2)
  if a == b { 1 } else { 0 }
}' 9
  _brand_reject sibling_while_cond 'main := fn() -> u64 {
  a : A = A(1)
  b : B = B(2)
  while a == b { return 1 }
  return 0
}' 9

  ## ---- CONTROL 1: the explicit spelling of every class is accepted and CORRECT -----------------
  _brand_accept explicit_every_class 'main := fn() -> u64 {
  r : u64 = 3
  b : B = B(4)
  c : C = C(5)
  a : A = A(r)
  if take_a(A(r)) != 3 { return 1 }
  if take_r(u64(a)) != 3 { return 2 }
  if take_a(A(u64(b))) != 4 { return 3 }
  if take_a(A(u64(u8(c)))) != 5 { return 4 }
  if u64(a) + u64(b) != 7 { return 5 }
  return 42
}' 42
  ## …and the FIELD surface's own control: the same brand stored into and read out of a field, plus
  ## the EXPLICIT `u64(...)` spelling of the read the `field_read_into_raw` row refuses. Without this
  ## the field rows above would also pass if the fence simply refused every field.
  _brand_accept field_same_brand_and_explicit 'S := struct { x : A }
main := fn() -> u64 {
  mut s := S(x = A(4))
  s.x = A(9)
  a2 : A = s.x
  if u64(a2) != 9 { return 1 }
  if take_a(s.x) != 9 { return 2 }
  if take_r(u64(s.x)) != 9 { return 3 }
  s.x = A(u64(B(20)))
  if u64(s.x) != 20 { return 4 }
  return 42
}' 42
  ## …and the MODULE surface's own control: the two LEGAL module-level spellings the rows above
  ## refuse the sibling form of — a same-brand initializer and the explicit route through the shared
  ## block — plus the §9.1/§9.2 literal, which is class B1U and is deliberately never refused.
  ## Without this the module rows above would also pass if the fence simply refused every annotated
  ## module binding.
  _brand_accept module_global_legal 'G : A = A(1)
GL : A = 5
GX : A = A(u64(B(20)))
GR : u64 = u64(A(7))
main := fn() -> u64 {
  if u64(G) != 1 { return 1 }
  if u64(GL) != 5 { return 2 }
  if u64(GX) != 20 { return 3 }
  if GR != 7 { return 4 }
  if take_a(G) != 1 { return 5 }
  return 42
}' 42
  _brand_accept same_brand_is_self_consistent 'main := fn() -> u64 {
  a : A = A(20)
  a2 : A = a
  if take_a(a2) != 20 { return 1 }
  if u64(a + a2) != 40 { return 2 }
  if u64(A(a)) != 20 { return 3 }
  return 42
}' 42

  ## ---- CONTROL 2: WIDEN stays IMPLICIT (§4.3's only implicit class), with the fence ARMED ------
  ## The program declares brands, so `SEMA_BRAND_DECLS` is non-zero and every sink is live; the
  ## widen crossings must still pass. A brandless twin would prove nothing about the fence.
  _brand_accept widen_stays_implicit 'wide := fn(v : u64) -> u64 { v }
mk := fn() -> u64 {
  n : u32 = 9
  n
}
main := fn() -> u64 {
  a : A = A(1)
  n : u32 = 7
  w : u64 = n
  if w != 7 { return 1 }
  if wide(n) != 7 { return 2 }
  if mk() != 9 { return 3 }
  if u64(a) != 1 { return 4 }
  return 42
}' 42

  ## ---- CONTROL 3: a Types §8.1 `@require(pred) U` contract is NOT judged by brand rules --------
  ## `resolve_ty` records a contract with the SAME nominal marker as a brand (#562), and §8.1 gives
  ## it a DIFFERENT identity (underlying type + predicate identity + comptime captures). Both
  ## crossings below are invalid under §8.1/§4.3 and are accepted today: that is #562's defect, and
  ## this refusal must leave it alone rather than replace no verdict with a wrong one. A brand is
  ## declared in the same program, so the gate is armed while these pass.
  _brand_accept require_contract_untouched 'is_nonzero := fn(v : u64) -> bool { return v != 0 }
is_pos := fn(v : u64) -> bool { return v > 0 }
NonZero := @require(is_nonzero) u64
Positive := @require(is_pos) u64
take_nz := fn(x : NonZero) -> u64 { return u64(x) }
cross := fn(p : Positive) -> u64 { return take_nz(p) }
raw_in := fn(r : u64) -> u64 { return take_nz(r) }
main := fn() -> u64 {
  a : A = A(1)
  if u64(a) != 1 { return 1 }
  return 42
}' 42

  ## ---- CONTROL 4: a literal at its OWN brand annotation is accepted ---------------------------
  ## `a : A = 41` is an integer literal meeting its own annotation, which Types §9.1/§9.2 make one of
  ## the two forms that GIVE a literal its type — not a conversion between two typed values. It was
  ## refused by a different defect, #563, which masked this matrix's rows written with literals; since
  ## #563 it is accepted. This row asserts it STAYS accepted: a brand-class refusal here would mean
  ## #299's fence claimed a literal sink, and any other refusal would be #563 back.
  local ls="$d/lit_mask.al" lc="$d/lit_mask.ce"
  printf '%s\n%s\n' "$pro" 'main := fn() -> u64 {
  a : A = 41
  return u64(a)
}' > "$ls"
  "$CC" check "$ls" >/dev/null 2>"$lc"; local lrc=$?
  if [ "$lrc" = 0 ]; then
    nok=$((nok+1))
  elif grep -qF "implicit brand conversion" "$lc"; then
    echo "FAIL issue299/lit_mask: the literal sink is refused by the BRAND class; §9.1/§9.2 make it a"
    echo "     literal taking its annotated type, not a brand crossing"
    nfail=$((nfail+1))
  else
    echo "FAIL issue299/lit_mask: \`a : A = 41\` is refused again ($(head -c 80 "$lc")) — #563 regressed"
    nfail=$((nfail+1))
  fi
  ## …and the constructor spelling of the same literal is accepted, which is what removes the mask.
  _brand_accept literal_through_constructor 'main := fn() -> u64 {
  a : A = A(41)
  return u64(a) + 1
}' 42

  if [ "$nfail" = 0 ]; then
    echo "ok   issue299/refusal-matrix: $nok cases — every class at every reachable sink refuses, and the explicit, widen, @require and literal controls hold"
  else
    echo "FAIL issue299/refusal-matrix: $nfail of $((nfail+nok)) cases wrong"; fail=1
  fi
}

## Issue #564 — the Types §9.1 CONSTRUCTOR-literal refusal matrix. §9.1 makes an integer literal's
## representability in its context type a COMPILE-TIME judgement ("a literal outside the target type's
## range is a compile error (I11), never a silent wrap"), and §9.2 names `T(v)` as one of the two forms
## that refine a literal's type — so `u8(300)` is that clause's case. Measured on the parent, the
## ANNOTATION spelling of the same literal (`n : u8 = 300`) was already refused while `n : u8 = u8(300)`,
## `n := u8(300)` and `N(300)`/`N(1000)` for `N := brand(u8)` all compiled clean on all four backends and
## ran to 44 / 232. This row is where the refusal's COVERAGE and its BOUNDARIES are stated: each shape on
## BOTH semantic entry points with its located line, every boundary at and past the bound, and the three
## controls that prove it is not over-reach.
##
## The programs live in this row's private scratch directory, so the four-backend corpus oracle gains no
## row for a matrix whose point is one `check`-level verdict per shape; `reject_ctor_literal_range` and
## `accept_ctor_literal_range` carry the four-backend witness.
issue564_ctor_literal_range_test() {
  local d="$T/issue564_ctor_literal_range"
  local nfail=0 nok=0
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue564_ctor_literal_range: scratch"; fail=1; return; }

  ## REFUSED: `check` and `-o` must both exit non-zero with the located diagnostic, leave stdout empty
  ## and produce no artifact. The located line is asserted because a bare non-zero exit is also what a
  ## crash gives, and the whole defect was a CLEAN compile — so "it failed somehow" is not the claim.
  _ctor_reject() { # case, program, want-line
    local n="$1" body="$2" line="$3"
    local src="$d/$n.al" co="$d/$n.co" ce="$d/$n.ce" bo="$d/$n.bin" be="$d/$n.be"
    printf '%s\n' "$body" > "$src"
    "$CC" check "$src" >"$co" 2>"$ce"; local crc=$?
    "$CC" -o "$bo" "$src" >/dev/null 2>"$be"; local brc=$?
    if [ "$crc" = 0 ] || [ "$brc" = 0 ] || [ -s "$co" ] || [ -e "$bo" ]; then
      echo "FAIL issue564/refuse/$n: check=$crc build=$brc out=$(wc -c <"$co") artifact=$([ -e "$bo" ] && echo yes || echo no)"
      nfail=$((nfail+1)); return
    fi
    if ! grep -qF "at line $line in" "$ce" || ! grep -qF "at line $line in" "$be"; then
      echo "FAIL issue564/refuse/$n: unlocated or wrong line, want $line [$(head -c 200 "$ce")]"
      nfail=$((nfail+1)); return
    fi
    nok=$((nok+1))
  }

  ## ACCEPTED: both entry points accept, the artifact runs, and it returns `$3`. Every accepted case
  ## below asserts a VALUE, because the defect this row exists for was an accepted program with a
  ## wrong one.
  _ctor_accept() { # case, program, want-exit
    local n="$1" body="$2" want="$3"
    local src="$d/$n.al" bo="$d/$n.bin" ce="$d/$n.ce" be="$d/$n.be"
    printf '%s\n' "$body" > "$src"
    "$CC" check "$src" >/dev/null 2>"$ce"; local crc=$?
    "$CC" -o "$bo" "$src" >/dev/null 2>"$be"; local brc=$?
    if [ "$crc" != 0 ] || [ "$brc" != 0 ] || [ ! -x "$bo" ]; then
      echo "FAIL issue564/accept/$n: check=$crc build=$brc [$(head -c 160 "$ce")][$(head -c 160 "$be")]"
      nfail=$((nfail+1)); return
    fi
    _e2e_exec "$bo" >/dev/null 2>&1; local got=$?
    if [ "$got" != "$want" ]; then
      echo "FAIL issue564/accept/$n: got $got want $want"; nfail=$((nfail+1)); return
    fi
    nok=$((nok+1))
  }

  ## ---- the issue's own table: the four ACCEPTED rows, each of which ran to a wrapped byte ------
  _ctor_reject annotated_ctor 'main := fn() -> u64 {
  n : u8 = u8(300)
  u64(n)
}' 2
  _ctor_reject inferred_ctor 'main := fn() -> u64 {
  n := u8(300)
  u64(n)
}' 2
  _ctor_reject brand_annotated_ctor 'N := brand(u8)
main := fn() -> u64 {
  n : N = N(300)
  u64(unchecked bitcast(u8, n))
}' 3
  _ctor_reject brand_inferred_ctor 'N := brand(u8)
main := fn() -> u64 {
  n := N(1000)
  u64(unchecked bitcast(u8, n))
}' 3

  ## …and row 1 of the same table, the ANNOTATION spelling that was ALREADY refused. It is asserted
  ## here so the asymmetry this unit closed cannot silently re-open from the other side.
  _ctor_reject annotation_still_refused 'main := fn() -> u64 {
  n : u8 = 300
  u64(n)
}' 2

  ## ---- the refusal reaches every expression position, not only a binding --------------------
  _ctor_reject return_sink 'main := fn() -> u64 {
  return u64(u8(300))
}' 2
  _ctor_reject tail_sink 'f := fn() -> u8 {
  u8(300)
}
main := fn() -> u64 { u64(f()) }' 2
  _ctor_reject call_arg_sink 'take := fn(x : u8) -> u64 { u64(x) }
main := fn() -> u64 {
  take(u8(300))
}' 3
  _ctor_reject struct_field_sink 'S := struct { f : u8 }
main := fn() -> u64 {
  s := S(f = u8(300))
  u64(s.f)
}' 3
  _ctor_reject array_element_sink 'main := fn() -> u64 {
  a : [u8; 2] = [u8(1), u8(300)]
  u64(a[1])
}' 2
  _ctor_reject binop_sink 'main := fn() -> u64 {
  u64(u8(300)) + 1
}' 2
  _ctor_reject module_binding_sink 'G : u8 = u8(300)
main := fn() -> u64 { u64(G) }' 1
  _ctor_reject nested_ctor_sink 'main := fn() -> u64 {
  u64(u8(u16(70000)))
}' 2

  ## ---- the BOUNDARIES: the last representable literal and the first that is not ---------------
  ## Both halves are asserted per type. A rule that refused 256 and also refused 255 would pass a
  ## reject-only matrix while breaking every in-range conversion in the tree.
  _ctor_accept bound_u8_max 'main := fn() -> u64 { u64(u8(255)) }' 255
  _ctor_reject bound_u8_over 'main := fn() -> u64 { u64(u8(256)) }' 1
  _ctor_accept bound_u16_max 'main := fn() -> u64 { u64(u16(65535)) % 100 }' 35
  _ctor_reject bound_u16_over 'main := fn() -> u64 { u64(u16(65536)) }' 1
  _ctor_accept bound_u32_max 'main := fn() -> u64 { u64(u32(4294967295)) % 100 }' 95
  _ctor_reject bound_u32_over 'main := fn() -> u64 { u64(u32(4294967296)) }' 1
  _ctor_accept bound_i8_max 'main := fn() -> u64 { v := i8(127) ; u64(i64(v)) }' 127
  _ctor_reject bound_i8_over 'main := fn() -> u64 { v := i8(128) ; u64(i64(v)) }' 1
  _ctor_accept bound_i16_max 'main := fn() -> u64 { v := i16(32767) ; u64(i64(v)) % 100 }' 67
  _ctor_reject bound_i16_over 'main := fn() -> u64 { v := i16(32768) ; u64(i64(v)) }' 1
  ## u64/usize hold every 64-bit pattern, so no written literal is out of range for them — and the
  ## largest one must stay accepted rather than be caught by a sign test.
  _ctor_accept bound_u64_max 'main := fn() -> u64 { u64(18446744073709551615) % 100 }' 15
  ## the SIGNED negative bound, asserted as a VALUE: -128 is representable in i8 and must convert.
  _ctor_accept bound_i8_min 'main := fn() -> u64 {
  v := i8(0 - 128)
  if i64(v) != 0 - 128 { return 7 }
  u64(0 - i64(v))
}' 128

  ## ---- the four literals the §8 breadth fixtures used to assert a VALUE for ------------------
  ## `conv_narrow`, `conv_signed` and `int_narrow_conv` wrote these four spellings and asserted 42 for
  ## each. Under §9.1 all four are compile errors, so those rows were asserting the silent wrap this
  ## refusal forbids — the #527 class, and the first measured instance of it that had already reached
  ## the corpus oracle rather than being caught before landing. The rows are rewritten onto operands
  ## representable in their own target type, and the refused spellings are asserted here and kept as
  ## tracked reject fixtures so nothing is lost.
  _ctor_reject legacy_u8_810 'main := fn() -> u64 { return u8(810) }' 1
  _ctor_reject legacy_i8_200 'main := fn() -> u64 { return i8(200) + 98 }' 1
  _ctor_reject legacy_u16_70000 'main := fn() -> u64 { return u64(u16(70000)) / 1488 }' 1
  _ctor_reject legacy_u32_4294967338 'main := fn() -> u64 { return u64(u32(4294967338)) / 42 }' 1

  ## ---- CONTROL 1: CG-7 — an `unchecked` scope keeps TRUNCATING -------------------------------
  ## §4.2 puts narrowing inside an `unchecked` scope on the truncating path, so `unchecked u8(300)`
  ## is specified behaviour and this refusal must not reach it. Both the expression prefix and the
  ## `unchecked { … }` statement form are asserted, and each asserts the truncated VALUE.
  _ctor_accept unchecked_expr_truncates 'main := fn() -> u64 {
  a := unchecked u8(300)
  if u64(a) != 44 { return 11 }
  b := unchecked u8(1000)
  if u64(b) != 232 { return 12 }
  42
}' 42
  _ctor_accept unchecked_block_truncates 'main := fn() -> u64 {
  mut r : u64 = 0
  unchecked {
    a := u8(300)
    r = u64(a)
  }
  if r != 44 { return 11 }
  42
}' 42
  _ctor_accept unchecked_brand_truncates 'N := brand(u8)
main := fn() -> u64 {
  n := unchecked N(300)
  if u64(unchecked bitcast(u8, n)) != 44 { return 11 }
  42
}' 42

  ## ---- CONTROL 2: a REPRESENTABLE literal through a constructor still works -------------------
  _ctor_accept representable_ctor 'N := brand(u8)
main := fn() -> u64 {
  if u64(u8(200)) != 200 { return 11 }
  if u64(u8(0)) != 0 { return 12 }
  n : N = N(200)
  if u64(unchecked bitcast(u8, n)) != 200 { return 13 }
  if u64(u16(1000)) != 1000 { return 14 }
  if i64(i8(0 - 1)) != 0 - 1 { return 15 }
  42
}' 42

  ## ---- CONTROL 3: a NON-LITERAL operand is §4.2's RUN-TIME narrowing, not §9.1's --------------
  ## §9.1 speaks about a literal, whose value is a compile-time fact. `u8(x)` for a run-time `x` is
  ## the conversion table's own checked-narrow case, which this refusal does not touch: §4.2 makes it
  ## trap when the value does not fit, and truncate inside `unchecked` (CG-7; x86_64 since #872). The
  ## out-of-range operands below are therefore written inside `unchecked` and the rows assert the
  ## truncated VALUE; the `_checked_trap` rows assert the checked form traps (132).
  _ctor_accept runtime_operand_untouched 'narrow := fn(x : u64) -> u8 { unchecked u8(x) }
main := fn() -> u64 {
  v : u64 = 810
  if u64(unchecked u8(v)) != 42 { return 11 }
  if u64(narrow(300)) != 44 { return 12 }
  s : u64 = 200
  if i64(unchecked i8(s)) != 0 - 56 { return 13 }
  42
}' 42
  _ctor_accept runtime_operand_checked_trap 'narrow := fn(x : u64) -> u8 { u8(x) }
main := fn() -> u64 { u64(narrow(300)) }' 132
  ## …and a NAMED module constant is a `Var`, not a `Num`, so it is the same run-time class here.
  _ctor_accept named_constant_untouched 'K : u64 = 300
main := fn() -> u64 {
  if u64(unchecked u8(K)) != 44 { return 11 }
  42
}' 42
  _ctor_accept named_constant_checked_trap 'K : u64 = 300
main := fn() -> u64 { u64(u8(K)) }' 132

  ## ---- CONTROL 4: the neighbouring constructors this rule must NOT claim ----------------------
  ## A float target is judged by `int_lit_into_float_bad`, and a brand over a NON-integer block is
  ## not an integer conversion at all: both stay outside this rule and keep building and running.
  _ctor_accept neighbouring_ctors_untouched 'F := brand(f64)
main := fn() -> u64 {
  x := f64(2)
  if x != 2.0 { return 12 }
  y : F = F(3)
  if unchecked bitcast(f64, y) != 3.0 { return 13 }
  42
}' 42
  ## `char(n)` has its own §8.1 `@convert` validity guard, which #364 records as never reached — so an
  ## out-of-Unicode codepoint is accepted today and this rule must not be the one that starts refusing
  ## it. Asserted on `check` ONLY: measured on the parent and on this tree alike, `char(65)` fails to
  ## LINK ("undefined reference to `<mod>__char`"), a separate pre-existing defect that a build/run row
  ## would attribute to this refusal.
  local cs="$d/char_untouched.al" cc0="$d/char_untouched.ce"
  printf '%s\n' 'main := fn() -> u64 {
  c := char(1114112)
  u64(u32(c))
}' > "$cs"
  "$CC" check "$cs" >/dev/null 2>"$cc0"; local crc0=$?
  if [ "$crc0" != 0 ]; then
    echo "FAIL issue564/accept/char_untouched: check=$crc0 — the §9.1 integer rule claimed a char() codepoint, which is #364's guard [$(head -c 160 "$cc0")]"
    nfail=$((nfail+1))
  else
    nok=$((nok+1))
  fi

  if [ "$nfail" = 0 ]; then
    echo "ok   issue564/ctor-literal-range: $nok cases — every sink refuses the unrepresentable literal, every boundary and the unchecked, representable, run-time and neighbouring-constructor controls hold"
  else
    echo "FAIL issue564/ctor-literal-range: $nfail of $((nfail+nok)) cases wrong"; fail=1
  fi
}

## Issue #602 — the Types §9.1 refusal matrix for a WRITTEN NEGATIVE integer literal, and the
## controls that keep it from being over-reach. §9.1 makes a literal's representability in its
## context type a COMPILE-TIME judgement — "a literal outside the target type's range is a compile
## error (I11), never a silent wrap" — and #564 closed the POSITIVE half of it. The negative half
## survived #564 in every spelling, because the parser did not build a `Num` for `-129` at all: it
## built `Unchecked(Bin(17, Num(0), Num(129)))`, and every rule that opens with "is this a numeric
## literal" declined before it started. Measured on the parent, EVERY refused row below compiled
## clean on all four backends and ran to the wrapped value.
##
## The refusal is asserted on FIVE surfaces per row — `check`, the `-o` build, and the three
## non-x86 EMIT entry points — because AGENTS.md is explicit that a reject fixture does not by
## itself prove that every non-x86 surface rejects, and #5 tracks 32 fixtures that emit anyway.
## Each row also asserts the LOCATED line and that nothing reached stdout: a bare non-zero exit is
## also what a crash gives, and the defect this row exists for was a CLEAN compile.
##
## The programs live in this row's private scratch directory, so the four-backend corpus oracle
## gains no row for a matrix whose point is one verdict per shape; `reject_neg_lit_range_ann`,
## `reject_neg_lit_range_ctor`, `reject_neg_lit_range_unsigned`, `accept_neg_lit_range_edges`,
## `accept_neg_lit_unchecked_wrap`, `fmt_neg_lit_adjacency`, `accept_neg_lit_global_mut` and
## `accept_neg_lit_comptime_for` carry the tracked four-backend witnesses.
issue602_negative_literal_range_test() {
  local d="$T/issue602_negative_literal_range"
  local nfail=0 nok=0
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue602_negative_literal_range: scratch"; fail=1; return; }

  ## REFUSED on all five surfaces, with the located line, empty stdout and no artifact.
  _neg_reject() { # case, program, want-line
    local n="$1" body="$2" line="$3"
    local src="$d/$n.al" co="$d/$n.co" ce="$d/$n.ce" bo="$d/$n.bin" be="$d/$n.be"
    printf '%s\n' "$body" > "$src"
    "$CC" check "$src" >"$co" 2>"$ce"; local crc=$?
    "$CC" -o "$bo" "$src" >/dev/null 2>"$be"; local brc=$?
    if [ "$crc" = 0 ] || [ "$brc" = 0 ] || [ -s "$co" ] || [ -e "$bo" ]; then
      echo "FAIL issue602/refuse/$n: check=$crc build=$brc out=$(wc -c <"$co") artifact=$([ -e "$bo" ] && echo yes || echo no)"
      nfail=$((nfail+1)); return
    fi
    if ! grep -qF "at line $line in" "$ce" || ! grep -qF "at line $line in" "$be"; then
      echo "FAIL issue602/refuse/$n: unlocated or wrong line, want $line [$(head -c 200 "$ce")]"
      nfail=$((nfail+1)); return
    fi
    ## The three non-x86 EMIT surfaces must run the same check BEFORE emitting: non-zero exit, the
    ## same located diagnostic, and NOTHING on stdout. Measured before #297 landed, these surfaces
    ## exited 0 and printed machine code for programs `-o` rejects.
    local backend eo ee erc
    for backend in wat aarch64 riscv64; do
      eo="$d/$n.$backend.emit"; ee="$d/$n.$backend.emiterr"
      "$CC" "$backend" "$src" >"$eo" 2>"$ee"; erc=$?
      if [ "$erc" = 0 ] || [ -s "$eo" ] || ! grep -qF "at line $line in" "$ee"; then
        echo "FAIL issue602/refuse/$n($backend): rc=$erc emitted=$(wc -c <"$eo")B [$(head -c 160 "$ee")]"
        nfail=$((nfail+1)); return
      fi
    done
    nok=$((nok+1))
  }

  ## ACCEPTED: both entry points accept, the artifact runs, and it returns `$3`. Every accepted
  ## case asserts a VALUE, because the whole family's defect was an accepted program with a wrong
  ## one.
  _neg_accept() { # case, program, want-exit
    local n="$1" body="$2" want="$3"
    local src="$d/$n.al" bo="$d/$n.bin" ce="$d/$n.ce" be="$d/$n.be"
    printf '%s\n' "$body" > "$src"
    "$CC" check "$src" >/dev/null 2>"$ce"; local crc=$?
    "$CC" -o "$bo" "$src" >/dev/null 2>"$be"; local brc=$?
    if [ "$crc" != 0 ] || [ "$brc" != 0 ] || [ ! -x "$bo" ]; then
      echo "FAIL issue602/accept/$n: check=$crc build=$brc [$(head -c 160 "$ce")][$(head -c 160 "$be")]"
      nfail=$((nfail+1)); return
    fi
    _e2e_exec "$bo" >/dev/null 2>&1; local got=$?
    if [ "$got" != "$want" ]; then
      echo "FAIL issue602/accept/$n: got $got want $want"; nfail=$((nfail+1)); return
    fi
    nok=$((nok+1))
  }

  ## ---- REFUSED: the ANNOTATION spelling, one row per signed width ----------------------------
  ## Each is exactly one below the type's lower bound. `i64`'s row is the interesting one: its
  ## magnitude 2^63+1 has no i64 representation at all, so the parser's negation wraps the payload
  ## back to a POSITIVE +9223372036854775807 — the case a one-sided "is it below the minimum" test
  ## would wave through.
  _neg_reject ann_i8   'main := fn() -> u64 {
  n : i8 = -129
  u64(unchecked bitcast(usize, i64(n)))
}' 2
  _neg_reject ann_i16  'main := fn() -> u64 {
  n : i16 = -32769
  u64(unchecked bitcast(usize, i64(n)))
}' 2
  _neg_reject ann_i32  'main := fn() -> u64 {
  n : i32 = -2147483649
  u64(unchecked bitcast(usize, i64(n)))
}' 2
  _neg_reject ann_i64  'main := fn() -> u64 {
  n : i64 = -9223372036854775809
  u64(unchecked bitcast(usize, n))
}' 2
  _neg_reject ann_isize 'main := fn() -> u64 {
  n : isize = -9223372036854775809
  u64(unchecked bitcast(usize, n))
}' 2

  ## ---- REFUSED: the CONSTRUCTOR spelling, the same four widths -------------------------------
  ## §9.2 names `T(v)` as a form that refines a literal's type, so this is the same §9.1 case.
  ## #564's `ctor_lit_range_bad` reached these programs and declined one level in, on the
  ## argument's own "is this a literal" test — two independent sites, one representation.
  _neg_reject ctor_i8  'main := fn() -> u64 {
  n := i8(-129)
  u64(unchecked bitcast(usize, i64(n)))
}' 2
  _neg_reject ctor_i16 'main := fn() -> u64 {
  n := i16(-32769)
  u64(unchecked bitcast(usize, i64(n)))
}' 2
  _neg_reject ctor_i32 'main := fn() -> u64 {
  n := i32(-2147483649)
  u64(unchecked bitcast(usize, i64(n)))
}' 2
  _neg_reject ctor_i64 'main := fn() -> u64 {
  n := i64(-9223372036854775809)
  u64(unchecked bitcast(usize, n))
}' 2

  ## ---- REFUSED: every UNSIGNED type, in both spellings ---------------------------------------
  ## A negative value is not representable in any unsigned type, so §9.1's answer is the same for
  ## all of them. This is the NEW refusal beyond the defect #602 opens with, taken inside this unit
  ## on the integrator's judgement: it follows from the same rule, no corpus row depends on the old
  ## behaviour, and holding it back would have cost a second seed promotion for one predicate row.
  _neg_reject ann_u8    'main := fn() -> u64 {
  n : u8 = -1
  u64(n)
}' 2
  _neg_reject ann_u16   'main := fn() -> u64 {
  n : u16 = -1
  u64(n)
}' 2
  _neg_reject ann_u32   'main := fn() -> u64 {
  n : u32 = -1
  u64(n)
}' 2
  _neg_reject ann_u64   'main := fn() -> u64 {
  n : u64 = -1
  n
}' 2
  _neg_reject ann_usize 'main := fn() -> u64 {
  n : usize = -1
  u64(n)
}' 2
  _neg_reject ctor_u8   'main := fn() -> u64 {
  n := u8(-1)
  u64(n)
}' 2

  ## ---- REFUSED: the other three §9.1 sinks -----------------------------------------------------
  ## The module-scope binding, the call ARGUMENT against its parameter type, and the explicit
  ## `return` against the declared return type. The same four sinks #564 enumerated for the
  ## positive half; the negative half now reaches all four because the judgement moved into the
  ## shared helper rather than into one call site.
  _neg_reject global_i8 'G : i8 = -129
main := fn() -> u64 {
  u64(unchecked bitcast(usize, i64(G)))
}' 1
  ## Both of these locate at the ENCLOSING declaration, not the offending token — the same
  ## convention the positive half already had (`test/reject_lit_range_return.al`'s header records
  ## "located at the fn"), so the line asserted here is line 4 and line 1 respectively.
  _neg_reject arg_i8 'f := fn(v : i8) -> u64 {
  u64(unchecked bitcast(usize, i64(v)))
}
main := fn() -> u64 {
  f(-129)
}' 4
  _neg_reject return_i8 'g := fn() -> i8 {
  return -129
}
main := fn() -> u64 {
  u64(unchecked bitcast(usize, i64(g())))
}' 1
  _neg_reject default_i64 'main := fn() -> u64 {
  n := -9223372036854775809
  u64(unchecked bitcast(usize, n))
}' 2

  ## ---- REFUSED: the base is irrelevant ---------------------------------------------------------
  ## `0x81`, `0b…`, `0o…` and `129` all reach the AST as the same decoded value, so a hexadecimal
  ## or underscore-separated spelling of an out-of-range magnitude is the same judgement.
  _neg_reject ann_hex 'main := fn() -> u64 {
  n : i8 = -0x81
  u64(unchecked bitcast(usize, i64(n)))
}' 2
  _neg_reject ann_underscore 'main := fn() -> u64 {
  n : i8 = -1_29
  u64(unchecked bitcast(usize, i64(n)))
}' 2

  ## ---- CONTROL 1: the ASYMMETRIC boundary, which is the whole risk of this change --------------
  ## `i8` is −128 .. 127. A rule written from the positive half's shape refuses −128 as readily as
  ## −129, and the fixture that would catch that has to assert the VALUE, not the acceptance.
  _neg_accept boundary_signed 'main := fn() -> u64 {
  a : i8 = -128
  b : i16 = -32768
  c : i32 = -2147483648
  d : i64 = -9223372036854775808
  e : isize = -9223372036854775808
  if i64(a) != 0 - 128 { return 11 }
  if i64(b) != 0 - 32768 { return 12 }
  if i64(c) != 0 - 2147483648 { return 13 }
  if d != 0 - 9223372036854775807 - 1 { return 14 }
  if e != 0 - 9223372036854775807 - 1 { return 15 }
  42
}' 42
  _neg_accept boundary_ctor 'main := fn() -> u64 {
  a := i8(-128)
  b := i16(-32768)
  c := i32(-2147483648)
  d := i64(-9223372036854775808)
  if i64(a) != 0 - 128 { return 11 }
  if i64(b) != 0 - 32768 { return 12 }
  if i64(c) != 0 - 2147483648 { return 13 }
  if d != 0 - 9223372036854775807 - 1 { return 14 }
  42
}' 42

  ## ---- CONTROL 2: `unchecked` still wraps (Concurrency §6.2) ----------------------------------
  ## §6.2 grants the wrapping evaluation inside an `unchecked` scope at the programmer's chosen
  ## granularity, so the refusal is about the CHECKED spelling only. The wrapped VALUE is asserted:
  ## a row that only said "accepted" would pass on a compiler that never learned the rule at all.
  _neg_accept unchecked_wraps 'main := fn() -> u64 {
  n := unchecked i8(-129)
  m := unchecked i16(-32769)
  if i64(n) != 127 { return 11 }
  if i64(m) != 32767 { return 12 }
  42
}' 42

  ## ---- CONTROL 3: `-0` is the mathematical zero, which every integer type holds ----------------
  ## The unsigned rule above is "a negative value is unrepresentable", not "the text begins with a
  ## minus": `-0` denotes zero and must stay accepted, unsigned targets included.
  _neg_accept negative_zero 'main := fn() -> u64 {
  a : u8 = -0
  b : u64 = -0
  c : i8 = -0
  d : usize = -0
  if u64(a) != 0 { return 11 }
  if b != 0 { return 12 }
  if i64(c) != 0 { return 13 }
  if u64(d) != 0 { return 14 }
  42
}' 42

  ## ---- CONTROL 4: a NON-LITERAL operand keeps the old representation and the old behaviour -----
  ## The parser folds only a literal abutting the `-`. `-v` for a run-time `v` is §6.1's checked
  ## negation family and is untouched by the fold. Until #1049 this row asserted the parent's WRAP of
  ## `-v` at `v : i8 = -128` (answering -128); §6.1 puts negating the minimum in the checked-overflow
  ## set, so that operation now traps and is asserted by `test/trap_neg_min_i8.al`. The row keeps an
  ## in-range run-time negation at the same narrow width.
  _neg_accept nonliteral_operand_untouched 'main := fn() -> u64 {
  v : i8 = 0 - 127
  w := -v
  if i64(w) != 127 { return 11 }
  x : i64 = 5
  y := -x
  if y != 0 - 5 { return 12 }
  42
}' 42

  ## ---- CONTROL 5: the spellings the ADJACENCY GUARD deliberately leaves alone ------------------
  ## `- (5)`, `-  7` and `- -4` are not `-<int>` written adjacently, so they keep the
  ## `Bin(17, Num(0), …)` shape and reach the range rules as non-literals — which is why
  ## `n : u8 = - -4`, whose value 4 IS in range, must not be refused.
  _neg_accept adjacency_untouched 'main := fn() -> u64 {
  n : u8 = - -4
  m : u8 = --4
  p := - (5)
  q := -  7
  if u64(n) != 4 { return 11 }
  if u64(m) != 4 { return 12 }
  if p != 0 - 5 { return 13 }
  if q != 0 - 7 { return 14 }
  42
}' 42

  ## ---- CONTROL 6: a float target and a `char` codepoint are other rules ------------------------
  ## A negative literal into `f64` is `int_lit_into_float_bad`'s judgement (TYP-13), not this one,
  ## and it must stay accepted with its value.
  _neg_accept neighbouring_targets_untouched 'main := fn() -> u64 {
  x : f64 = -2.5
  y := f64(-3)
  if x != 0.0 - 2.5 { return 11 }
  if y != 0.0 - 3.0 { return 12 }
  42
}' 42

  if [ "$nfail" = 0 ]; then
    echo "ok   issue602/negative-literal-range: $nok cases — every sink and every width refuses the unrepresentable negative literal on all five surfaces, and the asymmetric boundary, unchecked, negative-zero, non-literal-operand, adjacency and neighbouring-target controls hold"
  else
    echo "FAIL issue602/negative-literal-range: $nfail of $((nfail+nok)) cases wrong"; fail=1
  fi
}

## Issue #304 / TYP-6 + Types §§4.2–4.3 — direct field and local fixed-array-element stores must
## compare the value with the declared destination type before lower can emit a word-sized store.
## These sources live only in the gate's private scratch directory: each negative case checks both
## semantic entry points, the existing located `type mismatch` wording, and the absence of an output
## artifact. The generated headers deliberately do not quote that needle, so an unfixed compiler cannot
## pass by matching its own fixture documentation. The pinned spec puts bool outside the numeric lattice,
## so both direct bool-to-u64 forms are negative controls for that rule; explicit `u64(bool)` remains
## outside this slice as a conversion-constructor surface.
issue304_place_type_test() {
  local d="$T/issue304_place_type"
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue304_place_type: scratch"; fail=1; return; }
  printf '%s\n' \
    '## The direct field store used to be accepted and reached emission.' \
    'S := struct { f : u64 }' \
    'main := fn() -> u64 {' \
    '  mut s := S(f = 1)' \
    '  s.f = "text"' \
    '  return s.f' \
    '}' > "$d/field_str.al"
  printf '%s\n' \
    '## The direct local fixed-array element store used to be accepted and reached emission.' \
    'main := fn() -> u64 {' \
    '  mut a : [u64; 2] = [1, 2]' \
    '  a[0] = "text"' \
    '  return a[0]' \
    '}' > "$d/array_str.al"
  printf '%s\n' \
    '## bool is outside the numeric lattice; an implicit store is not a conversion.' \
    'S := struct { f : u64 }' \
    'main := fn() -> u64 {' \
    '  mut s := S(f = 1)' \
    '  s.f = true' \
    '  return s.f' \
    '}' > "$d/field_bool.al"
  printf '%s\n' \
    '## bool is outside the numeric lattice for an array element too.' \
    'main := fn() -> u64 {' \
    '  mut a : [u64; 2] = [1, 2]' \
    '  a[0] = true' \
    '  return a[0]' \
    '}' > "$d/array_bool.al"
  printf '%s\n' \
    '## Existing aggregate-to-scalar rejection remains active on a direct field.' \
    'P := struct { x : u64 }' \
    'S := struct { f : u64 }' \
    'main := fn() -> u64 {' \
    '  mut s := S(f = 1)' \
    '  s.f = P(x = 7)' \
    '  return s.f' \
    '}' > "$d/field_aggregate.al"
  printf '%s\n' \
    '## Existing aggregate-to-scalar rejection remains active on a direct array element.' \
    'P := struct { x : u64 }' \
    'main := fn() -> u64 {' \
    '  mut a : [u64; 2] = [1, 2]' \
    '  a[0] = P(x = 7)' \
    '  return a[0]' \
    '}' > "$d/array_aggregate.al"

  issue304_reject() { # name, source line
    local n="$1" want_line="$2" src="$d/$1.al"
    local needle="type mismatch at line $want_line in $n"
    local co="$d/$1.check.out" ce="$d/$1.check.err"
    "$CC" check "$src" >"$co" 2>"$ce"; crc=$?
    if [ "$crc" != 1 ] || [ -s "$co" ] || [ ! -s "$ce" ] || ! grep -qF "$needle" "$ce"; then
      echo "FAIL issue304/$n(check): rc=$crc or output/diagnostic mismatch [$(<"$ce")]"; fail=1; return
    fi
    local out="$d/$1.out" bo="$d/$1.build.out" be="$d/$1.build.err"
    rm -f "$out"
    "$CC" -o "$out" "$src" >"$bo" 2>"$be"; brc=$?
    if [ "$brc" != 1 ] || [ -e "$out" ] || [ ! -s "$be" ] || ! grep -qF "$needle" "$be"; then
      echo "FAIL issue304/$n(build): rc=$brc or artifact/diagnostic mismatch [$(<"$be")]"; fail=1; return
    fi
    echo "ok   issue304/$n: check/build rejected with located type-mismatch diagnostic and no artifact"
  }
  issue304_reject field_str 5
  issue304_reject array_str 4
  issue304_reject field_bool 5
  issue304_reject array_bool 4
  issue304_reject field_aggregate 6
  issue304_reject array_aggregate 5

  local src="$d/valid.al" out="$d/valid.out"
  printf '%s\n' \
    '## Correct scalar stores through both direct place forms remain valid.' \
    'S := struct { f : u64 }' \
    'main := fn() -> u64 {' \
    '  mut s := S(f = 1)' \
    '  s.f = 40' \
    '  mut a : [u64; 2] = [1, 2]' \
    '  a[0] = 2' \
    '  return s.f + a[0]' \
    '}' > "$src"
  "$CC" check "$src" >/dev/null 2>&1 || { echo "FAIL issue304/valid: check"; fail=1; return; }
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL issue304/valid: build"; fail=1; return; }
  _e2e_exec "$out" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "issue304/valid" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   issue304/valid: field and local array-element stores run 42"; else echo "FAIL issue304/valid: got $got want 42"; fail=1; fi
  rm -f "$out"
}

## Issue #213 / Types §6.4 / Functions §2.3 / ABI §3.2 / Architecture §7 — the generic call-argument
## `gislice` path may widen local slice passing, but the RV64 write lowering is intentionally narrow:
## only effective `Slice(u64)` and `Slice(u32)` word elements are supported, and checked indices must stay
## in the runtime view length. These generated sources stay in this row's private scratch directory, so
## they add no corpus rows and cannot authorize an oracle change. The existing u64 and aggregate controls
## remain unchanged; the u32 controls cover the supported write and its checked OOB boundary.
issue213_rv64_slice_controls_test() {
  command -v riscv64-unknown-linux-gnu-as >/dev/null 2>&1 && command -v riscv64-unknown-linux-gnu-ld >/dev/null 2>&1 && command -v qemu-riscv64 >/dev/null 2>&1 \
    || { echo "skip issue213_rv64_slice_controls: riscv64 toolchain absent"; return; }
  local d="$T/issue213_rv64_slice_controls"
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue213_rv64_slice_controls: scratch"; fail=1; return; }
  printf '%s\n' \
    'setw := fn(T : type, s : Slice(T), i : usize, x : T) { s[i] = x }' \
    'main := fn() -> u64 {' \
    '  arr : [u64; 1] = [10]' \
    '  s := arr[0..1]' \
    '  setw(u64, s, 1, 99)' \
    '  return 42' \
    '}' > "$d/oob.al"
  printf '%s\n' \
    'setw := fn(T : type, s : Slice(T), i : usize, x : T) { s[i] = x }' \
    'main := fn() -> u64 {' \
    '  arr : [u32; 1] = [10]' \
    '  s := arr[0..1]' \
    '  setw(u32, s, 0, 99)' \
    '  return 42' \
    '}' > "$d/u32.al"
  printf '%s\n' \
    'setw := fn(T : type, s : Slice(T), i : usize, x : T) { s[i] = x }' \
    'main := fn() -> u64 {' \
    '  arr : [u32; 3] = [10, 20, 30]' \
    '  s := arr[0..3]' \
    '  setw(u32, s, 3, 99)' \
    '  return 42' \
    '}' > "$d/u32_oob.al"
  printf '%s\n' \
    'P := struct { x : u64 }' \
    'setw := fn(T : type, s : Slice(T), i : usize, x : T) { s[i] = x }' \
    'main := fn() -> u64 {' \
    '  arr : [P; 1] = [P(x = 10)]' \
    '  s := arr[0..1]' \
    '  setw(P, s, 0, P(x = 99))' \
    '  return 42' \
    '}' > "$d/aggregate.al"

  issue213_rv64_case() { # name, expected qemu status
    local n="$1" want="$2" src="$d/$1.al" gas="$d/$1.s" obj="$d/$1.o" elf="$d/$1.elf" err="$d/$1.err" rc got
    "$CC" riscv64 "$src" >"$gas" 2>"$err"; rc=$?
    if [ "$rc" != 0 ]; then
      echo "FAIL issue213/$n: emit rc=$rc"
      sed 's/^/  | /' "$err"
      fail=1
      return
    fi
    if { [ "$n" = oob ] || [ "$n" = u32_oob ]; } && ! grep -qF 'bltu a0, t1, 1f' "$gas"; then
      echo "FAIL issue213/$n: missing runtime-length branch before ebreak"
      fail=1
      return
    fi
    riscv64-unknown-linux-gnu-as "$gas" -o "$obj" 2>"$err"; rc=$?
    if [ "$rc" != 0 ]; then
      echo "FAIL issue213/$n: assemble rc=$rc"
      sed 's/^/  | /' "$err"
      fail=1
      return
    fi
    riscv64-unknown-linux-gnu-ld "$obj" -o "$elf" 2>"$err"; rc=$?
    if [ "$rc" != 0 ]; then
      echo "FAIL issue213/$n: link rc=$rc"
      sed 's/^/  | /' "$err"
      fail=1
      return
    fi
    _e2e_exec qemu-riscv64 "$elf" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "issue213/$n(rv64)" "$got"; then return; fi
    if [ "$got" = "$want" ]; then echo "ok   issue213/$n(rv64): $got"; else echo "FAIL issue213/$n(rv64): got $got want $want"; fail=1; fi
  }

  issue213_rv64_case oob 133
  issue213_rv64_case u32 42
  issue213_rv64_case u32_oob 133
  issue213_rv64_case aggregate 133
}

# `alatyr fmt`: re-emit a source file in canonical form. Checks (1) IDEMPOTENCE
# (fmt(fmt(x)) == fmt(x), the acceptance property), and (2) the formatted output still BUILDS+RUNS to
# the expected exit — a faithful reformat must preserve behaviour.
fmt_test() { # name, want-exit
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  o1="$T/e2e_$1.fmt1.al"; o2="$T/e2e_$1.fmt2.al"
  "$CC" fmt "$src" > "$o1" 2>/dev/null || { echo "FAIL $1(fmt): emit"; fail=1; return; }
  [ -s "$o1" ] || { echo "FAIL $1(fmt): empty output"; fail=1; return; }
  "$CC" fmt "$o1" > "$o2" 2>/dev/null || { echo "FAIL $1(fmt): re-emit"; fail=1; return; }
  diff -q "$o1" "$o2" >/dev/null || { echo "FAIL $1(fmt): NOT idempotent"; fail=1; return; }
  # comment fidelity: the formatted output must retain as many `##` comment lines as the source
  # (idempotence alone would also be satisfied by dropping them, so assert preservation directly).
  sc=$(grep -c '##' "$src"); oc=$(grep -c '##' "$o1")
  [ "$sc" = "$oc" ] || { echo "FAIL $1(fmt): comments $oc want $sc"; fail=1; return; }
  # The embed fixtures resolve their controlled path relative to the compiler's current directory.
  # The formatted source is run from its row-private scratch directory, so stage only the checked-in
  # binary it names; never make the helper depend on another row's or the repository's target tree.
  if grep -qF 'embed(' "$src"; then
    mkdir -p "$T/test"
    cp "$E2E_TEST/embed_fixture.bin" "$T/test/embed_fixture.bin" || { echo "FAIL $1(fmt): embed fixture staging"; fail=1; return; }
  fi
  # Run the formatted output. The basename must be a CLEAN identifier (no leading '.'/'-'): the module
  # name is derived from it and becomes a GAS symbol, so a dotfile name emits an invalid `.alatyr`
  # pseudo-op. It must also be PER ROW. This used to be the fixed `/tmp/fmtrun.al`, which is shared by
  # every row, every worktree and every agent on the machine; with rows running concurrently, one
  # fixture's formatted program was executed under another's expected exit code (measured:
  # `fmt_enum_forms` ran a neighbour's 42 against its own 49). The run happens INSIDE `$T` too, so
  # anything the compiler leaves in the cwd is the row's own.
  run_al="$T/$1_fmtrun.al"
  cp "$o1" "$run_al"
  _e2e_exec_in "$T" "$CC" run "$run_al" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "$1(fmt)" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   $1(fmt): idempotent + runs $got"; else echo "FAIL $1(fmt): formatted runs $got want $2"; fail=1; fi
}

# fmt_test PLUS assert the formatted output CONTAINS a needle (idempotence + run cannot catch a dropped
# marker like `pub`, which has no single-file runtime effect — so check emission directly).
fmt_test_has() { # name, want-exit, needle
  fmt_test "$1" "$2"
  o1="$T/e2e_$1.fmt1.al"
  [ -f "$o1" ] || return
  if grep -qF "$3" "$o1"; then echo "ok   $1(fmt-has): [$3]"; else echo "FAIL $1(fmt-has): missing [$3]"; fail=1; fi
}

# `fmt_test` plus several exact spelling needles. One formatter run is enough to lock all lexical
# variants; repeating `fmt_test_has` would multiply the expensive source/build/idempotence check.
fmt_test_has_all() { # name, want-exit, needle ...
  name="$1"
  fmt_test "$name" "$2"
  o1="$T/e2e_$name.fmt1.al"
  [ -f "$o1" ] || return
  shift 2
  for needle in "$@"; do
    if grep -qF "$needle" "$o1"; then echo "ok   $name(fmt-has): [$needle]"; else echo "FAIL $name(fmt-has): missing [$needle]"; fail=1; fi
  done
}

# A construct fmt CANNOT represent faithfully must be REFUSED, not guessed at. Embed is intentionally
# absent from the refusal table: its path span is now retained and the focused rows below assert the
# emitted path, idempotence, and byte-exact execution.
fmt_refuses() { # name -- fmt must exit non-zero
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS fmt_refuses_$1: no $src"; fail=1; return; }
  ( ulimit -c 0; "$CC" fmt "$src" >/dev/null 2>&1 ); got=$?
  if [ "$got" != 0 ]; then echo "ok   fmt_refuses_$1: refused with rc $got"; else echo "FAIL fmt_refuses_$1: rendered (rc 0) a construct it cannot represent"; fail=1; fi
}

# Formatter-only companion for a source fixture whose original program is deliberately check-only
# because its unrelated overload set does not link. It proves the embed path survives two formatter
# passes and remains semantically accepted without turning that pre-existing linker boundary into a
# false formatter failure.
fmt_check() { # name
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1(fmt-check): no $src"; fail=1; return; }
  o1="$T/e2e_$1.fmt1.al"; o2="$T/e2e_$1.fmt2.al"
  "$CC" fmt "$src" > "$o1" 2>/dev/null || { echo "FAIL $1(fmt-check): emit"; fail=1; return; }
  [ -s "$o1" ] || { echo "FAIL $1(fmt-check): empty output"; fail=1; return; }
  "$CC" fmt "$o1" > "$o2" 2>/dev/null || { echo "FAIL $1(fmt-check): re-emit"; fail=1; return; }
  diff -q "$o1" "$o2" >/dev/null || { echo "FAIL $1(fmt-check): NOT idempotent"; fail=1; return; }
  sc=$(grep -c '##' "$src"); oc=$(grep -c '##' "$o1")
  [ "$sc" = "$oc" ] || { echo "FAIL $1(fmt-check): comments $oc want $sc"; fail=1; return; }
  if grep -qF 'embed(' "$src"; then
    mkdir -p "$T/test"
    cp "$E2E_TEST/embed_fixture.bin" "$T/test/embed_fixture.bin" || { echo "FAIL $1(fmt-check): embed fixture staging"; fail=1; return; }
  fi
  ( cd "$T" && "$CC" check "$o1" >/dev/null 2>&1 ) || { echo "FAIL $1(fmt-check): formatted source no longer checks"; fail=1; return; }
  echo "ok   $1(fmt-check): accepted + idempotent"
}

# The same assertion, but it also pins WHY fmt refused and that nothing reached stdout. `fmt_refuses` above
# accepts any non-zero exit, so a path that starts refusing for an unrelated reason — or SEGFAULTS, which is
# how the `embed` case first showed up — still passes it. That is the same weakness `build_reject` had before
# `build_reject_has`: a reject helper that cannot tell a correct refusal from an accidental one. The stdout
# check matters as much as the needle here, because fmt's ordinary output IS the user's rewritten source: a
# refusal that already printed half a file is not a refusal.
fmt_refuses_has() { # name, needle
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS fmt_refuses_has_$1: no $src"; fail=1; return; }
  out="$ROOT/target/e2e_$1.fmtref"; err="$ROOT/target/e2e_$1.fmtreferr"
  ( ulimit -c 0; "$CC" fmt "$src" > "$out" 2>"$err" ); got=$?
  if [ "$got" = 0 ]; then echo "FAIL fmt_refuses_has_$1: rendered (rc 0) a construct it cannot represent"; fail=1; return; fi
  if [ -s "$out" ]; then echo "FAIL fmt_refuses_has_$1: rc=$got but $(wc -c < "$out") bytes of source reached stdout"; fail=1; return; fi
  if ! grep -qF "$2" "$err"; then echo "FAIL fmt_refuses_has_$1: rc=$got, nothing written, but the diagnostic is missing [$2]"; fail=1; return; fi
  echo "ok   fmt_refuses_has_$1: refused with rc $got, wrote nothing, named the reason"
}

# `alatyr fmt` across MODULES: a struct literal whose struct DECL lives in an IMPORTED
# module is absent from this file's decls, so field-name recovery must SOURCE-SCAN the literal rather
# than look up the decl (else fail-loud "struct literal of unknown struct" — the dominant multi-module
# gap). Single-file fmt can't resolve the import, so this builds a 2-module package and fmt's the
# CONSUMER: it must not fail-loud, must be idempotent, and the bare / generic-instance / qualified head
# names + `name = value` fields must survive verbatim (there is no local decl to recover them from).
fmt_crossmod_test() {
  pd="$T/e2e_fmtxmod"
  rm -rf "$pd"; mkdir -p "$pd/src"
  printf 'pub Point := struct { x : u64, y : u64 }\npub Box := fn(T : type) -> type { struct { v : u64 } }\n' > "$pd/src/geo.al"
  printf 'geo := "geo.al"\n(Point, Box) := geo\nuse := fn() -> u64 {\n  p := Point(x = 1, y = 2)\n  b := Box(u64)(v = 3)\n  q := geo::Point(x = 4, y = 5)\n  p.x + b.v + q.y\n}\n' > "$pd/src/consumer.al"
  o1="$pd/c1.al"; o2="$pd/c2.al"
  "$CC" fmt "$pd/src/consumer.al" > "$o1" 2>/dev/null || { echo "FAIL fmt_crossmod: emit (fail-loud on imported struct)"; fail=1; return; }
  [ -s "$o1" ] || { echo "FAIL fmt_crossmod: empty output"; fail=1; return; }
  "$CC" fmt "$o1" > "$o2" 2>/dev/null || { echo "FAIL fmt_crossmod: re-emit"; fail=1; return; }
  diff -q "$o1" "$o2" >/dev/null || { echo "FAIL fmt_crossmod: NOT idempotent"; fail=1; return; }
  grep -qF 'Point(x = 1, y = 2)' "$o1"     || { echo "FAIL fmt_crossmod: bare struct-lit fields lost"; fail=1; return; }
  grep -qF 'Box(u64)(v = 3)' "$o1"         || { echo "FAIL fmt_crossmod: generic-instance head/fields lost"; fail=1; return; }
  grep -qF 'geo::Point(x = 4, y = 5)' "$o1" || { echo "FAIL fmt_crossmod: qualified head lost"; fail=1; return; }
  echo "ok   fmt_crossmod: bare + generic + qualified imported struct-lits round-trip"
}

# Tooling §4.3 — no-path `fmt` rewrites every `.al` below the package root in place. This locks the
# package-wide contract: deterministic recursive discovery, manifest inclusion, idempotence, and the
# required invalid-file behavior (the malformed file remains byte-for-byte unchanged and is reported).
# TOOL-10 / I11 on the OUTPUT descriptor: a path that writes its result to stdout must report a failed or
# SHORT write, not exit 0 having produced nothing or half of something. Measured before the fix, on all three
# of `alatyr <file>` (the x86 GAS dump), `alatyr fmt <file>` and the very command `scripts/fixpoint.sh`
# captures — every one exited **0** with the redirection broken. That last one is why this is a gate line and
# not a footnote: fixpoint diffs the captured dumps, so a truncated dump exiting 0 makes the gate compare a
# short file against a whole one and report whatever that comparison happens to say — a gate reading a lie.
# No existing helper can express it: they all point stdout at a file or /dev/null, a descriptor that cannot
# fail. Two failure KINDS, because they are different syscall outcomes: an error (`/dev/full` gives ENOSPC,
# a closed descriptor gives EBADF) and a SHORT write (one 64 KiB pipe buffer accepted out of a larger dump).
flush_reject() { # label, argv… (source last)
  label="$1"; shift
  ( ulimit -c 0; "$CC" "$@" > /dev/full 2>"$T/flush_$label.devfull.err" ); got=$?
  if [ "$got" != 0 ]; then echo "ok   flush_$label(/dev/full): reported the failed write with rc $got"
  else echo "FAIL flush_$label(/dev/full): exit 0 on a write that could not succeed"; fail=1; fi
  ( ulimit -c 0; "$CC" "$@" >&- 2>"$T/flush_$label.closed.err" ); got=$?
  if [ "$got" != 0 ]; then echo "ok   flush_$label(closed stdout): reported the failed write with rc $got"
  else echo "FAIL flush_$label(closed stdout): exit 0 with no descriptor to write to"; fail=1; fi
}
# `${PIPESTATUS[0]}`, never `$?` — `$?` is `head`'s and it is 0 every time. And `trap '' PIPE` for the child:
# with the default disposition Linux delivers SIGPIPE before `write` returns, the shell reports 141, and the
# program's OWN status is never observed — so 141 is a failure here, not a pass for the wrong reason.
flush_reject_short() { # label, argv… (source last)
  label="$1"; shift
  ( trap '' PIPE; ulimit -c 0; exec "$CC" "$@" ) 2>"$T/flush_$label.short.err" | head -c 1 >/dev/null
  got=${PIPESTATUS[0]}
  if [ "$got" = 141 ]; then echo "FAIL flush_$label(short pipe): SIGPIPE killed it, the program's own status was never observed"; fail=1
  elif [ "$got" != 0 ]; then echo "ok   flush_$label(short pipe): reported the short write with rc $got"
  else echo "FAIL flush_$label(short pipe): exit 0 having written one buffer of many"; fail=1; fi
}
# The short-write rows need an output LARGER than one 64 KiB pipe buffer on BOTH surfaces, and no tracked
# fixture comes close (the largest fmt output is 5 509 bytes), so the input is generated here rather than
# added to `test/` — which also keeps the corpus manifest untouched. The shape is deliberate: 6 000 calls to
# ONE callee. 33 DISTINCT callees in a single function SEGFAULTS the x86 lower (measured: 32 is fine, 33 is
# rc 139, while `check`, `wat` and `aarch64` all accept it — a separate defect recorded in), and
# generating the obvious 1 000-distinct-function program would have made this row fail for that reason
# instead. Measured on this shape: fmt writes 84 116 bytes in 52 ms, the GAS dump 834 647 bytes in 1.3 s.
# The fmt path carried a FIXED 64 MiB arena while its consumers scale LINEARLY with the source — decls 8 B
# per input byte, ev 16, comments 8, and a `Decl` record bumped per declaration TWICE because pass 1's
# records are never reclaimed. So `alatyr fmt src/lower.al` (1.4 MB, 32 % of the compiler) died with
# `rt: arena overflow (bump past cap)` and zero bytes out: fmt could not format the module that most needs
# it. Measured pre-fix ceiling ~963 KB, and it is DECLARATION-bound, not byte-bound — same 1.2 MB input takes
# 4.71 s as 24 000 one-line decls and 1.14 s as 1 469 long-bodied ones. No tracked fixture can lock this: a
# 1 MB `test/*.al` belongs in neither git nor the corpus manifest, so the input is generated, with one `##`
# per declaration so the comment guard actually bites, and a non-vacuity assertion on the generated size.
fmt_large_input_test() { # min-bytes, want-exit
  fd="$T/e2e_fmtlarge"; rm -rf "$fd"; mkdir -p "$fd"
  src="$fd/fmt_large.al"
  awk -v want="$1" 'BEGIN {
    printf "## A GENERATED input, bigger than the fixed arena the fmt path used to carry.\n"
    printf "f0 := fn() -> u64 { return 0 }\n"
    ## the running byte count is an estimate from `length()`, so overshoot deliberately: the assertion
    ## below is the one that must be satisfied, and it caught a generator that landed 166 B short.
    b = 0; n = 0
    while (b < want + 8192) {
      n += 1
      l = sprintf("## doc comment for the generated function f%d\n", n); printf "%s", l; b += length(l)
      l = sprintf("f%d := fn(x : u64) -> u64 {\n  mut acc : u64 = x\n", n); printf "%s", l; b += length(l)
      for (k = 0; k < 30; k++) { l = sprintf("  acc += %d\n  acc -= %d\n", k, k); printf "%s", l; b += length(l) }
      l = sprintf("  return acc + %d\n}\n", n); printf "%s", l; b += length(l)
    }
    printf "## the entry point: the formatted program must still build and run.\n"
    printf "main := fn() -> u64 { return f1(41) }\n"
  }' > "$src"
  n=$(wc -c < "$src")
  if [ "$n" -lt "$1" ]; then echo "FAIL fmt_large_input: generated $n B, wanted >= $1 B - the row cannot reach the old ceiling"; fail=1; return; fi
  o1="$fd/fmt_large_out.al"; o2="$fd/fmt_large_out2.al"
  ( ulimit -c 0; "$CC" fmt "$src" > "$o1" 2>"$fd/err" ) || { echo "FAIL fmt_large_input: fmt of $n B failed [$(head -c 120 "$fd/err")]"; fail=1; return; }
  [ -s "$o1" ] || { echo "FAIL fmt_large_input: empty output"; fail=1; return; }
  ( ulimit -c 0; "$CC" fmt "$o1" > "$o2" 2>/dev/null ) || { echo "FAIL fmt_large_input: re-emit"; fail=1; return; }
  diff -q "$o1" "$o2" >/dev/null || { echo "FAIL fmt_large_input: NOT idempotent"; fail=1; return; }
  sc=$(grep -c '##' "$src"); oc=$(grep -c '##' "$o1")
  [ "$sc" = "$oc" ] || { echo "FAIL fmt_large_input: comments $oc want $sc"; fail=1; return; }
  ## Build outside the runtime deadline and time only the program (#1251): `$CC run` put a full compile
  ## of the generated program under the 10 s deadline, and omen's load turned that into a red gate.
  "$CC" -o "$fd/fmt_large_bin" "$o1" >"$fd/build.log" 2>&1 ||
    { echo "FAIL fmt_large_input: the formatted program does not build [$(head -c 120 "$fd/build.log")]"; fail=1; return; }
  _e2e_exec_in "$fd" "$fd/fmt_large_bin" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "fmt_large_input" "$got"; then return; fi
  if [ "$got" = "$2" ]; then echo "ok   fmt_large_input: $n B formatted, idempotent, $sc comments kept, runs $got"
  else echo "FAIL fmt_large_input: formatted runs $got want $2"; fail=1; fi
}

flush_status_test() {
  fd="$T/e2e_flush"; rm -rf "$fd"; mkdir -p "$fd"
  printf 'main := fn() -> u64 {\n  return 42\n}\n' > "$fd/small.al"
  printf 'f0 := fn() -> u64 { return 1 }\nmain := fn() -> u64 {\n  mut acc : u64 = 0\n' > "$fd/big.al"
  i=0; while [ "$i" -lt 6000 ]; do printf '  acc += f0()\n' >> "$fd/big.al"; i=$((i+1)); done
  printf '  if acc == 0 { return 1 }\n  42\n}\n' >> "$fd/big.al"
  ( ulimit -c 0; "$CC" "$fd/big.al" > "$fd/big.s" 2>/dev/null ) || { echo "FAIL flush_status: the generated source does not compile"; fail=1; return; }
  ( ulimit -c 0; "$CC" fmt "$fd/big.al" > "$fd/big.fmt" 2>/dev/null ) || { echo "FAIL flush_status: the generated source does not format"; fail=1; return; }
  nd=$(wc -c < "$fd/big.s"); nf=$(wc -c < "$fd/big.fmt")
  if [ "$nd" -le 65536 ] || [ "$nf" -le 65536 ]; then
    echo "FAIL flush_status: generated dump $nd B / fmt $nf B — one pipe buffer or less on a surface, so its short-write row would prove nothing"; fail=1; return
  fi
  echo "ok   flush_status: generated dump $nd B and fmt $nf B, both past one 64 KiB pipe buffer"
  flush_reject dump "$fd/small.al"
  flush_reject fmt fmt "$fd/small.al"
  flush_reject_short dump "$fd/big.al"
  flush_reject_short fmt fmt "$fd/big.al"
}

# Issue #226 / runtime robustness: the compiler's internal `rt::Arena` constructor must turn a
# failed `mmap` into its defined panic (stderr + exit 1) before publishing a pointer. The source is
# generated in the row-private directory so this harness does not add an oracle row. Parent evidence
# on origin/main before the fix: with `ulimit -v 32768`, this valid input made `check` die with rc=139
# (SIGSEGV) and no diagnostic; without the limit it returned 0.
arena_init_mmap_failure_test() {
  fd="$T/e2e_arena_init_failure"; rm -rf "$fd"; mkdir -p "$fd"
  src="$fd/arena_init_mmap_failure.al"
  printf '%s\n' \
    '## Valid input used to exercise the compiler startup arena under a deterministic address-space limit.' \
    '## On the parent compiler, `ulimit -v 32768` produced rc=139 (SIGSEGV) before this fix.' \
    'main := fn() -> u64 { return 42 }' > "$src"
  "$CC" check "$src" >/dev/null 2>&1 || { echo "FAIL arena_init_mmap_failure: unrestricted startup"; fail=1; return; }
  out="$fd/stdout"; err="$fd/stderr"
  ( ulimit -c 0; ulimit -v 32768 || exit 125; "$CC" check "$src" >"$out" 2>"$err" ); got=$?
  if [ "$got" != 1 ]; then
    echo "FAIL arena_init_mmap_failure: constrained check rc=$got want 1 (mmap failure must panic)"
    fail=1; return
  fi
  if [ -s "$out" ]; then
    echo "FAIL arena_init_mmap_failure: constrained check wrote $(wc -c < "$out") bytes to stdout"
    fail=1; return
  fi
  if grep -qF 'rt: arena initialization failed (mmap)' "$err"; then
    echo "ok   arena_init_mmap_failure: startup survives mmap failure with controlled rc=1"
  else
    echo "FAIL arena_init_mmap_failure: diagnostic missing [rt: arena initialization failed (mmap)]"
    fail=1
  fi
}

fmt_package_test() {
  pd="$T/e2e_fmtpkg"
  rm -rf "$pd"; mkdir -p "$pd/src/nested"
  printf 'app:=Package(version="0.1.0",source_dir="src",target_dir="target",targets=[Target(arch=Arch.x86_64,os=Os.linux,env=Env.gnu,container=Container.elf,entry="_start",output="fmtpkg")])\n' > "$pd/package.al"
  printf 'main:=fn()->u64{\nreturn 42\n}\n' > "$pd/src/a.al"
  printf 'value:=fn()->u64{return 1}\n' > "$pd/src/b.al"
  printf 'nested:=fn()->u64{return 3}\n' > "$pd/src/nested/c.al"
  ( cd "$pd" && "$CC" fmt ) >/dev/null 2>&1 || { echo "FAIL fmt_package: valid package rewrite"; fail=1; return; }
  grep -qF 'app := Package(' "$pd/package.al" || { echo "FAIL fmt_package: manifest not formatted"; fail=1; return; }
  grep -qF 'main := fn() -> u64 {' "$pd/src/a.al" || { echo "FAIL fmt_package: source not formatted"; fail=1; return; }
  grep -qF 'nested := fn() -> u64 {' "$pd/src/nested/c.al" || { echo "FAIL fmt_package: nested source not formatted"; fail=1; return; }
  before="$pd/before.sha256"; after="$pd/after.sha256"
  find "$pd" -type f -name '*.al' -print0 | sort -z | xargs -0 sha256sum > "$before"
  ( cd "$pd" && "$CC" fmt ) >/dev/null 2>&1 || { echo "FAIL fmt_package: second rewrite"; fail=1; return; }
  find "$pd" -type f -name '*.al' -print0 | sort -z | xargs -0 sha256sum > "$after"
  diff -q "$before" "$after" >/dev/null || { echo "FAIL fmt_package: NOT idempotent"; fail=1; return; }
  printf 'not valid syntax !!!\n' > "$pd/src/z.al"
  cp "$pd/src/z.al" "$pd/invalid.before"
  ( cd "$pd" && "$CC" fmt ) >/dev/null 2>&1; got=$?
  if [ "$got" = 0 ]; then echo "FAIL fmt_package: invalid source accepted"; fail=1; return; fi
  cmp -s "$pd/src/z.al" "$pd/invalid.before" || { echo "FAIL fmt_package: invalid source changed"; fail=1; return; }
  echo "ok   fmt_package: recursive + manifest + idempotent + invalid unchanged"
}

# manifest `Target.entry`: build a package whose manifest names a NON-default ELF entry
# symbol, run the artifact (exit must match), and confirm the entry is a REAL exported symbol rather
# than a compiler-synthesized `<entry> -> main__main` wrapper. Keeping `main` with a different exit
# value proves the loader starts at `@export("myentry")`, while an old wrapper would duplicate `myentry`.
# The exported entry exits directly: ELF jumps to it without a caller, so a normal `return` would be invalid.
manifest_entry_test() { # want-exit
  pd="$T/e2e_pkgentry"
  rm -rf "$pd"; mkdir -p "$pd/src"
  printf 'app := Package(version = "0.1.0", source_dir = "src", target_dir = "target", targets = [\n  Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "myentry", output = "prog"),\n])\n' > "$pd/package.al"
  printf '@export("myentry") entry := fn() { exit(%s) }\nmain := fn() -> u64 { return 7 }\n' "$1" > "$pd/src/main.al"
  ( cd "$pd" && "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL manifest_entry: build"; fail=1; return; }
  _e2e_exec "$pd/target/debug/prog" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "manifest_entry" "$got"; then return; fi
  if [ "$got" != "$1" ]; then echo "FAIL manifest_entry: exit=$got want=$1"; fail=1; return; fi
  if nm "$pd/target/debug/prog" 2>/dev/null | grep -q ' T myentry'; then echo "ok   manifest_entry: exit $got, entry symbol myentry"; else echo "FAIL manifest_entry: no 'myentry' entry symbol"; fail=1; fi
}

# TOOL-6/P3 — split builds publish a deterministic exported interface/layout summary next to the
# artifact. This is deliberately a two-module package so the split path is exercised; a cold rebuild
# must reproduce the sidecar byte-for-byte and expose both scalar signatures and resolved layout facts.
interface_summary_test() {
  pd="$T/e2e_iface_summary"; rm -rf "$pd"; mkdir -p "$pd/src"
  cat > "$pd/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target", targets = [
  Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "iface"),
])
EOF
  cat > "$pd/src/types.al" <<'EOF'
pub Point := struct { x : u64, y : u64 }
pub make_point := fn() -> Point { Point(x = 40, y = 2) }
EOF
cat > "$pd/src/main.al" <<'EOF'
answer := @export("answer_export") fn() -> u64 { return 42 }
main := fn() -> u64 { return answer() }
EOF
  ( cd "$pd" && ALATYR_OSPLIT=1 "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL interface_summary: split build"; fail=1; return; }
bin="$pd/target/debug/iface"; side="$pd/target/debug/iface.interface"
  [ -x "$bin" ] || { echo "FAIL interface_summary: no artifact"; fail=1; return; }
  [ -s "$side" ] || { echo "FAIL interface_summary: no sidecar"; fail=1; return; }
  _e2e_exec "$bin" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "interface_summary" "$got"; then return; fi
  if [ "$got" != 42 ]; then echo "FAIL interface_summary: artifact exit=$got want=42"; fail=1; return; fi
  grep -qF 'format=alatyr-interface-summary' "$side" || { echo "FAIL interface_summary: format marker"; fail=1; return; }
  grep -qF 'hash=fnv1a64' "$side" || { echo "FAIL interface_summary: hash marker"; fail=1; return; }
  grep -qF 'module_count=2' "$side" || { echo "FAIL interface_summary: module count"; fail=1; return; }
  grep -qF 'decl kind=struct name=Point' "$side" || { echo "FAIL interface_summary: Point signature"; fail=1; return; }
  grep -qF 'field name=x' "$side" || { echo "FAIL interface_summary: Point field layout"; fail=1; return; }
  grep -qF 'decl kind=fn name=make_point' "$side" || { echo "FAIL interface_summary: function signature"; fail=1; return; }
  grep -qF 'decl kind=fn name=answer' "$side" || { echo "FAIL interface_summary: exported function"; fail=1; return; }
  grep -qF 'module_interface_hash=' "$side" || { echo "FAIL interface_summary: per-module hash"; fail=1; return; }
  grep -qF 'module=main' "$side" || { echo "FAIL interface_summary: second module"; fail=1; return; }
  grep -qF 'interface_hash=' "$side" || { echo "FAIL interface_summary: aggregate hash"; fail=1; return; }
  first_hash="$(awk -F= '$1 == "interface_hash" { print $2; exit }' "$side")"
  [ -n "$first_hash" ] || { echo "FAIL interface_summary: empty aggregate hash"; fail=1; return; }
  cp "$side" "$pd/first.interface"
rm -f "$pd/target/debug/iface" "$pd/target/debug/iface.interface" "$pd/target/debug/iface.manifest"
  ( cd "$pd" && ALATYR_OSPLIT=1 "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL interface_summary: cold rebuild"; fail=1; return; }
  cmp -s "$pd/first.interface" "$side" || { echo "FAIL interface_summary: cold sidecar is not deterministic"; fail=1; return; }
  # Adversarial invalidation: change an observable exported layout fact while keeping the package
  # buildable and its runtime result unchanged. A cache key that omits layout would incorrectly
  # reuse the previous sidecar/hash here.
  sed -i 's/y : u64/y2 : u64/; s/y = 2/y2 = 2/' "$pd/src/types.al"
  grep -qF 'y2 : u64' "$pd/src/types.al" || { echo "FAIL interface_summary: API mutation"; fail=1; return; }
rm -f "$pd/target/debug/iface" "$pd/target/debug/iface.interface" "$pd/target/debug/iface.manifest"
  ( cd "$pd" && ALATYR_OSPLIT=1 "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL interface_summary: changed-API build"; fail=1; return; }
  changed_hash="$(awk -F= '$1 == "interface_hash" { print $2; exit }' "$side")"
  [ -s "$side" ] || { echo "FAIL interface_summary: changed-API sidecar missing"; fail=1; return; }
  if cmp -s "$pd/first.interface" "$side"; then
    echo "FAIL interface_summary: exported layout change did not change sidecar"; fail=1; return
  fi
  if [ "$changed_hash" = "$first_hash" ]; then
    echo "FAIL interface_summary: exported layout change did not change interface hash"; fail=1; return
  fi
  cp "$side" "$pd/changed.interface"
rm -f "$pd/target/debug/iface" "$pd/target/debug/iface.interface" "$pd/target/debug/iface.manifest"
  ( cd "$pd" && ALATYR_OSPLIT=1 "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL interface_summary: changed-API cold rebuild"; fail=1; return; }
  cmp -s "$pd/changed.interface" "$side" || { echo "FAIL interface_summary: changed-API cold sidecar is not deterministic"; fail=1; return; }
  _e2e_exec "$bin" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "interface_summary" "$got"; then return; fi
  if [ "$got" != 42 ]; then echo "FAIL interface_summary: changed-API artifact exit=$got want=42"; fail=1; return; fi
  echo "ok   interface_summary: API/layout facts + cold determinism + adversarial invalidation"
}

## Issue #363 / Stdlib §3.6 — an external package must reach CharIter through the public
## `chars`/`iter`/`next` surface, in the qualified, bare and UFCS spellings the appendix shows.
## The parent rejection is recorded in the fixture; this row proves the fixed package has no artifact
## during check and runs the external consumer to 42 after build.
## Deliberately NO `ALATYR_OSPLIT=1`: this row must exercise the DEFAULT build path, which is the one
## #363 is about. `src/cli.al` documents the split path as tripping a self-host-lower codegen fault
## under some allocation layouts, so a permanent gate row on it could redden for reasons unrelated to
## CharIter; the failure-first rejection and the fixed 42 were both re-measured on the default path.
issue363_chariter_public_test() {
  local p="$(_fixture_tree package)/issue363_chariter_public"
  local err="$T/issue363_chariter_public.check.err"
  [ -f "$p/package.al" ] || { echo "MISS issue363_chariter_public: no package manifest"; fail=1; return; }
  [ -f "$p/src/main.al" ] || { echo "MISS issue363_chariter_public: no external consumer"; fail=1; return; }

  rm -rf "$p/target"
  ( cd "$p" && "$CC" check package.al ) >"$T/issue363_chariter_public.check.out" 2>"$err"
  local rc=$?
  if [ "$rc" != 0 ] || [ -e "$p/target" ] || [ -s "$T/issue363_chariter_public.check.out" ] || [ -s "$err" ]; then
    echo "FAIL issue363_chariter_public: check rc=$rc target=$(test -e "$p/target" && echo yes || echo no) diagnostic=$(cat "$err" 2>/dev/null)"
    fail=1
    return
  fi

  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >"$T/issue363_chariter_public.build.out" 2>"$T/issue363_chariter_public.build.err"
  rc=$?
  local bin="$p/target/debug/issue363-chariter-public"
  if [ "$rc" != 0 ] || [ ! -x "$bin" ]; then
    echo "FAIL issue363_chariter_public: build rc=$rc artifact=$(test -x "$bin" && echo yes || echo no) diagnostic=$(cat "$T/issue363_chariter_public.build.err" 2>/dev/null)"
    fail=1
    return
  fi

  _e2e_exec "$bin" >/dev/null 2>&1
  local got=$?
  if _e2e_runtime_failure "issue363_chariter_public" "$got"; then return; fi
  if [ "$got" = 42 ]; then
    echo "ok   issue363_chariter_public: external qualified/bare/UFCS chars-iter-next consumer, artifact 42"
  else
    echo "FAIL issue363_chariter_public: artifact exit=$got want 42"
    fail=1
  fi
  rm -rf "$p/target"
}

## Issue #524 / Stdlib §1 + §7.1, appendix §8.6, Modules §3:90-92 — an EXTERNAL package must reach
## the base tier through the qualified `pub`-chain surface. §8.6 makes every definition in the stdlib
## appendix required v1 content, §3:90-92 makes the `pub` chain to the root the ONLY way out of a
## package, and §1/§7.1 require the base tier to be reachable from any program. Seven families are
## exercised in one artifact (num overflow policies, cmp `eq`/`lt`, derive `eq`/`lt`, u128 `uint(N)`
## operators, the §5.1/§5.2.1 alloc surface, `assert`, `exit`); every one of them was refused with a
## located `check` diagnostic on the parent. The parent rejection is recorded in the fixture; this
## row proves the fixed package leaves NO artifact during check and runs the external consumer to 42
## after build. Default build path, no `ALATYR_OSPLIT`.
issue524_base_tier_public_test() {
  local p="$(_fixture_tree package)/issue524_base_tier_public"
  local err="$T/issue524_base_tier_public.check.err"
  [ -f "$p/package.al" ] || { echo "MISS issue524_base_tier_public: no package manifest"; fail=1; return; }
  [ -f "$p/src/main.al" ] || { echo "MISS issue524_base_tier_public: no external consumer"; fail=1; return; }

  rm -rf "$p/target"
  ( cd "$p" && "$CC" check package.al ) >"$T/issue524_base_tier_public.check.out" 2>"$err"
  local rc=$?
  if [ "$rc" != 0 ] || [ -e "$p/target" ] || [ -s "$T/issue524_base_tier_public.check.out" ] || [ -s "$err" ]; then
    echo "FAIL issue524_base_tier_public: check rc=$rc target=$(test -e "$p/target" && echo yes || echo no) diagnostic=$(cat "$err" 2>/dev/null)"
    fail=1
    return
  fi

  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >"$T/issue524_base_tier_public.build.out" 2>"$T/issue524_base_tier_public.build.err"
  rc=$?
  local bin="$p/target/debug/issue524-base-tier-public"
  if [ "$rc" != 0 ] || [ ! -x "$bin" ]; then
    echo "FAIL issue524_base_tier_public: build rc=$rc artifact=$(test -x "$bin" && echo yes || echo no) diagnostic=$(cat "$T/issue524_base_tier_public.build.err" 2>/dev/null)"
    fail=1
    return
  fi

  _e2e_exec "$bin" >/dev/null 2>&1
  local got=$?
  if _e2e_runtime_failure "issue524_base_tier_public" "$got"; then return; fi
  if [ "$got" = 42 ]; then
    echo "ok   issue524_base_tier_public: external qualified num/cmp/derive/u128/alloc/assert/exit consumer, artifact 42"
  else
    echo "FAIL issue524_base_tier_public: artifact exit=$got want 42"
    fail=1
  fi
  rm -rf "$p/target"
}

## Issue #404 / Stdlib appendix §6 + §8.5 — an external package must reach `HashMap`'s iterator
## protocol through the public QUALIFIED `iter`/`next` surface. §6 names `iter` in the closed v1
## surface of `HashMap(K, V)` and §8.5 makes the §6 alloc-tier types required content given an
## allocator; Modules §3 makes the external API exactly the pub-chain-reachable one. The parent
## rejection is recorded in the fixture; this row proves the fixed package leaves NO artifact during
## check and runs the external consumer to 42 after build. Default build path, no `ALATYR_OSPLIT`.
issue404_hashmap_public_test() {
  local p="$(_fixture_tree package)/issue404_hashmap_public"
  local err="$T/issue404_hashmap_public.check.err"
  [ -f "$p/package.al" ] || { echo "MISS issue404_hashmap_public: no package manifest"; fail=1; return; }
  [ -f "$p/src/main.al" ] || { echo "MISS issue404_hashmap_public: no external consumer"; fail=1; return; }

  rm -rf "$p/target"
  ( cd "$p" && "$CC" check package.al ) >"$T/issue404_hashmap_public.check.out" 2>"$err"
  local rc=$?
  if [ "$rc" != 0 ] || [ -e "$p/target" ] || [ -s "$T/issue404_hashmap_public.check.out" ] || [ -s "$err" ]; then
    echo "FAIL issue404_hashmap_public: check rc=$rc target=$(test -e "$p/target" && echo yes || echo no) diagnostic=$(cat "$err" 2>/dev/null)"
    fail=1
    return
  fi

  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >"$T/issue404_hashmap_public.build.out" 2>"$T/issue404_hashmap_public.build.err"
  rc=$?
  local bin="$p/target/debug/issue404-hashmap-public"
  if [ "$rc" != 0 ] || [ ! -x "$bin" ]; then
    echo "FAIL issue404_hashmap_public: build rc=$rc artifact=$(test -x "$bin" && echo yes || echo no) diagnostic=$(cat "$T/issue404_hashmap_public.build.err" 2>/dev/null)"
    fail=1
    return
  fi

  _e2e_exec "$bin" >/dev/null 2>&1
  local got=$?
  if _e2e_runtime_failure "issue404_hashmap_public" "$got"; then return; fi
  if [ "$got" = 42 ]; then
    echo "ok   issue404_hashmap_public: external qualified hashmap iter/next consumer, artifact 42"
  else
    echo "FAIL issue404_hashmap_public: artifact exit=$got want 42"
    fail=1
  fi
  rm -rf "$p/target"
}

## Issue #452 / Stdlib appendix §3.6 + §8.2 — an external package must reach the FIFTH enumerated
## `str` operation, `str_at(in p : usize, in n : usize) -> str`, through its public QUALIFIED path.
## §8.2 items 2 and 6 make the enumerated operations required v1 content and Modules §3 fixes the
## external API as exactly the pub-chain-reachable surface, so an unmarked declaration is not part of
## it. The parent rejection is recorded in the fixture; this row proves the fixed package leaves NO
## artifact during check and runs the external consumer to 42 after build. The consumer also carries
## the bare and UFCS spellings, which resolved on the parent through the unqualified arm's missing
## visibility test (#403) and must keep resolving. Default build path, no `ALATYR_OSPLIT`: the split
## path is documented in `src/cli.al` as tripping a self-host-lower fault under some allocation
## layouts, so a permanent row on it could redden for reasons unrelated to `str_at`.
issue452_str_at_public_test() {
  local p="$(_fixture_tree package)/issue452_str_at_public"
  local err="$T/issue452_str_at_public.check.err"
  [ -f "$p/package.al" ] || { echo "MISS issue452_str_at_public: no package manifest"; fail=1; return; }
  [ -f "$p/src/main.al" ] || { echo "MISS issue452_str_at_public: no external consumer"; fail=1; return; }

  rm -rf "$p/target"
  ( cd "$p" && "$CC" check package.al ) >"$T/issue452_str_at_public.check.out" 2>"$err"
  local rc=$?
  if [ "$rc" != 0 ] || [ -e "$p/target" ] || [ -s "$T/issue452_str_at_public.check.out" ] || [ -s "$err" ]; then
    echo "FAIL issue452_str_at_public: check rc=$rc target=$(test -e "$p/target" && echo yes || echo no) diagnostic=$(cat "$err" 2>/dev/null)"
    fail=1
    return
  fi

  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >"$T/issue452_str_at_public.build.out" 2>"$T/issue452_str_at_public.build.err"
  rc=$?
  local bin="$p/target/debug/issue452-str-at-public"
  if [ "$rc" != 0 ] || [ ! -x "$bin" ]; then
    echo "FAIL issue452_str_at_public: build rc=$rc artifact=$(test -x "$bin" && echo yes || echo no) diagnostic=$(cat "$T/issue452_str_at_public.build.err" 2>/dev/null)"
    fail=1
    return
  fi

  _e2e_exec "$bin" >/dev/null 2>&1
  local got=$?
  if _e2e_runtime_failure "issue452_str_at_public" "$got"; then return; fi
  if [ "$got" = 42 ]; then
    echo "ok   issue452_str_at_public: external qualified/bare/UFCS str_at address view, artifact 42"
  else
    echo "FAIL issue452_str_at_public: artifact exit=$got want 42"
    fail=1
  fi
  rm -rf "$p/target"
}

# a flat single-file package may define its own default `_start` directly in
# `package.al` when no source modules are present. The manifest binding is inert source data; the
# user-defined `_start` must remain the ELF entry and must not be replaced by a `main__main` wrapper.
single_file_start_test() {
  pd="$T/e2e_single_start"
  rm -rf "$pd"; mkdir -p "$pd"
  cat > "$pd/package.al" <<'EOF'
app := Package(version = "0.1.0")
print := std::fmt::print

_start := fn() {
  print("Hello, world!\n")
  exit(0)
}
EOF
  ( cd "$pd" && "$CC" check package.al ) >/dev/null 2>&1 || { echo "FAIL single_file_start: check"; fail=1; return; }
  ( cd "$pd" && "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL single_file_start: build"; fail=1; return; }
  stdout="$T/e2e_single_start.stdout"
  _e2e_exec_capture "$stdout" "$pd/target/debug/a.out" 2>/dev/null; rc=$?
  out="$(<"$stdout")"
  if _e2e_runtime_failure "single_file_start(artifact)" "$rc"; then return; fi
  if [ "$rc" != 0 ] || [ "$out" != "Hello, world!" ]; then
    echo "FAIL single_file_start: artifact output=[$out] rc=$rc"; fail=1; return
  fi
  stdout="$T/e2e_single_start.run.stdout"
  _e2e_exec_capture_in "$stdout" "$pd" "$CC" run package.al 2>/dev/null; rc=$?
  out="$(<"$stdout")"
  if _e2e_runtime_failure "single_file_start(run)" "$rc"; then return; fi
  if [ "$rc" = 0 ] && [ "$out" = "Hello, world!" ]; then
    echo "ok   single_file_start: check + build/run + default _start"
  else
    echo "FAIL single_file_start: run output=[$out] rc=$rc"; fail=1
  fi
}

# FND-11 (Tooling §2.3) — manifest `limits` CEILING vs a file's `@limits`: a file may only be STRICTER
# (its @limits must be ⊇ the ceiling). Three package builds against ceiling `[no_alloc]`:
#  - REJECT: a module whose @limits OMITS a ceiling limit (`@limits(no_comptime)`) → build fails loud;
#  - ACCEPT: a module whose @limits is ⊇ the ceiling (`@limits(no_alloc, no_comptime)`) → builds + runs;
#  - INHERIT: a module with NO @limits inherits the ceiling → builds. Proves the ceiling is read from
#    the manifest and the stricter-than-ceiling contract is enforced only at the manifest-build path.
manifest_limits_ceiling_test() {
  hdr='app := Package(version = "0.1.0", source_dir = "src", target_dir = "target", limits = [no_alloc], targets = [\n  Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "prog"),\n])\n'
  # REJECT
  pd="$T/e2e_limceil_rej"; rm -rf "$pd"; mkdir -p "$pd/src"
  printf "$hdr" > "$pd/package.al"
  printf '@limits(no_comptime)\nmain := fn() -> u64 { return 0 }\n' > "$pd/src/main.al"
  msg="$( cd "$pd" && "$CC" build package.al 2>&1 >/dev/null )"; rc=$?
  if [ "$rc" != 0 ]; then echo "ok   manifest_limits_ceiling(reject): laxer @limits build rejected"; else echo "FAIL manifest_limits_ceiling(reject): build succeeded, want fail-loud"; fail=1; fi
  # FND-10/11 build-time located diagnostic (§1 item 6 / §5): the fail-loud abort must carry a
  # SOURCE LOCATION (the `@limits` marker is on line 1 of main.al), not a bare unlocated panic.
  case "$msg" in
    *"at line 1 in main"*) echo "ok   manifest_limits_ceiling(reject): located line 1 in main" ;;
    *) echo "FAIL manifest_limits_ceiling(reject): want 'at line 1 in main', got: $msg"; fail=1 ;;
  esac
  # ACCEPT
  pa="$T/e2e_limceil_acc"; rm -rf "$pa"; mkdir -p "$pa/src"
  printf "$hdr" > "$pa/package.al"
  printf '@limits(no_alloc, no_comptime)\nmain := fn() -> u64 { return 7 }\n' > "$pa/src/main.al"
  ( cd "$pa" && "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL manifest_limits_ceiling(accept): build"; fail=1; return; }
  _e2e_exec "$pa/target/debug/prog" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "manifest_limits_ceiling(accept)" "$got"; then return; fi
  if [ "$got" = 7 ]; then echo "ok   manifest_limits_ceiling(accept): stricter @limits builds + runs 7"; else echo "FAIL manifest_limits_ceiling(accept): exit=$got want=7"; fail=1; fi
  # INHERIT (no @limits)
  pi="$T/e2e_limceil_inh"; rm -rf "$pi"; mkdir -p "$pi/src"
  printf "$hdr" > "$pi/package.al"
  printf 'main := fn() -> u64 { return 5 }\n' > "$pi/src/main.al"
  ( cd "$pi" && "$CC" build package.al ) >/dev/null 2>&1
  if [ "$?" = 0 ]; then echo "ok   manifest_limits_ceiling(inherit): no @limits inherits ceiling, builds"; else echo "FAIL manifest_limits_ceiling(inherit): build failed, want accept"; fail=1; fi
  # ENFORCE: a no-@limits module INHERITS the ceiling AND is restricted by it — a ceiling `[no_unchecked]`
  # with a module (no @limits) that USES `unchecked` must fail the build (the ceiling is enforced, not
  # merely validated against a present @limits).
  hdru='app := Package(version = "0.1.0", source_dir = "src", target_dir = "target", limits = [no_unchecked], targets = [\n  Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "prog"),\n])\n'
  pe="$T/e2e_limceil_enf"; rm -rf "$pe"; mkdir -p "$pe/src"
  printf "$hdru" > "$pe/package.al"
  printf 'main := fn() -> u64 { return unchecked (40 + 2) }\n' > "$pe/src/main.al"
  msg="$( cd "$pe" && "$CC" build package.al 2>&1 >/dev/null )"; rc=$?
  if [ "$rc" != 0 ]; then echo "ok   manifest_limits_ceiling(enforce): inherited ceiling limit enforced (unchecked rejected)"; else echo "FAIL manifest_limits_ceiling(enforce): build succeeded, want fail-loud"; fail=1; fi
  # the inherited-ceiling violation is located at the offending fn (main, line 1).
  case "$msg" in
    *"at line 1 in main"*) echo "ok   manifest_limits_ceiling(enforce): located line 1 in main" ;;
    *) echo "FAIL manifest_limits_ceiling(enforce): want 'at line 1 in main', got: $msg"; fail=1 ;;
  esac
  pc="$T/e2e_limceil_check"; rm -rf "$pc"; mkdir -p "$pc/src"
  printf "$hdru" > "$pc/package.al"
  printf 'main := fn() -> u64 { return unchecked (40 + 2) }\n' > "$pc/src/main.al"
  ( cd "$pc" && "$CC" check package.al ) >/dev/null 2>&1
  if [ "$?" != 0 ]; then echo "ok   manifest_limits_ceiling(check): inherited ceiling limit enforced in check"; else echo "FAIL manifest_limits_ceiling(check): check accepted, want reject"; fail=1; fi
}

# FND-11 / codec probe — the checked-in package fixtures use the manifest's enum projection spelling
# (`Limit.*`) and exercise every package-aware verb. Keep these separate from the generated ceiling
# helper above: that helper's bare names protect the original scanner contract, while this row locks the
# syntax the real Manifest type exposes. Rejecting through `run`/`test` matters because both compile the
# package before dispatching the result; accepting an equal file contract proves the ceiling is inclusive.
manifest_limits_qualified_package_test() {
  root="$(_fixture_tree package)/limits_ceiling"
  for d in inherited equal capabilities; do
    [ -f "$root/$d/package.al" ] || { echo "MISS manifest_limits_qualified_package: $root/$d/package.al"; fail=1; return; }
  done

  p="$root/inherited"
  for verb in check build run test; do
    err="$T/limits_inherited_$verb.err"
    if [ "$verb" = run ] || [ "$verb" = test ]; then
      _e2e_exec_in "$p" "$CC" "$verb" package.al >/dev/null 2>"$err"; got=$?
      if _e2e_runtime_failure "manifest_limits_qualified_package(inherited/$verb)" "$got"; then return; fi
    else
      ( cd "$p" && "$CC" "$verb" package.al ) >/dev/null 2>"$err"; got=$?
    fi
    if [ "$got" != 0 ] && grep -qF "@limits(no_unchecked) violation" "$err"; then
      echo "ok   manifest_limits_qualified_package(inherited/$verb): rejected with inherited ceiling"
    else
      echo "FAIL manifest_limits_qualified_package(inherited/$verb): rc=$got, want located no_unchecked reject"
      fail=1
    fi
  done

  p="$root/equal"
  ( cd "$p" && "$CC" check package.al ) >/dev/null 2>&1; got=$?
  if [ "$got" = 0 ]; then echo "ok   manifest_limits_qualified_package(equal/check): accepted"; else echo "FAIL manifest_limits_qualified_package(equal/check): rc=$got want 0"; fail=1; fi
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>&1; got=$?
if [ "$got" = 0 ] && [ -x "$p/target/debug/limits-equal" ]; then
    _e2e_exec "$p/target/debug/limits-equal" >/dev/null 2>&1; artifact=$?
    if _e2e_runtime_failure "manifest_limits_qualified_package(equal/build)" "$artifact"; then return; fi
    if [ "$artifact" = 42 ]; then echo "ok   manifest_limits_qualified_package(equal/build): artifact 42"; else echo "FAIL manifest_limits_qualified_package(equal/build): artifact=$artifact want 42"; fail=1; fi
  else
    echo "FAIL manifest_limits_qualified_package(equal/build): rc=$got or artifact missing"; fail=1
  fi
  rm -rf "$p/target"
  _e2e_exec_in "$p" "$CC" run package.al >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "manifest_limits_qualified_package(equal/run)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   manifest_limits_qualified_package(equal/run): 42"; else echo "FAIL manifest_limits_qualified_package(equal/run): rc=$got want 42"; fail=1; fi
  _e2e_exec_in "$p" "$CC" test package.al >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "manifest_limits_qualified_package(equal/test)" "$got"; then return; fi
  if [ "$got" = 0 ]; then echo "ok   manifest_limits_qualified_package(equal/test): 0"; else echo "FAIL manifest_limits_qualified_package(equal/test): rc=$got want 0"; fail=1; fi
  rm -rf "$p/target"

  p="$root/capabilities"
  for verb in check build run test; do
    err="$T/limits_capabilities_$verb.err"
    if [ "$verb" = run ] || [ "$verb" = test ]; then
      _e2e_exec_in "$p" "$CC" "$verb" package.al >/dev/null 2>"$err"; got=$?
      if _e2e_runtime_failure "manifest_limits_qualified_package(capabilities/$verb)" "$got"; then return; fi
    else
      ( cd "$p" && "$CC" "$verb" package.al ) >/dev/null 2>"$err"; got=$?
    fi
    if [ "$got" != 0 ] && grep -qF "@limits(no_alloc) violation" "$err"; then
      echo "ok   manifest_limits_qualified_package(capabilities/$verb): rejected with no_alloc ceiling"
    else
      echo "FAIL manifest_limits_qualified_package(capabilities/$verb): rc=$got, want located no_alloc reject"
      fail=1
    fi
  done

  ## Keep a single-limit freestanding package here as well: the checked-in capability fixture reaches
  ## no_alloc first, so it cannot prove that the second qualified enum member is normalized independently.
  pf="$T/limits_freestanding"
  mkdir -p "$pf/src"
  cat > "$pf/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  limits = [Limit.freestanding],
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, kind = Kind.executable, output = "limits-freestanding")],
)
EOF
  cat > "$pf/src/main.al" <<'EOF'
main := fn() -> u64 {
  std::io::print("")
  42
}
EOF
  for verb in check build run test; do
    err="$T/limits_freestanding_$verb.err"
    if [ "$verb" = run ] || [ "$verb" = test ]; then
      _e2e_exec_in "$pf" "$CC" "$verb" package.al >/dev/null 2>"$err"; got=$?
      if _e2e_runtime_failure "manifest_limits_qualified_package(freestanding/$verb)" "$got"; then return; fi
    else
      ( cd "$pf" && "$CC" "$verb" package.al ) >/dev/null 2>"$err"; got=$?
    fi
    if [ "$got" != 0 ] && grep -qF "@limits(freestanding) violation" "$err"; then
      echo "ok   manifest_limits_qualified_package(freestanding/$verb): rejected with freestanding ceiling"
    else
      echo "FAIL manifest_limits_qualified_package(freestanding/$verb): rc=$got, want located freestanding reject"
      fail=1
    fi
  done
  rm -rf "$root"/inherited/target "$root"/equal/target "$root"/capabilities/target
}

# Tooling §2.7 / §120 (§2.6) — manifest `profile_flags` exposed as the comptime constant `build.<name>`.
# Four package builds (declared defaults, default_profile, per-profile overrides + CLI selection):
#  (1) FOLD: a bool flag (default true) + the built-in `build.debug` (debug default profile) each fold a
#      `comptime if build.<flag>` to its DEFAULT branch (dropped branch absent), and an integer flag used
#      as a BARE VALUE yields its default → exit 10 (1 debug + 2 verbose + 7 max_depth) proves all three;
#  (2) DEFAULT PROFILE: `default_profile = "release"` folds the built-in `build.debug` FALSE (else branch)
#      → exit 42 proves the default-profile selection feeds `build.debug`;
#  (3) PROFILE OVERRIDE: `--profile release` selects a declared profile and its FlagSet override.
#      `--release` is the short spelling for the same profile (the second invocation checks it).
#  (4) LOUD REJECT: an undeclared `build.<name>` FAILS the build (never a silent false/zero).
# Manifest §140 + Modules §6.1 — a package is DISCOVERED with no path argument, and every declaration
# in the package-ROOT file (`package.al`) emits an UNPREFIXED linker symbol. Each fixture is driven
# BOTH ways — a bare `alatyr <cmd>` from inside the package directory and an explicit `package.al` —
# and the two must agree; every program exits 42, checked through `run` AND through the built
# artifact. `nm` pins the emitted symbol NAMES, so a silent regression to `package__x` (or to a
# duplicate `_start` alias) cannot pass. x86_64-only (not matched by the sweeps' `^run [a-z]` grep).
root_package_test() { # dir, expected-symbols...
  d="$1"; shift
  p="$(_fixture_tree package)/$d"
  [ -f "$p/package.al" ] || { echo "MISS root_package($d): no $p/package.al"; fail=1; return; }
  for form in noarg package.al; do
    arg=""; [ "$form" = "package.al" ] && arg="package.al"
    ( cd "$p" && "$CC" check $arg ) >/dev/null 2>&1; got=$?
    if [ "$got" = 0 ]; then echo "ok   root_package($d/$form): check 0"; else echo "FAIL root_package($d/$form): check got $got want 0"; fail=1; fi
    _e2e_exec_in "$p" "$CC" run $arg >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "root_package($d/$form)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   root_package($d/$form): run 42"; else echo "FAIL root_package($d/$form): run got $got want 42"; fail=1; fi
    rm -rf "$p/target"
    ( cd "$p" && "$CC" build $arg ) >/dev/null 2>&1
    exe=$(find "$p/target/debug" -maxdepth 1 -type f ! -name '*.s' ! -name '*.o' 2>/dev/null | head -1)
    [ -x "${exe:-/nonexistent}" ] || { echo "FAIL root_package($d/$form): build produced no artifact"; fail=1; rm -rf "$p/target"; continue; }
    _e2e_exec "$exe" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "root_package($d/$form)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   root_package($d/$form): artifact 42"; else echo "FAIL root_package($d/$form): artifact got $got want 42"; fail=1; fi
    syms=$(nm "$exe")
    for want in "$@"; do
      if printf '%s\n' "$syms" | grep -qE " $want\$"; then
        echo "ok   root_package($d/$form): symbol $want"
      else
        echo "FAIL root_package($d/$form): symbol $want missing"; fail=1
      fi
    done
    if printf '%s\n' "$syms" | grep -q "package__"; then
      echo "FAIL root_package($d/$form): a root declaration is still module-prefixed (package__...)"; fail=1
    else
      echo "ok   root_package($d/$form): no package__ prefix survives"
    fi
    n=$(printf '%s\n' "$syms" | grep -cE " T _start\$")
    if [ "$n" = 1 ]; then echo "ok   root_package($d/$form): exactly one _start definition"; else echo "FAIL root_package($d/$form): $n _start definitions, want 1"; fail=1; fi
    rm -rf "$p/target"
  done
}

## Issue #269 — a package-owned descendant of `std::os` may name the private OsArena through its
## ancestor, but a direct Result(OsArena, IoError) value must not enter that concrete return sink. Keep
## this package fixture separate from the flat corpus because only the nested module can express the
## exact qualified private type without weakening stdlib visibility. Check and build must agree.
issue269_os_arena_return_test() {
  p="$(_fixture_tree package)/issue269_os_arena_return"
  [ -f "$p/package.al" ] || { echo "MISS issue269_os_arena_return: no $p/package.al"; fail=1; return; }
  for verb in check build; do
    rm -rf "$p/target"
    err="$T/issue269-os-arena-return.$verb.err"
    ( cd "$p" && "$CC" "$verb" package.al ) >/dev/null 2>"$err"
    rc=$?
    artifact="$p/target/debug/issue269-os-arena-return"
    if [ "$rc" = 1 ] && [ ! -e "$artifact" ] && grep -qF "type mismatch" "$err"; then
      echo "ok   issue269_os_arena_return/$verb: rejected with located type-mismatch diagnostic"
    else
      echo "FAIL issue269_os_arena_return/$verb: rc=$rc artifact=$(test -e "$artifact" && echo yes || echo no) diagnostic=$(cat "$err" 2>/dev/null)"
      fail=1
    fi
  done
}

## MOD-8 / Modules §5 + Tooling §2.6 — the anonymous package root merges declarations from package.al
## with direct source_dir child-module names. A root binding may not silently win over a same-named child;
## same-scope root declarations remain rejected, while unrelated root/child names keep the ordinary
## package path green. Check and build must agree on the located Semantic diagnostic.
mod8_root_duplicate_test() {
  root="$(_fixture_tree package)/mod8_root_duplicate"
  for spec in "merged_root_collision|duplicate name at line 1 in mylib" "root_decl_duplicate|duplicate name at line 10 in package"; do
    IFS='|' read -r name needle <<< "$spec"
    p="$root/$name"
    ( cd "$p" && "$CC" check package.al ) >/dev/null 2>"$T/mod8-$name.check.err"
    rc=$?
    if [ "$rc" = 1 ] && grep -qF "$needle" "$T/mod8-$name.check.err"; then
      echo "ok   mod8_root_duplicate/$name: check located [$needle]"
    else
      echo "FAIL mod8_root_duplicate/$name: check rc=$rc diagnostic=$(cat "$T/mod8-$name.check.err" 2>/dev/null)"; fail=1
    fi
    ( cd "$p" && "$CC" build package.al ) >/dev/null 2>"$T/mod8-$name.build.err"
    rc=$?
    if [ "$rc" = 1 ] && grep -qF "$needle" "$T/mod8-$name.build.err"; then
      echo "ok   mod8_root_duplicate/$name: build located [$needle]"
    else
      echo "FAIL mod8_root_duplicate/$name: build rc=$rc diagnostic=$(cat "$T/mod8-$name.build.err" 2>/dev/null)"; fail=1
    fi
  done

  p="$root/legal_root_child"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" check package.al ) >/dev/null 2>"$T/mod8-legal.check.err"
  rc=$?
  if [ "$rc" = 0 ]; then
    echo "ok   mod8_root_duplicate/legal_root_child: unrelated root/child names accepted"
  else
    echo "FAIL mod8_root_duplicate/legal_root_child: check rc=$rc diagnostic=$(cat "$T/mod8-legal.check.err" 2>/dev/null)"; fail=1
  fi
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>"$T/mod8-legal.build.err"
  rc=$?
  exe=$(find "$p/target/debug" -maxdepth 1 -type f ! -name '*.s' ! -name '*.o' 2>/dev/null | head -1)
  if [ "$rc" = 0 ] && [ -x "${exe:-/nonexistent}" ]; then
    _e2e_exec "$exe" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "mod8_root_duplicate/legal_root_child" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   mod8_root_duplicate/legal_root_child: artifact 42"; else echo "FAIL mod8_root_duplicate/legal_root_child: artifact=$got want 42"; fail=1; fi
  else
    echo "FAIL mod8_root_duplicate/legal_root_child: build rc=$rc artifact missing diagnostic=$(cat "$T/mod8-legal.build.err" 2>/dev/null)"; fail=1
  fi
  rm -rf "$root"/*/target
}

## BYTES — a bounded fixed-byte-array return call is not a compile-time global image. The
## tracked dual fixture locks the const path's existing aggregate-global diagnostic; the row-local
## mutable-only source independently locks the indexed-read guard, so either declaration order cannot
## hide the other path behind an earlier failure.
p1_bytes_global_test() {
  src="$E2E_TEST/p1_bytes_global_reject.al"
  err="$T/p1_bytes_global.const.err"
  "$CC" build "$src" >/dev/null 2>"$err"
  rc=$?
  if [ "$rc" = 1 ] && grep -qF "CONST module-level global initialized by a runtime CALL returning an aggregate" "$err"; then
    echo "ok   p1_bytes_global: const path keeps its located reject"
  else
    echo "FAIL p1_bytes_global: const rc=$rc diagnostic=$(cat "$err" 2>/dev/null)"; fail=1
  fi

  mutsrc="$T/p1_bytes_global_mut.al"
  mutout="$T/p1_bytes_global_mut.out"
  rm -f "$mutout"
  cat >"$mutsrc" <<'EOF'
build := fn() -> [u8; 4] {
  mut t : [u8; 4] = [0; 4]
  t[2] = 42
  t
}
mut MG : [u8; 4] = build()
main := fn() -> u64 { u64(MG[2]) }
EOF
  "$CC" -o "$mutout" "$mutsrc" >/dev/null 2>"$T/p1_bytes_global.mut.err"
  rc=$?
  if [ "$rc" = 1 ] && [ ! -e "$mutout" ] && grep -qF "indexed read of a module-level [u8;N] global initialized by a runtime CALL" "$T/p1_bytes_global.mut.err"; then
    echo "ok   p1_bytes_global: mutable indexed-read guard is located"
  else
    echo "FAIL p1_bytes_global: mutable rc=$rc artifact=$(test -e "$mutout" && echo yes || echo no) diagnostic=$(cat "$T/p1_bytes_global.mut.err" 2>/dev/null)"; fail=1
  fi
}

# Types §1/§4.1 + Modules §2 — a module-qualified type is a comptime type value whose identity includes
# its module path. Exercise the package shape from codec proposal #6, plus a same-tail decoy with a
# different layout: Result's size/payload lowering must use codec::Error rather than a same-tail type.
qualified_generic_package_test() {
  p="$(_fixture_tree package)/qualified_generic_arg"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" check package.al ) >/dev/null 2>&1; got=$?
  if [ "$got" = 0 ]; then echo "ok   qualified_generic_package: check 0"; else echo "FAIL qualified_generic_package: check got $got want 0"; fail=1; return; fi
  _e2e_exec_in "$p" "$CC" run package.al >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "qualified_generic_package(run)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   qualified_generic_package: run 42"; else echo "FAIL qualified_generic_package: run got $got want 42"; fail=1; return; fi
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL qualified_generic_package: build"; fail=1; return; }
exe="$p/target/debug/qualified-generic-arg"
  _e2e_exec "$exe" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "qualified_generic_package(artifact)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   qualified_generic_package: artifact 42"; else echo "FAIL qualified_generic_package: artifact got $got want 42"; fail=1; fi
  rm -rf "$p/target"
}

## Issue #11, bounded Slice 3a — an unknown bare nominal type in a function parameter or return
## annotation must be refused before body checking or backend emission. The positive controls keep
## ordinary scalar signatures and abstract generic type parameters admissible; all cases are generated
## in the row-private scratch tree so this front-end boundary does not enter the four-backend oracle.
issue11_signature_type_name_test() {
  d="$T/issue11_signature_type"
  rm -rf "$d"
  mkdir -p "$d"
  printf '%s\n' 'take := fn(t : Nope) -> u64 { return 1 }' 'main := fn() -> u64 { return 42 }' > "$d/bad_param.al"
  printf '%s\n' 'give := fn() -> Nope { return 0 }' 'main := fn() -> u64 { return 42 }' > "$d/bad_return.al"
  printf '%s\n' 'take := fn(t : u64) -> u64 { return t }' 'main := fn() -> u64 { return take(42) }' > "$d/control.al"
  printf '%s\n' 'id := fn(T : type, x : T) -> T { return x }' 'main := fn() -> u64 { return id(u64, 42) }' > "$d/generic.al"

  for name in bad_param bad_return; do
    src="$d/$name.al"
    out="$d/$name.bin"
    err="$d/$name.check.err"
    "$CC" check "$src" >"$d/$name.check.out" 2>"$err"
    rc=$?
    if [ "$rc" = 1 ] && [ ! -s "$d/$name.check.out" ] && grep -qF "invalid at line 1 in $name" "$err"; then
      echo "ok   issue11_signature_type_name/$name: check rejects unknown signature type"
    else
      echo "FAIL issue11_signature_type_name/$name: check rc=$rc diagnostic=$(cat "$err" 2>/dev/null)"
      fail=1
    fi
    rm -f "$out"
    "$CC" -o "$out" "$src" >"$d/$name.build.out" 2>"$d/$name.build.err"
    rc=$?
    if [ "$rc" = 1 ] && [ ! -e "$out" ] && grep -qF "invalid at line 1 in $name" "$d/$name.build.err"; then
      echo "ok   issue11_signature_type_name/$name: build rejects without artifact"
    else
      echo "FAIL issue11_signature_type_name/$name: build rc=$rc artifact=$(test -e "$out" && echo yes || echo no) diagnostic=$(cat "$d/$name.build.err" 2>/dev/null)"
      fail=1
    fi
  done

  for name in control generic; do
    src="$d/$name.al"
    out="$d/$name.bin"
    "$CC" check "$src" >"$d/$name.check.out" 2>"$d/$name.check.err"
    rc=$?
    if [ "$rc" = 0 ] && [ ! -s "$d/$name.check.err" ]; then
      echo "ok   issue11_signature_type_name/$name: check accepts control"
    else
      echo "FAIL issue11_signature_type_name/$name: check rc=$rc diagnostic=$(cat "$d/$name.check.err" 2>/dev/null)"
      fail=1
    fi
    rm -f "$out"
    "$CC" -o "$out" "$src" >"$d/$name.build.out" 2>"$d/$name.build.err"
    rc=$?
    if [ "$rc" = 0 ] && [ -x "$out" ] && [ ! -s "$d/$name.build.err" ]; then
      _e2e_exec "$out" >/dev/null 2>&1; got=$?
      if _e2e_runtime_failure "issue11_signature_type_name/$name" "$got"; then return; fi
      if [ "$got" = 42 ]; then echo "ok   issue11_signature_type_name/$name: artifact runs 42"; else echo "FAIL issue11_signature_type_name/$name: artifact=$got want 42"; fail=1; fi
    else
      echo "FAIL issue11_signature_type_name/$name: build rc=$rc artifact=$(test -x "$out" && echo yes || echo no) diagnostic=$(cat "$d/$name.build.err" 2>/dev/null)"
      fail=1
    fi
  done
  rm -rf "$d"
}

## Issue #11, first bounded slice / Modules §3 + Types §6.4 — an undeclared direct type name in a
## package-owned nested module must be refused before either `check` or `build` emits an artifact.
## The same package shape with an ancestor-declared type stays green; the existing single-file type
## builtin fixture is also exercised here so this package-only boundary cannot regress it.
issue11_package_type_name_test() {
  bad="$T/issue11_undeclared_type"
  good="$T/issue11_declared_type"
  rm -rf "$bad" "$good"
  mkdir -p "$bad/src/geo" "$good/src/geo"
  cat > "$bad/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(
      arch = Arch.x86_64,
      os = Os.linux,
      env = Env.gnu,
      container = Container.elf,
      output = "issue11-undeclared-type",
    ),
  ],
)
EOF
  cat > "$bad/src/main.al" <<'EOF'
main := fn() -> u64 {
  return geo::child::probe()
}
EOF
  cat > "$bad/src/geo/child.al" <<'EOF'
pub probe := fn() -> u64 {
  return size(Nope)
}
EOF
  cat > "$good/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(
      arch = Arch.x86_64,
      os = Os.linux,
      env = Env.gnu,
      container = Container.elf,
      output = "issue11-declared-type",
    ),
  ],
)
EOF
  cat > "$good/src/main.al" <<'EOF'
main := fn() -> u64 {
  return geo::child::probe()
}
EOF
  cat > "$good/src/geo.al" <<'EOF'
Box := struct { a : u64, b : u64 }
EOF
  cat > "$good/src/geo/child.al" <<'EOF'
pub probe := fn() -> u64 {
  return size(Box) + 26
}
EOF
  for p in "$bad" "$good"; do
    [ -f "$p/package.al" ] || { echo "MISS issue11_package_type_name: $p/package.al"; fail=1; return; }
  done

  rm -rf "$bad/target"
  err="$T/issue11-package.check.err"
  ( cd "$bad" && "$CC" check package.al ) >/dev/null 2>"$err"
  rc=$?
  if [ "$rc" = 1 ] && [ ! -e "$bad/target/debug/issue11-undeclared-type" ] \
      && grep -qF "invalid at line 2 in geo__child" "$err"; then
    echo "ok   issue11_package_type_name: check rejects undeclared package type with location"
  else
    echo "FAIL issue11_package_type_name: check rc=$rc artifact=$(test -e "$bad/target/debug/issue11-undeclared-type" && echo yes || echo no) diagnostic=$(cat "$err" 2>/dev/null)"
    fail=1
  fi

  rm -rf "$bad/target"
  err="$T/issue11-package.build.err"
  ( cd "$bad" && "$CC" build package.al ) >/dev/null 2>"$err"
  rc=$?
  if [ "$rc" = 1 ] && [ ! -e "$bad/target/debug/issue11-undeclared-type" ] \
      && grep -qF "invalid at line 2 in geo__child" "$err"; then
    echo "ok   issue11_package_type_name: build rejects undeclared package type without artifact"
  else
    echo "FAIL issue11_package_type_name: build rc=$rc artifact=$(test -e "$bad/target/debug/issue11-undeclared-type" && echo yes || echo no) diagnostic=$(cat "$err" 2>/dev/null)"
    fail=1
  fi

  rm -rf "$good/target"
  err="$T/issue11-package-control.check.err"
  ( cd "$good" && "$CC" check package.al ) >/dev/null 2>"$err"
  rc=$?
  if [ "$rc" = 0 ] && [ ! -s "$err" ]; then
    echo "ok   issue11_package_type_name: declared package control passes check"
  else
    echo "FAIL issue11_package_type_name: declared package check rc=$rc diagnostic=$(cat "$err" 2>/dev/null)"
    fail=1
  fi

  rm -rf "$good/target"
  err="$T/issue11-package-control.build.err"
  ( cd "$good" && "$CC" build package.al ) >/dev/null 2>"$err"
  build_rc=$?
  exe="$good/target/debug/issue11-declared-type"
  summary='built: profile=debug target=x86_64-linux-gnu-elf artifact=target/debug/issue11-declared-type'
  if [ "$build_rc" = 0 ] && [ -x "$exe" ] && [ "$(cat "$err")" = "$summary" ] \
      && [ "$(wc -l <"$err")" = 1 ]; then
    _e2e_exec "$exe" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "issue11_package_type_name/control" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   issue11_package_type_name: declared package control artifact runs 42"; else echo "FAIL issue11_package_type_name: declared package artifact=$got want 42"; fail=1; fi
  else
    echo "FAIL issue11_package_type_name: declared package build rc=$build_rc artifact=$(test -x "$exe" && echo yes || echo no) diagnostic=$(cat "$err" 2>/dev/null)"
    fail=1
  fi
  rm -rf "$good/target" "$bad/target"

  single="$E2E_TEST/size_type_arg.al"
  err="$T/issue11-single.check.err"
  "$CC" check "$single" >/dev/null 2>"$err"
  rc=$?
  if [ "$rc" = 0 ] && [ ! -s "$err" ]; then
    echo "ok   issue11_package_type_name: existing single-file type-builtin control passes check"
  else
    echo "FAIL issue11_package_type_name: single-file check rc=$rc diagnostic=$(cat "$err" 2>/dev/null)"
    fail=1
  fi
  out="$T/issue11-single.out"
  rm -f "$out"
  err="$T/issue11-single.build.err"
  "$CC" -o "$out" "$single" >/dev/null 2>"$err"
  rc=$?
  if [ "$rc" = 0 ] && [ -x "$out" ] && [ ! -s "$err" ]; then
    _e2e_exec "$out" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "issue11_package_type_name/single-file" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   issue11_package_type_name: existing single-file artifact runs 42"; else echo "FAIL issue11_package_type_name: single-file artifact=$got want 42"; fail=1; fi
  else
    echo "FAIL issue11_package_type_name: single-file build rc=$rc artifact=$(test -x "$out" && echo yes || echo no) diagnostic=$(cat "$err" 2>/dev/null)"
    fail=1
  fi
}

## Types §6.1 / Modules §3 — the standard-byte tuple global fence must inspect the CURRENT declaration,
## not a same-named global from another module. Generate two disposable packages with opposite source
## orders so a bare-name recovery either misses the byte global or reports the ordinary one. The fixture
## is row-local (not part of the corpus): this is a source-location/module-identity probe for `check`.
standard_tuple_global_module_test() {
  root="$T/e2e_standard_tuple_global_modules"
  rm -rf "$root"
  mkdir -p "$root/forward/src" "$root/reverse/src"
  for p in "$root/forward" "$root/reverse"; do
    cat > "$p/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "standard-tuple-global-modules")],
)
EOF
    cat > "$p/src/main.al" <<'EOF'
_start := fn() { exit(42) }
EOF
  done
  cat > "$root/forward/src/a_byte.al" <<'EOF'
pub mut G : ([u8; 4], u64) = ([1, 2, 3, 4], 9)
EOF
  cat > "$root/forward/src/z_word.al" <<'EOF'
pub mut G : (u64, u64) = (7, 8)
EOF
  cat > "$root/reverse/src/a_word.al" <<'EOF'
pub mut G : (u64, u64) = (7, 8)
EOF
  cat > "$root/reverse/src/z_byte.al" <<'EOF'
pub mut G : ([u8; 4], u64) = ([1, 2, 3, 4], 9)
EOF
  multiline="$root/multiline.al"
  cat > "$multiline" <<'EOF'
## The same boundary with whitespace inside and around the tuple and array type.
mut G : (
	[u8;
	4],
	u64
) = ([1, 2, 3, 4], 9)

main := fn() -> u64 {
  G.0[1]
}
EOF
  err="$T/standard_tuple_global_multiline.check.err"
  "$CC" check "$multiline" >/dev/null 2>"$err"
  rc=$?
  if [ "$rc" = 1 ] && grep -qF "a standard-layout byte tuple global is not supported yet" "$err"; then
    echo "ok   standard_tuple_global/multiline: check rejected"
  else
    echo "FAIL standard_tuple_global/multiline: check rc=$rc diagnostic=$(cat "$err" 2>/dev/null)"
    fail=1
  fi
  rm -f "$root/multiline.out"
  "$CC" -o "$root/multiline.out" "$multiline" >/dev/null 2>"$T/standard_tuple_global_multiline.x86.err"
  rc=$?
  if [ "$rc" != 0 ] && [ ! -e "$root/multiline.out" ] && grep -qF "a standard-layout byte tuple global is not supported yet" "$T/standard_tuple_global_multiline.x86.err"; then
    echo "ok   standard_tuple_global/multiline: x86 build rejected before artifact"
  else
    echo "FAIL standard_tuple_global/multiline: x86 rc=$rc artifact=$(test -e "$root/multiline.out" && echo yes || echo no) diagnostic=$(cat "$T/standard_tuple_global_multiline.x86.err" 2>/dev/null)"
    fail=1
  fi
  for backend in wat aarch64 riscv64; do
    out="$root/multiline.$backend.out"
    err="$T/standard_tuple_global_multiline.$backend.err"
    "$CC" "$backend" "$multiline" >"$out" 2>"$err"
    rc=$?
    if [ "$rc" != 0 ] && [ ! -s "$out" ] && grep -qF "a standard-layout byte tuple global is not supported yet" "$err"; then
      echo "ok   standard_tuple_global/multiline: $backend rejected without emission"
    else
      echo "FAIL standard_tuple_global/multiline: $backend rc=$rc stdout=$(wc -c < "$out") diagnostic=$(cat "$err" 2>/dev/null)"
      fail=1
    fi
  done
  offset0="$root/offset0.al"
  cat > "$offset0" <<'EOF'
G : ([u8; 4], u64) = ([1, 2, 3, 4], 9)
main := fn() -> u64 { G.0[1] }
EOF
  err="$T/standard_tuple_global_offset0.check.err"
  "$CC" check "$offset0" >/dev/null 2>"$err"
  rc=$?
  if [ "$rc" = 1 ] && grep -qF "a standard-layout byte tuple global is not supported yet" "$err" && grep -qF "at line 1 in offset0" "$err"; then
    echo "ok   standard_tuple_global/offset0: check kept diagnostic and location"
  else
    echo "FAIL standard_tuple_global/offset0: check rc=$rc diagnostic=$(cat "$err" 2>/dev/null)"
    fail=1
  fi
  rm -f "$root/offset0.out"
  "$CC" -o "$root/offset0.out" "$offset0" >/dev/null 2>"$T/standard_tuple_global_offset0.x86.err"
  rc=$?
  if [ "$rc" != 0 ] && [ ! -e "$root/offset0.out" ] && grep -qF "a standard-layout byte tuple global is not supported yet" "$T/standard_tuple_global_offset0.x86.err"; then
    echo "ok   standard_tuple_global/offset0: x86 kept diagnostic"
  else
    echo "FAIL standard_tuple_global/offset0: x86 rc=$rc artifact=$(test -e "$root/offset0.out" && echo yes || echo no) diagnostic=$(cat "$T/standard_tuple_global_offset0.x86.err" 2>/dev/null)"
    fail=1
  fi
  for spec in "forward|a_byte" "reverse|z_byte"; do
    IFS='|' read -r name expected <<< "$spec"
    err="$T/standard_tuple_global_$name.err"
    ( cd "$root/$name" && "$CC" check package.al ) >/dev/null 2>"$err"
    rc=$?
    if [ "$rc" = 1 ] && grep -qF "a standard-layout byte tuple global is not supported yet" "$err" && grep -qF "in $expected" "$err"; then
      echo "ok   standard_tuple_global_module/$name: rejected current byte global in $expected"
    else
      echo "FAIL standard_tuple_global_module/$name: rc=$rc diagnostic=$(cat "$err" 2>/dev/null)"
      fail=1
    fi
  done
}

## Issue #697 / Control Flow §5.1 — a PATH-QUALIFIED annotation (`q : ptr(zkinds::Kind)`) names the
## same enum as the bare spelling, so a `match deref(q)` missing a variant is refused, whichever way the
## two modules sort. The parent resolved every qualified annotation to nothing: all four checked rc 0.
## The needle names the `match` line; no fixture header quotes it.
issue697_qualified_test() {
  src="$E2E_TEST/issue697_qualified_annotation"
  d="$T/issue697_qualified_annotation"
  [ -d "$src" ] || { echo "FAIL issue697_qualified: fixture tree missing"; fail=1; return; }
  cp -r "$src" "$d" || { echo "FAIL issue697_qualified: could not snapshot fixture"; fail=1; return; }
  for spec in "late_nonexh:6" "early_nonexh:5"; do
    name="${spec%%:*}"; line="${spec##*:}"
    msg="$( cd "$d/$name" && "$CC" check package.al 2>&1 >/dev/null )"; rc=$?
    case "$rc:$msg" in
      1:*"type mismatch at line $line in main"*) echo "ok   issue697_qualified/$name: refused at line $line" ;;
      *) echo "FAIL issue697_qualified/$name: rc=$rc want 1 at line $line, got: $msg"; fail=1 ;;
    esac
  done
  for name in late_exh early_exh; do
    ( cd "$d/$name" && "$CC" check package.al ) >/dev/null 2>&1; rc=$?
    if [ "$rc" = 0 ]; then echo "ok   issue697_qualified/$name: check accepted"; else echo "FAIL issue697_qualified/$name: check rc=$rc"; fail=1; fi
    _e2e_exec_in "$d/$name" "$CC" run package.al >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "issue697_qualified/$name(run)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   issue697_qualified/$name: run 42"; else echo "FAIL issue697_qualified/$name: run=$got want=42"; fail=1; fi
  done
}

## #1725 review (#1723) / Modules §3, §4.1 — `get := m::get` binds a callee declared in `m`, so the `ptr(E)`
## its declaration spells is `m`'s `E`. The shared IR resolves a type name from the module being built, so
## with a root type of the same name it laid the root's out: `match deref(get(q))` answered 1 and
## `v := deref(get(p)); v.a * 2` answered 2, where 42 is due (measured on 307ea2f2). The builder now refuses
## such a read under its own cause unless the name denotes one declaration from both modules. #1743
## landed the missing half: a callee reached through an import alias now has its signature types
## resolved in the module that declared it (`spelling_module_at`), so the name IS proven to denote one
## declaration from both modules and both reads build: `main::rd` in the enum package and
## `main::viadecl` in the struct package, each Built, and the enum package answers 42
## (`root_package_test` rows). `ir1723_alias_deref_same` keeps both reads built as the no-collision
## control, and `ir1723_qualified_deref_struct` is the qualified-call control.
ir1723_alias_deref_test() {
  local pk; pk="$(_fixture_tree package)"
  local en="$pk/ir1723_alias_deref_enum" st="$pk/ir1723_alias_deref_struct" sm="$pk/ir1723_alias_deref_same"
  local rep="$T/ir1723_alias_deref.ir" err="$T/ir1723_alias_deref.err" ok=1
  for p in "$en" "$st" "$sm"; do [ -f "$p/package.al" ] || { echo "MISS ir1723_alias_deref: no $p/package.al"; fail=1; return; }; done
  "$CC" ir --modules "$en/src/m.al" "$en/src/main.al" > "$rep" 2>/dev/null || ok=0
  "$CC" ir --modules "$st/src/m.al" "$st/src/main.al" >> "$rep" 2>/dev/null || ok=0
  "$CC" ir --modules "$sm/src/m.al" "$sm/src/main.al" >> "$rep" 2>/dev/null || ok=0
  [ "$(grep -c '^fn main::rd Built$' "$rep")" = 2 ] || ok=0
  [ "$(grep -c '^fn main::viadecl Built$' "$rep")" = 2 ] || ok=0
  grep -qE "^fn main::(rd|viadecl) NotYet" "$rep" && ok=0
  if [ "$ok" = 1 ]; then echo "ok   ir1723_alias_deref/ir: a colliding pointee name resolves in the callee's module, both reads Built; no collision stays built"
  else echo "FAIL ir1723_alias_deref/ir:"; grep -E '^fn main::(rd|viadecl) ' "$rep" | sed 's/^/     /'; fail=1; fi
  rm -rf "$en/target"
  ( cd "$en" && "$CC" build package.al ) >/dev/null 2>"$err"; local rc=$?
  if [ "$rc" = 0 ]; then
    _e2e_exec "$en/target/debug/ir1723-alias-deref-enum" >/dev/null 2>&1; local got=$?
    if _e2e_runtime_failure "ir1723_alias_deref/enum" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   ir1723_alias_deref/enum: built, artifact 42"; else echo "FAIL ir1723_alias_deref/enum: artifact=$got want=42"; fail=1; fi
  elif grep -qF 'match deref(get(q)) { A => { return 1 }' "$err" && grep -qF "cannot see the scrutinee's enum type" "$err"; then
    echo "ok   ir1723_alias_deref/enum: refused at the match line"
  else echo "FAIL ir1723_alias_deref/enum: build rc=$rc, neither 42 nor the located refusal: $(head -c 300 "$err")"; fail=1; fi
  rm -rf "$en/target"
}

## IR-38 (#1786 cause 4) / docs/ir.md §3.8 item 8 — `deref(q)` read whole where `q`'s declaration spells
## no type: the builder lays the pointee out from the type sema recorded for the `deref` node. Each
## shape of the fixtures is Built: an inferred local, a match payload binding (`Option(ptr(S))` and a
## program's generic `Ref(S)`), a struct field by value and through a pointer, and an enum pointee of
## each. Cross-module, the record is used only once `type_span_resolves_alike` proves the spelling names
## one type in both modules: `ir38_deref_foreign_same` builds `main::rd`; in `ir38_deref_foreign_amb`
## the name is ambiguous and `main::rd` is refused `EDerefForeign`, never laid out from a guess.
ir38_deref_test() {
  local rep="$T/ir38_deref.ir" ok=1 f fn
  for f in "ir38_deref_inferred_local via_call via_addr" "ir38_deref_field_ptr by_value by_ptr" \
           "ir38_deref_payload_ptr opt_sum ref_sum" "ir38_deref_recorded_enum by_local by_payload by_field"; do
    set -- $f
    local base="$1"; shift
    "$CC" ir "$E2E_TEST/$base.al" > "$rep" 2>/dev/null || { echo "FAIL ir38_deref/$base: ir rc=$?"; fail=1; ok=0; continue; }
    grep -q 'verify_failed=0$' "$rep" || { echo "FAIL ir38_deref/$base: verify_failed"; fail=1; ok=0; }
    for fn in "$@"; do
      grep -q "^fn $base::$fn Built\$" "$rep" \
        || { echo "FAIL ir38_deref/$base::$fn: $(grep "^fn $base::$fn " "$rep")"; fail=1; ok=0; }
    done
  done
  local pk; pk="$(_fixture_tree package)"
  local sm="$pk/ir38_deref_foreign_same" am="$pk/ir38_deref_foreign_amb"
  "$CC" ir --modules "$sm/src/m.al" "$sm/src/main.al" > "$rep" 2>/dev/null
  grep -q '^fn main::rd Built$' "$rep" \
    || { echo "FAIL ir38_deref/foreign_same: $(grep '^fn main::rd ' "$rep")"; fail=1; ok=0; }
  "$CC" ir --modules "$am/src/a.al" "$am/src/b.al" "$am/src/m.al" "$am/src/main.al" > "$rep" 2>/dev/null
  grep -qE '^fn main::rd NotYet\(expr Deref: pointee type written in another module and not proven to be the same type in this module, .*main\.al:2:14\)$' "$rep" \
    || { echo "FAIL ir38_deref/foreign_amb: $(grep '^fn main::rd ' "$rep")"; fail=1; ok=0; }
  if [ "$ok" = 1 ]; then echo "ok   ir38_deref: a recorded pointee builds for each shape; a cross-module one only when proven the same type"; fi
}

## Modules §1/§4 + Types §4.1 — same-named nominal enums must never let declaration order choose a
## variant layout. The fixture lives outside test/package because it is also part of the corpus; copy it
## into this row's private scratch before every build. Both unequal-count orders must preserve the
## callee module's enum identity and return 42, while equal-count and different-name controls still run 42.
ambig_enum_collision_test() {
  src="$E2E_TEST/ambig_enum_name_collision"
  d="$T/ambig_enum_name_collision"
  [ -d "$src" ] || { echo "FAIL ambig_enum_collision: fixture tree missing"; fail=1; return; }
  cp -r "$src" "$d" || { echo "FAIL ambig_enum_collision: could not snapshot fixture"; fail=1; return; }
  # #1731's review, B1: the twins' selectors ask `ir::sig_pins_legacy` about the CALLEE `wide::fail`,
  # whose `Result(u64, Error)` names `wide`'s own `Error`; resolved from the caller `main`, where two
  # modules declare one, the resolver refused this valid program at compile time. Each twin must emit it.
  local b rc
  for name in failing reverse; do
    for b in aarch64 riscv64 wat; do
      "$CC" "$b" "$d/$name/package.al" > "$d/$name.$b.out" 2> "$d/$name.$b.err"; rc=$?
      if [ "$rc" = 0 ] && [ -s "$d/$name.$b.out" ]; then
        echo "ok   ambig_enum_collision/$name($b): emitted"
      else
        echo "FAIL ambig_enum_collision/$name($b): emit rc=$rc, due an emitted program"; head -2 "$d/$name.$b.err" | cut -c1-200 | sed 's/^/     /'; fail=1
      fi
    done
  done
  for name in failing reverse; do
    case "$name" in
      failing) output="ambig-enum-name-collision" ;;
      reverse) output="ambig-enum-name-collision-reverse" ;;
    esac
    p="$d/$name"
    ( cd "$p" && "$CC" check package.al ) >/dev/null 2>&1; rc=$?
    if [ "$rc" = 0 ]; then echo "ok   ambig_enum_collision/$name: check accepted"; else echo "FAIL ambig_enum_collision/$name: check rc=$rc"; fail=1; fi
    _e2e_exec_in "$p" "$CC" run package.al >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "ambig_enum_collision/$name(run)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   ambig_enum_collision/$name: run 42"; else echo "FAIL ambig_enum_collision/$name: run=$got want=42"; fail=1; fi
    rm -rf "$p/target"
    ( cd "$p" && "$CC" build package.al ) >/dev/null 2>&1; rc=$?
    if [ "$rc" != 0 ]; then echo "FAIL ambig_enum_collision/$name: build rc=$rc"; fail=1; continue; fi
    _e2e_exec "$p/target/debug/$output" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "ambig_enum_collision/$name(artifact)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   ambig_enum_collision/$name: artifact 42"; else echo "FAIL ambig_enum_collision/$name: artifact=$got want=42"; fail=1; fi
  done
  for name in equal different; do
    case "$name" in
      equal) output="ambig-enum-equal-control" ;;
      different) output="ambig-enum-different-control" ;;
    esac
    p="$d/$name"
    ( cd "$p" && "$CC" check package.al ) >/dev/null 2>&1; rc=$?
    if [ "$rc" = 0 ]; then echo "ok   ambig_enum_collision/$name: check accepted"; else echo "FAIL ambig_enum_collision/$name: check rc=$rc"; fail=1; fi
    _e2e_exec_in "$p" "$CC" run package.al >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "ambig_enum_collision/$name(run)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   ambig_enum_collision/$name: run 42"; else echo "FAIL ambig_enum_collision/$name: run=$got want=42"; fail=1; fi
    rm -rf "$p/target"
    ( cd "$p" && "$CC" build package.al ) >/dev/null 2>&1; rc=$?
    if [ "$rc" != 0 ]; then echo "FAIL ambig_enum_collision/$name: build rc=$rc"; fail=1; continue; fi
  _e2e_exec "$p/target/debug/$output" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "ambig_enum_collision/$name(artifact)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   ambig_enum_collision/$name: artifact 42"; else echo "FAIL ambig_enum_collision/$name: artifact=$got want=42"; fail=1; fi
  done
}

## Modules §2/§3 + Types §4.1 — a qualified type path must keep its module head even when the parser
## hands the type consumer only the tail Expr::Var span. `codec::Error` must stay nominal when a second
## `pub Error` exists, regardless of source order; the single-module package is the control. These
## fixtures live outside test/package so the full corpus also visits every package/source file.
ambig_pub_test() {
  src="$E2E_TEST/ambig_pub"
  d="$T/ambig_pub"
  [ -d "$src" ] || { echo "FAIL ambig_pub: fixture tree missing"; fail=1; return; }
  cp -r "$src" "$d" || { echo "FAIL ambig_pub: could not snapshot fixture"; fail=1; return; }
  for name in single forward reverse; do
    case "$name" in
      single) output="ambig-pub-single" ;;
      forward) output="ambig-pub-forward" ;;
      reverse) output="ambig-pub-reverse" ;;
    esac
    p="$d/$name"
    ( cd "$p" && "$CC" check package.al ) >/dev/null 2>&1; rc=$?
    if [ "$rc" = 0 ]; then echo "ok   ambig_pub/$name: check accepted"; else echo "FAIL ambig_pub/$name: check rc=$rc"; fail=1; fi
    _e2e_exec_in "$p" "$CC" run package.al >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "ambig_pub/$name(run)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   ambig_pub/$name: run 42"; else echo "FAIL ambig_pub/$name: run=$got want=42"; fail=1; fi
    rm -rf "$p/target"
    ( cd "$p" && "$CC" build package.al ) >/dev/null 2>&1; rc=$?
    if [ "$rc" != 0 ]; then echo "FAIL ambig_pub/$name: build rc=$rc"; fail=1; continue; fi
    _e2e_exec "$p/target/debug/$output" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "ambig_pub/$name(artifact)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   ambig_pub/$name: artifact 42"; else echo "FAIL ambig_pub/$name: artifact=$got want=42"; fail=1; fi
  done
}

# Manifest §140 — a package-aware command with no path argument AND no ./package.al is an input
# error reported located, never a doomed link (before, `check`/`test` returned a SILENT 0).
no_input_diag_test() {
  ## This directory must not live below the checkout: TOOL-14 deliberately discovers an ancestor
  ## package.al, so `$T/e2e_no_input` would be a package invocation rather than a no-input case.
  d=$(mktemp -d /tmp/alatyr-e2e-no-input.XXXXXX) || { echo "FAIL no_input_diag: mktemp"; fail=1; return; }
  ## The isolation holds only while no ANCESTOR of $d carries a package.al — and the ancestor of
  ## `/tmp/alatyr-e2e-no-input.XXXXXX` is `/tmp`. A stray `/tmp/package.al` (written by any ad-hoc
  ## command; no script here writes one) turns all four verbs into a real package invocation, and the
  ## gate then reports four FAILs whose cause is a file that is in no commit and nowhere in the diff
  ## (#1015 — it cost a full gate cycle to find). Named loudly rather than skipped: a silent skip
  ## would be the same failure wearing a quieter voice.
  polluter=""
  a="$d"
  while [ -n "$a" ] && [ "$a" != "/" ]; do
    if [ -f "$a/package.al" ]; then polluter="$a/package.al"; fi
    a=$(dirname "$a")
  done
  if [ -n "$polluter" ]; then
    echo "FAIL no_input_diag: BAD ENVIRONMENT — an ancestor package.al exists at $polluter"
    echo "       the no-input case cannot be observed while it does; remove that file and re-run."
    echo "       (this is not a compiler result; nothing in the tree produced it)"
    rm -rf "$d"; fail=1; return
  fi
  for c in run build check test; do
    if [ "$c" = run ] || [ "$c" = test ]; then
      out_file="$T/no_input_$c.err"
      _e2e_exec_in "$d" "$CC" "$c" >/dev/null 2>"$out_file"; got=$?
      out="$(<"$out_file")"
      if _e2e_runtime_failure "no_input_diag($c)" "$got"; then rm -rf "$d"; return; fi
    else
      out=$( cd "$d" && "$CC" "$c" 2>&1 >/dev/null ); got=$?
    fi
    if [ "$got" = 40 ] && case "$out" in "alatyr: $c: config: no discoverable package.al and no file list (searched upward from "*) true ;; *) false ;; esac; then
      echo "ok   no_input_diag($c): rc 40 + located diagnostic"
    else
      echo "FAIL no_input_diag($c): rc=$got out=$out"; fail=1
    fi
  done
  rm -rf "$d"
}

## TOOL-16 / Tooling §2.6 — vendoring is post-v1: an unknown manifest field and the removed CLI flag
## are Config diagnostics. The control source path must remain an ordinary bare-file input, and a
## missing option argument must not be mistaken for that input.
tool16_no_vendor_test() {
  bad="$E2E_TEST/package/tool16_no_vendor"
  good="$bad/control"
  ( cd "$bad" && "$CC" build package.al >/dev/null 2>"$T/tool16-manifest.err" ); rc=$?
  if [ "$rc" = 1 ] && grep -Fq "config: Package field vendor_dir is not supported in v1" "$T/tool16-manifest.err"; then
    echo "ok   tool16_no_vendor/manifest: Config rejection"
  else
    echo "FAIL tool16_no_vendor/manifest: rc=$rc"; fail=1
  fi
  ( cd "$good" && "$CC" build --vendor-dir /tmp/vendor package.al >/dev/null 2>"$T/tool16-cli.err" ); rc=$?
  if [ "$rc" = 40 ] && grep -Fq "alatyr: config: --vendor-dir is not supported in v1" "$T/tool16-cli.err"; then
    echo "ok   tool16_no_vendor/cli: Config rejection"
  else
    echo "FAIL tool16_no_vendor/cli: rc=$rc"; fail=1
  fi
  ( cd "$good" && "$CC" build --vendor-dir >/dev/null 2>"$T/tool16-missing.err" ); rc=$?
  if [ "$rc" = 40 ] && grep -Fq "alatyr: config: an option is missing its argument" "$T/tool16-missing.err"; then
    echo "ok   tool16_no_vendor/missing: Config rejection"
  else
    echo "FAIL tool16_no_vendor/missing: rc=$rc"; fail=1
  fi
  "$CC" build "$good/src/main.al" >/dev/null 2>&1; rc=$?
  if [ "$rc" = 0 ]; then
    echo "ok   tool16_no_vendor/source-path: ordinary source path accepted"
  else
    echo "FAIL tool16_no_vendor/source-path: rc=$rc"; fail=1
  fi
  rm -rf "$good/target" "$bad/target"
}

## TOOL-11 / Tooling §2.2 + Manifest §3.2 — explicit Target.output is a file name, never a path;
## omitted output remains valid through the normal defaulting path.
tool11_output_validation_test() {
  d="$E2E_TEST/package/tool11_output_validation"
  for name in package.al slash/package.al backslash/package.al; do
    p="$d/$name"
    tag=${name%/*}; tag=${tag##*/}; [ "$tag" = "package.al" ] && tag=empty
    ( cd "$(dirname "$p")" && "$CC" build "$(basename "$p")" >/dev/null 2>"$T/tool11-$tag.err" ); rc=$?
    if [ "$rc" = 1 ] && grep -Fq "config: Target.output must be a non-empty file name without path separators" "$T/tool11-$tag.err"; then
      echo "ok   tool11_output_validation/$name: located Config rejection"
    else
      echo "FAIL tool11_output_validation/$name: rc=$rc"; fail=1
    fi
  done
  ( cd "$d/control" && "$CC" build package.al >/dev/null 2>"$T/tool11-control.err" ); rc=$?
  if [ "$rc" = 0 ] && [ -x "$d/control/target/debug/a.out" ]; then
    _e2e_exec "$d/control/target/debug/a.out" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "tool11_output_validation/omitted" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   tool11_output_validation/omitted: default output accepted"; else echo "FAIL tool11_output_validation/omitted: artifact=$got"; fail=1; fi
  else
    echo "FAIL tool11_output_validation/omitted: rc=$rc"; fail=1
  fi
  rm -rf "$d/target" "$d/slash/target" "$d/backslash/target"
  rm -rf "$d/control/target"
}

## TOOL-13 / Tooling §2.6 + Manifest §3.8 — explicit package source/target directories are lexical,
## package-local paths. The negative controls check the exact located Config message; the two positive
## controls keep the explicit src/target layout and the omitted-source spec default `src` layout.
tool13_path_validation_test() {
  d="$E2E_TEST/package/tool13_path_validation"
  cases=(
    "source_absolute|config: Package.source_dir must be relative and remain inside package root|2"
    "source_escape|config: Package.source_dir must be relative and remain inside package root|2"
    "target_absolute|config: Package.target_dir must be relative and remain inside package root|3"
    "target_escape|config: Package.target_dir must be relative and remain inside package root|3"
    "source_root|config: Package.source_dir must not contain the manifest file or package root|2"
    "source_target|config: Package.source_dir must not contain target_dir|2"
    "source_target_alias|config: Package.source_dir must not contain target_dir|2"
    "default_source_target|config: Package.target_dir must not be inside source_dir|3"
  )
  for spec in "${cases[@]}"; do
    IFS='|' read -r name needle line <<< "$spec"
    err="$T/tool13-$name.err"
    ( cd "$d/$name" && "$CC" build package.al >/dev/null 2>"$err" ); rc=$?
    expected="$needle at line $line in package.al"
    if [ "$rc" = 1 ] && grep -Fq "$expected" "$err"; then
      echo "ok   tool13_path_validation/$name: located Config rejection"
    else
      echo "FAIL tool13_path_validation/$name: rc=$rc diagnostic=$(cat "$err" 2>/dev/null)"; fail=1
    fi
  done
  p="$d/control"
  ( cd "$p" && "$CC" build package.al >/dev/null 2>"$T/tool13-control.err" ); rc=$?
  if [ "$rc" = 0 ] && [ -x "$p/target/debug/tool13-control" ]; then
    _e2e_exec "$p/target/debug/tool13-control" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "tool13_path_validation/control" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   tool13_path_validation/control: explicit src/target accepted"; else echo "FAIL tool13_path_validation/control: artifact=$got"; fail=1; fi
  else
    echo "FAIL tool13_path_validation/control: rc=$rc"; fail=1
  fi
  p="$d/default_src"
  ( cd "$p" && "$CC" build package.al >/dev/null 2>"$T/tool13-default.err" ); rc=$?
  if [ "$rc" = 0 ] && [ -x "$p/target/debug/a.out" ]; then
    _e2e_exec "$p/target/debug/a.out" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "tool13_path_validation/default" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   tool13_path_validation/default: omitted source_dir uses src layout"; else echo "FAIL tool13_path_validation/default: artifact=$got"; fail=1; fi
    if nm "$p/target/debug/a.out" 2>/dev/null | grep -qE ' T tool13_outside_default_probe$'; then
      echo "FAIL tool13_path_validation/default: root-level outside module was discovered"; fail=1
    else
      echo "ok   tool13_path_validation/default: root-level module excluded from src layout"
    fi
  else
    echo "FAIL tool13_path_validation/default: rc=$rc"; fail=1
  fi
  rm -rf "$d"/*/target
}

## TOOL-13 / Tooling §2.6 — when a manifest declares multiple targets, the selected target name is part
## of the artifact root. Debug/release/test artifacts share that stable root, and --target selects the
## requested record instead of silently building the first one.
multi_target_layout_test() {
  p="$(_fixture_tree package)/multi_target_layout"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL multi_target_layout: debug build"; fail=1; return; }
  out="$p/target/host/debug/multi-host"
  if [ -x "$out" ] && [ ! -e "$p/target/debug/multi-host" ]; then
    _e2e_exec "$out" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "multi_target_layout(debug)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   multi_target_layout: debug artifact host/debug 42"; else echo "FAIL multi_target_layout: debug artifact exit=$got want=42"; fail=1; fi
  else
    echo "FAIL multi_target_layout: debug artifact path"; fail=1
  fi
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build --release package.al ) >/dev/null 2>&1 || { echo "FAIL multi_target_layout: release build"; fail=1; return; }
  out="$p/target/host/release/multi-host"
  if [ -x "$out" ]; then
    _e2e_exec "$out" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "multi_target_layout(release)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   multi_target_layout: release artifact host/release 42"; else echo "FAIL multi_target_layout: release artifact exit=$got want=42"; fail=1; fi
  else
    echo "FAIL multi_target_layout: release artifact path"; fail=1
  fi
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build --target all package.al ) >"$T/multi_target_layout.all.out" 2>"$T/multi_target_layout.all.err"
  rc=$?
  host="$p/target/host/debug/multi-host"
  alternate="$p/target/alternate/debug/multi-alternate"
  host_rc=127
  alternate_rc=127
  if [ -x "$host" ]; then _e2e_exec "$host" >/dev/null 2>&1; host_rc=$?; fi
  if [ -x "$alternate" ]; then _e2e_exec "$alternate" >/dev/null 2>&1; alternate_rc=$?; fi
  if _e2e_runtime_failure "multi_target_layout(all host)" "$host_rc"; then return; fi
  if _e2e_runtime_failure "multi_target_layout(all alternate)" "$alternate_rc"; then return; fi
  summary="$T/multi_target_layout.all.summary"
  printf '%s\n%s\n' \
    'built: profile=debug target=x86_64-linux-gnu-elf artifact=target/host/debug/multi-host' \
    'built: profile=debug target=x86_64-linux-gnu-elf artifact=target/alternate/debug/multi-alternate' >"$summary"
  if [ "$rc" = 0 ] && [ "$host_rc" = 42 ] && [ "$alternate_rc" = 42 ] \
    && [ -s "$host.s" ] && [ -s "$host.o" ] \
    && [ -s "$alternate.s" ] && [ -s "$alternate.o" ] \
    && [ ! -e "$p/target/debug/multi-host" ] && [ ! -e "$p/target/debug/multi-alternate" ] \
    && cmp -s "$T/multi_target_layout.all.err" "$summary"; then
    echo "ok   multi_target_layout: --target all builds host and alternate without intermediate collisions"
  else
    echo "FAIL multi_target_layout: --target all rc=$rc host=$host_rc alternate=$alternate_rc or target-qualified artifacts/summary missing"; fail=1
  fi
  rm -rf "$p/target"
  bad="$T/multi_target_layout_bad_output"
  cp -r "$p" "$bad"
  sed -i 's/output = "multi-alternate"/output = "bad\/name"/' "$bad/package.al"
  ( cd "$bad" && "$CC" build --target all package.al ) >"$T/multi_target_layout.bad_output.out" 2>"$T/multi_target_layout.bad_output.err"
  rc=$?
  if [ "$rc" != 0 ] && grep -qF 'config: Target.output must be a non-empty file name without path separators' "$T/multi_target_layout.bad_output.err" \
    && [ ! -e "$bad/target" ]; then
    echo "ok   multi_target_layout: --target all validates every target before dispatch"
  else
    echo "FAIL multi_target_layout: invalid later target rc=$rc partial=$(test -e "$bad/target" && find "$bad/target" -type f | head -1 || echo no)"; fail=1
  fi
  rm -rf "$bad"
  ( cd "$p" && "$CC" -o "$p/custom/multi" --target all package.al ) >"$T/multi_target_layout.o_all.out" 2>"$T/multi_target_layout.o_all.err"
  rc=$?
  if [ "$rc" != 0 ] && grep -qF 'config:' "$T/multi_target_layout.o_all.err" \
    && [ ! -e "$p/custom/multi" ] && [ ! -e "$p/target" ]; then
    echo "ok   multi_target_layout: -o with --target all rejects before artifact creation"
  else
    echo "FAIL multi_target_layout: -o with --target all rc=$rc artifact=$(test -e "$p/custom/multi" && echo yes || echo no) target=$(test -e "$p/target" && echo yes || echo no)"; fail=1
  fi
  rm -rf "$p/target" "$p/custom"
  _e2e_exec_capture_in "$T/multi_target_layout.test.out" "$p" "$CC" test package.al \
    2>"$T/multi_target_layout.test.err"
  rc=$?
  if _e2e_runtime_failure "multi_target_layout(test)" "$rc"; then rm -rf "$p/target"; return; fi
  if [ "$rc" = 0 ] && grep -qF 'alatyr test: 0 tests' "$T/multi_target_layout.test.out" \
    && [ -x "$p/target/host/debug/multi-host.test" ] \
    && [ ! -e "$p/target/debug/multi-host.test" ]; then
    echo "ok   multi_target_layout: test artifact host/debug";
  else
    echo "FAIL multi_target_layout: test rc=$rc or artifact path"; fail=1
  fi
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build --target alternate package.al ) >"$T/multi_target_layout.alternate.out" 2>"$T/multi_target_layout.alternate.err"
  rc=$?
  out="$p/target/alternate/debug/multi-alternate"
  if [ "$rc" = 0 ] && [ -x "$out" ]; then
    _e2e_exec "$out" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "multi_target_layout(alternate)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   multi_target_layout: --target alternate selects alternate/debug"; else echo "FAIL multi_target_layout: alternate exit=$got want=42"; fail=1; fi
  else
    echo "FAIL multi_target_layout: --target alternate rc=$rc or artifact path"; fail=1
  fi
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build --target missing package.al ) >"$T/multi_target_layout.target.out" 2>"$T/multi_target_layout.target.err"
  rc=$?
  if [ "$rc" = 1 ] && grep -qF 'config: --target names no Target in the manifest at line 5 in package.al' "$T/multi_target_layout.target.err" \
    && [ ! -e "$p/target" ]; then
    echo "ok   multi_target_layout: unknown --target is located Config reject"
  else
    echo "FAIL multi_target_layout: --target rc=$rc diagnostic=$(cat "$T/multi_target_layout.target.err" 2>/dev/null)"; fail=1
  fi
  rm -rf "$p/target"
}

## TOOL-17 / Tooling §4 — a source target is a valid input to `check`: configuration, parsing and
## semantics are validated without an artifact-producing kind. The same manifest remains a located
## unsupported-kind reject for `build`; keep the two package fixtures separate so a target left by one
## command cannot make the other assertion vacuous.
tool17_source_check_test() {
  root="$(_fixture_tree package)/tool17_source_check"
  p="$root/positive"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" check package.al ) >/dev/null 2>"$T/tool17_source_check.positive.err"
  rc=$?
  if [ "$rc" = 0 ] && [ ! -e "$p/target" ] && [ ! -s "$T/tool17_source_check.positive.err" ]; then
    echo "ok   tool17_source_check: Kind.source check accepted without target/"
  else
    echo "FAIL tool17_source_check: check rc=$rc target=$(test -e "$p/target" && echo yes || echo no)"
    fail=1
  fi
  p="$root/negative"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>"$T/tool17_source_check.negative.err"
  rc=$?
  if [ "$rc" = 42 ] && [ ! -e "$p/target" ] \
    && grep -qF 'config: Target.kind = Kind.source is not implemented yet at line 10 in package.al' "$T/tool17_source_check.negative.err"; then
    echo "ok   tool17_source_check: build keeps located Kind.source reject"
  else
    echo "FAIL tool17_source_check: build rc=$rc target=$(test -e "$p/target" && echo yes || echo no) diagnostic=$(cat "$T/tool17_source_check.negative.err" 2>/dev/null)"
    fail=1
  fi
  rm -rf "$root/positive/target" "$root/negative/target"
}

## TOOL-17 / Tooling §2.7 — `target.kind` is the selected artifact kind, not a hard-coded executable
## answer. The executable branch runs; object/static_lib branches are checked in their emitted GAS
## before assembly/archive; source is check-only; shared_lib is built as the released x86_64/Linux/ELF
## dynamic object. Each package is row-private through `_fixture_tree`, so artifact existence cannot
## leak between the assertions.
tool17_target_kind_test() {
  root="$(_fixture_tree package)/tool17_target_kind"
  p="$root/red"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>"$T/tool17_target_kind.red.err"
  rc=$?
  bin="$p/target/debug/tool17-kind-red"
  if [ "$rc" = 0 ] && [ -x "$bin" ]; then
    _e2e_exec "$bin" >/dev/null 2>&1; got=$?
    if _e2e_runtime_failure "tool17_target_kind" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   tool17_target_kind: executable ==/!= folds and runs 42"; else echo "FAIL tool17_target_kind: executable exit=$got want 42"; fail=1; fi
  else
    echo "FAIL tool17_target_kind: executable build rc=$rc diagnostic=$(cat "$T/tool17_target_kind.red.err" 2>/dev/null)"; fail=1
  fi

  p="$root/object"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>"$T/tool17_target_kind.object.err"
  rc=$?
  obj="$p/target/debug/tool17-kind-object.o"
  objs="$obj.s"
  if [ "$rc" = 0 ] && [ -f "$obj" ] && nm "$obj" 2>/dev/null | grep -qE ' T api__probe$' \
    && grep -qF 'movq $20' "$objs" && grep -qF 'movq $22' "$objs" \
    && ! grep -qF 'movq $200' "$objs" && ! grep -qF 'movq $220' "$objs"; then
    echo "ok   tool17_target_kind: object ==/!= selected object branch"
  else
    echo "FAIL tool17_target_kind: object rc=$rc artifact=$obj diagnostic=$(cat "$T/tool17_target_kind.object.err" 2>/dev/null)"; fail=1
  fi

  p="$root/static_lib"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>"$T/tool17_target_kind.static.err"
  rc=$?
  lib="$p/target/debug/libtool17-kind.a"
  libs="$p/target/debug/libtool17-kind.a.o.s"
  if [ "$rc" = 0 ] && [ -f "$lib" ] && ar t "$lib" 2>/dev/null | grep -qF 'libtool17-kind.a.o' \
    && grep -qF 'movq $20' "$libs" && grep -qF 'movq $22' "$libs" \
    && ! grep -qF 'movq $200' "$libs" && ! grep -qF 'movq $220' "$libs"; then
    echo "ok   tool17_target_kind: static_lib ==/!= selected archive branch"
  else
    echo "FAIL tool17_target_kind: static_lib rc=$rc artifact=$lib diagnostic=$(cat "$T/tool17_target_kind.static.err" 2>/dev/null)"; fail=1
  fi

  p="$root/source"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" check package.al ) >/dev/null 2>"$T/tool17_target_kind.source.check.err"
  rc=$?
  if [ "$rc" = 0 ] && [ ! -e "$p/target" ] && [ ! -s "$T/tool17_target_kind.source.check.err" ]; then
    echo "ok   tool17_target_kind: source check folds without artifact"
  else
    echo "FAIL tool17_target_kind: source check rc=$rc target=$(test -e "$p/target" && echo yes || echo no)"; fail=1
  fi
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>"$T/tool17_target_kind.source.build.err"
  rc=$?
  if [ "$rc" = 42 ] && [ ! -e "$p/target" ] \
    && grep -qF 'config: Target.kind = Kind.source is not implemented yet at line 10 in package.al' "$T/tool17_target_kind.source.build.err"; then
    echo "ok   tool17_target_kind: source build keeps located reject"
  else
    echo "FAIL tool17_target_kind: source build rc=$rc diagnostic=$(cat "$T/tool17_target_kind.source.build.err" 2>/dev/null)"; fail=1
  fi

  p="$root/shared_lib"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>"$T/tool17_target_kind.shared.err"
  rc=$?
  lib="$p/target/debug/libapp.so"
  if [ "$rc" = 0 ] && [ -f "$lib" ] \
    && readelf -h "$lib" 2>/dev/null | grep -qE 'Type:[[:space:]]+DYN[[:space:]]+\(Shared object file\)' \
    && nm -D "$lib" 2>/dev/null | grep -qE ' T api__probe$' \
    && ! nm "$lib" 2>/dev/null | grep -qE ' [Tt] _start$'; then
    echo "ok   tool17_target_kind: shared_lib emits default .so with pub surface and no entry"
  else
    echo "FAIL tool17_target_kind: shared_lib rc=$rc artifact=$lib diagnostic=$(cat "$T/tool17_target_kind.shared.err" 2>/dev/null)"; fail=1
  fi
  rm -rf "$root"/*/target
}

## TOOL-17 / Tooling §2.7 — publish the selected x86 Target.code_size (default b64 plus an explicit
## b32) through the cli → driver → ctfold boundary. Each source compares both equality and inequality
## against a different CodeSize variant; execute the generated artifact so a stale/default-only fold
## cannot satisfy the row.
tool17_target_code_size_test() {
  root="$(_fixture_tree package)/tool17_target_code_size"
  p="$root/default"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>"$T/tool17_target_code_size.default.err"
  rc=$?
  bin="$p/target/debug/code-size-default"
  if [ "$rc" = 0 ] && [ -x "$bin" ]; then
    _e2e_exec "$bin" >/dev/null 2>&1
    got=$?
    if _e2e_runtime_failure "tool17_target_code_size(default)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   tool17_target_code_size: omitted code_size defaults to b64"; else echo "FAIL tool17_target_code_size: default exit=$got want 42"; fail=1; fi
  else
    echo "FAIL tool17_target_code_size: default build rc=$rc diagnostic=$(cat "$T/tool17_target_code_size.default.err" 2>/dev/null)"; fail=1
  fi

  p="$root/b32"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>"$T/tool17_target_code_size.b32.err"
  rc=$?
  bin="$p/target/debug/code-size-b32"
  if [ "$rc" = 0 ] && [ -x "$bin" ]; then
    _e2e_exec "$bin" >/dev/null 2>&1
    got=$?
    if _e2e_runtime_failure "tool17_target_code_size(b32)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   tool17_target_code_size: explicit b32 selected"; else echo "FAIL tool17_target_code_size: b32 exit=$got want 42"; fail=1; fi
  else
    echo "FAIL tool17_target_code_size: b32 build rc=$rc diagnostic=$(cat "$T/tool17_target_code_size.b32.err" 2>/dev/null)"; fail=1
  fi
  rm -rf "$root"/*/target
}

## Issue #251 / TOOL-17 + Comptime §7.1/§9 — declaration-level `when` guards must use the same
## selected artifact facts as the lower. The false duplicate declarations also call nonexistent
## functions, so a passing check/build proves they were removed before resolution rather than merely
## tolerated. Keep the package target row-private and inspect the object GAS before assembly.
tool17_declaration_target_when_test() {
  root="$(_fixture_tree package)/when_guard_target_declaration"
  p="$root"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" check package.al ) >/dev/null 2>"$T/tool17_declaration_target_when.check.err"
  rc=$?
  if [ "$rc" = 0 ] && [ ! -e "$p/target" ] && [ ! -s "$T/tool17_declaration_target_when.check.err" ]; then
    echo "ok   tool17_declaration_target_when: check drops inactive declarations"
  else
    echo "FAIL tool17_declaration_target_when: check rc=$rc target=$(test -e "$p/target" && echo yes || echo no) diagnostic=$(cat "$T/tool17_declaration_target_when.check.err" 2>/dev/null)"
    fail=1
  fi

  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >/dev/null 2>"$T/tool17_declaration_target_when.build.err"
  rc=$?
  obj="$p/target/debug/when-guard-target-declaration.o"
  gas="$obj.s"
  if [ "$rc" = 0 ] && [ -f "$obj" ] && [ -s "$gas" ] \
    && grep -qF 'movq $20' "$gas" && grep -qF 'movq $22' "$gas" \
    && ! grep -qF 'movq $200' "$gas" && ! grep -qF 'movq $220' "$gas" \
    && ! grep -qF 'missing_kind_branch' "$gas" && ! grep -qF 'missing_size_branch' "$gas" \
    && ! grep -qF 'missing_kind_branch' "$T/tool17_declaration_target_when.build.err" \
    && ! grep -qF 'missing_size_branch' "$T/tool17_declaration_target_when.build.err"; then
    echo "ok   tool17_declaration_target_when: object emits only selected kind/code_size branches"
  else
    echo "FAIL tool17_declaration_target_when: build rc=$rc artifact=$obj diagnostic=$(cat "$T/tool17_declaration_target_when.build.err" 2>/dev/null)"
    fail=1
  fi
  rm -rf "$p/target"
}

## TOOL-17 / Tooling §2.7 — `Package` and `Target` are manifest-only structures, while the selected
## target's published projections remain ordinary prelude data. Negative source modules must be
## rejected identically by `check` and `build`, with no target artifact; the positive package must keep
## `check` semantic-only and preserve its `Kind`/`CodeSize` result at runtime.
tool17_prelude_visibility_test() {
  root="$(_fixture_tree package)/tool17_prelude_visibility"
  for d in negative_package negative_target; do
    p="$root/$d"
    rm -rf "$p/target"
    ( cd "$p" && "$CC" check package.al ) >"$T/tool17_prelude_visibility.$d.check.out" 2>"$T/tool17_prelude_visibility.$d.check.err"
    rc=$?
    if [ "$d" = negative_package ]; then
      needle='manifest-only structure Package cannot be constructed from ordinary source at line 3 in main'
    else
      needle='manifest-only structure Target cannot be constructed from ordinary source at line 3 in main'
    fi
    if [ "$rc" = 1 ] && [ ! -s "$T/tool17_prelude_visibility.$d.check.out" ] \
      && [ ! -e "$p/target" ] && grep -qF "$needle" "$T/tool17_prelude_visibility.$d.check.err"; then
      echo "ok   tool17_prelude_visibility/$d(check): located reject without artifact"
    else
      echo "FAIL tool17_prelude_visibility/$d(check): rc=$rc target=$(test -e "$p/target" && echo yes || echo no) diagnostic=$(cat "$T/tool17_prelude_visibility.$d.check.err" 2>/dev/null)"
      fail=1
    fi

    rm -rf "$p/target"
    ( cd "$p" && "$CC" build package.al ) >"$T/tool17_prelude_visibility.$d.build.out" 2>"$T/tool17_prelude_visibility.$d.build.err"
    rc=$?
    if [ "$rc" = 1 ] && [ ! -e "$p/target" ] \
      && grep -qF "$needle" "$T/tool17_prelude_visibility.$d.build.err"; then
      echo "ok   tool17_prelude_visibility/$d(build): same located reject without artifact"
    else
      echo "FAIL tool17_prelude_visibility/$d(build): rc=$rc target=$(test -e "$p/target" && echo yes || echo no) diagnostic=$(cat "$T/tool17_prelude_visibility.$d.build.err" 2>/dev/null)"
      fail=1
    fi
  done

  p="$root/negative_root"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" check package.al ) >"$T/tool17_prelude_visibility.negative_root.check.out" 2>"$T/tool17_prelude_visibility.negative_root.check.err"
  rc=$?
  needle='manifest-only structure Target cannot be constructed from ordinary source at line 3 in package'
  if [ "$rc" = 1 ] && [ ! -s "$T/tool17_prelude_visibility.negative_root.check.out" ] \
    && [ ! -e "$p/target" ] && grep -qF "$needle" "$T/tool17_prelude_visibility.negative_root.check.err"; then
    echo "ok   tool17_prelude_visibility/negative_root(check): source after manifest is rejected"
  else
    echo "FAIL tool17_prelude_visibility/negative_root(check): rc=$rc target=$(test -e "$p/target" && echo yes || echo no) diagnostic=$(cat "$T/tool17_prelude_visibility.negative_root.check.err" 2>/dev/null)"
    fail=1
  fi

  rm -rf "$p/target"
  ( cd "$p" && "$CC" build package.al ) >"$T/tool17_prelude_visibility.negative_root.build.out" 2>"$T/tool17_prelude_visibility.negative_root.build.err"
  rc=$?
  if [ "$rc" = 1 ] && [ ! -e "$p/target" ] \
    && grep -qF "$needle" "$T/tool17_prelude_visibility.negative_root.build.err"; then
    echo "ok   tool17_prelude_visibility/negative_root(build): same located reject without artifact"
  else
    echo "FAIL tool17_prelude_visibility/negative_root(build): rc=$rc target=$(test -e "$p/target" && echo yes || echo no) diagnostic=$(cat "$T/tool17_prelude_visibility.negative_root.build.err" 2>/dev/null)"
    fail=1
  fi

  p="$root/positive"
  rm -rf "$p/target"
  ( cd "$p" && "$CC" check package.al ) >"$T/tool17_prelude_visibility.positive.check.out" 2>"$T/tool17_prelude_visibility.positive.check.err"
  rc=$?
  if [ "$rc" = 0 ] && [ ! -e "$p/target" ] && [ ! -s "$T/tool17_prelude_visibility.positive.check.err" ]; then
    echo "ok   tool17_prelude_visibility/positive(check): projections accepted without artifact"
  else
    echo "FAIL tool17_prelude_visibility/positive(check): rc=$rc target=$(test -e "$p/target" && echo yes || echo no) diagnostic=$(cat "$T/tool17_prelude_visibility.positive.check.err" 2>/dev/null)"
    fail=1
  fi
  ( cd "$p" && "$CC" build package.al ) >"$T/tool17_prelude_visibility.positive.build.out" 2>"$T/tool17_prelude_visibility.positive.build.err"
  rc=$?
  bin="$p/target/debug/tool17-prelude-positive"
  if [ "$rc" = 0 ] && [ -x "$bin" ]; then
    _e2e_exec "$bin" >/dev/null 2>&1
    got=$?
    if _e2e_runtime_failure "tool17_prelude_visibility/positive(build)" "$got"; then return; fi
    if [ "$got" = 42 ]; then echo "ok   tool17_prelude_visibility/positive(build): projections preserved, artifact 42"; else echo "FAIL tool17_prelude_visibility/positive(build): exit=$got want 42"; fail=1; fi
  else
    echo "FAIL tool17_prelude_visibility/positive(build): rc=$rc artifact=$(test -x "$bin" && echo yes || echo no) diagnostic=$(cat "$T/tool17_prelude_visibility.positive.build.err" 2>/dev/null)"
    fail=1
  fi
  rm -rf "$root"/*/target
}

build_profile_flags_test() {
  # (1) fold bool flags + bare integer value
  pd="$T/e2e_pflags"; rm -rf "$pd"; mkdir -p "$pd/src"
  cat > "$pd/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
    profile_flags = [
        FlagDecl(name = "verbose", type = bool, default = true),
        FlagDecl(name = "max_depth", type = u64, default = 7),
    ],
    targets = [
        Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "prog"),
    ])
EOF
  cat > "$pd/src/main.al" <<'EOF'
main := fn() -> u64 {
  mut r : u64 = 0
  comptime if build.debug { r = r + 1 } else { r = r + 100 }
  comptime if build.verbose { r = r + 2 } else { r = r + 200 }
  d := build.max_depth
  return r + d
}
EOF
  ( cd "$pd" && "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL build_profile_flags(fold): build"; fail=1; return; }
  _e2e_exec "$pd/target/debug/prog" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "build_profile_flags(fold)" "$got"; then return; fi
  if [ "$got" = 10 ]; then echo "ok   build_profile_flags(fold): comptime-if bool + bare int value = 10"; else echo "FAIL build_profile_flags(fold): exit=$got want=10"; fail=1; fi
  # (2) default_profile = release folds build.debug FALSE
  pr="$T/e2e_pflags_rel"; rm -rf "$pr"; mkdir -p "$pr/src"
  cat > "$pr/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
    default_profile = "release",
    profile_flags = [ FlagDecl(name = "opt", type = bool, default = false) ],
    targets = [ Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "prog") ])
EOF
  cat > "$pr/src/main.al" <<'EOF'
main := fn() -> u64 {
  mut r : u64 = 0
  comptime if build.debug { r = r + 1 } else { r = r + 40 }
  comptime if build.opt { r = r + 100 } else { r = r + 2 }
  return r
}
EOF
  ( cd "$pr" && "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL build_profile_flags(release): build"; fail=1; return; }
  _e2e_exec "$pr/target/release/prog" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "build_profile_flags(release)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   build_profile_flags(release): default_profile=release folds build.debug false = 42"; else echo "FAIL build_profile_flags(release): exit=$got want=42"; fail=1; fi
  # (3) explicit profile selection and per-profile override
  po="$T/e2e_pflags_override"; rm -rf "$po"; mkdir -p "$po/src"
  cat > "$po/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
    profile_flags = [ FlagDecl(name = "opt", type = bool, default = false) ],
    profiles = [ Profile(name = "release", flags = [ FlagSet(name = "opt", value = true) ]) ],
    targets = [ Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "prog") ])
EOF
  cat > "$po/src/main.al" <<'EOF'
main := fn() -> u64 {
  comptime if build.opt { return 42 } else { return 7 }
}
@test("release profile") fn() {
  comptime if build.opt { return } else { panic("test profile was not forwarded") }
}
EOF
  ( cd "$po" && "$CC" build --profile release package.al ) >/dev/null 2>&1 || { echo "FAIL build_profile_flags(override): --profile build"; fail=1; return; }
  _e2e_exec "$po/target/release/prog" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "build_profile_flags(override)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   build_profile_flags(override): --profile release applies FlagSet override = 42"; else echo "FAIL build_profile_flags(override): exit=$got want=42"; fail=1; fi
  _e2e_exec_in "$po" "$CC" test --profile release package.al >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "build_profile_flags(test)" "$got"; then return; fi
  if [ "$got" = 0 ]; then echo "ok   build_profile_flags(test): package test receives --profile release"; else echo "FAIL build_profile_flags(test): --profile release exit=$got want=0"; fail=1; fi
  rm -rf "$po/target"
  ( cd "$po" && "$CC" build --release package.al ) >/dev/null 2>&1 || { echo "FAIL build_profile_flags(override): --release build"; fail=1; return; }
  _e2e_exec "$po/target/release/prog" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "build_profile_flags(override-release)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   build_profile_flags(override): --release applies release FlagSet = 42"; else echo "FAIL build_profile_flags(override): --release exit=$got want=42"; fail=1; fi
  # (4) undeclared build.<name> fails loud
  pb="$T/e2e_pflags_bad"; rm -rf "$pb"; mkdir -p "$pb/src"
  cat > "$pb/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
    targets = [ Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "prog") ])
EOF
  printf 'main := fn() -> u64 {\n  comptime if build.nope { return 1 } else { return 2 }\n}\n' > "$pb/src/main.al"
  ( cd "$pb" && "$CC" build package.al ) >/dev/null 2>&1; rc=$?
  if [ "$rc" != 0 ]; then echo "ok   build_profile_flags(reject): undeclared build.<name> fails loud"; else echo "FAIL build_profile_flags(reject): build succeeded, want fail-loud"; fail=1; fi
  # (4b) malformed profile overrides report the manifest line that owns the profile configuration.
  pbc="$(_fixture_tree package)/profile_bad_undeclared"; rm -rf "$pbc/target"
  pbd="$T/e2e_pflags_bad_diag"; rm -f "$pbd"
  ( cd "$pbc" && "$CC" build package.al ) >/dev/null 2>"$pbd"; rc=$?
  if [ "$rc" != 0 ]; then echo "ok   build_profile_flags(reject): undeclared profile override fails loud"; else echo "FAIL build_profile_flags(reject): undeclared profile override succeeded"; fail=1; fi
  if grep -q "config: profile flag override names an undeclared profile_flags entry at line 4 in package.al" "$pbd"; then
    echo "ok   build_profile_flags(reject): profile config diagnostic is located"
  else
    echo "FAIL build_profile_flags(reject): profile config diagnostic is not located"; fail=1
  fi
  rm -f "$pbd"
  # (5) string/enum profile conditions fold in the lowerer (Tooling §2.6/§2.7): `build.<name> == "str"`
  # and `build.<name> == Enum.Variant` compare by str-equality / enum-variant, exactly like arch guards.
  pv="$(_fixture_tree package)/profile_values"; rm -rf "$pv/target"
  ( cd "$pv" && "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL build_profile_flags(str/enum): default build"; fail=1; rm -rf "$pv/target"; return; }
  _e2e_exec "$pv/target/debug/profile-values" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "build_profile_flags(str/enum-default)" "$got"; then return; fi
  if [ "$got" = 11 ]; then echo "ok   build_profile_flags(str/enum): default str+enum fold = 11"; else echo "FAIL build_profile_flags(str/enum): default exit=$got want=11"; fail=1; fi
  rm -rf "$pv/target"
  ( cd "$pv" && "$CC" build --profile fast package.al ) >/dev/null 2>&1 || { echo "FAIL build_profile_flags(str/enum): --profile fast build"; fail=1; rm -rf "$pv/target"; return; }
  _e2e_exec "$pv/target/fast/profile-values" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "build_profile_flags(str/enum-fast)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   build_profile_flags(str/enum): --profile fast str+enum override = 42"; else echo "FAIL build_profile_flags(str/enum): --profile fast exit=$got want=42"; fail=1; fi
  rm -rf "$pv/target"
  ( cd "$pv" && "$CC" build --release package.al ) >/dev/null 2>&1 || { echo "FAIL build_profile_flags(str/enum): --release build"; fail=1; rm -rf "$pv/target"; return; }
  _e2e_exec "$pv/target/release/profile-values" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "build_profile_flags(str/enum-release)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   build_profile_flags(str/enum): --release str+enum override = 42"; else echo "FAIL build_profile_flags(str/enum): --release exit=$got want=42"; fail=1; fi
  rm -rf "$pv/target"
  # (6) integer profile values fold bare literal equality/inequality in comptime conditions.
  pi="$(_fixture_tree package)/profile_int_values"; rm -rf "$pi/target"
  ( cd "$pi" && "$CC" build package.al ) >/dev/null 2>&1 || { echo "FAIL build_profile_flags(int): default build"; fail=1; rm -rf "$pi/target"; return; }
  _e2e_exec "$pi/target/debug/profile-int-values" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "build_profile_flags(int-default)" "$got"; then return; fi
  if [ "$got" = 7 ]; then echo "ok   build_profile_flags(int): default integer comparisons = 7"; else echo "FAIL build_profile_flags(int): default exit=$got want=7"; fail=1; fi
  rm -rf "$pi/target"
  ( cd "$pi" && "$CC" build --profile release package.al ) >/dev/null 2>&1 || { echo "FAIL build_profile_flags(int): --profile release build"; fail=1; rm -rf "$pi/target"; return; }
  _e2e_exec "$pi/target/release/profile-int-values" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "build_profile_flags(int-release)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   build_profile_flags(int): --profile release comparisons = 42"; else echo "FAIL build_profile_flags(int): release exit=$got want=42"; fail=1; fi
  rm -rf "$pi/target"
}

# TOOL-5 — native `alatyr test` runs every test in an isolated child process. Void tests pass when
# they return normally, Result::Err contributes one failure, and a trapped test must not prevent a
# later test from running. The final case therefore distinguishes isolation from the old in-process
# runner: the trap would terminate the whole runner with a signal before the following void test.
native_test_runner_test() {
  local report_file state1 state4
  p="$T/e2e_native_test_runner.al"
  cat > "$p" <<'EOF'
@test("void before") fn() {
}
@test("soft failure") fn() -> Result(usize, str) {
  return Result(usize, str).Err("expected")
}
@test("void after soft failure") fn() {
}
EOF
  _e2e_exec "$CC" test -k "$p" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "native_test_runner(result)" "$got"; then return; fi
  if [ "$got" = 1 ]; then echo "ok   native_test_runner(result): void + soft Err = 1"; else echo "FAIL native_test_runner(result): got $got want 1"; fail=1; fi
  report_file="$T/native_test_runner.default.out"
  _e2e_exec_capture_combined "$report_file" "$CC" test "$p"; report_rc=$?
  report="$(<"$report_file")"
  if _e2e_runtime_failure "native_test_runner(report)" "$report_rc"; then return; fi
  if [ "$report_rc" = 1 ] && case "$report" in *"test void before: ok"*) true ;; *) false ;; esac; then
    echo "ok   native_test_runner(report): passing descriptions are reported"
  else
    echo "FAIL native_test_runner(report): missing passing description, rc=$report_rc, output=$report"; fail=1
  fi
  if [ "$report_rc" = 1 ] && case "$report" in *"test soft failure: FAIL (soft)"*) true ;; *) false ;; esac; then
    echo "ok   native_test_runner(report): soft failures identify Result::Err"
  else
    echo "FAIL native_test_runner(report): missing failing description, rc=$report_rc, output=$report"; fail=1
  fi
  if [ "$report_rc" = 1 ] && case "$report" in *"test void after soft failure"*) false ;; *) true ;; esac; then
    echo "ok   native_test_runner(fail-fast): default stops launching after first failure"
  else
    echo "FAIL native_test_runner(fail-fast): default reported a later test, rc=$report_rc, output=$report"; fail=1
  fi
  report_file="$T/native_test_runner.keep_going.out"
  _e2e_exec_capture_combined "$report_file" "$CC" test -k "$p"; report_rc=$?
  report="$(<"$report_file")"
  if _e2e_runtime_failure "native_test_runner(keep-going)" "$report_rc"; then return; fi
  if [ "$report_rc" = 1 ] && case "$report" in *"test void after soft failure: ok"*) true ;; *) false ;; esac; then
    echo "ok   native_test_runner(keep-going): -k reports continue after soft failure"
  else
    echo "FAIL native_test_runner(keep-going): later test report missing, rc=$report_rc, output=$report"; fail=1
  fi
  _e2e_exec "$CC" test "$p" void >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "native_test_runner(filter/void)" "$got"; then return; fi
  if [ "$got" = 0 ]; then echo "ok   native_test_runner(filter): void substring selects passing tests"; else echo "FAIL native_test_runner(filter): got $got want 0"; fail=1; fi
  _e2e_exec "$CC" test "$p" soft >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "native_test_runner(filter/soft)" "$got"; then return; fi
  if [ "$got" = 1 ]; then echo "ok   native_test_runner(filter): soft substring selects failing test"; else echo "FAIL native_test_runner(filter): got $got want 1"; fail=1; fi

  p="$T/e2e_native_test_runner_trap.al"
  cat > "$p" <<'EOF'
@test("trap") fn() {
  panic("expected trap")
}
@test("after trap") fn() {
}
EOF
  _e2e_exec "$CC" test -k "$p" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "native_test_runner(isolation)" "$got"; then return; fi
  if [ "$got" = 1 ]; then echo "ok   native_test_runner(isolation): trap + later void = 1"; else echo "FAIL native_test_runner(isolation): got $got want 1"; fail=1; fi
  report_file="$T/native_test_runner.trap.out"
  _e2e_exec_capture_combined "$report_file" "$CC" test -k "$p"; report_rc=$?
  report="$(<"$report_file")"
  if _e2e_runtime_failure "native_test_runner(trap-report)" "$report_rc"; then return; fi
  if [ "$report_rc" = 1 ] && case "$report" in *"test trap: FAIL (trap)"*) true ;; *) false ;; esac; then
    echo "ok   native_test_runner(report): traps identify abnormal child exits"
  else
    echo "FAIL native_test_runner(report): missing trap detail, rc=$report_rc, output=$report"; fail=1
  fi

  report_file="$T/native_test_runner.invalid_jobs.out"
  _e2e_exec_capture_combined "$report_file" "$CC" test -j0 "$p"; bad_rc=$?
  bad="$(<"$report_file")"
  if _e2e_runtime_failure "native_test_runner(jobs-invalid)" "$bad_rc"; then return; fi
  if [ "$bad_rc" = 40 ] && case "$bad" in *"invalid -j"*"positive integer"*) true ;; *) false ;; esac; then
    echo "ok   native_test_runner(jobs): invalid -j0 diagnosed"
  else
    echo "FAIL native_test_runner(jobs): -j0 rc=$bad_rc output=$bad"; fail=1
  fi

  p="$T/e2e_native_test_runner_jobs.al"
  cat > "$p" <<'EOF'
sys_mmap := @abi(syscall) fn(num : usize, addr : usize, len : usize, prot : usize, flags : usize, fd : usize, off : usize) -> isize
sys_nanosleep := @abi(syscall) fn(num : usize, req : usize, rem : usize) -> isize

@test("sleep one") fn() {
  neg1 : isize = 0 - 1
  r := unchecked sys_mmap(9, 0, 16, 3, 34, bitcast(usize, neg1), 0)
  base := unchecked bitcast(usize, r)
  secp := unchecked bitcast(ptr(mut usize), base)
  nsecp := unchecked bitcast(ptr(mut usize), base + 8)
  deref(secp) = 1
  deref(nsecp) = 0
  z := unchecked sys_nanosleep(35, base, 0)
}
@test("sleep two") fn() {
  neg1 : isize = 0 - 1
  r := unchecked sys_mmap(9, 0, 16, 3, 34, bitcast(usize, neg1), 0)
  base := unchecked bitcast(usize, r)
  secp := unchecked bitcast(ptr(mut usize), base)
  nsecp := unchecked bitcast(ptr(mut usize), base + 8)
  deref(secp) = 1
  deref(nsecp) = 0
  z := unchecked sys_nanosleep(35, base, 0)
}
@test("sleep three") fn() {
  neg1 : isize = 0 - 1
  r := unchecked sys_mmap(9, 0, 16, 3, 34, bitcast(usize, neg1), 0)
  base := unchecked bitcast(usize, r)
  secp := unchecked bitcast(ptr(mut usize), base)
  nsecp := unchecked bitcast(ptr(mut usize), base + 8)
  deref(secp) = 1
  deref(nsecp) = 0
  z := unchecked sys_nanosleep(35, base, 0)
}
@test("sleep four") fn() {
  neg1 : isize = 0 - 1
  r := unchecked sys_mmap(9, 0, 16, 3, 34, bitcast(usize, neg1), 0)
  base := unchecked bitcast(usize, r)
  secp := unchecked bitcast(ptr(mut usize), base)
  nsecp := unchecked bitcast(ptr(mut usize), base + 8)
  deref(secp) = 1
  deref(nsecp) = 0
  z := unchecked sys_nanosleep(35, base, 0)
}
EOF
  t0=$(date +%s%N); _e2e_exec "$CC" test -j1 "$p" >/dev/null 2>&1; rc1=$?; t1=$(date +%s%N)
  state1="$E2E_RUNTIME_STATE"
  t2=$(date +%s%N); _e2e_exec "$CC" test -j4 "$p" >/dev/null 2>&1; rc4=$?; t3=$(date +%s%N)
  state4="$E2E_RUNTIME_STATE"
  seq_ms=$(( (t1 - t0) / 1000000 ))
  par_ms=$(( (t3 - t2) / 1000000 ))
  if _e2e_runtime_failure "native_test_runner(jobs/-j1)" "$rc1" "$state1"; then return; fi
  if _e2e_runtime_failure "native_test_runner(jobs/-j4)" "$rc4" "$state4"; then return; fi
  if [ "$rc1" = 0 ] && [ "$rc4" = 0 ] && [ "$seq_ms" -ge 3500 ] && [ "$par_ms" -le 2500 ] && [ $((seq_ms - par_ms)) -ge 1200 ]; then
    # The measured durations are deliberately NOT in the success line: this is the only assertion in
    # the suite whose verdict is a timing comparison, and printing the numbers on success made the log
    # differ between two runs of an unchanged tree for no benefit. On FAILURE they are printed (below),
    # which is where they are worth having.
    echo "ok   native_test_runner(jobs): -j4 overlaps sleeping tests (-j1 >= 3500ms, -j4 <= 2500ms, gap >= 1200ms)"
  else
    echo "FAIL native_test_runner(jobs): expected overlap, rc1=$rc1 rc4=$rc4 seq=${seq_ms}ms par=${par_ms}ms"; fail=1
  fi
}

# TOOL-5 contract fixture from the codec integration: both @test roots are linked, including the
# private helper, and each conditional Result.Err remains a soft failure. A missing test root would
# fail at link time; a lost enum discriminant would report success instead of two soft failures.
tool5_contract_test() {
  p="$(_fixture_tree package)/tool5_contract/package.al"
  report_file="$T/tool5_contract.test.out"
  _e2e_exec_capture_combined "$report_file" "$CC" test -k "$p"; got=$?
  report="$(<"$report_file")"
  if _e2e_runtime_failure "tool5_contract(test)" "$got"; then return; fi
  if [ "$got" = 2 ] && case "$report" in *"test conditional Err tag without helper: FAIL (soft)"*) true ;; *) false ;; esac \
      && case "$report" in *"test private helper and conditional Err: FAIL (soft)"*) true ;; *) false ;; esac; then
    echo "ok   tool5_contract: private helper root + two conditional Err soft failures"
  else
    echo "FAIL tool5_contract: rc=$got output=$report"
    fail=1
  fi
}

# name, want-line — the program must be rejected (rc 1) AND its stderr diagnostic must name the
# expected 1-based source line ("... at line N"), proving the failure carries a source location
# (§5). A "location not tracked" message (a poison with no span) fails this.
check_located() {
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  msg="$("$CC" check "$src" 2>&1 >/dev/null)"; got=$?
  if [ "$got" != 1 ]; then echo "FAIL $1: check rc=$got want 1"; fail=1; return; fi
  case "$msg" in
    *"at line $2"*) echo "ok   $1: located line $2" ;;
    *) echo "FAIL $1: want 'at line $2', got: $msg"; fail=1 ;;
  esac
}

# name, want-line, message — both public semantic entry points must reject with the same located
# diagnostic. This locks check/build parity for errors that used to surface only as linker failures.
check_build_located() {
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  out="$T/e2e_$1.out"
  rm -f "$out"
  cmsg="$("$CC" check "$src" 2>&1 >/dev/null)"; crc=$?
  bmsg="$("$CC" -o "$out" "$src" 2>&1 >/dev/null)"; brc=$?
  if [ "$crc" = 1 ] && case "$cmsg" in *"$3"*"at line $2"*) true ;; *) false ;; esac; then
    echo "ok   $1: check [$3] at line $2"
  else
    echo "FAIL $1: check rc=$crc want [$3] at line $2, got: $cmsg"; fail=1
  fi
  if [ "$brc" = 1 ] && case "$bmsg" in *"$3"*"at line $2"*) true ;; *) false ;; esac; then
    echo "ok   $1: build [$3] at line $2"
  else
    echo "FAIL $1: build rc=$brc want [$3] at line $2, got: $bmsg"; fail=1
  fi
  if [ "$brc" = 1 ] && [ -e "$out" ]; then
    echo "FAIL $1: build rejected but left an output artifact"; fail=1
  fi
}

# name, line, message — an `@limits` contract violation must identify the violated orthogonal limit,
# in both the check and build entry points, rather than being misreported as an unbound name.
check_limit_named() {
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  cmsg="$("$CC" check "$src" 2>&1 >/dev/null)"; crc=$?
  bmsg="$("$CC" -o "$T/e2e_$1.limit.out" "$src" 2>&1 >/dev/null)"; brc=$?
  if [ "$crc" = 1 ] && case "$cmsg" in *"$3"*"at line $2"*) true ;; *) false ;; esac; then
    echo "ok   $1: check [$3] at line $2"
  else
    echo "FAIL $1: check rc=$crc want [$3] at line $2, got: $cmsg"; fail=1
  fi
  if [ "$brc" = 1 ] && case "$bmsg" in *"$3"*"at line $2"*) true ;; *) false ;; esac; then
    echo "ok   $1: build [$3] at line $2"
  else
    echo "FAIL $1: build [$3] at line $2, got: $bmsg"; fail=1
  fi
  rm -f "$T/e2e_$1.limit.out"
}

# name, want-line — the program must FAIL TO PARSE (rc 9) AND its stderr diagnostic must be the
# located parse-error message ("alatyr: parse: ... at line N"), proving a parse failure now carries a
# source location, not a bare rc 9 (§5).
check_parse_located() {
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  msg="$("$CC" check "$src" 2>&1 >/dev/null)"; got=$?
  if [ "$got" != 9 ]; then echo "FAIL $1: check rc=$got want 9"; fail=1; return; fi
  case "$msg" in
    *"parse"*"at line $2"*) echo "ok   $1: parse located line $2" ;;
    *) echo "FAIL $1: want parse 'at line $2', got: $msg"; fail=1 ;;
  esac
}

# name, want-line, needle — a parse failure (rc 9) whose located diagnostic ALSO names the EXPECTED
# token kind ("(expected …)"), proving the `ParseErr` payload is decoded (§5). The needle is the
# rendered expectation cue.
check_parse_expected() {
  src="$E2E_TEST/$1.al"
  [ -f "$src" ] || { echo "MISS $1: no $src"; fail=1; return; }
  msg="$("$CC" check "$src" 2>&1 >/dev/null)"; got=$?
  if [ "$got" != 9 ]; then echo "FAIL $1: check rc=$got want 9"; fail=1; return; fi
  case "$msg" in
    *"parse"*"$3"*"at line $2"*) echo "ok   $1: parse expected [$3] line $2" ;;
    *) echo "FAIL $1: want parse '$3' 'at line $2', got: $msg"; fail=1 ;;
  esac
}

# A multi-file check whose error is in the SECOND file must report a FILE-RELATIVE line ("at line 3")
# and name the owning module ("in reject_located_multi") — not a line counted across mf_helper.al.
check_located_multi() {
  h="$E2E_TEST/mf_helper.al"; e="$E2E_TEST/reject_located_multi.al"
  [ -f "$h" ] && [ -f "$e" ] || { echo "MISS check_located_multi: sources"; fail=1; return; }
  msg="$("$CC" check "$h" "$e" 2>&1 >/dev/null)"; got=$?
  if [ "$got" != 1 ]; then echo "FAIL check_located_multi: check rc=$got want 1"; fail=1; return; fi
  case "$msg" in
    *"at line 5 in reject_located_multi"*) echo "ok   check_located_multi: located line 5 in module" ;;
    *) echo "FAIL check_located_multi: want 'at line 5 in reject_located_multi', got: $msg"; fail=1 ;;
  esac
}

# limits I9 locality: `@limits(no_comptime)` in file A must NOT restrict file B (which uses comptime,
# no limit). A per-file-scoped check of `A B` ACCEPTS; a (wrong) program-wide check would reject.
limit_scope_multi() {
  a="$E2E_TEST/limit_scope_a.al"; b="$E2E_TEST/limit_scope_b.al"
  [ -f "$a" ] && [ -f "$b" ] || { echo "MISS limit_scope_multi: sources"; fail=1; return; }
  "$CC" check "$a" "$b" >/dev/null 2>&1; got=$?
  if [ "$got" = 0 ]; then echo "ok   limit_scope_multi: per-file (B not restricted by A no_comptime)"; else echo "FAIL limit_scope_multi: check rc=$got want 0"; fail=1; fi
}

## Issue #516 / Tooling §4 with Modules §3 and §6.1 — a manifest-LESS invocation makes the FIRST
## listed file the synthesized package's ROOT module and EXCLUDES it from module-path scanning, "so it
## is not also a module by its own stem" (spec `b4e7979`, `spec/120-tooling.md:404`-`:408`; Manifest
## §3.8 excludes a manifest file the same way). The compiler used to name that file by its stem, which
## made the root a SIBLING of the other listed files instead of their ancestor.
##
## `check a.al b.al` answers rc=0 on BOTH sides of this fix, so an aggregate exit code proves nothing
## here. These rows measure the MECHANISM instead:
##
##   head    — one qualified spelling is resolved twice, once through the ROOT file's stem and once
##             through a head that names nothing. TWO declarations of that name exist, so the resolver
##             must CHOOSE, and the choice reveals whether the stem is a module: the pre-#516 parent
##             answered 7 for the root stem (it selected the root's declaration through a module named
##             `hroot`) and 9 for the unknown head. The two must AGREE. Written as a DIFFERENTIAL so
##             the row keeps its meaning as the surrounding resolution tightens — and it has now
##             tightened twice. #516 made both answer 9; #580 makes both a LOCATED COMPILE ERROR,
##             because a head that names nothing is no longer resolved silently at all. The
##             differential is unchanged; only the observable it is measured on moved, from an exit
##             code to the refusal — which is #516's acceptance criterion 1, reachable at last.
##   class   — the pre-#516 parent rejected the root-stem spelling with the Modules §3 visibility
##             class (`invalid`), which a resolver reaches only after an exact module-segment match
##             against a declaration whose module is that stem. That class must be gone, and since
##             #580 the verdict in its place is the unresolved-head class rather than silence.
##   sibling — the SAME §3 rejection between two REAL sibling modules must remain. A guard row against
##             overshoot: this fix must not switch the visibility test off. Holds on both sides.
##   stems   — the listed files must still resolve one another by their own stems. Guard row.
##   symbols — Modules §6.1, "A root-level declaration is unprefixed": the byte-level cause of all of
##             the above, and the one assertion that is not an exit code. The root's declarations are
##             bare labels, the listed file keeps `hchild__twin`, and the synthesized ELF entry calls
##             the bare root entry. Measured on the ACCEPTED pair, since #580 makes the root-stem
##             spelling a refusal that emits no GAS to read.
##   base    — TOOL-11: the artifact base is STILL the first listed file's stem. Only the module path
##             moved; the two facts come from the same sentence and must not be conflated.
##
## The sources live in the gate's private scratch directory, so this adds and moves no `test/*.al`
## corpus row. The generated headers deliberately quote none of the searched labels.
issue516_root_module_test() {
  local d="$T/issue516_root_module"
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue516_root_module: scratch"; fail=1; return; }

  printf '%s\n' \
    '## The FIRST listed file: the synthesized package root. Its declarations are root-level.' \
    'base := fn() -> u64 { return 0 }' \
    'pub twin := fn() -> u64 { return 7 }' \
    'main := fn() -> u64 { return hchild::probe() + base() }' > "$d/hroot.al"
  printf '%s\n' \
    '## A listed file. Its module IS named by its stem; it is a descendant of the root — and it' \
    '## names its OWN declaration through its OWN stem, which IS a module and therefore resolves.' \
    'pub twin := fn() -> u64 { return 9 }' \
    'pub probe := fn() -> u64 { return hchild::twin() }' > "$d/hchild.al"
  printf '%s\n' \
    '## The same file, spelling the call through the ROOT FILE STEM.' \
    'pub twin := fn() -> u64 { return 9 }' \
    'pub probe := fn() -> u64 { return hroot::twin() }' > "$d/hchildq.al"
  printf '%s\n' \
    '## The control: a head that names nothing at all, over the same two candidate declarations.' \
    'pub twin := fn() -> u64 { return 9 }' \
    'pub probe := fn() -> u64 { return nosuchmodule::twin() }' > "$d/hchildz.al"

  printf '%s\n' \
    '## A root with a PRIVATE declaration and no dependency of its own.' \
    'quiet := fn() -> u64 { return 7 }' \
    'main := fn() -> u64 { return quiet() }' > "$d/croot.al"
  printf '%s\n' \
    '## Spells the root private declaration through the root file stem.' \
    'probe := fn() -> u64 { return croot::quiet() }' > "$d/cqual.al"

  printf '%s\n' \
    '## A root that reaches a listed file by that file stem.' \
    'main := fn() -> u64 { return sib_q::probe() }' > "$d/sroot.al"
  printf '%s\n' \
    '## Two REAL siblings under that root: one private declaration and one exposed upward.' \
    'secret := fn() -> u64 { return 3 }' \
    'pub open := fn() -> u64 { return 4 }' > "$d/sib_a.al"
  printf '%s\n' \
    '## The sibling reference the pinned spec forbids.' \
    'probe := fn() -> u64 { return sib_a::secret() }' > "$d/sib_b.al"
  printf '%s\n' \
    '## The sibling reference the pinned spec allows.' \
    'pub probe := fn() -> u64 { return sib_a::open() }' > "$d/sib_q.al"

  ## head — the root file's stem and a head that names nothing must resolve identically, and after
  ## #580 they do so at a STRONGER point than before: both are now a located compile error rather
  ## than a silent fall-through to whichever `twin` the tail-name scan reached last. The row keeps
  ## its exact meaning — the root file's stem is NOT a module, so a head that spells it names
  ## nothing — and the differential is now measured on the refusal instead of on an exit code. This
  ## is #516's own acceptance criterion 1 ("requires the unresolved-path refusal"), which was
  ## unreachable while an unknown head resolved silently; the comment above records the pre-#580
  ## form (both answered 9).
  local hb="$d/head.bin" zb="$d/headz.bin"
  local he="$d/head.err" ze="$d/headz.err"
  "$CC" -o "$hb" "$d/hroot.al" "$d/hchildq.al" >/dev/null 2>"$he"; local got_head=$?
  "$CC" -o "$zb" "$d/hroot.al" "$d/hchildz.al" >/dev/null 2>"$ze"; local got_zero=$?
  if [ "$got_head" != 0 ] && [ "$got_head" = "$got_zero" ] &&
     grep -qF "no module, type, or alias named" "$he" &&
     grep -qF "no module, type, or alias named" "$ze"; then
    echo "ok   issue516_root_module/head: the root file's stem is refused exactly like a head that names nothing (rc $got_head)"
  else
    echo "FAIL issue516_root_module/head: root-stem head rc=$got_head [$(cat "$he" 2>/dev/null)], unknown head rc=$got_zero [$(cat "$ze" 2>/dev/null)], want both the same non-zero unresolved-head refusal"
    fail=1
  fi
  if [ -e "$hb" ] || [ -e "$zb" ]; then
    echo "FAIL issue516_root_module/head: refused but left an output artifact"; fail=1
  fi

  ## symbols — Modules §6.1 on the GAS of the ACCEPTED pair. `hchild.al` spells no qualified head at
  ## all, so this row measures the SYMBOL SHAPE and nothing else; the root-stem head it used to
  ## carry moved to `hchildq.al` and to the `head` row above, which is now a refusal.
  local sb2="$d/sym.bin"
  "$CC" -o "$sb2" "$d/hroot.al" "$d/hchild.al" >/dev/null 2>&1 || {
    echo "FAIL issue516_root_module/symbols: build"; fail=1; return; }
  local gas="$sb2.s"
  if [ ! -s "$gas" ]; then
    echo "FAIL issue516_root_module/symbols: no emitted GAS at $gas"; fail=1
  else
    local bad=0
    grep -qE '^main:$'          "$gas" || { echo "FAIL issue516_root_module/symbols: the root entry is not a bare label"; bad=1; }
    grep -qE '^base:$'          "$gas" || { echo "FAIL issue516_root_module/symbols: a root declaration is not a bare label"; bad=1; }
    grep -qE '^hchild__twin:$'  "$gas" || { echo "FAIL issue516_root_module/symbols: the listed file lost its module prefix"; bad=1; }
    if grep -qE '^hroot__' "$gas"; then
      echo "FAIL issue516_root_module/symbols: a root declaration is still named by the file's stem"; bad=1
    fi
    grep -qE '^  call main$'    "$gas" || { echo "FAIL issue516_root_module/symbols: the synthesized entry does not call the bare root entry"; bad=1; }
    if [ "$bad" = 0 ]; then
      echo "ok   issue516_root_module/symbols: root-level declarations unprefixed, the listed file still prefixed"
    else
      fail=1
    fi
  fi

  ## class — the Modules §3 visibility verdict must not answer for the root file's stem. That is
  ## still exactly what this row measures; what changed with #580 is the verdict it must see
  ## INSTEAD. Before, the head resolved to nothing silently and `check` answered rc 0; now it is the
  ## unresolved-head class, which is the class #516's expected behaviour 1 names ("the ordinary
  ## unresolved-path class, not the §3 `invalid` class"). The `invalid` half is unchanged and is
  ## still the assertion that would catch a resolver that found a module named `croot`.
  local ce="$d/cqual.check.err"
  "$CC" check "$d/croot.al" "$d/cqual.al" >/dev/null 2>"$ce"; local qrc=$?
  if [ "$qrc" = 1 ] && grep -qF "no module, type, or alias named" "$ce" && ! grep -q "invalid" "$ce"; then
    echo "ok   issue516_root_module/class: the root file's stem gets the unresolved-head class, not the visibility class"
  else
    echo "FAIL issue516_root_module/class: check rc=$qrc diagnostic=[$(cat "$ce" 2>/dev/null)]"
    fail=1
  fi

  ## sibling — the SAME §3 rejection between two real siblings must remain (guard row).
  local se="$d/sib.check.err"
  "$CC" check "$d/sroot.al" "$d/sib_a.al" "$d/sib_q.al" "$d/sib_b.al" >/dev/null 2>"$se"; local sbrc=$?
  if [ "$sbrc" = 1 ] && grep -q "invalid" "$se" && grep -q "sib_b" "$se"; then
    echo "ok   issue516_root_module/sibling: a real sibling still cannot name a private declaration"
  else
    echo "FAIL issue516_root_module/sibling: check rc=$sbrc diagnostic=[$(cat "$se" 2>/dev/null)]"
    fail=1
  fi

  ## stems — the listed files still resolve one another by their own stems (guard row).
  local sb="$d/stem.bin"
  "$CC" -o "$sb" "$d/sroot.al" "$d/sib_a.al" "$d/sib_q.al" >/dev/null 2>&1 || {
    echo "FAIL issue516_root_module/stems: build"; fail=1; return; }
  _e2e_exec "$sb" >/dev/null 2>&1; local got_stem=$?
  if _e2e_runtime_failure "issue516_root_module/stems" "$got_stem"; then return; fi
  if [ "$got_stem" = 4 ]; then
    echo "ok   issue516_root_module/stems: listed files still resolve one another by stem ($got_stem)"
  else
    echo "FAIL issue516_root_module/stems: got $got_stem want 4"; fail=1
  fi

  ## base — TOOL-11: the artifact base is still the FIRST listed file's stem.
  local bd="$d/base"
  mkdir -p "$bd" || { echo "FAIL issue516_root_module/base: scratch"; fail=1; return; }
  cp "$d/hroot.al" "$d/hchild.al" "$bd/" || { echo "FAIL issue516_root_module/base: copy"; fail=1; return; }
  ( cd "$bd" && "$CC" build hroot.al hchild.al ) >/dev/null 2>&1; local brc=$?
  if [ "$brc" = 0 ] && [ -f "$bd/target/debug/hroot" ]; then
    echo "ok   issue516_root_module/base: TOOL-11 artifact base is still the first file's stem"
  else
    echo "FAIL issue516_root_module/base: build rc=$brc, target/debug/hroot missing"; fail=1
  fi
}

## #987 / #655 — which files are the AMBIENT STANDARD LIBRARY is decided by where they are (under the
## stdlib root the import resolver loads from), never by a `/lib/` in a user-supplied path. On a direct
## multi-file build (`alatyr -o <exe> <file.al>...`, Tooling §4) a user file `<dir>/lib/alloc__vec.al`
## or `<dir>/lib/alloc/vec.al` is named `alloc__vec`, but it is the user's code:
##   lower — its generic `be.bget()` over `Box(E)` must NOT be completed into the explicit form, whose
##           x86_64 answer is the wrong value 100 (#1654). Base's answer is a trap (139), which is
##           acceptable; 42 is the answer once #1654 is fixed. NON-VACUOUS: PR #1650's head `4bfb6263`
##           answers 100 on every spelling, default and `x86-legacy`.
##   check — its body is type-checked like any user module (#655): an unbound name is refused at its
##           line. NON-VACUOUS: on `4bfb6263` (and on `origin/main` `8c555b79`) the file was trusted,
##           `check` skipped it, and the build failed only at the linker (rc 14, an undefined
##           `badmod__unbound_name_987`).
## The sources live in the row's private scratch directory, so no `test/*.al` corpus row is added.
issue987_lib_spelling_test() {
  local d="$T/issue987_lib_spelling"
  rm -rf "$d"
  mkdir -p "$d/app" "$d/mm/lib/alloc" || { echo "FAIL issue987_lib_spelling: scratch"; fail=1; return; }
  local body="$E2E_TEST/package/issue987_user_module_alloc__vec_not_completed/src/alloc__vec.al"
  cp "$body" "$d/mm/lib/alloc__vec.al" && cp "$body" "$d/mm/lib/alloc/vec.al" ||
    { echo "FAIL issue987_lib_spelling: copy"; fail=1; return; }
  printf '%s\n' 'main := fn() -> u64 { alloc__vec::run() }' > "$d/app/m_flat.al"
  printf '%s\n' 'main := fn() -> u64 { alloc::vec::run() }' > "$d/app/m_nested.al"
  local emit main lib exe got
  for emit in default x86-legacy; do
    for main in flat nested; do
      lib="$d/mm/lib/alloc__vec.al"
      [ "$main" = nested ] && lib="$d/mm/lib/alloc/vec.al"
      exe="$d/$emit.$main.bin"
      if [ "$emit" = default ]; then "$CC" -o "$exe" "$d/app/m_$main.al" "$lib" >/dev/null 2>&1
      else "$CC" x86-legacy -o "$exe" "$d/app/m_$main.al" "$lib" >/dev/null 2>&1; fi
      got=$?
      if [ "$got" != 0 ]; then echo "FAIL issue987_lib_spelling/$emit/$main: build rc=$got"; fail=1; continue; fi
      _e2e_exec "$exe" >/dev/null 2>&1; got=$?
      if _e2e_runtime_failure "issue987_lib_spelling/$emit/$main" "$got"; then continue; fi
      case "$got" in
        42|139) echo "ok   issue987_lib_spelling/$emit/$main: a user lib/ file is not the stdlib ($got, no wrong value)" ;;
        *) echo "FAIL issue987_lib_spelling/$emit/$main: got $got, want 42 (or #1654's trap 139); 100 = completed as stdlib"; fail=1 ;;
      esac
    done
  done
  printf '%s\n' 'pub run := fn() -> u64 { return unbound_name_987() }' > "$d/mm/lib/badmod.al"
  printf '%s\n' 'main := fn() -> u64 { badmod::run() }' > "$d/app/m_bad.al"
  local err="$d/bad.err"
  "$CC" -o "$d/bad.bin" "$d/app/m_bad.al" "$d/mm/lib/badmod.al" >/dev/null 2>"$err"; got=$?
  if [ "$got" = 1 ] && grep -qF "check: unbound name at line 1 in badmod" "$err"; then
    echo "ok   issue987_lib_spelling/check: a user lib/ file is checked, its unbound name refused at its line (rc $got)"
  else
    echo "FAIL issue987_lib_spelling/check: rc=$got [$(head -3 "$err" 2>/dev/null)], want a located refusal in badmod.al"; fail=1
  fi
}

## Moved up from the fixture table: a helper must be defined ABOVE the driver's arming point
## or its rows cannot be scheduled (see `_e2e_check_armed`). Its CALL SITE did not move.
check_ra_const_fold() {
  src="$E2E_TEST/ra_const_fold.al"
  asm="$T/e2e_ra_const_fold.s"
  out="$T/e2e_ra_const_fold.out"
  fallback="$T/e2e_ra_const_fold_fallback.out"
  "$CC" "$src" > "$asm" 2>/dev/null || { echo "FAIL ra_const_fold: emit"; fail=1; return; }
  if grep -Eq '^[[:space:]]*(andq|orq|xorq) ' "$asm"; then
    echo "FAIL ra_const_fold: immediate bitwise op survived scalar-IR folding"; fail=1; return
  fi
  ## The shared-IR selection folds a literal-only `& | ^` too (Types §2.3, #1611): the x86_64 flip
  ## (#980) makes this the default emission.
  "$CC" x86-ir "$src" > "$asm" 2>/dev/null || { echo "FAIL ra_const_fold: x86-ir emit"; fail=1; return; }
  if grep -Eq '^[[:space:]]*(andq|orq|xorq) ' "$asm"; then
    echo "FAIL ra_const_fold: immediate bitwise op survived the shared-IR selection (x86-ir)"; fail=1; return
  fi
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL ra_const_fold: build"; fail=1; return; }
  _e2e_exec "$out" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "ra_const_fold" "$got"; then return; fi
  if [ "$got" != 42 ]; then echo "FAIL ra_const_fold: got $got want 42"; fail=1; return; fi
  ALATYR_RA=0 "$CC" -o "$fallback" "$src" >/dev/null 2>&1 || { echo "FAIL ra_const_fold: fallback build"; fail=1; return; }
  _e2e_exec "$fallback" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "ra_const_fold(fallback)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   ra_const_fold: folded GAS + fallback 42"; else echo "FAIL ra_const_fold: fallback got $got want 42"; fail=1; fi
}

## Moved up from the fixture table: a helper must be defined ABOVE the driver's arming point
## or its rows cannot be scheduled (see `_e2e_check_armed`). Its CALL SITE did not move.
check_ra_arith_const_fold() {
  src="$E2E_TEST/ra_arith_const_fold.al"
  asm="$T/e2e_ra_arith_const_fold.s"
  out="$T/e2e_ra_arith_const_fold.out"
  fallback="$T/e2e_ra_arith_const_fold_fallback.out"
  "$CC" "$src" > "$asm" 2>/dev/null || { echo "FAIL ra_arith_const_fold: emit"; fail=1; return; }
  if grep -Eq '^[[:space:]]*(addq|subq) \$2,|^[[:space:]]*imulq \$7,' "$asm"; then
    echo "FAIL ra_arith_const_fold: unchecked immediate arithmetic survived scalar-IR folding"; fail=1; return
  fi
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL ra_arith_const_fold: build"; fail=1; return; }
  _e2e_exec "$out" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "ra_arith_const_fold" "$got"; then return; fi
  if [ "$got" != 42 ]; then echo "FAIL ra_arith_const_fold: got $got want 42"; fail=1; return; fi
  ALATYR_RA=0 "$CC" -o "$fallback" "$src" >/dev/null 2>&1 || { echo "FAIL ra_arith_const_fold: fallback build"; fail=1; return; }
  _e2e_exec "$fallback" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "ra_arith_const_fold(fallback)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   ra_arith_const_fold: add/sub/imul GAS fold + fallback 42"; else echo "FAIL ra_arith_const_fold: fallback got $got want 42"; fail=1; fi
}

## Moved up from the fixture table: a helper must be defined ABOVE the driver's arming point
## or its rows cannot be scheduled (see `_e2e_check_armed`). Its CALL SITE did not move.
check_ra_shift_const_fold() {
  src="$E2E_TEST/ra_shift_const_fold.al"
  asm="$T/e2e_ra_shift_const_fold.s"
  out="$T/e2e_ra_shift_const_fold.out"
  fallback="$T/e2e_ra_shift_const_fold_fallback.out"
  "$CC" "$src" > "$asm" 2>/dev/null || { echo "FAIL ra_shift_const_fold: emit"; fail=1; return; }
  if grep -Eq '^[[:space:]]*(shlq|shrq) ' "$asm"; then
    echo "FAIL ra_shift_const_fold: unchecked immediate shift survived scalar-IR folding"; fail=1; return
  fi
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL ra_shift_const_fold: build"; fail=1; return; }
  _e2e_exec "$out" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "ra_shift_const_fold" "$got"; then return; fi
  if [ "$got" != 42 ]; then echo "FAIL ra_shift_const_fold: got $got want 42"; fail=1; return; fi
  ALATYR_RA=0 "$CC" -o "$fallback" "$src" >/dev/null 2>&1 || { echo "FAIL ra_shift_const_fold: fallback build"; fail=1; return; }
  _e2e_exec "$fallback" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "ra_shift_const_fold(fallback)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   ra_shift_const_fold: logical shift GAS fold + fallback 42"; else echo "FAIL ra_shift_const_fold: fallback got $got want 42"; fail=1; fi
}

## Moved up from the fixture table: a helper must be defined ABOVE the driver's arming point
## or its rows cannot be scheduled (see `_e2e_check_armed`). Its CALL SITE did not move.
check_ra_imm64_widen() {
  src="$E2E_TEST/ra_imm64_widen.al"
  asm="$T/e2e_ra_imm64_widen.s"
  out="$T/e2e_ra_imm64_widen.out"
  fallback="$T/e2e_ra_imm64_widen_fallback.out"
  "$CC" "$src" > "$asm" 2>/dev/null || { echo "FAIL ra_imm64_widen: emit"; fail=1; return; }
  if grep -Eq '^[[:space:]]*(addq|subq|imulq|andq|orq|xorq|cmpq) \$(4294967296|4294967295|2147483648),' "$asm"; then
    echo "FAIL ra_imm64_widen: an out-of-imm32 literal stayed folded into an ALU/compare operand"; fail=1; return
  fi
  if ! grep -Eq '^[[:space:]]*addq \$2147483647,' "$asm"; then
    echo "FAIL ra_imm64_widen: the in-range boundary literal 2^31-1 was needlessly widened"; fail=1; return
  fi
  if ! grep -Eq '^[[:space:]]*andq \$-1,' "$asm"; then
    echo "FAIL ra_imm64_widen: a u64::MAX mask (sign-extends from imm32) was needlessly widened"; fail=1; return
  fi
  "$CC" -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL ra_imm64_widen: build (as rejected the text)"; fail=1; return; }
  _e2e_exec "$out" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "ra_imm64_widen" "$got"; then return; fi
  if [ "$got" != 42 ]; then echo "FAIL ra_imm64_widen: got $got want 42"; fail=1; return; fi
  _e2e_exec "$CC" run "$src" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "ra_imm64_widen(run)" "$got"; then return; fi
  if [ "$got" != 42 ]; then echo "FAIL ra_imm64_widen: alatyr run got $got want 42"; fail=1; return; fi
  ALATYR_RA=0 "$CC" -o "$fallback" "$src" >/dev/null 2>&1 || { echo "FAIL ra_imm64_widen: fallback build"; fail=1; return; }
  _e2e_exec "$fallback" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "ra_imm64_widen(fallback)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   ra_imm64_widen: widened GAS assembles, run == build, fallback 42"; else echo "FAIL ra_imm64_widen: fallback got $got want 42"; fail=1; fi
}

## The named functions of a fixture must be ones the shared-IR x86 selector TOOK (`alatyr x86-ir`, a
## `# ir: selected` marker before the label). A `run` row alone cannot tell: when the builder declines a
## shape, the legacy emitter answers the same value and the row stays green (#1033, #1726).
check_ir_took() { # name, fn...
  local name="$1" src asm sel f
  shift
  src="$E2E_TEST/$name.al"
  [ -f "$src" ] || { echo "MISS $name: no $src"; fail=1; return; }
  asm="$T/e2e_${name}_took.s"
  "$CC" x86-ir "$src" > "$asm" 2>/dev/null || { echo "FAIL $name(ir-took): emit"; fail=1; return; }
  sel="$(awk -v p="${name}__" '/^# ir: selected from the shared IR$/ { s = 1; next } index($0, p) == 1 && /:$/ { if (s) print substr($0, length(p) + 1, length($0) - length(p) - 1); s = 0 }' "$asm" | tr '\n' ' ')"
  for f in "$@"; do
    case " $sel" in *" $f "*) ;; *) echo "FAIL $name(ir-took): $f not selected from the IR (selected: $sel)"; fail=1; return ;; esac
  done
  echo "ok   $name(ir-took): $* selected from the shared IR on x86_64"
}

## #2183 / #1992 — a nested enum payload annotated with a different instance must not be copied into
## the annotated local. The source is generated in this row's private scratch directory, so this is a
## build-only regression with no corpus fixture and no oracle delta. The diagnostic is a legacy #752
## guard, not a `check` rejection; do not turn it into a specification-level `expect: reject` claim.
ir_try_agg_payload_mismatch_test() {
  local d="$T/ir_try_agg_payload_mismatch"
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL ir_try_agg_payload_mismatch: scratch"; fail=1; return; }
  printf '%s\n' \
    'pick := fn() -> Option(Option(u64)) {' \
    '  m : u64 = 18446744073709551615' \
    '  Option(Option(u64)).Some(Option(u64).Some(m))' \
    '}' \
    'bad := fn() -> Option(u64) {' \
    '  p : Option(i64) = pick()?' \
    '  match p {' \
    '    Some(v) => { if v < 0 { return Option(u64).Some(1) }; Option(u64).Some(42) }' \
    '    None => { Option(u64).Some(99) }' \
    '  }' \
    '}' \
    'main := fn() -> u64 {' \
    '  match bad() { Some(v) => v; None => 100 }' \
    '}' > "$d/nested_option_mismatch.al"
  local E2E_TEST="$d"
  build_reject_has nested_option_mismatch "multi-word Ok payload"
}

## The same imm32 boundary on the shared-IR selector (`alatyr x86-ir`, #1073). The legacy assertions above
## never read this path, so they stay green whatever it emits. The boundary helpers must be ones the selector
## TOOK (a `# ir: selected` marker before their label): a helper the selector declines is emitted the legacy
## way and would satisfy the greps without the IR path being measured at all.
check_ra_imm64_widen_ir() {
  src="$E2E_TEST/ra_imm64_widen.al"
  asm="$T/e2e_ra_imm64_widen_ir.s"
  out="$T/e2e_ra_imm64_widen_ir.out"
  "$CC" x86-ir "$src" > "$asm" 2>/dev/null || { echo "FAIL ra_imm64_widen(x86-ir): emit"; fail=1; return; }
  local sel
  sel="$(awk '/^# ir: selected from the shared IR$/ { s = 1; next } /^ra_imm64_widen__[a-z]+:$/ { if (s) print substr($0, 17, length($0) - 17); s = 0 }' "$asm" | tr '\n' ' ')"
  case " $sel" in *" bfit "*) ;; *) echo "FAIL ra_imm64_widen(x86-ir): bfit not selected from the IR (selected: $sel)"; fail=1; return ;; esac
  case " $sel" in *" bneg "*) ;; *) echo "FAIL ra_imm64_widen(x86-ir): bneg not selected from the IR (selected: $sel)"; fail=1; return ;; esac
  if grep -Eq '^[[:space:]]*(addq|subq|imulq|andq|orq|xorq|cmpq) \$(4294967296|4294967295|2147483648),' "$asm"; then
    echo "FAIL ra_imm64_widen(x86-ir): an out-of-imm32 literal was folded into an ALU/compare operand"; fail=1; return
  fi
  if ! grep -Eq '^[[:space:]]*addq \$2147483647,' "$asm"; then
    echo "FAIL ra_imm64_widen(x86-ir): the in-range boundary literal 2^31-1 was not folded"; fail=1; return
  fi
  if ! grep -Eq '^[[:space:]]*andq \$-1,' "$asm"; then
    echo "FAIL ra_imm64_widen(x86-ir): the u64::MAX mask (imm32 -1) was not folded"; fail=1; return
  fi
  "$CC" x86-ir -o "$out" "$src" >/dev/null 2>&1 || { echo "FAIL ra_imm64_widen(x86-ir): build (as rejected the text)"; fail=1; return; }
  _e2e_exec "$out" >/dev/null 2>&1; got=$?
  if _e2e_runtime_failure "ra_imm64_widen(x86-ir)" "$got"; then return; fi
  if [ "$got" = 42 ]; then echo "ok   ra_imm64_widen(x86-ir): imm32 folded on the IR path, wider literals materialized, 42"; else echo "FAIL ra_imm64_widen(x86-ir): got $got want 42"; fail=1; fi
}

# An external test SCRIPT that belongs to this suite (`scripts/<name>.sh`, driven with `ALATYR=$CC`).
# These were four inline `if … fi` blocks; as a helper they become ordinary ROWS, which is what lets
# them be SCHEDULED — `ext_test env_size_test` is the single most expensive row in the gate (measured
# 83 s: 8 serial in-place self-builds inside scripts/env_size_test.sh, ~10.2 s each), so leaving it
# unschedulable set the floor for the whole suite. Its whole-script duration is intentionally not
# passed through the per-target runtime deadline below.
# The script's own output is replayed VERBATIM either way: its `ok …`/`FAIL …` lines are assertions in
# their own right and belong in this log. The old blocks discarded nothing on success but collapsed a
# failure to the single word `FAIL <name>`, which is how "FAIL env_size_test" became the entire public
# record of a failure whose cause was several lines further down.
## THE EXTERNAL-SCRIPT VERDICT (issue #600). An `ext_test` row hands its whole verdict to another
## script, so that script's own decider — `flunk` in `scripts/env_size_test.sh`, 151 inline
## `fail=1` sites and one `exit "$fail"` in `scripts/package_cli_test.sh` — is the only thing
## between a failure and a green row. Measured on the parent: with `package_cli_test.sh`'s single
## `exit "$fail"` turned into `exit 0`, `ext_test` read the status alone and e2e printed
## `*** e2e: all green ***` with the line `FAIL noarg_help: …` sitting in its own output, replayed
## by this very function and counted into `assertions=`.
##
## So the status is no longer the only reading: a script whose OUTPUT accuses something while its
## STATUS says fine is a disagreement, and a disagreement is a failure. That is cheap here and
## covers every external script at once, including the ones whose deciders this issue does not
## reach. Returns 0 only when both readings agree that the row passed.
_ext_verdict() { # name, status, log
  local _ev_name="$1" _ev_rc="$2" _ev_log="$3" _ev_n
  if [ "$_ev_rc" != 0 ]; then
    echo "FAIL $_ev_name(ext): exit $_ev_rc"
    return 1
  fi
  _ev_n="$(grep -c '^FAIL ' "$_ev_log" 2>/dev/null || true)"
  case "${_ev_n:-0}" in
    ''|0) ;;
    *)
      echo "FAIL $_ev_name(ext): exit 0, but its own output holds ${_ev_n} FAIL line(s) — the script's"
      echo "     verdict and its exit status disagree. A status is all this row can otherwise read,"
      echo "     so an external script that stops turning its own findings into a non-zero exit"
      echo "     would be invisible here (issue #600)."
      return 1
      ;;
  esac
  echo "ok   $_ev_name(ext): exit 0"
  return 0
}

ext_test() { # name [argument] — the argument, when given, is the script's one argument (#2073)
  script="$ROOT/scripts/$1.sh"
  [ -f "$script" ] || { echo "MISS $1(ext): no $script"; fail=1; return; }
  log="$T/ext_$1${2:+_$2}.log"
  ALATYR="$CC" bash "$script" ${2:+"$2"} > "$log" 2>&1 < /dev/null
  got=$?
  cat "$log"
  _ext_verdict "$1${2:+ $2}" "$got" "$log" || fail=1
}

## Issue #297 / Comptime §§8.2–9.1 + Tooling §5 — the lower's unsupported comptime-if fold must
## retain the condition's source location after the driver concatenates several files. The helper
## generates a private package so it exercises the file-backed `compile_files_mode` without adding
## corpus rows; the reject is in the first user module and has leading lines so a global-buffer line
## count would be observably wrong. The needle is kept here, not in the generated source, so an old
## compiler cannot pass by echoing its own assertion text. The enum-valued binding is intentionally
## outside issue #268's bounded scalar fold; keep the `unchecked` wrapper so this remains the wrapped
## source-location regression rather than weakening the new scalar path.
issue297_codegen_multi_reject_test() {
  local d="$T/issue297_codegen_multi"
  rm -rf "$d"
  mkdir -p "$d/src" || { echo "FAIL issue297_codegen_multi: scratch"; fail=1; return; }
  printf '%s\n' \
    'app := Package(' \
    '  version = "0.1.0",' \
    '  source_dir = "src",' \
    '  target_dir = "target",' \
    '  targets = [' \
    '    Target(' \
    '      arch = Arch.x86_64,' \
    '      os = Os.linux,' \
    '      env = Env.gnu,' \
    '      container = Container.elf,' \
    '      entry = "_start",' \
    '      output = "issue297-codegen",' \
    '    ),' \
    '  ],' \
    ')' > "$d/package.al"
  printf '%s\n' \
    '## Leading lines make a shared-buffer line count observably wrong.' \
    'E := enum { Zero, One }' \
    '' \
    '' \
    'pub reject_here := fn() -> u64 {' \
    '  mut x : u64 = 5' \
    '  comptime v : E = E.One' \
    '  comptime if unchecked (v == E.One) { x = 30 } else { x = 70 }' \
    '  return x' \
    '}' > "$d/src/helper.al"
  printf '%s\n' \
    'main := fn() -> u64 {' \
    '  return helper::reject_here()' \
    '}' > "$d/src/main.al"

  local needle='codegen: `comptime if` — cannot fold this comptime condition. The lower folds target machine projections, verify.checked, build.<flag>, a module const, an integer comparison, size(T), typeinfo(T).fields/variants.len, a type equality, a `match typeinfo(T)` kind test, resolves(…)/compiles(…), and and/or/not over those. Rejected rather than silently emitting NEITHER branch. at line 8 in helper'
  local err="$T/issue297_codegen_multi.err"
  rm -rf "$d/target"
  ( cd "$d" && "$CC" build package.al > /dev/null 2> "$err" )
  local rc=$?
  local out="$d/target/debug/issue297-codegen"
  if [ "$rc" = 0 ] || [ -e "$out" ] || ! grep -qF "$needle" "$err"; then
    echo "FAIL issue297_codegen_multi: rc=$rc/artifact=$(test -e "$out" && echo yes || echo no)/diagnostic=$(<"$err")"
    fail=1
  else
    echo "ok   issue297_codegen_multi: build rejected with exact located diagnostic in helper"
  fi
}

# ==================================================================================================
# THE DRIVER, part 1 — arm the helpers, then let the table RECORD itself.
#
# Everything from here to the fixture table is machinery; the table itself is untouched data.
# ==================================================================================================

E2E_PHASE=record
E2E_N=0
declare -a E2E_ROW=()

## The single indirection every armed helper goes through. In `record` it appends the row's own
## command line to `E2E_ROW` (`printf %q`, so an argument like `'(export "x"'` survives the round
## trip). In `run` it calls the CLONE, which is why a helper that calls another helper still works.
_dispatch() {
  local kind="$1"; shift
  if [ "$E2E_PHASE" = record ]; then
    E2E_N=$((E2E_N+1))
    printf -v "E2E_ROW[$E2E_N]" '%q ' "$kind" "$@"
  else
    "t_$kind" "$@"
  fi
}

## Clone every helper `f` to `t_f` and replace `f` with a recording stub. `declare -f` is bash's own
## serialisation of a function — re-`eval`ing it is exactly what `export -f` does — so the clone is
## not a textual approximation of the helper, it IS the helper.
## Issue #324 / Types §6.4 + I11 — direct nested fixed-array parameters are fenced before their
## parser-corrupted ABI can reach any backend. Generate these private cases so the refusal matrix does
## not add oracle rows; every negative case is read-only, while the separate one-dimensional control
## proves ordinary array-parameter addressing remains supported on the existing x86 surface.
issue324_nested_array_param_test() {
  local d="$T/issue324_nested_array_param"
  mkdir -p "$d"
  local E2E_TEST="$d"

  write_case() { # name, element type, inner length, outer length, literal, expected element
    local name="$1" typ="$2" inner="$3" outer="$4" values="$5" expected="$6"
    printf '%s\n' \
      '## This read-only case keeps every stored element distinct.' \
      '## The caller supplies both indexes so the old accepted shape has a concrete wrong-value witness.' \
      "read2 := fn(xs : [[$typ; $inner]; $outer], i : u64, j : u64) -> u64 {" \
      '  return u64(xs[i][j])' \
      '}' \
      '' \
      'main := fn() -> u64 {' \
      "  if read2($values, 1, 0) != $expected { return 1 }" \
      '  42' \
      '}' > "$d/$name.al"
  }

  write_case issue324_nested_u8 u8 2 2 '[[11, 12], [21, 22]]' 21
  write_case issue324_nested_u16 u16 2 2 '[[11, 12], [21, 22]]' 21
  write_case issue324_nested_u64 u64 2 2 '[[11, 12], [21, 22]]' 21
  write_case issue324_nested_nonsquare u16 3 2 '[[11, 12, 13], [21, 22, 23]]' 21
  for name in issue324_nested_u8 issue324_nested_u16 issue324_nested_u64 issue324_nested_nonsquare; do
    check_build_located "$name" 3 "nested fixed-array parameter"
    emit_reject_has wat "$name" "nested fixed-array parameter"
    emit_reject_has aarch64 "$name" "nested fixed-array parameter"
    emit_reject_has riscv64 "$name" "nested fixed-array parameter"
  done

  printf '%s\n' \
    '## A one-dimensional array parameter remains a supported control.' \
    'read1 := fn(xs : [u64; 3], i : u64) -> u64 {' \
    '  return xs[i]' \
    '}' \
    '' \
    'main := fn() -> u64 {' \
    '  if read1([11, 22, 42], 2) != 42 { return 1 }' \
    '  42' \
    '}' > "$d/issue324_array_1d_control.al"
  ## The one-dimensional fixed-array parameter control is an x86 control, matching the existing
  ## fixed_array_byte_param row; non-x86 parameter ABI support is a separate pre-existing boundary.
  run_x86 issue324_array_1d_control 42
}

## Issue #1212 — two refusals of a VALID program, each located. Both are implementation limits, not
## spec claims: the direct `match` on a generic call is #1246, the result wider than seven words is
## #1324. So the programs are generated here and add no corpus fixture. A fixture would have to state
## `## expect: run N`, and the `build_reject_has` row that asserts the refusal would contradict it
## (#1126 S3 has no outcome-free refusal verb yet: #1358). Each case needs two needles: the reason,
## which is not in the generated source, and the source line the refusal prints to locate itself.
issue1212_located_refusals_test() {
  local d="$T/issue1212_located_refusals" n src out err got
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue1212_located_refusals: scratch"; fail=1; return; }
  ## (1) the direct `match` on `vec::get(S3, …)`: located under the call's line, and the message names
  ## the construct it refuses (it used to name `.map(f)`, which this program does not contain)
  printf '%s\n' \
    'S := struct { a : u64, b : u64, c : u64 }' \
    'main := fn() -> u64 {' \
    '  match std::os::arena(65536) {' \
    '    Ok(osa) => {' \
    '      mut ar := std::os::region(ptr(osa))' \
    '      mut v := alloc::vec::with_capacity(S, ptr(mut ar), 4)' \
    '      r := alloc::vec::push(S, v, S(a = 1, b = 2, c = 3))' \
    '      match alloc::vec::get(S, ptr(v), 0) {' \
    '        Some(s) => { s.c }' \
    '        None => { 0 }' \
    '      }' \
    '    }' \
    '    Err(_) => { 1 }' \
    '  }' \
    '}' > "$d/direct_match.al"
  ## (2) `vec::get(S7, …)`: the payload of `Option(T).Some(deref(elem))` is seven words, past the six
  ## payload registers. NON-VACUOUS: at `bf21bc6c` the reason came alone, with no line; on main
  ## `d09e472b` the program builds and returns 18 for 42.
  printf '%s\n' \
    'S7 := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64 }' \
    'main := fn() -> u64 {' \
    '  match std::os::arena(65536) {' \
    '    Ok(osa) => {' \
    '      mut ar := std::os::region(ptr(osa))' \
    '      mut v := alloc::vec::with_capacity(S7, ptr(mut ar), 4)' \
    '      r := alloc::vec::push(S7, v, S7(a = 1, b = 2, c = 3, d = 4, e = 5, f = 6, g = 42))' \
    '      o := alloc::vec::get(S7, ptr(v), 0)' \
    '      match o {' \
    '        Some(s) => { s.g }' \
    '        None => { 0 }' \
    '      }' \
    '    }' \
    '    Err(_) => { 1 }' \
    '  }' \
    '}' > "$d/wide_payload.al"
  for n in direct_match wide_payload; do
    src="$d/$n.al"; out="$d/$n.out"; err="$d/$n.err"
    "$CC" -o "$out" "$src" >/dev/null 2>"$err"; got=$?
    if [ "$got" = 0 ]; then echo "FAIL issue1212_located_refusals($n): build succeeded, want a located reject"; fail=1; continue; fi
    if [ -e "$out" ]; then echo "FAIL issue1212_located_refusals($n): rejected but left an output artifact"; fail=1; continue; fi
    case "$n" in
      direct_match)
        grep -qF 'a direct `match` on a generic call whose result enum carries a multi-word payload' "$err" &&
          grep -qF 'match alloc::vec::get(S, ptr(v), 0) {' "$err" ;;
      wide_payload)
        grep -qF 'struct payload wider than 6 words' "$err" &&
          grep -qF 'Option(T).Some(deref(elem))' "$err" ;;
    esac
    if [ $? = 0 ]; then echo "ok   issue1212_located_refusals($n): refused, located"
    else echo "FAIL issue1212_located_refusals($n): rc=$got but the reason or its source line is missing"; fail=1; fi
  done
}

## Issue #1809 — a whole fixed array copied out of a pointer, `v : [T; N] = deref(p)` or `v = deref(p)`,
## is copied on x86_64 for a byte or word integer element (test/issue1809_deref_whole_array.al); any
## other element is refused there, located, rather than moved one word (the parent's answer). Both are
## VALID programs, so they are generated here and add no corpus fixture (see #1212 above). A struct
## element waits on a per-field copy; a `u16` element on the Types §6.4 stride of `[u16; N]` (#1559).
## A length written as a named constant or a constant expression (`[u64; K]`, `[u64; 1 + 1]`) is refused
## too until the copy evaluates it (#1833): the parent answered garbage and 41 where 42 is due. A
## reassigned array local declared without `: [T; N]` (`mut v := [u64(0), u64(0)]`) has no element type
## or count to read and is refused (the parent moved one word: 40 and 0 where 42 is due), and so is a
## reassignment whose declaration in effect cannot be told apart from a same-named lambda parameter
## (#1844 tracks copying both), including one written on its own line of a parameter list. A
## `[u64; 2]` local that reuses the frame slot of an earlier, out-of-scope `[u8; 16]` of the same name is
## refused too, rather than copied into a block laid out for the other array (#1847; it answered 2).
## A declaration with a `#` comment between its name and its `:` is not read past the comment (#1859):
## a reassignment of it is refused (the parent's one-word store was right there, 42), and so is such a
## declaration of an array whose value is the `deref` (it reserved no array and moved one word: the
## round-8 review's z07b, this row, gave 40 on head and parent alike), also when the array type carries a
## prefix attribute (`@align(16) [u64; 2]`, round-10 probe a01: 40).
## A byte array declared with a prefix attribute and a literal, `mut z : @align(8) [u8; 3] = [0, 0, 0]`,
## has a frame block laid out otherwise, so `z = deref(b)` is refused under #1847 (round-10 probe a30: 20).
issue1809_deref_arr_refusals_test() {
  local d="$T/issue1809_deref_arr_refusals" n src out err got
  rm -rf "$d"
  mkdir -p "$d" || { echo "FAIL issue1809_deref_arr_refusals: scratch"; fail=1; return; }
  printf '%s\n' \
    'P := struct { a : u64, b : u64 }' \
    'rd := fn(h : usize) -> u64 {' \
    '  p : ptr([P; 2]) = unchecked bitcast(ptr([P; 2]), h)' \
    '  v : [P; 2] = deref(p)' \
    '  v[1].b' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut arr : [P; 2] = [P(a = 1, b = 2), P(a = 3, b = 42)]' \
    '  rd(unchecked bitcast(usize, ptr(arr)))' \
    '}' > "$d/struct_elem.al"
  printf '%s\n' \
    'rd := fn(h : usize) -> u64 {' \
    '  p : ptr([u16; 2]) = unchecked bitcast(ptr([u16; 2]), h)' \
    '  mut v : [u16; 2] = [0, 0]' \
    '  v = deref(p)' \
    '  u64(v[1])' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut w : u64 = 2752513' \
    '  rd(unchecked bitcast(usize, ptr(w)))' \
    '}' > "$d/narrow_reassign.al"
  printf '%s\n' \
    'K := 2' \
    'rd := fn(h : usize) -> u64 {' \
    '  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)' \
    '  v : [u64; K] = deref(p)' \
    '  v[0] + v[1]' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut arr : [u64; 2] = [40, 2]' \
    '  rd(unchecked bitcast(usize, ptr(arr)))' \
    '}' > "$d/named_len.al"
  printf '%s\n' \
    'K := 2' \
    'rd := fn(h : usize) -> u64 {' \
    '  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)' \
    '  mut v : [u64; K] = [0, 0]' \
    '  v = deref(p)' \
    '  v[0] + v[1]' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut arr : [u64; 2] = [40, 2]' \
    '  rd(unchecked bitcast(usize, ptr(arr)))' \
    '}' > "$d/named_len_reassign.al"
  printf '%s\n' \
    'rd := fn(h : usize) -> u64 {' \
    '  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)' \
    '  v : [u64; 1 + 1] = deref(p)' \
    '  v[0] + v.len' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut arr : [u64; 2] = [40, 2]' \
    '  rd(unchecked bitcast(usize, ptr(arr)))' \
    '}' > "$d/expr_len.al"
  printf '%s\n' \
    'rd := fn(h : usize) -> u64 {' \
    '  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)' \
    '  mut v := [u64(0), u64(0)]' \
    '  v = deref(p)' \
    '  v[0] + v[1]' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut arr : [u64; 2] = [40, 2]' \
    '  rd(unchecked bitcast(usize, ptr(arr)))' \
    '}' > "$d/inferred_reassign.al"
  printf '%s\n' \
    'rd := fn(h : usize) -> u64 {' \
    '  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)' \
    '  mut v : [u64; 2] = [0, 0]' \
    '  f := fn(v : u64) -> u64 { v }' \
    '  v = deref(p)' \
    '  v[0] + v[1] + f(0)' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut arr : [u64; 2] = [40, 2]' \
    '  rd(unchecked bitcast(usize, ptr(arr)))' \
    '}' > "$d/decl_unknown.al"
  printf '%s\n' \
    'rd := fn(h : usize) -> u64 {' \
    '  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)' \
    '  mut v := [u64(0), u64(0)]' \
    '  v[0] = 1' \
    '  v = deref(p)' \
    '  v[1] * 21' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut arr : [u64; 2] = [40, 2]' \
    '  rd(unchecked bitcast(usize, ptr(arr)))' \
    '}' > "$d/inferred_reassign_idx.al"
  printf '%s\n' \
    'rd := fn(h : usize) -> u64 {' \
    '  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)' \
    '  mut v : [u64; 2] = [0, 0]' \
    '  f := fn(' \
    '    v : u64' \
    '  ) -> u64 { v + 1 }' \
    '  v = deref(p)' \
    '  v[0] + v[1] + f(0) - 1' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut a : [u64; 2] = [40, 2]' \
    '  rd(unchecked bitcast(usize, ptr(a)))' \
    '}' > "$d/decl_unknown_param_line.al"
  printf '%s\n' \
    'rd := fn(h : usize) -> u64 {' \
    '  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)' \
    '  mut v : [u64; 2] = [0, 0]' \
    '  add := fn(k : u64,' \
    '    v : u64) -> u64 { k + v }' \
    '  v = deref(p)' \
    '  v[0] + v[1] + add(0, 0)' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut a : [u64; 2] = [40, 2]' \
    '  rd(unchecked bitcast(usize, ptr(a)))' \
    '}' > "$d/decl_unknown_param_list.al"
  printf '%s\n' \
    'rd := fn(h : usize) -> u64 {' \
    '  mut r : u64 = 0' \
    '  for i in 0..1 {' \
    '    mut v : [u8; 16] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]' \
    '    r = u64(v[15])' \
    '  }' \
    '  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)' \
    '  mut v : [u64; 2] = [0, 0]' \
    '  v = deref(p)' \
    '  v[0] + v[1] + r' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut a : [u64; 2] = [40, 2]' \
    '  rd(unchecked bitcast(usize, ptr(a)))' \
    '}' > "$d/shared_slot.al"
  printf '%s\n' \
    'rd := fn(hq : usize) -> u64 {' \
    '  q : ptr(u64) = unchecked bitcast(ptr(u64), hq)' \
    '  mut v : [u8; 8] = [0, 0, 0, 0, 0, 0, 0, 0]' \
    '  mut r : u64 = 0' \
    '  if hq != 0 {' \
    '    mut v # the scalar' \
    '      : u64 = 0' \
    '    v = deref(q)' \
    '    r = (v % 4294967296) + (v / 4294967296)' \
    '  }' \
    '  r + u64(v[0])' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut wq : u64 = 8589934632' \
    '  rd(unchecked bitcast(usize, ptr(wq)))' \
    '}' > "$d/decl_comment_colon.al"
  printf '%s\n' \
    'rd := fn(h : usize) -> u64 {' \
    '  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)' \
    '  v # the copy' \
    '    : [u64; 2] = deref(p)' \
    '  v.len + 40' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut arr : [u64; 2] = [40, 2]' \
    '  rd(unchecked bitcast(usize, ptr(arr)))' \
    '}' > "$d/decl_comment_colon_decl.al"
  printf '%s\n' \
    'rd := fn(h : usize) -> u64 {' \
    '  p : ptr([u64; 2]) = unchecked bitcast(ptr([u64; 2]), h)' \
    '  v # the copy' \
    '    : @align(16) [u64; 2] = deref(p)' \
    '  v.len + 40' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut arr : [u64; 2] = [40, 2]' \
    '  rd(unchecked bitcast(usize, ptr(arr)))' \
    '}' > "$d/decl_comment_colon_attr.al"
  printf '%s\n' \
    'rd := fn(h : usize) -> u64 {' \
    '  b : ptr([u8; 3]) = unchecked bitcast(ptr([u8; 3]), h)' \
    '  mut z : @align(8) [u8; 3] = [0, 0, 0]' \
    '  z = deref(b)' \
    '  u64(z[0]) + u64(z[1]) + u64(z[2])' \
    '}' \
    'main := fn() -> u64 {' \
    '  mut w : u64 = 1115412' \
    '  rd(unchecked bitcast(usize, ptr(w)))' \
    '}' > "$d/attr_byte_reassign.al"
  for n in struct_elem narrow_reassign named_len named_len_reassign expr_len inferred_reassign inferred_reassign_idx decl_unknown decl_unknown_param_line decl_unknown_param_list shared_slot attr_byte_reassign; do
    src="$d/$n.al"; out="$d/$n.out"; err="$d/$n.err"
    "$CC" -o "$out" "$src" >/dev/null 2>"$err"; got=$?
    if [ "$got" = 0 ]; then echo "FAIL issue1809_deref_arr_refusals($n): build succeeded, want a located reject"; fail=1; continue; fi
    if [ -e "$out" ]; then echo "FAIL issue1809_deref_arr_refusals($n): rejected but left an output artifact"; fail=1; continue; fi
    case "$n" in
      struct_elem) grep -qF 'a fixed array copied out of a pointer' "$err" && grep -qF 'v : [P; 2] = deref(p)' "$err" ;;
      narrow_reassign) grep -qF 'a fixed array copied out of a pointer' "$err" && grep -qF 'v = deref(p)' "$err" ;;
      named_len) grep -qF 'needs its length' "$err" && grep -qF 'v : [u64; K] = deref(p)' "$err" ;;
      named_len_reassign) grep -qF 'needs its length' "$err" && grep -qF 'v = deref(p)' "$err" ;;
      expr_len) grep -qF 'needs its length' "$err" && grep -qF 'v : [u64; 1 + 1] = deref(p)' "$err" ;;
      inferred_reassign) grep -qF 'into a local declared without a type' "$err" && grep -qF 'v = deref(p)' "$err" ;;
      inferred_reassign_idx) grep -qF 'into a local declared without a type' "$err" && grep -qF 'v = deref(p)' "$err" ;;
      decl_unknown) grep -qF 'could not identify it with certainty' "$err" && grep -qF 'v = deref(p)' "$err" ;;
      decl_unknown_param_line|decl_unknown_param_list) grep -qF 'could not identify it with certainty' "$err" && grep -qF 'v = deref(p)' "$err" ;;
      attr_byte_reassign) grep -qF 'laid out at another element tier or length' "$err" && grep -qF 'z = deref(b)' "$err" ;;
      shared_slot) grep -qF 'shares its frame slot with an earlier array' "$err" && grep -qF 'v = deref(p)' "$err" ;;
    esac
    if [ $? = 0 ]; then echo "ok   issue1809_deref_arr_refusals($n): refused, located"
    else echo "FAIL issue1809_deref_arr_refusals($n): rc=$got but the reason or its source line is missing"; fail=1; fi
  done
  # comment-before-colon cases now compile successfully (#1859 fix):
  for n in decl_comment_colon decl_comment_colon_decl decl_comment_colon_attr; do
    src="$d/$n.al"; out="$d/$n.out"
    "$CC" -o "$out" "$src" >/dev/null 2>&1
    if [ $? != 0 ]; then echo "FAIL issue1809_deref_arr_refusals($n): build failed, want exit 42 after #1859 fix"; fail=1; continue; fi
    "$out"; got=$?
    if [ "$got" = 42 ]; then echo "ok   issue1809_deref_arr_refusals($n): runs, exit 42 (#1859)"
    else echo "FAIL issue1809_deref_arr_refusals($n): got $got, want 42"; fail=1; fi
  done
}

issue1663_unemitted_place_shapes_test() {
  d="$T/issue1663_unemitted"; mkdir -p "$d"
  cat > "$d/elem_arg.al" <<'EOF'
put := fn(in out x : u64) { x = x + 10 }
main := fn() -> u8 {
  mut a : [u64; 3] = [1, 0, 0]
  put(a[0])
  u8(a[0] + 12)
}
EOF
  cat > "$d/global_out.al" <<'EOF'
mut g : u64 = 0
give := fn(out y : u64) { y = 10 }
main := fn() -> u8 {
  give(g)
  u8(g + 12)
}
EOF
  bad=0
  for n in elem_arg global_out; do
    "$CC" check "$d/$n.al" >"$d/$n.ck" 2>&1; rc=$?
    if [ "$rc" = 0 ]; then echo "ok   issue1663_unemitted/$n: check accepts the writable place"
    else echo "FAIL issue1663_unemitted/$n: check rc=$rc $(head -c 120 "$d/$n.ck")"; bad=1; fi
  done
  [ "$bad" = 0 ] || fail=1
}

## IR-35 (#980): the `bitcast` crossing between a pointer and a register-width integer, in either
## direction, is `OpBits` at the width the two types share (Types §4.2 `reinterpret`, §4.4 "in either
## direction", Memory §4.5, ABI §6 one integer register class). `ir_bitcast_ptr_usize` round-trips an
## address through the crossing and back and returns only a count, so it is stable under ASLR.
## The four shapes the builder must REFUSE are generated here rather than kept as corpus fixtures: two
## are ill-formed (Types §4.4: `bitcast` "requires equal bit-width"; that `check` still accepts them is
## #1747), one is ill-formed for want of an `unchecked` grant (Memory §4.5; accepted by `check`, #1780),
## and one, a float against a pointer, is a shape the specification does not decide, so no fixture may
## state a run value for any of them. Each must never be `Built`: either `check` refuses the
## program (once #1747 is fixed) or the builder answers `NotYet(expr Bitcast, ...)` located at the
## `bitcast` itself. The emit path erases an identity-class `bitcast` (a word scalar or `ptr(<scalar>)`
## target) into its operand at every emit entry (`ast::bitcast_identity_erase`, #529) while sema's record
## stays the target's; `ir::select_input` puts the nodes back for the build (#1781), so
## `ir_bitcast_ptr_usize`'s `cross` and `issue1781_erased_bitcast_emit`'s `nested` and `peek` are built
## there as under `alatyr ir`. A `ptr(<user type>)` target is never erased (`ir_bitcast_ptr_user`'s
## `get`). The helper asserts that each of the four backends selects all four functions.
check_ir_bitcast_ptr() {
  local rep rc bad=0 d="$T/ir_bitcast_ptr"
  rm -rf "$d"; mkdir -p "$d" || { echo "FAIL ir #980 ptr<->integer bitcast: scratch"; fail=1; return; }
  rep="$d/usize.out"
  "$CC" ir "$E2E_TEST/ir_bitcast_ptr_usize.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" != 0 ] || ! grep -q '^fn ir_bitcast_ptr_usize::cross Built$' "$rep" \
     || ! grep -q '^fn ir_bitcast_ptr_usize::main Built$' "$rep" || ! grep -q 'verify_failed=0$' "$rep"; then
    echo "FAIL ir #980 ptr<->usize built: rc=$rc"; grep -E '^fn |^ir:' "$rep" | head -4 | sed 's/^/     /'; bad=1
  fi
  ## line 1 of each generated source holds the `bitcast` the refusal must name
  printf '%s\n' 'narrow := fn(p : ptr(u64)) -> u32 { unchecked bitcast(u32, p) }' \
    'main := fn() -> u64 { x : u64 = 1000; w := narrow(ptr(x)); if w == 0 { return 41 }; 42 }' > "$d/bc_narrow.al"
  printf '%s\n' 'wide := fn(a : u64) -> u32 { unchecked bitcast(u32, a) }' \
    'main := fn() -> u64 { w := wide(7); if w == 7 { return 42 }; 1 }' > "$d/bc_wide.al"
  ## (the float stays inside an integer function: a float signature would be refused before the bitcast)
  printf '%s\n' 'pf := fn(p : ptr(u64)) -> u64 { unchecked bitcast(f64, p); 42 }' \
    'main := fn() -> u64 { x : u64 = 1000; pf(ptr(x)) }' > "$d/bc_pf.al"
  ## Memory §4.5: outside an `unchecked` grant the crossing is ill-formed. `check` refuses it (#1780); the
  ## builder keeps its own refusal, should it be handed one.
  printf '%s\n' 'ng := fn(p : ptr(u64)) -> u64 { bitcast(usize, p) + 39 }' \
    'main := fn() -> u64 { x : u64 = 1000; ng(ptr(x)) }' > "$d/bc_ng.al"
  ## ...and a block grant covers every crossing inside its block (Memory §4.5), so this one is built.
  printf '%s\n' 'bg := fn(p : ptr(u64)) -> u64 { mut n : u64 = 1; unchecked { a := bitcast(usize, p); if a != 0 { n = 42 } }; n }' \
    'main := fn() -> u64 { x : u64 = 1000; bg(ptr(x)) }' > "$d/bc_bg.al"
  rep="$d/bc_bg.out"
  "$CC" ir "$d/bc_bg.al" > "$rep" 2>/dev/null; rc=$?
  if [ "$rc" != 0 ] || ! grep -q '^fn bc_bg::bg Built$' "$rep" || ! grep -q 'verify_failed=0$' "$rep"; then
    echo "FAIL ir #980 block-granted crossing built: rc=$rc"; grep -E '^fn |^ir:' "$rep" | head -3 | sed 's/^/     /'; bad=1
  fi
  for spec in "bc_narrow|narrow" "bc_wide|wide" "bc_pf|pf" "bc_ng|ng"; do
    local stem="${spec%%|*}" fn="${spec##*|}"
    rep="$d/$stem.out"
    "$CC" ir "$d/$stem.al" > "$rep" 2>/dev/null; rc=$?
    if [ "$rc" = 0 ] && ! grep -qE "^fn ${stem}::${fn} NotYet\(expr Bitcast, .*${stem}\.al:1:[0-9]+\)$" "$rep"; then
      echo "FAIL ir #980 ${stem}::${fn} must refuse at the bitcast: rc=$rc"; grep -E '^fn ' "$rep" | head -3 | sed 's/^/     /'; bad=1
    fi
  done
  ## Every backend must TAKE each of these from the shared IR, so its `bits` reaches each selector:
  ## `get` fabricates a `ptr(S)` (a target the emit path keeps), the other three hold identity-class
  ## crossings the emit entry erased (#1781).
  local v asm spec stem fn
  for spec in "ir_bitcast_ptr_user|get" "ir_bitcast_ptr_usize|cross" "issue1781_erased_bitcast_emit|nested" \
      "issue1781_erased_bitcast_emit|peek"; do
    stem="${spec%%|*}"; fn="${spec##*|}"
    for v in x86-ir aarch64 riscv64 wat; do
      asm="$d/$stem.$fn.$v"
      "$CC" "$v" "$E2E_TEST/$stem.al" > "$asm" 2>/dev/null; rc=$?
      if [ "$rc" != 0 ] || ! awk -v fn="$fn" '/ir: selected from the shared IR/ { s = 1; next }
          s && /^[[:space:]]*\.(globl|global|type|p2align|align)/ { next }
          s { if ($0 ~ ("(^|__|[$])" fn "([: ]|$)")) f = 1; s = 0 } END { exit !f }' "$asm"; then
        echo "FAIL ir #980 $stem::$fn not selected from the shared IR on $v: rc=$rc"; bad=1
      fi
    done
  done
  if [ "$bad" = 0 ]; then echo "ok   ir #980 ptr<->integer bitcast: built under a grant and selected on four backends, erased or kept (#1781); narrow, unequal, float and ungranted shapes are never built"; else fail=1; fi
}

## #1865: two `expr Index` shapes the builder now builds, each a checked read (Types §6.4). A runtime
## index into a module-global word array, `G[i]` (`ir_index_global_rt`), is `bound i, N` + `gep` from
## `addr @G`; the twins select it. x86_64 declines `addr @G` of an array (`sx_addr` takes only a scalar
## cell), so it stays legacy there, as the literal index already did. `bytes(x)[i]` (`ir_index_bytes`)
## indexes `x`'s own `{ptr, len}` pair at the `u8` element; x86_64 selects it (`check_ir_took` below).
## Their `run` / `trap` rows alone cannot tell: the legacy emitters answer the same values.
check_ir_index() {
  local rep rc bad=0 d="$T/ir_index" f v asm
  rm -rf "$d"; mkdir -p "$d" || { echo "FAIL ir #1865 index: scratch"; fail=1; return; }
  rep="$d/global.out"
  "$CC" ir "$E2E_TEST/ir_index_global_rt.al" > "$rep" 2>/dev/null; rc=$?
  for f in g_at h_at top; do
    if [ "$rc" != 0 ] || ! grep -q "^fn ir_index_global_rt::$f Built\$" "$rep"; then
      echo "FAIL ir #1865 ir_index_global_rt::$f built: rc=$rc"; grep -E "^fn ir_index_global_rt::$f " "$rep" | sed 's/^/     /'; bad=1
    fi
  done
  grep -q 'verify_failed=0$' "$rep" || { echo "FAIL ir #1865 ir_index_global_rt verify"; bad=1; }
  rep="$d/bytes.out"
  "$CC" ir "$E2E_TEST/ir_index_bytes.al" > "$rep" 2>/dev/null; rc=$?
  for f in at lit raw mid; do
    if [ "$rc" != 0 ] || ! grep -q "^fn ir_index_bytes::$f Built\$" "$rep"; then
      echo "FAIL ir #1865 ir_index_bytes::$f built: rc=$rc"; grep -E "^fn ir_index_bytes::$f " "$rep" | sed 's/^/     /'; bad=1
    fi
  done
  grep -q 'verify_failed=0$' "$rep" || { echo "FAIL ir #1865 ir_index_bytes verify"; bad=1; }
  for v in aarch64 riscv64 wat; do
    asm="$d/global.$v"
    "$CC" "$v" "$E2E_TEST/ir_index_global_rt.al" > "$asm" 2>/dev/null; rc=$?
    if [ "$rc" != 0 ] || ! awk '/ir: selected from the shared IR/ { s = 1; next }
        s && /^[[:space:]]*\.(globl|global|type|p2align|align)/ { next }
        s { if ($0 ~ /(^|__|[$])g_at([: ]|$)/) f = 1; s = 0 } END { exit !f }' "$asm"; then
      echo "FAIL ir #1865 ir_index_global_rt::g_at not selected from the shared IR on $v: rc=$rc"; bad=1
    fi
  done
  if [ "$bad" = 0 ]; then echo "ok   ir #1865 index: G[i] and bytes(x)[i] built; G[i] selected on the twins"; else fail=1; fi
}
## #2056: the store `G[i] = v` into the same module-global word array (`op13_store_global_cells`). The
## parent refused `put` and `main` at `stmt IndexAssign`; x86_64 still declines `addr @G` of an array, so
## the twins' selection is what shows the IR's store runs.
check_ir_store_global() {
  local rep rc bad=0 d="$T/ir_store_global" f v asm
  rm -rf "$d"; mkdir -p "$d" || { echo "FAIL ir #2056 store global: scratch"; fail=1; return; }
  rep="$d/ir.out"
  "$CC" ir "$E2E_TEST/op13_store_global_cells.al" > "$rep" 2>/dev/null; rc=$?
  for f in put main; do
    if [ "$rc" != 0 ] || ! grep -q "^fn op13_store_global_cells::$f Built\$" "$rep"; then
      echo "FAIL ir #2056 op13_store_global_cells::$f built: rc=$rc"; grep -E "^fn op13_store_global_cells::$f " "$rep" | sed 's/^/     /'; bad=1
    fi
  done
  grep -q 'verify_failed=0$' "$rep" || { echo "FAIL ir #2056 op13_store_global_cells verify"; bad=1; }
  for v in aarch64 riscv64 wat; do
    asm="$d/sel.$v"
    "$CC" "$v" "$E2E_TEST/op13_store_global_cells.al" > "$asm" 2>/dev/null; rc=$?
    if [ "$rc" != 0 ] || ! awk '/ir: selected from the shared IR/ { s = 1; next }
        s && /^[[:space:]]*\.(globl|global|type|p2align|align)/ { next }
        s { if ($0 ~ /(^|__|[$])put([: ]|$)/) f = 1; s = 0 } END { exit !f }' "$asm"; then
      echo "FAIL ir #2056 op13_store_global_cells::put not selected from the shared IR on $v: rc=$rc"; bad=1
    fi
  done
  if [ "$bad" = 0 ]; then echo "ok   ir #2056 store global: G[i] = v built; selected on the twins"; else fail=1; fi
}

_e2e_arm() {
  local f body n=0
  while read -r _ _ f; do
    case "$f" in _*|t_*) continue ;; esac
    body="$(declare -f "$f")"; body="${body#"$f"}"
    eval "t_$f$body"                     || { echo "FAIL: could not clone helper '$f'"; exit 1; }
    eval "$f() { _dispatch $f \"\$@\"; }" || { echo "FAIL: could not arm helper '$f'"; exit 1; }
    n=$((n+1))
  done < <(declare -F)
  E2E_KINDS="$n"
}

## A helper defined BELOW this point is invisible to the driver: its rows would execute inline during
## the table scan instead of being scheduled, so they would run serially, print out of order, and be
## absent from the row count. That is a silent coverage change, so it is a hard failure with an
## explanation. (This is exactly what four `check_ra_*` helpers used to do — their definitions sat in
## the middle of the table; the definitions moved up here, their call sites did not move at all.)
_e2e_check_armed() {
  local f miss=""
  while read -r _ _ f; do
    case "$f" in _*|t_*) continue ;; esac
    declare -F "t_$f" >/dev/null 2>&1 || miss="$miss $f"
  done < <(declare -F)
  [ -z "$miss" ] && return 0
  echo "FAIL: helper(s) defined below the driver's arming point:$miss"
  echo "     A helper must be defined in the HELPERS region, above \`_e2e_arm\`. Move the definition"
  echo "     up; its call sites in the fixture table can stay exactly where they are."
  return 1
}

_e2e_arm

# ==================================================================================================
# THE FIXTURE TABLE — one row per assertion. Append rows here; nothing below needs to change.
# ==================================================================================================
run smoke 42
## Grammar §2.5: `#` (single-hash) is a line comment, `##` a doc-comment. The self-host
## lexer must skip BOTH — a lone `#` must not fall through as an unrecognized token.
run single_hash_comment 44
run module_const 42
run module_str_const 42
run module_struct_const 42
run module_struct_copy 42
## TYP-8 — struct construction is BY NAME, not by source position. `P(y = 6, x = 5)` used to
## drop the field names and store positionally (y=6 landed in x) — a silent miscompile for any
## out-of-declaration-order literal. The parser now reorders each named field to its declaration
## index (a parse desugar), so it is correct on EVERY backend (`run`, not `run_x86` — verified by
## the arch sweeps). Also exercises a full 3-way permutation + trailing partial init reject at compile.
run struct_field_by_name 42
## TYP-8 check/build parity: check must use the same PASS-1 struct field table as build for
## mixed-type by-name literals, and must reject an unknown named field instead of checking positionally.
run check_struct_field_order 42
## TYP-8 / spec Types §9.4 — STRUCT-FIELD DEFAULTS `x : T = <expr>`: an omitted field with a default is
## FILLED with the default value at ANY position (source-scanned at the decl, re-lexed at the site); a
## provided field OVERRIDES its default; the by-name reorder stays correct with defaults present. A parse
## desugar → correct on every backend (`run`, verified by the arch sweeps).
run struct_field_default 42
## Types §6.5 — ZERO-SIZED TYPES (empty `struct {}`, `[T; 0]`: size 0, align 1, a ZST field shifts
## nothing) + the ZERO-NAMED-FIELD constructor `T()` (grammar §130 empty struct-ctor; §9.4 all-defaulted
## construction). Recognized as construction, not a call, via the by-name struct field-order table.
run zst_and_empty_ctor 42
## TYP-8 / §9.4 — a non-trailing field with NO default and NO provider is a GAP → build FAILS LOUD (a
## defaulted field after it forces the gap to be materialized; a silent wrong binary is forbidden).
build_reject_has reject_struct_gap_no_default "struct construction leaves a non-trailing field unwritten"
## The backstop: a call returning `ptr(<its own type parameter>)` whose type argument the call does not
## name at that position is a located reject, not a silently empty view.
build_reject_has reject_deref_call_pointee "pointee cannot be resolved"
## Types §7 / I11: a live `str`/view expression that has no materialization path must reject rather
## than fall through to the empty `{ptr,len}` pair. The dead `Num(-1)` return sentinel remains exempt.
build_reject_has str_pair_call_field "live str/view expression has no lowering path"
## §8 @packed byte-precise struct layout: sized loads/stores at byte offsets — x86_64-only emit
## (other backends keep the word-sized model), so run_x86 (excluded from the arch sweeps' `^run ` grep).
run_x86 packed_struct 42
## §8 @offset(N) explicit field byte offset (MMIO / register maps): a @packed struct with an overlapping
## @offset field; x86_64-only sized loads/stores at byte offsets, so run_x86 (sweep-excluded).
run_x86 offset_struct 42
## §8 @align(N) raise-alignment lever: a @packed struct with an @align(4) field; the cursor rounds up
## before the field and the struct size rounds to the max field alignment; x86_64-only, so run_x86.
run_x86 align_struct 42
## §8 STRUCT-LEVEL @align(N) struct: raises the whole struct's alignment above natural and rounds its
## size up to that alignment (align(V)=16, size(V)=32 for a 3-word struct); x86_64-only, so run_x86.
run_x86 align_struct_level 42
run_x86 embed_byte_storage 42
## §8 @packed/@offset with a NON-scalar field (str / nested struct / fixed array), 8-aligned, and a scalar
## field read PAST it by value: the aggregate advances the byte cursor by its FULL size and is stored via
## the word-model emitters at a byte->slot-translated position; x86_64-only, so run_x86 (sweep-excluded).
run_x86 packed_str_field 42
run_x86 packed_nested_struct 42
## CLAYOUT: a @packed root containing a @packed nested child must compose both byte cursors;
## the child’s sub-word scalar fields are not at the old word-model offsets.
run_x86 packed_nested_packed_read 42
run_x86 packed_array_field 42
run_x86 packed_byte_array_field 42
## BYTES: ordinary standard-layout structs with direct byte-array fields use exact byte offsets
## for construction, copy, indexed read/write, address-of, by-ref aggregate passing, size and align.
run_x86 standard_byte_array_field 42
## CLAYOUT S4: flat narrow-scalar structs use the Types §6.1 byte layout — natural field alignment,
## declaration order, and tail padding. The mixed u8/u64 row is a word-layout control whose values
## already coincide with the standard result; the all-narrow rows are the selected switch surface.
run clayout_scalar_fields 42
## CLAYOUT S3(d): the same byte offset must survive a pointer-derived struct root. The non-x86
## emitters keep their existing fail-loud pointer-to-aggregate boundary, so this focused x86 row does
## not widen their claimed surface.
run_x86 deref_ptr_standard_byte_array_field 42
## CLAYOUT S3(e): a standard byte-tier struct crosses an ordinary by-value parameter and return;
## all four emitters must load its byte fields through the parameter's caller-owned address.
run standard_byte_abi 42
## #169: the first two narrow fields share one eightbyte; the non-x86 backends must not return 70.
run issue169_standard_byte_return 75
## #169: second-field-only by-value parameter probe; a first-field-only result is insufficient.
run issue169_standard_byte_param 5
## #169 control: pair return → pair parameter preserves both fields; a wider mixed struct stays word-tier.
run issue169_native_byte_abi_control 42
## #169 negative control: a wider byte-layout struct remains fail-loud outside the bounded slice.
run issue169_native_byte_abi_unsupported 42
## #169: the WASM whole-element write must not retain its old partial word copy.
run issue169_wasm_array_write 42
## #169: the WASM nested standard-byte return must not regress from its former trap to a wrong value.
run issue169_wasm_nested_return 23
## BYTES: a direct byte-array component in a typed tuple local uses standard byte offsets.
run_x86 standard_tuple_byte_component 42
build_reject_has reject_standard_tuple_byte_param "a standard-layout byte tuple parameter is not supported yet"
build_reject_has reject_standard_tuple_byte_return "a standard-layout byte tuple return is not supported yet"
build_reject_has reject_standard_tuple_byte_global "a standard-layout byte tuple global is not supported yet"
check_reject_has reject_standard_tuple_byte_global "a standard-layout byte tuple global is not supported yet"
emit_reject_has wat reject_standard_tuple_byte_global "a standard-layout byte tuple global is not supported yet"
emit_reject_has aarch64 reject_standard_tuple_byte_global "a standard-layout byte tuple global is not supported yet"
emit_reject_has riscv64 reject_standard_tuple_byte_global "a standard-layout byte tuple global is not supported yet"
## §8 DIRECT aggregate-field READ from a @packed struct: r.inner.x (nested-struct sub-field) + r.name.len
## (str field), read through the packed byte layout at the aggregate's 8-aligned byte->slot position;
## x86_64-only, so run_x86 (sweep-excluded).
run_x86 packed_agg_read 42
## §8 pointer-to-@packed (ek 7 MMIO map): a `ptr(PackedStruct)` reads a field at its PACKED byte offset
## THROUGH the pointer (sized load at %rax+byte-offset), not the word offset; `deref(p).f` + bare `p.f`;
## x86_64-only byte-precise load, so run_x86 (sweep-excluded).
run_x86 packed_ptr_read 42
## P0 / Memory §§1.6, 4.3, 4.6: a standard-layout nested field through an inline pointer bitcast
## must accumulate byte offsets (inner at 8 + b at 2 = 10), not the old word-tier displacement.
run_x86 nested_deref_bitcast_field 42
## §8 FURTHER-NESTED aggregate sub-field read from a @packed struct (`r.mid.inner.c`, 2 levels deep)
## + a whole aggregate field passed BY-REFERENCE to a fn (`sumit(r.mid.inner)`); the aggregate sits at
## an 8-aligned byte offset and the chain resolves through the word-model slot layout; x86_64-only.
run_x86 packed_agg_nested_read 42
## §8 SUB-8 @packed local COPY: a packed struct of size 5 (NOT a multiple of 8) copied by value to
## another local, with a u64 sentinel neighbour; a frame local is word-padded (ceil(5/8)=1 word) so the
## whole-word copy stays in-slot and never clobbers the neighbour (fields round-trip, sentinel intact);
## x86_64-only byte-precise layout, so run_x86 (sweep-excluded).
run_x86 packed_subword 42
## Issue #163: one focused matrix keeps the canonical scalar-width decision visible to the runtime
## pointer-preservation path and the packed-layout path; the paired fmt row checks round-trip fidelity.
run scalar_width_matrix 42
fmt_test scalar_width_matrix 42
## §8 @packed struct passed BY VALUE as a PARAMETER: an aggregate arg travels by REFERENCE, so the
## callee's slot is `is_ref` and failed the packed-LOCAL gate — every field fell to the word-sized
## `movq 8*index(%rax)` read of a BYTE-precise block (p.b/p.c read 0, p.a read all fields OR-ed into
## one word) while the SAME read on the caller's local was right. x86_64-only byte-precise loads, so
## run_x86 (sweep-excluded). Covers a second hop (a by-ref param re-passed) + the `q := p` copy.
run_x86 packed_param_read 42
## §8 @packed field WRITE through an `in out` PARAMETER — the store dual: a word-sized store missed the
## field AND smeared 8 bytes over its neighbours, visible to the caller. u64 sentinels either side prove
## the store is byte-sized. x86_64-only, so run_x86.
run_x86 packed_param_write 42
## §8 @offset(N) / @align(N) / @endian(big) fields read off a BY-VALUE PARAM — the attribute-lever dual
## of packed_param_read (all three extend the @packed byte layout and were silently wrong the same way:
## the overlap, the cursor rounding and the load-side byte-swap all vanished). x86_64-only, so run_x86.
run_x86 packed_attr_param 42
## §8 @packed struct RETURNED BY VALUE (DEFERRED): the return registers are word-model (one whole
## register per field) while the value is byte-precise, and the return path applies NO packed semantics —
## `r := mk(); r.b` read 0, a PARTIAL packed literal left garbage over the @offset overlays, @endian(big)
## never swapped. `mk().b` only "worked" because the return AND the direct register read were both
## word-model. Rejected at the decl so no caller shape can observe a wrong value.
build_reject_has packed_ret_value "a @packed/@offset/@align/@endian struct returned BY VALUE from a function is not yet supported"
## §8 a @packed struct as a FIELD of a NON-packed struct: `g.p.b` = 20 on every backend. The legacy x86
## emitter laid the outer struct out word-wise while the nested literal stored the inner value
## byte-precise, so it refused the program (DEFERRED); since the slice-9 flip (#980) x86_64 emits it from
## the shared IR, as the twins do (#1022). The MIRROR direction — a plain struct nested INSIDE a @packed
## struct — is packed_agg_read / packed_nested_struct.
run packed_in_plain_struct 20
## §8 ARRAY-OF-@packed (DEFERRED): the initialized local array literal must be rejected in sema before
## any backend can apply a word-granular stride to a byte-precise element. Keep the same diagnostic
## needle across check/build/WAT/AArch64/RISC-V; the uninitialized and slice cases below retain their
## separate late lower fences.
check_reject_has packed_array "initialized local array literal whose element is a @packed struct"
build_reject_has packed_array "initialized local array literal whose element is a @packed struct"
## Control: an ordinary array literal remains accepted; its tuple element is not a @packed struct.
check_accept array_of_tuples
build_reject_has reject_p0_packed_array_uninit "an array whose element is a @packed struct is not supported"
## The same ARRAY-OF-@packed fence must hold on every emit-to-stdout backend. These surfaces run their
## front-end check first, then the shared lower_layout query must reject before any GAS/WAT reaches stdout.
emit_reject_has wat packed_array "initialized local array literal whose element is a @packed struct"
emit_reject_has aarch64 packed_array "initialized local array literal whose element is a @packed struct"
emit_reject_has riscv64 packed_array "initialized local array literal whose element is a @packed struct"
emit_reject_has wat reject_p0_packed_array_uninit "an array whose element is a @packed struct is not supported"
emit_reject_has aarch64 reject_p0_packed_array_uninit "an array whose element is a @packed struct is not supported"
emit_reject_has riscv64 reject_p0_packed_array_uninit "an array whose element is a @packed struct is not supported"
build_reject_has reject_p0_packed_slice_param "whose element is a @packed struct is not supported"
emit_reject_has wat reject_p0_packed_slice_param "whose element is a @packed struct is not supported"
emit_reject_has aarch64 reject_p0_packed_slice_param "whose element is a @packed struct is not supported"
emit_reject_has riscv64 reject_p0_packed_slice_param "whose element is a @packed struct is not supported"
## `embed(comptime path : str)` — the reproducible comptime file-embed builtin (Comptime §2.4): bakes
## a file's exact bytes into the program as a read-only `[u8]` sequence. `embed_bytes` embeds the
## 4-byte BINARY fixture (NUL / 0xFF / 'A' / newline) and checks `.len`, each byte, and their sum →
## 42 (byte-exact + binary-safe). `embed_missing` embeds a nonexistent path → the build FAILS LOUD.
run_x86 embed_bytes 42
run_x86 embed_typed_bytes 42
build_reject_has embed_missing "embed cannot open file"
## WHOLE-VALUE assignment of a NON-LITERAL aggregate (a fn return) to a mutable STRUCT global: the
## register/sret return-materialization the local Assign path uses is not modelled for a `.data`
## destination, so a scalar store would silently drop words — the lower FAILS LOUD instead. (`G = S(…)`
## with a struct LITERAL is fully supported — see global_agg_struct_whole_assign.)
build_reject_has reject_global_struct_nonlit_assign "whole-value assignment of a NON-LITERAL aggregate"
check_reject reject_global_struct_nonlit_assign
emit_reject_has wat reject_global_struct_nonlit_assign "whole-value assignment of a NON-LITERAL aggregate"
emit_reject_has aarch64 reject_global_struct_nonlit_assign "whole-value assignment of a NON-LITERAL aggregate"
emit_reject_has riscv64 reject_global_struct_nonlit_assign "whole-value assignment of a NON-LITERAL aggregate"
check_reject reject_global_struct_call_init_nonlit_assign
emit_reject_has wat reject_global_struct_call_init_nonlit_assign "whole-value assignment of a NON-LITERAL aggregate"
emit_reject_has aarch64 reject_global_struct_call_init_nonlit_assign "whole-value assignment of a NON-LITERAL aggregate"
emit_reject_has riscv64 reject_global_struct_call_init_nonlit_assign "whole-value assignment of a NON-LITERAL aggregate"
## WHOLE-STRUCT store through a pointer from an if/match BRANCH (`deref(p) = if … { Rec(…) } …`) into a
## MULTI-WORD pointee: a branch value is not a struct-lit / var / pointee-deref (the multi-word source
## paths), so it fell to the scalar store path and dropped words — the lower FAILS LOUD. (Bind the branch
## to a local first, then `deref(p) = t`.)
build_reject_has deref_store_branch_reject "whole-STRUCT store through a pointer"
## DEEP-CHAIN (`o.mid.inner = v`, `FieldPathAssign`) multi-word FINAL-field whole-assign. A struct
## literal / if-match value is delivered whole (deep_field_agg_write / deep_field_agg_if). A struct VAR
## and an enum final field, which the legacy x86 emitter refused, run since the slice-9 flip (#980): x86_64
## emits them from the shared IR and answers what the twins answer (#1022). A str final field still FAILS
## LOUD (unsupported END-TO-END — even the nested READ is not lowered).
run deep_field_agg_var_reject 42
build_reject_has deep_field_agg_str_reject "deep-chain str/enum FINAL field whole-assign"
run deep_field_agg_enum_reject 42
## Hunk C: `.unwrap()`/`.expect()` on a generic `Option(V)` with a MULTI-WORD aggregate payload now WORKS
## (the UFCS instance is re-tagged by the CONCRETE payload type at pre-pass + emit, so it shares the same
## `unwrap__Rec` instance the prefix `unwrap(Rec, o)` produces). Scalar / 1-word keeps working (ufcs_option_expect).
run unwrap_struct_payload 42
run unwrap_ufcs_struct 42
## #473: the payload `T` of `unwrap`/`expect` over `Option(T)` is an instantiation of a GENERIC struct
## (`Pair(u64, u64)`, `alloc::hashmap::Entry(K, V)`). Three source scans classified that type-arg by its
## FULL text, which streqs no decl name: the enum-value param kept the un-substituted one-payload-word
## layout, the effective `-> T` return was classified SCALAR, and the tail-match payload was bound as a
## bare scalar — so `e.val` answered 0 (minimal) or the KEY (the hashmap-iterator walk) while `match`
## over the same Option was correct. Three or more fields, plus the `match` and non-generic controls.
run issue473_generic_struct_unwrap 42
run issue473_hashmap_entry_unwrap 42
## A bare comparison (`==`/`!=`/`<`/…) over TWO multi-word by-value struct/enum values now routes to the
## structural `base::derive::eq`/`lt` (was a word-0-only silent miscompile: `P(5,7) == P(5,9)` wrongly
## equal). reject_agg_compare locks the classic word-1 case; agg_eq covers `==`/`!=`/`<`/`>` + nested.
run reject_agg_compare 42
run agg_eq 42
# Issue #469 — those two rows compare LOCALS ONLY, and that is the whole gap. `agg_value_var_words`
# reads a frame SLOT and answers non-zero only for a `Var`, so a bare comparison whose operand is an
# aggregate CONSTRUCTOR EXPRESSION (`P(x = …)`, `E.V(…)`, `Option.Some(…)`) DECLINED the structural
# routing above and fell through to the scalar comparison — where a multi-word aggregate in a scalar
# value position materializes as the constant `$0`. The parent's GAS for `P(5,7) == P(5,9)` is
# `pushq $0` / `movq $0, %rbx` / `cmpq %rbx, %rax` / `sete`, so it answered EQUAL; where one side was
# a local, that side's real word 0 was compared against `$0` and answered NOT EQUAL for two identical
# values. Both directions, on structs, `Option` and payload enums alike, on programs that compiled
# cleanly — `Option.Some(1) == Option.Some(2)` read TRUE and `o == Option.Some(1)` read FALSE for an
# `o` bound to that very value. No fixture in test/ bare-compared a constructor expression, so no
# oracle row blessed any of it. Spec: Stdlib §2.6 (componentwise), Comptime §5.5 (the enum arm
# recurses with the operator on the whole payload; a different variant is `false`).
# EIGHTEEN defect probes plus NINE controls, each with its OWN exit code returned on the spot, so a
# partial fix names the class it missed and a wrongly-equal answer never shares a code with a
# wrongly-unequal one (no alias encoding). Parent 495cc51: 51 (`e == Pay.B(7,7)` answers NOT equal
# for an `e` bound to that very value — the issue's own second measurement). This tree: 42.
# NO `run_wat` row on purpose, and the fixture's probe ORDER is load-bearing for the same reason:
# `wat_is_agg_place` has the same `Var`-only blind spot and silently answers `Pay.B(7,7) ==
# Pay.B(7,7)` and `P(5,7) == P(5,7)` as NOT EQUAL by comparing two freshly allocated scratch-block
# addresses (issue #511, measured identically on the parent and here). The fixture leads with the
# LOCAL-against-a-construction shapes, which the wat backend already refuses, so wasm reaches its
# `(unreachable)` before it reaches either of those. Measured on BOTH trees: aarch64 133, riscv64
# 133, wasm 134 — all three fail loud, none records a wrong value.
run issue469_agg_ctor_compare 42
# The two shapes that become a LOCATED REJECT rather than an answer, both of which the parent BUILT
# and answered wrongly. Ordering over a payload enum needs `base::derive::lt`'s statement-form
# variant unroll, which has no emit yet — the two-LOCAL form has been refused all along, and a
# constructor operand now reaches that same refusal instead of a silent "not less" (parent: 42).
# A comparison between two DIFFERENT aggregate types cannot be routed at all, because the derive is
# monomorphized on one `T` and the instance is registered from the left operand (parent: EQUAL, 51,
# two unrelated types comparing `$0` against `$0`).
build_reject_has reject_enum_ctor_ordering "ordering (< > <= >=) over a payload-carrying ENUM is not yet supported"
build_reject_has reject_agg_ctor_type_mismatch "requires both operands to name the SAME struct/enum type"
## WHOLE-VALUE assignment to a mutable bare-STR global (`S = "…"`): the bare str-global READ path is
## itself broken (`.len` reads 0), so no correct observable result exists — the lower FAILS LOUD rather
## than emit a word-copy against a broken read. (A str FIELD of a struct global works — global_str_field_write.)
build_reject_has reject_global_str_whole_assign "whole-value assignment to a mutable STR global"
## §8 @endian(big) field byte order (wire formats): a @packed struct with a big-endian u32/u16 field
## byte-reversed on store/load (bswap/rolw), the swap observed via native-order @offset overlay reads.
## Since IR slice 3e the twins build it from the shared IR (byte-exact places, `bswap` at the field's
## width); their legacy emitters answered 2.
run endian_struct 42
run_a64 endian_struct 42
run_rv64 endian_struct 42
run_wat endian_struct 42
## §8 a field carrying BOTH @endian and @offset (in either order): the chain walker finds each lever even
## when another attribute sits adjacent to the field name (the former single-adjacent scan missed one).
## All four backends since IR slice 3e (the legacy twins answered 2).
run endian_offset_struct 42
run_a64 endian_offset_struct 42
run_rv64 endian_offset_struct 42
run_wat endian_offset_struct 42
## §8 @repr(T) tagged-enum tag-representation lever: @repr(i32)/@repr(u8) enums constructed + matched;
## the match dispatch loads the tag at T's width (movslq/movzbl), x86_64-only, so run_x86 (sweep-excluded).
run_x86 repr_enum 42
## §8 @repr(T) NARROW in-memory tag STORE: a @repr(i32) enum's discriminant is written with `movl` (4
## bytes), not `movq` (8) — the STORE dual of the narrow tag load. The test seeds a sentinel in the 4
## bytes just past the i32 tag and reassigns the enum; a narrow store leaves the sentinel intact (a wide
## store zeroes it), so 20 (Blue) + 22 (sentinel survived) = 42. Address-of + raw ptr, x86_64-only.
run_x86 repr_tag_store 42
## §6.2 enum DISCRIMINANT PINS `= N`: a pinned variant's tag is the pinned value (not the positional
## index), following unassigned variants auto-increment from `N+1`, `match` on a pinned enum reaches the
## right arm, an un-pinned enum is unchanged (positional — the neutrality regression), and two variants
## resolving to the same value are rejected loud. The raw-tag reads are x86_64-only (address-of + raw
## ptr); the construct+match consistency test is cross-arch (swept).
run_x86 enum_disc_pin 42
run_x86 enum_disc_autoinc 42
run enum_disc_match 42
run enum_unit_local_cmp 42
run_a64 enum_unit_local_cmp 42
run_rv64 enum_unit_local_cmp 42
run_x86 enum_disc_unpinned 42
## Issue #16 / Types §6.2 — a duplicate effective discriminant is TARGET-INDEPENDENT ill-formedness, so
## every surface must refuse it. The check moved from the x86-only lower into `check`, which is why the
## three non-x86 rows below are new: they previously ACCEPTED this program and ran it to exit 0.
check_reject_has enum_disc_dup "two enum variants resolve to the same discriminant"
build_reject_has enum_disc_dup "two enum variants resolve to the same discriminant"
emit_reject_has aarch64 enum_disc_dup "two enum variants resolve to the same discriminant"
emit_reject_has riscv64 enum_disc_dup "two enum variants resolve to the same discriminant"
emit_reject_has wat enum_disc_dup "two enum variants resolve to the same discriminant"
build_reject_has enum_disc_expr_reject "enum discriminant pin must be a SINGLE integer literal"
## Issue #406 — two same-named locals of DIFFERENT aggregate types in one function, in different scopes
## (Declarations §5/§6.1: valid). The legacy x86 slot map keyed a frame slot by NAME alone and answered
## the pre-`match` initializer, then refused the collision as a stopgap. Since the slice-9 flip (#980)
## x86_64 emits it from the shared IR and answers 109, as aarch64, riscv64 and wasm do (#1022). The
## accept row next to it covers one name bound to member-identical struct decls, to two instances of one
## generic enum, and to its own type in an inner block.
run reject_local_name_two_aggregate_types 109
run local_name_same_aggregate_type 42
run_x86 enum_disc_pin_bases 42
check_located reject_enum_disc_pin_overflow 3
## §8 @repr(T) representability: a non-integer tag type (@repr(str)) is a compile diagnostic — the build
## must fail loud (the alternative, a binary with a meaningless tag, is the forbidden silent miscompile).
build_reject repr_enum_bad
## §8: the same @repr representability rejection now carries a SOURCE LOCATION — sema mirrors
## `lower::validate_repr` faithfully (same `lower_layout` primitives: enum_repr_ty / repr_ty_is_integer /
## repr_ty_capacity), so `check` (which never ran `validate_repr`) now REJECTS AND LOCATES a bad @repr at
## the enum decl, not a bare undefined/unlocated abort. `@repr(str)` (non-integer) → line 4 of repr_enum_bad.
check_located repr_enum_bad 4
## §8: the NARROW-tag arm of the same representability check — an @repr(i8) enum with 129 variants
## exceeds i8's 128-value capacity (repr_ty_capacity), so the tag can't encode every discriminant. Located
## at the enum decl (line 7). Faithful sema mirror of validate_repr's variant-count > capacity branch.
check_located repr_narrow_reject_located 7
## §8 a layout attribute misplaced AFTER the `:` (`v : @offset(0) u32`) is a fail-loud parse error — the
## canonical surface is the PREFIX `@offset(0) v : u32`. Formerly silently dropped (a wrong-layout
## miscompile); now the build must be rejected (the forbidden alternative is a silent miscompile).
build_reject_has misplaced_attr_bad "must PREFIX the field"
## TYP-6 sibling: a plain direct call passing a user AGGREGATE (struct/enum) argument to a
## builtin SCALAR parameter (`f(s)` with `f := fn(x : u64)`, `s : S`) silently read the aggregate's
## word 0 as the scalar (rc=201, a wrong-but-valid result). The narrow call-arg soundness net now
## FAILS LOUD at build time; the forbidden alternative is that silent miscompile.
build_reject_has reject_agg_arg_scalar_param "check: type mismatch at line 10"
## Sibling soundness nets (TYP-6): the SAME aggregate-into-scalar silent miscompile via the other
## two sinks — a scalar-return fn `return`ing an aggregate Var (R1, delivered word 0 in %rax), and a
## scalar-annotated local bound to an aggregate Var (R2, stored word 0). Both must now FAIL LOUD.
build_reject reject_agg_return_scalar
build_reject_has reject_agg_local_scalar "check: type mismatch at line 9"
## Sibling soundness nets (TYP-6): the SAME aggregate-into-scalar silent miscompile via the three
## ASSIGNMENT-TARGET sinks — a scalar struct FIELD (`t.x = s`, P3), a scalar-element ARRAY element
## (`xs[0] = s`, P2), and a plain RE-ASSIGN into an existing scalar place (`G = s`, P1). Each kept only
## word 0 of the aggregate; all must now FAIL LOUD at build time.
build_reject_has reject_agg_field_scalar "check: type mismatch at line 11"
build_reject_has reject_agg_index_scalar "check: type mismatch at line 10"
build_reject_has reject_agg_reassign_scalar "check: type mismatch at line 10"
## REVERSE direction (TYP-6): a bare SCALAR literal into an AGGREGATE parameter (`f(42)` with
## `f := fn(p : S)`). A naive emit-time net could NOT reject this (it needs post-overload resolution,
## which the sema conformance gate — now on the build path — has), so it must FAIL LOUD at build too.
build_reject reject_scalar_arg_agg_param
## Types §4.6 / TYP-6 user CONVERSION-CONSTRUCTOR `@convert`: `Celsius(42)` (a non-brand target type)
## dispatches to the in-scope `@convert fn(u64) -> Celsius`; the struct result binds + a field read
## yields 42. Cross-backend since #683: the emit twins rename a user-conversion call to its @convert
## before emission (`driver::d_desugar_convert`), so the sweeps walk all four of these.
run convert_user 42
## @convert whose target struct is >7 words → routes the wide aggregate return through the sret path.
run convert_sret 42
## @convert whose TARGET is a builtin-conv name (`u64(structval)`): a struct operand routes to the
## @convert instead of the scalar lattice (which silently read word 0 — a miscompile now fail-loud).
run convert_to_builtin 42
## TYP-6 aggregate-operand soundness: a builtin conversion `u64(v)` over an AGGREGATE operand with NO
## matching `@convert` must FAIL LOUD (never a silent word-0 read). A named struct operand and a TUPLE
## operand (which `expr_type_span` cannot name — the tuple gap this closes) are both rejected; a tuple
## operand WITH an in-scope `@convert fn((i64,i64)) -> u64` routes to it (returns 42).
build_reject_has convert_agg_reject "needs a scalar operand"
build_reject_has convert_tuple_reject "needs a scalar operand"
## #1518 — Types §4.6 step (2) asks the conversion's PARAMETER: two conversions to one target from
## different sources coexist and the operand selects (literal, widened local, `bool`, and an aggregate
## operand of a builtin target); one whose parameter does not accept the operand is never called, so a
## struct target with no accepting conversion is refused; two from the same source stay ambiguous.
run issue1518_convert_param_select 42
build_reject_has issue1518_convert_param_refused "accepts the operand's type"
build_reject_has issue1518_convert_same_source_ambiguous "ambiguous @convert"
build_reject_has reject_p0_f32_zeroarg "scalar conversion requires exactly one operand"
check_reject reject_p0_f32_zeroarg
emit_reject_has wat reject_p0_f32_zeroarg "scalar conversion requires exactly one operand"
emit_reject_has aarch64 reject_p0_f32_zeroarg "scalar conversion requires exactly one operand"
emit_reject_has riscv64 reject_p0_f32_zeroarg "scalar conversion requires exactly one operand"
run convert_agg_user 42
run module_mut_global 42
run module_mut_struct_global 42
run module_mut_array_global 42
run_x86 global_byte_array 42
run module_mut_global_snapshot 42
run atomics 42
run unchecked_block 42
run atomics_bitwise 42
run atomics_cas 42
run atomic_global_counter 42
run atomic_global_field 42
run atomic_global_elem 42
## concurrency primitives (Concurrency CC-1/4/7): OS threads over raw `clone` + a futex Mutex(T).
## These spawn real OS threads; each produced target is bounded by the shared runtime deadline, but a
## regression here still reports a concrete row failure — check them first if the run stalls.
run mutex_st 42
run thread_spawn 42
run thread_join_many 42
run mutex_basic 42
## CC-4 path 1 (message passing): a bounded futex+Mutex ring-buffer channel (std::channel).
run channel_spsc 42
run channel_mpmc 42
run channel_try 42
run channel_close 42
run channel_select 42
run channel_select_n 42
run module_global_init_expr 42
run for_range_backends 42
run for_range_regalloc 42
## regalloc 6c: `for x in Slice(u64) param` — base/len hoisted, indexed element load, register-resident loop
run for_over_slice_regalloc 42
## P3-RA-AGG bounded parent seam: a concrete `Slice(u8)` aggregate parameter is admitted only for the
## iterable loop body, where the allocator must use a zero-extending byte load. `read_index` in the fixture
## remains a text-path control seam; default and `ALATYR_RA=0` must both return 17.
run ra_agg_parent_slice 17
## P3-RA-AGG bounded follow-up: native-width `u64(x)` in the admitted `Slice(u8)` byte loop is an
## identity over the allocator's zero-extended word. The adjacent `u64(s[i])` helper remains text.
run ra_codec_slice_cast 17
## P3-RA-AGG next bounded follow-up: target-native `usize(u64(x))` stays a word identity after the
## admitted byte load. Direct indexing, a narrow-parameter call, nested binary conversion, and checked
## narrow arithmetic remain text/fail-loud controls.
run ra_codec_next_usize 17
## BYTES: a bounded byte-array return may be explicitly forwarded through another return before
## the caller reads its packed carrier. The adjacent wider/non-u8 return forms remain rejects.
run_x86 p1_bytes_param_forward_u8 42
check_accept p1_bytes_param_forward_u8
## BYTES consumer seam: a direct [u8; 4] return carrier is materialized into the existing
## aggregate temporary before a generic fixed-array parameter reads it by reference. The wider,
## signed, and non-byte controls remain located rejects inside the lower.
run_x86 p1_bytes_arg_consumer 42
check_accept p1_bytes_arg_consumer
run for_in_literal_struct_array 42
run for_in_global_array 42
run for_in_global_struct_array 42
run print_inferred_global_hole 42
run print_struct_display 42
run print_struct3 42
run print_struct_display_inferred 42
run print_tuple_display 42
run print_array_display 42
run print_global_struct_snapshot 42
run global_struct_by_ref_arg 42
run global_array_by_ref_arg 42
run global_struct_array_elem_read 42
## P0 statement-list walk: every backend must step over IndexAssign when recovering the later local
## declaration. The old wat variant stopped at xs[0] = 1 and misclassified the signed comparison.
run p0_stmt_walk_index_assign 42
run_wat p0_stmt_walk_index_assign 42
run_a64 p0_stmt_walk_index_assign 42
run_rv64 p0_stmt_walk_index_assign 42
## P0 parser: terminal statement-if branches must retain deref(place) = value stores.
## The parser previously classified these branches as value expressions and dropped the stores.
run p0_parser_if_deref_store 42
## wasm: 42 since slice 3w (frame objects on the shadow stack; the stores go through linear memory).
run_wat p0_parser_if_deref_store 42
run_a64 p0_parser_if_deref_store 42
run_rv64 p0_parser_if_deref_store 42
## P0 ABI: scalar in out write-back is by-place on every backend; wasm since #1712 (it trapped, 134,
## while the legacy wasm emitter had no scalar place).
run p0_inout_scalar_writeback 42
run_wat p0_inout_scalar_writeback 42
run_a64 p0_inout_scalar_writeback 42
run_rv64 p0_inout_scalar_writeback 42
## P0 ABI: a final side-effecting call in a void function must not disappear.
run p0_void_tail_call_side_effect 42
## wasm: 42 since slice 3w — `forward` is built from the IR (its void tail call is a statement); the
## legacy wasm emitter still drops such a call (#946), which the old 134 trap in legacy `main` masked.
run_wat p0_void_tail_call_side_effect 42
run_a64 p0_void_tail_call_side_effect 42
run_rv64 p0_void_tail_call_side_effect 42
## #175: a nested WAT enum match must retain the outer payload binding while an inner same-name
## binding shadows it only inside the inner arm. The fixture separately checks that the in-out caller
## value remains 7; plain `run` puts it in all cross-target sweeps, and `run_wat` executes WAT directly.
run issue175_wat_nested_enum_match 42
run_wat issue175_wat_nested_enum_match 42
## writing a whole element of a GLOBAL struct array from a struct VAR was a SILENT NO-OP: the mutable-global
## IndexAssign arm required BOTH the element and the RHS to be literals, and the generic tail then resolved the
## global's name through entry_of — which returns SLOT 0 for an absent name — and stored to a bogus %rbp offset,
## so the write vanished and the original .data words read back (const AND runtime index; a wide element too).
## rv64 MATCHes the first two, which is the real proof. A call RHS also works now; global→global copy, an
## if/match RHS and ENUM-element global arrays (whose .data image was wrong end-to-end) are fail-loud.
run global_struct_array_elem_write_var 96
run global_struct_array_elem_write_wide 46
run global_struct_array_elem_write_call 45
run global_struct_array_index_field 42
run global_struct_array_index_field_write 42
run global_struct_array_elem_write 42
## enum-element ARRAY GLOBALS end-to-end: the .data image emitted ONE `.quad global_init_value(…)` per element,
## but an enum literal has no scalar init value — so discriminants AND payloads came out 0 and the stride was 1
## word instead of `1 + max payload`; `GE[i]` then read/wrote from the MIDDLE of an element (silently 0 / 255
## until 8a61488 made it loud). Now imaged as `[disc, payload…, pad]` at `1 + enum_inst_words`, with the match
## scrutinee, the whole-element read and the element write all taking the stride from ONE helper, so they cannot
## disagree; the disc comes from `variant_index`, so `= N` pins are honoured. Covers nullary + 1- and 2-payload
## variants, const and runtime index, a CONST array, a generic element and @repr(u8) pinned discriminants.
run global_enum_array_rw 42
run global_enum_array_disc_repr 42
## the shapes that stay FAIL-LOUD rather than take one word from mid-element: an element in VALUE position,
## a call/by-ref/global-element/if-match RHS, and `for x in GE`.
build_reject_has global_enum_array_value_pos_reject "ENUM-element ARRAY GLOBAL element in a VALUE position is not supported yet (bind it first or match it directly) at line 9 in global_enum_array_value_pos_reject"
check_reject_has global_enum_array_value_pos_reject "ENUM-element ARRAY GLOBAL element in a VALUE position is not supported yet (bind it first or match it directly) at line 9 in global_enum_array_value_pos_reject"
emit_reject_has wat global_enum_array_value_pos_reject "ENUM-element ARRAY GLOBAL element in a VALUE position is not supported yet (bind it first or match it directly) at line 9 in global_enum_array_value_pos_reject"
emit_reject_has aarch64 global_enum_array_value_pos_reject "ENUM-element ARRAY GLOBAL element in a VALUE position is not supported yet (bind it first or match it directly) at line 9 in global_enum_array_value_pos_reject"
emit_reject_has riscv64 global_enum_array_value_pos_reject "ENUM-element ARRAY GLOBAL element in a VALUE position is not supported yet (bind it first or match it directly) at line 9 in global_enum_array_value_pos_reject"
build_reject_has global_enum_array_call_rhs_reject "module-level ENUM-element array GLOBAL"
build_reject_has global_enum_array_for_in_reject "for x in <ENUM-element ARRAY GLOBAL>"
run float_global 42
run print_float_global 42
run enum_global 42
run enum_global_direct_match 42
## nested generic-enum values: Option(Option(u64)) — nested inner match + bound-payload-as-call-arg
run nested_option 42
## nested-enum LITERAL with INFERRED type: `o := Option.Some(Option.Some(42))` binds the inner-enum payload
run nested_option_literal 42
run match_multibind_ptr 42
run int_narrow_conv 42
run int_narrow_conv_trap 132
## #1272: a `+ - *` whose operands name no width in the source (a global const operand) takes its
## narrow width from sema's record: `unchecked` wraps there and a checked one traps there (x86_64).
run unchecked_narrow_global_div 40
run_a64 unchecked_narrow_global_div 40
run_rv64 unchecked_narrow_global_div 40
run_wat unchecked_narrow_global_div 40
run unchecked_narrow_global_wrap 40
run_a64 unchecked_narrow_global_wrap 40
run_rv64 unchecked_narrow_global_wrap 40
run_wat unchecked_narrow_global_wrap 40
run trap_checked_narrow_global_operand 132
run_a64 trap_checked_narrow_global_operand 133
run_rv64 trap_checked_narrow_global_operand 133
run_wat trap_checked_narrow_global_operand 134
run inline_call 42
run inline_stmt_body 42
## #1664 — an `@inline` expansion emits the body's FINAL EXPRESSION, not the value its last
## STATEMENT left behind (Control Flow §3, Functions §3.3/§3.4). The first is the issue's program:
## `main` holds an `f64`, which the shared IR refuses (`expr FloatLit`), so the legacy emitter expands
## `mid` inside it — it answered 2 on every x86 route before the fix. The second is the control with an
## IR-built caller (`ib_inline_subst`, #1074), which already answered 42. The third chains two
## `@inline` bodies, spells one with `return`, and ends one in a nominal-struct expression.
run issue1664_inline_tail_value 42
run issue1664_inline_tail_ir_caller 42
run issue1664_inline_tail_shapes 42
## Proposal #3 / Codegen §3.5 — aggregate parameters and builtin `bytes(...)` must survive direct @inline expansion.
run_x86 inline_aggregate_param 42
check_accept inline_aggregate_param
run_x86 inline_bytes_argument 42
check_accept inline_bytes_argument
check_reject reject_default_gap
check_reject reject_iife
## FN-6 EXPRESSION CALLEE — `fs[0](10)`, `fs[i](x)`, `t.fs[j](x)`, `(fs[0])(41)` now WORK (they used to silently
## drop the call and yield the callee's CODE ADDRESS — fs[0](10) → 17 — and were fail-loud in between). No AST
## node was added: such a call is an ordinary `Expr::Call` whose ARGUMENT 0 is the callee expression (the shape
## the UFCS desugar already builds), with the name span borrowed from the callee chain's ROOT variable so `check`
## resolves it as a local; the two are told apart by a site set keyed on the borrowed span's source offset.
## `(add1)(41)` is now simply the named call. Covers 2+ params, arg position, nesting, a float param, a param
## array, both instances inside a generic, inside a lambda, and across modules.
run fn_value_expr_callee 100
## FN-6 qualified function values: the parser stores only the tail name in a Var, so a
## same-module qualified value must still resolve to its code address before indirect call.
run fn_value_qualified 42
## …and the boundaries that stay LOUD: wrong arity through an expression callee, and a non-scalar (float/str/
## struct/enum) RETURN class, which is keyed on the callee NAME and cannot be resolved for an expression callee.
build_reject_has reject_call_expr_callee_arity "FN-6 - wrong ARITY"
build_reject_has reject_call_expr_callee_ret "FN-6 - a call through an expression callee"
## still rejected (no borrowable root NAME, so `check` cannot bind the callee): an element callee through a
## pointer `deref(pp)[0](10)`, a CALL-RESULT callee `mk()(41)` (its only root name is the inner callee, whose
## declared arity check then wrong-rejects), and the IIFE form.
check_reject reject_call_index_callee
check_reject reject_call_call_callee
check_reject reject_call_paren_callee
## an invalid generic-struct spelling `Box := struct(T : type) {…}` used to SIGILL the compiler with no
## diagnostic; now a located parse reject. (The valid form is `Box := fn(T : type) -> type { return struct {…} }`.)
check_located reject_struct_type_params 7
issue174_name_resolution_test
issue411_literal_elem_assign_test
issue298_immutable_places_test
issue304_place_type_test
check_build_located reject_issue304_array_field_type 5 "type mismatch"
check_accept accept_issue304_array_field_type
check_build_located reject_issue304_pointer_field_type 5 "type mismatch"
check_accept accept_issue304_pointer_field_type
run_x86 accept_issue304_pointer_field_type 42
check_build_located reject_issue304_call_pointer_field_type 6 "type mismatch"
check_accept accept_issue304_call_pointer_field_type
run_x86 accept_issue304_call_pointer_field_type 42
check_build_located reject_issue304_deep_pointer_field_type 9 "type mismatch"
check_accept accept_issue304_deep_pointer_field_type
run_x86 accept_issue304_deep_pointer_field_type 42
check_build_located reject_issue304_inferred_pointer_field_type 9 "type mismatch"
check_accept accept_issue304_inferred_pointer_field_type
run_x86 accept_issue304_inferred_pointer_field_type 42
check_build_located reject_issue304_slice_local_type 5 "type mismatch"
check_build_located reject_issue304_slice_param_type 3 "type mismatch"
check_accept accept_issue304_slice_element_type
run accept_issue304_slice_element_type 42
check_build_located reject_issue304_inferred_slice_scalar_type 5 "type mismatch"
check_build_located reject_issue304_inferred_slice_struct_type 5 "type mismatch"
check_accept accept_issue304_inferred_slice_element_type
run accept_issue304_inferred_slice_element_type 42
check_build_located reject_issue304_inferred_literal_slice_scalar_type 5 "type mismatch"
check_build_located reject_issue304_inferred_literal_slice_bool_type 5 "type mismatch"
check_accept accept_issue304_inferred_literal_slice_element_type
run accept_issue304_inferred_literal_slice_element_type 42
check_build_located reject_issue304_slice_field_scalar_type 7 "type mismatch"
check_build_located reject_issue304_slice_field_bool_type 7 "type mismatch"
check_accept accept_issue304_slice_field_element_type
run accept_issue304_slice_field_element_type 42
check_build_located reject_issue304_aliased_slice_field_scalar_type 8 "type mismatch"
check_build_located reject_issue304_aliased_slice_field_bool_type 8 "type mismatch"
check_accept accept_issue304_aliased_slice_field_element_type
run accept_issue304_aliased_slice_field_element_type 42
## Issue #304 — the same `Slice(T)` element store reached through a field path of TWO or THREE
## owners. `sema_direct_slice_field_elem_ty` already resolved its owner with the recursive
## `s3a_struct_span`; a guard demanding a bare local root sat in front of that call and left the
## element type UNKNOWN, so every value was accepted. Until #629 taught the parser the two-owner
## statement form, the shape could not reach sema at all. On the parent all four rows below built
## with rc 0 and ran to 0, and reading the slot back gave the string's address.
check_build_located reject_issue304_nested_slice_field_scalar_type 12 "type mismatch"
check_build_located reject_issue304_nested_slice_field_bool_type 11 "type mismatch"
check_build_located reject_issue304_nested_slice_field_aggregate_type 12 "type mismatch"
check_build_located reject_issue304_deep_slice_field_scalar_type 11 "type mismatch"
## The valid controls keep their stores in a checked dead branch: a LIVE nested `Slice(T)` field
## access traps 133/133/134 on AArch64, RISC-V64 and Wasm under the independent #621, and the
## per-file corpus row would freeze those exits. `run` therefore records 42 on all four backends
## without executing the store; the executing proof for this statement form stays with the
## fixed-array carrier accept_issue623_nested_array_field_store below.
check_accept accept_issue304_nested_slice_field_element_type
run accept_issue304_nested_slice_field_element_type 42
## Issue #623 — an element store through a field path with TWO owners. `stmt_starts` and `p_stmt`
## demanded the `[` immediately after the FIRST field, so `outer.leaf.arr[0] = 42` was not an
## assignment statement at all and the store was emitted on no backend, with exit 0 and no
## diagnostic. x86_64 declines the fixed-array carrier through a nested owner at build time (a
## separate fail-loud lowering gap, recorded by the per-file corpus row), so the proof that the
## recovered store EXECUTES is the three cross-backend runners: all three returned the pre-store
## value or trapped on the parent and return 42 here.
run_a64 accept_issue623_nested_array_field_store 42
run_rv64 accept_issue623_nested_array_field_store 42
run_wat accept_issue623_nested_array_field_store 42
## The same two-owner and three-owner paths ending in a Slice(T) element, which is the carrier #304
## needs reachable. Backend write execution stays in a checked dead branch: a Slice(T) struct field
## still traps on AArch64, RISC-V64 and Wasm under #621, and recording those exits here would freeze
## a defect the oracle then has to unlearn.
check_accept accept_issue623_nested_slice_field_store
run accept_issue623_nested_slice_field_store 42
## The recovered statement form must still obey the write-permission rule, and say where. On the
## parent both entry points exited 0 on this program and discarded the store silently.
check_build_located reject_issue623_nested_field_immutable_owner 12 "immutable binding"
check_reject reject_lambda_aggregate_return
check_reject reject_lambda_capture_escape
check_accept accept_param_default
## §5.1 parameter defaults are filled by lower::fill_program on ALL four backends (the x86_64 emit +
## the WAT/aarch64/riscv64 driver paths), so this runs everywhere — sweep-included via bare `run`.
run accept_param_default 42
check_accept generic_param_default
run generic_param_default 42
run operator_overload 42
run operator_compare 42
run operator_struct_result 42
run operator_vec2 42
## §2/OP-1: a routed user `@inline` struct operator over operands that are NOT simple typed locals —
## (a) a struct-LITERAL operand (`W(..) + W(..)`) and (b) an aggregate-PARAM operand added into an
## accumulator INSIDE a loop with no copy-to-local. Both were mis-typed by the route: (a) fell to the
## built-in scalar op (wrong value / SIGILL), (b) crashed the compiler / silently no-op'd (the
## cardinal silent-miscompile). x86_64-only aggregate operator delivery, so run_x86.
run_x86 routed_op_aggregate 42
run_x86 multiword_u128_add 42
## part 1 (Types §3/§7, TYP-2/TYP-10): `u128` as an ambient PRELUDE library
## multiword type — now the `u128 ≡ uint(128)` ALIAS of the generalized TYP-10 `uint(N)` recipe
## (lib/base/u128.al, little-endian `words`), used by BARE name — its `@inline` generic `+`/`-`
## ripple carry/borrow across the word boundary comparison-free (generate/propagate identity).
## 42 = carry-add + borrow-sub cover both dirs; x86_64-only (the multiword operator delivery), so
## run_x86 (sweep-excluded).
run_x86 u128_addsub 42
## §8.4 part 1b: the six COMPARISON operators on `u128` (`==`/`!=`/`<`/`<=`/`>`/`>=`), `@inline`
## generic, hi-word-to-lo-word lexicographic UNSIGNED — `<` is the comparison-free borrow ripple,
## `!=`/`>`/`<=`/`>=` the nested generic routes. Cases straddle the word boundary so a hi-first
## (or low-word-only) bug misses 42. x86_64-only, so run_x86.
run_x86 u128_cmp 42
## §8.4 part 2: MULTIPLY (`*`) on `u128`, `@inline` generic schoolbook (low N bits kept), column
## sums of low/high product halves + carry; the per-word high half is the x86_64 `mulq`→`%rdx`
## synthetic `mulhiq` inlined in the operator body. 42 = mulhi carry + cross term + plain products.
run_x86 u128_mul 42
## §8.4 part 3: DIVIDE (`/`) + REMAINDER (`%`) on `u128` — binary long division (shift-subtract)
## COMPTIME-UNROLLED over the N bits inside the @inline generic operator bodies (an @inline body
## cannot hold a runtime `while`; a comptime-param helper fn is not declarable), the conditional
## subtract branch-free via the borrow-ripple carry as a mask. 42 = boundary-crossing quotient
## (high word) + two low divides + an exact (=0) remainder.
run_x86 u128_div 42
## TYP-10 bit-glyph ops: the BITWISE operators `&`/`|`/`^` on `u128 ≡ uint(N)` — `@inline` generic
## per-word folds (lib/base/u128.al), no carry/cross-word ripple. `(a | b) & mask ^ c` over two
## words with `mask` selecting the low word only, so a cross-word leak or a missed route fails.
run_x86 uint_bitops 42
run operator_stmt_result 42
## §2: a struct arithmetic operator WITHOUT `@inline` (`+ := fn(a : Num, b : Num) -> Num`) — the
## resolver was `@inline`-only, so `a + b` fell to the scalar lowering and `r := a + b; r.v` read
## garbage (a silent miscompile). The non-inline fallback routes + sizes it like the @inline twin.
run operator_noinline 42
## SYN-4 (Grammar §2.6) binding-head exception: an operator-def decl on its own line after a
## bare-operand value decl (`base := 40` ⏎ `+ := fn(…)`) parses instead of folding into `40 + fn(…)`.
run operator_decl_own_line 42
## OP-1 bitwise glyphs `&`/`|`/`^` as user operator fns (parser name-gate admits kinds 34/35/36).
run operator_bitwise 42
run scalar_ops_library 42
run int_cmp_library 42
run width_wrap_arith 2
run section_global 42
run nested_struct_global 42
## WHOLE-VALUE assignment to a mutable AGGREGATE global (`G = S(…)` / `E.V(…)` / `[…]`). The bare-name
## global-write path stored a SINGLE word — for an aggregate global it dropped every word past word 0
## (and word 0 was an ADDRESS, not a value), a §Priority-1 silent miscompile. Now all words are copied to
## `.data` (structs/enums materialize through the width-safe agg-temp pool). src/+lib/ whole-assign only
## SCALAR globals, so the aggregate path is fixpoint-neutral. x86_64-only (the aggregate-global whole-
## assign `.data` copy is emitted by the x86 lower; the a64/rv64/wasm scalar-kernel backends do not model
## it and would silently miscompile it) → run_x86 (sweep-excluded), like the other agg-global-layout tests.
run global_agg_struct_whole_assign 42
run_x86 global_agg_array_whole_assign 42
run_x86 global_agg_enum_whole_assign 42
run_x86 global_str 42
run_x86 global_str_field_operand 42
run_x86 global_const_str_index 42
## Issue #405 — indexing a str LITERAL DIRECTLY (`"abc"[i]`). `str` IS `[u8]` (Types §7, appendix 160
## §3.6), so the element is one BYTE at that byte offset. A literal has no frame home, so lower fell
## through every `Index` recognizer to the generic element address (frame slot 0 + i*8) and loaded a
## WORD: `u64("abc"[2])` ran to 5 instead of 99, a SILENT WRONG VALUE with no diagnostic. The row is
## cross-backend: the a64/rv64/wasm scalar kernels emit their fail-loud "unsupported index" trap for
## EVERY str index (a literal, a local, `bytes(s)`), so the sweeps see a clean trap, never a wrong exit.
run str_literal_index 42
## …and the checked bound that comes with it: the literal's pair carries its byte length, so an
## out-of-range literal index traps (I11 §358) instead of reading past the `.rodata` run.
run_x86_trap str_literal_index_oob 132
## …and the other side of the same form: a literal is a VALUE, not a place. An address-of on a literal
## element used to hand back a pointer into the CALLER'S FRAME (slot 0) and read a live local; it is now
## a located reject. The fixture header deliberately does not quote the needle.
build_reject_has str_literal_index_place_reject "only supported as a byte READ"
## Issue #411 — the WRITE side of the very same literal, which reached NEITHER the lower fence above
## NOR sema. `stmt_starts` recognizes an indexed write only from a base IDENT, so `"abc"[0] = 65` fell to
## the trailing-expression path: `p_factor`'s final branch took the `=` for an opening parenthesis, the
## `65` for the parenthesized expression and the NEXT statement for its closing token, so the assignment's
## right-hand side became the function's result and the program exited 65 where 7 was declared. The parser
## refuses it now, which is upstream of every emission surface — all four backends and `check` agree, and
## none leaves an artifact. The build/check needles carry the module and the LINE, so a reject that lost
## its location cannot pass; the fixture header quotes neither needle.
build_reject_has str_literal_elem_assign_reject "not a storage location, and its bytes are read-only [module str_literal_elem_assign_reject, at line 12"
check_reject_has str_literal_elem_assign_reject "not a storage location, and its bytes are read-only [module str_literal_elem_assign_reject, at line 12"
emit_reject_has wat str_literal_elem_assign_reject "cannot assign to an element of a string literal"
emit_reject_has aarch64 str_literal_elem_assign_reject "cannot assign to an element of a string literal"
emit_reject_has riscv64 str_literal_elem_assign_reject "cannot assign to an element of a string literal"
## Issue #428 — the ROOT the row above was one leaf of. Memory §1.6: "A store's left operand MUST be a
## place-expression; assigning to a value-expression is ill-formed", and Grammar §3.3 roots every `place`
## at an ident, a path or `deref(…)`. An integer literal, a call result and an array constructor are none
## of those, and each fell through `stmt_starts` to the same `p_factor` fallback — the `=` read as an
## opening parenthesis, the right-hand side as the parenthesized expression, the NEXT STATEMENT as its
## closer. Measured on the parent (`d18fb3f`, x86_64): `5 = 3` before a `7` exited 3, and `f() = 65`,
## `[1,2,3][0] = 65` and `bytes(s)[0] = 65` each exited 65, all with a clean build.
## The FIRST fixture is the swallowed-statement regression, and it is the one that says why this ranks
## above an accepted bad program: it exited 12 where 42 was declared because the `n = 41` between the
## bad store and the result was consumed as the closing parenthesis and never ran. The build/check
## needles carry the module and the LINE so a reject that lost its location cannot pass; no fixture
## header quotes either needle.
build_reject_has value_expr_assign_num_reject "or a pointer dereference [module value_expr_assign_num_reject, at line 23"
check_reject_has value_expr_assign_num_reject "or a pointer dereference [module value_expr_assign_num_reject, at line 23"
emit_reject_has wat value_expr_assign_num_reject "cannot assign to a value expression"
emit_reject_has aarch64 value_expr_assign_num_reject "cannot assign to a value expression"
emit_reject_has riscv64 value_expr_assign_num_reject "cannot assign to a value expression"
build_reject_has value_expr_assign_call_reject "or a pointer dereference [module value_expr_assign_call_reject, at line 15"
check_reject_has value_expr_assign_call_reject "or a pointer dereference [module value_expr_assign_call_reject, at line 15"
build_reject_has value_expr_assign_array_lit_reject "or a pointer dereference [module value_expr_assign_array_lit_reject, at line 12"
check_reject_has value_expr_assign_array_lit_reject "or a pointer dereference [module value_expr_assign_array_lit_reject, at line 12"
check_reject_has reject_cf13_opposite_sign_range "integers of opposite signedness"
## #2061 -- the other ranges with no common type: a brand and another type, two brands, a constant bound
## that does not fit the other's type; and `comptime for` by the same rule. The wider bound types `i`.
check_build_located reject_cf13_brand_range 9 "brand conversion"
check_build_located reject_cf13_two_brands_range 10 "brand conversion"
check_build_located reject_cf13_neg_literal_bound 7 "type mismatch"
check_build_located reject_cf13_wide_literal_bound 7 "type mismatch"
check_build_located reject_cf13_const_expr_bound 7 "type mismatch"
check_build_located reject_cf13_comptime_for_range 9 "integers of opposite signedness"
run cf13_range_elem_is_wider_bound 42
run_a64 cf13_range_elem_is_wider_bound 42
run_rv64 cf13_range_elem_is_wider_bound 42
run_wat cf13_range_elem_is_wider_bound 42
run cf13_range_const_expr_bound 42
run_a64 cf13_range_const_expr_bound 42
run_rv64 cf13_range_const_expr_bound 42
run_wat cf13_range_const_expr_bound 42
check_accept cf13_same_sign_range_widen
run cf13_same_sign_range_widen 42
run_a64 cf13_same_sign_range_widen 42
run_rv64 cf13_same_sign_range_widen 42
run_wat cf13_same_sign_range_widen 42
check_accept cf13_lit_bound_range
run cf13_lit_bound_range 42
run_a64 cf13_lit_bound_range 42
run_rv64 cf13_lit_bound_range 42
run_wat cf13_lit_bound_range 42
## #1914 / Functions §5.1–§5.5 (FN-16): a named call omits a defaulted parameter or the allocator, and an
## unbound parameter, an unknown name and an allocator with no ambient are refused, located.
check_accept issue1914_named_default
run issue1914_named_default 42
run_a64 issue1914_named_default 42
run_rv64 issue1914_named_default 42
run_wat issue1914_named_default 42
check_accept issue1914_named_alloc
## the twins trap on its `alloc::with` statement (#2154) and wasm on `sys_mmap` (#1186): deviation rows
run issue1914_named_alloc 42
## the three refusals (test/reject_issue1914_named_*.al) state name and line in `## expect: reject`
## #1913 — FN-16 decides elision from both readings: dk(), g(35), h() and step 2 elide; x86 only,
## the twins trap `alloc::with` (#2154) and wasm traps sys_mmap (#1186), rows in known-deviations.tsv;
## the ambiguous dk(ptr(mut other)) refusal is judged by its `## expect: reject`
check_accept issue1913_alloc_elided
run issue1913_alloc_elided 42
build_reject_has value_expr_assign_view_byte_reject "or a pointer dereference [module value_expr_assign_view_byte_reject, at line 14"
check_reject_has value_expr_assign_view_byte_reject "or a pointer dereference [module value_expr_assign_view_byte_reject, at line 14"
## …and the place forms the fence must NOT catch, in both the plain and the compound spelling. The
## qualified path target rides the existing `module_global_qualified` package row.
run value_expr_assign_place_accept 42
check_accept value_expr_assign_place_accept
check_accept smoke
run early_return_result 42
check_accept early_return_result
run float 13
run float_abi 17
## TYP-13 / Types §9.1: an integer literal in an f32/f64 context is accepted only at an
## exactly representable boundary. The folded f32/f64 expression seam below proves that a constant
## integer expression is converted to an IEEE value before storage on every backend; the direct literal
## runtime seams prove the same for the non-expression path.
check_accept int_literal_float_context_f32
check_accept int_literal_float_context_f32_exact
run int_literal_float_expression 42
run int_literal_float_context_f64 1
run int_literal_float_runtime_f32 42
## #558 — the CG-7 grant is a verification MODE, so `unchecked <int const>` in a float context is the
## SAME value as the plain spelling. Registered on all four backends because the predicate that decides
## the TYP-13 conversion exists in four copies (`expr_num_const`, `a64_int_const_expr`,
## `rv_int_const_expr`, `wat_int_const_expr`) and every one of them answered "no" for `Expr::Unchecked`.
## The fixture CLASSIFIES each read-back (correct / zero / truncated / other) and returns
## `10 * case + class`, so a regression names the case and the outcome class instead of only "not 99".
run int_literal_float_unchecked 99
## TYP-13 / Types §9.1 (#574) — the CONSTANT-RESOLVED arrivals of the same conversion: a module
## constant (`a : f64 = K`) and a depth-1 const-struct field (`a : f64 = C.k`). The x86_64 lower
## normalizes the RHS through `lower::const_rhs` before it asks the TYP-13 question, so it already
## answered 3; the three non-x86 emitters never had that step (`grep -c const_rhs` was `0 0 0`) and
## stored the integer bits for a later read to interpret as a denormal, answering 0. Registered on
## all four backends for the same reason the row above is: the predicate exists in four copies and
## only the x86 one saw a resolved constant. Two of the nine cases are OVER-EAGERNESS controls — an
## integer-annotated local fed by the same constant and field must keep the integer.
run int_literal_float_module_const 99
## #589 / Declarations §5+§6.1: a bind, parameter or local named like a module CONSTANT shadows it.
## x86_64 resolved the constant on NAME alone in `emit_st_assign`'s opening `const_rhs` and answered
## the constant; the other three already answered the shadowing binding, so x86_64 was the wrong
## column and the sweeps' own reference was the defect. Registered on all four backends (11 on
## x86_64, 99 elsewhere at 31ab74f) — four of the eleven cases are ORDER/over-eagerness controls.
run module_const_shadowed_name 99
## #597 / Declarations §5+§6.1: a PARAMETER or a LOCAL named like a module CONST STRUCT does not shadow
## it for a FIELD read. `lower::const_struct_field` resolved the base through `module_const_value` on the
## NAME ALONE at three sites (`emit_st_assign`'s `const_field_rhs` normalizer, `collect_slots`' slot
## sizing beside it, and `emit_gas`' own `Expr::Field` arm), so `f := fn(C : S) -> u64 { a : u64 = C.k }`
## called with `S(k = 41)` stored the CONSTANT's 3 from a clean compile. Measured on the parent 2d6e05f41
## this is x86_64-ONLY (11 there; aarch64, riscv64 and wasm already answer 99), which corrects the issue's
## table — measured at 31ab74f — and means the sweeps had a divergence to see but no fixture to see it on.
## Registered on all four backends because the requirement is that they AGREE ON THE RIGHT ANSWER. Six
## shadow cases (parameter, unannotated local, expression position, call argument, second field, annotated
## local) and two OVER-EAGERNESS controls (unshadowed first and second field). Fails on the parent at
## 2d6e05f41 with 11 = case 1, class 1: the constant's own field value.
run issue597_shadowed_const_struct_field 99
## #1495 / Declarations §5+§6.1+§7.2: a LOCAL named like a module CONST STRUCT, read in EXPRESSION position
## (`C := S(k = 51, m = 0) ; return C.k`, an operand, a call argument, the second field). #597's fixture
## covers a local only through `a : u64 = C.k` and expression position only through a parameter. A
## regression pin for #1480's `emit_gas` `Expr::Field` guard, not a new fix: main 7621cdfe already answers 99
## on all four backends; the pre-#1480 seed answers 11 = case 1, class 1, the constant's own field. #1495's
## §7.2 ORDER rows are left to #1496 (they trap on wasm).
run issue1495_local_shadow_const_struct_expr 99
## #598 / Declarations §5+§6.1: a PARAMETER or LOCAL named like a module `str` or STRUCT constant still lost
## to it. #589's shadow guard asked the right question and then declined any answer that was not a one-word
## scalar (`if const_scalar_lit(r) == false { return r }`), so a `StrLit` or `StructLit` constant came back
## before the shadow question was reached: `f := fn(M : str) -> u64 { s : str = M }` called with "abcdefgh"
## bound "abc". Widened to `const_shadow_declinable` (scalars + `StrLit` + `StructLit`); the slot SIZE does
## not move because checked sema already equates the binding's type with the constant's, so `collect_slots`
## needs no matching edit. The same guard now also covers `emit_arg`'s `str`-constant arm, so a shadowing name
## passed straight as a call argument (`return g(M)`) sends the inner value (cases 10-12). A shadowed ARRAY or
## ENUM constant is still wrong and is #1565; case 9 is only the unshadowed array arrival. Twelve classified
## cases, four of them controls.
## REGISTERED x86_64 ONLY: the `str` rows trap on all three twins in BOTH the shadowed and the unshadowed
## spelling (aarch64 133, riscv64 133, wasm 134), so a cross-backend row would fold a separate pre-existing
## backend gap into this issue; the struct rows do run on all four. Fails on main 2d6e05f41 with 11 = case 1
## class 1, the constant's own value.
run_x86 issue598_shadowed_str_struct_const 99
## #554 / Memory §4.3: `deref(ptr(l)).field` on a struct LOCAL is the ordinary read `l.field`. No arm
## claimed the root — `deref_struct_span` peels `Deref(Var)` and the inner node here is an `AddrOf`, and
## #506's fallback `deref_addrof_byref_struct_span` refuses at `is_ref == false`, the branch its own
## comment names as "every other `ek = 2` binding", i.e. exactly this struct local. `field_slot` fell
## through and the read contributed a literal 0: `40 + deref(ptr(loc)).b` answered 40 where the direct
## `loc.b` answered 101 on the SAME binary. The new arm re-enters on the inner `AddrOf` (which `leaq`s
## the frame — the slot IS the struct, unlike #506's by-ref param whose slot HOLDS a pointer) and reads
## the field with the `deref(p).f` arm's layout decision (`emit_deref_field_read_rax`). Seven classified
## cases across three field offsets, a mut rebind and two controls (direct read, by-value param); the
## narrow, packed and aggregate-field shapes are the issue554_deref_ptr_local_* fixtures, judged by their
## `## expect:` on every backend. REGISTERED x86_64 ONLY: the shape traps identically on
## all three twins before AND after (aarch64 133, riscv64 133, wasm 134) while the direct read runs on all
## four — reported as twins' emitter residuals, not registered as permissions. Fails on main 2d6e05f41 with
## 11 = case 1, class 1, the zero contribution.
run_x86 issue554_deref_ptr_struct_local_field 99
build_reject_has reject_typed_float_integer_f32 "check: type mismatch at line 2"
build_reject_has reject_typed_float_integer_f64 "check: type mismatch at line 2"
build_reject_has reject_typed_float_integer_u64 "check: type mismatch at line 2"
build_reject_has reject_typed_float_integer_u64_fraction "check: type mismatch at line 2"
build_reject_has reject_typed_float_integer_expression "check: type mismatch at line 2"
## Grammar §2.4 — decimal exponent spellings preserve their source through `.double`; malformed
## decimal/hex exponents and float separators reject during check. Hex-float syntax is check-only until
## the emitters can lower C-style hex text accepted by the native assembler.
run_x86 float_exponent 25
run_x86 accept_float_exponent_no_sign 100
check_accept float_hex_syntax
check_reject reject_float_exponent
check_reject reject_float_exponent_missing_digit
check_reject reject_float_hex_exponent
check_reject reject_float_hex_missing_exponent
check_reject reject_float_underscore
## float-bearing aggregates by value (x86_64): struct param/return + uniform & mixed float tuple params.
## The internal by-ref/GPR aggregate ABI is float-class-agnostic; this locks in that a float field/element
## reached through the aggregate reads on the xmm path (TYP-7). x86-only (float-element eek recovery).
run_x86 abi_float_aggregate 42
run float_ops 42
run signed_local_divmod 42
run stack_args 42
run stack_float_args 42
check_reject reject_dup_export
check_build_located reject_dup_export_value 5 "duplicate name"
check_reject reject_local_type_mismatch
check_reject reject_ptr_target
run accept_ptr_target 42
check_reject reject_unbound
check_located reject_duplicate_name 2
check_reject reject_call_arg_type
check_reject reject_call_arity
check_reject reject_p1_call_result_conformance_direct
check_reject reject_p1_call_result_conformance_ufcs
check_reject_has reject_issue269_direct_option_result "type mismatch"
check_reject_has reject_issue269_option_result_payload "type mismatch"
check_reject_has reject_issue269_os_arena_result "type mismatch"
## Issue #269 residual / Types §4.1–§4.3 — direct qualified wrapper calls are rejected at the
## remaining scalar and named-struct return sinks; the existing annotated-binding rows above/below
## remain the independently landed annotation coverage.
check_reject_has reject_issue269_return_scalar "type mismatch"
check_reject_has reject_issue269_return_struct "type mismatch"
check_reject_has reject_issue269_tail "type mismatch"
issue269_os_arena_return_test
run accept_issue269_value_sink_control 42
## Issue #269 / Types §4.1–§4.3 / Declarations §3.1 — wrapper results are never implicitly projected
## into an explicitly annotated scalar or named-struct local. The local-binding case is separate from
## the already-landed call-argument fence; each fixture carries no searched diagnostic wording.
check_reject_has reject_issue269_annotated_result_scalar "type mismatch"
check_reject_has reject_issue269_annotated_option_scalar "type mismatch"
check_reject_has reject_issue269_annotated_result_payload "type mismatch"
check_reject_has reject_issue269_annotated_option_payload "type mismatch"
check_reject_has reject_issue269_annotated_local_result "type mismatch"
check_accept accept_issue269_annotated_wrapper_values
check_reject reject_p1_return_mismatch_direct
check_reject reject_p1_return_mismatch_ufcs
check_reject reject_p1_return_aggregate_builtin_cast
check_reject reject_p1_struct_to_str_direct
check_reject reject_p1_struct_to_str_ufcs
check_reject reject_p1_unknown_enum_variant
## Declarations §3.1 / Memory §1.6 — the types agree, but a plain `=` to an immutable local is a
## dedicated located diagnostic, not a type mismatch. Check and build must agree on the line and name.
check_build_located reject_immutable_write 3 "immutable binding"
## Issue #1663 (Functions §2.3 / Memory §3.1, §3.3, §3.4) — the route that reached an immutable PLACE
## without the checker ever asking whether it was writable: an `out` / `in out` ARGUMENT. The direct
## store above already refused the very same place with this diagnostic; this route now asks the same
## permission query (`sema_write_mutability`) of the same root. The two routes still differ on purpose:
## the store sinks carry a definite-assignment exemption that §2.3's mutability rule does not, so
## `v : u64;` then `v = 30` is accepted while `put(v)` is refused (`src/sema.al`, the
## `sema_out_arg_immutable_span` comment). Every refusal row is a `check` refusal, so it is one answer
## for all four backends and `check_build_located` proves the build leaves no artifact either. The legal
## shapes stay `run` rows, including the three calls whose callee is NOT the module-level fn of that
## name — a shadowing local, a shadowing parameter, an expression callee — which the fence must leave alone.
## The `ptr(mut …)` operand half of #1663 is the block after `issue1663_unemitted_place_shapes_test`.
check_build_located reject_issue1663_out_immutable_local 10 "check: immutable binding"
check_build_located reject_issue1663_out_in_param 7 "check: immutable binding"
check_build_located reject_issue1663_out_literal 8 "check: immutable binding"
check_build_located reject_issue1663_out_immutable_field 11 "check: immutable binding"
check_build_located reject_issue1663_out_in_struct_param 9 "check: immutable binding"
check_build_located reject_issue1663_out_immutable_array 10 "check: immutable binding"
check_build_located reject_issue1663_out_array_literal 8 "check: immutable binding"
check_build_located reject_issue1663_out_in_array_param 8 "check: immutable binding"
check_build_located reject_issue1663_out_immutable_array_elem 13 "check: immutable binding"
check_build_located reject_issue1663_out_immutable_global 11 "check: immutable binding"
run accept_issue1663_mutable_place_args 44
run accept_issue1663_local_shadows_callee 12
run accept_issue1663_param_shadows_callee 42
run accept_issue1663_expr_callee 42
## The shapes §2.3 admits but the x86_64 lower does not yet EMIT, measured identical on the parent
## (`836b97ba`): an array ELEMENT bound to a place argument SIGSEGVs (139) and an `out` SCALAR bound
## to a module global silently keeps its old value (12 where 22 was asked for). Both are emission
## defects, not permission questions — `check` must keep accepting them, so they are asserted here at
## the front end only and never as a `run` row that would bless the wrong value (#1126). Generated by
## `issue1663_unemitted_place_shapes_test` (HELPERS region) into this row's scratch, not under `test/`. Filed as #1684.
issue1663_unemitted_place_shapes_test
## Issue #1663 (Memory §4.4, §3.3) — the other route: the operand of `ptr(mut …)`. "An immutable place
## yields only `ptr(T)`"; the `mut` qualifier gains a permission, so it needs the whole AND-path
## writable. `sema_addr_of_mut_immutable_span` asks `sema_write_mutability`, the direct store's query.
## `dyn_over` has no carve-out (Functions §1.6, spec#152): `dyn_over(ptr(mut s))` over a store declared
## without `mut` is refused like any other, and its canonical `dyn_over(ptr(s))` stays legal
## (`dyn_closure`, `dyn_closure_multi`, `dyn_closure_float` below; `dyn_closure_mut_store` keeps the
## `mut` form over a `mut` store).
check_build_located reject_issue1663_ptr_mut_immutable_local 8 "check: immutable binding"
check_build_located reject_issue1663_ptr_mut_immutable_struct 9 "check: immutable binding"
check_build_located reject_issue1663_ptr_mut_in_param 6 "check: immutable binding"
check_build_located reject_issue1663_ptr_mut_in_array_elem 8 "check: immutable binding"
check_build_located reject_issue1663_ptr_mut_immutable_global 8 "check: immutable binding"
check_build_located reject_dyn_over_ptr_mut_immutable 10 "check: immutable binding"
run_x86 accept_issue1663_ptr_mut_mutable 70
## #1700 (Functions §2.3): an `out` / `in out` argument is a place of the matching type; widening yields a
## value. The parent accepted all five; the narrower local and element trapped, the field place crashed.
check_build_located reject_issue1700_in_out_narrower_place 9 "type mismatch"
check_build_located reject_issue1700_out_narrower_place 8 "type mismatch"
check_build_located reject_issue1700_in_out_signedness 7 "type mismatch"
check_build_located reject_issue1700_in_out_field_place 8 "type mismatch"
check_build_located reject_issue1700_in_out_element_place 7 "type mismatch"
run issue1700_matching_place_and_widening 42
run_a64 issue1700_matching_place_and_widening 42
run_rv64 issue1700_matching_place_and_widening 42
run_wat issue1700_matching_place_and_widening 42
run issue1700_global_place_after_block 42
run_a64 issue1700_global_place_after_block 42
run_rv64 issue1700_global_place_after_block 42
## Issue #429 (Types §7 / Stdlib appendix §3.6 / Memory §3.3) — `str` IS the slice `[u8]`, so an
## element store into a `str` place is refused whatever the BINDING says: the AND rule reads a
## dereference step's permission off the POINTEE, and the writable slice spelling is `[mut T]`.
## On the parent all four backends accepted these and disagreed at RUN time (x86_64 139/SIGSEGV
## into `.rodata`, aarch64 and riscv64 133, wasm 134); the refusal now happens in `check`, so it
## is one answer for four backends and `emit_reject_has` proves nothing reaches stdout either.
## `reject_immutable_write`'s wording above is deliberately unchanged: where the FIRST failing
## AND-step is the binding itself, that fence still owns the diagnostic.
## `reject_str_elem_immutable` binds with `:=`, so ITS first failing AND-step is the binding: it
## reported `str element store` only while `check_expr` answered a string literal UNKNOWN and the
## binding fence could not see the local's type (#716). The `mut` spellings below own the pointee step.
check_build_located reject_str_elem_immutable 13 "immutable binding"
check_build_located reject_str_elem_mut_binding 11 "str element store"
check_build_located reject_str_elem_annotated_mut 12 "str element store"
## …and through a second NAME. The alias copies the two-word view, not the bytes, so it inherits
## the source's pointee permission; on the parent `t := s` re-opened the SIGSEGV for every spelling
## of `s`, INCLUDING a `str` parameter whose own direct `s[i] = v` the older fence already refused.
check_build_located reject_str_elem_alias 13 "str element store"
check_build_located reject_str_elem_param_alias 11 "str element store"
emit_reject_has aarch64 reject_str_elem_immutable "immutable binding"
emit_reject_has riscv64 reject_str_elem_immutable "immutable binding"
emit_reject_has wat reject_str_elem_immutable "immutable binding"
emit_reject_has aarch64 reject_str_elem_mut_binding "str element store"
emit_reject_has riscv64 reject_str_elem_mut_binding "str element store"
emit_reject_has wat reject_str_elem_mut_binding "str element store"
## The other half of the same fence: every place the specification DOES make writable keeps
## working, including the `str` READ that shares the indexing syntax.
run str_elem_mutable_places 57
check_accept check_struct_field_order
check_reject reject_check_unknown_struct_field
build_reject_has reject_export_mangled_collision "duplicate linker symbol at line 5"
check_reject reject_export_mangled_collision
emit_reject_has wat reject_export_mangled_collision "duplicate linker symbol at line 5"
emit_reject_has aarch64 reject_export_mangled_collision "duplicate linker symbol at line 5"
emit_reject_has riscv64 reject_export_mangled_collision "duplicate linker symbol at line 5"
check_reject reject_missing_result
check_reject reject_break_outside_loop
check_reject reject_continue_outside_loop
check_reject reject_return_type_mismatch
check_reject reject_atomic_ordering
check_reject reject_undefined_callee
check_reject reject_comptime_budget
check_reject reject_enum_local_as_scalar
check_reject reject_return_enum_as_scalar
check_accept accept_enum_local_used_as_enum
run accept_enum_local_used_as_enum 42
check_reject reject_nonexhaustive_match
check_accept accept_exhaustive_match
run accept_exhaustive_match 42
check_reject reject_nonexhaustive_value_match
check_accept accept_exhaustive_value_match
run accept_exhaustive_value_match 42
# Issue #557 / Control Flow §5.1 — exhaustiveness is decided from the scrutinee's TYPE, in each of the
# six spellings a scrutinee can take, not from the one bare-`Var` spelling the check used to require.
# Four of the six (inferred local, `deref(p)`, field, call) BUILD CLEANLY on the parent compiler and
# run to 1; the two that already refused are kept as the anchors of the set. The needle names the line
# so an unlocated diagnostic (the `deref` scrutinee has no span of its own) cannot pass the row.
build_reject_has issue557_nonexh_param "type mismatch at line 7"
check_reject issue557_nonexh_param
build_reject_has issue557_nonexh_annot_local "type mismatch at line 6"
check_reject issue557_nonexh_annot_local
build_reject_has issue557_nonexh_inferred_local "type mismatch at line 8"
check_reject issue557_nonexh_inferred_local
build_reject_has issue557_nonexh_deref_ptr "type mismatch at line 7"
check_reject issue557_nonexh_deref_ptr
# A reject fixture proves only the x86 surface (AGENTS.md). The `deref(p)` shape is the compiler's
# own idiom and the one #557 exists for, so the three non-x86 emitters are asked directly: each must
# refuse with the same located diagnostic and emit nothing.
emit_reject_has wat issue557_nonexh_deref_ptr "type mismatch at line 7"
emit_reject_has aarch64 issue557_nonexh_deref_ptr "type mismatch at line 7"
emit_reject_has riscv64 issue557_nonexh_deref_ptr "type mismatch at line 7"
build_reject_has issue557_nonexh_field "type mismatch at line 7"
check_reject issue557_nonexh_field
build_reject_has issue557_nonexh_call "type mismatch at line 6"
check_reject issue557_nonexh_call
# §5.2 — grouping is sugar, not a wildcard: an OR-pattern arm covers each alternative, and dropping
# one still leaves the `match` non-exhaustive.
build_reject_has issue557_nonexh_or_pattern_deref "type mismatch at line 7"
check_reject issue557_nonexh_or_pattern_deref
# The three over-rejection controls: a complete `match` with no `_`, a `_` default (§5.1 makes it
# exhaustive by construction), and OR-pattern groups — each over all six scrutinee spellings.
check_accept issue557_exhaustive_six_shapes
run issue557_exhaustive_six_shapes 42
check_accept issue557_wildcard_six_shapes
run issue557_wildcard_six_shapes 42
check_accept issue557_or_pattern_six_shapes
run issue557_or_pattern_six_shapes 42
# Issue #680 / Control Flow §5.1 — #557's residual: a scrutinee whose enum type arrives through a CALL
# or a `deref` and an unannotated local. Every one of the six built cleanly on the parent and ran to 42
# taking the `R` arm; the first is #557's former fail-open fixture, renamed now that it is refused. The
# needle names the line, as #557's rows do.
build_reject_has issue680_nonexh_value_local "type mismatch at line 13"
check_reject issue680_nonexh_value_local
build_reject_has issue680_nonexh_ptr_local "type mismatch at line 13"
check_reject issue680_nonexh_ptr_local
build_reject_has issue680_nonexh_deref_call "type mismatch at line 12"
check_reject issue680_nonexh_deref_call
build_reject_has issue680_nonexh_value_of_deref_call "type mismatch at line 13"
check_reject issue680_nonexh_value_of_deref_call
build_reject_has issue680_nonexh_value_of_deref_ptr "type mismatch at line 14"
check_reject issue680_nonexh_value_of_deref_ptr
build_reject_has issue680_nonexh_value_of_deref_annptr "type mismatch at line 14"
check_reject issue680_nonexh_value_of_deref_annptr
# `init_e := p_or(pc)` is the compiler's own spelling of the pointer-local shape; the three non-x86
# emitters are asked directly, since a reject fixture alone proves only the x86 surface.
emit_reject_has wat issue680_nonexh_ptr_local "type mismatch at line 13"
emit_reject_has aarch64 issue680_nonexh_ptr_local "type mismatch at line 13"
emit_reject_has riscv64 issue680_nonexh_ptr_local "type mismatch at line 13"
# The over-rejection control: all six spellings complete and `_`-free, plus a generic `Result` result
# through a call-bound local and a direct call, both of which must stay accepted.
check_accept issue680_exhaustive_six_shapes
run issue680_exhaustive_six_shapes 42
# Issue #660 / Control Flow §5.1 — a GENERIC callee whose result is one of its own type parameters
# (`-> T`, `-> ptr(mut T)`): the scrutinee's type is the type argument at T's position. All three built
# and ran to 42 on the parent with `B` uncovered.
build_reject_has issue660_nonexh_generic_ptr_local "type mismatch at line 9"
check_reject issue660_nonexh_generic_ptr_local
build_reject_has issue660_nonexh_generic_ptr_inline "type mismatch at line 7"
check_reject issue660_nonexh_generic_ptr_inline
build_reject_has issue660_nonexh_generic_value "type mismatch at line 7"
check_reject issue660_nonexh_generic_value
check_accept issue660_exhaustive_generic
run issue660_exhaustive_generic 42
# Issue #788 / Control Flow §5.1/§5.4 — the scrutinee shapes #557/#680/#660 left open: an array
# ELEMENT (`xs[i]` over a local or a parameter `[C; N]`), a `bool` missing `true` or `false`, an integer
# with only literal arms and no `_`, a range list short of the type's whole width, and a field read
# through a pointer (`deref(ptr(h)).t`, `deref(p).t`). Every one built on the parent (the two `deref`
# field shapes passed `check` and were refused only by the lowering, #716), and the value-position ones
# delivered 0 from a value no arm covers. Exhaustiveness is decided from the scrutinee's TYPE; the
# needle names the line, as #557's rows do.
build_reject_has issue788_nonexh_index_local "type mismatch at line 7"
check_reject issue788_nonexh_index_local
build_reject_has issue788_nonexh_index_param "type mismatch at line 6"
check_reject issue788_nonexh_index_param
build_reject_has issue788_nonexh_index_value "type mismatch at line 6"
check_reject issue788_nonexh_index_value
build_reject_has issue788_nonexh_bool_stmt "type mismatch at line 5"
check_reject issue788_nonexh_bool_stmt
build_reject_has issue788_nonexh_bool_value "type mismatch at line 5"
check_reject issue788_nonexh_bool_value
build_reject_has issue788_nonexh_int_lits_stmt "type mismatch at line 5"
check_reject issue788_nonexh_int_lits_stmt
build_reject_has issue788_nonexh_int_lits_value "type mismatch at line 5"
check_reject issue788_nonexh_int_lits_value
build_reject_has issue788_nonexh_int_lits_wide "type mismatch at line 4"
check_reject issue788_nonexh_int_lits_wide
build_reject_has issue788_nonexh_int_range_i8 "type mismatch at line 5"
check_reject issue788_nonexh_int_range_i8
build_reject_has issue788_nonexh_deref_addr_field "type mismatch at line 8"
check_reject issue788_nonexh_deref_addr_field
build_reject_has issue788_nonexh_deref_ptr_field "type mismatch at line 6"
check_reject issue788_nonexh_deref_ptr_field
# A reject fixture proves only the x86 surface (AGENTS.md): the three non-x86 emitters are asked
# directly for the silent-wrong-value shapes (array element, `bool` and integer in value position).
emit_reject_has wat issue788_nonexh_index_value "type mismatch at line 6"
emit_reject_has aarch64 issue788_nonexh_index_value "type mismatch at line 6"
emit_reject_has riscv64 issue788_nonexh_index_value "type mismatch at line 6"
emit_reject_has wat issue788_nonexh_bool_value "type mismatch at line 5"
emit_reject_has aarch64 issue788_nonexh_bool_value "type mismatch at line 5"
emit_reject_has riscv64 issue788_nonexh_bool_value "type mismatch at line 5"
emit_reject_has wat issue788_nonexh_int_lits_value "type mismatch at line 5"
emit_reject_has aarch64 issue788_nonexh_int_lits_value "type mismatch at line 5"
emit_reject_has riscv64 issue788_nonexh_int_lits_value "type mismatch at line 5"
# The over-rejection controls: every shape above written exhaustively — complete array-element
# matches, `true` + `false` (and `true | false`), literals with a `_`, and ranges covering the whole
# width of `u8`, `i8` and `u16` — stays accepted and runs; the complete `deref(ptr(h)).t` match passes
# `check` (its build is #716's lowering refusal, unchanged).
check_accept issue788_exhaustive_controls
run issue788_exhaustive_controls 42
check_accept issue788_exhaustive_deref_addr_field
# Issue #805 / Control Flow §5.1/§5.4 — #788's residual shapes: a `char` with literal arms only, an
# element of a COPIED array (`ys := xs`) and of a struct FIELD array (`h.arr[i]`), and range lists that
# stop short of a 64-bit width (`u64`, `usize`, `i64`). Every one passed `check` on the parent, and the
# ones that build delivered 0 from a value no arm covers. The needle names the `match` line.
build_reject_has issue805_nonexh_char "type mismatch at line 4"
check_reject issue805_nonexh_char
build_reject_has issue805_nonexh_index_copy "type mismatch at line 7"
check_reject issue805_nonexh_index_copy
build_reject_has issue805_nonexh_index_field "type mismatch at line 8"
check_reject issue805_nonexh_index_field
build_reject_has issue805_nonexh_u64_range "type mismatch at line 4"
check_reject issue805_nonexh_u64_range
build_reject_has issue805_nonexh_usize_range "type mismatch at line 3"
check_reject issue805_nonexh_usize_range
build_reject_has issue805_nonexh_i64_range "type mismatch at line 4"
check_reject issue805_nonexh_i64_range
# A reject fixture proves only the x86 surface (AGENTS.md): the three non-x86 emitters are asked
# directly for the field-array element and the `u64` range.
emit_reject_has wat issue805_nonexh_index_field "type mismatch at line 8"
emit_reject_has aarch64 issue805_nonexh_index_field "type mismatch at line 8"
emit_reject_has riscv64 issue805_nonexh_index_field "type mismatch at line 8"
emit_reject_has wat issue805_nonexh_u64_range "type mismatch at line 4"
emit_reject_has aarch64 issue805_nonexh_u64_range "type mismatch at line 4"
emit_reject_has riscv64 issue805_nonexh_u64_range "type mismatch at line 4"
# Over-rejection controls: `char` with `_`, a complete field-array element match and full `i64`
# ranges run; full `u64`/`usize` ranges and a complete `ys := xs` element match pass `check` (their
# run-time halves are #806 and a lowering refusal, respectively).
check_accept issue805_exhaustive_controls
run issue805_exhaustive_controls 42
check_accept issue805_exhaustive_wide_ranges
check_accept issue805_exhaustive_index_copy
# Issue #716 — a `match` arm naming an enum variant, over a scrutinee whose enum type the x86_64
# lowering cannot see, compared against tag 0: the first variant matched by coincidence and every
# other took no arm. The three built and ran to 1 on the parent; each is now a located refusal. The
# control is the spelling the diagnostic recommends.
build_reject_has reject_enum_match_deref_local "cannot see the scrutinee's enum type"
build_reject_has reject_enum_match_value_of_deref "cannot see the scrutinee's enum type"
# `reject_enum_match_generic_deref` is built on the shared IR since #1723: its run row is with the #1723 rows.
run accept_enum_match_param_deref 42
# …and the same `match deref(q)` over an ANNOTATED pointer-to-enum LOCAL, which the lowering now
# binds like the parameter; `G` is variant 1, so the parent's integer path returned 1 here, silently.
run accept_enum_match_deref_annotated_local 42
# Issue #795 — an array LITERAL passed straight to a `[u8|i8; N]` parameter is staged as packed bytes,
# the layout the callee reads; it was staged one word per element and `f([1, 7])` read 0 for `xs[1]`.
# Register and stack argument positions, a 10-byte literal, `i8` and runtime-valued elements.
run issue795_byte_array_literal_arg 42
# Issue #804 / Types §9.1, Declarations §3.2/§3.4 — an unannotated `a := [1, 7]` is an `[i64; N]`
# (its literals had no context); passing it where `[u8; N]` or `[u64; N]` is declared is a located type
# mismatch. The `[u8; 2]` case read 0 on the parent. The control keeps the annotated and the
# `[i64; N]` forms accepted.
build_reject_has issue804_default_int_array_arg "type mismatch at line 8"
check_reject issue804_default_int_array_arg
build_reject_has issue804_default_int_array_arg_u64 "type mismatch at line 6"
check_reject issue804_default_int_array_arg_u64
emit_reject_has wat issue804_default_int_array_arg "type mismatch at line 8"
emit_reject_has aarch64 issue804_default_int_array_arg "type mismatch at line 8"
emit_reject_has riscv64 issue804_default_int_array_arg "type mismatch at line 8"
check_accept issue804_default_int_array_ok
run issue804_default_int_array_ok 42
# Issue #803 / Types §9.1 — an array literal's elements are range-checked in the declared element type
# (an annotated binding, an array parameter), located at the element; `[1, 300]` for `[u8; 2]` was
# accepted and read 44. The control keeps elements at the bounds of `u8`, `i8` and `u16` accepted.
build_reject_has issue803_array_lit_range_local "type mismatch at line 5"
check_reject issue803_array_lit_range_local
build_reject_has issue803_array_lit_range_arg "type mismatch at line 5"
check_reject issue803_array_lit_range_arg
build_reject_has issue803_array_lit_range_neg "type mismatch at line 4"
check_reject issue803_array_lit_range_neg
emit_reject_has wat issue803_array_lit_range_local "type mismatch at line 5"
emit_reject_has aarch64 issue803_array_lit_range_local "type mismatch at line 5"
emit_reject_has riscv64 issue803_array_lit_range_local "type mismatch at line 5"
check_accept issue803_array_lit_range_ok
run issue803_array_lit_range_ok 42
# Issue #857 / Comptime §10 + Types §6.2 — a type function (`Option`, `Result`, a user `Box := fn(T : type)
# -> type {…}`) or the `ptr` constructor written WITHOUT its arguments is not a `type`; it was accepted in
# a parameter, a result, a local annotation, a struct field and an enum payload (single and multi). Each
# reject is located at the bare name; the control keeps every applied spelling accepted and runs to 42.
build_reject_has issue857_unapplied_param 'type function `Option` is not a type until it is applied'
check_reject_has issue857_unapplied_param "at line 3 in issue857_unapplied_param"
build_reject_has issue857_unapplied_ret 'type function `Option` is not a type until it is applied'
check_reject_has issue857_unapplied_ret "at line 3 in issue857_unapplied_ret"
build_reject_has issue857_unapplied_local 'type function `Option` is not a type until it is applied'
check_reject_has issue857_unapplied_local "at line 4 in issue857_unapplied_local"
build_reject_has issue857_unapplied_field 'type function `Option` is not a type until it is applied'
check_reject_has issue857_unapplied_field "at line 3 in issue857_unapplied_field"
build_reject_has issue857_unapplied_payload 'type function `Option` is not a type until it is applied'
check_reject_has issue857_unapplied_payload "at line 3 in issue857_unapplied_payload"
build_reject_has issue857_unapplied_payload_multi 'type function `Option` is not a type until it is applied'
check_reject_has issue857_unapplied_payload_multi "at line 3 in issue857_unapplied_payload_multi"
build_reject_has issue857_unapplied_user_generic 'type function `Box` is not a type until it is applied'
check_reject_has issue857_unapplied_user_generic "at line 4 in issue857_unapplied_user_generic"
build_reject_has issue857_unapplied_result 'type function `Result` is not a type until it is applied'
check_reject_has issue857_unapplied_result "at line 3 in issue857_unapplied_result"
build_reject_has issue857_unapplied_ptr 'type function `ptr` is not a type until it is applied'
check_reject_has issue857_unapplied_ptr "at line 3 in issue857_unapplied_ptr"
build_reject_has issue857_unapplied_ptr_field 'type function `ptr` is not a type until it is applied'
check_reject_has issue857_unapplied_ptr_field "at line 2 in issue857_unapplied_ptr_field"
emit_reject_has wat issue857_unapplied_param 'type function `Option` is not a type until it is applied'
emit_reject_has aarch64 issue857_unapplied_payload 'type function `Option` is not a type until it is applied'
emit_reject_has riscv64 issue857_unapplied_payload_multi 'type function `Option` is not a type until it is applied'
check_accept issue857_applied_ok
run issue857_applied_ok 42
# Issue #752 — `x := <call>?` over a multi-word Ok payload binds every payload word (x86_64 returned 0).
run issue752_try_multiword_payload 42
build_reject_has reject_try_multiword_value "multi-word Ok payload"
# Issue #771 — a `match` directly on a call returning `Result(S, E)` with a 3+-word struct payload. The
# match scratch held two words and the rest were stored over the neighbouring locals (the first row ran
# to 1 on the parent, a silent wrong value) or, with too few locals below it, the build aborted (the
# second row, exit 1). The scratch level is now sized from the widest enum a direct call match stages.
run issue771_result_call_match_neighbour 42
run issue771_result_call_match_wide 42
# Issue #794 — a text-lowered callee overwrote %rbx/%r12/%r13, which the ABI makes callee-saved and in
# which a register-allocated caller keeps values live across the call (ran to 8 on the parent).
run issue794_callee_saved_registers 42
# Issue #800 — a one-word struct PARAMETER used where its single word is the whole value (an enum or
# `Result` payload, `==`, a whole-struct store into a field or through a pointer) was read as the pointer
# its by-reference slot holds. The parent built both and ran each to 2 where 42 was due (the first check:
# the payload carried an address; `s == t` compared addresses). The other backends trap on both.
run issue800_onewords_struct_param_payload 42
run issue800_onewords_struct_param_scalar 42
# Issue #773 — a local copied into another and back (`b := a` then `a = b`, and the swap of two locals)
# crashed the aarch64 and riscv64 COMPILERS with SIGSEGV: their local struct-type scan took the
# reassignment as a type source and recursed round the copy cycle. The parent's twins exit 139 at build;
# x86_64 and wasm ran it to 42 before and after.
run issue773_copy_back_local 42
# Issue #817 — a struct local declared without an initializer (`mut p : P`, then `p = P(..)`) was given a
# one-word slot on aarch64/riscv64, so its later fields overwrote the next local (a copy read 80 for 42;
# the parent's twins ran this to 2). x86_64 and wasm ran it to 42 before and after.
run issue817_uninit_struct_copy 42
# Issue #792 — an enum or `Option(u64)` field read through a pointer (`deref(p).f`): returned by value,
# passed straight as an argument, a payload enum, and an `Option(u64)` field that was laid out one word
# short. The parent built it and ran it to 2 (the null enum took the wrong arm); the twins trap.
run issue792_enum_field_through_ptr 42
# Issue #790 — a multi-word enum copied through pointers (`deref(dst) = deref(src)`, and a local bound
# from `deref(src)`): the parent copied neither tag nor payload and refused the inferred binding's
# `match` (build exit 1; without that check it ran to 2); the twins trap.
run issue790_enum_copy_through_deref 42
# Issue #791 — an aggregate field read straight off a struct-returning call (`is_c(mk().kind)`), as an
# argument and returned by value. The parent crashed with SIGSEGV at the first check; the twins trap.
run issue791_call_result_agg_field 42
## #1228 — a sub-word field read straight off a struct-returning call (`mk(1).eek`): the return registers
## carry the byte image, and the read picked a register per field. NON-VACUOUS: on the parent `c4e20937`
## (x86_64) it exits 10.
run issue1228_call_field_subword 42
# Control Flow §5.4 — range patterns (a..b / a..=b) and OR-patterns (p | q | r).
run range_int_match 42
run or_pattern_match 42
run match_mixed_arm 42
check_accept accept_range_exhaustive
# Issue #806 — a range arm over a `u64`/`usize` scrutinee compares UNSIGNED: a bound at or above 2^63
# was read as negative, so `10..=18446744073709551615` never matched `u64::MAX`. An `i64` range stays
# signed in the same program.
run issue806_u64_range_high_bound 42
check_reject reject_range_nonexhaustive
build_reject_has or_pattern_bind_reject "OR-pattern alternative may not bind a payload"
# Control Flow §5.4 / #673 — an OR-pattern's alternatives SHARE one body node, so every data walk
# reached that body once per alternative and DEFINED its `.rodata` cell that many times. The three
# rows are one measurement: the reproducer (two alternatives, one literal), the family case (four
# alternatives, two DIFFERENT literals plus a float and nested control flow, so a fix that collapsed
# identical text would not pass), and the over-rejection control (the same two bodies written as two
# SEPARATE arms, whose literals are distinct nodes and must keep distinct cells). `run` also puts the
# first two on the aarch64/riscv64 sweeps, which refused the same object at `as`; `run_wat_out` covers
# wasm, where the cell is addressed by a computed offset rather than a symbol, so the duplicate was
# legal and silent — three `(data …)` segments at one address instead of a build failure.
check_accept or_pattern_arm_string_literal
run or_pattern_arm_string_literal 7
run_wat_out or_pattern_arm_string_literal 'two' 7
check_arm_rodata_labels or_pattern_arm_string_literal 'two' 7
check_accept or_pattern_arm_two_literals
run or_pattern_arm_two_literals 42
run_wat_out or_pattern_arm_two_literals $'two\nthree' 42
check_arm_rodata_labels or_pattern_arm_two_literals $'two\nthree' 42
run or_pattern_arm_literal_control 42
run_wat_out or_pattern_arm_literal_control 'two' 42
check_arm_rodata_labels or_pattern_arm_literal_control 'two' 42
check_reject reject_limit_unknown
check_accept accept_limit_no_opt
check_limit_named reject_limit_no_comptime 4 "@limits(no_comptime) violation"
check_accept accept_limit_no_comptime
run accept_limit_no_comptime 42
check_reject reject_limit_multi
check_reject reject_limit_no_alloc
check_accept accept_limit_no_alloc
run accept_limit_no_alloc 42
check_reject reject_limit_freestanding
check_accept accept_limit_freestanding
run accept_limit_freestanding 42
## FND-10 / Overview §3 — file limits must see ambient std capability calls and
## their trailing-expression/alloc-with forms, not only raw syscall/allocate names.
check_limit_named reject_limit_no_alloc_std_arena 4 "@limits(no_alloc) violation"
check_limit_named reject_limit_no_alloc_std_arena_tail 4 "@limits(no_alloc) violation"
check_limit_named reject_limit_freestanding_std_io 4 "@limits(freestanding) violation"
check_limit_named reject_limit_freestanding_std_io_tail 4 "@limits(freestanding) violation"
check_accept accept_limit_no_alloc_freestanding
run accept_limit_no_alloc_freestanding 42
## Types §4.2/§4.3/§4.6 + Declarations §3.1/§3.4 -- an annotated binding's declared type did not constrain
## its initializer, so `alatyr check` returned rc 0 with NO output for `x : u64 = "nope"` and the built
## program then produced a SILENT WRONG VALUE. The annotation was never misread (`x : u64 = 7` was always
## right): check_expr's arm list is non-exhaustive and reordered, so a string literal came back as tag 0 =
## UNKNOWN, and unknown is compatible with EVERYTHING by the poison-tolerance rule. The reject is a
## WHITELIST of proven-incompatible pairs, never `not tag_compat`, so an unresolvable sink stays accepted.
## The accept_* half is the load-bearing half: it locks that widening, brands, generic instances,
## `p : ptr(u8) = 0` (the MEM-7/8 usize<->ptr seam) and `[u8;N] = embed(...)` are NOT false-rejected --
## embed folds to a StrLit NODE while its spec surface is [u8;N], and it false-rejected in a first draft.
check_located reject_ann_str_into_int 6
check_located reject_ann_str_into_bool 3
check_located reject_ann_str_into_int_mut 3
check_located reject_ann_bool_into_int 5
check_located reject_ann_str_into_ptr 5
check_located reject_ann_array_into_int 4
check_located reject_ann_int_into_array 4
check_located reject_ann_global_str_into_int 4
check_located reject_ann_call_str_ret_into_int 8
check_located reject_ann_str_into_struct 6
check_located reject_ann_struct_into_str 4
check_accept accept_ann_str_binding
check_accept accept_ann_conforming
check_accept accept_ann_global_conforming
## CORRECTION: this was NOT a silent miscompile. `f("ok")` never LINKED -- overload_args_match left a
## StrLit a full wildcard, both candidates matched, resolution returned -1, no name suffix was emitted and
## `ld` reported an undefined reference. The driver's rc 14 for a link failure merely READ like `b.len()`
## answering 14, which fooled two independent readings. Fixed; now runs, so it is promoted from
## check-only to a real run.
run accept_ann_call_overloaded 9
check_accept accept_ann_brand_and_generic
issue299_brand_identity_test
issue299_nested_field_store_test
issue299_brand_probe_census_test
issue299_brand_refusal_matrix_test
issue564_ctor_literal_range_test
## Issue #564 — the four-backend witnesses for the constructor-literal refusal. The matrix row above is
## `check`-level and lives in a private scratch directory; these two tracked sources give the per-file
## corpus oracle and the cross-target sweeps a row each, because a reject fixture on its own does not
## prove that the non-x86 EMIT surfaces refuse too — hence the three `emit_reject_has` rows beside the
## `-o` one. The accept row carries the three controls with their asserted values, negatives included.
build_reject_has reject_ctor_literal_range "type mismatch at line 7 in reject_ctor_literal_range"
## …and the three §8-breadth spellings this refusal took away from `conv_narrow`, `conv_signed` and
## `int_narrow_conv`. Each ran to 42 on all four backends on the parent — the exact number its origin
## row asserted — so each is kept here as its own four-surface reject rather than deleted with the
## rewrite (#527: a fixture asserting success on a shape another ticket obliges the compiler to refuse
## freezes the defect into a contract, and these three had already reached the oracle).
build_reject_has reject_conv_narrow_literal "type mismatch at line 7 in reject_conv_narrow_literal"
emit_reject_has wat reject_conv_narrow_literal "type mismatch at line 7 in reject_conv_narrow_literal"
emit_reject_has aarch64 reject_conv_narrow_literal "type mismatch at line 7 in reject_conv_narrow_literal"
emit_reject_has riscv64 reject_conv_narrow_literal "type mismatch at line 7 in reject_conv_narrow_literal"
build_reject_has reject_conv_signed_literal "type mismatch at line 6 in reject_conv_signed_literal"
emit_reject_has wat reject_conv_signed_literal "type mismatch at line 6 in reject_conv_signed_literal"
emit_reject_has aarch64 reject_conv_signed_literal "type mismatch at line 6 in reject_conv_signed_literal"
emit_reject_has riscv64 reject_conv_signed_literal "type mismatch at line 6 in reject_conv_signed_literal"
build_reject_has reject_int_narrow_conv_literal "type mismatch at line 9 in reject_int_narrow_conv_literal"
emit_reject_has wat reject_int_narrow_conv_literal "type mismatch at line 9 in reject_int_narrow_conv_literal"
emit_reject_has aarch64 reject_int_narrow_conv_literal "type mismatch at line 9 in reject_int_narrow_conv_literal"
emit_reject_has riscv64 reject_int_narrow_conv_literal "type mismatch at line 9 in reject_int_narrow_conv_literal"
emit_reject_has wat reject_ctor_literal_range "type mismatch at line 7 in reject_ctor_literal_range"
emit_reject_has aarch64 reject_ctor_literal_range "type mismatch at line 7 in reject_ctor_literal_range"
emit_reject_has riscv64 reject_ctor_literal_range "type mismatch at line 7 in reject_ctor_literal_range"
check_accept accept_ctor_literal_range
run accept_ctor_literal_range 42
## Issue #602 — the Types §9.1 NEGATIVE-literal refusal. The breadth matrix above is per-shape and
## lives in a private scratch directory; these rows give the per-file corpus oracle and the
## cross-target sweeps a tracked source each. The three reject sources carry the four-surface
## witness (the `-o` build plus the three non-x86 emit entry points), because a reject fixture on
## its own does not prove that the non-x86 EMIT surfaces refuse too.
issue602_negative_literal_range_test
build_reject_has reject_neg_lit_range_ann "type mismatch at line 13 in reject_neg_lit_range_ann"
emit_reject_has wat reject_neg_lit_range_ann "type mismatch at line 13 in reject_neg_lit_range_ann"
emit_reject_has aarch64 reject_neg_lit_range_ann "type mismatch at line 13 in reject_neg_lit_range_ann"
emit_reject_has riscv64 reject_neg_lit_range_ann "type mismatch at line 13 in reject_neg_lit_range_ann"
check_reject_has reject_neg_lit_range_ann "type mismatch at line 13 in reject_neg_lit_range_ann"
build_reject_has reject_neg_lit_range_ctor "type mismatch at line 13 in reject_neg_lit_range_ctor"
emit_reject_has wat reject_neg_lit_range_ctor "type mismatch at line 13 in reject_neg_lit_range_ctor"
emit_reject_has aarch64 reject_neg_lit_range_ctor "type mismatch at line 13 in reject_neg_lit_range_ctor"
emit_reject_has riscv64 reject_neg_lit_range_ctor "type mismatch at line 13 in reject_neg_lit_range_ctor"
check_reject_has reject_neg_lit_range_ctor "type mismatch at line 13 in reject_neg_lit_range_ctor"
build_reject_has reject_neg_lit_range_unsigned "type mismatch at line 12 in reject_neg_lit_range_unsigned"
emit_reject_has wat reject_neg_lit_range_unsigned "type mismatch at line 12 in reject_neg_lit_range_unsigned"
emit_reject_has aarch64 reject_neg_lit_range_unsigned "type mismatch at line 12 in reject_neg_lit_range_unsigned"
emit_reject_has riscv64 reject_neg_lit_range_unsigned "type mismatch at line 12 in reject_neg_lit_range_unsigned"
check_reject_has reject_neg_lit_range_unsigned "type mismatch at line 12 in reject_neg_lit_range_unsigned"
## The accept half: the asymmetric boundary, the `unchecked` grant, and the two silent wrong values
## the same normalisation closes. `run` puts each on all four backends (the sweeps read `^run [a-z]`).
check_accept accept_neg_lit_range_edges
run accept_neg_lit_range_edges 42
check_accept accept_neg_lit_unchecked_wrap
run accept_neg_lit_unchecked_wrap 42
## #637 — `mut G := -9` materialised 0 in `.data` on x86_64 and wasm and trapped 133 on
## aarch64/riscv64; #638 — `comptime for i in -2..2` unrolled 0, 1 instead of -2, -1, 0, 1. Both are
## silent wrong values from the same AST representation, and both are closed by normalising it.
check_accept accept_neg_lit_global_mut
run accept_neg_lit_global_mut 42
check_accept accept_neg_lit_comptime_for
run accept_neg_lit_comptime_for 42
## The ADJACENCY GUARD. `fmt_check` is the row that matters here: it is the only stage that can see
## `fmt` rewriting a program into one that no longer parses, which is what the fold does without the
## guard. `run` pins the values so a rendering that reparsed to a different program is caught twice.
fmt_check fmt_neg_lit_adjacency
check_accept fmt_neg_lit_adjacency
run fmt_neg_lit_adjacency 42
## Issue #299 — the four-backend witnesses for the refusal. The matrix row above is `check`-level and
## lives in a private scratch directory; these four tracked sources give the per-file corpus oracle and
## the cross-target sweeps a row each, because a reject fixture on its own does not prove that the
## non-x86 emit surfaces refuse too — hence the three `emit_reject_has` rows beside the `-o` one.
build_reject_has reject_brand_sibling_sink "implicit brand conversion"
emit_reject_has wat reject_brand_sibling_sink "implicit brand conversion"
emit_reject_has aarch64 reject_brand_sibling_sink "implicit brand conversion"
emit_reject_has riscv64 reject_brand_sibling_sink "implicit brand conversion"
## …and the same four-surface witness for the two FIELD sinks: the struct-field STORE (`s.x = b`,
## a place-path write the landed refusal's value sinks never saw) and the B1R direction through a
## FIELD READ (`fld : u64 = s.x`, whose brand identity the recovery had no fourth source for).
build_reject_has reject_brand_field_store_sink "implicit brand conversion"
emit_reject_has wat reject_brand_field_store_sink "implicit brand conversion"
emit_reject_has aarch64 reject_brand_field_store_sink "implicit brand conversion"
emit_reject_has riscv64 reject_brand_field_store_sink "implicit brand conversion"
build_reject_has reject_brand_field_read_sink "implicit brand conversion"
emit_reject_has wat reject_brand_field_read_sink "implicit brand conversion"
emit_reject_has aarch64 reject_brand_field_read_sink "implicit brand conversion"
emit_reject_has riscv64 reject_brand_field_read_sink "implicit brand conversion"
## …and for the ENUM-VARIANT PAYLOAD of an ARITY-1 variant (`E.One(b)`). `FieldDecl` records one
## payload type span per variant, filled from the FIRST component, so an arity-1 variant's declared
## type IS in the AST — the belief that it was not is why this sink outlived the two above. A
## multi-component variant keeps no per-component type and stays open in `accept_brand_unrefused_sinks`.
build_reject_has reject_brand_enum_payload_sink "implicit brand conversion"
emit_reject_has wat reject_brand_enum_payload_sink "implicit brand conversion"
emit_reject_has aarch64 reject_brand_enum_payload_sink "implicit brand conversion"
emit_reject_has riscv64 reject_brand_enum_payload_sink "implicit brand conversion"
## …and the same four-surface witness for the ARRAY-LITERAL ELEMENT sink (`xs : [2]A = [b, b]`). Its
## cause was not the classifier: `resolve_ty` answers tag 7 for the whole `[2]A` annotation and never
## extracted an element type, so no declared sink type existed to judge an element against. The
## `check` row carries the LOCATED needle on purpose — it names the crossing's own line, so a refusal
## that fired on the LEGAL `[2]A` control one line above it fails this row instead of passing it.
check_reject_has reject_brand_array_element_sink "at line 42 in reject_brand_array_element_sink"
build_reject_has reject_brand_array_element_sink "implicit brand conversion"
emit_reject_has wat reject_brand_array_element_sink "implicit brand conversion"
emit_reject_has aarch64 reject_brand_array_element_sink "implicit brand conversion"
emit_reject_has riscv64 reject_brand_array_element_sink "implicit brand conversion"
## …and the same four-surface witness for the MODULE-LEVEL value declaration sink (`G : A = B(1)`),
## the one value sink that is judged at the DECL site because a module binding carries no dedicated
## type field and `check_stmts` therefore never walks it.
build_reject_has reject_brand_module_global_sink "implicit brand conversion"
emit_reject_has wat reject_brand_module_global_sink "implicit brand conversion"
emit_reject_has aarch64 reject_brand_module_global_sink "implicit brand conversion"
emit_reject_has riscv64 reject_brand_module_global_sink "implicit brand conversion"
## …and the COMPOSITION of those two, which neither slice gated on its own: a MODULE-LEVEL value
## declaration annotated with an ARRAY. The `check_decl` hook is what finds a sink there at all, and
## the tag-7 element walker is what takes `[2]A` apart and judges each element; before either, a
## tag-7 declared type reached the scalar judge and refused nothing. The `check` row carries the
## LOCATED needle for the same reason the array row above does — it names the crossing's own line,
## so a refusal that fired on the LEGAL module-level `[2]A` control instead would fail this row.
check_reject_has reject_brand_module_array_element_sink "at line 33 in reject_brand_module_array_element_sink"
build_reject_has reject_brand_module_array_element_sink "implicit brand conversion"
emit_reject_has wat reject_brand_module_array_element_sink "implicit brand conversion"
emit_reject_has aarch64 reject_brand_module_array_element_sink "implicit brand conversion"
emit_reject_has riscv64 reject_brand_module_array_element_sink "implicit brand conversion"
## …and the same four-surface witness for the DECLARED RESULT sink at a FIXED-ARRAY type
## (`mk := fn() -> [A; 2] { [B(1), B(2)] }`, #687). Its cause was neither the classifier nor the
## element walk — both were already right — but the SPAN the walk was handed: the parser records a
## `[…]` result type as its `[` head token, so `Decl.ret_tl` is 1 and there was no element type to
## read out of it. The two rows are two different WALKERS over that same truncated pair: a trailing
## expression is judged at `check_fn`'s declared-result site, an early `return` by `ret_sink_err`.
## Both `check` rows carry the LOCATED needle, so a refusal that fired on the LEGAL control one line
## above the crossing fails the row instead of passing it.
check_reject_has reject_brand_array_result_sink "at line 46 in reject_brand_array_result_sink"
build_reject_has reject_brand_array_result_sink "implicit brand conversion"
emit_reject_has wat reject_brand_array_result_sink "implicit brand conversion"
emit_reject_has aarch64 reject_brand_array_result_sink "implicit brand conversion"
emit_reject_has riscv64 reject_brand_array_result_sink "implicit brand conversion"
check_reject_has reject_brand_array_result_return_sink "at line 28 in reject_brand_array_result_return_sink"
build_reject_has reject_brand_array_result_return_sink "implicit brand conversion"
emit_reject_has wat reject_brand_array_result_return_sink "implicit brand conversion"
emit_reject_has aarch64 reject_brand_array_result_return_sink "implicit brand conversion"
emit_reject_has riscv64 reject_brand_array_result_return_sink "implicit brand conversion"
## Issue #583 slice 7a — the direct `if` branch guard over two SIBLING brand locals, when both are
## `mut`. It compared each local's raw tag byte, `+128` flag included, so a `mut` brand never counted
## as one there and the crossing compiled clean; the located `check` row names the `if`'s own line.
check_reject_has reject_brand_mut_sibling_if "type mismatch at line 15 in reject_brand_mut_sibling_if"
build_reject_has reject_brand_mut_sibling_if "type mismatch"
emit_reject_has wat reject_brand_mut_sibling_if "type mismatch"
emit_reject_has aarch64 reject_brand_mut_sibling_if "type mismatch"
emit_reject_has riscv64 reject_brand_mut_sibling_if "type mismatch"
check_accept accept_brand_explicit_conversions
run accept_brand_explicit_conversions 42
check_accept accept_brand_require_identity
run accept_brand_require_identity 42
check_accept accept_brand_unrefused_sinks
run accept_brand_unrefused_sinks 42
## Issue #698 — an ARRAY parameter (`xs : [A; 2]`) and a whole array LOCAL at a `[A; N]` sink. The
## parent built all three and ran them to the sibling's values (32, 32, 22).
build_reject_has reject_brand_array_param_literal "implicit brand conversion"
check_reject reject_brand_array_param_literal
build_reject_has reject_brand_array_param_local "implicit brand conversion"
check_reject reject_brand_array_param_local
build_reject_has reject_brand_array_bind_local "implicit brand conversion"
check_reject reject_brand_array_bind_local
emit_reject_has wat reject_brand_array_param_literal "implicit brand conversion"
emit_reject_has aarch64 reject_brand_array_param_literal "implicit brand conversion"
emit_reject_has riscv64 reject_brand_array_param_literal "implicit brand conversion"
check_accept accept_brand_array_param
run accept_brand_array_param 42
## Issue #563 — a literal meeting a brand annotation is judged against the brand's kernel type: accepted
## where it fits (refused on the parent), refused where it does not fit, is float-spelled, or is a `str`
## (the last two ran on the parent, to 1 and to 1).
check_accept accept_brand_literal_annotation
run accept_brand_literal_annotation 42
check_located reject_brand_literal_range 5
check_located reject_brand_float_literal_int 5
check_located reject_brand_str_literal 5
build_reject reject_brand_float_literal_int
build_reject reject_brand_str_literal
## Issue #299 — EVERY component of an enum-variant payload is a brand sink, not only an arity-1
## variant's one; the parent ran all three of these to the crossed values (9, 9, 4).
build_reject_has reject_brand_payload_component_sink "implicit brand conversion"
build_reject_has reject_brand_payload_component2_sink "implicit brand conversion"
build_reject_has reject_brand_payload_component2_b1r "implicit brand conversion"
emit_reject_has wat reject_brand_payload_component2_sink "implicit brand conversion"
emit_reject_has aarch64 reject_brand_payload_component2_sink "implicit brand conversion"
emit_reject_has riscv64 reject_brand_payload_component2_sink "implicit brand conversion"
check_accept accept_brand_payload_components
run accept_brand_payload_components 42
## The LEGAL half of the composition row above. Its assertions are deliberately SPLIT across two
## scopes — module scope proves the element walker ACCEPTS a legal `[2]A`, the local proves the value
## path is right — because #674 makes a module-level array of a BRAND read all-zero today. The
## fixture's own header says so at length; do not "fix" the asymmetry here either.
check_accept accept_brand_module_array_legal
run accept_brand_module_array_legal 42
## The RUNNING legal half of the declared fixed-array result rows above: a `[A; 2]` result built the
## explicit way, in both walkers, must stay accepted once the element walk can finally see it. The
## two reject fixtures prove the refusal fires and where; only this row proves it does not fire on a
## legal result, and it runs, so a refusal that merely moved to another phase cannot pass it.
check_accept accept_brand_array_result_legal
run accept_brand_array_result_legal 17
run accept_ann_str_binding 9
run accept_ann_conforming 7
run accept_ann_global_conforming 9
run accept_ann_brand_and_generic 12
check_accept issue171_global_const_str
run issue171_global_const_str 42
## Types §4.2/§4.3 + Functions §2.3 -- a call ARGUMENT was not judged against its PARAMETER: 16 shapes
## passed `check` with rc 0 and no diagnostic, 12 producing a silent WRONG VALUE and 4 a silent SIGSEGV.
## The Call arm DOES compare via ty_compat -- what was dropped is the argument's LITERAL FORM: check_expr's
## arm list is non-exhaustive and reordered, so StrLit/BoolLit/ArrayLit/StructLit/EnumLit arguments came
## back tag 0 = UNKNOWN, and unknown is compatible with everything by poison tolerance. (An Expr::Num
## argument, whose arm DOES dispatch, was already caught -- see reject_call_arg_type.) Judged by the SAME
## ann_lit_incompatible whitelist as the annotated-binding half; anything unclassifiable stays ACCEPTED.
## The accept_* half is load-bearing: overloads, generics, variadics, in-out, defaults, brands, the
## MEM-7/8 usize<->ptr seam, `embed` into [u8;N] and UFCS must NOT be false-rejected.
## Functions §5 -- single-file `check` could not SEE a UFCS call: `check_files` built its PC with an EMPTY
## enum table, so `parser.al:2050` took `enums_known == false`, set is_ctor and parsed `Var.method(args)` as
## an EnumLit rather than a Call. EIGHT checks were escaping through that, six of them PRE-EXISTING (arity
## both directions, undefined callee, unbound receiver, and -- worst -- an ill-typed ORDINARY call nested in
## a UFCS argument list, because the whole argument subtree went unvisited). Each row was verified against
## its DIRECT twin, which rejected. The package path already did the two-pass parse; this gives the
## single-file path the same shape.
## Declarations §2.3 -- an unknown `@name` in DECLARATION-PREFIX position was consumed and DROPPED by the
## parser's prefix loop, so `@bogusattr X := 42` and, worse, a TYPO of a real attribute (`@pcked`) compiled
## clean: the property the author declared was silently replaced by none. The check lives in SEMA, against
## the RESOLVED DECLARATION SET, because the library attribute set is OPEN (CT-10) -- a parser known-list
## would turn away user-defined effectors. accept_userdef_attr is the load-bearing half.
check_located reject_unknown_attr_decl 11
check_located reject_unknown_attr_fn 7
check_accept accept_userdef_attr
run accept_known_attrs 42
## #980 slice: the twins now answer this too, so the agreement is asserted rather than observed. Before
## `ib_struct_named` stopped refusing a BYTE-tier `@align` struct, `Al.align()` could not be named, the
## whole function fell back to legacy and all three twins trapped (133/133/134 where x86_64 answered 42).
## Measured on the fixed build: aarch64 42, riscv64 42, wasm 42. `run` alone declares x86_64 only (§18),
## so without these three lines nothing at all would notice a regression back to the trap.
run_a64 accept_known_attrs 42
run_rv64 accept_known_attrs 42
run_wat accept_known_attrs 42
## Types §9.1 -- an integer literal's representability in the type it takes from CONTEXT went unchecked
## below 64 bits: `x : u8 = 300` ran on a truncated 44. resolve_ty collapses every integer WIDTH onto one
## tag, so the width is read from the type NAME instead. Four sinks: annotated local, module-scope
## binding, call argument, and return. The accept_* pair locks every boundary value and all four bases.
check_located reject_lit_range_u8 9
check_located reject_lit_range_i8 4
check_located reject_lit_range_u32 3
check_located reject_lit_range_i64 8
check_located reject_lit_range_hex 4
check_located reject_lit_range_arg 10
check_located reject_lit_range_return 5
check_located reject_lit_range_global 4
run accept_lit_range_edges 42
run accept_lit_range_bases 42
## Declarations §3.4 / Types §9.1 — an unannotated literal uses native SIGNED, so 2^63 is rejected;
## the positive i64 boundary remains valid for inferred locals and module globals.
check_located reject_lit_range_default 6
run accept_lit_range_default_edges 42

## CT-12 / Comptime §2.6 — a failed CHECKED GUARD during comptime evaluation is a LOCATED compile-time
## diagnostic at the operation's site, never a deferred trap. `K : u64 = <u64 MAX> + 1` used to build
## green and die with a bare SIGILL only when a run-time path reached K; `x : i64 = <i64 MAX> + 1` ran
## to a silent WRONG value and `K : u8 = 200 + 100` materialized 300 in a u8. `unchecked` drops the
## OVERFLOW guard (the two's-complement wrap is defined and must still evaluate) but NOT division by
## zero or an over-width shift — the evaluator has no hardware behaviour to reproduce (I11).
check_build_located reject_comptime_overflow_global 8 "comptime overflow"
build_reject_has reject_comptime_overflow_named_constant "comptime overflow at line 5"
check_build_located reject_comptime_overflow_local 4 "comptime overflow"
check_build_located reject_comptime_narrow_overflow 5 "comptime overflow"
check_build_located reject_comptime_overflow_return 5 "comptime overflow"
check_build_located reject_comptime_overflow_array_element 2 "comptime overflow"
build_reject_has reject_comptime_overflow_array_element "comptime overflow at line 2"
check_build_located reject_comptime_call_arg_overflow 8 "comptime overflow"
build_reject_has reject_comptime_call_arg_overflow "comptime overflow at line 8"
check_build_located reject_comptime_call_arg_forward_overflow 4 "comptime overflow"
build_reject_has reject_comptime_call_arg_forward_overflow "comptime overflow at line 4"
check_build_located reject_comptime_div_zero 4 "comptime division by zero"
check_build_located reject_comptime_shift_width 3 "comptime shift out of range"
check_build_located reject_comptime_unchecked_div_zero 6 "comptime division by zero"
check_build_located reject_comptime_unchecked_shift_width 6 "comptime shift out of range"
## the OVER-REJECTION guard: a legitimate `unchecked` comptime wrap must still evaluate AND still carry
## its wrapped value at run time (src/ + lib/ hash code leans on exactly this), plus every boundary
## value that fits and must NOT be rejected.
check_accept accept_comptime_unchecked_wrap
run accept_comptime_unchecked_wrap 42
check_accept accept_comptime_call_arg_controls
run accept_comptime_call_arg_controls 42
check_accept accept_comptime_array_element_controls
run accept_comptime_array_element_controls 42
## Issue #268 / Comptime §§2.2, 9.1 + Declarations §3.1 + Grammar §130 — the bounded scalar binding
## slice: typed/inferred integer and bool bindings, a nullary user-enum binding, closed arithmetic, local
## use in a comptime-if, and scalar runtime use. The negative rows below keep runtime dependencies,
## reassignment, `comptime mut`, and a standalone top-level `comptime if` fail-closed.
check_accept issue268_comptime_binding
run issue268_comptime_binding 42
run_x86 issue268_comptime_if_u64_high 42
fmt_test_has_all issue268_comptime_binding 42 "comptime base : u64 = 5" "comptime inferred := base + 2" "comptime local : u64 = inferred + 1" "comptime flag := true"
check_accept issue268_comptime_rebind
run issue268_comptime_rebind 26
fmt_test_has_all issue268_comptime_rebind 26 "comptime x := 5" "x : u64 = 7"
## Issue #414 / Declarations §6.2 — "Re-declaring a name already bound in the same scope is a compile
## error". That is a rule about a program the SPECIFICATION calls ill-formed, so the refusal lives in
## `check` and every build/emit surface inherits it from there — unlike `lower::require_agg_type`
## (#406/#412), which fences an x86 slot-map limitation for a program §6.1 calls VALID. On the parent
## all five surfaces accepted the same-type spelling (x86_64, aarch64, riscv64 and wasm each answered
## 109), while the different-type spelling passed `check`, was refused only by that x86 lowering
## fence, and trapped at run time on the other three (133/133/134). `check_build_located` is used
## rather than a bare `*_reject_has` because the useful half of this diagnostic is WHICH line rebound
## the name: the SECOND declaration, not the first.
check_build_located same_scope_redecl_same_type 7 "cannot be re-declared"
check_build_located same_scope_redecl_diff_type 9 "cannot be re-declared"
## the modifier does not buy a second binding, and neither does the annotated `name : T = v` form
check_build_located same_scope_redecl_comptime 8 "cannot be re-declared"
check_build_located same_scope_redecl_annotated 7 "cannot be re-declared"
## the three emit-to-stdout backends must refuse it with the SAME diagnostic and emit nothing — this
## is the half a lowering-side fence could never have covered.
emit_reject_has wat same_scope_redecl_same_type "cannot be re-declared"
emit_reject_has aarch64 same_scope_redecl_same_type "cannot be re-declared"
emit_reject_has riscv64 same_scope_redecl_same_type "cannot be re-declared"
emit_reject_has wat same_scope_redecl_diff_type "cannot be re-declared"
emit_reject_has aarch64 same_scope_redecl_diff_type "cannot be re-declared"
emit_reject_has riscv64 same_scope_redecl_diff_type "cannot be re-declared"
## Issue #426 — a diagnostic must be PRINTED, not replaced by `rt: StrBuf overflow`. Both
## `src/driver.al` decoders assembled their message into a `strbuf(…, 256)` and the parse decoder
## into a `strbuf(…, 1024)`; `rt::sb_byte` panics on overflow, so the compiler ABORTED in place of
## the located error the user was owed. Measured on the parent: the 256-byte decoders printed at
## most 249 bytes and died at 250, the parse decoder printed at most 1017 and died at 1018 — and
## the variable part is user-controlled (the module name is the file name; the parse message quotes
## the offending lexeme), so a bigger constant only moves the wall. Both fixtures cross their wall
## by their own NAME or token length, and both aborted on the parent with an EMPTY diagnostic and a
## non-zero exit, which is why the assertions grep the message tail together with its location: a
## bare `build_reject` cannot tell the abort from the refusal.
##
## `check_build_located` covers BOTH 256-byte decoders in one row — `d_sema_reject` on the `-o`
## build path and the `check_files` decode on the `check` path are separate copies of the same
## chain, and fixing one would have left the other able to abort.
check_build_located issue426_long_check_diagnostic_module_name_overflow 25 "build the value inside a function"
## the module NAME is what makes this message 267 bytes, so assert the tail that carries it
build_reject_has issue426_long_check_diagnostic_module_name_overflow "at line 25 in issue426_long_check_diagnostic_module_name_overflow"
## the parse decoder quotes a 1200-digit token, so its message is ~1312 bytes: the same defect the
## 1024-byte buffer was already an instance of. The needle is the located tail, not the lexeme.
build_reject_has issue426_parse_diagnostic_quotes_a_long_lexeme "(expected a name) at line 16 in issue426_parse_diagnostic_quotes_a_long_lexeme"
## the two manifest renderers in the same file had the same wall at 512 and 768 bytes; generated
## sources, so no corpus row is added for a case whose subject is the LENGTH of a path
issue426_manifest_diag_depth_test
## The over-rejection guard, and the load-bearing half of this change: §6.1 cross-scope shadowing,
## sequential non-overlapping blocks, sibling `for` loops, a `match` arm payload name reused across
## arms, a shadowed parameter, `x : T` with a later `=`, an ordinary `=` write, and two `_` discards
## all stay accepted. Runs on all four backends through the sweeps' `^run ` rows.
check_accept same_scope_shadow_ok
run same_scope_shadow_ok 42
## §6.1 the other way round: the shadowed outer name is a PARAMETER. The WAT frame is flat and its
## read path preferred a parameter over a local, so the shadow's `:=` wrote a slot nobody read —
## `if p == 1 { p := 8 ; acc = p }` trapped with 134 on wasm and the `while` form silently answered 6
## for 10, while x86_64/aarch64/riscv64 answered throughout. `run`, so the sweeps EXECUTE it on all
## four backends; `run_x86` would have left the only broken backend untested. #430.
check_accept param_shadow_block
run param_shadow_block 42
## …and `run_wat` on top of it, because the sweeps ACCEPT a clean wasm trap: on the parent this
## fixture's corpus row is a legal `trap` verdict, so the sweep alone would never have gone red. This
## row demands the wasm exit code BE 42 and is the one that fails before the fix.
run_wat param_shadow_block 42
check_reject_has reject_issue268_comptime_runtime "type mismatch"
check_reject_has reject_issue268_comptime_mut "comptime mut"
check_reject_has reject_issue268_comptime_reassign "immutable binding"
check_reject_has reject_issue268_comptime_top_level_if "standalone top-level"
check_reject_has reject_issue268_comptime_branch_escape "ambiguous call"
check_reject_has reject_issue268_comptime_branch_rebind "ambiguous call"
check_located reject_ufcs_arity_under 11
check_located reject_ufcs_arity_over 9
check_located reject_ufcs_undef_method 9
check_located reject_ufcs_unbound_recv 10
## check_reject, not check_located, deliberately: the conformance path locates these at the enclosing fn
## header rather than the call, identically to their direct twins. That imprecision is pre-existing and
## should not be baked into an assertion.
check_reject reject_ufcs_arg_str_into_int
check_reject reject_ufcs_arg_bool_into_int
check_reject reject_ufcs_nested_call_arg
run ufcs_call_checked 42
## Grammar §2.4 -- a PARSER located reject counted newlines from the BUFFER base rather than the module
## base, so the ambient stdlib text pulled in ahead of the module was counted too: an error on source line 3
## was reported as line 152 with a struct in the file, or 2369 with Option(ptr(u64)). The module name and
## the source snippet were always right, so rejects stayed findable -- the NUMBER was worse than useless.
## Six existing fixtures had their reported line corrected by this and are upgraded to check_located above.
check_located reject_int_lit_line_after_ambient 12
check_located reject_call_arg_str_scalar 11
check_located reject_call_arg_str_nominal 9
check_located reject_call_arg_bool_num 8
check_located reject_call_arg_array_num 6
check_located reject_call_arg_struct_str 9
check_located reject_call_arg_num_array 8
check_located reject_call_arg_bool_array 5
## #726 — the same refusal for a `bool` LOCAL argument: `check_expr` now answers a local's recorded
## `bool`, so the argument compare sees it. The parent accepted it and ran it to 1.
check_located reject_call_arg_bool_local 9
build_reject reject_call_arg_bool_local
check_accept accept_call_arg_conform
## check-only ON PURPOSE: running it would lock a pre-existing overload-set link failure.
check_accept accept_call_arg_conform_wide
run accept_call_arg_conform 42
## §6 aggregate `==` must compare CONTENTS. A TUPLE parses as an ArrayLit and an ARRAY slot is kind 5, so
## `agg_value_var_words` -- which reads the slot KIND, not the type -- answered 0 and both fell to a
## single-word compare: `(5,7) == (5,9)` and `[5,7] == [5,9]` both read EQUAL. Tuple/array PARAMS were
## worse: they compared the caller's block ADDRESS. Routing to base::derive::eq is NOT possible (derive
## has no Tuple arm, its Array arm does not link, and a derive instance is keyed by a TYPE SPAN that a
## tuple literal does not have), so equality is emitted componentwise -- exactly what an unrolled derive
## would produce for single-word integer components.
run tuple_array_eq 42
run agg_elem_compare 42
check_accept agg_elem_compare
run_x86 agg_elem_compare_param 42
run_x86 checked_agg_elem_compare_param_oob 132
## §6 a Slice(T) view is a two-word {ptr,len} and `==` compared WORD 0, the POINTER: equal contents at
## different addresses read UNEQUAL, and two views of the same base with DIFFERENT lengths read EQUAL.
## A third bug sat underneath: `is_str_operand` accepted EVERY Expr::Slice, so a typed slice was already
## reaching the str route and byte-comparing `len` BYTES -- but a typed slice's len counts ELEMENTS, so
## [1,2,3] vs [1,9,3] compared three bytes of word 0 and read EQUAL. The fix is the word-granular twin of
## the str comparer, placed BEFORE the str route; `str` itself is untouched (a str local is ek 4 and a str
## sub-view has no array base, so the new classifier declines both).
run slice_eq 42
## the element kinds that cannot be word-compared stay LOUD rather than silently wrong.
build_reject_has reject_slice_ordering "ordering (< > <= >=) over a"
build_reject_has reject_slice_float_compare "float element needs the IEEE compare"
build_reject_has reject_slice_struct_elem_compare "struct/enum/str/pointer element needs base::derive::eq"
## Types §4.2/§4.3/§4.5 (docs/ir.md §3.8 item 9) -- one operator's integer operands share a signedness.
## The `unchecked` peel's operand-order bug (u64 + i64 read unsigned, i64 + u64 signed) cannot be written
## any more: the pair is refused at check time, `unchecked` or not. Its sibling fixtures pin the compare,
## the literal-default loop counter (Types §9.1) and the spelled forms that stay accepted.
build_reject_has unchecked_mixed_signedness "implicit signed/unsigned conversion"
build_reject_has signedness_mixed_compare "implicit signed/unsigned conversion"
build_reject_has signedness_mixed_literal_default "implicit signed/unsigned conversion"
run signedness_spelled_ok 42
## #2055 / Memory §4.5, MEM-17 -- pointer arithmetic is `p + n` / `p - n` with an unsigned byte offset:
## a signed offset, an integer on the left (`n + p`) and two pointers (`p - q`) are refused, each located.
check_build_located reject_mem17_signed_offset 7 "with a SIGNED offset"
check_build_located reject_mem17_int_plus_ptr 7 "an INTEGER plus or minus a POINTER"
check_build_located reject_mem17_ptr_minus_ptr 7 "two POINTERS in one arithmetic operator"
run mem17_ptr_offset_forms 42
## #2057 (Types §4.4, TYP-20): a `bitcast` between a plain `ptr(…)` and `f32`/`f64` passed check and ran
## on the parent in either direction; it is refused at the target type now. The spec#266 open forms
## (`Option(ptr)` and a code pointer) are refused too, worded as undecided. The two-step crossing through
## `usize` and pointer-free float bitcasts stay well-formed.
check_build_located reject_typ20_ptr_to_f64 8 "and a FLOATING-POINT type is ill-formed"
check_build_located reject_typ20_f64_to_ptr 8 "and a FLOATING-POINT type is ill-formed"
check_build_located reject_typ20_option_ptr_to_f64 8 "or a CODE POINTER and a FLOATING-POINT type is refused"
check_build_located reject_typ20_f64_to_option_ptr 7 "or a CODE POINTER and a FLOATING-POINT type is refused"
check_build_located reject_typ20_code_ptr_to_f64 8 "or a CODE POINTER and a FLOATING-POINT type is refused"
check_build_located reject_typ20_f64_to_code_ptr 7 "or a CODE POINTER and a FLOATING-POINT type is refused"
run typ20_two_step_forms 42
## #1780 (Memory §4.5): a `bitcast` between a pointer and an integer, in either direction, outside an
## `unchecked` grant passed check on the parent; it is refused at the target type now. Inside one it runs.
check_build_located reject_issue1780_ptr_to_int_outside_grant 8 "between a POINTER and an INTEGER outside \`unchecked\`"
check_build_located reject_issue1780_int_to_ptr_outside_grant 7 "between a POINTER and an INTEGER outside \`unchecked\`"
run issue1780_ptr_int_inside_grant 42
run_a64 issue1780_ptr_int_inside_grant 42
run_rv64 issue1780_ptr_int_inside_grant 42
run_wat issue1780_ptr_int_inside_grant 42
## the same offset into a PROGRAM declaration of `str_at` (#1719, fail closed): proven by its spelling
run accept_issue1719_fc_str_at_ptr_offset 42
run signedness_shadow_records 42
## #942 -- the same rule at a RESULT sink: an early `return` and a fn tail whose recorded integer type
## differs in signedness from the declared result are refused at the returned value, worded for one
## value. The check half pins the location; the accept half keeps `u64(v)`, a literal and a widen.
build_reject_has issue942_return_signedness_reject "the returned value is an integer of the opposite signedness"
check_reject_has issue942_return_signedness_reject "at line 8 in issue942_return_signedness_reject"
build_reject_has issue942_tail_signedness_reject "the returned value is an integer of the opposite signedness"
check_reject_has issue942_tail_signedness_reject "at line 5 in issue942_tail_signedness_reject"
run issue942_result_signedness_ok 42
## docs/ir-slice-1.md §8.5 (prerequisite e, option A) -- the PER-INSTANCE half of the same rule. The
## generic pass cannot see a `T`-vs-concrete-int mix (`a : T` is `VcUnknown` there, and §3.8 forbids
## defaulting it), so the refusal only exists once each generic body is re-checked per monomorphization
## instance with `T` bound. The reject/accept pair pins the verdict to the INSTANCE'S OWN signedness:
## a rule that refused every generic `T`-plus-integer body fails the accept half, and one that never
## looked at instances fails the reject half. The third fixture is Comptime §9.3 -- a body that would
## mix but is never instantiated stays accepted (there is no abstract check).
build_reject_has generic_mix_usize_reject "implicit signed/unsigned conversion"
run generic_mix_usize_u64_ok 42
run generic_unused_instance_mix 42
## #918 — §8.5's fourth fixture, the one that pins per-instance signedness. One body `lt(T,a,b)`,
## instantiated twice on the same bit pattern `-1` seen two ways: `lt(i64,-1,1)` is TRUE under the
## signed order, `lt(u64,1,-1)` is TRUE under the UNSIGNED order. 2 + 40 = 42 only if each instance
## compares with the signedness it was instantiated with; a compiler that types every `T` comparison
## alike answers 2 or 40. Measured BEFORE the fix: x86_64 answered 42 and aarch64/riscv64/wasm
## answered 2 — those three re-derived unsignedness from the param's SPELLING, which inside a generic
## body is `T` and therefore unprovable, so the comparison fell back to the always-signed condition.
## x86_64 escaped it only because `lower::bind_param` substitutes the instance type into the param
## span, which is exactly the accident §8.5 wanted pinned before 1e moved the query.
run generic_signedness_per_instance 42
## An ORDERING compare over `str` compares CONTENT, lexicographically by byte (`str_cmp(a,b) <> 0`,
## Stdlib §2.6), not the two operands' `.rodata` ADDRESSES. x86_64 had the byte-compare arm for
## `==`/`!=` (`emit_str_eq_core`) and none for `<`/`>`/`<=`/`>=`, so `c >= "a"` fell to the scalar
## `cmpq` and answered on two literal addresses — `"z" >= "a"` FALSE, a normal-exit wrong value.
## Registered on x86_64 ONLY: the three twins trap every `StrLit` (`brk #0 // unsupported expr
## StrLit`, measured on this fixture at aarch64 133 / riscv64 133 / wasm 134 = SIGTRAP/SIGABRT),
## so they answer LOUD rather than wrong and there is no ordering behaviour to pin there yet. Behind
## that trap their compare is still a word compare on the data pointers — #931 owns that half.
run str_ordering_lexicographic 42
## §9.1 — a bare integer literal inherits the proven unsignedness of its `u64` partner inside
## an `unchecked` arithmetic expression. All four backends now return 42; this used to be a normal-exit
## silent wrong value (3) on a64, rv64 and wasm.
run unchecked_literal_unsignedness 42
run signedness_array_elem 42
run signedness_slice_elem 42
run signedness_slice_local 42
run_x86 signedness_slice_variadic 42
## the components that CANNOT be done that way stay LOUD rather than silently wrong: nested tuples, str /
## float / struct / enum components, and ordering (`<`) over a tuple. A local plain-struct aggregate
## array element is covered by `agg_elem_compare`; concrete fixed-array params with plain native-scalar
## struct fields are covered by `agg_elem_compare_param`; enum/tuple/string and other aggregate element
## representations remain deliberately loud.
build_reject_has reject_agg_elem_compare "whole multi-word AGGREGATE ARRAY ELEMENT"
build_reject_has reject_tuple_str_compare "multi-word by-value TUPLE / ARRAY"
## Types §9.1 -- `s := unchecked (w + d)` then `s < w` compiled a SIGNED compare and answered FALSE for a
## high-bit u64. `infer_local_scalar_type` had arms for Var/Call/Field/Bin/Index but NONE for Unchecked,
## and `is_unsigned_expr` could see through neither `unchecked (...)` nor an arithmetic Bin with both
## operands proven. The peel is filtered to unsigned types ONLY: the parser ERASES a scalar bitcast, so an
## unfiltered peel saw `unchecked bitcast(usize, n)` as bare `n`, recorded isize, and flipped `c / d` from
## divq to idivq.
## an `unchecked` SCOPE changes only the VERIFICATION mode of what it wraps, never its TYPE, but
## the type scan had no arm for it, so `s := unchecked (w + d)` over u64 bound s UNTYPED and `s < w` fell to
## the always-SIGNED compare: `0 < 18446744073709551610` answered FALSE. Closed on x86 first and then on all
## three other backends, where the hole was IDENTICAL but the mechanism differs (they source-scan a `: uN`
## annotation instead of reading a slot table, so both the expression shapes AND the un-annotated binding
## needed recovering). 6 silent miscompiles per backend. The peel is PROOF-ONLY and unsigned-filtered: the
## parser ERASES a scalar bitcast, so an unfiltered peel would read `unchecked bitcast(usize, n)` as bare `n`
## and record the SOURCE type isize. Matches 42 on x86, a64, rv64 and wasm.
run unchecked_keeps_unsignedness 42
## Functions §5.1 -- overload_args_match narrowed a bare INT literal to int-scalar candidates and a bare
## FLOAT literal to float-scalar ones, but left a StrLit a full WILDCARD, so a two-candidate set that
## differs only by str-vs-int never resolved and emitted a bare label that failed to link.
run overload_str_literal_arg 42
check_reject reject_limit_no_unchecked
## FND-10 / I5+I9 -- the unit contract was ESCAPABLE: `@limits(no_unchecked)` rejected the EXPRESSION
## form but silently ACCEPTED the statement BLOCK form `unchecked { ... }`, at fn top level, inside
## if/for/while/match/comptime-if, and behind `break unchecked (...)`. The scan only RECURSED INTO
## Stmt::Unchecked instead of flagging it (its own comment asserted no block form existed, while
## parser.al emits exactly that node). Both enforcement paths are covered: the declared limit
## (check_reject) and the manifest ceiling (build_reject).
check_reject reject_limit_no_unchecked_block
build_reject_has reject_limit_no_unchecked_block "@limits(no_unchecked) violation"
check_reject reject_limit_no_unchecked_nested_block
build_reject_has reject_limit_no_unchecked "@limits(no_unchecked) violation"
check_accept accept_limit_no_unchecked
run accept_limit_no_unchecked 42
check_reject reject_limit_no_abstractions
check_reject reject_limit_no_abstractions_cast
check_reject reject_limit_no_abstractions_layout
check_reject reject_limit_no_abstractions_qualified_asm
check_reject reject_limit_no_abstractions_at_operand
check_reject reject_field_layout_attr
check_accept accept_limit_no_abstractions
run_x86 accept_limit_no_abstractions 42
## §10 linearity — use-after-forget: a mention of an @owning handle AFTER its forget() discharge
## is a use-after-consume error (reject); forget() as the terminal use is fine (accept).
check_reject reject_use_after_forget
check_reject reject_use_after_forget_branch
check_accept accept_forget_terminal
## §10 — use-after-free: a `_free`-tail discharge consumes its handle arg; a later mention rejects.
check_reject reject_use_after_free
check_reject reject_use_after_free_ufcs
check_accept accept_free_terminal
## §10 — leak-detection: an @owning handle created then never used (straight-line fn) is a leak.
check_reject reject_leak_owning
check_accept accept_owning_discharged
## §10 — leak-detection in a CONTROL-FLOW fn: an @owning handle used nowhere on any path is a leak.
check_reject reject_leak_owning_cf
check_accept accept_owning_discharged_cf
## Control Flow §9.3 / Memory §5.8 — a `defer`ed close discharges an @owning handle's linear obligation → accepted.
check_accept accept_defer_discharges_owning
## Memory §5 — dangling pointer: returning ptr(local/param) escapes a dead stack slot (reject); ptr(global) is fine.
check_reject reject_dangling_ptr
check_reject reject_dangling_ptr_tail
check_accept accept_ptr_global
## Memory §5.3.1 — store-escape: reassigning `ptr(<fn-local>)` into a module `mut` global (a static place
## that outlives it) is a forbidden upward flow (reject), incl. inside a nested branch; a same-scope
## `p := ptr(x)` binding is fine (accept + runs to 42).
check_reject reject_store_escape
check_reject reject_store_escape_branch
## Memory §5.3.1 — the companion escape: assigning ptr(<fn-local>) to an `out` parameter (a reference to
## the caller's place, which outlives the callee) also escapes upward (reject).
check_reject reject_store_escape_out
## Memory §5.3.1 — into a FIELD of a module mut global aggregate ("a field of any aggregate that
## outlives R") — same static-place sink reached through a field (reject).
check_reject reject_store_escape_field
check_reject reject_store_escape_field_path
run store_local_ptr_ok 42
## §6 aggregate `==` must compare CONTENTS, not the block ADDRESS. wat/a64/rv64 each fell through their
## aggregate guard for a shape with no named struct decl -- a TUPLE parses as an ArrayLit, and the a64/rv64
## Bin arm had no aggregate gate at all, so an aggregate PARAM compared the caller's block address and an
## ENUM compared word 0 (the discriminant) alone: `E.A(5) == E.A(9)` read EQUAL. All were normal-exit wrong
## values. The three non-x86 backends now REJECT the construct loudly (none of them has base::derive::eq),
## which is why these run as traps there and MATCH only on x86.
run agg_cmp_not_address 7
run agg_cmp_param_not_address 3
## §9.4 float rodata for a fn whose ENTIRE BODY IS AN EXPRESSION: the a64/rv64 `.Lflt` walk iterated
## Decl.body_stmts only, which is EMPTY for that shape (the body lives in Decl.value), so every math_* test
## rejected at `ld` on an undefined .Lflt label. Fixing it exposed a second gap on the same path: op 42
## (`not`) was in neither the cmp nor the arith set, so `if not (0.0 < x)` in std::math::sqrt emitted brk/ebreak.
run float_tail_expr_rodata 31
## Types §11 -- the decimal literal exactly 2**63 materialized as -8, so `i64::MIN < 0` was FALSE.
## NOT a lexer bug: the value parsed correctly and was corrupted by the compiler's own decimal
## RENDERER (`rt::sb_uint`), whose recursion guard `n >= 10` was lowered as a SIGNED compare because
## an integer LITERAL carries no type span. Guarding on `n / 10 != 0` makes it signedness-independent.
## Also covers 2**63-1, 2**63+1, 2**64-1, the hex spelling and the negative i64::MIN form.
run int_literal_2p63 42
## Stdlib §2.7 / §4 -- a signed minimum must render its full base-10 magnitude. `0 - i64::MIN`
## overflowed in `std::io::print_int`, after the sign byte had already been written. The exact
## stdout golden locks both the two's-complement boundary and the successful final write result.
run_x86_out print_int_i64_min 42
## Issue #443 (Refs #444) — the `{}` HOLE renderer, on all FOUR backends, against the SAME bytes.
## Functions §7.1 routes a hole through the scalar rendering layer and Stdlib appendix §2 fixes its
## integer form as base-10 with "a leading `-` for a negative two's-complement value"; aarch64,
## riscv64 and WAT each had one UNSIGNED-only renderer, so a negative hole printed 2^64-n there while
## x86_64 printed -n. The program still exited 42 on every backend — the exit code was never wrong —
## which is exactly why the exit-code cross-target sweeps are blind to it and why these rows compare
## the TEXT. Refs #444: before this fixture no cross-backend row printed a negative number at all.
##
## ONE source of truth for the expected bytes: the x86_64 golden file. The three non-x86 rows take a
## `want-out` STRING, so reading it back here is what makes "the four backends agree" a fact about one
## set of bytes rather than four hand-copied literals that can drift apart. Command substitution
## strips the trailing newline, which is exactly how run_{wat,a64,rv64}_out read a program's stdout.
print_hole_signed_want="$(cat "$E2E_TEST/print_hole_signed_render.out")"
## A missing or empty golden would make all three non-x86 rows compare "" with "" and pass vacuously.
[ -n "$print_hole_signed_want" ] || { echo "FAIL print_hole_signed_render: the expected-output golden $E2E_TEST/print_hole_signed_render.out is missing or empty; the four-backend rows below would compare nothing"; fail=1; }
run_x86_out print_hole_signed_render 42
## Issue #457 — the four `{}`-hole shapes the backends' operand oracle cannot prove signed (an
## un-annotated local from literal arithmetic, an `[i64; N]` element, a call with a declared `i64`
## return, a bare literal-arithmetic hole), each at `i64::MIN` too, plus three UNSIGNED controls that
## must not move. Same one-golden discipline as the #443 rows above: the x86_64 file IS the expected
## bytes and the three non-x86 rows read it back, so "the four backends agree" stays a fact about one
## set of bytes. The exit code is 42 on every backend BEFORE and AFTER the fix — only the text moves.
print_hole_shapes_want="$(cat "$E2E_TEST/print_hole_signed_shapes.out")"
## A missing or empty golden would make all three non-x86 rows compare "" with "" and pass vacuously.
[ -n "$print_hole_shapes_want" ] || { echo "FAIL print_hole_signed_shapes: the expected-output golden $E2E_TEST/print_hole_signed_shapes.out is missing or empty; the four-backend rows below would compare nothing"; fail=1; }
run_x86_out print_hole_signed_shapes 42
## Issue #486 — a `{}` hole filled by a BARE UNARY-MINUS expression. The parser desugars unary minus
## to `Unchecked(Bin(17, Num(0), x))`, whose outer node is `Expr::Unchecked`, so on x86_64 no arm of
## the hole chain matched: `print("a=[{}]\n", -4)` emitted ZERO bytes for the hole and printed `a=[]`
## on a clean compile that still exited 42. After #457 the three non-x86 backends already rendered
## both spellings correctly, so x86_64 was the divergent surface for this one spelling. Same
## one-golden discipline as the two blocks above; the exit code is 42 on all four backends BEFORE and
## AFTER, so only the TEXT can carry the verdict.
print_hole_minus_want="$(cat "$E2E_TEST/print_hole_unary_minus.out")"
## A missing or empty golden would make all three non-x86 rows compare "" with "" and pass vacuously.
[ -n "$print_hole_minus_want" ] || { echo "FAIL print_hole_unary_minus: the expected-output golden $E2E_TEST/print_hole_unary_minus.out is missing or empty; the four-backend rows below would compare nothing"; fail=1; }
run_x86_out print_hole_unary_minus 42
## #2065 — a `print` as the last statement of a no-result fn (main included) is expanded, not a call
## to the undefined variadic `std__fmt__print`; the text carries the verdict, the exit is 0 (TOOL-31).
run_x86_out print_tail_no_result 0
## Issue #486 / class #464 — the NON-VACUITY row for the hole chain's terminal arm. A hole no arm
## recognises used to contribute zero bytes and render as the empty string while the statement, the
## call and the exit code all reported success; it is now a located refusal. `-x` over an
## un-annotated local is the cheapest argument that still reaches that arm (its operand is a NAME, so
## no literal-leaf test accepts it and no type span is written where the expansion reads). With the
## arm removed this program compiles, runs and exits 42 printing `v=[]`, which is what makes the row
## non-vacuous. The needle is deliberately absent from the fixture's own `##` comments. Residual #489.
build_reject_has print_hole_unmatched_reject 'matched no renderer'
## #1049 — with no `unchecked` wrapper around `-x`, a negated int NAME reaches `print_one_int` and
## renders `v=[-5]`; the reject fixture above moved to a negated FLOAT, which still has no renderer.
run_x86_out print_hole_neg_name_render 42
## Functions §7.1 / I11 — a call in STATEMENT position (result discarded) whose callee's TAIL name collides
## with the comptime-variadic `std::fmt::print` was routed into the `{}`-template desugar, which emits
## NOTHING when argument 0 is not a string literal: the whole statement — call, arguments, side effects —
## disappeared with no diagnostic. `callee_variadic_idx` resolved by tail name only, so `std::io::print`
## (one `str` param) was mistaken for `std::fmt::print` (variadic). The exit code counts the calls that
## actually ran (38 -> 42), so the gate does not rest on stdout; the golden locks the exact bytes.
run stmt_call_str_arg 42
run_x86_out stmt_call_str_arg 42
## The same defect with NO `str` and no view in sight: a user-declared `print := fn(x : u64)` shadows the
## prelude variadic and never ran — the program returned 0 instead of 42. Scalar-only, so it
## MATCHES on a64/rv64/wasm too, which is the cross-backend proof.
run stmt_call_shadow_print 42
## The two-word VIEW as a discarded call's argument — the shape the defect was first blamed on. It always
## worked; locked so a discarded call keeps emitting the same argument setup as a value-position one.
run stmt_call_view_arg 42
## A `{}`-template variadic `print` whose TEMPLATE is not a literal has nothing to expand, and emitting
## nothing deleted the statement. It must fail LOUD; `check` does not model the desugar, so build_reject.
build_reject_has reject_variadic_print_nonliteral "needs a string-LITERAL template"
## Grammar §2.4 / SYN-3 -- SILENT TRUNCATION of every literal form except decimal and plain 0x: the lexer's
## digit branch ended the number token at the first non-decimal byte, so everything after a base prefix or
## the first `_` became a separate identifier token the parser DISCARDED. 0b1000 -> 0, 0o777 -> 0,
## 1_000 -> 1, 0xF_F -> 15. A prefixed literal's body is now consumed GREEDILY so the parser -- which has a
## diagnostic channel, the lexer does not -- sees one complete token and can reject it located.
run int_lit_bases 42
run int_lit_separators 42
run int_lit_wide 42
## Types §9.1/§11 -- an out-of-range literal SIGILLed the compiler (checked multiply inside dec_val,
## rc 132, core dumped, zero output) instead of being the compile error the spec already mandates.
## The guard is derived from (2**64-1)/base so it can never itself overflow; dec_val's accumulation stays
## CHECKED deliberately -- trap loud beats wrap silent if a future path ever skips validation.
check_reject reject_int_lit_bad_digit
check_reject reject_int_lit_lead_sep
## DELIBERATE NARROWING: 0X/0O/0B uppercase prefixes are now rejected (0XFF used to yield 255). §2.4's
## terminals are lowercase and the spec spells out both cases where it means both (`exp ::= ("e"|"E")`),
## so lowercase-only is the reading. Nothing in src/, lib/ or test/ used it.
check_reject reject_int_lit_upper_prefix
check_reject reject_int_lit_overflow
check_reject reject_int_lit_overflow_hex
## Declarations §2.3 / Grammar §3.2 -- a LAYOUT attribute in declaration-PREFIX position was silently
## dropped: `@packed` before `P := struct{...}` gave size 24 (the word model) while the RHS spelling gave 7.
## The parser consumed and discarded it, and all three lowering lookups recovered their attribute by
## scanning FORWARD from the decl name, so nothing before the name was ever read. The fix also makes the
## un-attributed direct-scalar control use the CLAYOUT S4 natural size (8 here). The drop is
## BIDIRECTIONAL -- linkage/codegen/storage attributes (@export/@inline/@section) are honoured ONLY as a
## decl prefix and silently dropped in value position; that half is still open.
## NOT registered as fmt_test ON PURPOSE: `alatyr fmt` still drops the prefix spelling (verified here:
## run(fmt(x)) = 2 vs run(x) = 42), because this form only BECAME meaningful with this change. Recorded.
run attr_prefix_layout 42
## #980 slice: same cause as accept_known_attrs above — a BYTE-tier `@align` struct was unnameable, so the
## function fell back to legacy and the twins trapped. Measured on the fixed build: 42 / 42 / 42.
run_a64 attr_prefix_layout 42
run_rv64 attr_prefix_layout 42
run_wat attr_prefix_layout 42
check_reject reject_attr_prefix_repr_narrow
## Types §8 / Declarations §2.3 -- a DECLARATION-PREFIX `@packed` must enable the FIELD byte-layout
## attributes inside the body exactly like the value-position spelling. It did not: `sm_packed` was
## seeded false and set only by the VALUE-position consumer, so a legal `@offset` field was FALSELY
## REJECTED. (A false reject, not a silent value -- but it made the newly-honoured prefix spelling
## half-usable.) run_x86, not run: @packed byte layout is x86-only, and run_x86 is excluded from the
## sweeps' `^run [a-z]` grep.
run_x86 attr_prefix_packed_fields 42
## Declarations §2.3 -- an attribute the user WROTE must never be silently discarded. Each of these was
## accepted and thrown away without a word: @offset/@endian at type level (struct laid out un-attributed
## / native byte order), @niche (consumed, then died in the LINKER with `undefined reference`), and
## value-position @section (no .section directive emitted). Both spellings of each are locked so the two
## positions can never drift apart again -- that drift IS the bug: layout attributes worked only on the
## RHS, linkage/codegen/storage only as a decl prefix.
check_located reject_attr_offset_prefix 9
check_located reject_attr_offset_value 5
check_located reject_attr_endian_prefix 7
check_located reject_attr_endian_value 3
check_reject reject_attr_niche_prefix
check_reject reject_attr_niche_value
check_reject reject_attr_section_value
## @abi in prefix position stays REJECTED deliberately: @abi(naked) is recovered by a source scan that
## reads the VALUE position, so honouring the prefix spelling would honour @abi(syscall) while silently
## dropping @abi(naked) -- trading a loud reject for a silent one. Raised as a spec question instead.
check_reject reject_attr_abi_prefix
## Types §9.1/§11 -- ROOT of int_literal_2p63: an ORDERING compare between an UNSIGNED value and an
## integer LITERAL was lowered SIGNED (a literal carries no type span, so the "both operands provably
## unsigned" guard could never prove that side). Silently wrong at/above 2**63 on ALL FOUR backends:
## with n : u64 = 2**63, `n >= 10` was FALSE and `n < 100` TRUE. Covers both operand orders, all four
## orderings, u64/usize, a literal at/above 2**63 (whose own i64 word is negative), and the signed
## controls that must NOT flip (`x < -1` over i64 stays signed).
run cmp_unsigned_literal 42
## Issue #367 / Types §3.2 and Comptime §§1.4–1.6: typed comptime u64 locals are materialized into
## runtime comparisons without losing unsigned condition selection; the fixture covers all six operators,
## both operand orders, high-bit/max/small values, ordinary u64 controls, and signed i64 controls.
run issue367_comptime_u64_cmp 42
## Codec acceptance probes: nested enum and Slice(T) payloads must preserve their complete values through
## construction, return, matching, and a second call boundary; the specification's [T] slice spelling
## must not be accepted as a parameter/return fixed-array shape; and a range over a usize bound must retain
## unsigned comparison semantics.
run codec_nested_enum_payload 42
run codec_slice_payload 42
run_x86 slice_payload_element_access 42
check_accept slice_payload_element_access
check_located reject_codec_slice_sugar_param 1
check_located reject_codec_slice_sugar_return 1
run for_range_unsigned_bound 42
manifest_entry_test 42
interface_summary_test
single_file_start_test
manifest_limits_ceiling_test
manifest_limits_qualified_package_test
build_profile_flags_test
# a SINGLE-FILE package: package.al is the whole program - the entry, a helper fn and a mutable
# global are all ROOT-LEVEL and therefore unprefixed.
root_package_test root_single "T _start" "T bump" "D COUNT"
# a single-file package whose root declaration is `main`: the synthesized wrapper calls `main`.
root_package_test root_main "T _start" "T main"
# a default-source multi-module package (omitted source_dir defaults to `src`): package.al is ONLY the
# manifest, so nothing is unprefixed and the modules keep `<module>__<fn>` - discovered from inside the
# directory too.
root_package_test flat_modules "T _start" "T main__main" "T util__answer"
root_package_test nested_modules "T _start" "T main__main" "T geometry__vec__answer"
# Modules §8 / Tooling §2.4 — PATH DEPENDENCIES. `dep_declared` DECLARES a path dependency it never
# references (declaring one must not move the root package's own emission — it used to abort module
# discovery and fail the link on an undefined `main`); `dep_alias_use` reaches it through the
# dependency's ALIAS namespace (`d::math::answer()`), whose module is named `d__math` so the call
# mangles onto `d__math__answer`, never a flat `math__answer`. Both consume test/package/dep_lib
# (a library package with no `main`, never built on its own) and exit 42.
root_package_test dep_declared "T _start" "T main__main"
root_package_test dep_alias_use "T _start" "T main__main" "T d__math__answer"
root_package_test dep_lib_nested_use "T _start" "T main__main" "T d__lib__thing__answer"
## Proposal #13 / STD-1 — a non-root module may instantiate the ambient Result prelude without
## importing std/alloc from the root; check, run, artifact exit, and module/linker boundaries are locked.
root_package_test result_nonroot_prelude "T _start" "T main__main" "T lib__go"
## issue #514, the package half — that same ambient overflow-policy trigger also sat under
## `is_pkg == false`, so NO bare overflow op resolved in a MANIFEST build for ANY of the four prefixes:
## `check`, `run` and `build` each answered `check: unbound name at line 13 in main`, rc 1, even for
## `wrapping_add`, which worked in a single-file program, and even with the result type written out —
## while §6.3 makes the family available EVERYWHERE (no grant). The linker-symbol assertion is the
## non-vacuous half: it proves the base prelude actually landed and the u64 instantiation of
## `checked_add` is in the artifact, not merely that a name resolved. The module deliberately never
## spells the family's result type, so nothing but the overflow-prefix trigger can pull its prelude.
root_package_test issue514_overflow_pkg "T _start" "T main__main" "T base__num__checked_add__u64_u64"
## Issue #1808 — same-named aliases in two modules over type-constructor applications (`m::Box(u8)` and
## `Box(u64)`, `ptr(Node)` over each module's `Node`, `uint(8)` and `uint(64)`, `m::Box(Node)` over each
## `Node`) are distinct types (Types §4.1), so each pair is two instances (Comptime §3.2); a tuple or
## array alias, which is not followed, is identified by its declaration. The generic ignores its type's
## layout, so the answer is 42 either way; the twelve symbols are the assertion (the parent defined six,
## `m__tag__P` … `m__tag__V`).
root_package_test issue1808_alias_call_instance "T main__main" "T m__tag__m__Box_u8" "T m__tag__m__Box_u64" "T m__tag__ptr_main__Node" "T m__tag__ptr_m__Node" "T m__tag__uint_8" "T m__tag__uint_64" "T m__tag__m__Box_main__Node" "T m__tag__m__Box_m__Node" "T m__tag__main__U" "T m__tag__m__U" "T m__tag__main__V" "T m__tag__m__V"
## Modules §3 + MOD-12 — a module global crossing a module boundary. A descendant may name an ancestor's
## global bare (`pub` or not); anyone may name a `pub` one through a path; a SIBLING's non-`pub` global is
## a located reject. Before this, a bare ancestor read silently returned 0, `TAB[2] = 30` from a submodule
## smashed the stack (SIGSEGV), and a shadowed name resolved to the WRONG declaration in both spellings.
root_package_test module_global_ancestor  "T main__main" "T geo__child__run" "T geo__deep__leaf__run" "D geo__COUNT" "D geo__TAB" "D geo__MSG"
root_package_test module_global_qualified "T main__main" "T other__run" "D geo__G" "D geo__TAB" "D geo__MSG"
root_package_test module_global_shadow    "T main__main" "T geo__child__run" "D geo__G" "D geo__child__G"
## Landed 2026-08-19 with the module-global namespacing but never registered anywhere until now.
root_package_test module_global_collision "T main__main" "T left__sample" "T right__sample" "D left__VALUES" "D right__VALUES"
## Proposal #4 / Memory §7 — sibling globals with the same spelling remain distinct for byte arrays
## and scalar values, and bytes(str) works both as a bound view and a global initializer.
root_package_test module_global_collision_bytes "T main__main" "T left__pick" "T right__pick" "D left__VALUES" "D right__VALUES"
root_package_test module_global_collision_scalar "T main__main" "T left__limit" "T right__limit"
## FN-6 qualified function value across sibling modules: direct and indirect `hex::encode` calls
## must select hex rather than the same-tail base64 declaration and both package entry paths agree.
root_package_test fn_value_qualified "T _start" "T main__main" "T main__apply" "T hex__encode" "T base64__encode"
## Modules §§4.1/6.1 — a named function-value alias keeps both the defining module and defining tail:
## `h := lower::a::a_helper; h()` must call `lower__a__a_helper`, not an undefined alias symbol in
## `lower__b` (or a caller-module fallback). The row also proves reachability retains the resolved fn.
root_package_test qualified_fn_alias "T _start" "T main__main" "T lower__b__run" "T lower__a__a_helper"
## #1734 / Modules §4.1, Types §4.1 — a callee's `-> S` is the `S` of the module that spells it, when the
## caller declares its own `S`. Each call is reached through an alias, a caller `S` without the
## field (the checker's half), or a qualified path (the control), on the check, run and build paths.
root_package_test issue1734_alias_callee_agg_result "T _start" "T main__main" "T m__mk" "T m__weigh"
root_package_test issue1734_alias_callee_agg_result_check "T _start" "T main__main" "T m__mk" "T m__weigh"
## #1739: an import alias beside a qualified call to the same module; the twins answer it through
## the corpus walk (`package.al`'s `## expect: run 42`).
root_package_test issue1739_alias_call_beside_qualified "T _start" "T main__main" "T m__mk" "T m__two"
root_package_test issue1734_qualified_callee_agg_result "T _start" "T main__main" "T m__mk" "T m__weigh"
## #1737 / Modules §3, Types §4.1 — a struct's field types are its declaring module's, when the caller
## declares a same-named type; the control has no collision. NON-VACUOUS: 0 on `b74089f3` (x86_64).
root_package_test issue1737_field_type_callee_module "T _start" "T main__main" "T wide__mk"
root_package_test issue1737_field_type_control "T _start" "T main__main" "T wide__mk"
# #1751, #1929: a struct literal's path head names one struct, through a module alias, and its named
# fields are bound by name (Types §9.3; Modules §4.1, §4.2).
root_package_test issue1751_alias_head_decoy "T _start" "T main__main"
root_package_test issue1653_vec_at_qualified_elem "T _start" "T main__main"
root_package_test issue1673_root_const_vs_sibling "T _start" "T main__main"
root_package_test issue1775_user_module_named_like_lib "T _start" "T main__main"
root_package_test issue1929_qualified_out_of_order "T _start" "T main__main"
issue11_signature_type_name_test
issue11_package_type_name_test
## Modules §§4.1/4.1.1 — a one-element listed projection after a bare module alias must remain a
## declaration: `strbuf := rt` followed by `(Expr) := ast` must not be parsed as a call `rt(Expr)`.
root_package_test one_element_projection "T _start" "T main__main"
run_x86 global_str_bytes_view 42
check_accept global_str_bytes_view
run_x86 global_bytes_initializer 42
check_accept global_bytes_initializer
## Modules §3 for a BARE CALL — the callee counterpart of the module-global family above. `mod_head_matches`
## matched only the calling module (or a last-segment lib path), never the ANCESTOR CHAIN, so a bare call
## took the FIRST same-named declaration in decl order: an unrelated module's non-`pub` duplicate, which §3
## makes unnameable from there. Measured on the frozen seed: `module_fn_ancestor` returned 12
## (`call aother__helper`), `module_fn_shadow` 32 (`call aother__bump`). A generic instantiation had the same
## defect with the opposite tie-break (LAST wins). The reject halves, and the whole-program invariant over
## the compiler's own emitted GAS (`scripts/callee_module_check.sh`), live in scripts/package_cli_test.sh.
root_package_test module_fn_ancestor "T main__main" "T geo__child__run" "T geo__deep__leaf__run" "T geo__helper"
root_package_test module_fn_shadow   "T main__main" "T geo__child__run" "T geo__child__helper" "T geo__bump"
## Modules §3 + Types §4.1 for a bare TYPE NAME — the type counterpart of the callee family above, and the
## defect that blocked the file split. `struct_decl_of`/`enum_decl_of` took no naming module at all and
## settled same-named candidates by declaration ORDER (LAST wins — the opposite tie-break of the callee
## fallback's FIRST-wins), so a child's `Box.size()` sized a SIBLING's struct. One shape carried BOTH
## tie-breaks at once (a struct literal: the parser table first-wins, the lower last-wins), and the
## `@require` target ran the WRONG PREDICATE — a trap, not a value. Measured on the frozen seed:
## `module_type_ancestor` returned 7, `module_type_shadow` 90. The reject halves and the whole-program
## invariant over the compiler's own GAS (`scripts/type_module_check.sh`) ride package_cli_test.sh.
root_package_test module_type_ancestor "T main__main" "T geo__child__run" "T geo__deep__leaf__run" "T geo__always_ok"
root_package_test module_type_shadow   "T main__main" "T geo__child__run" "T geo__edge__run"
mod8_root_duplicate_test
qualified_generic_package_test
standard_tuple_global_module_test
ambig_pub_test
ambig_enum_collision_test
issue697_qualified_test
## #1725 review (#1723): a callee reached through an import alias reads its pointee as its own module's
## type; see `ir1723_alias_deref_test`. The struct package answered 2 on 307ea2f2, the controls 42.
ir1723_alias_deref_test
ir38_deref_test
root_package_test ir1723_alias_deref_struct "T main__main" "T m__get"
root_package_test ir1723_alias_deref_same "T main__main" "T m__gete" "T m__gets"
root_package_test ir1723_qualified_deref_struct "T main__main" "T m__get"
check_located reject_qualified_generic_unknown 3
no_input_diag_test
tool16_no_vendor_test
tool11_output_validation_test
tool13_path_validation_test
multi_target_layout_test
tool17_source_check_test
tool17_target_kind_test
tool17_target_code_size_test
tool17_declaration_target_when_test
tool17_prelude_visibility_test
issue363_chariter_public_test
issue404_hashmap_public_test
issue452_str_at_public_test
issue524_base_tier_public_test
ext_test package_cli_test
## The toolchain-spawn regression (scripts/env_size_test.sh). An environment too large for one read used
## to truncate mid-entry, after which `build_envp` wrote its terminating word 8 bytes PAST its reservation
## — into the next allocation, which held the `$PATH` probe strings — so `execve` got a malformed envp and
## failed EFAULT. The compiler then reported "the assembler rejected the emitted assembly" although `as`
## had never run, which is why a driver defect read as a codegen regression for weeks. This also locks the
## split diagnostics: could-not-run (19) / rejected-the-input (13) / not-on-PATH (11).
## Four rows, one script (#2073, #2110): its eight self-builds took 34-43 min as one row on a four-core
## runner, and four at once still 870-1975 s. `part-1-of-4` runs every other check and self-builds 1-2,
## `part-K-of-4` self-builds 2K-1 and 2K; E2E_SHARD_ALONE puts each in a shard of its own.
ext_test env_size_test part-1-of-4
ext_test env_size_test part-2-of-4
ext_test env_size_test part-3-of-4
ext_test env_size_test part-4-of-4
## Issue #344: keep the inferred `ptr(u8)` pointee-width boundary fixture private so the
## regression exercises the generated 483/484-byte source-recovery boundary without adding corpus
## oracle rows. The script also asserts the emitted x86 load width.
ext_test issue344_pointee_width_test
## Issue #340: the inferred `q := <view>.ptr` byte-pointer recovery used to stop at `name_end + 512`,
## so one extra space turned `deref(q)` from a one-byte load into an eight-byte one with `check` still
## green — a silent wrong value. The generated fixtures pin the EXACT neighbours (507 accepted / 508
## wrong on the parent) plus the `bytes(…)` and call-bound duals, and assert the emitted x86 load width,
## so enlarging the constant cannot pass. Kept private: no corpus oracle row, and the asserted GAS
## needles never appear in the fixture source.
ext_test issue340_view_ptr_window_test
## Issue #342: keep the aggregate Slice parameter source-recovery boundary fixture private so the
## regression exercises both name/type spacing beyond the old window without adding corpus oracle rows.
## The helper also checks the three backend twins while preserving their existing fail-loud aggregate path.
ext_test issue342_aggregate_slice_test
## The ambient source scan used to read every user file at a 512 KiB cap while `src/lower.al` is ~1.8 MB,
## so the library-injection scan saw 28% of the largest module — output-neutral by luck, not by design.
ext_test source_read_cap_test
## `osplit_on` took its Arena BY VALUE, so its allocations did not advance the caller's `off` and its buffer
## was dead on return — safe only while it returned a bool. This locks the in-out signature and the
## caller-place call so nobody reintroduces the aliasing shape.
ext_test osplit_arena_mode_test
native_test_runner_test
tool5_contract_test
## TOOL-7 (Tooling §4.1) — a program that declares its OWN entry still builds with it as the ELF entry
## and drops its `@test` item (TOOL-5's half). x86_64-only (a hand-written entry). The complementary
## `alatyr test` half — the test artifact supplies the runner's entry and links neither the manifest
## `Target.entry` nor a source `_start` — is checked in scripts/package_cli_test.sh (test_entry(...)).
check_export tool7_entry_start 42 _start
check_export tool7_entry_main_reached 42 _start
fmt_test fmt_sample 42
## §5.4 fmt: scalar range match arms (lo..hi / lo..=hi) render + grouping parens preserved (precedence).
fmt_test fmt_range_prec 42
## §5 fmt: two silent-miscompile locks — unary-minus grouping parens `-(a+b)`, and `f(args).field` arg-drop.
fmt_test fmt_neg_paren 42
fmt_test fmt_call_field 42
## §5 second corpus sweep: 15 more files fixed, 0 regressions. The worst renders were the ones that still
## LOOK fine -- `@alloc(ar) h := P(...)` became `alloc_into(...)` so the marker vanished and the prelude
## stopped being injected; a qualified type arg made the enum-table lookup fail and SWALLOWED every
## following declaration; `bitcast(B, x)` grew a `ptr(...)` and a spurious `unchecked` (42 -> SEGV); a
## `comptime N : u64` parameter lost its modifier (42 -> SIGILL); and `[u64; 3]` rendered as
## `[u64, u64, u64]`, which the assembler then rejected.
fmt_test_has fmt_prefix_attrs 42 "@packed pub Pb"
fmt_test_has fmt_array_fill 42 "sum_gen([u64; 3], xs)"
fmt_test_has fmt_alloc_attr 42 "@alloc(ar) h := P(x = 30, y = 2)"
fmt_test_has fmt_qualified_tryable 42 "Result(usize, ser::SerError).Ok(0)"
fmt_test_has_all fmt_qualified_return 42 "alloc::strbuf::StrBuf" "return tail() + 2"
fmt_test_has fmt_bitcast_targets 42 "y := bitcast(B, x)"
## The targets the parser IDENTITY-ERASES have no node at all, so `run(fmt(x)) == run(x)` and
## idempotence are both satisfied by DELETING them -- fmt rendered `unchecked bitcast(usize, n)` as
## `unchecked (n)` and every arbiter stayed green (issue #397). Only the emitted spelling can see it,
## so all four recovery paths are needles: an argument-position word-scalar target, two erased levels
## on one node, a pointer over a word-sized pointee, and a `str` target whose ABSENT `unchecked`
## marker must not be invented.
fmt_test_has_all fmt_erased_bitcast_target 42 "arg := sink(unchecked bitcast(usize, neg1))" "wide := unchecked bitcast(u64, bitcast(usize, neg1))" "word := unchecked bitcast(ptr(usize), addr)" "text := bitcast(str, \"ok\")"
fmt_test_has fmt_test_decl 42 "@test(\"a test with no return type at all\")"
fmt_test_has fmt_comptime_param 42 "fn(comptime N : u64, a : w(N)"
fmt_test_has fmt_compfor_typeinfo_arg 42 "comptime for f in typeinfo(B).fields"
## TOOL-23: a match holding a `comptime for` arm template is never one-line-eligible, so it is wrapped.
fmt_test_has_all fmt_comptime_arm_template 42 "        comptime for v in typeinfo(T).variants {" \
    "          T.(v)(pa) => match b { T.(v)(pb) => pa == pb; _ => false }"
fmt_test_has fmt_comptime_var_arm_stmt 42 "T.(v)(pb) => {"
## the OWN-LINE prefix attribute -- the form that became MEANINGFUL the same day fmt was last swept, and
## so was silently erased by it (the packed declaration changed from size 7 to the natural size 24).
## Lockable now only because the fixture's two in-body notes
## were hoisted into its header: fmt cannot retain an in-body comment, and fmt_test asserts fidelity.
fmt_test attr_prefix_layout 42
## §5 fmt has NO fail-loud channel, so a WRONG RENDER IS A SILENT MISCOMPILE. The corpus check
## (run(fmt(x)) vs run(x) + idempotence over every test/*.al) found the formatter silently miscompiling
## roughly one file in six; these lock the eleven roots. Each `_has` needle pins the exact construct that
## was erased, so a regression cannot pass by rendering something merely parseable.
## The parser desugars EVERY dot call to Call(method,[recv,...]) and fmt's enum table holds only the
## file's own enums, so all stdlib Option/Result construction rendered as `Some(Option, 40)`.
fmt_test_has fmt_ufcs_dot 42 "r.unwrap()"
## FieldDecl keeps only name+type+arity: `@packed`/`@align`/`@repr` vanished and a discriminant PIN
## (`A = 5`) took the following variant with it. Rendered verbatim now.
fmt_test_has fmt_agg_decl 42 "@packed struct"
## #856: an arity-1 variant rendered from the FieldDecl head-token span lost its type arguments
## (`B(ptr(N))` became `B(ptr)`), still compiled and was idempotent. The payload group is verbatim now.
fmt_test_has_all fmt_enum_generic_payload 42 "B(ptr(u64))," "C(Option(u64)),"
## by-NAME struct construction re-attached the names POSITIONALLY -- values stayed put while names moved,
## the worst shape of all because the render still compiles.
fmt_test_has fmt_struct_lit_names 42 "D(b = 3)"
## Expr::Num carries an i64 printed signed, so u64 MAX rendered as `-1`, which re-parsed to
## `unchecked 0 - 1` and SIGILLed.
fmt_test_has fmt_big_literal 42 "18446744073709551615"
fmt_test_has_all fmt_literal_spelling 42 "0x2A" "0o52" "0b101010" "1_000" "0xffffffffffffffff"
fmt_test fmt_recursive_match_array 42
## `unchecked` is a p_factor PREFIX: the block form lost its braces, and Unchecked(Bitcast) double-emitted
## and GREW on every pass (the non-idempotent root).
fmt_test_has fmt_unchecked_forms 42 "unchecked bitcast(ptr(mut Pt), base)"
fmt_test_has fmt_unchecked_postfix 42 "unchecked (x.u)"
## an APOSTROPHE inside a struct-body comment opened a char literal in skip_balanced_group and swallowed
## the body, dropping @offset/@endian (42 -> 2).
fmt_test_has fmt_agg_body_comment 42 "@offset(3) b3"
## IR slice 3e: its `@packed` `@offset` overlay runs on every backend (the legacy twins answered 1).
run_a64 fmt_agg_body_comment 42
run_rv64 fmt_agg_body_comment 42
run_wat fmt_agg_body_comment 42
## nothing is recorded on the Decl, so @convert/@require/@abi/@export/@extern and `when` guards were all
## dropped -- including a BODYLESS @extern that came back WITH a body, defining the symbol it imports.
fmt_test_has fmt_decl_attrs 42 "@convert fn"
fmt_test_has_all value_position_attrs 42 "@export(\"value_export\")" "@inline fn"
fmt_test_has fmt_when_guard 42 "when target.arch == Arch.x86_64"
## a generic TYPE FUNCTION was normalized into a generic enum decl and rendered UNPARSEABLE (the second
## pass segfaulted); an EnumLit keeps only the base name span, losing the instance's type args.
fmt_test_has fmt_generic_typefn 42 "Either(A, B).L(a)"
## the `:=`/`=` probe accepted only a literal `=`, so `x -= 50` became `x := x - 50` and SHADOWED the
## local; a trailing `when` guard and a `u32.require(p)` alias were both dropped.
fmt_test_has fmt_decl_tails 42 "u32.require(is_nonzero)"
## Comptime §2.4 / Tooling §4.3 -- the formatter retains the semantic embed path while the existing
## x86 byte fixtures prove the baked payload remains exact. The needle is source text, not a comment.
fmt_test_has embed_bytes 42 'embed("test/embed_fixture.bin")'
fmt_test_has embed_byte_storage 42 'embed("test/embed_fixture.bin")'
fmt_test_has embed_typed_bytes 42 'embed("test/embed_fixture.bin")'
fmt_check accept_call_arg_conform_wide
## §5 fmt: ROOT fix (driver enum-name table) — call.field + call.METHOD(args) preserve args (workaround missed .method).
fmt_test fmt_call_method 42
## §5 fmt: precedence grouping (keep needed parens, drop redundant), nested match-arm body, nested aggregate lits.
fmt_test fmt_precedence 42
fmt_test fmt_nested_match 37
fmt_test fmt_nested_agg 52
## §5 fmt: `pub` visibility is preserved (recovered by source-scan; idempotence alone can't catch a drop).
fmt_test_has fmt_pub 42 "pub "
fmt_test fmt_types 42
## §5 fmt: a generic type decl `Opt(T) := enum { … }` keeps its `(T)` type-parameter header (was dropped → made
## the decl non-generic + non-idempotent); recovered by source-scan. Asserts the header survives.
fmt_test_has fmt_gen_enum 42 "(T)"
fmt_test fmt_array 42
fmt_test fmt_comments 42
## #1178: a comment after the LAST top-level declaration was deleted by `fmt` (Tooling §4.3.4 says
## comments are preserved verbatim). `fmt_test` compares the `##` COUNT of source vs output, which
## catches DELETION; the needle adds the part §4.3.4 actually demands — that the text survives
## VERBATIM, since `fmt` could keep the line count and rewrite what is on it. `fmt_test_has` greps
## `$o1`, the FORMATTER'S output, not the source: so a needle taken from the fixture's own `##`
## comment is the correct needle here, and was never the vacuous case. (An earlier commit on this
## branch dropped it on the opposite reading; corrected here, with the guard fixed below.)
fmt_test_has fmt_trailing_comment 42 "And one more after a blank line"
fmt_test fmt_comptime 42
fmt_test comptime_if 42
fmt_test fmt_comptime_match 42
fmt_test_has comptime_match_bare 42 "Scalar => comptime match k"
## P2-FMT-AST: statement-match comptime variant templates survive canonical emission; the arm-local
## reassignment needle locks `=` versus a second `:=`, while idempotence + exit 7 lock executable behavior.
fmt_test_has fmt_comptime_match_template 7 "local = local + 1"
fmt_test fmt_comptime_for 42
fmt_test fmt_float 42
fmt_test fmt_loop_expr 42
fmt_test fmt_try 42
## unary minus re-emits as `-x` (not the `unchecked 0 - x` desugar), idempotent + still runs: 42.
fmt_test fmt_neg 42
## a typed local binding `name : T = v` re-emits WITH its `: T` annotation (was dropped), idempotent: 42.
fmt_test fmt_typed_bind 42
fmt_test range_slice 42
fmt_test enum_global 42
fmt_test fmt_str_match 42
fmt_test fmt_typed_global 42
# fmt_limits now carries a leading `##` block: fmt_decl_anchor anchors comment attachment at the `@` of
# `@limits(` (name_start points inside it), so the block round-trips (comment fidelity) + the directive.
fmt_test fmt_limits 42
# §5 module-directive decls: import aliases (incl. `pub`) + a bodyless `@abi(syscall)` fn round-trip
# through fmt (was fail-loud "unsupported declaration kind" for both).
fmt_test fmt_module_directives 42
# §5 statement-form coverage: fmt now handles range/iterable `for`, `loop`/`break`/`continue`, `a[i] =`,
# `a[i].f =`, nested-field `o.p.x =`, and `deref(p) =` (was fail-loud "unsupported statement form"). The
# reused tests add AllocWith (alloc_with_elision) and the `unchecked { }` block (unchecked_block).
fmt_test fmt_statements 42
## §5 fmt (FN-6): an EXPRESSION-callee call is an ordinary Call whose ARG 0 is the callee — fmt rendered it
## literally as `fs(fs[0], 9)`, a different program. The needle locks the spelling (both forms build and run,
## so the exit alone cannot catch it). fmt also checks the arg-0 chain STRUCTURALLY, because the site set is
## keyed on a source OFFSET, unique only within one file, while `alatyr fmt <package>` formats many files in
## one process off that one global set.
fmt_test_has fmt_expr_callee 80 "fs[0](9)"
## §5 fmt (§9.3): `defer` round-trips as SURFACE syntax — it used to come back as the internal `__defer(…)` /
## `__deferblk()` markers, which survived only because the lower re-intercepts those names.
fmt_test_has fmt_defer 123 "defer mark(3)"
fmt_test_has fmt_defer 123 "defer {"
## §5 fmt: deep places + Slice(T) / [Struct; N] fields. The real lock is the NO-INITIALIZER local
## `mut xs : [A; 2]`, which was re-emitted as `= 0` — a silent miscompile (79 → 1).
fmt_test_has fmt_deep_places 79 "v : Slice(u64)"
## §5 fmt: an enum global ARRAY initializer + a wide-enum `return W.Some(<7-word struct>)`.
fmt_test_has fmt_enum_forms 49 "mut GE := [E.A(1), E.B(2)]"
## issue #393 / Control Flow §5.2 + Tooling §4.3 — an enum-variant PATTERN must come back out in the
## spelling the author wrote. `parse_pat_alt` keeps only the LAST path segment of `Result::Ok(h)` /
## `AllocError.OutOfMemory`, and both arm emitters re-emitted that bare tail, so `fmt` DELETED every
## qualifier. On this fixture that is fatal, not cosmetic: `cli::ambient_paths` injects the base
## prelude by scanning the source TEXT for the bare result-type name, and the patterns hold its only
## occurrence — the formatted output lost `Arena`/`allocate`/`AllocError` and stopped compiling, with
## `fmt` still exiting 0. The needles pin all three spellings in BOTH emitters; the single-line arm
## list also pins the bare arm staying bare, which the exit code alone cannot see.
fmt_test_has_all issue393_fmt_variant_qualification 42 "Result::Ok(h) => {" \
    "Result::Err(e) => {" "AllocError.OutOfMemory => {" "AllocError.SizeTooLarge => {" \
    "match t { Tag::Red => 1; Tag.Green => 2; Blue => 4 }" "Tag::Blue => {" "Tag.Blue => {"
## §5 fmt: the PARAMETER surface — head-token-only types (`ptr(mut R)`→`ptr`, `Slice(u64)`→`Slice`,
## `[u64;2]`→`u64`, `fn(u64)->E`→`fn`), erased `in out`/`out` modes and erased defaults. These were the
## worst of the family: formatting silently turned deref_field_write 42→0 and fn_value_enum_ret 42→211.
fmt_test_has fmt_param_types 42 "in out y : u64"
fmt_test_has fmt_param_types 42 "f : fn(u64) -> E"
## the same two, end-to-end on the EXISTING fixtures whose formatted form used to be a different program.
fmt_test_has deref_field_write 42 "ptr(mut Rec)"
fmt_test_has dyn_closure_mut_store 42 "ptr(mut s)"
## #1663 / Functions §1.6 (spec#152): `dyn_closure` now spells the canonical `ptr(s1)`, and the formatter
## must not invent the qualifier either.
fmt_test_has dyn_closure 42 "dyn_over(ptr(s1))"
fmt_test alloc_with_elision 42
fmt_test unchecked_block 42
# §5 expression-form coverage: fmt now round-trips a MULTI-PAYLOAD enum variant decl (verbatim payload
# group), the boolean short-circuit `and`/`or` + prefix `not` (parser op bytes 40/41/42), a string literal
# with an ESCAPE (raw-source span vs the decoded StrLit length), a GENERIC-INSTANCE struct literal
# (base-name field-name recovery), and a DESTRUCTURE import `(A, B) := mod` (retained verbatim span).
fmt_test fmt_operators_enum 42
# SYN-4 (Grammar §2.6): fmt round-trips an operator-def decl written on its own line after a bare-operand
# value decl (the binding-head boundary) — idempotent AND still builds+runs (the old parser errored here).
fmt_test operator_decl_own_line 42
# TUPLE spellings + a `mut` struct field. Every form here shares its AST node with an ARRAY form —
# `(3, 4)` and `[3, 4]` are both `Expr::ArrayLit`, `p.0` and `p[0]` are both `Index(base, Num(N,0,0))` —
# and `mut x` on a struct field is recorded NOWHERE in the AST, so fmt must read the written bracket and
# marker back out of the source. Before this, `t.1.0 = 20` rendered `t[1][0] = 20`, which the parser does
# not accept as a nested element write, so the SECOND fmt pass read fmt's own output as two bare statements
# and flattened the rest of the function; and a dropped field `mut` made a `typeinfo(T).fields` derive count
# zero mutable fields, returning 41 instead of 42 — a formatter silently changing what a program computes.
fmt_test_has_all fmt_tuple 42 "p : (u64, u64) = (3, 4)" "t.1.0 = 20" "a.0[2] = 7" \
    "mut t := (10, (99, 88))" "mut a : ([u8; 4], u64) = ([1, 2, 3, 4], 9)" \
    "cnt((u64, u64))" "mut x : u64"
fmt_test_has_all comptime_typeinfo_field_mutable 42 "mut x : u64"
## Tooling §4.3.3 — the 100-COLUMN limit, measured in Unicode scalars. Two assertions in each fixture,
## because a wrapper is wrong in both directions: the LONG constructs must fold (the `  epsilon_value :
## u64,` / `    epsilon = 500000,` / `    and alpha2 == 2` needles are one-item-per-line at the wrapped
## indent, and none of them existed before the fix), and the SHORT ones must stay put (`small_array_value
## := [1, 2, 3]`, `small_sum := alpha1 + alpha2` — those two are present before AND after, which is the
## point: they catch a fix that just wraps everything). `fmt_test` itself re-formats its own output, so
## the wrapped form is also asserted IDEMPOTENT — a trailing comma must reparse as the grammar's §2.6
## trailing `item-sep`, or pass 2 would drift.
fmt_test_has_all fmt_wrap_100col 42 "  epsilon_value : u64," "    epsilon = 500000," \
    "    700000000," "    555555555555555555," "small_array_value := [1, 2, 3]" \
    "narrow := fn(a : u64, b : u64) -> u64 {"
fmt_test_has_all fmt_wrap_binchain 42 "every_alpha_is_itself := alpha1 == 1 and" "    alpha2 == 2 and" \
    "    alpha6 == 6" "small_sum := alpha1 + alpha2" "  total_sum := wide("
## TOOL-28 (spec 1.12.0, #1918): the break comes AFTER the operator, for every operator. A `-` line start
## would be a new statement (Grammar §2.6, SYN-12), so the formatted `-` chain must still run to 42.
fmt_test_has_all fmt_wrap_chain_after_op 42 "xxxxxxxxxxxxxxxxxxxx := aaaaaaaaaaaaaaaaaaaa -" \
    "    bbbbbbbbbbbbbbbbbbbbbbbbb -" "    ccccccccccccccccccccccc -" "    dddddddddddddddddddd" \
    "yyyyyyyyyyyyyyyyyyyy := aaaaaaaaaaaaaaaaaaaa +" "zzzzzzzzzzzzzzzzzzzz := aaaaaaaaaaaaaaaaaaaa == 50 and" \
    "wwwwwwwwwwwwwwwwwwww := aaaaaaaaaaaaaaaaaaaa < bbbbbbbbbbbbbbbbbbbbbbbbb or"
## TOOL-29 (spec 1.13.0, #1988): an overflowing member chain, and one with an always multi-line link,
## break BEFORE each `.`, one link per continuation line; the formatted program must still run to 42.
fmt_test_has_all fmt_wrap_member_chain 42 "    .id()" "    .val" "    .bump(fn(v : u64) -> u64 {"
## Both spellings, so a fix cannot pass by always writing `mut`: the parser keeps only the POINTEE span
## for a sub-word bitcast target, so `mut` was absent from the AST and fmt wrote `ptr(u8)` for both —
## the same program today, a different SOURCE, and a build break the day pointer mutability is enforced.
fmt_test_has_all fmt_bitcast_ptr_mut 42 "bitcast(ptr(mut u8), addr)" "bitcast(ptr(u8), addr)"
## `fmt` rendered an `else if` chain as a NESTED `} else {` plus an inner `if` one level deeper. That inner
## `if` then sits last in a block, where the parser reclassifies a trailing `if` with single-expression arms
## as an if-EXPRESSION — so pass 2 reparsed a different tree than pass 1 wrote. All six non-idempotent
## modules of the compiler's own source were that ONE cause, and it was not cosmetic churn: where the arms
## are `deref(dp) = v` stores, the if-expression reparse keeps only the bare place and the STORE IS DROPPED —
## `fmt` was silently rewriting the program. The chain now renders flat, which is also the spelling Control
## Flow §4 names. `run` alongside `fmt_test_has_all` because the formatted program must still run.
fmt_test_has_all fmt_elseif_chain_stmt 42 "} else if "
run fmt_elseif_chain_stmt 42
## TOOL-23 (Tooling §4.3.3, spec 1.15.0; #1551): a one-line-eligible `match` that fits is joined with
## `; ` (fmt used `,`, a Parse error under SYN-8), braced arm bodies keep their braces, one that
## overflows is wrapped with no separator and its braced body as a block, a statement-position `match`
## whose arms each hold one expression is joined too, and one whose arm assigns is wrapped.
## `grep -F` reads a multi-line needle as alternatives, so each needle is one line, and the absence of
## a `,` after an arm is its own check.
fmt_test_has_all fmt_match_one_line 42 "  x : u64 = match s { Shade.Red => 1; Shade.Green => 2; Shade.Blue => 3 }" "  return match o { None => { 0 }; Some(v) => { v } }" "  y : u64 = match s { Shade.Red | Shade.Green => 10; Shade.Blue => { 20 } }" "  w : u64 = match s {" "    Shade.Red => 1000000000000000001 + 1000000000000000002" "    Shade.Blue => {" "  match o { None => { bump(ptr(mut acc), 4) }; Some(v) => { bump(ptr(mut acc), v) } }" "      r = 9"
if [ -f "$T/e2e_fmt_match_one_line.fmt1.al" ]; then
  if grep -qE '(=>.*|^ *\}),$' "$T/e2e_fmt_match_one_line.fmt1.al"; then
    echo "FAIL fmt_match_one_line(fmt-lacks): an arm is followed by ','"; fail=1
  else
    echo "ok   fmt_match_one_line(fmt-lacks): [no ',' after an arm]"
  fi
fi
run fmt_match_one_line 42
## §4.2.3 caps the LINE, but the verdict only ever saw the construct: a parameter list that fits and a
## pending `-> R` that does not still overflows, and an inline value-`if` whose condition fits while
## ` { 42 } else { 1 }` pushes the line past 100 does too. Since #1552 (TOOL-24) the value-`if` itself
## wraps, the outermost construct first, and its 96-column `if` line then fits, so the condition stays
## whole. `test/fmt_value_if_one_line.al` keeps a condition that still overflows, which is broken.
fmt_test_has_all fmt_wrap_if_expr_cond 42 "  if alpha_counter == 1 and bravo_counter == 1 and charlie_counter == 1 and alpha_counter != 9 {" "    42" "  } else {" "    1"
run fmt_wrap_if_expr_cond 42
## TOOL-24 (Tooling §4.3.3, spec 1.15.0; #1552): an eligible value-`if` that fits is joined, an `else if`
## chain included. One that overflows is wrapped in the statement-`if` shape, never broken inside a
## branch's `+` chain, with an `else if` chain kept flat. Its condition is broken after each operator
## only when the `if` line still overflows. A `match` branch is laid out on its own line once the `if`
## wraps. A tail `if` whose branch holds two elements keeps the block layout.
fmt_test_has_all fmt_value_if_one_line 42 "  b : u64 = if c { 5 } else { 6 }" "  d : u64 = if n == 0 { 1 } else if n == 1 { 2 } else { 3 }" "  z : u64 = if cond_long_name_here(n) {" "    4000000000000000000 + 10000000" "  y : u64 = if cond_long_name_here(n) { 3000000000000000000 } else { 4000000000000000000 + 1000000 }" "  e : u64 = if n == 0 {" "  } else if n == 1 {" "    1000000000000000003" "  if alpha_counter == 1 and" "    delta_counter == 1 and" "    alpha_counter != 9 {" "  g : u64 = if c {" "    match o { None => 1000000000000000000; Some(v) => v + 1000000000000000000 }" "    x : u64 = 30"
run fmt_value_if_one_line 42
fmt_test_has_all fmt_wrap_params_ret_reserve 42 "  h : u64," ") -> u64 {"
run fmt_wrap_params_ret_reserve 42
## The existing chain fixture was registered as `run` only, so it could not see the rendering — it was
## classed NONIDEMPOTENT by the arbiter while the gate stayed green.
fmt_test_has_all elseif_chain_value_form 42 "} else if "
## NOT registered through `fmt_test_has_all`: `display_tuple` carries an INTERIOR comment
## (`## expected: "(3, 4)" — 6 bytes.`) and fmt drops it, because the lexer emits no newline tokens and only
## leading top-level `##` blocks survive — the corpus-wide interior-comment gap (272 of 1 357 fixtures
## lose one), a reseed-class fix in
## `src/lexer.al`/`src/lexrt.al`. Its tuple rendering is covered by `fmt_tuple` above and by
## `scripts/fmt_corpus.sh`, whose ALLOW table records the residual instead of hiding it. Registering it here
## would make the gate red for a defect we have decided not to fix yet, which is worse than either.
fmt_test_has_all display_tuple_agg 42 "t : (Pt, u64) = (Pt(x = 1, y = 2), 9)"
fmt_test_has_all tuple_lit_arg 42 "display((u64, u64, u64), (10, 20, 30), sb)"
fmt_test_has_all tuple_nested_write 42 "mut t := (10, (99, 88))" "t.1.0 = 20" "t.1.1 = 12"
fmt_test_has_all standard_tuple_byte_component 42 "mut t : ([u8; 4], u64) = ([1, 2, 3, 4], 9)" "t.0[2] = 42"
## 34, not 42: this fixture's own header says 3*10 + 4.
fmt_test_has_all comptime_typeinfo_n 34 "cnt((u64, u64, u64, u64))"
# §5 CROSS-MODULE struct literal: field names recovered by source-scan when the struct decl is in an
# imported module (bare + generic-instance + qualified head), instead of fail-loud.
fmt_crossmod_test
fmt_package_test
flush_status_test
arena_init_mmap_failure_test
fmt_large_input_test 1200000 42
check_located reject_located_unbound 8
## Issue #194 / Tooling §5: a semantic diagnostic must name the line of the offending expression,
## not the enclosing function declaration. The line-7 fixture has two complete declarations before
## main, so reporting the last declaration is not an accidental pass.
build_reject_has reject_sema_line_1 "check: unbound name at line 1 in reject_sema_line_1"
check_reject_has reject_sema_line_1 "check: unbound name at line 1 in reject_sema_line_1"
build_reject_has reject_sema_line_3 "check: invalid at line 3 in reject_sema_line_3"
check_reject_has reject_sema_line_3 "check: invalid at line 3 in reject_sema_line_3"
build_reject_has reject_sema_line_4 "check: invalid at line 4 in reject_sema_line_4"
check_reject_has reject_sema_line_4 "check: invalid at line 4 in reject_sema_line_4"
build_reject_has reject_sema_line_7 "check: invalid at line 7 in reject_sema_line_7"
check_reject_has reject_sema_line_7 "check: invalid at line 7 in reject_sema_line_7"
## structural rejections now carry the fn's location (was "location not tracked"): a missing result
## and a mismatched `return <literal>` (whose Num node has no span → the fn-name catch-all locates it).
check_located reject_missing_result 1
check_located reject_return_type_mismatch 1
check_located_multi
## parse errors now carry a source location too (was a bare rc 9): a malformed decl on line 3.
check_parse_located reject_parse_located 3
## §5: the parse diagnostic now renders the EXPECTED token kind from the `ParseErr` payload (reachable
## after the multi-word enum-return fix) — `@` where a name is expected, `bar` where `:=` is expected.
check_parse_expected reject_parse_located 3 "expected a name"
check_parse_expected reject_parse_expected_assign 7 'expected `:=`'
## §3 / Functions §7.1: a comptime-variadic `fn(args : ...)` whose body walks the pack with
## `comptime for` — `sum(10, 20, 12)` unrolls to 42 (monomorphized, expanded at the call site).
## MOD §6.3: @export emits an exact linker symbol at the fn entry (exit 42 + `nm` shows the global).
check_export export_symbol 42 alatyr_answer
run value_position_attrs 42
check_accept value_position_attrs
check_export value_position_attrs 42 value_export
check_inline_value value_position_attrs value_position_attrs__add
## #1074: the same substitution on every backend that emits from the shared IR. Measured on the parent
## `cdcecb5c`: each of the four emitted a call to `add` (x86-ir and riscv64 `call`, aarch64 `bl`, wasm `call $`),
## and each of `inline_subst_ir`'s four callees was called the same way on all three twins.
check_inline_subst_ir value_position_attrs add
run inline_subst_ir 42
check_inline_subst_ir inline_subst_ir sum3 twice flip wrapadd
## MOD §6.3 on the WAT backend (the fourth backend): @export emits a WASM `(export "name" (func $f))`
## entry — the module still runs to 42 under wasmtime, and the export entry is present in the WAT.
run_wat export_symbol 42
check_wat_has export_symbol '(export "alatyr_answer"'
run_wat value_position_attrs 42
check_wat_has value_position_attrs '(export "value_export"'
## MOD §7: @extern import routes calls to the external symbol; paired with @export it links internally.
## @extern/@export call routing now on ALL FOUR backends. The three register-ISA backends (x86_64 +
## aarch64 + riscv64) link the @extern to the internally-@export'd sibling in the same object, so
## extern_call RUNS to 42 there. The WAT backend routes the call to a WASM `(import "env" "sym" …)`
## instead — correct FFI emission, but WASM resolves imports from the HOST, not internally, so the
## paired-internally extern_call module is structurally valid yet unrunnable under a bare wasmtime
## (missing host import). It is therefore NOT swept (a bare `run` would flag the unsatisfied import as
## a miscompile); WAT fidelity is checked structurally by check_wat_has (the import entry is present
## and wat2wasm accepts the module). run_x86/run_a64/run_rv64 are sweep-excluded (grep `^run [a-z]`).
check_wat_has extern_call '(import "env" "shared_impl"'
run_x86 extern_call 42
run_a64 extern_call 42
run_rv64 extern_call 42
## WIDE-ENUM SRET return (enum {disc,payload} total > 8 words) — a64 via x8 indirect result, x86 via the hidden
## result pointer. Now CROSS-BACKEND: x86 and a64 MATCH, wasm MATCHes, rv64 traps (all accepted by the sweeps).
## (x86 previously fail-loud on the literal form and SILENT-0 on the var form — both fixed with the SRET routing.)
## an ENUM LOCAL passed as a call ARGUMENT: a callee's enum param slot holds a POINTER to the caller's
## {disc,payload…} block, but a64's arg paths only knew struct/array/slice locals, so an enum local fell to the
## scalar path and its word 0 (the DISCRIMINANT) was passed as the pointer → raw SIGSEGV for narrow AND wide
## enums. Fixed on all three a64 arg paths. x86/a64/wasm MATCH 43, rv64 traps.
run enum_local_by_ref_arg 43
## WIDE-ENUM SRET call-ARG + TAIL-FORWARD. Now CROSS-BACKEND: x86 was a SEGFAULT (call-arg) and a SILENT 0
## (tail-forward) until a destination was wired for the hidden result pointer. x86/a64/wasm MATCH, rv64 traps.
run enum_sret_wide_call_arg 22
run enum_sret_wide_tail_forward 22
## `match <enum call>` with NO intervening binding. The TAIL VALUE spelling stored only disc + payload[0], dropping
## every later payload word (SILENT: N.Two(10,11) bound (a,b) as (10,0)); the WIDE (SRET) callee has no return
## registers at all and SEGFAULTED in both spellings. x86 MATCHes; a64/rv64/wasm trap.
run enum_match_call_scrut 50
run enum_sret_wide_match_call 32
## the same two SRET shapes at a second width, cross-verified by the rv64 lane — ALL FOUR backends agree
## (x86 = a64 = rv64 = wasm), which is what proved the x86 fixes rather than merely making the fixtures pass.
run enum_sret_wide_arg 16
run enum_sret_wide_tail 38
run enum_sret_wide_scalar 48
run enum_sret_wide_disc 75
run enum_sret_wide_local 30
## FFI (spec 150 §FN-9): C-ABI foreign calls — link an Alatyr program against a pure C stub object.
## `scalar_call` proves the harness + the scalar ABI (a,b,c in rdi/rsi/rdx = our internal ABI). The
## `struct_arg` test exercises the SysV struct-by-value INTEGER classing: a 16-byte all-integer struct
## in TWO regs (p.x->rdi, p.y->rsi; sumpt = p.x - p.y is ORDER-SENSITIVE) + a 1-eightbyte struct in
## ONE reg. x86_64-only (the C ABI is arch-specific), so run_ffi is sweep-excluded (grep `^run [a-z]`).
run_ffi scalar_call 42
run_ffi struct_arg 42
## Bounded sub-word aggregate seam: SysV packs two consecutive `u8` fields into one INTEGER eightbyte.
## The process exits with 51 because the fixture's mathematical answer is 307 (`307 mod 256`).
run_ffi struct_u8_arg 51
## Issue #168: the exact two-u8 packed shape must cross both aggregate directions. Each echo fixture
## exercises its direction's argument and return path, and both language sides read both fields.
run_ffi issue168_u8_pair_to_c 68
run_ffi issue168_u8_pair_from_c 68
## The bounded slice must not widen the old located refusal: two u16 fields remain unsupported.
build_reject_has ffi/issue168_u8_pair_unsupported "selfhost: @abi(c) aggregate with a non-eightbyte-aligned field"
## Increment 2 — FLOAT/SSE class. `float_call`: f64 scalar args in %xmm0/%xmm1 + an f64 RETURN read
## from %xmm0 (subd = a - b, ORDER-SENSITIVE). `float_mix`: MIXED i64+f64 scalar args on INDEPENDENT
## SysV counters (i,j->rdi,rsi ; x,y->xmm0,xmm1). `struct_float_arg`: an all-double struct D{f64,f64}
## by value in %xmm0/%xmm1 (SSE eightbytes) + a mixed M{i64,f64} splitting one INTEGER (%rdi) + one
## SSE (%xmm0) eightbyte. `struct_ret`: aggregate RETURN <=16B — an all-integer Pt{i64,i64} in
## %rax:%rdx + an all-double D{f64,f64} in %xmm0:%xmm1, each field read back + subtracted (swap-sensitive).
run_ffi float_call 42
run_ffi float_mix 42
run_ffi struct_float_arg 42
run_ffi struct_ret 42
## Increment 3a — MEMORY class (struct > 16 bytes). `struct_big_arg`: a 24-byte Big{i64,i64,i64}
## passed BY VALUE ON THE STACK (16-aligned area; sumbig = a + b - c, order/value-sensitive).
## `struct_big_ret`: a 24-byte Big RETURNED via SRET (hidden %rdi result pointer; the callee writes
## {a,b,c} into the caller's destination local, all three fields read back as a - b + c).
run_ffi struct_big_arg 42
run_ffi struct_big_ret 42
## Increment 3b — RECEIVING side: an exported `@abi(c)` Alatyr fn CALLED FROM C (its SysV prologue
## reads params from the SysV registers, its return rides the classed result registers). Each round-
## trips Alatyr -> C -> Alatyr = 42. `recv_scalar`: two i64 params (%rdi,%rsi) -> %rax. `recv_float`:
## two f64 params (%xmm0,%xmm1) -> %xmm0. `recv_struct`: a 16-byte all-integer Pt{i64,i64} BY VALUE
## in %rdi,%rsi (segfaults if read as the internal by-ref pointer). `recv_struct_ret`: an all-integer
## Pt{i64,i64} RETURNED in %rax:%rdx. `recv_struct_ret_sse`: an all-double D{f64,f64} RETURNED in
## %xmm0:%xmm1 (the classed-return remap; alt_mkd SWAPS its args so a missing remap yields 30 not 42).
run_ffi recv_scalar 42
run_ffi recv_float 42
run_ffi recv_struct 42
run_ffi recv_struct_ret 42
run_ffi recv_struct_ret_sse 42
## Increment 3c — the remaining C-ABI corners. `scalar_stack_args`: 8 integer args (>6) — args 7,8
## spill onto the STACK (arg7 at the lowest address). `sse_stack_args`: 9 f64 args (>8) — the 9th
## spills onto the stack. `str_arg`/`enum_arg`: a str / a <=16B enum passed BY VALUE, classed into
## two INTEGER eightbytes (an enum has no float fields). `recv_struct_big`: an @abi(c) fn RECEIVING a
## >16B struct BY VALUE on the caller's stack. `recv_struct_big_ret`: an @abi(c) fn RETURNING a >16B
## struct to C via SysV SRET (hidden %rdi result pointer, struct written up-growing, ptr in %rax).
run_ffi scalar_stack_args 42
run_ffi sse_stack_args 42
run_ffi str_arg 42
run_ffi enum_arg 42
run_ffi recv_struct_big 42
run_ffi recv_struct_big_ret 42
## Increment 3d (spec 50 §7.3) — C-VARIADICS (the final @abi(c) codegen corner). A callee whose last
## param is a bare `...` rest under @abi(c) is a C-variadic: the call passes fixed args + N extra
## variadic args, each classed by its OWN expression type (integer -> next int reg/stack, float ->
## next XMM/stack), and emits `movb $<n>, %al` (n = XMM regs used) before the `call` (SysV variadic
## requirement). `variadic_int`: three `long` varargs summed via va_arg -> 42 (%al = 0). `variadic_
## mixed`: a mix of long + double varargs (the two doubles ride %xmm0/%xmm1 -> %al MUST be 2) -> 42.
run_ffi variadic_int 42
run_ffi variadic_mixed 42
## MOD-9 (Modules §7.5 / Manifest appendix §3.5) — manifest-driven foreign-library LINKING. `dynm`:
## a `libs = [Lib(name="m", link=LinkMode.dynamic)]` package links libm dynamically (`cc -nostartfiles
## … -lm`), calls `sqrt(1764.0)` -> 42. `statstub`: the hermetic-static DEFAULT — a local `.a` archive
## absorbed by `ld -static … -L<dir> -lstub`, `add1(41)` -> 42. x86_64/manifest-specific (sweep-excluded).
run_link dynm 42
run_link_static statstub 42
run_library_target objectlib object 42
run_library_target staticlib static_lib 42
production_test_dce
abi_reachability_dce
library_dce_scope
many_modules_package
## CT / Comptime §7: the `when <comptime-predicate>` DECLARATION-GUARD. Two companion `answer` fns +
## two `bonus` inferred constants gated by complementary target predicates; the FALSE-guarded decls
## (one calling a nonexistent fn) are dropped before name-resolution/emission (Phase B §9), so the
## program builds+links+runs to 42 instead of a duplicate-label / undefined-symbol failure. The fold
## targets x86_64 (like `comptime if`), so run_x86 (sweep-excluded).
run_x86 when_guard 42
## ARCH-IDENTITY (Tooling §2.7 + CT-5): `target.*` is the RESOLVED SELECTED machine model, so EVERY backend
## must fold `target.arch` to the machine it emits FOR and must honour a `when` declaration guard.
## aarch64/riscv64/wat folded `target.arch` as `x86_64` — "so the sweep compares like-for-like" — and ignored
## `Decl.when_cond` entirely, which is why the library could not express an arch gate and `lib/std/thread.al`
## reached `as` with x86 mnemonics on every backend. Deliberately a plain `run` (sweep-INCLUDED, unlike
## `when_guard` above): every arch-gated body returns 42, so it MATCHes on x86/a64/rv64 and traps cleanly on
## wat, whose machine v1's `Arch` enum does not name (WASM is additive, FND-6). The pre-fix aarch64 emit of
## this same program dies at `as` on a duplicate `tag` label.
run when_guard_arch 42
## CT / Comptime §7: the `when`-guard EXTENDED to TYPED bindings + struct/enum TYPE decls (CT-5). Same
## fold+drop as the fn form; the parser now attaches `Decl.when_cond` on these decl shapes too. Each
## folds against x86_64, so run_x86 (sweep-excluded). BINDING: a typed `val : u64 = 42 when x86_64`
## (kept) + `= 100 when aarch64` (dropped, declared LAST so last-match would give 100 if not dropped)
## → 42. STRUCT: 2-field `Cfg when x86_64` (kept) + 5-field `Cfg when aarch64` (dropped LAST); `Cfg.size()`
## = 16 → 16+26 = 42 (66 if the false decl survived). ENUM: `Sh.Answer(u64) when x86_64` kept, `when
## aarch64` variant dropped; builds+runs to 42 with the false-guarded enum excluded.
## #711: a discarded wide-SRET call needs a destination. x86-only for now — aarch64's bare-statement
## arm has the identical gap (it never sets `A64_SRET_DST_ON`), so registering this cross-backend
## would assert a fix that only one backend has.
## Cross-backend since #714: aarch64 gives a discarded wide call a scratch block for its x8 too, in
## statement position and as a void fn's trailing value, and loads x8 on a generic call whose declared
## return is a concrete wide struct.
run sret_discard_statement 42
run sret_discard_void_tail 42
run sret_generic_decl_ret 42
## #711 generic half: the SAME shape through a GENERIC callee (`-> T` instantiated with a 9-word
## struct), UNMASKED — the bare generic call is first and binds nothing before it, so no stale
## destination in %rdi can stand in for the missing one. `rv64_sret_call_paths.al` only reaches this
## shape masked (it binds two wide-SRET results first), which is why the fix could look done while the
## generic half still segfaulted. x86-only for the same reason as above: aarch64's ExprStmt arm never
## sets `A64_SRET_DST_ON` (#714), so this traps there; riscv64 and wasm already publish a destination.
run_x86 sret_discard_generic 42
## The `when` declaration-guard fixtures are TARGET-NEUTRAL (owner decision 2026-10-15): each target
## declares its own binding / struct and checks it, so the guarded program answers 42 on every backend
## that folds its guards (they used to answer a designed per-target value — 100 on aarch64 — which the
## cross-backend counter could not tell from a wrong one). `when_guard_struct` declares no `Cfg` for wasm
## (it has no `Arch` variant), so wasm refuses it loudly and it is not registered there.
run when_guard_binding 42
run_a64 when_guard_binding 42
run_rv64 when_guard_binding 42
run_wat when_guard_binding 42
run_x86 when_guard_struct 42
run_a64 when_guard_struct 42
run_rv64 when_guard_struct 42
run_x86 when_guard_enum 42
## CT-4/CT-5: a comptime PREDICATE on a GENERIC fn (`when size(T) <= 8`) gates INSTANTIATION — the
## guard is folded per-instance at monomorphization with `T` = the concrete type. ACCEPT: `pick(u64,42)`
## (size 8 <= 8) → instance emitted → 42. REJECT: `pick(Big,42)` (size 24 > 8) → instance dropped →
## `pick__Big` undefined → build fails loud (build_reject). x86-focused generic emission, so run_x86.
run_x86 when_predicate 42
build_reject when_predicate_reject
## CT-4/CT-5: sema mirrors the size-predicate fold to give `check` a SOURCE-LOCATED reject (not a bare
## undefined-symbol LINK error) when a generic `when size(T)` guard folds FALSE for a call's concrete
## type-arg. `pick(Big, 42)` (Big a 3-word struct, size 24 > 8) → the guard folds FALSE → `check` rejects
## AND locates the call (line 12). The faithful-SUBSET boundary: sema folds only size/struct-enum, so the
## is-KIND / count / named-predicate rejects below stay LINK-time (build_reject), never wrongly check-reject.
check_located when_reject_located 12
## CT-4/CT-5: a STRUCTURAL is-KIND predicate — `when match typeinfo(T) { Struct(_) => true; _ => false }`
## (the spec's `TypeInfo`-tagged-enum surface, appendix §4.1) gates INSTANTIATION by T's KIND. ACCEPT:
## `pick(S,42)` (S a struct → kind Struct → 42). REJECT: `pick(u64,42)` (scalar → kind Scalar ≠ Struct →
## instance dropped → `pick__u64` undefined → build fails loud). x86-focused generic emission, so run_x86.
run_x86 when_predicate_kind 42
build_reject when_predicate_kind_reject
## CT-4/CT-5: the sema when-guard fold-mirror now also covers the is-KIND form, so `pick(u64,42)`
## (u64 a concrete scalar → kind Scalar ≠ Struct) is rejected by `check` with a SOURCE-LOCATED diagnostic
## at the call site (line 11), not only as a link-time undefined symbol. Faithful subset: sema folds the
## kind only for a PROVABLY-CONCRETE type-arg (declared struct/enum/brand, or a recognized scalar/ptr/str/
## fn/array/tuple spelling); an abstract enclosing type-param stays UNFOLDED → admit → never a wrong reject.
check_located when_predicate_kind_reject 11
## CT-4/CT-5: a MULTI-TYPE-PARAM predicate — `when size(V) <= 8` folds against the SECOND type-param's
## instance type. ACCEPT: `pair(u64,u32,42)` (size(u32)=4<=8 → 42). REJECT: `pair(u64,Big,42)` (size(Big)=24>8
## → `pair__u64__Big` dropped → undefined → build fails loud); a build that resolved size against the leading
## `K` would wrongly succeed, so the reject guards the 2nd-param substitution. x86-focused, so run_x86.
run_x86 when_predicate_2tp 42
build_reject when_predicate_2tp_reject
## CT-4: a NAMED comptime PREDICATE as the bound — `is_small := fn(T:type)->bool { size(T) <= 8 }` used as
## `when is_small(T)` ("a constraint is an ordinary comptime fn(type) bool"). The instantiation fold INLINES
## the predicate's single trailing bool expr (its `T` bound to the call's type arg → the concrete instance).
## ACCEPT: `pick(u64,42)` (is_small(u64) → size 8 <= 8 → 42). REJECT: `pick(Big,42)` (size 24 > 8 → instance
## dropped → `pick__Big` undefined → build fails loud). x86-focused generic emission, so run_x86.
run_x86 when_named_pred 42
build_reject when_named_pred_reject
## CT-4: the sema fold-mirror INLINES a named comptime predicate too — `when is_small(T)` resolves the
## callee, inlines its single bool body under the type-arg binding, and folds — so `pick(Big,42)` is rejected
## by `check` with a LOCATED diagnostic at the call site (line 15), not only at link. Same faithful-subset
## boundary as the size/is-kind forms (a not-yet-monomorphized arg stays admitted).
check_located when_named_pred_reject 15
## Issue #697 — a local annotation naming no type is refused at its line, bare, as a `ptr` pointee, and
## as a path-qualified pointee; the parent accepted all three at rc 0.
check_located issue697_unknown_ann_bare 5
check_located issue697_unknown_ann_ptr 4
check_located issue697_unknown_ann_ptr_qual 4
build_reject issue697_unknown_ann_bare
build_reject issue697_unknown_ann_ptr
build_reject issue697_unknown_ann_ptr_qual
## Issue #716 — the same named predicate written as a lone `return <expr>` body. The body reader matched
## `deref(stmt_p(Stmt, bs))`, which the lowering compared against tag 0, so the parent took a `return` for
## "not foldable" and silently kept the FALSE instance (`pick(Big, 42)` ran to 42). The TRUE twin keeps
## the refusal honest.
build_reject issue716_named_pred_return_reject
check_located issue716_named_pred_return_reject 10
run_x86 issue716_named_pred_return 42
## Issue #716 — a local bound from a module-const struct's `str` field was given ONE slot word by
## `collect_slots` (its inline `Field` arm was compared against tag 0) while the store wrote two. The
## parent ran these to 41 and 37.
run issue716_const_str_field_local 42
run issue716_const_str_field_alias 42
## CT-4/CT-5: a structural FIELD-COUNT bound — `when typeinfo(T).fields.len >= 2` (the spec's
## `TypeInfo.Struct{fields:[Field]}` surface, appendix §4.1), the count folded per-instance. ACCEPT:
## `pick(S,42)` (S a 2-field struct → 2 >= 2 → 42). REJECT: `pick(One,42)` (1-field struct → 1 < 2). The
## sema fold-mirror folds this in the two-pass BUILD path (`-o` / sema-on-build), where the reject is a
## SOURCE-LOCATED `check` diagnostic (line 13) — so `build_reject` stays green. It is intentionally NOT a
## `check_located` test: the single-pass `check` SUBCOMMAND parses with an EMPTY enum table, so the parser's
## `is_generic_enum_ctor` rewrites the postfix `typeinfo(T).fields.len` to `Field(Var(typeinfo), …)`, ERASING
## the `(T)` type-arg — so `check` alone cannot recover T to fold, and safely admits (never a wrong reject).
run_x86 when_field_count 42
build_reject when_field_count_reject
## same shape: a build_reject fixture that `check` used to accept. check and build now agree.
check_located when_field_count_reject 13
## CT: `typeinfo(T).n` comptime member count (struct field / tuple component) as a comptime-for bound.
run comptime_typeinfo_n 34
## CT-6: Field.type is a comptime type value supplied to a generic field derive. The mixed u64/u32
## struct makes a stale enclosing-type or first-field-type substitution fail loudly. Register it on
## every emitter; the architecture helpers soft-skip only when their cross-toolchain is unavailable.
run comptime_typeinfo_field_type 42
run_a64 comptime_typeinfo_field_type 42
run_rv64 comptime_typeinfo_field_type 42
run_wat comptime_typeinfo_field_type 42
## CT-6/TYP-9: concrete (non-generic) ordinary struct projection through a comptime Field. This
## closes the backend gap where CompField was only unrolled inside a generic mono instance.
run comptime_typeinfo_field_projection 42
run_a64 comptime_typeinfo_field_projection 42
run_rv64 comptime_typeinfo_field_projection 42
run_wat comptime_typeinfo_field_projection 42
## Aggregate Field values remain outside this bounded scalar slice and must fail loud at lower time.
build_reject_has reject_comptime_typeinfo_aggregate_projection "comptime field projection of an aggregate"
check_wat_has reject_comptime_typeinfo_aggregate_projection "unsupported comptime-field access"
## CT-6: `Field.offset` is comptime metadata, using the same byte/word layout calculators as value
## access. Covers ordinary word layout, @packed byte layout, and a standard direct byte-array layout.
run_x86 comptime_typeinfo_field_offset 34
## CT: the SPEC-LITERAL nested forms `typeinfo(T).fields.len` (struct field count) and
## `typeinfo(T).variants.len` (enum variant count) as comptime-for bounds — the enum case is net-new.
run comptime_typeinfo_fields_len 42
run comptime_typeinfo_variants_len 42
## Comptime capability queries (Comptime §7): inspect an operand without evaluating it,
## folding the bounded resolution predicate to a bool before lower. Both true and false paths, plus side-effect suppression,
## are covered. Malformed arity is a check-time rejection.
check_accept compiles_module_query
## Semantically valid module source still has no executable entry when compiled alone.
build_reject_has compiles_module_query "codegen: package entry does not resolve to a declaration at line 1 in compiles_module_query"
run compiles_value_query 42
## QUERY/CT-6: the build-path query mirror must agree with ordinary scalar `v.(f)` Field
## projection. `sum_projection` proves the ordinary call path; the query checks the same u64 field
## true and the incompatible str sink false, without evaluating either operand.
run query_typeinfo_field_projection 42
## QUERY/CT-6: the capability-query mirror preserves aggregate field types without entering the
## ordinary aggregate value-position emitter, which remains fail-loud until its ABI is unified.
run query_typeinfo_aggregate_projection 42
run query_typeinfo_generic_instance 42
run query_qualified_public 42
run query_module_alias 42
run compiles_query 41
run compiles_type_mismatch 42
run resolves_query 42
run query_no_eval 42
run query_unselected_branch 42
run query_rollback 42
run query_aggregate_compiles 42
run query_aggregate_negative 42
run query_aggregate_no_eval 42
run query_constructor_binary_positive 42
run query_constructor_binary_negative 42
check_reject reject_constructor_binary
check_reject reject_query_arity
## CT: implicit generic type-arg inferred from a struct-literal value arg (resolution + instance-tag agree).
run generic_structlit_infer 42
## CT: a struct-literal-inferred generic instance dedups against the same instance reached cleanly
## (canonical decl-name tag; else a duplicate `__W` symbol).
run generic_structlit_dedup 42
check_accept repr_attr_parse
run repr_attr_parse 42
run variadic_sum 42
## a LEADING FIXED param before the `...` rest: accum(100, 10, 20, 12) = 100 + 10 + 20 + 12 = 142.
run variadic_accum 142
check_accept variadic_param_default
run variadic_param_default 42
## HETEROGENEOUS pack (§7.1): struct (multi-word) pack args — the loop var aliases each arg's type, so
## p.x/p.y resolve. span(a, b) over two Pt values = (10+5)+(20+7) = 42.
run variadic_struct 42
## CONTROL FLOW in the unrolled body: maxof(3, 42, 7, 20) with `if v > m { m = v }` per element = 42.
run variadic_max 42
## §7.2 SLICE variadic `xs : ...u64` — trailing args gathered into ONE runtime `[u64]` slice the body
## walks with `for x in xs`. Native scalar element, x86_64 (call-site gather is x86-only for now, so
## `run_x86` keeps it out of the sweeps — non-x86 backends are a follow-up). sum(10, 20, 12) = 42.
run_x86 slice_variadic 42
## §7.2 SLICE variadic WITH a leading fixed param `fn(base : u64, xs : ...u64)` — the fixed arg rides
## argreg(0), the gathered slice argreg(1). sumfrom(2, 10, 20, 10) seeds s=base then sums = 42. x86_64
## only (call-site gather is x86-only), so `run_x86` keeps it out of the non-x86 sweeps.
run_x86 slice_variadic_fixed 42
## §7.2 SLICE variadic with a FLOAT element `xs : ...f64` — the gathered args' f64 bits ride the slice;
## the param binds `eek == 9` so `for x in xs` yields a float loop var and the sum uses the xmm path.
## fsum(1.5, 2.5, 38.0) = 42.0 -> u64 = 42. x86_64 only (call-site gather is x86-only for now).
run_x86 slice_variadic_float 42
## §7.2 SLICE variadic with a STRUCT element `xs : ...Pt` — the gather lays `stride` words per element
## into a contiguous data block; the `...Pt` param binds `eek == 2` so `for p in xs` reads each element
## by reference. psum(Pt(10,11), Pt(20,1)) = 42. x86_64 only (call-site gather is x86-only for now).
run_x86 slice_variadic_struct_elem 42
## §7.2 SLICE variadic with an ENUM element `xs : ...Sh` — like the struct element, `stride` (1 + max
## payload) words per element; the `...Sh` param binds `eek == 3` so `for x in xs { match x }` reads
## each element by reference. esum(Sh.Sq(20), Sh.Tri(11)) = 42. x86_64 only (call-site gather).
run_x86 slice_variadic_enum_elem 42
## §7.2 SLICE variadic with MORE THAN SIX gathered args — the old `ng > 6` cap on the call-site gather
## was purely conservative and is now lifted (both the scalar and the aggregate gather loops are
## `ng`-general). SCALAR: sum of EIGHT u64 = 42. AGGREGATE: SEVEN struct elements (odd count) and EIGHT
## enum elements, each summing to 42. These use `run` (not `run_x86`) so the sweeps exercise them too:
## the call-site gather is x86-only, so on the non-x86 backends the slice-variadic call cleanly TRAPS
## (aarch64/riscv64 SIGTRAP, wat `unreachable`) — acceptable (a trap is never a silent miscompile).
run slice_variadic_scalar8 42
run slice_variadic_struct7 42
run slice_variadic_enum8 42
## §4 ABI / §8: multiple aggregate-value args in one call now get distinct agg-temp slices (was a silent
## alias miscompile). Flat (2 struct literals = 42) and nested (struct lit + struct-returning call = 42).
run multi_agg_arg 42
run nested_agg_arg 42
## §4/§8: runtime tuple element access t.N on a by-ref tuple PARAM (was a silent miscompile → 120).
run tuple_param 42
## §4/§8: MIXED-KIND tuple local (scalar then wider struct) — element N uses its own type+offset (was 36).
run tuple_mixed_kind 42
## §4/§8: MIXED-KIND tuple PARAM field access (by-ref dual) — t.1.x/.y resolve the struct component.
run tuple_param_mixed 42
## I11: match on an ENUM component that is NOT first (`match t.1`) — enum type from mixed-tuple tcomps.
run tuple_enum_later 42
## §4/§8: NESTED mixed-kind tuple element access (t.N.M) — component N's nested words read at its
## cumulative offset (was fail-loud). tuple_nested_index_legacy now COMPILES: t.0+t.1.0+t.1.1 = 40+1+1.
run tuple_nested_index_legacy 42
## I11 — the narrow-reservation slot collision behind the `emit_stmts` frame-layout lottery. `emit_gas`
## bound the name `tbc` twice: once as a `usize` scratch level and once as a 3-word struct. `:=` locals are
## function-scoped and the binders no-op on an already-bound name, so the struct inherited the ONE-word slot,
## stored over two neighbouring locals, and read `tbc.ok` from a slot NOTHING wrote — stale stack. When it
## came up non-zero, `array_of_tuples` exited 1 instead of 42 while `fixpoint.sh` and a tree-level `cmp` of
## the emitted GAS both stayed green, because `src/` has no array-of-tuple local to expose it.
## The legacy emitter keeps that refusal (`require_reservation`). Since IR-41 (#1786) the shared IR builds
## this `main` on x86_64 too, as it already did on the twins: the scalar `t` is a virtual register and the
## struct `t` a 24-byte frame object of its own, so the two never share storage. The program is valid
## (Declarations §5: scope is lexical and block-structured, and each `t` lives in its own block) and answers
## 42 on all four backends. The fixture's name records its history, not a refusal.
run reject_narrow_slot_rebind 42
## §4/§8: NESTED mixed-kind tuple element access on a scalar-then-nested-tuple local: t.1.0/t.1.1.
run tuple_nested_index 42
## §4/§8: ONE-level TUPLE-element WRITE `t.N = v` (store dual of the tuple READ `t.N`) — overwrite t.1/t.2 of
## a flat scalar tuple LOCAL, the neighbour t.0 survives. Was a fail-loud "float literal" MISDIAGNOSIS. 10+99+12-79=42.
run tuple_elem_write 42
## §4/§8: NESTED mixed-kind tuple element WRITE `t.N.M = v` (store dual of the two-level read) — overwrite
## both words of a flat single-word tuple component; the scalar neighbour survives. 10 + 20 + 12 = 42.
run tuple_nested_write 42
## SOUNDNESS fail-loud: nested t.N.M where component N has a MULTI-WORD position (`(1,(100,200))`) — the
## flat single-word-position gate (tcomp ek==6) rejects it rather than truncating/mis-offsetting (was 120).
build_reject_has reject_nested_tuple_deep "nested mixed-kind tuple element access"
## SOUNDNESS fail-loud (WRITE dual): a nested tuple STORE `t.N.M = v` into a component with a MULTI-WORD
## position is rejected by the same ek==6 gate (falls through to emit_index_addr's guard), never mis-addressed.
build_reject_has reject_nested_tuple_write_deep "nested mixed-kind tuple element access"
## FN §5.1: NAMED call arguments — out-of-order diff(b=8, a=50) reorders to diff(50,8)=42; unknown name = fail-loud.
run named_args 42
build_reject_has reject_named_arg_unknown 'the named argument `c` matches no parameter of the callee'
limit_scope_multi
issue516_root_module_test
## SYN-4: newline-as-separator for struct fields / call args / block statements (no comma/`;`).
run syn4_separators 42
run_x86 raw_asm_exit 42
run_x86 checked_overflow 132
run_x86 checked_routed_div_zero 132
run_x86 checked_routed_narrow 132
run_x86 checked_custom_routed_narrow 132
run_x86 unchecked_routed_add 42
## §4 built-in narrow-width WRAP on ALL FOUR backends. This one is a PLAIN `run`: the a64/rv64/wasm
## sweeps re-emit it and must agree on 54, so it verifies the non-x86 wrap (uN mod 2^N, iN signed
## range) end-to-end — `a+b`/`a*b`/`b-a` on `u8` truncated then division-lifted (see the test header).
run narrow_wrap_multiarch 54
## The `if x < 50` exit-code form of the same wrap; run_x86 (its 42/1 discrimination is x86-shaped —
## the plain-run multiarch coverage above is what exercises the three non-x86 backends).
run narrow_wrap_builtin 42
## Checked narrow-width overflow TRAPS (I11/CG-8): 200u8+100u8 > 255 → 132. run_x86 checks the exact
## trap exit here; the wrap/trap ARE emitted on all four backends (the sweeps accept a trap as exit
## >= 128 rather than asserting 132, so the precise trap code is pinned on x86_64 only).
run_x86 checked_narrow_ovf 132
run checked_narrow_shift_oob 132
## §8.1 `@require(pred) T` VALIDITY CONTRACTS: constructing a require-typed value via `T(v)` checks a
## comptime predicate and TRAPS (`ud2` → 132) when it is false — the checked mechanism, exactly like a
## narrowing overflow (§4.2). A SATISFYING construction runs (require_ok → 42); a VIOLATING one traps
## (require_trap → 132); an `unchecked` grant DROPS the check so a violating construction does NOT trap
## (require_unchecked → 42). Named f32/f64 predicates additionally lock the SSE `%xmm0` argument path
## (require_float_ok → 42; require_float_trap → 132). x86-only (the checked-predicate trap is emitted
## by the x86 back end).
run_x86 require_ok 42
run_x86 require_trap 132
run_x86 require_unchecked 42
## TYP-12 §8.1 — the AGGREGATE constructor gate. `R(v)` over a named plain struct evaluates `v` once,
## calls the predicate once through the ordinary by-value aggregate ABI, and delivers the value only on
## true; a false predicate is the CG-13 inline trap (132), never `panic`. `unchecked` drops the whole
## predicate path. `require_struct_ok` returns `hi - lo` = 10 by construction, not 42: it also proves the
## preserved value does not alias the predicate's temporary copy, and that the UFCS `Pair.require(p)` and
## prefix `@require(p) Pair` spellings agree. The frozen seed rejects these programs outright.
run_x86 require_struct_ok 10
run_x86 require_struct_trap 132
run_x86 require_struct_unchecked 42
run_x86 require_struct_wide 42
## TYP-12 §8.1 — ordinary tagged enum underlying type: checked construction copies the complete
## discriminant + two-word payload into a distinct predicate argument, preserves the result for an
## aggregate sink/return, and accepts both enum Vars and enum-returning calls as sources. The violating
## checked case traps directly; unchecked removes the entire predicate path. x86-only (ud2 is x86 ABI).
run_x86 require_enum_ok 42
run_x86 require_enum_trap 132
run_x86 require_enum_unchecked 42
build_reject_has reject_require_enum_union "ordinary tagged enum layout"
run_x86 require_float_ok 42
run_x86 require_float_trap 132
run_x86 require_ufcs_ok 42
run_x86 require_ufcs_trap 132
## An INLINE `@require(fn(v){…}) T` predicate is lifted to a synthetic function and checked at the
## explicit constructor site, just like the named form. A satisfying value runs; a violating value traps.
run_x86 require_inline_ok 42
run_x86 require_inline_trap 132
## A multi-token pointer underlying (`@require(pred) ptr(T)`) keeps the full type span for both the
## predicate ABI and the explicit constructor. Non-null passes through and a zero pointer traps.
run_x86 require_ptr_ok 42
run_x86 require_ptr_trap 132
## A raw union nested in a struct reserves its max member width with no discriminant. The following
## field must remain at the next word, while the union constructor writes its payload at offset zero.
run_x86 union_struct_field 12
## Types §9.4 first slice: typed uninitialized locals are accepted after a real write, aggregate slots use
## the declared width, and a read before the first write is rejected by checked sema.
run_x86 uninit_scalar 42
run_x86 uninit_immutable 42
run_x86 uninit_aggregate 9
run_x86 uninit_if_join 40
run_x86 uninit_if_diverge 1
check_reject reject_uninit_read
check_reject reject_uninit_if_partial
run_x86 uninit_field 42
run_x86 uninit_field_partial_ok 42
run_x86 uninit_nested_field 42
run_x86 uninit_nested_field_if_join 40
run_x86 uninit_nested_array_field 42
run_x86 uninit_nested_array_field_if_join 40
run_x86 array_field_nested_da 42
run_x86 array_field_nested_da_if_join 40
run_x86 da_array_field_nested_diverge 42
run_x86 uninit_array_struct_field 42
run_x86 uninit_array_struct_field_two 42
run_x86 uninit_array_struct_field_then_whole 42
run_x86 uninit_array_struct_field_if_join 40
run_x86 uninit_array_struct_field_if_diverge 42
run_x86 uninit_array_elem 42
run_x86 uninit_array_elem_if_join 40
check_reject reject_uninit_field
check_reject reject_uninit_field_whole
check_reject reject_uninit_nested_field_sibling
check_reject reject_uninit_nested_field_whole
check_reject reject_uninit_nested_array_field_sibling
check_reject reject_uninit_nested_array_field_whole
check_reject reject_uninit_nested_array_field_dynamic
check_reject reject_array_field_nested_da_sibling
check_reject reject_array_field_nested_da_other_index
## if/else-join read of a leaf written on ONE branch now correctly REJECTS again (743cf0d): the DA join-copy
## was silently dropping all field-level entries (root: a call().field codegen miscompile — see follow-up),
## so anything touched on either arm looked initialized. Fixed in sema; the join is now sound (both depth-1
## and deep). See da_reject_field_join / da_reject_deep_field_join / da_field_join_ok below.
check_reject da_reject_array_elem_nested_join
check_reject da_reject_array_elem_nested_sibling
## DA branch-merge is now sound: a leaf written on only one arm → reject (depth-1 and deep); all arms → accept.
check_reject da_reject_field_join
check_reject da_reject_deep_field_join
run da_field_join_ok 40
check_accept da_field_join_ok
## NOW SUPPORTED: the straight-line write `xs[0].inner.x = 42; return xs[0].inner.x` parses (ee76b5c) → 42.
run da_reject_array_elem_nested_unsupported 42
check_accept da_reject_array_elem_nested_unsupported
check_reject reject_uninit_array_struct_field_sibling
check_reject reject_uninit_array_struct_field_whole
check_reject reject_uninit_array_struct_field_partial_whole
check_reject reject_uninit_array_struct_field_dynamic
check_reject reject_uninit_array_struct_field_other_index
check_reject reject_uninit_array_struct_elem_whole
check_reject reject_uninit_array_struct_whole
check_reject reject_uninit_array_struct_elem_sibling
check_reject reject_uninit_array_struct_dynamic
check_reject reject_uninit_array_elem_sibling
check_reject reject_uninit_array_whole
check_reject reject_uninit_array_dynamic
run unchecked_narrow_shift_wrap 42
## IR slice 1c (#777): `and`/`or` short-circuit on the twins once the function is selected from the
## shared IR. Each twin is asserted by value; on the legacy emitters the right operand ran and trapped.
run ir_twins_short_circuit 42
run_a64 ir_twins_short_circuit 42
run_rv64 ir_twins_short_circuit 42
run_wat ir_twins_short_circuit 42
## IR slice 3a (`docs/ir-slice-3.md`): struct locals are frame objects on the register twins. Each twin
## is asserted by value; the legacy twin emitters trapped on `ir_struct_local` and `ir_size_align` and
## divided the signed field of `ir_struct_field_signed` unsigned (#765). Since slice 3w wasm builds them
## too (frame objects on the shadow stack), so each is asserted on wasm as well; legacy wasm answered
## 134, 2 (#765's wrong value), 0. `ir_struct_assign_self` is #909: x86_64 and the legacy emitters
## built the literal in place (22); the IR-selected twins answer the literal's value (21), and since
## #909's fix so does x86_64 (a literal that may read its own destination is built in a temp block
## and copied).
run ir_struct_local 42
run_a64 ir_struct_local 42
run_rv64 ir_struct_local 42
run_wat ir_struct_local 42
run_x86 ir_struct_field_signed 42
run_a64 ir_struct_field_signed 42
run_rv64 ir_struct_field_signed 42
run_wat ir_struct_field_signed 42
run ir_size_align 42
run_a64 ir_size_align 42
run_rv64 ir_size_align 42
run_wat ir_size_align 42
run ir_struct_assign_self 21
run_a64 ir_struct_assign_self 21
run_rv64 ir_struct_assign_self 21
run_wat ir_struct_assign_self 21
## #1026: an `in out` / `out` struct parameter built from the shared IR, and calls passing the caller's
## place (Functions §2.1, §2.3, §4.1); the twins trapped on the parent (133/133/134).
run ir_inout_agg_param 42
run_a64 ir_inout_agg_param 42
run_rv64 ir_inout_agg_param 42
run_wat ir_inout_agg_param 42
## #1626: fixed-array parameters and `s.arr` as array copy sources, built from the shared IR (Functions
## §2.1, §4.1; Types §6.4); the parent answered 1 on x86_64, aarch64 and riscv64 and trapped (134) on wasm.
## x86_64's default builds it from the IR too; `x86-legacy` still answers 1 (no legacy-x86 fix, #980),
## a row of scripts/ir_diff.baseline.
run ir_array_param 42
run_a64 ir_array_param 42
run_rv64 ir_array_param 42
run_wat ir_array_param 42
## IR slice 4a (`docs/ir-slice-4.md`): `match` over integers (literal, range and `_` arms, #821) and over
## enum locals, built from the shared IR on every twin.
run ir_match_scalar 42
run_a64 ir_match_scalar 42
run_rv64 ir_match_scalar 42
run_wat ir_match_scalar 42
run ir_enum_local 42
run_a64 ir_enum_local 42
run_rv64 ir_enum_local 42
run_wat ir_enum_local 42
## IR slice 4b: enums cross calls between IR-built and legacy functions in both directions.
run ir_enum_cross 42
run_a64 ir_enum_cross 42
run_rv64 ir_enum_cross 42
run_wat ir_enum_cross 42
## #1033 step 2: a generic enum instance with a struct or enum payload, built by the shared IR. Locals
## on all four; results, parameters, `?` and crossings to legacy code on x86_64, where such a
## signature is not pinned legacy (`ir::sig_pins_legacy`).
run ir_enum_inst_local 42
run_a64 ir_enum_inst_local 42
run_rv64 ir_enum_inst_local 42
run_wat ir_enum_inst_local 42
run_x86 ir_enum_inst 42
run_x86 ir_enum_inst_cross 42
check_ir_took ir_enum_inst sum pass code depth ident
check_ir_took ir_enum_inst_cross sum code wrap unwrap flag fcode
## #1813: a struct result of eight words or more crosses between IR-built and legacy functions on x86_64
## through legacy's hidden result pointer (`sx_sret`), in each direction; the values ride each
## fixture's `## expect:` on all four backends, whose other selectors decline the wider-than-eight case.
check_ir_took ir_sret_mixed mk mk5 bump fwd rd
check_ir_took ir41_ret_eight_words mk rd
## #1798: a program's generic struct instance in plain functions — parameter, literal, field read and
## write, whole copy — laid out through the instance's type arguments (Types §5/§6); `lg_sum` and `main`
## stay legacy, so the instance crosses by value in both directions.
check_ir_took ir_generic_struct_inst sum neg bump call_lg
check_ir_took issue1798_generic_field_deref generic_field
## #2125 slice 1: a callee with seven, eight or nine parameters is selected from the shared IR, reading
## the seventh and later from the caller's stack; its legacy caller pushes them (the value rides the
## fixture's `## expect:` on every backend).
check_ir_took ir_stack_params p7 p8 p9 main
## #2125 slice 2: a call with seven, eight or nine arguments is selected from the shared IR, pushing the
## seventh and later (a pad word first when their count is odd) to an IR-built or a legacy callee.
check_ir_took ir_stack_args q7 q8 pair7 c1 c2 main
## #2125 slice 3: under the hidden result pointer five arguments ride registers and the sixth and later
## are pushed, on both sides of a call between IR-built and legacy functions.
check_ir_took ir_sret_stack_args s6 s7 s8 c1 main
## #1813: an enum counts its layout size in a `when size(T)` guard and in a tuple's size (Types §6.1/§6.2);
## both read an enum as 0 bytes before.
run when_size_enum 42
run size_tuple_enum 42
## #1994: one-type-parameter generic instances with a built-in scalar type argument and a scalar
## signature are built by the shared IR and selected under their legacy instance labels
## (docs/ir.md §7.2 slice 6).
check_ir_took ir_inst_scalar same__u8 same__i16 add__u32 add__i64 add__u16 pick__u8__i32
## #2005, #1994 slice 2: instances with two and three type parameters, each typed at its own argument.
check_ir_took issue2005_two_tparam_inst neg__u8__i32 wid__u8__i32 neg__u8__i8 neg__i8__u8 third__u8__u32__i16
## #1994 slice 3, #1585: instances at a struct or enum type argument, their aggregate parameters and
## `-> T` results in the plain aggregate convention, called from IR-built callers (`via` stays legacy).
check_ir_took ir_inst_agg pick__u64__ir_inst_agg__S2 pick__u64__ir_inst_agg__E id__ir_inst_agg__S3 fst__ir_inst_agg__S2 bound code tagged three second legacy main
## #1994 slice 4: instances whose signature applies a generic enum to scalar type arguments
## (`Option(T)`, `Result(T, E)`), called from IR-built `main`; `mkv` and `via` stay legacy.
check_ir_took ir_inst_enum_app first_or__u8 first_or__i32 first_or__i64 pass__u64 is_ok__u16__u8 ok_or__u16__u8 mk__i64 main
## #1994 slice 5: instances of generic overload-set members, under the label plus the per-signature
## suffix (#472), with struct and enum value parameters; their callers stay legacy (`ECallOverload`).
check_ir_took ir_inst_overload pick__u64__type_A pick__u64__type_B pick__u8__type_A pick__u8__type_B pick__u64__type_B_T pick__u8__type_B_T tag__u64__type_E tag__u64__type_A
## #1726: a narrow signed payload component crosses to a legacy caller as its canonical word.
run_x86 ir_enum_narrow_payload 42
check_ir_took ir_enum_narrow_payload mk mk8 mk16 bad pass sz
## #1992: an enum result of three to seven words crosses between IR-built and legacy functions in
## legacy's register convention, on both sides of a call.
check_ir_took ir_enum_wide_result mk_k mk_p mk_t mk_6 fwd_p ci main
## #1865: `bytes(x)[i]` and a runtime-indexed module-global word array (`check_ir_index`).
check_ir_index
## #1992: an array global laid out one word per element is addressed from the shared IR on x86_64, its
## cells written and read by IR-built and legacy functions alike.
check_ir_took ir_global_word_array put get bump tab main
## #1992: a scalar field read through a pointer past children the word-prefix rule proves (a niche-folded
## `Option(ptr)` and an array of them, an enum of scalar components, a word-image struct, a brand over a
## word) is IR-built on x86_64, and so is a store to such a field (`set`).
check_ir_took ir_field_ptr_agg_prefix rd re rw rt rv set
## #1992: a struct with brand and alias fields over kernel scalars is laid out by the shared IR on x86_64.
check_ir_took ir_brand_fields mk sum bump main
## #1814 / #2000: a BYTE-tier struct whose fields share words crosses a call as its §6.1 image on x86_64:
## returned as the image's words, passed as the address of a caller-owned image.
check_ir_took ir_byte_struct_cross mk id pass fwd mp main
check_ir_store_global
check_ir_took ir_index_bytes at lit raw mid
check_ir_took ir_index_bytes_bound at
## #2055 (MEM-17): `p + n` / `p - n` count bytes for any pointee, built as `gep p, n, 1`; the value rides
## the fixture's `## expect:` on all four backends, this row asserts x86 took each function from the IR.
check_ir_took mem17_gep_any_pointee second half back via_call
## #1962: a scalar `out` / `in out` parameter is built as a reference to the caller's place (Functions
## §2.1, §4.1). The value rides the fixture's `## expect:` on all four backends; this row asserts the
## callees are the IR's on x86_64 (the parent emitted every one of them legacy, `peek` alone selected).
check_ir_took ir_inout_scalar_param inc acc both setg neg flip rw fill
## #1996: the caller side — the shared IR passes a scalar place (a local, a parameter passed on, a module
## scalar, a word element, a WORD-tier field) to an `out` / `in out` parameter by its address (Functions
## §2.3, §4.1). The values ride the fixtures' `## expect:`; these rows assert the callers are the IR's on
## x86_64 (the parent refused each one, `ECallArgMode`, and emitted it legacy; #1696's died with 139).
check_ir_took ir_place_arg_scalar main twice
check_ir_took issue1696_field_place_arg main
## #1639: a module-global `mut` struct is a place in the shared IR, `addr @G` plus the field offset: bound
## whole to an `in out` aggregate parameter, a field of it to an `in out` scalar one, a field written and
## read in place. The value rides the fixture's `## expect:`; this row asserts `main` and `shadow` are the
## IR's on x86_64 (the parent refused `main`, `ECallArgMode`, and its legacy path answered 1).
check_ir_took issue1639_global_struct_place main shadow
## #1837: an immutable struct global read whole is its literal, built by the shared IR into a fresh
## object where it is read (x86_64 lays down no storage for it; the parent's legacy `main` passed the
## address 0 and died with 139). This row asserts `main` is the IR's on x86_64.
check_ir_took issue1837_immutable_struct_global_arg main
## #1960: a `mut` global of a niche-folded type, `Option(ptr(T))`, read whole by the shared IR in every
## aggregate position; x86_64 selects each reader. aarch64, riscv64 and wasm keep them legacy and miss
## (`scripts/known-deviations.tsv`: #1191 on the twins, #1961 on wasm).
run_x86 ir_global_folded_read 42
check_ir_took ir_global_folded_read cur by_match by_init by_arg typed_none shadow
## #1998: `deref(p)` read whole of a BYTE-tier struct pointee (Types §6.1) — a copy of its §6.1 image; x86_64
## selects each reader. The twins keep them legacy and trap at `ptr(mut s)` (#1188, its existing rows).
run_x86 ir37_ptr_byte_tier 42
check_ir_took ir37_ptr_byte_tier whole wk
## A value `if` with a divergent (`panic`) branch, as a match arm's body, closes its region in the shared
## IR. The value rides the fixture's `## expect:`; this row asserts the functions are the IR's on x86_64
## (the parent failed the build: `IR verify V7` in `arm` and `tally`).
check_ir_took ir_if_divergent_branch seq arm tally main
## #1995: `ptr(xs)` of a whole array local of 1- or 8-byte elements, built by the shared IR. The values
## ride each fixture's `## expect:`; these rows assert x86_64 selects the address-takers from the IR
## (the parent refused each at `expr AddrOf`, and its legacy emitter answered #1812's 0).
check_ir_took ir_addr_array_local words alias bytes_at inferred
check_ir_took issue1812_ptr_byte_array_local main
run_x86 ir_byte_tier_param 42
check_ir_took ir_byte_tier_param get gk
## #2056 (OP-13): a store evaluates its place first — `deref(pl()) = rv()` runs `pl` before `rv`, and
## `xs[k].f = side()` traps on `k` before `side()` runs. `G[i] = v` is `check_ir_store_global`.
run op13_store_order 15
run op13_store_global_cells 42
check_ir_took op13_store_order main
run op13_store_index_check_first 132
check_ir_took op13_store_index_check_first main
## #1728: a float parameter keeps its function, and every call to it, legacy-emitted.
run_x86 ir_float_param 42
## IR slice 4c: `?` on an Option and a Result, success and failure paths.
run ir_try 42
run_a64 ir_try 42
run_rv64 ir_try 42
run_wat ir_try 42
## #2183: `x := e?` whose success payload is a struct or an enum, built from the shared IR.
## The twins and wasm emit these functions with their legacy emitters, where `?` is a fail-loud stub
## (#1202): scripts/known-deviations.tsv.
run ir_try_agg_payload 42
check_ir_took ir_try_agg_payload sum_pt total relay area
ir_try_agg_payload_mismatch_test
## IR slice 3n: struct and enum fields of a struct local (sub-objects).
run ir_nested_field 42
run_a64 ir_nested_field 42
run_rv64 ir_nested_field 42
run_wat ir_nested_field 42
## #958: a struct literal's enum field from another struct's enum field (`Q(c = q.c)`).
run struct_enum_field_from_field 42
run_a64 struct_enum_field_from_field 42
run_rv64 struct_enum_field_from_field 42
run_wat struct_enum_field_from_field 42
## #951: a nested struct literal as the first initializer of a self-reading reassignment.
run struct_assign_self_nested_struct 42
run_a64 struct_assign_self_nested_struct 42
run_rv64 struct_assign_self_nested_struct 42
run_wat struct_assign_self_nested_struct 42
## IR slice 5a: brands and required types (the @require gate) from the shared IR.
run ir_brand 42
run_a64 ir_brand 42
run_rv64 ir_brand 42
run_wat ir_brand 42
## #909, the zeroing writers (@packed, standard byte layout): the FIRST initializer reads the destination.
run struct_assign_self_zeroing 42
run_a64 struct_assign_self_zeroing 42
run_rv64 struct_assign_self_zeroing 42
run_wat struct_assign_self_zeroing 42
## #909, a nested literal as the first initializer, and the array form (`xs = [xs[1] + 3, …]`).
run struct_assign_self_nested 42
run_a64 struct_assign_self_nested 42
run_rv64 struct_assign_self_nested 42
run_wat struct_assign_self_nested 42
run array_assign_self 40
run_a64 array_assign_self 40
run_rv64 array_assign_self 40
run_wat array_assign_self 40
## IR slice 3b (`docs/ir-slice-3.md` §6): pointers as places. `ir_ptr_place` is IR-built end to end on
## the register twins (the legacy twins trapped on its field places). `ir_ptr_agree` writes in the IR
## and reads in a legacy function and the reverse; riscv64's legacy emitter has no field place through
## a pointer (a located trap), so it is asserted on aarch64. `ir_global_mut` stores whole module cells.
run ir_ptr_place 42
run_a64 ir_ptr_place 42
run_rv64 ir_ptr_place 42
run_wat ir_ptr_place 42
run ir_ptr_agree 42
run_a64 ir_ptr_agree 42
run ir_global_mut 42
run_a64 ir_global_mut 42
run_rv64 ir_global_mut 42
run_wat ir_global_mut 42
## IR slice 3c (`docs/ir-slice-3.md` §7): fixed arrays — a local `[T; N]` is a frame object, an array
## field a run in its struct's object, an index `bound`-checked in a checked scope. `ir_array_local`
## failed first on the legacy twins (93: an `i8` element divided unsigned); `ir_array_field` guards that
## the IR's field place equals the legacy one; `ir_array_bound` traps on every backend (x86_64 `ud2`
## 132, the twins' `brk`/`ebreak` 133, wasm 134). Each fixture agrees on all four backends.
run ir_array_local 42
run_a64 ir_array_local 42
run_rv64 ir_array_local 42
run ir_array_field 42
run_a64 ir_array_field 42
run_rv64 ir_array_field 42
## IR slice 3d: an aggregate argument crosses a call as the ADDRESS of a caller-owned copy, the convention
## every legacy emitter already uses, so IR-built and legacy-emitted functions call each other in both
## directions (Q4, proved here). On the parent the register twins trapped (133) on this program; wasm
## keeps its legacy emission for it (no shadow stack yet) and answers 42 there too.
run ir_agg_arg 42
run_a64 ir_agg_arg 42
run_rv64 ir_agg_arg 42
run_wat ir_agg_arg 42
## IR slice 3d step 2: a one- or two-word struct RESULT is returned in the result registers (x86_64
## %rax/%rdx, aarch64 x0/x1, riscv64 a0/a1), the legacy convention, so IR-built and legacy functions
## return structs to each other in both directions (Q4, proved here). `mk(…).f` straight off a call is
## pinned by the `ig_aggret` IR golden: the legacy wasm emitter cannot lower that shape yet.
run ir_agg_ret 42
run_a64 ir_agg_ret 42
run_rv64 ir_agg_ret 42
run_wat ir_agg_ret 42
run_x86_trap ir_array_bound 132
run_a64 ir_array_bound 133
run_rv64 ir_array_bound 133
run_wat ir_array_bound 134
## IR #1705: fixed arrays of struct and enum elements (one frame object, element `i` at `i * stride`,
## Types §6.4) and aggregate locals declared without an initializer (Declarations §4, §5), built from the
## shared IR on every backend; the index of a struct-element array is checked like a scalar array's.
run ir_agg_arr_local 42
run_a64 ir_agg_arr_local 42
run_rv64 ir_agg_arr_local 42
run_wat ir_agg_arr_local 42
run ir_agg_arr_enum 42
run_a64 ir_agg_arr_enum 42
run_rv64 ir_agg_arr_enum 42
run_wat ir_agg_arr_enum 42
run ir_uninit_agg 42
run_a64 ir_uninit_agg 42
run_rv64 ir_uninit_agg 42
run_wat ir_uninit_agg 42
run_x86_trap ir_agg_arr_bound 132
run_a64 ir_agg_arr_bound 133
run_rv64 ir_agg_arr_bound 133
run_wat ir_agg_arr_bound 134
## IR-35 (#980): the pointer<->integer `bitcast`; `check_ir_bitcast_ptr` (HELPERS region) says what it pins.
check_ir_bitcast_ptr
run ir_bitcast_ptr_usize 42
run_a64 ir_bitcast_ptr_usize 42
run_rv64 ir_bitcast_ptr_usize 42
run_wat ir_bitcast_ptr_usize 42
run ir_bitcast_ptr_user 42
run_a64 ir_bitcast_ptr_user 42
run_rv64 ir_bitcast_ptr_user 42
run_wat ir_bitcast_ptr_user 42
run issue1781_erased_bitcast_emit 42
run_a64 issue1781_erased_bitcast_emit 42
run_rv64 issue1781_erased_bitcast_emit 42
run_wat issue1781_erased_bitcast_emit 42
## ...and an access through a fabricated address at or above 2^32 traps on wasm, as it faults natively,
## rather than reading the location its low 32 bits name (Memory §1.4, I11).
run_x86_trap ir_bitcast_ptr_high 139
run_a64 ir_bitcast_ptr_high 139
run_rv64 ir_bitcast_ptr_high 139
run_wat ir_bitcast_ptr_high 134
run_x86_trap ir_bitcast_ptr_wrap 139
run_a64 ir_bitcast_ptr_wrap 139
run_rv64 ir_bitcast_ptr_wrap 139
run_wat ir_bitcast_ptr_wrap 134
## Explicit overflow-policy operations (Concurrency §6.3 / CG-8): wrapping_*/saturating_*/checked_* (->
## Option)/overflowing_* (-> (T,bool)) on the integer interpretations, exercised at the u8/u64/i32
## boundaries. A NEUTRAL library addition (lib/base/num.al) resting on the x86_64-gated scalar
## operators, so run_x86 (sweep-excluded); returns 42 iff all 24 contract assertions hold.
run_x86 overflow_policy 42
## issue #514 — the SAME family reached by its BARE specified spelling. §6.3 makes all four prefixes
## "available everywhere (no grant)", but the ambient prelude trigger in `src/cli.al` listed only three:
## the comment beside it named `checked_` and the disjunction omitted it, so a program whose only prelude
## need was `checked_*` got NO base prelude and the parent answered `check: unbound name`, rc 1. It looked
## healthy only when the source ALSO spelled the family's result type and so tripped the neighbouring
## trigger — the #393 class, where a program's meaning follows an incidental spelling elsewhere in the
## file. `_bare` is the red row (it never names that type, and must not be "clarified" into naming it);
## `_type_named` locks the spelling that used to be the only working one; `_overflow_family_bare` locks
## the three prefixes that already worked and reads BOTH components of an `overflowing_*` pair on both
## paths. run_x86 for the same reason `overflow_policy` is — the library rests on the x86_64-gated scalar
## operators, so aarch64/riscv64 trap 133 and wasm 134: loud on every non-x86 surface, never a wrong value.
run_x86 issue514_checked_bare 42
run_x86 issue514_checked_type_named 42
run_x86 issue514_overflow_family_bare 42
## issue #532 — the mul half of that same family kept the LEFT OPERAND as its high word wherever no
## `comptime if target.arch == Arch.{x86_64,aarch64,riscv64}` arm applies. `Arch` names no wasm variant
## (Manifest §3.2 / Assembly §10; WASM is additive, FND-6), so on the wat emitter every arm folded false,
## `hi` stayed `a`, and `checked_mul(7, 6)` answered `None` — a clean compile with the wrong answer, the
## silent half of #488. `lib/base/num.al` now carries a portable division-based fall-through under the
## complementary predicate, so the six bodies are correct on a target with no high-half intrinsic.
## The fixture reaches the library through `base::num::…` inside `when target.arch != Arch.x86_64`
## declarations (see its header for why that spelling, and only that spelling, is reachable on wasm):
## x86_64 drops them and returns 42, aarch64/riscv64 keep them and trap LOUD on the still-undefined
## callee (133, recorded by the corpus), wasm both keeps and resolves them. Parent wasm answered 2.
run issue532_wasm_mul_family 42
run_wat issue532_wasm_mul_family 42
## issue #567 — a QUALIFIED call to an overloaded `base::num` declaration bound to the LAST-DECLARED
## overload instead of the one its arguments select. `driver::d_qual_target` matched a callee by
## (module, tail NAME) alone and kept the last hit, and `base::num` declares each family eight times in
## the order u8 u16 u32 u64 i8 i16 i32 i64 — so every `u64` call ran the **i64** body. Clean compile,
## clean run, SIGNED answer for an UNSIGNED call. The resolution belongs to all three module-unaware
## backends in common, so the parent answered wrongly on aarch64 and riscv64 too, not only on wasm.
## `_signedness` uses each NAME at one overload and now answers 42 on ALL FOUR backends (parent: 42, 2,
## 2, 2). `_wasm_overload_pair` calls BOTH members of one name, which additionally needs the
## per-signature label `wat.al` now gives a driver-disambiguated set: wasm 42 where the parent answered
## 20, while aarch64/riscv64 — which still label a definition with no signature — now trap LOUD at 133
## where the parent answered that same wrong 20 (#475's remaining half), so they carry no row here and
## the corpus records them. `_x86_bare_control` is the CONTROL: x86_64 reaches the same numbers through
## the BARE spelling and its own per-signature mangling, unchanged by this fix; it is a separate file
## because a bare spelling anywhere in a file un-resolves the qualified ones (#569), and `run_x86` for
## the same reason `overflow_policy` is.
run issue567_overload_signedness 42
run_a64 issue567_overload_signedness 42
run_rv64 issue567_overload_signedness 42
run_wat issue567_overload_signedness 42
run issue567_wasm_overload_pair 42
run_wat issue567_wasm_overload_pair 42
run_x86 issue567_x86_bare_control 42
## Checked narrow-width overflow TRAPS for an INDEX read (I11/CG-6): `xs[i]+xs[j]` on a `[u8;N]` array
## overflows u8 → 132. The element type is recovered from the array's declared `[u8;N]` so the index
## read classifies as narrow-width (was silently native-width → no trap). Companions: the non-overflowing
## narrow index add returns 42, and a native-width `[u64;N]` index add is unaffected (42). Registered
## cross-backend since #683: the three emit twins read the element width too (they answered 300 → 44).
run checked_index_overflow 132
## #1248: a literal-only `+ - *` reaching a fn's result through a statement tail (a trailing `match`
## arm, `if` branch, `unchecked` block) takes the declared result type (Types §2.3), so its guard is
## the result type's: `5 - 7` in an `-> i64` arm is -2, and in a `-> u64` arm it still traps.
run accept_tail_match_literal_arm_i64 42
run_a64 accept_tail_match_literal_arm_i64 42
run_rv64 accept_tail_match_literal_arm_i64 42
run_wat accept_tail_match_literal_arm_i64 42
run trap_tail_match_literal_arm_u64 132
run_a64 trap_tail_match_literal_arm_u64 133
run_rv64 trap_tail_match_literal_arm_u64 133
run_wat trap_tail_match_literal_arm_u64 134
run checked_index_narrow_ok 42
run checked_index_native_ok 42
## CG-6 through an index-read BINDING: `x := xs[i]` on `[u8;N]` types `x` as `u8`, so a later
## `x + <literal>` (both operands non-index) is width-checked — 200+100 traps (132), 40+2 fits (42).
run checked_index_bind_ovf 132
run checked_index_bind_ok 42
## Signedness: an UNSIGNED ordering comparison (`u64`/`usize`) across 2^63 uses the UNSIGNED setcc
## (`setb`/…) instead of the always-signed `setl`/… fallback default — `0 < u64::MAX` is TRUE. A
## genuinely SIGNED `i64 -1 < 0` still uses the signed path. This x86 case ALSO asserts the signed
## path (the a64/rv64 fix is exercised by the plain-`run` unsigned_cmp_backends below) → run_x86.
run_x86 checked_unsigned_cmp 42
## Direct pointer-field signedness: `deref(p).u`/`.s` has declared integer type even though
## `expr_type_span` leaves the aggregate base unresolved; the lower bridge is exact to `deref(Var).field`.
run_x86 signedness_ptr_field 64
## Fixed-array by-reference parameter signedness: `a : [u64; N]` is an `is_ref` array slot, but its
## indexed element still has the declared builtin type. Keep the high-bit ordering unsigned instead of
## falling back to signed; unsupported Slice/variadic and non-variable bases remain unresolved.
run_x86 signedness_byref_array 42
## Indexed declared builtin-integer array FIELD signedness: `r.u[i]` recovers `[u64; N]`
## through the owning plain struct, so the high-bit boundary uses `setb` rather than `setl`.
## Global/variadic/aggregate and non-builtin field elements remain outside this bounded lane.
run_x86 signedness_struct_field_array 42
## IR slice 3c (`docs/ir-slice-3.md` §7): the register twins build `r.u[i]` from the shared IR, the
## element's signedness from sema's record — the legacy twin emitters compared it signed (1). wasm too
## since slice 3w (legacy wasm answered 1).
run_a64 signedness_struct_field_array 42
run_rv64 signedness_struct_field_array 42
run_wat signedness_struct_field_array 42
## Indexed module-global fixed-array signedness: recover the declared builtin element type from the
## global `: [T; N]` annotation (there is no local SlotEntry). High-bit u64 ordering must be unsigned;
## i64 division must remain signed. Inferred/aggregate/non-builtin/global-field forms stay conservative.
## IR slice 3c: the twins now read `U[i]`/`C[i]`/`S[i]` as a typed load of a global word cell and
## `S[0] / 2` as `sdiv`/`div` (measured: x86_64, aarch64 and riscv64 all answer 42; wasm still
## answers 1 — its global lives in linear memory, `sw_addr` answers a `global.get`, so #707 stays
## open there and this fixture is deliberately NOT registered for `run_wat`). Registered on the two
## register twins so a signedness regression there is a FAIL and not a silent non-42: until now this
## was `run_x86` only, which is why the twins were wrong on it in silence.
run_x86 signedness_global_array 42
run_a64 signedness_global_array 42
run_rv64 signedness_global_array 42
## Same unsigned-across-2^63 fix on the a64 (`cset lo/hi/ls/hs`), rv64 (`sltu`) and wasm
## (`i64.lt_u`/…) backends: plain `run` so ALL sweeps exercise the boundary (a signed regression →
## non-42 = SILENT miscompile there). x86 also asserts 42; every operand is provably `u64` → UNSIGNED.
run unsigned_cmp_backends 42
## #546 / Types §4.2 — an identity-ERASED `bitcast` target decides a RELATIONAL operand's signedness.
## `unchecked bitcast(i64, <usize>) < 0` was constant-FALSE on all four backends, so every "if this
## went negative, refuse" guard compiled to "never refuse". First failing case, 99 = all ten pass;
## cases 7..10 are the over-eagerness controls (a `u64` above 2^63 must still order unsigned). Plain
## `run` so the a64/rv64/wasm sweeps carry it too; the explicit per-backend rows below are the direct
## e2e assertions.
run bitcast_cmp_signedness 99
## #546 / Types §4.2 — `bitcast`'s target type decides a comparison's signedness: a call, a sum and a
## field operand, the `u64` mirror, and the guard that must refuse. NON-VACUOUS: constant-false on the
## parent of #627 (`dc4c819`); 42 on all four backends at `dc9e18e2`.
run issue546_bitcast_cmp_signedness 42
## §4: `deref(p) = <struct literal>` stores all fields (was a silent 1-garbage-word scalar store).
run_x86 deref_assign_struct_lit 42
## FIELD write THROUGH a pointer `deref(p).field = v` (p : ptr(mut Rec)): the store dual of the
## `deref(p).f` read. Was a Priority-1 SILENT MISCOMPILE — `stmt_starts` did not recognize the shape, so
## the store parsed as a trailing return expr and was dropped (module could emit empty); lower's
## `field_slot` returned -1 for a Deref base → a store to `-0(%rbp)`. Writes word 0 + word 1 through the
## pointer param, reads back 40 + 2 = 42. x86-only (a64/rv64/wasm trap on the FieldPathAssign fallback).
run_x86 deref_field_write 42
run deref_subword_field_write 42
run_a64 deref_subword_field_write 133
run_rv64 deref_subword_field_write 133
run_wat deref_subword_field_write 134
run_x86 deref_subword_field_write_raw 42
run_ffi deref_subword_field_write 42
## MULTI-WORD struct FIELD write THROUGH a pointer from a struct-RETURNING CALL (`deref(p).i = mk()`) and
## an if-EXPRESSION with a CALL branch: the RHS aggregate materializes in the agg-temp, then all the
## field's words copy ASCENDING into (wfi+j)*8(ptr); both words land + the neighbour field is untouched.
## x86-only (the FieldPathAssign multi-word delivery is emitted on the x86 path). Exits 42.
run_x86 deref_field_agg_from_call 42
## MULTI-WORD struct FIELD write THROUGH a pointer from a LOCAL struct VAR (`deref(p).i = nv`): delivered
## INLINE in the FieldPathAssign arm (unrolled straight-line word stores — the compile-time copy loop
## lives in a pre-existing emit fn the seed lowers correctly, not the extracted helper the seed collapses
## to a single word). Both field words land + the neighbour field is untouched. x86-only. Exits 42.
run_x86 deref_field_struct_var 42
## MULTI-WORD struct FIELD write THROUGH a pointer from a BY-REF struct PARAM (`deref(o).i = v`, v : Inner
## passed by-ref = a pointer to the caller's Inner): the param pointer is loaded and word k read THROUGH it
## at k*8(vptr), then all words delivered (inline unroll). Both field words land + neighbour intact. Exits 42.
run_x86 deref_field_byref_param 42
## FIELD write THROUGH a POINTER FIELD `deref(node.next).field = v`: the write dual of the inline
## linked-list walk. Resolves the pointee through the field's pointer value. Same silent-no-op gap. 42.
run_x86 deref_ptrfield_write 42
## §4: `deref(p) = E.V(scalar payloads)` stores disc + payloads (was a silent 1-garbage-word store).
run_x86 deref_assign_enum_lit 42
## #1237 — `deref(p) = f()` where `f` returns a multi-word aggregate in the return registers. The
## source is neither an aggregate LITERAL nor an aggregate VAR, so it fell to the scalar store and kept
## only word 0: the struct program answered 40 for 42 (`q.b` never written) and the enum program 9 for
## 42 (the discriminant only, so the previous `E.B(9)` payload was read back as variant `A`). Now all
## words are staged and copied whole to the pointee. x86-only (the mmap syscall number is x86-specific).
run_x86 deref_assign_struct_call 42
run_x86 deref_assign_enum_call 42
# Checked div-by-zero traps on ALL backends (I11/CG-7): plain `run` so x86 asserts the exact
# SIGFPE exit (136) AND the a64/rv64/wasm sweeps assert a TRAP (exit >= 128), not a silent
# wrong low exit. `unchecked_div_zero` (aarch64-only, below) proves the guard is scoped away.
run checked_div_zero 132
## CG-13 — division by zero and `MIN / -1` are checked guards whose failure is the SAME direct inline
## trap as overflow (`ud2`, exit 132), emitted BEFORE the instruction. They used to reach the hardware
## `#DE` and exit 136, so one guard family had two observable failures.
run checked_udiv_zero 132
run checked_rem_zero 132
run checked_div_min_neg1 132
## #606 — `MIN / -1` is a member of the checked-overflow set at EVERY signed width, not only i64.
## Each backend's guard compared the dividend against the 64-bit INT64_MIN, which a narrow dividend
## can never equal, so `(-128 : i8) / (-1 : i8)` answered 128 — a value OUTSIDE `i8` living in an
## `i8` binding. Measured 60 on x86_64, aarch64, riscv64 and wasm alike before the fix; the trap is
## now 132 / 133 / 133 / 134. Plain `run` enters each row in the cross-target sweeps AND pins the
## exact x86 status; the explicit per-backend rows pin the other three, because a sweep accepts ANY
## trap (>= 128) for any program and so cannot tell a guard that fired from one that fired for
## another reason. `run_cli_trap` keeps `alatyr run` reporting the same status as build+execute.
run issue606_divmin_narrow_i8 132
run_cli_trap issue606_divmin_narrow_i8 132
run_a64 issue606_divmin_narrow_i8 133
run_rv64 issue606_divmin_narrow_i8 133
run_wat issue606_divmin_narrow_i8 134
run issue606_divmin_narrow_i16 132
run_a64 issue606_divmin_narrow_i16 133
run_rv64 issue606_divmin_narrow_i16 133
run_wat issue606_divmin_narrow_i16 134
## i32 is the widest bound a narrow guard materializes and the aarch64 encoding edge: 128 and 32768
## fit the small compare-negative immediates and 2147483648 does not, so a guard written only
## against the small forms passes the two rows above and still lets this one answer a value.
run issue606_divmin_narrow_i32 132
run_a64 issue606_divmin_narrow_i32 133
run_rv64 issue606_divmin_narrow_i32 133
run_wat issue606_divmin_narrow_i32 134
## NON-VACUITY. A guard that fires on every narrow signed divide, or on the minimum dividend alone,
## satisfies all three rows above; and the sweeps would not object, because they accept a trap as a
## permitted outcome for any program. Only a VALUE assertion on all four backends catches it, which
## is why this row is registered four times rather than left to the sweeps.
run issue606_narrow_div_inrange 63
run_a64 issue606_narrow_div_inrange 63
run_rv64 issue606_narrow_div_inrange 63
run_wat issue606_narrow_div_inrange 63
## #1398: Concurrency §6.1 gives a CHECKED `MIN % -1` the value 0 at every width — only `MIN / -1` is
## in the checked-overflow set. On the parent all four backends reused the `/` guard for `%` and trapped
## (132 / 133 / 133 / 134); the guard now belongs to `/` alone. Registered four times because the sweeps
## accept a trap as a permitted outcome, so only a VALUE row on each backend says the fix works.
run issue1398_rem_min_neg1 63
run_a64 issue1398_rem_min_neg1 63
run_rv64 issue1398_rem_min_neg1 63
run_wat issue1398_rem_min_neg1 63
## #1398 NON-VACUITY: the narrow widths answered 0 on the parent and must still answer 0, and the
## unsigned arm must keep its own answer. `checked_div_min_neg1` and the three `issue606_divmin_narrow_*`
## rows above hold the `/` side of the same coin.
run issue1398_rem_min_neg1_narrow 31
run_a64 issue1398_rem_min_neg1_narrow 31
run_rv64 issue1398_rem_min_neg1_narrow 31
run_wat issue1398_rem_min_neg1_narrow 31
# Checked integer OVERFLOW on `+` traps on ALL backends (I11/CG-8): plain `run` so x86 asserts the
# exact SIGILL exit (132, `ud2`) AND the a64/rv64/wasm sweeps assert a TRAP (>= 128, brk/ebreak/
# unreachable), not a silent wrapped exit. `unchecked_add_ovf` (aarch64-only, below) proves scoping.
run checked_add_ovf 132
# Checked `*` overflow / `-` underflow trap on ALL backends (I11/CG-8): x86 exact 132 (ud2) +
# a64/rv64/wasm sweeps assert a trap (>=128). Companions below prove `unchecked` scoping.
run checked_mul_ovf 132
run checked_sub_ovf 132
## #1049 / #633 — unary `-` keeps the checked guard its operand type selects (Concurrency §6.1, §6.5,
## §6.6): a signed negation of MIN traps at every width, an unsigned one and a written `unchecked -m`
## do not, and a compound operand is no longer silently unchecked.
run trap_neg_min_signed 132
run trap_neg_min_i8 132
run trap_neg_min_i16 132
run trap_neg_min_i32 132
run trap_neg_written_zero_sub 132
run trap_neg_compound_operand 132
run accept_neg_unsigned_and_unchecked 42
run accept_neg_narrow_no_trap 42
## #1154: a WRITTEN unsigned `0 - x` is a borrow-checked subtraction (§6.5), not the negation; the
## negation the parser builds keeps no guard, also where the driver clones its body.
run trap_written_zero_sub_unsigned 132
run accept_written_zero_sub_no_borrow 42
run accept_neg_unsigned_hof_clone 42
## #997, #1374 — float→int is NaN- and range-checked (Concurrency §7.7) on every backend, and a u64 at
## or above 2^63 converts exactly. `run` puts each on all four backends (the sweeps read `^run [a-z]`):
## a trap row expects 132 on x86_64 and the twin's own trap there. The in-range edges must not trap;
## wasm's unchecked conversion is the non-trapping `trunc_sat`, so its last check answers a value too.
run accept_f2i_range_edges 42
run trap_f2i_nan 132
run trap_f2i_u64_overflow 132
run trap_f2i_negative_unsigned 132
run trap_f2i_u8_overflow 132
run trap_f2i_i64_at_2p63 132
run trap_f2i_i8_below 132
run accept_f2i_wide_edges 42
run accept_f2i_unchecked_no_trap 42
run trap_f2i_u16_overflow 132
run trap_f2i_i16_below 132
run trap_f2i_i32_above 132
run trap_f2i_u32_negative 132
run trap_f2i_i32_infinity 132
## regalloc commit 4: a scalar-leaf TRAILING-VALUE checked `*` overflow goes through `emit_fn_ir`
## (register-allocated), not the text path — it must still emit the guard and TRAP (132). Locks in
## that the register allocator never drops a checked-overflow guard.
run ra_checked_trap 132
## regalloc CHECKED `/`/`%`: scalar-leaf division on the IR path. The positive case computes (a/b)+(a%b);
## the trap case divides by zero and MUST raise the hardware #DE → SIGFPE (exit 136 ≥ 128, an I11 trap).
run ra_checked_div 42
run_x86 ra_checked_div_trap 132
## regalloc bitwise `&`/`|`/`^` on the scalar-leaf IR path (opcodes and/or/xor): (a&b)|(a^b) == a|b
run ra_bitwise 42
run_x86 ra_const_fold 42
## Proposal #2 / scalar-IR fold-1: prove the immediate `&, |, ^` expression was folded before GAS,
## while the ALATYR_RA=0 escape hatch still computes the same answer through the old text path.
check_ra_const_fold
run_x86 ra_arith_const_fold 42
## Proposal #2 / scalar-IR fold-2: unchecked native scalar `+`, `-`, `*` immediate pairs fold to one
## `mov`, while `ra_selftest` separately locks the immediately-following checked overflow guard boundary.
check_ra_arith_const_fold
## Proposal #2 / scalar-IR fold-3: unchecked immediate logical shifts fold around the implicit `%rcx`
## count move; the ALATYR_RA=0 escape hatch still computes the same result through text lowering.
run_x86 ra_shift_const_fold 42
check_ra_shift_const_fold
## imm32 WIDENING: x86-64 encodes the immediate of `add`/`sub`/`imul`/`cmp`/`and`/`or`/`xor` in a 32-bit
## field that is SIGN-EXTENDED to 64 bits, so folding a wider literal into that operand made `as` REJECT the
## emitted text (`operand type mismatch for 'add'`, exit 13). The allocator now materializes such a literal
## into a register first. A check-only fixture would prove nothing here — the failure was the assembler — so
## this one ASSEMBLES, RUNS, and compares the register-allocated build against the `ALATYR_RA=0` text path,
## which never had the hole. Boundaries: `$2147483647` must STAY folded, and a `u64::MAX` mask must stay the
## folded `$-1` (it sign-extends from imm32), while `$2147483648` / `$4294967295` / `$4294967296` must not.
run_x86 ra_imm64_widen 42
check_ra_imm64_widen
## #1073 — the same boundaries through the shared-IR selector (`alatyr x86-ir`). Parent: every helper selected,
## `bfit` emitted as a `movq` of 2147483647 into %rax plus a register `addq`, `bneg` as `movq` of -1 plus a register
## `andq`, so neither folded form appeared; the build ran to 42.
check_ra_imm64_widen_ir
## The widening must not displace a checked guard: the materializing move goes BEFORE the flag-producing
## instruction, so the `jcc`/`ud2` pair stays adjacent to it. 5 - 2^32 underflows u64 -> the CG-13 trap (132).
run_x86_trap ra_imm64_checked_trap 132
run_cli_trap ra_imm64_checked_trap 132
## regalloc bit shifts `shl`/`shr`/`sar` on the scalar-leaf IR path (opcodes 19/20/21, count in %cl via
## %rcx): shl(17,1)=34 + shr(17,1)=8 = 42, and sar(84,1)=42. Cross-backend MATCH (shifts already work in
## the text path); verified identical under ALATYR_RA=0 (text) = default (regalloc) on x86.
run ra_shift 42
## regalloc commit 5 (SysV CALLS + caller-saved clobbers): a scalar fn that CALLS other scalar fns is now
## register-allocated (`emit_fn_ir`). These lock in the CLOBBER SAFETY — a value LIVE ACROSS a call must
## NOT sit in a caller-saved reg (the callee would corrupt it); the allocator parks it in a callee-saved
## reg (prologue save/restore) or a spill slot. A dropped clobber = a silent miscompile = a wrong exit
## code. x86-only (the register allocator is x86 GAS; verified identical under ALATYR_RA=0 = text path).
run_x86 ra_call_live_across 42      ## value live across one call: 40 + add(1,1) = 42
run_x86 ra_call_two_calls 42        ## value live across TWO sequential calls: 36 + 4 + 2 = 42
run_x86 ra_call_arg_collide 69      ## value that is BOTH a call arg (%rdi) and live across the call
## regalloc commit 6 (the BARRIER bracket): a register-allocated fn contains ONE unmodeled construct — a
## SCALAR field read of a by-ref struct param — emitted through the TEXT emitter, bracketed by a full
## register clobber. A scalar LIVE ACROSS the barrier is forced to a spill slot (DISJOINT from the struct
## param's frame slot) and reloaded after. A lost/aliased scalar = a silent miscompile = a wrong exit code.
## x86-only (the barrier is x86 GAS; verified byte-answer-identical under ALATYR_RA=0 = pure text path).
run_x86 ra_barrier_field 42         ## t=10+20 live across `p.b`(=12) barrier: 30 + 12 = 42
run_x86 ra_barrier_two_fields 42    ## two barriers (p.a, p.b), two live-across scalars spilled: 27 + 15 = 42
# regalloc commit 6d (inline SCALAR ARRAY LOCAL iterated by `for x in ys`): the array-literal init routes
# through a STATEMENT barrier (text emit, full clobber) and the array stays FRAME-RESIDENT (its N words at
# the frame top, RA spill slots below), while the loop's accumulator + index stay REGISTER-resident across
# the loop (no per-iteration frame reload); the element base is a `leaq` (LEA-SLOT) + indexed `movq` load.
# Plain `run`: x86 asserts 42 register-allocated AND the sweeps assert the non-x86 text path never silently
# miscompiles. 10+20+3+9 = 42; verified byte-answer-identical under ALATYR_RA=0 (pure text path) on x86.
run ra_array_local 42
# Unsigned division of a high-bit u64: plain `run` so x86 asserts 63 AND the a64/rv64/wasm sweeps
# assert they now MATCH (was signed div on all three non-x86 backends — a silent miscompile).
run unsigned_div 63
# Integer width conversions on all four backends (§8; plain run so the sweeps validate the non-x86
# backends now COMPUTE them rather than trap-as-unsupported). Checked in-range u8 keeps its value,
# `unchecked u8` masks, i8 sign-extends. Types §4.2: a CHECKED out-of-range narrowing traps (#872) —
# plain `run`, so the sweeps assert the twins trap too.
run conv_narrow 42
run conv_narrow_trap 132
# Types §4.4 + I11 (§4.2 numeric row): a CHECKED signedness change of a value the target cannot hold
# traps (#881); `unchecked` keeps the reinterpretation (conv_signed). Plain `run`: the twins trap too.
run conv_signed 42
run conv_signed_trap 132
run conv_signed_width_trap 132
run_x86 checked_array_oob 132
run_x86 checked_agg_array_oob 132
run_x86 checked_global_arr_read_oob 132
run_x86 checked_global_arr_write_oob 132
## The ARRAY FIELD of a MUTABLE MODULE-LEVEL struct (`gg.xs[i]`) -- the one `g.xs[i]` shape that had
## NO bounds check at all (issue #421): the `global_field_off` arm addressed `LABEL + (off + i)*8`
## and an out-of-range index read the NEXT FIELD of the same global and returned it as a normal exit.
## It is now checked against the field's static `[T; N]` length like the direct mutable-global array
## above. The `unchecked` companion proves CT-11 still drops the check on the same read. Both rows
## are x86_64-only: a64/rv64/wasm fail loud on this whole shape, in range as well as out.
run_x86 checked_global_struct_field_array_oob 132
run_x86 unchecked_global_struct_field_array_oob 42
## The STORE dual of the row above (issue #421): `gg.xs[i] = v` was the one arm in
## `emit_st_index_assign` with no `cmpq`/`ud2`, so an out-of-range write OVERWROTE the global's next
## field and the program read back the value it thought it had stored in the array.
run_x86 checked_global_struct_field_array_write_oob 132
run_x86 checked_struct_field_array_oob 132
run_x86 checked_byref_array_param_oob 132
run_x86 checked_slice_oob 132
run_x86 checked_str_oob 132
## The inner byte index of `arr[k][j]` over a [str; N] is checked against that ELEMENT's runtime
## len (issue #394); before the fix the shape had no bounds check at all and ran to a normal exit.
run_x86 checked_str_array_elem_byte_oob 132
## The GLOBAL twin of the row above (issue #495): the inner byte index of `G[k][j]` is checked against
## that ELEMENT's runtime len, and the OUTER element index against the static N the `.data` image was
## emitted with. Neither bound existed on the parent — the element pair was never materialized, so the
## shape was refused or answered an empty view instead of reaching a runtime trap.
run_x86 checked_global_str_array_elem_byte_oob 132
run_x86 checked_global_str_array_elem_oob 132
## `bytes(s)[i]` — the third view-byte-index shape, and the one that had NO bounds check at all
## (issue #416): an out-of-range read ran to a normal exit carrying the byte past the run. It is now
## checked against the view's runtime len like the other two. The `unchecked` companion below proves
## CT-11 still drops it. Both rows are x86_64-only: a64/rv64/wasm fail loud on every str index.
run_x86 checked_bytes_view_byte_oob 132
run_x86 unchecked_bytes_view_byte_oob 42
run_x86 raw_asm_add 42
run_x86 naked_add 42
run_x86 raw_asm_logic 42
run_x86 raw_asm_shift 42
run_x86 raw_asm_mul 42
run_x86 raw_asm_escape 42
run_x86 direct_jmp 42
check_x86_gas direct_jmp
fmt_test_has direct_jmp 42 "@label(done)"
build_reject_has reject_jmp_unknown "unbound name"
build_reject_has reject_jmp_duplicate "duplicate name"
build_reject_has reject_jmp_checked "invalid at line"
## #659 — the raw-asm SOURCE OPERAND. Spec ch.80 §2/§6 gives that operand as a register name or an
## immediate literal; anything else used to reach the immediate path anyway and emit `$0`, because the
## accessor the two operand readers asked could not tell "not a literal" from "the literal 0". Measured
## on the parent compiler, all five reject rows below exited 0 from BOTH `check` and `build` and then
## RAN: 40 where 39 was due (`0 - 1`), 40 where 42 was due (`1 + 1`, `unchecked 2`, a local name). The
## needles carry the instruction name AND the operand's argument position, so a blanket refusal, a
## refusal blamed on the wrong operand, or a bare crash cannot pass them. The two `run_x86` rows are
## the CONTRAST: the admitted operand forms (`40`, `-1`, `true`, a register, a template immediate) in
## both orders around the refused ones. `..._bin` puts an accepted operand before the offending line
## and `..._bin_first` puts it after, so neither order can be what the refusal depends on.
run_x86 raw_asm_operand_literals 42
run_x86 raw_asm_tmpl_operand_literals 42
build_reject_has reject_raw_asm_operand_bin 'raw-asm `movq` instruction whose operand at argument position 1 is neither a register name nor an immediate literal'
build_reject_has reject_raw_asm_operand_bin_first 'raw-asm `movq` instruction whose operand at argument position 1 is neither a register name nor an immediate literal'
build_reject_has reject_raw_asm_operand_unchecked 'raw-asm `movq` instruction whose operand at argument position 1 is neither a register name nor an immediate literal'
build_reject_has reject_raw_asm_operand_var 'raw-asm `movq` instruction whose operand at argument position 1 is neither a register name nor an immediate literal'
build_reject_has reject_raw_asm_tmpl_operand 'raw-asm `asm` instruction whose operand at argument position 2 is neither a register name nor an immediate literal'
check_accept atomic_global_counter
check_accept ambient
check_accept check_typed_local
check_accept print_one
check_accept map_container
check_accept arch_intrinsic
check_accept for_over_slice
## generic-call type-argument parity (the §1 check/build gap): a generic call's `T : type` positions
## are type names, not values — the checker skips them POSITIONALLY (even a non-leading `T`), and a
## variant `match` arm binds its payload vars ARM-SCOPED so the body's references resolve.
check_accept generic_3param
check_accept option_map
check_accept higher_order_map
check_accept result_map
check_accept result_and_then
check_accept generic_enum_ret
check_accept generic_struct_param
check_accept match_multi_bind
run match_multi_bind 42
## comptime control-flow return-coverage (§1 check parity): a fn whose body is a returning
## `comptime if`/`comptime match` satisfies the missing-return check (the folded branch returns).
check_accept comptime_if
check_accept comptime_match_bare
check_accept comptime_enum_eq
check_accept comptime_variants
## bool-literal parity (the distinct BoolLit node): `true`/`false` type `bool`, so bool bindings/
## assigns/args/returns type-check — while `x : bool = 1` (a Num) stays a mismatch (reject_* below).
check_accept bool_literal
run bool_literal 42
check_accept display_enum
check_accept str_match
check_accept match_bool_neg
check_accept if_return_agg
check_accept enum_struct_payload
check_accept tuple_lit_arg
check_accept int_cmp_library
run check_typed_local 42
## §4 layout: a `str` field (2-word {ptr,len}) inside a struct local AND a mutable-global struct,
## with a scalar field after it (word-offset shift) — construction, read, and .data all correct.
run str_field_struct 42
## multi-word (str / 2-word pair) STRUCT FIELDS. `field_words` was already right — seven separate EMIT paths each
## still assumed one scalar word: a str field at a NON-ZERO offset used an ascending offset against descending
## slots; a str/pair field initialized from a non-literal stored NOTHING (`_ => {}`); a generic `v : T` was probed
## on the RAW span (and `struct_decl_of` missed the parenthesized head `Box(str)`); `c := b.v` read word 0 only;
## the same with a BY-REFERENCE base read the pointer slot as the struct (compiler SIGILL); and the field as a
## str VALUE pushed `$0,$0` (empty string). Pre-fix: 21 / 26 / SIGILL. a64/rv64/wasm trap.
run str_field_value 35
run str_field_eq 42
run gen_str_field 31
run slice_field_struct 30
## nested wide-SRET call arg `sumf(bump(mk(1)))`: the agg-value pool took a flat max instead of summing the
## nesting, so it aborted loudly. Now `own + deepest arg subtree`, mirroring a64's tree-wide count — all four
## backends MATCH (a64 already handled the nesting, which is what identified the fix).
run sret_nested_call_arg 18
## #772/#801: an enum-returning call argument beside a second aggregate temporary (`gee(mk0(), mk0())`,
## a constructor, a struct-returning call) and the same nested five calls deep. The pool of temporary
## blocks was sized by a scan that did not count the enum-returning call, and x86_64 refused the build;
## the pool is now sized by what the emission takes. Parent: build refused (rc 1) on both.
run agg_pool_enum_call_args 99
run agg_pool_deep_enum_call_args 103
## #801: the front half's side tables grow with the program — 300 labels in one function (sema held
## 256), 4300 in one program (the parser's label table held 4096), 520 expression-callee sites (512),
## and a labeled loop 66 loops deep (the parser's loop-label stack held 64). Parent: all four refused.
run frontend_tables_fn_labels 42
run frontend_tables_program_labels 42
run frontend_tables_expr_callees 42
run frontend_tables_deep_label 42
check_accept str_field_struct
## §4 layout: an array field inside a mutable-global struct — element read/write + a scalar field
## after it (word-offset shift), with the array field laid out in .data as its element cells.
run global_struct_array_field 42
check_accept global_struct_array_field
## I11 / Types §9.4: a direct multi-dimensional fixed-array field currently has no composed nested
## address model. It must stop loudly for both a word-width and byte-width element, rather than let the
## second index fall through to slot 0 and return a clean wrong value.
build_reject_has reject_multidim_array_field_u64 "fixed-array field whose element is another fixed array"
build_reject_has reject_multidim_array_field_u8 "fixed-array field whose element is another fixed array"
check_reject_has reject_multidim_array_field_u64 "fixed-array field whose element is another fixed array"
check_reject_has reject_multidim_array_field_u8 "fixed-array field whose element is another fixed array"
## §4 layout: a str payload of an enum variant (2-word {ptr,len}) — construction, match binding
## (statement + expression), and s.len read; plus a sibling scalar-payload variant.
run enum_str_payload 42
check_accept enum_str_payload
## §4 layout: a str array [str; N] — indexed value read (str_eq) + xs[i].len (2-word element stride).
run str_array 42
check_accept str_array
## §4 layout: slicing a [str; N] LOCAL — arr[lo..hi] builds a typed Slice(str) (s.len, s[i], for-loop).
run slice_str_array_local 42
check_accept slice_str_array_local
## issue #394: the BYTE at index j of the str ELEMENT k of a [str; N] (and of a Slice(str) view) —
## `arr[k][j]`. The base `Index(arr, k)` is not a Var, so it used to fall to the untyped
## `emit_index_addr` tail and read frame SLOT 0: `arr[0][j]` and `arr[1][j]` returned the same
## array- and content-independent word. Constant and non-constant outer/inner indices, per-element
## checks, failure codes from 100.
run str_array_elem_byte_index 42
check_accept str_array_elem_byte_index
## issue #495: the GLOBAL twin of the row above — `G[k][j]` on a MODULE-LEVEL `[str; N]`. Two silent
## defects: a str element has no scalar init value, so every element imaged as ONE `.quad 0` (null ptr,
## no len word, a 1-word stride), and the read fell to the untyped `emit_index_addr` tail (frame slot 0
## -- 5 where 90 was due -- before #425, a refusal after) while the element as a str VALUE fell to
## `emit_str_pair`'s EMPTY-pair default, making `str_eq(G[k], "…")` unconditionally false. `mut` and
## non-`mut` roots, unequal element lengths, a local shadowing the global name, and the LOCAL spelling
## as a control; every distinguishable wrong answer carries its own code (#386).
run global_str_array_elem_byte_index 42
check_accept global_str_array_elem_byte_index
## §4 layout: a nested enum payload (an enum variant whose payload is another enum) — recursive
## construction + nested match reads the inner enum's disc/payload.
run nested_enum_payload 42
check_accept nested_enum_payload
## `==` / `!=` over PAYLOAD-carrying enums (Option + a user enum) — link + compute correctly.
run enum_eq_payload 42
## RAW UNION (spec Types §6.3) — untagged overlapping-variant type. (1) round-trip: write a member,
## read it back → the value; (2) reinterpret + no-tag: write member `s` (i64 -1), read a DIFFERENT
## member `u` (u64) → the defined bit-reinterpretation u64::MAX (a discriminant word at offset 0 would
## return the tag instead); (3) size/align = the maxima, no tag word (union{a,b}=8 vs enum{a,b}=16);
## (4) a multi-word struct member at offset 0. Arch-portable (integer/layout only) → plain `run`.
run union_roundtrip 42
run union_reinterpret 42
run union_size 42
run union_struct_member 42
run union_copy 42
run union_global 42
## Nested generic enum payloads preserve their complete layout when constructed from literals, resolved
## CALLs, enum variables/parameters, and matched directly as a call result.
run nested_option_result 42
run nested_option_call 42
run codec_named_enum_call_payload 42
run codec_named_enum_bare_option_call 42
run codec_named_enum_literal_payload 42
run codec_nullary_enum_call_payload 42
run codec_nested_enum_forward 42
## §4: a const (non-mut) global array used as a lookup table (TAB[i]) — materialized in .data + indexed.
run const_global_array 42
check_accept const_global_array
## §4 layout: an array of tuples [(A,B); N] — tuple-element stride + nested xs[i].N component read.
run array_of_tuples 42
## §4 layout: a str field of an array-of-struct element (xs[i].key value + xs[i].key.len).
run array_struct_str_field 42
check_accept array_struct_str_field
## §4 layout — whole-AGGREGATE element WRITE to a LOCAL struct/enum-element array (`arr[i] = <agg>`). The
## local-array fallback stored ONE word → a Priority-1 silent miscompile (all fields past the first, and
## for a literal RHS even word 0, dropped). Lower now copies all `estride` element words: a struct LITERAL
## and a local struct/enum VAR RHS are delivered whole; a scalar FIELD write + the reads back them.
run arr_elem_agg_lit 42
check_accept arr_elem_agg_lit
run arr_elem_agg_var 42
check_accept arr_elem_agg_var
run arr_elem_agg_field 42
check_accept arr_elem_agg_field
run arr_elem_enum 42
check_accept arr_elem_enum
run arr_elem_agg_read 42
## WAT backend: aggregate-element arrays ([S; N], S a struct) — element field read, whole-element copy + write,
## across array local / range-slice view / global (.data at stride) / Slice(S) param. x86 and wasm MATCH; a64/rv64
## trap. (wasm sweep 134→142; a heterogeneous tuple literal now traps instead of yielding a wrong value.)
## aggregate ARRAY-ELEMENT access as a full matrix (read `xs[i].f`, whole-element copy, element assign from a
## literal and from a var, `xs[i].f = e`), on a LOCAL array-lit and on an array GLOBAL, at constant and runtime
## index. Three-field structs so every access lands on a distinct non-zero word offset, plus copy-independence
## and neighbour-untouched guards. Drove the rv64 backend from 146 → 156 sweep MATCH; a64/wasm still trap.
run agg_arr_elem_matrix 104
run global_agg_arr_elem_matrix 52
## a 4-word element struct (wider than the rest of the family) with a LOOP-driven runtime-index field read+write,
## plus copy-independence checks — and a lock for the SCANNER guard: two locals declared AFTER `ps[i].y = 40` /
## `ps[0] = P(…)`, which is exactly what breaks when a new Stmt kind is added to an emit path without walking
## every body scanner (both the rv64 and a64 lanes hit that). x86 = a64 = rv64 agree; wasm traps.
run arr_elem_field_loop_write 90
run arr_elem_local_after_ifassign 49
run agg_arr_elem_rw 119
run agg_arr_global_rw 71
run agg_arr_slice_elem 18
check_accept arr_elem_agg_read
## Deeper read seam: array element → intermediate STRUCT field → scalar leaf (`xs[i].inner.x`), combined
## offset locked non-zero by `pad`. Was a silent miscompile (deep read fell to `pushq $0` → 0). = 135.
run arr_elem_agg_deep_read 76
check_accept arr_elem_agg_deep_read
## Deep aggregate-through-INDIRECTION reads (were 4 silent miscompiles → 0 via composed offsets; x86; a64/rv64/wasm trap):
## xs[i].b.c.x (depth-3+ array-elem chain), deref(p).b.pb (depth≥2 thru ptr), a.b.pb off by-ref param, xs[i].arr[j] (index into array FIELD).
run deep_arr_elem_field 42
check_accept deep_arr_elem_field
## Types §9.4 — an array element, then a nested struct field, then an inline array field:
## `xs[i].cell.vals[j]`. The parser preserves the inner-index store and lower composes the element
## base with BOTH field offsets before applying the inner index. = 86; non-zero pads catch a dropped
## intermediate field offset. Unsupported aggregate forms remain fail-loud.
run deep_arr_field_elem 86
check_accept deep_arr_field_elem
run deep_arr_field_roots 14
check_accept deep_arr_field_roots
run deep_arr_field_inferred_local 25
run_a64 deep_arr_field_inferred_local 25
run_rv64 deep_arr_field_inferred_local 133
run_wat deep_arr_field_inferred_local 134
check_accept deep_arr_field_inferred_local
run reject_inferred_arr_field_agg_elem 0
run_a64 reject_inferred_arr_field_agg_elem 133
run_rv64 reject_inferred_arr_field_agg_elem 133
run_wat reject_inferred_arr_field_agg_elem 134
check_accept reject_inferred_arr_field_agg_elem
run reject_inferred_arr_field_agg_read 42
run_a64 reject_inferred_arr_field_agg_read 133
run_rv64 reject_inferred_arr_field_agg_read 133
run_wat reject_inferred_arr_field_agg_read 134
check_accept reject_inferred_arr_field_agg_read
## Issue #43 bounded slice: an inferred unannotated homogeneous word-granular local array now accepts
## `xs[i].arr[j] = P(...)` on AArch64; aggregate reads and unsupported backends remain fail-loud.
run deep_arr_field_inferred_local_agg_write 42
run_a64 deep_arr_field_inferred_local_agg_write 42
run_rv64 deep_arr_field_inferred_local_agg_write 133
run_wat deep_arr_field_inferred_local_agg_write 134
check_accept deep_arr_field_inferred_local_agg_write
run deep_arr_field_global 85
run_a64 deep_arr_field_global 85
check_accept deep_arr_field_global
run match_binding_root 119
check_accept match_binding_root
run match_binding_root_value 80
check_accept match_binding_root_value
run deep_arr_field_agg_elem 13
run_a64 deep_arr_field_agg_elem 13
check_accept deep_arr_field_agg_elem
run deref_nested_field 75
check_accept deref_nested_field
run byref_nested_field 75
check_accept byref_nested_field
run arr_field_elem_read 110
check_accept arr_field_elem_read
## write dual through a pointer: deref(p).b.pb = v then read.
run deref_nested_field_write 91
check_accept deref_nested_field_write
## deep array-element WRITE duals (straight-line), now parser-enabled (ee76b5c) → dormant lower branches:
## xs[i].a.b.c = v (FieldPathAssign) and xs[i].arr[j] = v (IndexAssign); a64/rv64/wasm trap. Neighbours intact.
run deep_arr_elem_field_write 80
## DEEP element addressing at a RUNTIME index on an UNINITIALIZED typed array local (`mut xs : [Row; 2]`, which
## is a Num(0) sentinel in the AST and used to reserve ONE frame word): xs[i].arr[j] read+write (indexing an
## inline [u64; 3] FIELD) and xs[i].inner.v read+write, both indices runtime, plus a local declared AFTER them
## (frame-scanner guard) and neighbour checks. This is what the a64 composed place-addressing lane delivered
## (7 TRAP→MATCH there); x86 = a64 = 98, rv64/wasm trap.
run deep_arr_elem_runtime_idx 98
check_accept deep_arr_elem_runtime_idx
check_accept deep_arr_elem_field_write
run arr_field_elem_write 116
check_accept arr_field_elem_write
## unary-minus as a binary operand `u64(30 + -a)`. This line used to want 25, on the reasoning that the
## negated operand forces the SIGNED overflow guard so the "signed sum" 30 + (-5) fits. Spec §6.5 (v1.2.0,
## owner decision A) says the guard follows the OPERAND TYPE and a subexpression's spelling is not its type:
## at `u64` the value `-a` IS 2^64-5, the sum IS 2^64+25, it does not fit, and the carry is real — so this
## program has overflowed an unsigned integer and MUST trap. All four backends now agree on the trap (the
## twins trapped before; x86 was the outlier). The signed sibling below pins the other half: at `i64` the
## same shape answers 25, so this is a guard chosen by type, not guards switched off.
run lower_bugA_neg_operand 132
check_accept lower_bugA_neg_operand
## the other half of §6.5: `i64(30 + -a)` is a signed sum, `-5` is `-5`, 25 fits, and it must run.
run accept_neg_operand_signed_guard 25
check_accept accept_neg_operand_signed_guard
## Types §9.4: a LOCAL struct with a `[Struct; N]` field — field_words now sizes it N*struct_words(elem) and the
## element stride is struct_words-aware. Construction, s.cells[i].m read + write round-trip, neighbours + pad/tail
## intact, whole-struct copy. 42 < 126 WASI-safe; a64/rv64/wasm trap (x86-only). (cfd5d39)
run struct_array_of_struct_field 42
check_accept struct_array_of_struct_field
## Issue #263 bounded x86_64 slice: direct struct-field arrays of plain narrow structs use the
## element's byte address and width for `s.items[1].a = value`; wide-field and local-array controls
## remain in the same focused fixture. The Slice(P), packed, pointer, generic, enum, global and
## non-x86 paths stay outside this registration.
run_x86 struct_field_array_narrow_write 42
## The LOCAL [Struct; N] field now works (above). The POINTER-COMPOUND `deref(p).cells[i].m` (a struct array
## field through a non-local root) stays a controlled panic — never a silent-0 / SIGILL — until the deep-nested
## resolver composes it. Workaround: bind the pointee to a local.
build_reject_has lower_bugB_array_of_struct_field "tuple/array element field not resolvable"
## Scalar array elements through a pointer-derived struct field are now supported; aggregate and
## deeper non-local forms above remain deliberate fail-loud fences.
run_x86 deref_array_field_place 42
check_accept deref_array_field_place
## Issue #220: AArch64 pointer-derived word-tier array-element field read/write at a runtime index;
## x86, RV64 and WAT retain their existing explicit fail-loud boundaries until their own slices land.
build_reject_has issue220_a64_deref_array_field "tuple/array element field not resolvable"
run_a64 issue220_a64_deref_array_field 42
run_rv64 issue220_a64_deref_array_field 133
run_wat issue220_a64_deref_array_field 134
check_accept issue220_a64_deref_array_field
## over-acceptance guard: a MULTI-WORD (struct-element) array-field leaf must fail loud, not silently read word 0.
build_reject_has reject_arr_field_agg_elem "xs[i].arr[j]"
## A struct-RETURNING CALL and an if/match-EXPRESSION (incl. a CALL branch) RHS into a local aggregate-
## element array are now delivered INLINE: the call/branch aggregate materializes in the agg-temp block,
## then all `estride` element words copy UP to the element base (both words survive). (A by-ref var / wide-
## SRET / tuple / generic-erased call RHS stays fail-loud — bind to a local first.)
run arr_elem_agg_from_call 42
check_accept arr_elem_agg_from_call
run ambient 42
run ambient_io 42
run ambient_io_result 42
## Appendix §160 — canonical alloc/base surface names: Vec::capacity/get, Option::get,
## and HashMap::insert/get, alongside the legacy implementation-prefixed names.
run stdlib_surface_aliases 84
run enum_agg_payload 42
run map_container 42
## #1305 — `alloc::map::get` called through a module alias (`amap::get`) returns a two-word
## `Option(u64)`. NON-VACUOUS: on the parent `da18fef2` (x86_64) the fixture returns 10: the binding
## took the one-word shape of `base::option::get`'s `Option(ptr(T))` and read the tag as the payload.
run issue1305_alias_callee_option 42
run vec_container 42
run fn_value 42
## FN-VALUE residual: a second wrapper forwards the same function value and two Slice views.
run fn_value_forward_lower_slice 42
## the supported way to call a fn value that isn't a bare name: bind it first (`g := fs[0]; g(10)`), plus HOF /
## returned-fn / equality / UFCS / lambda anchors — the forms the non-name-callee rejects must NOT disturb.
run fn_value_bound_callee 70
## FN-6 cross-backend seam: the driver-lifted non-capturing lambda is bound to a local name and called.
## The focused 10 result keeps this path independent from the larger x86-only fn-value fixture above.
run fn_value_local_lambda_cross 10
## Issue #7 bounded slice: a statement integer match must preserve the local result across the join.
run cross_match_local 42
## Issue #44 bounded WAT slice: scalar loop-expression break values survive the loop join.
run wat_loop_expr_value 42
## Issue #44 bounded WAT slice: scalar value breaks from nested loop/while/for bodies drain defers.
run wat_labeled_value_break 25
## Issue #44 bounded WAT slice: a statement-only labeled break exits a nested loop and drains both
## loop-body defers in LIFO order before the named-target branch.
run wat_labeled_break 21
## Issue #44 bounded WAT slice: a statement-only labeled continue drains nested and target-loop defers
## in LIFO order before routing to the outer loop's next-iteration edge.
run wat_labeled_continue 21
## Issue #44 bounded WAT slice: scalar value-loop labeled continue drains nested statement-only loops.
run wat_labeled_value_continue_defer 42
run_wat wat_labeled_value_continue_defer 42
## A named continue to the NEAREST value-bearing loop also has depth 0 in the AST. WAT must use the
## authored-label span to distinguish it from bare continue and route the named transfer to `$cont`.
run wat_labeled_value_continue 7
run_wat wat_labeled_value_continue 7
run_wat fn_value_local_lambda_cross 10
run_a64 fn_value_local_lambda_cross 10
run_rv64 fn_value_local_lambda_cross 10
## Два дефекта эмиссии, найденные тем, что 8 строк манифеста ушли из `run` в `assemble/1` — то есть
## задник начал выдавать текст, который ассемблер не берёт. Это не отказ и не ловушка: это испорченный
## вывод, и поймал его только манифест корпуса.
## (A) WAT: пояснение эмиттера писалось строчным комментарием `;;` ВНУТРИ s-выражения, а `;;` в WAT
## комментирует до конца строки — вместе с закрывающими скобками. Модуль оказывался разбалансирован, и
## следующая `(func …)` читалась как продолжение предыдущего тела. Все 57 пояснений переведены в блочную
## форму `(; … ;)`, потому что попадёт ли пояснение в середину строки, решает ВЫЗЫВАЮЩИЙ, а не само место.
## (B) a64/rv64: метка литерала с плавающей точкой — это начало его пролёта в исходнике, поэтому глубокое
## клонирование копировало её дословно, а обход rodata ходит по ОБЪЯВЛЕНИЯМ и писал ячейку по разу на
## каждое. x86 дедуплицировал давно; двум кросс-задникам добавлено то же множество.
run wat_hof_note_wellformed 42
check_accept wat_hof_note_wellformed
## Две разные величины, обе несущие результат: дедупликация «по клону» вместо «по смещению» дала бы здесь
## неверное значение, а не дублирующийся символ — то есть фикстура различает починку от её видимости.
run hof_float_pool_shared_cell 42
check_accept hof_float_pool_shared_cell
## FN-6 float ABI through a FUNCTION VALUE: an indirect call had NO return class and NO argument class (the
## parser keeps only the bare `fn` token, discarding the signature), so an `-> f64` result was read from %rax
## (silent 0) and float args went to GPRs. The class is now recovered by source-scanning the fn type. This also
## fixed the SHIPPED alloc::vec::map(f64, f64, …), which returned 244. Covers local/param, struct field, dyn pair.
## A `dyn` closure capturing an f64-TYPED value is fail-loud (the adapter moves env words through GPRs).
run fn_value_float_ret 42
run fn_value_float_binop 22
run fn_value_float_generic 12
run dyn_closure_float 15
## FN-6 — the AGGREGATE return class of an INDIRECT call (sibling of the float class above): an enum result
## rides disc/%rax + payload/%rdx and a struct rides %rax:%rdx:%rcx:… (>= 8 words: SRET), but the indirect call
## captured a single `pushq %rax` and never wired the hidden result pointer — `match f(x)` bound garbage (181)
## and a wide-struct fn value SEGFAULTED. Covers bare + annotated bindings, a fn-value param, a multi-field
## payload, and the 2-/7-/9-word struct returns. (12 silent miscompiles + 4 segfaults closed.)
run fn_value_enum_ret 42
run fn_value_struct_ret 42
## FN-10 — the same enum class through a fn-value STRUCT FIELD (`match o.g(x)`, silently 0 before).
## x86_64-only GAS (like fn_value_type) → run_x86.
run_x86 fn_field_enum_ret 42
run generic_fn_value 42
## FN-10 — the first-class function-value TYPE `fn(T…) -> R` (nameless params): bind a fn value to a
## typed binding + call it (indirect), pass it to a higher-order fn + call it, and STORE it in a struct
## field + call THROUGH the field. The struct-field indirect call is x86_64-only GAS, so run_x86.
run_x86 fn_value_type 42
## FN-10 — a call THROUGH a fn-VALUE STRUCT FIELD with NO same-named local in scope. `o.f(41)` desugars to the
## UFCS `Call(f, [o, 41])`, so its callee names neither a fn nor a local and `check` rejected the whole family
## with "unbound name". `fn_value_type` only LOOKED like it covered this: it holds a LOCAL named `op` that the
## local exemption resolved instead of the field. One arg / two args / a float signature / an aggregate argument.
run_x86 fn_field_call_nolocal 42
## FN-10 boundary — an AGGREGATE-returning field call BOUND to a local (`p := o.g(40)`) is resolved before the
## slot table exists, so it stays FAIL-LOUD (the exemption above is scalar-return only). Without this lock,
## widening the exemption silently turns the program into `return 0` (it did, mid-lane, and was caught).
build_reject reject_fn_field_agg_ret
## `check` used to ACCEPT this while `build` rejected it -- the fixture's own header says the shape "stays
## fail-loud in check", and it did not. Closing the UFCS parse-shape hole made check agree with build, so
## the located assertion goes beside the build one rather than replacing it.
check_located reject_fn_field_agg_ret 20
## FN-11 — a `dyn fn(…)->R` binding is constructed ONLY by `dyn_over` over a store's address, canonically
## `dyn_over(ptr(store))` (Functions §1.6). Binding
## it directly to a plain fn NAME has no env place: it used to SIGSEGV the COMPILER (139), now a located reject.
check_reject reject_dyn_fn_name
## FN-10 — a CAPTURING lambda coerced to a bare fn-value type has no home for its environment (a bare
## fn(…)->R is a one-word code pointer; capture needs `dyn`, FN-11): storing one in a fn-typed struct
## field MUST fail in semantic checking with a located diagnostic, before any backend emits code.
check_build_located reject_fn_value_capture 12 "type mismatch"
emit_reject_has wat reject_fn_value_capture "type mismatch"
emit_reject_has aarch64 reject_fn_value_capture "type mismatch"
emit_reject_has riscv64 reject_fn_value_capture "type mismatch"
## FN-11 — the type-erased `dyn fn(T…)->R` closure = a two-word {code, env} fat pair over EXPLICIT
## storage. Two DIFFERENT capturing closures (add-a / add-b) erased to one `dyn fn(u64)->u64` via
## `dyn_over(ptr(store))` and called through the fat pair (indirect, env passed leading). The inline
## per-lambda adapter + fat-pair call are x86_64-only GAS, so run_x86.
run_x86 dyn_closure 42
## FN-11 multi-capture — a `dyn fn(u64)->u64` over a lambda capturing TWO values (`x + a + b`); the
## adapter appends BOTH env words before the tail-jump. d(12) = 12 + 10 + 20 = 42.
run_x86 dyn_closure_multi 42
## FN-11 / Functions §1.6 (spec#152) — the `mut` form over a store the program declared `mut` stays
## admissible (Memory §4.4: a writable place yields `ptr(mut T)` or `ptr(T)`); same adapter, same pair.
run_x86 dyn_closure_mut_store 42
## FN-11 escape check (Memory §5.3.1) — a `dyn` value returned past its `store`'s scope must FAIL LOUD.
build_reject_has reject_dyn_escape "FN-11"
run deref_field 42
run deref_deref_field 42
run agg_call_arg 42
## §9.4 passing an aggregate ARRAY ELEMENT by reference as a call argument SEGFAULTED: emit_arg had no Index
## arm, so it fell to the general Index emitter, which computes the address correctly and then DEREFERENCES
## it -- handing the callee the element's first field VALUE as its by-reference block pointer. An aggregate
## element is a PLACE, not a scalar. All eight spellings faulted (constant and runtime index, 1-word and
## multi-word struct, enum, non-first argument, element of a by-ref param, element of a Slice(P) param).
run agg_arr_elem_arg 42
run agg_arr_elem_arg_twins 42
run_x86 issue260_slice_field 42
run_x86 issue261_slice_field 42
run_x86 issue263_slice_narrow_field_write 42
## CLAYOUT S4 (#263) — the CROSS-BACKEND half of the same defect: a struct-field array literal was
## materialized one machine WORD per field by aarch64/riscv64/wat, while every reader of
## `s.items[i].f` resolved it through the byte tier, so `s.items[1].a = v` destroyed `s.items[1].b`.
## Registered `run`, not `run_x86`, deliberately: the sweeps build their corpus from `^run [a-z]`, so a
## `run_x86` row is invisible to them — which is exactly why the three cross backends kept a silent
## wrong value here after the x86 fix landed. This fixture carries no local byte-tier array literal, so
## it stays clear of the wat construction fence and asserts a real 42 on all four backends.
run issue263_struct_field_array_neighbour 42
run generic_struct_inout 42
run ufcs_call_recv 42
run ufcs_call_args 42
run generic_struct_param 42
## generic-aggregate frontier: `deref(ptr(V))` store / param-store / load for a type-param `V`
## monomorphized to a multi-word struct (ek-7 via the instance Subst + pointee→pointee copy).
run generic_ptr_struct_deref 42
run nested_generic_struct 42
## TYP-10 slice A: a comptime VALUE parameter (`comptime N : u64`) on a type-function computing an
## array field's length (`[u64; N/64]`); `uint(192)` = 3 words, `uint(128)` a distinct 2-word type.
## generic-STRUCT-instance field access/construction (struct parallel of a118453).
run generic_struct_field 42
run struct_lit_agg_field 42
run uint192 42
## TYP-10 slice B: GENERIC OPERATORS over a comptime value param — one `@inline` `+`/`==` over
## `uint(N)` routes per operand base-head and expands per instance (`uint(192)` + `uint(128)` in
## one program), the ripple-carry `comptime for i in 0 .. N/64` bound folding against the bound N.
run uint_generic_op 42
## TYP-10 slice C: the SHIPPED generalized `uint(N)` recipe (lib/base/u128.al) at a THIRD width —
## `uint(256)` through the bare `uint(` ambient injection (no local decl): the full operator set
## (`+ - * / %` + the six comparisons), cross-word carry/borrow, a divisor with bits in a high
## word, and the `u128 ≡ uint(128)` alias interop (both names route the same generic `+`).
run uint256 42
run a64_large_frame 42
run_a64 a64_large_frame 42
## TYP-10 admissibility: `uint(0)` (non-positive) and `uint(100)` (not a multiple of 64) must FAIL
## LOUD at compile time — the comptime array-length fold (`ct_arr_len`) rejects both, never a
## silently-narrower type. Probed against the SHIPPED prelude via the bare `uint(` injection.
build_reject_has uint_bad0 "comptime array length must be POSITIVE"
build_reject_has uint_bad100 "inexact division in a comptime array-length expression"
## TYP-10 latent bug (exposed by the uint(N) work): a ONE-ELEMENT array literal as a struct-ctor
## field value (`S(words = [42])`, field `[u64; 1]`, wsize 1) fell to the scalar path and stored a
## SILENT 0 — the array-literal store was gated on `wsize > 1`.
run array_lit_single_elem 42
## TYP-10 latent bug (exposed by the uint(N) work): a generic-CONSTRUCTION-shaped literal
## `X(128)(words = […])` with an UNDECLARED head `X` compiled to a silent all-zero value instead of
## failing loud (the erased type-arg list left an unresolvable StructLit head).
check_reject_has reject_unknown_generic_ctor "unknown type constructor"
build_reject_has reject_unknown_generic_ctor "unknown type constructor"
emit_reject_has wat reject_unknown_generic_ctor "unknown type constructor"
emit_reject_has aarch64 reject_unknown_generic_ctor "unknown type constructor"
emit_reject_has riscv64 reject_unknown_generic_ctor "unknown type constructor"
run range_slice 42
run higher_order 42
run higher_order_map 42
run lambda_value 42
check_accept lambda_value
fmt_test lambda_value 42
run lambda_multiparam 42
check_accept lambda_multiparam
fmt_test lambda_multiparam 42
run lambda_two_same_arity 42
run lambda_capture 42
check_accept lambda_capture
run lambda_capture_multi 42
check_accept lambda_capture_multi
run lambda_capture_multistmt 42
check_accept lambda_capture_multistmt
run lambda_capture_struct 42
check_accept lambda_capture_struct
run closure_struct_capture 42
check_accept closure_struct_capture
run lambda_capture_call_result 42
check_accept lambda_capture_call_result
run lambda_capture_enum 42
check_accept lambda_capture_enum
run struct_array_param 42
check_accept struct_array_param
run lambda_capture_via_apply 42
check_accept lambda_capture_via_apply
run twice_capture 42
check_accept twice_capture
## FN-6 §6.2 — a CAPTURING closure through a HOF (`twice`) whose CLONED body carries a FLOAT LITERAL.
## The D-cap deep-clone copies the FloatLit's source-offset-keyed `.Lflt` label VERBATIM (no renumber
## field like a StrLit), so pre-fix the original + clone both emitted `.Lflt<off>:` → assembler
## "symbol already defined". `emit_rodata_expr` now dedups float `.rodata` by offset → assembles + runs.
run twice_capture_float 42
check_accept twice_capture_float
run twice_capture_generic 42
check_accept twice_capture_generic
run fold_capture_generic 42
check_accept fold_capture_generic
run twice_capture_multisite 42
check_accept twice_capture_multisite
run fold_capture_multisite 42
check_accept fold_capture_multisite
## FN-6 §6.2 — a CAPTURING closure through the REAL stdlib `alloc::vec::map` (a QUALIFIED cross-module
## generic `map(T,U,a,s,f)->Vec(U)`): module-aware qualified-callee resolution + a module-tagged clone
## whose body's bare `vec_in`/`push` still resolve in `alloc::vec` + `Vec(U)` sret under widened arity.
## x86_64-only (capture specialization is x86_64), so run_x86 (not swept).
run_x86 map_capture 42
check_accept map_capture
run lambda_capture_comptime_if 42
check_accept lambda_capture_comptime_if
check_accept lambda_two_same_arity
run slice_find_contains 21
run wide_struct_return 42
run sret_stack_arg 42
## wide-struct SRET where the returned value is a by-reference struct PARAM copied through the result pointer.
## Cross-backend: x86/a64/rv64/wasm all MATCH 45 (rv64 gained the LP64 indirect-result path).
run sret_param_fields 45
## SRET-temp wiring: a wide (>=8-word) return had no destination for the hidden result pointer in three shapes —
## tail-forwarding one SRET call out of another (was a SILENT 0), an SRET call in ARGUMENT position (was SIGSEGV),
## and returning a wide-struct PARAM by value (was a compiler SIGILL). All now correct; the emit_struct_to_sret
## catch-all is a controlled panic instead of a silent no-writer path. a64/rv64 trap, wasm matches.
run sret_tail_call_forward 21
run sret_call_arg 37
run sret_param_return 24
## a64 gained the x8 destination for a wide return in ARGUMENT + TAIL-FORWARD position (the arg case used to be
## a raw SIGSEGV 139, now a correct 37). Nested wide-SRET arg: x86/a64/wasm MATCH 37, rv64 traps.
run sret_call_arg_forward 37
## 9-word struct returned as a LITERAL (non-local return path); a64 SRET via x8 indirect result. = 15.
## Value kept < 126 so the WASM sweep's WASI proc_exit accepts it (150 would trap wasmtime → false miscompile).
run sret_lit_return 15
check_accept sret_lit_return
## a64 wide-SRET TRAILING-value delivery (fn body ends in a struct value, no explicit `return`) — was a clean
## a64 trap; now delivered via x8 indirect result (literal + local sub-paths). x86/wasm match, rv64 traps.
run sret_trailing_return 42
run sret_trailing_local 31
## SRET-DECISION family (both were silent 0): a GENERIC `-> T` wide return (the SRET call was decided on the
## declared span `T`, which resolves to no struct → bound as a bare scalar) and an explicit `return` of a WIDE
## ENUM (routing checked ret_enum before ret_sret; a wide enum has both). Boundary: 7 words register, 8+ SRET.
run gen_sret_wide_return 26
run_rv64 gen_sret_wide_return 26
## rv64 SRET call boundary: bare discard, eight-real-argument overflow after hidden a0, generic `-> T`,
## and a generic call receiving a nested wide-SRET aggregate argument.
run_rv64 rv64_sret_call_paths 67
## #711: x86_64 now answers the SAME 67 as riscv64 and wasm. Before the fix the x86_64 row was 139
## (SIGSEGV) — the discarded wide-SRET calls (concrete `direct` and generic `generic_make`) got no
## destination, so the callee wrote 72 bytes through a stale %rdi. Registering x86_64 locks that in;
## aarch64 is left out (its ExprStmt arm never sets `A64_SRET_DST_ON` — #714 — so it traps at 133).
run_x86 rv64_sret_call_paths 67
## a generic type reference keeps only its HEAD in the AST (`Box`, with `(…)` left in src), and no seam ever
## handed a RESOLVED application span to subst_field_ty — so `Box(T)`'s field was sized as ONE word on both the
## callee's return and the caller's binding. With a struct type-arg the value read 0; with an ENUM type-arg the
## discriminant was garbage and a two-arm `match` ran NEITHER arm (the accumulator came back unchanged). Two
## independent holes in the same path were also closed: struct_has_nonstr_multiword_field tested the UNSTRIPPED
## span (false for every generic instance, even a fully concrete one), and emit_struct_value/emit_enum_value had
## no `Field` arm (`return b.v` fell to `movq $0`). a64/rv64/wasm trap.
run gen_struct_ret_agg_targ 42
run gen_struct_ret_enum_targ 42
run enum_sret_wide_var_return 36
run for_over_slice 42
# scalar range-slice READ on all four backends; WRITE on x86/a64/rv64 (wasm has no IndexAssign → traps)
run array_slice 42
run array_slice_struct 42
## BYTE-precise backend contract: raw mmap sentinels detect widened Slice/pointer stores.
run_x86 byte_precise 42
run_x86 fixed_array_byte_stride 42
run_x86 fixed_array_byte_layout 42
run_x86 fixed_array_byte_param 42
## String `\xHH` escapes decode before forming the `{ptr,len}` pair; invalid UTF-8 is rejected.
run_x86 string_xhh 42
run_x86 string_xhh_print 42
check_reject string_xhh_invalid
# Issue #321 / Stdlib appendix §3.6 + §8 — invalid raw str views must fail loudly; the
# corpus independently records the corresponding cross-target terminal trap rows.
run_x86_trap chariter_truncated_lead 132
## The invalid lead is a library validity failure (`panic`/exit 1), not the architecture's direct bounds trap.
run_x86 chariter_invalid_ff 1
run chariter_valid_utf8 42
## Issue #364 compiler half / Types §4.6 (v1.8.0, l.338) + TYP-14 — a `char(n)` site denotes the
## in-scope `@convert` (`base::char::to_char`) and its code-point guard runs; the brand construction no
## longer short-circuits ahead of it. On the parent both refused sites returned silently (measured:
## exit 42, empty stderr, native x86_64 with the committed seed). The refused site fails through
## `panic` (exit 1), not the specified `trap()`, for the same reason the row above is a `run_x86 … 1`:
## #1427 holds that `trap()` is not yet a callable prelude identifier.
run_x86 issue364_char_convert_guard 1
## The CT-11 half of the same rule, which the fix must NOT overreach: §4.6 l.345 selects step (2)
## "checked or unchecked alike", so `unchecked char(n)` calls `to_char` too and only its guard is absent
## (the body ends in `unchecked bitcast(char, n)` — "an identity crossing", l.344). The guard is absent
## because the site runs `to_char`'s UNCHECKED instance (Comptime §7.5, CT-11: "instantiated per the
## verification mode of each call site"); x86_64 emits it as `base__char__to_char.unchecked`. Measured on
## #1436's earlier head, which called the one checked body: exit 1 ("invalid code point"). The twins
## still call the checked body and trap: rows under #1517 in scripts/known-deviations.tsv.
run issue364_char_unchecked_crossing 42
## Which instance of a mode-polymorphic conversion each `T(v)` site runs (Comptime §7.5, CT-11): a site
## inside `unchecked` runs the unchecked instance, a call inside that instance runs at its own lexical
## mode ("one level deep"), and `Lvl(n)` inside `to_lvl` is the brand crossing, not `to_lvl` again
## (Types §4.6, Termination). Each instance appends a digit to a global, so no trap is needed. Measured on
## native x86_64: 1 on the parent `ae3623d1` (no `@convert` ran) and 132 on #1436's earlier head (the
## conversion re-selected itself until `SEEN * 10` overflowed).
run issue364_unchecked_instance_one_level 42
## The IR path of the guard row above: sema reads `char` as `u32`, so the IR builder built `char(n)` as a
## narrow and `to_char` never ran when `alatyr x86-ir` took `main` (this `main` is one it takes).
run_x86 issue364_char_guard_ir 1
## Types §4.6 step (1) precedes step (2) (l.330-331, l.357): `R(41)` over a required type is the contract
## gate, not the competing `@convert u64 -> R` that answers 42.
run issue1436_require_gate_precedes_convert 41
## A brand's step (2) asks the parameter (l.332-333): a `@convert` from `bool` leaves `Flag(42)` the
## crossing, and a second one from `u64` is selected by a `u64` operand, not refused as ambiguous.
run issue1436_brand_convert_other_source 42
run issue1436_brand_convert_two_sources 42
# Issue #402 / Control Flow §6 + Stdlib appendix §2.4 — `for` over a type that provides
# `next(in out self) -> Opt` must DRIVE `next`, not count the backing view. The parent walked the
# byte length (10 for four code points) and yielded garbage; `iter_for_split` is the same class on
# the base library's second iterator. Cross-target rows: the form is chosen once in the shared front
# end, so every back end inherits it.
run iter_for_chars 42
run iter_for_split 42
# Issue #363 / Stdlib appendix §3.6 + §2.4 + Modules §3 — the code-point iterator's protocol must be
# reachable through the QUALIFIED path from an unrelated module, not only through the unqualified
# spelling #403 shows never applies a `pub` test. The parent published the `CharIter` overloads of
# `iter`/`next` but kept the `SplitIter` overloads of the same two names private, and the visibility
# test reports a violation when ANY same-name, same-module candidate is invisible: the parent rejected
# `base::str::iter(cursor)` with `check: invalid`. The second row is a CONTROL that is green on the
# parent too — a user's own `iter`/`next`/`split` and the `for` desugar must still resolve to the
# user's declarations once the base names are published. Cross-target rows follow from `run`.
run issue363_qualified_char_protocol 42
run issue363_str_protocol_shadow_control 42
# Issue #404 / Stdlib appendix §6 + §8.5 + §2.4 + Modules §3 — the same shape on the alloc tier: §6
# names `iter` in `HashMap(K, V)`'s CLOSED v1 surface and §8.5 makes the §6 types required content
# given an allocator, but only the map-ENTRY `iter` was `pub`. The protocol identity `iter` and `next`
# were private, so the visibility test rejected even the published entry point (#403's "any candidate"
# rule): the parent answered `check: invalid` at the qualified `alloc::hashmap::iter` line. The first
# row walks an EMPTY map, a one-entry map to exhaustion and a three-entry map with each key checked on
# its own, and exercises BOTH `iter` overloads at different instantiations (#404 criterion 4). The
# second row is a CONTROL that is green on the parent too — a user's own `iter`/`next`/`Entry` and the
# `for` desugar must still resolve to the user's declarations once the base names are published.
# Cross-target rows follow from `run`; the non-x86 backends refuse the raw-syscall arena, as they
# already do for `ambient_hashmap`.
run issue404_qualified_hashmap_protocol 42
run issue404_hashmap_protocol_shadow_control 42
# Issue #451 / Stdlib appendix §3.5 + §3.6 + Memory §4.1 — a field read through a `ptr(str)`
# PARAMETER is an ordinary read through the pointer. The parent answered ZERO for EVERY field
# (`deref(q).len` lowered to a literal `movq $0`; the bound `ss := deref(q)` copied one word so
# `ss.len` read a never-written slot), while the identical shape over a USER STRUCT was correct —
# `str` has no struct declaration, so the pointer-to-struct parameter binding never matched it.
# The first row separates "correct", "zero" and "never read" with DIFFERENT codes and carries the
# user-struct control that is green on the parent too; the second drives `base::str::split` — the
# stdlib's only `ptr(str)` entry point, which returned an EMPTY iterator — through the protocol's
# `next`, which `test/iter_for_split.al` cannot do because it hand-builds its `SplitIter`.
# Cross-target rows follow from `run`; the non-x86 backends trap on `str`, as they already do for
# `iter_for_split`.
run issue451_ptr_str_field 42
run issue451_split_iterator 42
# Issue #456 — the LOCAL dual of #451: an INLINE `deref(q).len` / `deref(q).ptr` where `q` is a
# `ptr(str)` LOCAL answered ZERO in all three spellings of the local (inferred `q := ptr(s)`,
# annotated `q : ptr(str) = ptr(s)`, and `q := unchecked bitcast(ptr(str), ptr(s))`), on a compiler
# where the #451 PARAMETER form, the BOUND form (`ss := deref(q)` then `ss.len`) on the same
# annotated local, and the identical read over a USER STRUCT were all already correct. The
# pointee-view Field arm keyed only on the eek-6/eek-13 SLOT MARKER, which a local carries in
# none of the three spellings. The fixture gives every probe three codes — 50/53/56/59/62/65 zero,
# 51/54/57/60/63/66 never actually read, 52/55/58/61/64/67 a wrong value — and two subjects of
# DIFFERENT byte length ("a,bc" = 4, "xyzzy!" = 6) so a stale slot or a folded constant cannot
# agree with a real read. The three controls (codes 20/68, 26-31, 32-37) are green on BOTH sides.
# Parent c1bb614: 50. This tree: 42.
# Cross-target rows follow from `run`; the non-x86 backends trap on `str`, exactly as they already
# do for the two #451 rows above (measured aarch64=133, riscv64=133, wasm=134, unchanged).
run issue456_ptr_str_local_field 42
## The BOUND dual of that read on an INFERRED pointer local: `q := ptr(s)`, `ss := deref(q)`, `ss.len`
# answered 0 while the ANNOTATED and BITCAST spellings of the same binding answered the pointee, and
# so did the INLINE read on the very same local after #482 — two spellings of one read disagreeing on
# a clean compile (#483). The binding is decided TWICE and both halves asked a SPAN-valued question
# `str` cannot answer (it is structural, so no `str` span exists in the source): `collect_slots`
# reserved ONE word instead of two, and the assign emit stored only the ptr word, so `ss.len` read a
# never-written neighbouring slot. Both halves now consult the SAME boolean source scan the inline
# read uses. Three codes per probe — 60/63/66/70 zero, 61/64/67/71 never actually read,
# 62/65/68/72 a wrong value — over FOUR subjects of four different lengths (4, 6, 5, 7), so no stale
# slot can hold a value that happens to be right. The five controls (25/75, 30-35, 36-41, 44-49,
# 50-55) are green on BOTH sides; 50-55 is the #482 inline read on the SAME inferred locals the
# subjects use, so it also proves the widened guard did not move the inline route.
# Parent d256330: 60 (also 60 on 240b8ff, this branch's first base). This tree: 42.
# Cross-target rows follow from `run`; the non-x86 backends trap on `str`, exactly as the #451 and
# #456 rows above do (measured aarch64=133, riscv64=133, wasm=134).
run issue483_bound_deref_inferred_ptr_str 42
# Issue #484 — the `[T]` dual of #451/#456. `[T]` is the SAME Types §7 two-word `{ptr, len}` view a
# `str` is ("the view *is* the value"), so `deref(ptr(v)) == v`; instead every read of `.len` through
# a `ptr([T])` answered the run's SECOND ELEMENT. `bind_slice_slot` marks a slice VIEW LOCAL
# `is_ref` to mean "word 0 is a DATA pointer, index THROUGH it", and `emit_addr_of` read that flag as
# "this slot holds a pointer to the whole value", so `ptr(v)` handed back the ARRAY BASE and the
# pointee-view read's ascending `8(%rax)` landed on element 1. A str LOCAL (ek 4, not `is_ref`)
# already took the `leaq` branch, which is why the `str` dual was correct and the `[T]` one was not.
# The wrong answer had TWO shapes in the field — 0 before PR #482, the second element after it — and
# an element is a plausible-looking number rather than obvious garbage, so every `.len` probe is
# CLASSIFIED into four codes per (spelling, subject): base+0 zero, base+1 the FIRST element, base+2
# the SECOND element, base+3 anything else; correct stays silent. Five spellings (parameter 46-57,
# inferred local 58-69, annotated local 70-81, bitcast local 82-93, bound `ss := deref(q)` 94-105,
# plus one `.ptr` probe each at 106-115) x three subjects of DIFFERENT length, one of them a slice of
# LENGTH 1 whose length (1) differs from both run words under it (5 and 6) so a fix that returns an
# element cannot pass by coincidence. Controls 20-33 and 44-45 are green on BOTH sides.
# Two words reserved is not the RIGHT two words: a `[T]` pointee bound as a byte-indexed `str` has a
# correct `.len` and answers BYTE 1 of element 0 for `ss[1]`, so the bound spellings are probed for
# the ELEMENT read (17-18, 34-39) and for `for x in ss` (19, 43) as well as for `.len` (3-16, 40-41).
# While `ptr(v)` still handed back the array base that same element read SEGFAULTED, which is what
# hid the mis-typed binding; fixing only the address would have turned the crash into a silent 0.
# Parent 71ea8df: 48 (= 46 + 2, "the SECOND element"). This tree: 42.
# Cross-target rows follow from `run`; the non-x86 backends trap on a view read through a pointer,
# exactly as they already do for the #451/#456 rows above (measured aarch64=133, riscv64=133,
# wasm=134, before and after).
run issue484_ptr_slice_view_field 42
# Issue #484, second half — WHICH view the binder reserved, not just how many words. `ss := deref(q)`
# bound EVERY §7 view pointee with `bind_str_slot` (ek 4, BYTE-indexed) because the binder was asked
# one boolean, "is the pointee the two-word pair", which is true for `str` and for `[T]` alike. A
# `[T]` bound that way has a correct `.len` and answers BYTE 1 of element 0 for `ss[1]` — 0 for every
# element below 256. Kept SEPARATE from the row above on purpose: on the parent this file is REFUSED
# (`indexing a SCALAR local/param`) for the inferred spelling, so joining them would replace that
# row's classified 48 with a compile failure. The annotated and bitcast spellings SEGFAULT on the
# parent instead, and with only the address fixed all three answer a silent 0 — which is why the
# binding is typed in the same change. Codes 50-64 classify each element read into correct / the
# byte-read shape (0) / any other wrong value; controls 20-22 keep the direct read and the `str` dual
# (whose binding must STAY byte-indexed) green on both sides.
# Parent 71ea8df: refused at compile time. This tree: 42.
# Cross-target rows follow from `run`; the non-x86 backends trap on a view read through a pointer,
# exactly as the #451/#456/#483 rows above do (measured aarch64=133, riscv64=133, wasm=134).
run issue484_bound_slice_elem 42
# Issue #502 — `deref(q)` as a WHOLE-`str` OPERAND on an INFERRED pointer compared the POINTER WORD.
# `is_str_operand`'s `deref` case asked a span-valued question (`deref_view_span_cx(…).n != 0`) that an
# inferred `q := ptr(s)` cannot answer — `str` is structural, so no `str` span exists in the source. The
# operand fell to scalar lowering and `==` answered `false` for byte-equal content, while the annotated
# `q : ptr(str) = ptr(s)` answered `true`. Both this site and `view_temp_arg`'s identical span-valued
# `deref` case now ask the fact through `deref_addr_view_ptr_local` (#482/#483). Measured on the frozen
# seed before the change: this fixture answers **60** (probe A, the defect), with vacuity guards 20-28
# green — including 28, which proves probe C's two `"dup"` locals really live at different addresses, so
# a byte compare and a pointer-word compare cannot agree there.
run issue502_deref_inferred_str_operand 42
# Cross-target rows, MEASURED on native x86_64 with a compiler built from this branch — the non-x86
# backends TRAP on a whole-`str` read through a pointer, exactly as the #451/#456/#483/#484 rows do
# (aarch64=133 SIGTRAP, riscv64=133 SIGTRAP, wasm=134 `unreachable`). They are written as ROWS rather
# than as a comment because a row fails if one of these ever answers a NUMBER: a trap is acceptable to
# AGENTS.md ("a trap is acceptable, a wrong value is not"), and only a recorded expectation tells the two
# apart on the next change.
run_a64 issue502_deref_inferred_str_operand 133
run_rv64 issue502_deref_inferred_str_operand 133
run_wat issue502_deref_inferred_str_operand 134
# Issue #506 — `deref(ptr(x)).field` where `x` is a BY-REFERENCE `in out` STRUCT PARAM answered a
# literal ZERO: `Field(Deref(AddrOf(Var)))` matched none of the five deref span resolvers in the
# scalar `Field` case (each peels a different inner node — Var, Deref, Call, Field, Index), so no arm
# claimed the read and `field_slot` fell through to the placeholder `movq $0, %rax`. Clean compile,
# no diagnostic; in the issue's own arithmetic spelling the sum simply came out 40 instead of 101,
# which is the #421/#464 silent class. Memory §4.3 makes `ptr(x)` the address of the place `x`, so
# `deref(ptr(x)).f` IS `x.f`; the fix peels the AddrOf and routes the read onto the SAME pointee arm
# an `ek = 7` pointer local already uses, guarded on the one slot shape whose word really is a
# pointer to the caller's struct (`ek == 2` AND `is_ref` — `bind_param`'s by-reference struct param,
# and no other binding pairs those two). It emits the identical `movq -<slot>(%rbp), %rax` +
# `movq <fi>*8(%rax), %rax` pair that both working neighbours already emit — the direct `x.f` read
# on that param, and `deref(q).f` through a `ptr(Bag)` callee.
# THREE fields with pairwise-distinct values whose sums collide with nothing (11/61/33), so reading
# NOTHING (40), field `a` (51), field `c` (73) and the awaited 101 are four different exits; codes
# 46-49/52-59/62-65 classify every probe into correct / zero / another field / garbage, and controls
# 20-22, 23-25 and 29-31 keep the direct read and the `ptr(Bag)` callee spelling green on BOTH sides.
# The subject is probed FIRST so the non-x86 backends reach their fail-loud trap before any control
# can answer; the `ptr(Bag)` callee control is a pre-existing aarch64 wrong value in its own right
# (measured identically on both sides, #553). The same spelling on a struct LOCAL root is a different
# slot kind needing its own emission and is unchanged here (#554).
# Parent 038e8ea: 62 (= 62 + 0, "the read contributed NOTHING"). This tree: 42.
# Cross-target rows follow from `run`; the non-x86 backends fail loud on this read (measured
# aarch64=133, riscv64=133, wasm=134, before and after).
run issue506_deref_ptr_byref_field 42
# A `next` this desugar cannot call (a GENERIC `next(K : type, …)`, `alloc::hashmap::HashMapIter`)
# must be REFUSED, never walked as a slice: the parent built it and ran the body zero times.
build_reject_has reject_for_generic_iter_next "carries no type arguments"
## Variadic print must resolve indexed values and indexed call arguments to the same concrete
## `print_one__T` instance in the mono pre-pass and the emit pass.
run_x86 variadic_print_index 42
run slice_ptr_elem_deref 42
run slice_ptr_elem_write 42
run slice_ptr_elem_bound_local 42
build_reject_has slice_ptr_elem_deref_generic_reject "Slice(ptr(mut T))"
build_reject_has slice_ptr_elem_write_generic_reject "Slice(ptr(mut T))"
run slice_scalar_native 42
run slice_write_native 42
run float_native 4
run struct_enum_field 42
check_accept struct_enum_field
run struct_enum_value_match 42
run struct_enum_field_mutate 42
run struct_enum_field_return 42
run global_struct_enum_field 42
run match_struct_value 42
run field_agg_extract 42
run global_field_extract 42
run global_annotated_scalar 42
check_accept global_annotated_scalar
run global_annotated_struct 42
check_accept global_annotated_struct
run global_enum_field_write 42
run global_str_field_write 12
run global_nested_struct_read 42
check_accept global_nested_struct_read
run global_nested_struct_write 42
run global_nested_scalar_write 42
run global_deep_nested_read 42
check_accept global_deep_nested_read
run global_deep_nested_write 42
run global_nested_enum_match 42
run global_nested_str_len 42
run global_nested_substruct_write 42
run generic_struct_return 42
run generic_struct_ret_scalar 42
run generic_enum_return 42
## a NULLARY (zero-param) fn returning an enum, consumed by `match` — regression lock for the
## generic-resolution segfault where a nullary call whose name collides with a loaded generic
## (`get` vs `base/alloc`'s generic `get`) mis-resolved and crashed the compiler in mono collection.
run nullary_enum_return 42
## a DIRECT `return <EnumLit with a multi-word payload>` (`E.B(u64, u64)` / `E.B(u64, u64, u64)`) must
## deliver EVERY payload word — regression lock for a silent miscompile that dropped payload words 1..N.
run return_enum_lit_multiword 42
run array_struct_enum_field 42
run enum_match_field_place 42
## issue #396 — an EXPRESSION-form (bare-arm) `match` in TAIL position over an enum PLACE (struct
## field / enum-array element / struct-field array element / array-of-struct element field / mutable
## global field). `emit_return_value` resolved only a plain enum local and a mutable enum GLOBAL, so
## every other place fell into the INTEGER scrutinee path where an enum arm has no literal (`am.lit`
## is 0) and every arm compared against 0 — a SILENT wrong value. The fixture reads the failure twice,
## with its own exit code for each: 51 = no arm matched (the wildcard won), 53 = the FIRST arm won,
## 56 = the no-wildcard `movq $0` fallback. Parent 61ca2c2 exits 51; this tree exits 42.
## `run_x86`: aarch64/riscv64/wat reject an enum-typed scrutinee fail-loud (no enum-match lowering).
run_x86 issue396_tail_match_enum_place 42
## issue #448 — the same tail `match <enum place>` on aarch64/riscv64. Those backends DO dispatch a
## struct local's enum FIELD on its frame words; what was wrong is what the field held. An enum PARAM is
## passed BY REFERENCE (§8 piece 3), so its slot carries a POINTER to the caller's {disc, payload…}
## block, and the struct-literal field store emitted that slot as one scalar word — an ADDRESS where the
## discriminant belongs. Every arm then compared unequal and the WILDCARD won: a clean binary, a normal
## exit, the wrong number, on a shape whose enum-LOCAL spelling is a fail-loud trap. The same one-word
## store dropped every payload word of an enum local wider than one word. Parent 5eb6739 exits 51 on
## aarch64 and riscv64 (the wildcard); this tree exits 42 on x86_64, aarch64 and riscv64 alike. wat had
## no legacy lowering for the shape (issue #449) and trapped; since IR-41 (#1786) the shared IR builds
## `mk`'s struct result too, and wat answers 42.
run_x86 issue448_enum_place_match 42
run_a64 issue448_enum_place_match 42
run_rv64 issue448_enum_place_match 42
run_wat issue448_enum_place_match 42
## issue #448 CONTROL — the spelling the legacy twins could not lower had to STAY fail-loud (133 = 128 +
## SIGTRAP), asserted as the exact status because a wildcard landing in a nonzero arm would satisfy a
## nonzero-exit check. Since IR slice 3n the twins build the enum field from the shared IR and answer the
## program's value, 42 — still an exact status, which no wildcard arm answers.
run_x86 issue448_enum_local_match_loud 42
run_a64 issue448_enum_local_match_loud 42
run_rv64 issue448_enum_local_match_loud 42
run_wat issue448_enum_local_match_loud 42
## issue #461 — the ASSIGNMENT spelling of the same field: `mut h := Holder(t = Tag.Red) ; h.t = v`.
## Here x86_64 itself was wrong, and by a DIFFERENT mechanism from #448: `emit_enum_assign` matched only
## an `EnumLit`, so its wildcard arm emitted NO INSTRUCTION and the store was DROPPED — every later read
## saw the variant the struct literal had written. Nothing was refused and nothing trapped. The fixture
## gives each observable its own code (51 stale / 52 a third variant / 53 no variant / 54 a clobbered
## following field / 65 a lost payload word / 81-84 a broken control), so the number names the half that
## failed rather than just "not 42". Parent bd6f5fc exits 51 on x86_64; this tree exits 42.
run_x86 issue461_enum_field_assign 42
## issue #461 CONTROL — aarch64 and riscv64 have no lowering for the field-ASSIGNMENT shape and must STAY
## fail-loud. 133 is 128 + SIGTRAP, asserted as the EXACT status: a wildcard landing in a nonzero arm
## would satisfy a nonzero-exit check and hide exactly the class this fixture exists to catch. No `run_wat`
## row: wasm answers 53 here because its enum-field READ is issue #449, and a gate row would bless that
## wrong value — the corpus manifest records the wasm column instead.
run_a64 issue461_enum_field_assign 133
run_rv64 issue461_enum_field_assign 133
## issue #465 — the three right-hand sides PR #463 left in the same wildcard: an enum FIELD of another
## struct (`h.t = s.t`), an enum ARRAY ELEMENT (`h.t = xs[0]`) and a BRANCH value
## (`h.t = if c { … } else { … }`, and its `match` spelling). All three reached `emit_enum_assign`'s
## `_ => {}` arm, which emitted NO INSTRUCTION while `emit_local_field_agg_store` reported the store as
## done, so the field kept the struct literal's variant: a clean compile answering stale. The fixture
## gives every observable its own code — 51/55/61/65/69/73/77/85/89/93 stale, …/52/… a third variant,
## …/53/… no variant, …/54/… a clobbered following field, 59/60/97/98/99 a lost PAYLOAD word, 81-84 a
## broken control — so the number names the half that failed. Measured on parent c1bb614, ONE FORM PER
## PROGRAM: 51, 55, 61, 65, 69, 73, 77, 85, 89, 93 (ten distinct stale answers) and 42 on all four
## controls; this tree answers 42 for every one. Whole fixture: parent 51, this tree 42.
run_x86 issue465_enum_field_rhs 42
## issue #465 CONTROL — the non-x86 status, asserted EXACTLY for the same reason the #461 rows are:
## a wildcard that landed in some nonzero arm would satisfy a "non-zero" check and hide the class.
run_a64 issue465_enum_field_rhs 133
run_rv64 issue465_enum_field_rhs 133
## issue #465 RESIDUAL — a mutable-GLOBAL enum right-hand side has no frame slot and no return
## register, so the words writer still has no addressing for it. It is now a LOCATED REJECT instead of
## a dropped store: AGENTS.md's "a trap is acceptable; a wrong value is not". On parent c1bb614 this
## same program BUILDS (rc 0, artifact produced) and answers 1 — the silent stale field. `_has`, not a
## bare `build_reject`: a fail-loud accident elsewhere must not satisfy the row, and the needle appears
## nowhere in the fixture's own text.
build_reject_has issue465_enum_rhs_reject "words are not addressable here"
## issue #462 — a struct field FED BY AN ENUM-RETURNING CALL (`Boxed(p = mk())`). The last row of the
## #448/#461/#465 feed matrix, and the one where the REFERENCE backend was wrong too, so it could not be
## fixed by making the non-x86 backends loud and checking them against x86_64. x86_64's struct-literal
## field loop knows a `StructLit`, an `EnumLit`, a `str`, an aggregate `Var` and an `ArrayLit`; a CALL is
## none of those, so the field fell into the `wsz > 1` ARRAY branch whose `_ => {}` emitted NOTHING —
## the call was never made and the field kept the frame slot's contents. aarch64/riscv64 stored ONE
## return register and REPORTED one word, so the discriminant landed, the payload words were dropped and
## every following field was written one word too early. What pins 42 without a correct reference
## backend is `bound_local`: `e := mk()` then `Boxed(p = e)` already answered right on all three, before
## and after. Codes: 61/71/82/91/101 a wrong field AFTER the enum, 81 a wrong field BEFORE it,
## 52/62/72/83/92/102 the other variant's arm, 53/63/73/84/103 a payload word 0 of 0 (never delivered),
## 54/64/74/85/104 a payload word 0 of some third value, 55/65/86/105 and 56/66/87/106 the same pair for
## payload word 1, 57/67/75/88/93/107 no arm at all, 111/112 a nested literal's mis-placed fields.
## Measured on parent 43093e5: x86_64 52, aarch64 53, riscv64 53. This tree: 42 on all three.
run_x86 issue462_enum_call_field 42
run_a64 issue462_enum_call_field 42
run_rv64 issue462_enum_call_field 42
## issue #462 — the wasm status asserted EXACTLY, not merely "nonzero". It was 134 (the #449 refusal)
## and it is 42 since the sema context fix: `main` here returns 42 ONLY after all seven probes return 0,
## and every distinct wrong outcome has its own code (52/62/72… the other arm won, 53/63/73… payload
## word 0 read 0, 57/67/75… no arm matched), so 42 cannot be reached by accident — it means every
## observable is right on wasm. The trap was not a refusal of this shape on purpose: the function fell
## back to the legacy emitter, which emitted `(unreachable)` for it; with the context reaching the
## literals beneath an already-typed composite the function builds from the shared IR (ir census
## built=1389, was 1388) and emits real code. Measured on the GitHub runner gate for this branch
## (run 40296304262), where `wasm_sweep` is green in the same run.
## #449 is NOT thereby closed: its own fixture `issue449_enum_field_eq` compares an enum FIELD with
## `==`, a by-reference aggregate compare the wasm compare arm still refuses, and it still answers 134
## in that same run — deliberately, because guessing there would be worse. #449 stays open.
run_wat issue462_enum_call_field 42
## issue #462, the POINTER-RELATIVE twin — the same feed into an ARRAY ELEMENT at a RUNTIME index
## (`xs[i] = Boxed(p = mk(), n = 9)`), which goes through `emit_*_store_payload_atptr` instead. aarch64
## answered a silent 31 there (the field after the enum, written one word early) while x86_64 dropped the
## store and matched the wrong arm. Kept in its own file because riscv64 refuses this whole-element write
## for an UNRELATED reason, before and after; folding it in would trap the fixture above at 133 there.
## Parent 43093e5: x86_64 32, aarch64 31. This tree: 42 and 42.
run_x86 issue462_enum_call_elem 42
run_a64 issue462_enum_call_elem 42
## issue #462 CONTROL — riscv64's refusal asserted EXACTLY as 133 (128 + SIGTRAP), unchanged by this
## change, and wasm's 134, so a later widening of either path cannot become an unmeasured emission.
run_rv64 issue462_enum_call_elem 133
run_wat issue462_enum_call_elem 134
## issue #488 — the WASM half of the same feed, which PR #487 left out on the stated grounds that wasm
## "traps per #449". It does not: #449 is the enum-field READ and is loud, while this is the STORE's
## WIDTH, and a program that never reads the enum field back therefore gets a clean exit with a wrong
## answer. `emit_wat_store_payload_at` knew a StructLit, an EnumLit and an ArrayLit; an enum-returning
## CALL yields the i64 BASE ADDRESS of a `{disc, payload…}` block, so it fell to the scalar fallback,
## which stored that POINTER as ONE word and reported one word — every field AFTER the enum field was
## written `enum_max_arity` words too early while its reader still resolved `field_word_offset`. The new
## call arm parks the returned base in the whole-aggregate-copy scratch local and copies the full
## `1 + enum_max_arity` words inline at the field's own offset. EVERY observable is a SCALAR NEIGHBOUR,
## because reading the enum field itself is #449 and would trap the file at 134 and cost it every code:
## 50/61/71/81 the field after read 0, 51/62/72/82 it read the NEXT scalar's sentinel (short by exactly
## one word), 52/63/73/83 it read a payload word, 53/64/74/84 it read the discriminant, 54/65/75/85 some
## third value, 60/70/80 the field BEFORE it, 76/77/86/87 the second trailing scalar, 100/101 a nested
## literal's outer/inner tail, 110-113 the enum-LITERAL control — which answers 42 on the parent and is
## what proves the defect is the store's width and not the read. `wide_call_a` uses the ONE-payload-word
## variant, so a store sized by the CALLED VARIANT's arity instead of `enum_max_arity` cannot pass.
## Measured on parent aa737b1: wasm 50, x86_64 42, aarch64 42, riscv64 42. This tree: 42 on all four.
run_x86 issue488_wasm_enum_call_field 42
run_a64 issue488_wasm_enum_call_field 42
run_rv64 issue488_wasm_enum_call_field 42
run_wat issue488_wasm_enum_call_field 42
## issue #491 — the THIRD distinct defect at that same writer, and the one PR #490's arm deliberately
## left out: the feed is an enum PLACE, a local or a param whose slot already holds the `{disc,
## payload…}` block (`e := mkb()` / `e := Pay.B(5, 6)` / an `e : Pay` param, then `p = e`). #490 matched
## `Expr::Call` only, because a place has no call to make, so a `Var` was still none of the writer's
## known shapes and fell to the scalar fallback: ONE `i64.store` of the place's BLOCK ADDRESS reporting
## ONE word, while every reader still resolved `field_word_offset`. Measured on the parent WAT for
## `Lead(lead = 4, p = e, n = 9)`: 40 bytes reserved, `p` stored at +8, `n` stored at +16, `l.n` loaded
## from +32 — a word nothing wrote. The one query that asks "does this expression deliver an enum by
## ADDRESS" now answers for a place too, reusing `base_enum_type` — the PARAM/LOCAL resolver that
## value-position `match` and #468's `wat_is_agg_place` already use — and gating it on `enum_all_scalar`
## and on NOT being a raw union, whose field reserves `union_words` with no discriminant word (ungated
## that shape regressed from 42 to 63 on wasm, measured). EVERY observable here is a SCALAR NEIGHBOUR,
## because reading the enum field itself is #449 and would trap the file at 134: per shape, "read 0" /
## "read the NEXT scalar's sentinel" / "read a payload word" / "read the discriminant" / "some third
## value" are five different numbers, plus the field BEFORE it and a second trailing scalar. All three
## place spellings are covered, since they resolve through different halves of `base_enum_type`, and the
## `A(u64)` variant sits next to `B(u64, u64)` so a store sized by the HELD variant cannot pass. 120-123
## are the enum-LITERAL control, 42 on both sides. Parent 2abfe57: wasm 50, x86_64 42, aarch64 42,
## riscv64 42; isolated per shape on that parent, wasm answered 50/61/71/81/91/97/105/111/119. This
## tree: 42 on all four.
run_x86 issue491_wasm_enum_place_field 42
run_a64 issue491_wasm_enum_place_field 42
run_rv64 issue491_wasm_enum_place_field 42
run_wat issue491_wasm_enum_place_field 42
## issue #497 — a struct field whose declared type is a RAW UNION was stored with the WRONG WORD
## COUNT on wasm, aarch64 and riscv64, so the scalar field AFTER it read a wrong value with NO trap.
## A DIFFERENT sizer from the enum one above: `field_words` reserves `union_words` — the members
## overlap at OFFSET 0 and there is NO discriminant word — while a union parses into the same kind-3
## decl and the same `EnumLit` an enum does, so every enum-shaped store arm answered YES for one and
## wrote `1 + enum_max_arity` (one word too wide AND one out of place) or fell to a one-word
## pointer/discriminant store. Every observable is a scalar NEIGHBOUR, because reading a union member
## is the already-loud #449-class surface on these three backends (134 / 133) and would trap the file
## above every code. Five feeds (literal, union-returning call, place from a literal init, place from
## a call init, param) at BOTH widths, because a ONE-WORD union field and a one-word pointer store
## agree by coincidence — that coincidence is exactly why the wasm column looked healthy on three of
## the rows. 123-125 are the ENUM controls, 42 on both sides. Parent 240b8ff: x86_64 42 and
## wasm/aarch64/riscv64 46; isolated per shape on that parent, wasm answered
## 46/53/42/42/42/81/86/94/101/108/115/42 and aarch64 and riscv64 both answered
## 46/53/60/67/74/81/86/93/102/109/114/42. This tree: 42 on all four, per shape and combined.
run_x86 issue497_union_field_words 42
run_a64 issue497_union_field_words 42
run_rv64 issue497_union_field_words 42
run_wat issue497_union_field_words 42
## issue #449 — a struct's ENUM-typed field as a COMPARISON operand, no `match` involved. §8 delivers
## an enum BY REFERENCE, so on wasm the field holds a POINTER to the `{disc, payload…}` block exactly
## as an enum parameter does. The wat compare arm's aggregate guard already refuses to `i64.eq` such an
## operand, but it scanned a bare `Var` only and its own note said a FIELD operand "already yields a
## loaded scalar", so `h.t == Tag.Green` compared the field's block against a freshly materialised
## literal block: every arm false, and a struct built from `Tag.Green` reported itself as no variant at
## all. One code per outcome — 51/53/55/57 read a DIFFERENT variant, 52/54/56/58 matched NO variant,
## 42 all four probes right. Parent 8370bd2: x86_64 42, wasmtime 52. This tree: 42 and a 134 trap.
run issue449_enum_field_eq 42
run_wat issue449_enum_field_eq 134
## The CONTROL that keeps the fix honest: the SAME `h.t` read, handed to a `fn(v : Tag)` and dispatched
## inside it, with no comparison anywhere. That shape already answered under wasmtime on the parent and
## must go on answering — a fix that touched the field read or the enum literal instead of the one
## operand classification would have turned this 42 into 61/62 or a trap. 42 on x86_64 AND on wasm.
run issue449_enum_field_control 42
## issue #447 — a NESTED enum place (`o.inner.t`) as a `match` scrutinee. `field_var_scrut` recognised
## only `Field(Var, f)`, so a chain whose base is ITSELF a field never resolved and fell into the
## INTEGER path where an enum pattern arm carries no scalar literal: EVERY arm compared against 0, so
## NO arm matched. That hit all four `match` forms, including the usual workaround — binding the field
## to a local — because `field_read_agg` was depth-1 too and `x := o.inner.t` reserved a SCALAR slot
## whose word 0 (the discriminant) was right, which is exactly why `x == Tag.Green` kept answering.
## Every outcome carries its own code — 50/54/58/60/63/66/69 the FIRST arm won, 51/55/61/64/67/70 the
## wildcard won, 57 the no-wildcard `movq $0` fallback, 52/71 the cumulative word offset was dropped
## and `Outer.lead` was read, 76/79 the first arm over a payload, 77/80 a payload that never moved,
## 82-84 a broken control, 85-90 a dispatch right for one discriminant only. Measured on parent
## 7ed9ffd: builds rc 0 and exits 51 (no arm matched). This tree: 42.
run_x86 issue447_nested_enum_place_match 42
## issue #447 CONTROL — the EXACT non-x86 status, not merely "nonzero": aarch64/riscv64 trap fail-loud
## (SIGTRAP, 133) and wasm aborts (134) for an enum-typed scrutinee, BEFORE and AFTER, because those
## backends have no enum-match lowering at all. A wildcard landing in some nonzero arm would satisfy a
## bare non-zero check and hide the class.
run_a64 issue447_nested_enum_place_match 133
run_rv64 issue447_nested_enum_place_match 133
run_wat issue447_nested_enum_place_match 134
## issue #447 FENCE — the shape this slice deliberately did NOT claim. A struct PARAMETER arrives by
## reference, so `o.inner.t` inside it is a multi-word leaf read through a POINTER, which
## `resolve_nested_ptr_field` refuses out loud. Same located reject on parent 7ed9ffd and on this tree;
## the row exists so a future widening of `word_field_path` cannot silently turn it into an unmeasured
## emission. `_has`, not a bare `build_reject`, and the needle appears nowhere in the fixture's text.
## IR-39 (#1786) lifted it on purpose, measured: the default builds `pick` from the shared IR and answers
## 22 (`Tag.Green`), while `x86-legacy` keeps the located reject (no legacy-x86 fixes, #980).
run_x86 issue447_nested_enum_place_byref_reject 22
legacy_reject_has issue447_nested_enum_place_byref_reject "leaf of a nested field through a pointer"
## #2031: legacy x86_64 refuses, located, `w = f(w)` over a wide (sret) struct result, which handed the
## callee one address as both the hidden result pointer and the argument (it answered 9 for 42).
legacy_reject_has issue2031_sret_dst_arg_alias "into a local it also takes as an argument"
run_wat issue449_enum_field_control 42
## issue #472 — a GENERIC OVERLOAD SET shared ONE linker symbol, because the instance label
## `<module>__<fn>__<typetag>` is built from the TYPE ARGUMENTS ALONE and the value parameters take no
## part in it. Modules §6.7 requires linker-symbol uniqueness. ARITY decided which face the defect
## wore, and both are asserted here as separate rows so neither can hide the other:
##  * SAME arity — `generic_decl_of` answered BOTH call sites with the last-declared match, ONE body
##    was emitted, and `pick(u64, A(…))` ran the `B` body: a clean compile with a wrong value.
##    Parent e05d549: builds rc=0, exits 10. This tree: 42.
##  * DIFFERENT arity — each call site picked its own decl, BOTH bodies were emitted under one
##    `.globl`, and `as` refused the file. Parent e05d549: build rc=13. This tree: 42.
## x86_64 rows: the three cross backends resolve a generic callee by NAME alone (`generic_gi`, last
## match) and label the instance with no signature, so they cannot separate two overloads. On the
## parent aarch64/riscv64 emitted duplicate labels and wasm answered 10 SILENTLY; a generic overload
## set is now outside `lower_layout::gen_call_ok`'s shape fence, so all three fail loudly. Making
## them CORRECT is a separate unit — they refuse an ordinary NON-generic overload set too.
run_x86 issue472_generic_overload_same_arity 42
run_x86 issue472_generic_overload_arity_split 42
## …and the LIVE trigger the issue was raised from (its criterion 5): `alloc::hashmap`'s two `iter`
## overloads of Stdlib appendix §2.4 — the map entry point and the protocol identity — used at the
## SAME `(K, V)` in one program. Parent e05d549: build rc=13, `as` reported a duplicate
## `alloc__hashmap__iter__u64__u64`. This tree: 42. The BARE spelling keeps this independent of the
## `pub` markers under discussion in #404.
run_x86 issue472_hashmap_iter_overloads 42
## issue #476 — a generic call with FOUR comptime type parameters. The monomorphization machinery
## carries THREE type arguments (`lower_layout::gen_tparam_count_supported`: `LCtx`'s gp/gp2/gp3, the
## instance record's ts/ts2/ts3, `tparam_idx`/`idx2`/`idx3`, `emit_generic_label`'s three tags and
## `emit_call_args`'s three erase positions). x86_64 had no fence there, so the fourth type argument
## stayed in the runtime argument list: a type NAME was evaluated as a variable, its unwritten frame
## slot was passed as value argument 0, and every real value argument moved down one place. Parent
## 2abfe57 on x86_64: `pick4(u64,u64,u64,u64,42)` builds rc=0 and exits **0** where 42 was due — the
## silent class. The other three backends already refused the identical shape through `gen_call_ok`
## (parent: aarch64 `ld` undefined reference, riscv64 SIGTRAP 133, wasm `wat2wasm` rejects the
## module), so x86_64 was the ONLY wrong backend and the refusal makes all four agree.
##
## Four rows, and the arities are MEASURED rather than assumed: 3 is correct, 4 is the first bad one.
##  * the arity-3 CONTROL, one below the threshold, with a distinct exit code per failure mode so a
##    shifted argument list cannot be confused with a zero or with any other wrong value;
##  * arity 4 in VALUE position (the shape the issue reports);
##  * arity 5, one above the threshold — the boundary is a floor, not one special case;
##  * arity 4 in STATEMENT position with a NON-leading fourth type parameter — the other of the two
##    places `src/lower.al` emits a generic call. Parent 2abfe57 built it rc=0 and it exited 42 by
##    luck (the shifted argument was never read), so a value-only fixture would have called this site
##    healthy. A `declared but never called` four-type-parameter generic still builds: the fence is a
##    CALL fence, exactly like `gen_call_ok`.
run issue476_generic_tparam3_ok 42
build_reject_has issue476_generic_tparam4_reject "more than three comptime type parameters"
build_reject_has issue476_generic_tparam5_reject "more than three comptime type parameters"
build_reject_has issue476_generic_tparam4_stmt_reject "more than three comptime type parameters"
run tuple_enum_component 42
run nested_enum_struct_enum 42
run enum_array_struct_payload 42
run_x86 issue254_enum_struct_field_array 42
build_reject_has issue254_pointer_probe "indexing a struct array FIELD through a non-local root"
build_reject_has issue254_packed_probe "matching an enum element of a packed/byte-layout struct array field"
run nested_tuple_bracket 42
run nested_tuple_dot 42
run array_enum_match 42
run for_over_array 42
run fixed_array_len 42
## Types §6.4 / Control-Flow §5.4 — `.len` of a FIXED-ARRAY STRUCT FIELD (`r.u.len`, `u : [u64; 3]`)
## is the declared `N`. #936: x86_64 answered 0 (the fold was gated on the slot-reading
## `fixed_arr_len`, which sees only a `Var` base) while `r.u[i]` read the right element — a SILENT
## WRONG VALUE, and a backend disagreement: aarch64/riscv64/wasm already answered 3.
run fixed_array_field_len 42
## Types §6.4 + Memory §5.9 — copying a FIXED array by value moves the WHOLE `N`-element block.
## #937: x86_64 reserved the destination as ONE scalar word and stored ONE word, so its element
## addresses ran up into the source's frame block and `ys[i]` answered `xs[i-1]` — c1d gave **12**
## where `[5,7,9]` owes 16 and c1c gave **5** after `xs[1] = 1`; the reassignment form `dst = wr`
## was wrong the same way. aarch64/riscv64/wasm already answered 42, so the backends disagreed on
## one source (I11). The AGGREGATE- and BYTE-element rows of the same rule are x86_64-only today:
## aarch64/riscv64 trap (`run/133`, the #1191 by-value-aggregate stub, measured unchanged by this
## fix) while wasm answers 42 — so the row stays `run_x86` until #1191 closes.
run fixed_array_copy_local 42
run_x86 fixed_array_copy_local_wide 42
## Grammar §2/§3: newline is an array item separator, not only a source whitespace byte.
run array_literal_newline_separator 42
## Types §6.4 — `size([T; N])` ARRAY-TYPE literal as a comptime builtin argument (direct + UFCS,
## fill + comma form, scalar + declared-struct elements, `[T; 0]`/`[]` → 0): folds to `N × stride(T)`.
## Was an unbound-name check reject + a silent-wrong 8 for `[Rec; 2].size()`. Also the bare SCALAR
## type-name form `size(u64)`/`align(u64)` (a type arg, not an unbound value).
run size_array_type 42
run_x86 p1_bytes_zero_u8_local 42
check_build_located reject_p1_bytes_zero_u8_index 6 "invalid"
emit_reject_has wat reject_p1_bytes_zero_u8_index "invalid at line"
emit_reject_has aarch64 reject_p1_bytes_zero_u8_index "invalid at line"
emit_reject_has riscv64 reject_p1_bytes_zero_u8_index "invalid at line"
check_build_located reject_p1_bytes_zero_u8_index_assign 4 "invalid"
emit_reject_has wat reject_p1_bytes_zero_u8_index_assign "invalid at line"
emit_reject_has aarch64 reject_p1_bytes_zero_u8_index_assign "invalid at line"
emit_reject_has riscv64 reject_p1_bytes_zero_u8_index_assign "invalid at line"
check_build_located reject_p1_fixed_u64_index_assign 4 "invalid"
emit_reject_has wat reject_p1_fixed_u64_index_assign "invalid at line"
emit_reject_has aarch64 reject_p1_fixed_u64_index_assign "invalid at line"
emit_reject_has riscv64 reject_p1_fixed_u64_index_assign "invalid at line"
check_build_located reject_p1_struct_index_field_assign 5 "invalid"
emit_reject_has wat reject_p1_struct_index_field_assign "invalid at line"
emit_reject_has aarch64 reject_p1_struct_index_field_assign "invalid at line"
emit_reject_has riscv64 reject_p1_struct_index_field_assign "invalid at line"
## `alatyr run` reported a SIGNAL-terminated program as exit 0 (an unconditional WEXITSTATUS), so a trapping
## program looked like a clean success from the user-facing command. Covers SIGILL (132) and SIGFPE (136); a
## normal exit still reports its real status (every other `run …` line here proves that).
run_cli_trap checked_add_ovf 132
run_cli_trap checked_div_zero 132
run_cli_trap require_trap 132
run_cli_args cli_run_args 42
run_cli_args_sized issue346_args_65k 65000 c 42
run_cli_args_sized issue346_args_long 70000 x 42 tail
run_env_sized issue348_env_long 70000 A 42
## Issue #348 residual — the 32 KiB defect measured AT its boundary rather than only far past it.
## `ALATYR_ENV_PROBE` is 16 bytes, so the process image is `16 + 1 + value + 1`: 32750 makes it exactly
## 32768 (the last size the old one-shot read got right) and 32751 makes it 32769 (the first size it got
## wrong, answering `None` for a present variable). One byte apart, one on each side.
run_env_sized issue348_env_at_image_cap 32750 A 42
run_env_sized issue348_env_past_image_cap 32751 A 42
## The same lookup matrix twice: with nothing in front of the entries, and with ~40 KB of generated
## filler in front of them, so every entry starts past the old 32 KiB read. The second row is the SMALL
## value the old cap also lost — the entry was whole in the process image and still invisible.
run_env_entries issue348_env_lookup_matrix 0 0 42 "ALATYR_ENV_PROBE=probe-value" "ALATYR_ENV_EQ=a=b=c" "ALATYR_ENV_EMPTY=" "ALATYR_ENV_TAIL=tail-value"
run_env_entries issue348_env_lookup_matrix 40 1000 42 "ALATYR_ENV_PROBE=probe-value" "ALATYR_ENV_EQ=a=b=c" "ALATYR_ENV_EMPTY=" "ALATYR_ENV_TAIL=tail-value"
## The boundary the fix MOVED: `env` is now bounded by the caller's allocator, not by a fixed cap, and
## crossing THAT bound must stay loud. A 4096-byte arena with the variable present aborts with the
## allocator diagnostic; answering `None` there would be the same wrong value in a new place.
run_env_loud issue348_env_small_arena 1 "allocator out of memory"
run_x86 os_arena_result 42
run size_type_arg 42
## Types §7 — a `[T]`/`str` VIEW is its two-word pointer+length pair wherever it appears, so `size(str)`,
## `str.size()` and `size(Slice(T))` are 16 on a 64-bit target and `size([str;2])` is 32. They used to answer
## 8 while a `str` FIELD already occupied 16 — the same wrong size that made the stdlib containers stride by
## one word. `size(Option(u64))` is 16 for the same reason; the `Option(ptr(T))` niche stays folded at 8.
run view_size_pair 42
## Grammar §130 line 287 / OP-2 — the EIGHT compound-assignment glyphs. Four of them (`%= &= |= ^=`)
## lexed as two tokens, matched no statement head, fell to the trailing-return-expression path, and the
## STORE WAS SILENTLY DROPPED with a clean compile: `x = 100; x &= 58` returned 100, and `check` exited 0
## (I11 — a wrong value is the only forbidden outcome). Beyond the four missing operators, every place
## form except a bare name and `name.field` required the plain `=` token in its lookahead, so ALL eight
## operators dropped their store on `a[i]`, `deref(p)`, `t.0`, `o.i.v` and `a[0].f`.
## `check_accept` matters as much as `run` here: the frozen seed COMPILED these programs, so a fixture
## that only ran would not show the shape of the defect — the compile was never the failure.
run compound_assign_silent_drop 42
check_accept compound_assign_silent_drop
## Eight operators on a name and on `name.field`, with operands 100 and 7 chosen so the results are
## PAIRWISE DISTINCT (107 93 700 14 2 4 103 99) — a substituted operator cannot pass another's check.
run compound_assign_bitwise 42
check_accept compound_assign_bitwise
run compound_assign_place 42
check_accept compound_assign_place
## x86_64-only BY MEASUREMENT, and not because of compound assignment: the fixture header records the
## plain-`=` control for each place, which traps on exactly the same backends. It adds 1 to each sweep's
## `trap` count, never to `wrong`.
run compound_assign_place_deep 42
check_accept compound_assign_place_deep
## The desugar reads the place by CLONING it, which is only equivalent for a re-readable place. A place
## holding a call (`a[f()] += 1`) would evaluate `f` twice where Memory §1 says once — measured: the
## textual rewrite calls `f` twice, and the seed called it once but dropped the store. So the whitelist
## rejects an unknown place shape rather than silently double-evaluating: a trap, not a wrong value.
build_reject_has reject_compound_place_call "compound assignment needs a re-readable place"
check_reject reject_compound_place_call
## `Stmt.Assign` does not distinguish a binding `x := v` from a store `x = v` — that fact is recovered by
## SCANNING THE SOURCE off the end of the name span, and there were THREE private copies of the scan listing
## 4, 5 and 4 of the eight glyphs. So `%= &= |= ^=` read as a FRESH binding: sema re-pushed the name as a new
## non-`mut` local, which rejected the next `=`/`+=` on it (a valid program refused) and ACCEPTED a compound
## write to an immutable binding; `fmt` re-emitted `x &= 58` as the declaration `x := x & 58`, rewriting the
## user's source. Now one predicate, `ast::compound_assign_op_at`, shared by every consumer.
## The seam is asserted in BOTH orders — new operator after old and old after new — because a fixture using
## only the new members passes while the seam is broken.
run compound_assign_reassign 42
check_accept compound_assign_reassign
## One file per operator, not one file with eight writes: the checker reports only the FIRST diagnostic, so a
## combined fixture would be rejected by its first line and prove nothing about the other seven. The
## dedicated diagnostic needle pins each reject to line 15.
build_reject_has reject_compound_immut_add "check: immutable binding at line 15"
check_reject reject_compound_immut_add
build_reject_has reject_compound_immut_sub "check: immutable binding at line 15"
check_reject reject_compound_immut_sub
build_reject_has reject_compound_immut_mul "check: immutable binding at line 15"
check_reject reject_compound_immut_mul
build_reject_has reject_compound_immut_div "check: immutable binding at line 15"
check_reject reject_compound_immut_div
build_reject_has reject_compound_immut_rem "check: immutable binding at line 15"
check_reject reject_compound_immut_rem
build_reject_has reject_compound_immut_and "check: immutable binding at line 15"
check_reject reject_compound_immut_and
build_reject_has reject_compound_immut_or "check: immutable binding at line 15"
check_reject reject_compound_immut_or
build_reject_has reject_compound_immut_xor "check: immutable binding at line 15"
check_reject reject_compound_immut_xor
## All eight spellings must survive verbatim, plus a bare `m - 50` that must NOT be read as `m -= 50`.
## The needles are checked against the fixture BODY: fmt preserves the header verbatim, so an explanatory
## header spelling out `f &= 58` would let every needle match its own documentation and pass unfixed.
run fmt_compound_assign_ops 42
check_accept fmt_compound_assign_ops
fmt_test_has_all fmt_compound_assign_ops 42 "a += 7" "a -= 7" "a *= 7" "a /= 7" "e %= 51" \
    "f &= 58" "g |= 51" "h ^= 51" "k &= 58" "m - 50" \
    "boundary512 += 1" "boundary513 += 1" \
    "long_add += 1" "long_sub -= 1" "long_mul *= 3" "long_div /= 2" \
    "long_rem %= 3" "long_and &= 3" "long_or |= 1" "long_xor ^= 3" \
    "plain343 = 2" "fresh343 := 5" "cmp343 == 2" "GMOD343 += 1" \
    "xs343 : [Row; 2]" "idle343 : u64"
## The FIELD place, which the bare-name lane deliberately left alone: `Stmt::FieldAssign` carried no
## compound-spelling probe at all, so `s.v &= 7` was re-emitted expanded as `s.v = s.v & 7` — for all eight
## glyphs, including the four that always parsed. Behaviour-identical (a `name.field` place has no side
## effect to re-run) but still a rewrite of what the author wrote. Operands 100 and 7 make the eight results
## pairwise distinct (107 93 700 14 2 4 103 99) and each is checked before the next, so a formatted program
## cannot hide a substituted operator behind the final value.
run fmt_compound_assign_field 42
check_accept fmt_compound_assign_field
fmt_test_has_all fmt_compound_assign_field 42 "a.v += 7" "b.v -= 7" "c.v *= 7" "d.v /= 7" \
    "e.v %= 7" "f.v &= 7" "g.v |= 7" "h.v ^= 7"
## A file whose token stream ends INSIDE an unclosed group is a located reject, not a silent accept. Every
## construct's terminator loop stops on the synthetic EOF as well as on its own closer (so a past-end peek
## cannot fault), which meant the loop waiting for `)`/`}`/`]` reached EOF, stopped as if the group had
## closed, and handed back a well-formed-looking decl: a truncated file BUILT and ran, and the mid-file case
## was quieter still — `check` returned 0 on a file whose `main` had vanished. `build_reject_has`, not a bare
## `build_reject`: the mid-file shape already exited non-zero before the fix, with a raw `ld` diagnostic
## about the missing symbol, so a non-zero exit proves nothing here.
build_reject_has reject_trunc_fn_params_body "ends inside an unclosed"
build_reject_has reject_trunc_fn_body "ends inside an unclosed"
build_reject_has reject_trunc_fn_params "ends inside an unclosed"
build_reject_has reject_trunc_struct_body "ends inside an unclosed"
build_reject_has reject_trunc_enum_body "ends inside an unclosed"
build_reject_has reject_trunc_midfile "ends inside an unclosed"
check_reject reject_trunc_fn_params_body
check_reject reject_trunc_midfile
## The other direction: the check must not OVER-reject. Both of these are legitimately unusual files that
## compiled before and must keep compiling — the residual-depth count is over tokens, so a brace inside a
## literal or a comment cannot perturb it.
run trailing_no_final_newline 42
run trailing_comment_no_newline 42
## The BALANCED truncation class — a construct whose continuation is mandatory ran out of input while the
## delimiters stayed balanced, so the residual-depth check above cannot see it. Enumerated over the grammar
## rather than guessed: 20 shapes, in both tail and mid-file position. Sixteen of them SEGV'd (rc 139, no
## message, no position) and they were ONE defect — `p_factor` matched no branch on the synthetic EOF token,
## fell through to its parenthesized-expression tail, stepped the cursor past the end and re-entered itself
## through `p_or` until the stack died. Four others were SILENT ACCEPTS: `f := fn`, `f := fn() ->`,
## `x := rt::` and `x := y.` each built with rc 0 and ran to 42, the truncated declaration simply vanishing —
## the forbidden outcome under I11, because the program that runs is not the program that was written.
## `build_reject_has`, never a bare `build_reject`: three quarters of these already exited non-zero (139 from
## the crash, or 14 from `ld` when a mid-file truncation ate `main`), so a non-zero exit proves nothing.
build_reject_has reject_trunc_bind_no_value        "input ends where a VALUE was required"
build_reject_has reject_trunc_binop_no_operand     "input ends where a VALUE was required"
build_reject_has reject_trunc_annot_no_value       "input ends where a VALUE was required"
build_reject_has reject_trunc_arrow_no_ret_type    "must be followed by a RETURN TYPE"
build_reject_has reject_trunc_fn_no_params         "must be followed by a PARAMETER LIST"
build_reject_has reject_trunc_fn_no_body           "must be followed by a braced BODY"
build_reject_has reject_trunc_path_no_segment      "must be followed by a path SEGMENT name"
build_reject_has reject_trunc_field_no_name        "must be followed by a FIELD, variant or tuple-element name"
## The mid-file variants are the quiet half of the class: the truncation ate the `main` that followed it, so
## the failure surfaced as `ld: undefined reference` with `check` returning 0 — indistinguishable from an
## empty file. `match` mid-file was the extreme: build 14, check 0.
build_reject_has reject_trunc_midfile_fn_no_body   "must be followed by a braced BODY"
build_reject_has reject_trunc_midfile_match_no_arms "must be followed by a braced arm list"
build_reject_has reject_trunc_midfile_if_no_branch "must be followed by a braced branch"
check_reject reject_trunc_bind_no_value
check_reject reject_trunc_arrow_no_ret_type
check_reject reject_trunc_midfile_fn_no_body
check_reject reject_trunc_midfile_match_no_arms
## The other direction, and it is not decoration: nine new guards in the parser are nine chances to reject a
## legitimate program. `x := rt::vec_len` (a module-member alias) and a named lambda both look like the
## truncated forms up to their last token and must keep compiling.
## An `if / else if / else` chain in VALUE position. `if_is_stmt_form` peeked for a statement head only
## inside the FIRST branch's body, so a chain whose first branch was a bare CALL and whose later branches
## were assignments fell through to "an `if` followed only by `}`/EOF is a tail value-if". `p_or` then read
## the statement branches as values and its blind `pc.idx + 1` skips stepped over the `=` signs, drifting
## the cursor out of the function — the error surfaced about fourteen lines later at the next top-level
## looking line, which is why one site in `src/lower/assign.al` was written as flag-guarded `if`s instead.
## Two of these shapes did not fail at all: they COMPILED CLEAN AND RETURNED THE WRONG VALUE (66 and 62
## where 42 is correct) — measured, not inferred, and an I11 violation this file had recorded as merely
## loud. Each fixture drives every arm of its chain with a distinct return code, so a misparse that takes
## the wrong branch cannot pass by arriving at the right final value.
run elseif_chain_tail_of_arm 42
run if_chain_nested_else_tail 42
run elseif_chain_value_form 42
## x86_64 only, and not because of the chain: a statement `match` over integer literals already traps on
## the three cross backends without any chain in it — confirmed identical on the base compiler.
run_x86 if_chain_tail_in_match_arm 42
## `build_reject_has`, not a bare `build_reject`: on the pre-fix compiler this fixture also failed, but for
## the WRONG reason (the desync), so a non-zero exit proved nothing about the diagnostic. The needle pins
## both the fault and its LINE — the chain here is a value-if whose branches produce no value, so the
## function that promises a `u64` does not deliver one, and the reject belongs at the construct.
build_reject_has reject_if_chain_tail_needs_value "check: invalid at line 7 in reject_if_chain_tail_needs_value"
run trunc_guard_portable_forms 42
run_x86 trunc_guard_signature_forms 42
run_x86 trunc_guard_bodyless_decls 42
## Every reject_* fixture used to record "accepted" in three of its four columns, and the binaries built
## from them ran to a normal exit under 128 on aarch64/riscv64 — a64_sweep's one forbidden verdict, which the
## sweeps cannot see because they iterate only the `^run ` lines below. 163 of 226 tracked reject fixtures
## flipped from "emitted with exit 0" to "rejected, nothing emitted" when the check pass landed; all 630 `run`
## fixtures still emit on all three surfaces, and every newly-rejected program was already rejected by
## `alatyr check`. Three surfaces per fixture, because one passing surface would hide the other two.
emit_reject_has wat     reject_emit_surface_type_mismatch  "alatyr: check: type mismatch at line 16 in reject_emit_surface_type_mismatch"
emit_reject_has aarch64 reject_emit_surface_type_mismatch  "alatyr: check: type mismatch at line 16 in reject_emit_surface_type_mismatch"
emit_reject_has riscv64 reject_emit_surface_type_mismatch  "alatyr: check: type mismatch at line 16 in reject_emit_surface_type_mismatch"
emit_reject_has wat     reject_emit_surface_unbound_name   "alatyr: check: unbound name at line 11 in reject_emit_surface_unbound_name"
emit_reject_has aarch64 reject_emit_surface_unbound_name   "alatyr: check: unbound name at line 11 in reject_emit_surface_unbound_name"
emit_reject_has riscv64 reject_emit_surface_unbound_name   "alatyr: check: unbound name at line 11 in reject_emit_surface_unbound_name"
emit_reject_has wat     reject_emit_surface_duplicate_name "alatyr: check: duplicate name at line 12 in reject_emit_surface_duplicate_name"
emit_reject_has aarch64 reject_emit_surface_duplicate_name "alatyr: check: duplicate name at line 12 in reject_emit_surface_duplicate_name"
emit_reject_has riscv64 reject_emit_surface_duplicate_name "alatyr: check: duplicate name at line 12 in reject_emit_surface_duplicate_name"
## `parser::parse_program` returns `Result(usize, ParseErr)`, and the LOCATION was never in that value —
## `ParseErr` is `Expected(u8)`/`Eof`, nothing more. The position lives in the `PC` the failed parse leaves
## behind, and `check_files` was the single caller that read it back. The other nine sites printed a bare
## `selfhost: parse error`: measured, `-o` and `fmt` were unlocated (the three emit surfaces only looked
## located because a check pass runs ahead of them). Proof the old text was one shared string for every
## source: both pre-existing parse fixtures hashed their stderr to sha256("selfhost: parse error"), and now
## each names its own file and line. The needle asserts the LOCATION, so a regression that keeps the reject
## and drops the position fails here — a bare `build_reject` could not tell the two apart.
## Note the exit codes differ BY PATH and that is pre-existing: 1 on build/fmt, 9 under check and the three
## emit surfaces. So `check_reject` (which demands 1) cannot be used on a parse fixture.
build_reject_has reject_parse_tail_located "at line 21 in reject_parse_tail_located"
build_reject_has reject_parse_located "at line 3 in reject_parse_located"
build_reject_has reject_parse_expected_assign "at line 7 in reject_parse_expected_assign"
## These four pass on the pre-fix compiler too — they are regression locks, not proofs of this fix (the
## three lines above are the ones that failed first). Registered because the emit surfaces are exactly where
## a future refactor would quietly drop the pre-pass and start emitting for an unparseable program.
emit_reject_has wat     reject_parse_tail_located "at line 21 in reject_parse_tail_located"
emit_reject_has aarch64 reject_parse_tail_located "at line 21 in reject_parse_tail_located"
emit_reject_has riscv64 reject_parse_tail_located "at line 21 in reject_parse_tail_located"
## CLAYOUT S3(a): a standard-byte-layout struct holding a nested aggregate field. `standard_byte_...` is
## the win (42 on all four backends; the base rejected on x86 and TRAPPED on the other three). The `packed`
## fixture is the gate for the regression the first attempt introduced — it read `o.inner.a` as `data[1]` on
## the three cross backends where the base was CORRECT, so a tier this slice does not claim got claimed.
run standard_byte_aggregate_field 42
run standard_byte_packed_root_nested 42
## The control: a word-layout struct passed by value must keep working, which is what caught an over-wide
## fence during the rework — the by-value param is not broken in general, only when the struct carries an
## aggregate field.
run word_layout_struct_by_value_control 42
## S3(b): the fence above these is GONE, and this is what replaced it. A nested child with a SUB-WORD field
## used to be built two different ways — x86's word constructor versus the cross backends' byte-precise
## recursion — so no single offset was right on all four and x86 answered 0 where the others answered 22.
## One shared byte-precise whole-value writer now serves all four: base was reject/133/133/134, and these
## are 42 on every backend. Bare `run` lines deliberately — that is what feeds the three cross sweeps, and
## a shape that works on x86 alone is exactly what this stage exists to stop shipping.
run standard_byte_subword_child 42
run standard_byte_subword_child_widths 42
run standard_byte_child_byte_array 42
## S3(c): the COPIER, and it is deliberately not a memcpy. One decision — `std_copy_kind` — answers for all
## four backends: copy the byte IMAGE verbatim when the destination is byte tier, or GATHER each scalar leaf
## from its §6.1 byte to its destination word (sign-extended per field width) when the destination is word
## tier. Word-granular children are not routed through it at all, which is why the GAS delta is empty rather
## than merely equivalent. Bare `run` lines — these feed the three cross sweeps.
run standard_byte_subword_child_copy 42
run standard_byte_whole_copy 42
run standard_byte_child_byte_array_copy 42
## S3(d): the byte-precise array-element tier now uses one stride oracle (`layout_elem_stride_bytes`,
## §6.4: size rounded up to align) and one domain predicate on all four backends. Every composed place
## still goes through S3(b)'s `layout_field_offset_bytes`; the two focused fixtures exercise dynamic outer
## indices, whole-element assignment, nested scalar fields, and a byte-array child without relying on stale
## artifacts.
## Bare `run` rows feed the three cross sweeps as well as x86, so a backend that regresses to the old
## wrong-value path is visible instead of being hidden behind the former emitter fence.
run_x86 standard_byte_array_elem 42
run_x86 standard_byte_array_elem_widths 42
run_x86 standard_byte_array_elem_copy 42
run_x86 standard_byte_array_elem_word_child 42
## The fixture that falsifies a WRONG STRIDE, and it exists because the value checks could not: with the
## stride mutated back to `estride * 8` (16 where 10 is right) every value comparison still returned 42 —
## 16 > 10, so nothing aliases and the writes and reads agree on the same wrong number. Only the ADDRESS
## falsifies it, so this one asserts `ptr(u[1]) - ptr(u[0]) == 10`, `size(Un) == 10`, `size([Un;3]) == 30`.
run_x86 standard_byte_array_elem_unaligned 42
## The word-granular control, portable, so it does feed the cross sweeps.
run standard_byte_array_elem_control 42
## New all-four seam fixtures: both are intentionally value-checked inside the program, with failure
## returns below 126. The former cross-backend reject fixture is now a positive regression row too: its
## word-granular nested child exercises the same byte-array-to-child offset seam.
run standard_byte_array_elem_dynamic 42
run standard_byte_array_elem_dynamic_control 42
run reject_standard_byte_array_elem_field 42
## Issue #170: direct scalar standard-byte struct arrays use the shared byte stride for both
## construction and indexed places on x86_64. AArch64/RISC-V already match; WAT remains explicitly
## fail-loud because its array-literal writer has not joined this slice yet.
run_x86 issue170_array_stride 42
run_a64 issue170_array_stride 42
run_rv64 issue170_array_stride 42
run_wat issue170_array_stride 134
## Issue #215: the bounded local [[u8;2];2] / [[u64;2];2] shape is rejected
## before emission because its nested lowering is not yet safe. Assert the same
## located diagnostic on check, x86 build, and every emit-to-stdout backend.
check_build_located issue215_local_multidim_array_u8 6 "local [[u8; 2]; 2] or [[u64; 2]; 2]"
emit_reject_has wat issue215_local_multidim_array_u8 "local [[u8; 2]; 2] or [[u64; 2]; 2]"
emit_reject_has aarch64 issue215_local_multidim_array_u8 "local [[u8; 2]; 2] or [[u64; 2]; 2]"
emit_reject_has riscv64 issue215_local_multidim_array_u8 "local [[u8; 2]; 2] or [[u64; 2]; 2]"
check_build_located issue215_local_multidim_array_u64 6 "local [[u8; 2]; 2] or [[u64; 2]; 2]"
emit_reject_has wat issue215_local_multidim_array_u64 "local [[u8; 2]; 2] or [[u64; 2]; 2]"
emit_reject_has aarch64 issue215_local_multidim_array_u64 "local [[u8; 2]; 2] or [[u64; 2]; 2]"
emit_reject_has riscv64 issue215_local_multidim_array_u64 "local [[u8; 2]; 2] or [[u64; 2]; 2]"
run issue215_local_array_1d_control 42
run_a64 issue215_local_array_1d_control 42
run_rv64 issue215_local_array_1d_control 42
run_wat issue215_local_array_1d_control 42
## Issue #324: direct nested fixed-array parameters are rejected before their corrupted ABI reaches a
## backend; the helper also keeps the existing x86 one-dimensional parameter control green.
issue324_nested_array_param_test
check_build_located reject_standard_byte_param 17 "check: invalid"
check_build_located reject_standard_byte_field_by_value 22 "check: invalid"
check_build_located reject_standard_byte_nested_field_addr 19 "check: invalid"
check_build_located reject_ptr_into_inner_field_write 21 "check: invalid"
## Wider than the byte tier and NOT a new defect: measured on the previous main, a plain WORD-layout
## `struct { pad : u64, inner : Inner }` reported `ptr(o.inner.x) == ptr(o.inner.y)` — one address for two
## distinct fields, exit 7 — and lost a store through `ptr(mut o.inner)` entirely, exit 20. Both were silent
## wrong values; `ptr(o.inner.x)` had fallen to `pushq $0` and the store went over the saved frame pointer.
check_build_located reject_word_layout_nested_field_addr 15 "check: invalid"
check_build_located reject_word_layout_ptr_field_write 20 "check: invalid"
## The six active S3(a) fences now reject identically through `check` and `build`, with a located diagnostic.
## The remaining historical S3(c/d) array-element rows stay build-only cross-backend fences and are kept
## separate above; their check/build parity is a later scope.
## CLAYOUT S2 — the two folds that were silently WRONG, and the guard that disagreed with them.
## `size((u64, u8))` answered 8: a mixed tuple was sized as if the u8 cost nothing, so standard product
## padding (u64 at 0, u8 at 8, tail to 8 = 16 bytes) was simply absent. And `when size(T) <= 2` did not
## share the layout tier `size(...)` uses, so a declaration guard and an expression disagreed about the
## same type. Measured on the frozen seed: both fixtures returned 1.
run tuple_mixed_size 42
run when_layout_tier 42
run_x86 when_size_boundary_24 42
## `size(Option(bool))` must REJECT until the real `@niche` lever lands (S6), not fold to the ordinary
## one-word fallback. Registered with the diagnostic needle, not a bare `build_reject`: on the pre-fix
## compiler this same fixture already failed — as "unbound name", an unrelated reason — so a plain
## reject assertion would have passed before the fix and proved nothing.
check_reject_has reject_option_bool_size "at line 4"
build_reject_has reject_option_bool_size "at line 4"
emit_reject_has wat reject_option_bool_size "at line 4"
emit_reject_has aarch64 reject_option_bool_size "at line 4"
emit_reject_has riscv64 reject_option_bool_size "at line 4"
run for_over_nonvar 42
run for_over_bytes 42
run for_over_struct_array 42
run match_comma_arms 42
## #1528 (SYN-8): a comma after an arm is a Parse diagnostic at that comma, after an expression arm, a
## block arm (it drew an unrelated refusal, #1298) and the last arm.
check_build_located reject_arm_comma_expr 5 "NOT AN ARM SEPARATOR"
check_build_located reject_arm_comma_block 7 "NOT AN ARM SEPARATOR"
check_build_located reject_arm_comma_last 4 "NOT AN ARM SEPARATOR"
run continue_stmt 42
## loop-as-expression `break <expr>` (§7.2) + labeled `break name` / `continue name` (§2.1/§7.1):
## a value-yielding loop, a break-value from inside a conditional, two same-type break exits, a labeled
## `break outer` exiting BOTH nested loops, and a labeled `continue top` re-iterating the outer while.
run loop_expr_labels 42
## §7.2 break-value TYPE CONSISTENCY (spec: "break-values of incompatible type are ill-formed"): the
## loop's type is the common type of its reachable break-with-value exits, so a KNOWN-incompatible pair
## (`break 1` + `break "abc"`; `break 1` + `break true`) is a located CHECK reject. Same-type exits and
## a bare `break` (diverging, no constraint) stay ACCEPTED. check-only reject/accept (the array-surface
## gaps stay separate); guard tests assert the check parity both ways.
check_reject reject_break_value_mixed
check_reject reject_break_value_int_bool
check_reject reject_break_value_var_mixed
check_reject reject_break_inferred_conflict_site
check_reject reject_break_inferred_conflict_nested_if
check_reject reject_break_inferred_conflict_nested_loop
build_reject reject_break_value_mixed
build_reject reject_break_value_int_bool
build_reject reject_break_value_var_mixed
build_reject_has reject_break_inferred_conflict_site "check: type mismatch at line 11"
build_reject_has reject_break_inferred_conflict_nested_if "check: type mismatch at line 14"
build_reject_has reject_break_inferred_conflict_nested_loop "check: type mismatch at line 13"
check_accept check_accept_break_value_same
check_accept check_accept_break_value_diverging
check_accept check_accept_break_value_var_same
check_reject reject_loop_expr_typed_sink_mismatch
build_reject_has reject_loop_expr_typed_sink_mismatch "check: type mismatch at line 3"
check_accept check_accept_loop_expr_typed_sink_same
## `break` inside a `for` (bare, in-a-conditional, labeled out of a for) + labeled `continue` out of a
## `for`. A bare `break` in a `for` had no real target (the `for` emit tracked only its continue label)
## → `jmp .L-1` (undefined) → link error; now the `for` pushes its done-label onto the loop-frame stack.
run for_break_labels 42
run match_bool_neg 42
run hex_literal 42
run tuple_return 42
## a >=8-component TUPLE return had NO sret path: components past the 7th came back from registers the callee
## never wrote (a SILENT garbage tail). Now the wide-struct hidden-result-pointer path. Boundary: 7 register, 8+ SRET.
run tuple_sret_wide_return 54
## a module-level global initialized by a runtime CALL returning an aggregate: the initializer never runs, so the
## value silently read 0. Const binding rejected; `mut` global FIELD READ rejected (the zeroed `mut` storage itself
## stays legal — the global-Mutex idiom in mutex_basic). A start-up-initializer phase is an open question.
build_reject_has reject_global_call_init "CONST module-level global initialized by a runtime CALL"
check_reject_has reject_global_call_init "CONST module-level global initialized by a runtime CALL"
emit_reject_has wat reject_global_call_init "CONST module-level global initialized by a runtime CALL"
emit_reject_has aarch64 reject_global_call_init "CONST module-level global initialized by a runtime CALL"
emit_reject_has riscv64 reject_global_call_init "CONST module-level global initialized by a runtime CALL"
build_reject_has reject_mut_global_call_init_field "reading a FIELD of a module-level global initialized by a runtime CALL"
p1_bytes_global_test
run call_bind_paren 42
run struct_return_1field 42
run return_match_agg 42
run if_return_agg 42
run nested_field_assign 42
check_build_located reject_nested_field_type_mismatch 7 "type mismatch"
run deep_field_agg_write 42
run deep_field_agg_if 42
run str_match_if_local 42
run agg_var_copy 42
run agg_from_branch_arg 42
run agg_from_branch_match_arg 42
run agg_from_branch_str_arg 42
run agg_from_branch_field 42
run struct_if_expr 42
run struct_if_expr2 42
run struct_match_field 42
run bitcast_agg2word 42
run bitcast_agg2word_unchecked 42
run issue369_aggregate_return 42
build_reject_has reject_issue371_packed_width "bitcast requires equal bit-width"
build_reject_has reject_issue371_packed_word_control "bitcast requires equal bit-width"
run_x86 accept_issue371_packed_equal_width 42
check_accept accept_issue371_packed_equal_width
run issue373_enum_bitcast_payload 42
check_accept issue373_enum_bitcast_payload
## Types §3.4/§4.4 — a PARENTHESIZED generic INSTANCE as the bitcast TARGET (`bitcast(Box(P), p)`).
## The target used to be erased whole, so the bound local kept no aggregate type and every field read
## ZERO; now the instance's own layout is reserved and its whole image moves. Each field is checked
## separately, so a partial or permuted copy names the word that moved wrong.
run issue372_generic_bitcast_target 42
check_accept issue372_generic_bitcast_target
## Types §§3.4/§4.4 and Memory §5.9 — an equal-width aggregate bitcast used DIRECTLY as a by-value
## struct ARGUMENT. The argument had no aggregate arm, so word 0 was passed as a VALUE and the callee
## dereferenced it as the block address: the reproducer died with 139 on x86_64. Each field is checked
## separately and every refusal code is distinct and based at 100, so a swapped or partly-copied image
## names the word that moved wrong. The unequal-width sibling must stay a located reject.
run issue370_bitcast_scalar_arg 42
check_accept issue370_bitcast_scalar_arg
build_reject_has reject_issue370_arg_width "bitcast requires equal bit-width"
## Issue #345 / Types §§3.4, 4.4: equal-width narrow bitcasts canonicalize the destination's
## low-width representation in both signedness directions; the same fixture also covers bitsN,
## same-interpretation, and unchecked controls.
run issue345_narrow_signed_bitcast 42
run_x86 slice_field_compare 42
run qualified_value_arg 42
run cmp_prelude 42
run comptime_if 42
run unchecked_expr 42
## #410 — the ONE-ACCESS verification mode `unchecked a[i]` scopes the ACCESS, not the base.
## `unchecked` was a `p_factor` prefix taking a PRIMARY, so `unchecked a[i]` parsed as
## `(unchecked a)[i]`; the index base was then a nameless `Unchecked` node, it fell to the untyped
## tail of `emit_index_addr`, and that resolves a nameless base to frame SLOT 0 — a clean compile
## reading unrelated memory (Types §6.4: inside an `unchecked` scope only the BOUNDS CHECK is
## omitted, never the address computation). The scalar row covers the fixed-array and typed-slice
## bases and runs on all four backends; the `_str` row covers the `str` local and `str` literal
## bases, which the non-x86 backends still trap on (#405/#394). Parent: 101 and 111.
run unchecked_index_binds_access 42
run unchecked_index_binds_access_str 42
## #419 — the SAME mis-binding, one operator family up: the unary prefixes `-` and `~` also took
## their operand at the PRIMARY level, so `-a[i]` parsed as `(-a)[i]` and `-p.b` as `(-p).b`, and the
## nameless base fell to the same frame-slot-0 tail of `emit_index_addr`. Grammar §3.4 writes
## `unary-expr ::= ( "-" | "~" | "not" ) unary-expr | postfix-expr` and §4 puts postfix at level 1
## against the unary prefixes at level 2, so the whole postfix chain is the OPERAND. Parent: x86 101,
## aarch64 133, riscv64 133, wat 134 — three traps and one wrong value, never a second wrong value.
run unary_prefix_binds_postfix 42
run comptime_typeinfo 42
## CT: `comptime match typeinfo(T)` dispatch on the `Str` kind (appendix §4.1) — a `str` instance
## selects the `Str` arm, not the `Scalar` fall-through (Pointer/Function/Union also wired).
run typeinfo_kinds 42
run comptime_for 42
run comptime_variants 42
run comptime_enum_hash 42
## #1303 — the library's structural `hash` of an enum value (unit, payload and library-instance variants)
## and of a `str` beside it. NON-VACUOUS: on the parent `da18fef2` and on main `14b35475` (x86_64) it
## stops with SIGSEGV (rc 139): the derive's `hash(p)` reached the module's `hash(s : str)` overload by arity.
run issue1303_enum_hash 42
## #1369 — the library's structural `eq` of an enum (tuple payload, unit variant, folded `Option(ptr)`)
## and a `HashMap` keyed by an enum or an `Option`. NON-VACUOUS: on the parent `7cb5c053` (x86_64) the
## fixture exits 11: `eq` compared only the first word of `B(u8, i64)`'s tuple payload.
run issue1369_enum_eq 42
## #1394 — `==` / `!=` with a CALL operand returning a multi-word struct or enum by value (every payload
## shape, both orders, wide hidden-result returns, a fn-value call). NON-VACUOUS: on the parent
## `ea6651db` (x86_64) the fixture exits 11: `mk(2) == E.A(7)` compared the returned tag with `$0`.
run issue1394_call_enum_eq 42
## #1396 — `==` / `!=` with a FIELD, `if` or `match` operand whose value is a multi-word enum or struct,
## and the `v := if c { mk(1) } else { … }` binding and argument of the same branch shape. NON-VACUOUS:
## on the parent `17cb8c1e` (x86_64) the fixture exits 11: `h.e == E.T(4, 5)` compared word 0 with `$0`.
run issue1396_field_branch_enum_eq 42
## #1981 (CT-15, Comptime §3.3): `Option.None` with no slot — an inferred binding, an operator's
## operand, an overload set's argument — passed check and ran to 42 on the parent; each is now refused
## at the constructor, naming the type-function. The slots CT-15 names keep typing it (controls, 42).
check_build_located issue1981_reject_inferred_none 8 "takes its type arguments from the slot"
check_build_located issue1981_reject_operand_none 9 "takes its type arguments from the slot"
check_build_located issue1981_reject_overload_none 10 "takes its type arguments from the slot"
run issue1981_slot_controls 42
## #1981 residual (CT-15): an argument list that leaves a type argument undetermined, a generic callee's
## parameter the call writes no type argument for, a module-level inferred binding, an `if` arm feeding
## an inferred binding, and a constructor nested in an unslotted one passed check on the parent.
check_build_located issue1981_reject_partial_args 9 "takes its type arguments from the slot"
check_build_located issue1981_reject_generic_param_none 10 "takes its type arguments from the slot"
check_build_located issue1981_reject_global_none 8 "takes its type arguments from the slot"
check_build_located issue1981_reject_if_arm_none 10 "takes its type arguments from the slot"
check_build_located issue1981_reject_nested_none 9 "takes its type arguments from the slot"
## The residual forms stay well-formed: a check-accept, not a run — the generic Option/Result instances
## are #1191 aggregate-enum stubs that trap at runtime on the twins and wasm (CT-15 is a check property).
check_accept issue1981_residual_controls
## A program's own non-generic `Entry` beside the library's generic `alloc::hashmap::Entry` is no type
## function: the name resolves in the writing module (review of #2068).
run issue1981_local_enum_named_like_generic 42
## #1396 — an `if` operand the routing does not classify (first branch a local) is refused, located.
build_reject_has issue1396_branch_operand_reject "operand with a multi-word struct/enum value is not yet supported"
run comptime_enum_eq 42
run agg_compare_fields 42
run nested_match_agg 42
run comptime_match 60
## CT §4.1/§4.2 — scalar type-name equality `T == <type>` + boolean and/or/not composition folded in a
## mono instance (40 for T==u64, 2 for not(T==u64) and verify.checked → 42).
run comptime_type_eq 42
## §3: a comptime-for over a numeric RANGE (comptime for i in lo..hi) — unrolled at compile time.
run comptime_for_range 42
check_accept comptime_for_range
## #1260 — a `comptime for` range bound that subtracts past zero from a `typeinfo` member count. The
## count is a `usize` (Stdlib appendix: `Slice.len : usize`), so `3 - 4` is a CHECKED unsigned
## subtraction that overflows and Comptime §2.6 owes a located compile-time diagnostic. Before the fix
## sema recorded no type for the member count, the folder could not judge the operation, and it folded
## `-1` as a signed word: the loop unrolled ZERO times and the program answered 40 silently (measured
## on main d13a1a98: compile rc 0, run rc 40). The control is the same fold that stays in range and
## must still unroll — it answers 42 on both trees, so a guard that fires there is a wrong reject.
## The controls use only spec-defined members: a struct's `fields.len`, and `n` on an array's
## TypeInfo (`Array{elem, n : usize}` is the only case with an `n`, Stdlib appendix).
build_reject_has issue1260_comptime_bound_underflow 'this range bound overflows its type'
build_reject_has issue1260_comptime_bound_underflow 'for the wrap. at line 11 in '
run issue1260_comptime_bound_controls 42
check_accept issue1260_comptime_bound_controls
## The `unchecked (…)` spelling of the same underflow is the defined wrap, 2^64 − 1 (Comptime §2.6):
## not the overflow reject but the unroll-budget refusal (Comptime §2.2), never an empty loop.
build_reject_has issue1260_comptime_bound_unchecked_wrap 'budget exhausted'
build_reject_has issue1260_comptime_bound_unchecked_wrap 'never a silent partial result. at line 10 in '
## #672 CONTROL — the NEIGHBOURING bound spellings. This fixture's bounds are a literal (`0 .. 6`,
## `2 .. 5`) and a bare module const (`0 .. N`); both already answered 42 on all four backends before
## the const-arithmetic fold landed and still do, which is what makes the four-backend rows of
## `comptime_for_const_arith_bound` below a contrast rather than a bare assertion.
run_a64 comptime_for_range 42
run_rv64 comptime_for_range 42
run_wat comptime_for_range 42
## #672: a const-ARITHMETIC range bound (`N - 1`, `2 + 2`, `M * 3`, `N - 4 ..`, `0 - 2 ..`, `N + 1`,
## `N / 2`, `N % 3`). `lower.al`'s `global_init_value` folds these; the three emit-side twins absorbed
## `Expr::Bin` into a wildcard and returned their initial `mut r := 0` AS the bound, so the loop
## unrolled a different element set — clean compile, exit 0, no diagnostic, on every surface. Parent
## (`20ddb3f`): x86_64 42 against aarch64 3, riscv64 3, wasm 3.
run comptime_for_const_arith_bound 42
run_a64 comptime_for_const_arith_bound 42
run_rv64 comptime_for_const_arith_bound 42
run_wat comptime_for_const_arith_bound 42
## #696: an `unchecked` range bound names its inner value (Grammar §3.7) on all four backends, and a
## bound with no comptime value is a located reject, never a silent 0 (Comptime §9.1).
run comptime_for_unchecked_bound 42
run_a64 comptime_for_unchecked_bound 42
run_rv64 comptime_for_unchecked_bound 42
run_wat comptime_for_unchecked_bound 42
build_reject_has reject_comptime_for_runtime_bound "range bound is not comptime-known"
## #684: a zero divisor in a range bound is a located diagnostic (Comptime §2.6), under `unchecked`
## too; x86 died with SIGFPE and the twins unrolled zero times. The twins now trap, never loop 0 times.
build_reject_has reject_comptime_for_div_zero "range bound divides by zero"
build_reject_has reject_comptime_for_unchecked_mod_zero "range bound divides by zero"
## The reject is located: the literal-only bound `4 / 0` has no named leaf, so it is placed at the
## written divisor (it answered `at byte 0` before); the `%` bound is placed at `D`.
build_reject_has reject_comptime_for_div_zero 'under `unchecked` too. at line 11 in '
build_reject_has reject_comptime_for_unchecked_mod_zero 'under `unchecked` too. at line 14 in '
run_a64 reject_comptime_for_div_zero 133
run_rv64 reject_comptime_for_div_zero 133
run_wat reject_comptime_for_div_zero 134
run_a64 reject_comptime_for_unchecked_mod_zero 133
run_rv64 reject_comptime_for_unchecked_mod_zero 133
run_wat reject_comptime_for_unchecked_mod_zero 134
## #1233 — `MIN / -1` in a range bound is a located diagnostic, never a compiler crash. Before the
## guard neither `/` nor `%` was checked at comptime, so the fold ran the HOST's `idiv` and the compiler
## died with SIGFPE (rc 136), no message, no location: measured on the frozen `seed/alatyr`, native
## x86_64, on all four fixtures below. Comptime §2.6 keeps `MIN / -1` — and `MIN % -1` under
## `unchecked` — a diagnostic INSIDE `unchecked` too ("no hardware behaviour to reproduce, I11 forbids
## inventing one"), while a CHECKED `MIN % -1` is §6.1's `0` and folds. The twins do not refuse until
## #1232: they emit, and their programs trap (measured under qemu-aarch64 / qemu-riscv64 / wasmtime on
## this tree, 133/133/134), held by rows naming #1232. The fold fixture is the proof of the split:
## it runs to 42 on ALL FOUR backends, so it carries no deviation row.
build_reject_has reject_comptime_for_min_div_neg1 'divides the minimum value of its type by -1'
build_reject_has reject_comptime_for_min_div_neg1 'at line 12 in '
build_reject_has reject_comptime_for_unchecked_min_div_neg1 'divides the minimum value of its type by -1'
build_reject_has reject_comptime_for_unchecked_min_div_neg1 'at line 14 in '
build_reject_has reject_comptime_for_unchecked_min_mod_neg1 'divides the minimum value of its type by -1'
build_reject_has reject_comptime_for_unchecked_min_mod_neg1 'at line 17 in '
run_a64 reject_comptime_for_min_div_neg1 133
run_rv64 reject_comptime_for_min_div_neg1 133
run_wat reject_comptime_for_min_div_neg1 134
run_a64 reject_comptime_for_unchecked_min_div_neg1 133
run_rv64 reject_comptime_for_unchecked_min_div_neg1 133
run_wat reject_comptime_for_unchecked_min_div_neg1 134
run_a64 reject_comptime_for_unchecked_min_mod_neg1 133
run_rv64 reject_comptime_for_unchecked_min_mod_neg1 133
run_wat reject_comptime_for_unchecked_min_mod_neg1 134
## The checked `%` folds to `0` on every backend — measured, so all four are asserted as values.
run comptime_min_mod_neg1_folds_zero 42
## #1493: an unsigned bound's `/ %` divides unsigned (Types §3.2, Concurrency §6.5), and the signed
## `% -1` -> 0 shortcut does not apply to a `u64` divisor `2^64 - 1`. Measured on all four backends.
run comptime_for_div_bound_signedness 42
run comptime_for_umod_allones_divisor 42
## #1233 acceptance 3, the control: a signed `/ -1` whose dividend is NOT the minimum still folds
## (9 iterations), checked and under `unchecked`, on all four backends (measured on omen, 7621cdfe).
run comptime_for_div_neg1_control 42
## #1234: a checked `+ - *` that overflows the operation's type in a range bound is a located
## diagnostic (Comptime §2.6), never a wrapped bound; the twins trap until #1232. Inside `unchecked`
## the wrap is defined and still folds.
build_reject_has reject_comptime_for_overflow_u64 'this range bound overflows its type'
build_reject_has reject_comptime_for_overflow_u64 'for the wrap. at line 15 in '
build_reject_has reject_comptime_for_overflow_i64 'for the wrap. at line 12 in '
build_reject_has reject_comptime_for_overflow_u32 'for the wrap. at line 14 in '
run_a64 reject_comptime_for_overflow_u64 133
run_rv64 reject_comptime_for_overflow_u64 133
run_wat reject_comptime_for_overflow_u64 134
run_a64 reject_comptime_for_overflow_i64 133
run_rv64 reject_comptime_for_overflow_i64 133
run_wat reject_comptime_for_overflow_i64 134
run_a64 reject_comptime_for_overflow_u32 133
run_rv64 reject_comptime_for_overflow_u32 133
run_wat reject_comptime_for_overflow_u32 134
run comptime_for_unchecked_wrap_bound 42
run_a64 comptime_for_unchecked_wrap_bound 42
run_rv64 comptime_for_unchecked_wrap_bound 42
run_wat comptime_for_unchecked_wrap_bound 42
## #1499: the unroll budget (Comptime §2.2) orders a range in its own type. A `u64` bound of 2^63 or
## more was a negative `i64` pattern to the signed budget test, so it compiled to an empty loop on all
## four backends; a const bound past the budget aborted with no location. Both are now located rejects
## on x86_64; the twins trap until #1232. The controls: ranges within the budget that cross or sit
## above 2^63, start negative, or are empty, unroll their exact count everywhere.
build_reject_has reject_comptime_for_budget_u64 'budget exhausted'
build_reject_has reject_comptime_for_budget_u64 'never a silent partial result. at line 16 in '
build_reject_has reject_comptime_for_budget_const 'budget exhausted'
build_reject_has reject_comptime_for_budget_const 'never a silent partial result. at line 13 in '
run_a64 reject_comptime_for_budget_u64 133
run_rv64 reject_comptime_for_budget_u64 133
run_wat reject_comptime_for_budget_u64 134
run_a64 reject_comptime_for_budget_const 133
run_rv64 reject_comptime_for_budget_const 133
run_wat reject_comptime_for_budget_const 134
run comptime_for_u64_high_bound 42
run_a64 comptime_for_u64_high_bound 42
run_rv64 comptime_for_u64_high_bound 42
run_wat comptime_for_u64_high_bound 42
run comptime_for_u64_cross_bound 42
run_a64 comptime_for_u64_cross_bound 42
run_rv64 comptime_for_u64_cross_bound 42
run_wat comptime_for_u64_cross_bound 42
## #1271: an `unchecked` `+ - *` in a range bound wraps at the operation type's width (Comptime §2.6),
## as at run time, so a later checked step judges a value the type can hold.
build_reject_has reject_comptime_for_wrap_then_overflow_i32 'this range bound overflows its type'
build_reject_has reject_comptime_for_wrap_then_overflow_i32 'for the wrap. at line 16 in '
run_a64 reject_comptime_for_wrap_then_overflow_i32 133
run_rv64 reject_comptime_for_wrap_then_overflow_i32 133
run_wat reject_comptime_for_wrap_then_overflow_i32 134
run comptime_for_u32_unchecked_wrap 42
run_a64 comptime_for_u32_unchecked_wrap 42
run_rv64 comptime_for_u32_unchecked_wrap 42
run_wat comptime_for_u32_unchecked_wrap 42
run comptime_for_i32_unchecked_wrap_div 40
run_a64 comptime_for_i32_unchecked_wrap_div 40
run_rv64 comptime_for_i32_unchecked_wrap_div 40
run_wat comptime_for_i32_unchecked_wrap_div 40
## #682 — the OTHER half: the arithmetic is INSIDE the const's initializer (`B := A + 1`), so the
## bound expression is a plain `Expr::Var` and never reaches the `Bin` arm #672 added. The twins
## resolved the name and read its value with `lower_layout::ex_value_init`, which answered 0 for a
## `Var`, so `B` folded to `0 + 1` and the loop ran a different number of times — clean compile, no
## diagnostic. Measured on `a02baeb`: x86_64 42 against aarch64 V2, riscv64 V2, wasm V2. Asserted
## on all four because the iteration count is a property of the source, not of the backend.
run comptime_for_const_ref_bound 42
run_a64 comptime_for_const_ref_bound 42
run_rv64 comptime_for_const_ref_bound 42
run_wat comptime_for_const_ref_bound 42
## §3: a comptime-for range bound of typeinfo(T).n (comptime array length) — unrolls N times.
run comptime_for_typeinfo_n 42
## CT-6: the range bound uses the typeinfo(X) argument itself, even when X differs from the
## enclosing generic instance. The x86 lower is the authoritative field-derive implementation here.
run comptime_range_typeinfo_arg 42
run comptime_range_typeinfo_backend 42
build_reject reject_comptime_typeinfo_unknown_member
run_x86 comptime_typeinfo_field_mutable 42
## `comptime if` had a MUCH weaker evaluator than the `when`-guard path, and the gap was silent in two ways.
## (1) `!=` was never consulted in the arch fold, so `target.arch != Arch.x86_64` emitted the WRONG BRANCH —
## while sema and all three non-x86 backends already folded it correctly, i.e. they DISAGREED with the x86
## lower. (2) An unfoldable condition returned -1 and the CompIf emit then dropped BOTH arms with no
## diagnostic: `target.os`/`env`/`container`, a module const bool, a literal comparison, `size(u64) == 8`,
## `u64 == u64` and the spec's own arity-2 `resolves(f, a, b)` all silently deleted the branch. (3) `typeinfo(X)`
## ignored its ARGUMENT (the CompFor node drops it at parse time) and keyed off the mono instance type instead.
## Fixed by DELEGATING to the guard_* helpers plus a source-scan of the typeinfo argument — not a second
## evaluator. Anything still unfoldable is now a LOCATED reject (the lower had no diagnostic channel before).
run comptime_arch_ne 42
run comptime_target_facets 42
run issue1578_twin_target_model 42
## #1577: a module const declared as a pair of `when` alternatives, read in a function; each target
## sums its own row of two pairs to 42. `check_ir_build` asserts the two readers build through the IR.
run issue1577_when_const_pair 42
run comptime_if_facts 42
run comptime_typeinfo_arg 42
run comptime_resolves_args 42
## Comptime §9.1/§9.2 — every public entry point must reject a runtime-dependent comptime-if condition
## before emission, with the same located diagnostic and no output/artifact.
build_reject_has reject_codegen_comptime_cond 'codegen: `comptime if` — cannot fold this comptime condition. The lower folds target machine projections, verify.checked, build.<flag>, a module const, an integer comparison, size(T), typeinfo(T).fields/variants.len, a type equality, a `match typeinfo(T)` kind test, resolves(…)/compiles(…), and and/or/not over those. Rejected rather than silently emitting NEITHER branch. at line 8 in reject_codegen_comptime_cond'
issue297_codegen_multi_reject_test
check_reject_has reject_comptime_cond_unfoldable "comptime if condition must be comptime-known (runtime-dependent value) at line 11 in reject_comptime_cond_unfoldable"
build_reject_has reject_comptime_cond_unfoldable "comptime if condition must be comptime-known (runtime-dependent value) at line 11 in reject_comptime_cond_unfoldable"
emit_reject_has wat reject_comptime_cond_unfoldable "comptime if condition must be comptime-known (runtime-dependent value) at line 11 in reject_comptime_cond_unfoldable"
emit_reject_has aarch64 reject_comptime_cond_unfoldable "comptime if condition must be comptime-known (runtime-dependent value) at line 11 in reject_comptime_cond_unfoldable"
emit_reject_has riscv64 reject_comptime_cond_unfoldable "comptime if condition must be comptime-known (runtime-dependent value) at line 11 in reject_comptime_cond_unfoldable"
check_accept comptime_for_typeinfo_n
## §4: indexing a generic array param fn(T:type, a:T) with T=[E;N] — a[i] (runtime + comptime-unrolled).
run generic_array_param 42
check_accept generic_array_param
run effectors 42
run compound_assign 42
check_accept compound_assign
run compound_assign_ops 42
run arch_intrinsic 42
## x86_64 shift + bitwise intrinsics (shifts are call-form operations, not glyphs — spec OP-2).
run shift_intrinsics 42
check_accept shift_intrinsics
run shift_signed_infer 42
run overload_mangle 42
check_accept overload_mangle
check_build_located overload_ambiguous_located 7 "ambiguous call"
run overload_second_arg 42
check_accept overload_second_arg
run overload_three 42
check_accept overload_three
run overload_float_arg 42
check_accept overload_float_arg
run overload_scalar_agg 42
check_accept overload_scalar_agg
run ambient_strbuf 42
## Issue #403 — these two rows FLIPPED from accept to reject, and that is what they were kept for.
## Each calls `alloc_into` twice: once through the `@alloc(a) x := init` desugar, whose callee span
## the parser SYNTHESIZES, and once by writing the bare name in user source. Modules §3:73 scopes
## visibility to who may *name* a declaration, so the desugar stays legal and the written name does
## not — and asserting the exact LINE is what separates the two halves: a regression that refused the
## desugar instead would move the diagnostic to the `@alloc` line and fail here. Both files ran to 42
## on the parent (`8f74bed`), which is the measurement this pair now inverts.
check_build_located ambient_alloc_into 39 "check: invalid"
check_build_located ambient_alloc_into_struct 40 "check: invalid"
## #1573: a `mut` parameter is outside Grammar §3.6. Both rows crashed (SIGILL) or drew an unrelated
## refusal on the parent; each is now refused by the parser, located at the parameter.
check_build_located issue1573_mut_param 7 "a parameter takes no"
check_build_located issue1573_mut_param_in 5 "a parameter takes no"
## #1529 (SYN-9): the lone `_` is not an identifier. Every one of these was accepted; the discard and the
## wildcard pattern stay.
check_build_located reject_lone_underscore_read 5 "NOT AN IDENTIFIER"
check_build_located reject_lone_underscore_param 3 "NOT AN IDENTIFIER"
check_build_located reject_lone_underscore_loop_var 5 "NOT AN IDENTIFIER"
check_build_located reject_lone_underscore_annotated 4 "NOT AN IDENTIFIER"
check_build_located reject_lone_underscore_module 3 "NOT AN IDENTIFIER"
check_build_located reject_lone_underscore_projection 5 "NOT AN IDENTIFIER"
run lone_underscore_discard 42
run_a64 lone_underscore_discard 42
run_rv64 lone_underscore_discard 42
run_wat lone_underscore_discard 42
## #1657 (Declarations §3.1, Types §4.1): a value of one generic instance does not initialize a binding
## annotated with another. The parent accepted all five and ran them (the narrower one to 44, from 300).
check_build_located reject_issue1657_option_other_brand 9 "type mismatch"
check_build_located reject_issue1657_option_narrower 7 "type mismatch"
check_build_located reject_issue1657_result_error_type 9 "type mismatch"
check_build_located reject_issue1657_user_generic_nested 8 "type mismatch"
check_build_located reject_issue1657_variant_of_other_instance 5 "type mismatch"
run issue1657_same_instance_accepted 42
run_a64 issue1657_same_instance_accepted 42
run_rv64 issue1657_same_instance_accepted 42
run_wat issue1657_same_instance_accepted 42
check_build_located reject_issue1657_after_unsettled_sources 27 "type mismatch"
## #1979 (MEM-15, Functions §5.5): an elided `ptr(mut Arena)` filled from a `std::os::OsArena` ambient
## built and ran to 42 on the parent; it is now refused at the call, naming both types. The controls,
## an `Arena` ambient in each spelling and an explicit argument, keep answering 42.
check_build_located issue1979_reject_ambient_type 14 "the ambient allocator supplies"
run issue1979_ambient_type_controls 42
## #1980 (FN-19, Functions §5.5): a short call to a variadic callee (`alloc::fmt::format`) with an
## allocator parameter, a positional argument reaching the allocator's position. `format("{}", 5)`
## inside `alloc::with` passed `check` and failed at link on the parent; it is now refused at the
## call, naming the allocator and the variadic.
check_build_located reject_fn19_format_trailing 18 "and the trailing variadic parameter"
run ambient_alloc_attr 42
run ambient_alloc_scalar 42
run ambient_alloc_deref_field 42
## Issue #524 over-reach controls — publishing the 203 specification-enumerated base declarations
## must not publish anything else. Each of these four rows names ONE declaration that stays private
## and asserts BOTH `check` and `build` refuse it at exactly that line and leave no artifact. Three
## are from the 21 genuinely-internal names of #524's exclusion list, one per owning module
## (`split_byte` — lib/base/str.al, `sift_down` — lib/base/slice.al, `buf_push` — lib/base/alloc.al);
## the fourth is `alloc_into`, which the #403 decision keeps private because no user source NAMES it
## (Modules §3:73 — visibility is who may name a declaration; the `@alloc` desugar synthesizes that
## callee span). Each fixture first calls a PUBLIC sibling from the same module, so the rejection
## cannot be an un-injected module masquerading as a visibility refusal.
check_build_located reject_base_private_split_byte 13 "check: invalid"
check_build_located reject_base_private_sift_down 12 "check: invalid"
check_build_located reject_base_private_buf_push 19 "check: invalid"
check_build_located reject_base_private_alloc_into 26 "check: invalid"
## Issue #403 — the BARE spelling of the same rule, which `pub` did not reach at all until now: the
## visibility test was consulted only in the qualified arm of `sema.al`'s resolver, so this file
## BUILT and RAN to 42 on the parent (`8f74bed`) while `base::str::char_byte(cur, 0)` was refused.
## The fixture's own first two calls are `pub` §3.6 operations reached bare, so the rejection cannot
## be an un-injected module masquerading as a visibility refusal. This is a `check`-stage rule, so
## the three non-x86 emission surfaces must agree with x86 rather than emit anything.
check_build_located reject_base_private_char_byte_bare 21 "check: invalid"
emit_reject_has wat reject_base_private_char_byte_bare "invalid at line 21 in reject_base_private_char_byte_bare"
emit_reject_has aarch64 reject_base_private_char_byte_bare "invalid at line 21 in reject_base_private_char_byte_bare"
emit_reject_has riscv64 reject_base_private_char_byte_bare "invalid at line 21 in reject_base_private_char_byte_bare"
## issue #349 — `Arena.allocate` VALIDATES the requested alignment before the alignment
## arithmetic (Stdlib appendix §5.1 `BadAlignment`). Pre-fix, `align = 3` over a fresh arena
## returned `Ok(idx = 0)` (a misaligned success, exit 100 here) and `align = 0` reached
## `self.off % 0` and trapped instead of returning a `Result` at all. Covers 0/3/5/6/7 as
## invalid, 1/2/4/8 as still-valid, an untouched cursor after a rejection, and the unchanged
## `OutOfMemory` path. The fixture binds the `allocate` result through an EXPLICIT
## `Result(Handle(u8), AllocError)` annotation. That annotation was once load-bearing for a reason
## that has since been measured wrong twice on #393: it is not that the bare names need the matched
## type written down, it is that `cli::ambient_paths` scans the source TEXT and the annotation kept
## an occurrence of the result-type name in the file. The formatter no longer de-qualifies patterns
## and the allocator surface now pulls the prelude on its own names, so the annotation is no longer
## load-bearing here — restoring the plain `r := allocate(…)` spelling is a separate cleanup, and
## rerunning scripts/fmt_corpus.sh plus the corpus oracle is what proves it.
run issue349_arena_bad_alignment 42
## issue #393 (residual) — the ambient base prelude is chosen by a TEXTUAL scan of the user source
## (`cli::ambient_paths`), and its allocator-surface trigger used to be the bare name of the
## fallible-result type ALONE. Control Flow §5.2 makes the bare variant spelling as legal as the
## qualified one, so a program whose patterns are all bare can carry no occurrence of that word at
## all: it got no prelude and every allocator name was rejected as unbound. Three rows, one per
## trigger name, each isolated — the constructor, the arena type, the error enum — because one file
## can only prove one of them (the first trigger it contains injects the prelude for the whole file).
## The fourth row is the safety side: a file that declares all three names itself must keep its own
## meanings now that it injects the shipped prelude where the parent injected nothing.
run issue393_prelude_bare_variant 42
run issue393_prelude_arena_type 42
run issue393_prelude_alloc_error 42
run issue393_prelude_user_shadow 42
## issue #762 — the same shadowing, held by `check` as well as by `build`. With both the program's own
## `Arena` and the injected `alloc::Arena` in scope, `check_expr`'s struct-literal arm took the first in
## declaration order (the prelude's) and compared the literal's field values against the wrong fields.
## On the parent the accept row is refused (`live = true` against the shipped `base : ptr(…)`) and the
## reject row builds (an integer passes the pointer seam); Modules §3 resolution flips both.
run issue762_prelude_shadow_accept 42
build_reject_has issue762_prelude_shadow_reject "type mismatch"
## issue #393 residual item 2 — the other half of the same textual scan. Every bare-name trigger in
## `cli::ambient_paths` checked the LEADING word boundary; the result- and option-type triggers had no
## TRAILING one, so an identifier that merely BEGINS with the scanned word fired them. These two rows
## are the consequence stated as a program: a dead top-level binding, declared and never read, decided
## whether a file that uses only `assert` and `min` — two prelude names with no trigger of their own —
## compiled at all. On the parent BOTH files build and run 42; with the trailing boundary they are
## refused, located on the first name that cannot resolve, exactly like the same file without the
## binding. The needles carry the line number because a bare non-zero exit is also what a crash gives.
## The refusal itself is residual item 1 surfacing honestly (injection is a text scan), not a new
## limit: `run bare_option_result 42` above is the direction that must not move, and does not.
build_reject_has issue393_result_prefix_no_prelude "unbound name at line 24 in issue393_result_prefix_no_prelude"
build_reject_has issue393_option_prefix_no_prelude "unbound name at line 25 in issue393_option_prefix_no_prelude"
## field read taken DIRECTLY off a pointer-returning call `f(x).field` — was a silent 0 (fell to pushq $0);
## now materializes the returned pointer then loads the field. Multi-word/unresolvable leaf fails loud. = 106.
run callfield_ptr_ret 106
## aggregate reached through a CALL RESULT — 3 silent-miscompile locks (each was 0/segfault, bind fixed it):
## chained field mk().b.c (=33), field off a generic struct-call id(P,x).b (=2), UFCS on a generic-enum call
## receiver find(1).unwrap() (=42). Multi-word/generic-payload receivers stay fail-loud. a64/rv64/wasm trap.
run callfield_chain 33
run callfield_generic 2
run ufcs_call_recv_unwrap 42
run ambient_vec_set 42
run vec_struct_field_update 42
run for_over_vec 42
## The view's whole-value load/store through a raw element pointer: `Vec(str)` used to move ONE word per
## element, so `at`/`get`/`split` returned empty or garbage-length strings with a null pointer — a SILENT
## wrong value in the shipped stdlib, not a crash. Elements have different lengths so a shared length cannot
## pass by accident, and content is verified through `bytes(...)`/`str_eq`, not just the length.
run vec_of_str_roundtrip 42
## S3(b) — the SAME dropped fact for every remaining container: `dq_elem`, `val_at`, `omap_val_elem` and
## `oset_elem` are declared `-> ptr(mut T)`, and at the use site nothing recovered `T`, so a `str` element's
## two-word pair was never materialized. Measured before: Deque read empty strings, HashMap returned the
## KEY in the length word (7 and 9), omap answered 192, and a second oset insert handed `less` a length of
## 755049445839631474 and SEGFAULTed inside `str_cmp`. The resolver matches the callee's returned pointee
## POSITIONALLY against its own parameters — never by name, which would be unsound across scopes.
run deque_of_str_roundtrip 42
run hashmap_str_value_roundtrip 42
run omap_str_value_roundtrip 42
run oset_of_str_roundtrip 42
## #1255, #1254 — the WIDTH half of the same call-returned pointer: `deref(val_at(…))` and
## `deref(dq_elem(…))` moved 8 bytes whatever the element was, so a sub-word value, key or deque element
## read (and a rehash wrote) its neighbours. NON-VACUOUS: on the parent `9acadf0b` (x86_64) each exits 10.
run issue1255_hashmap_subword_growth 42
run issue1254_deque_subword_call_deref 42
## #1254 — `push_front`, `pop_front` and `pop_back` at a sub-word element: `slot := dq_elem(T, …)` then
## `deref(slot) = x` / `v := deref(slot)` moved 8 bytes. NON-VACUOUS: on the parent `c4e20937` (x86_64) it exits 10.
run issue1254_deque_subword_slot 42
## #1245 — `match` whose scrutinee is a CALL with a binary-expression argument. `emit_match_stmt`'s
## call-scrutinee branch omitted the trailing `in out nl` on both `emit_enum_value` calls; the forward
## reference hid it from sema's arity check, so `nl` arrived NULL and the overloaded-operator expansion
## (`emit_gas` → `emit_inline_binop` → `emit_inline_body`, whose first act is `iend := nl`) loaded
## through it. NON-VACUOUS: on the parent `58a80376` (x86_64) the BUILD itself dies — rc 139 SIGSEGV,
## no diagnostic.
run issue1245_match_call_binop_arg 42
## #1247 — a `str`-returning call passed DIRECTLY as an argument, over a binary operand. `emit_arg`'s
## str-call branch (`src/lower.al:4780`) omitted the trailing `in out nl` on `emit_struct_value`; the
## forward reference hid it from sema's arity check, so `nl` arrived NULL and the overloaded-operator
## expansion (`emit_gas` -> `emit_inline_binop` -> `emit_inline_body`, whose first act is `iend := nl`)
## loaded through it. `emit_str_pair`'s twin at `src/lower.al:6942` is the same dropped argument; codes
## 13-15 reach it (a str-call over a binary operand as an `==` operand and in a `return`, with a module
## alias present — #1414's condition). NON-VACUOUS: on the parent `58a80376` (x86_64) the BUILD itself
## dies — rc 139 SIGSEGV, no diagnostic — and with only `:4780` fixed it still dies at `:6942`.
run issue1247_vec_set_str_binop_arg 42
## #926 — a cycle among comptime initializers is a compile error (Declarations §7.1). `check` accepted
## it (rc 0) and the x86_64 backend then died in `global_init_value`, which recursed into the
## initializer with no cycle guard: rc 139 SIGSEGV, no diagnostic. `check` and `build` now refuse at
## the declaration with one located diagnostic, for the self-reference and for the mutual pair. The
## third row is the control that keeps the refusal honest: a legal chain still folds. NON-VACUOUS: on
## the parent `58a80376` (x86_64) both rejected fixtures BUILD — `check` rc 0, `build` rc 139.
check_build_located issue926_const_init_self_ref 15 "COMPTIME INITIALIZER CYCLE"
check_build_located issue926_const_init_cycle_pair 15 "COMPTIME INITIALIZER CYCLE"
## #926 — a twelve-binding ring is a cycle too (§7.1 bounds no length). A hop-bounded chase (8 hops) missed
## it: `check` rc 0, `build` rc 139 on omen for 10-, 11-, 12- and 20-binding rings. Sema enters each const once
## per checked declaration, so the walk terminates and is complete; `B := A0 + A0` outside the ring is not refused.
check_build_located issue926_const_init_cycle_long 15 "COMPTIME INITIALIZER CYCLE"
run_x86 issue926_const_chain_ok 2
## #926 — a cycle through an enum payload, a slice bound or a `match` arm is a cycle too. NON-VACUOUS: on the
## parent `2188fa95` (x86_64) the enum one builds and runs 7, the slice one builds and runs 0, the `match`
## one builds rc 139; `check` rc 0 for all three.
check_build_located issue926_const_init_cycle_enum 16 "COMPTIME INITIALIZER CYCLE"
check_build_located issue926_const_init_cycle_slice 16 "COMPTIME INITIALIZER CYCLE"
check_build_located issue926_const_init_cycle_match 16 "COMPTIME INITIALIZER CYCLE"
## #926 — `issue926_const_qualified_same_name_ok` (`X : u64 = m::X + 1`, another module's `X`: no cycle) has
## NO row here on purpose. Its header states the correct value, `## expect: run 2`, which no backend reaches
## yet (#1567). An e2e `check_accept` row would register `accept` against that header, and fixture_expect.sh
## (a) refuses the disagreement (gate run 42860859827). Its known-deviations.tsv rows hold it instead, by exact
## observation: x86_64 `compile/139` is the backend crash past `check`; a false cycle (`compile/1`) reads CHANGED.
run deref_view_pointee 42
## Types §7 — a `[T]`/`str` view IS its two-word {ptr,len} pair wherever it appears. A view ARGUMENT that is
## not a plain local (a struct FIELD at any depth, a `sub(…)`/range sub-view, a `[str;N]` element, a str field
## of an array-of-struct element, a mutable str GLOBAL) fell to the scalar path and passed ONE word:
## `io::print(p.name)` printed nothing and `io::print(sub(s,0,4))` SIGSEGV'd (the LENGTH went into %rdi as the
## block pointer). `emit_arg` had classified arguments by SHAPE, never by type. Content-checked via `str_eq`
## against literals of different lengths, each with a plain `str` local as the positive control. x86-only:
## `str` is entirely fail-loud on a64/rv64/wasm today, so these stay out of the swept corpus.
run_x86 str_field_call_arg 42
run_x86 sub_view_call_arg 42
run_x86 view_len_ptr_read 42
run arraysum_start 42
run for_over_slice_iter 42
run for_over_slice_struct 42
run bare_option_result 42
# `?` on a stdlib Option (`enum { None, Some(T) }`, Some=variant 1): the success branch must compare
# against the Some discriminant, NOT a hardcoded 0, so a following `Option.Some(<expr>)` delivers its
# OWN payload instead of leaking the `?`-unwrapped value. `use(41)` returns Some(v+1)=42.
run try_option_some_after 42
## DEFER (Control Flow §9.3 / Memory §5.8): cleanup runs LIFO on normal exit / before `return` / on the
## `?` early-exit; never on trap. LIFO(3,2,1) with ACC*4+n => 57; return-path => 8; ?-path => 1; normal => 10.
run defer_lifo 57
run defer_normal 10
run defer_return 8
run defer_try 3
run_wat defer_try 3
## DEFER BLOCK form (`defer { S1; S2 }`): both statements run TOGETHER as one LIFO unit, in order.
run defer_block 12
run_wat defer_block 12
## Two `defer { }` blocks run LIFO (last registered first) as separate units.
run defer_block_lifo 21
run_wat defer_block_lifo 21
## A `defer { }` whose body declares a LOCAL + uses a STRING LITERAL (block stmts are still ordinary
## statements to the slot-collector and `.rodata` walker): ACC = len("hello") = 5.
run defer_block_local 5
## A `defer` in a `loop` body runs on `break` (per-iteration body-frame drain before the jump).
run defer_loop_break 111
## A `defer` in a `while` body runs on `continue` (per-iteration), re-registered each pass.
run defer_loop_continue 111
## A `defer` inside an `if { }` arm is scoped to the ARM — it runs at the arm's fall-through.
run defer_nested_block 12
## fn-body defer + nested-block defer: on `return` the NESTED (inner) runs first (LIFO across scopes).
run defer_nested_lifo 12
## §9.3 defer semantics locked at the two points that are easy to get subtly wrong, and that the WAT backend
## needed spelled out when it gained defer (7 traps → MATCH): the action is evaluated at DRAIN time, not at
## registration (a captured local must read its value at exit), a loop body drains PER ITERATION, and the exit
## VALUE is computed before the drain runs. Each defect yields a distinct number (41/32/31 and 58/3).
run defer_drain_time 95
run defer_value_order 44
## Issue #1530 — Memory §5.8 (SYN-10): a deferred action that has a value is refused at the value, in both
## spellings and through an `if` that ends the block; `defer_block` drains the actions without one.
check_build_located reject_defer_value 7 "HAS A VALUE"
check_build_located reject_defer_value_block 9 "HAS A VALUE"
check_build_located reject_defer_value_block_if 7 "HAS A VALUE"
## A `defer` in a VALUE-BEARING `loop` (`x := loop { … break 5 }`): the break value and the drain coexist
## (value pushed, drain sits above it, done-label converges with exactly one value).
run defer_value_loop 16
run_wat defer_value_loop 16
## DEFER BLOCK FAIL-LOUD: a `defer { }` may not contain control flow (`return`/`break`/`continue`/`?`) —
## a jump out of a cleanup would skip the rest of it / jump into stale labels (partial-cleanup hazard).
build_reject_has defer_blk_reject "defer — a"
# §8 @niche: Option(ptr(T)) is a niche-folded enum (pointer-width, None=null, Some(p)=p). Folds the
# discriminant word — x86_64-only lower path, so run_x86 (excluded from the arch sweeps' `^run ` grep).
run_x86 niche_option_ptr 42
run_x86 option_ptr_helpers 42
run_x86 niche_option_return 42
run_x86 niche_option_field 42
run_x86 niche_option_str_match 42
# #768 / #775 / #770 — `Option(ptr(T))` is one word in EVERY position, not only in a struct field: a
# `Some(p)` payload carries its pointee (#768), a local is one word whatever initializes it and a folded
# value passed straight as an argument reaches the by-reference parameter as an address (#775), and a
# generic instance over `ptr(mut T)` has a valid label (#770). x86_64-only for the same reason as above.
run_x86 issue768_option_ptr_payload_field 42
run_x86 issue775_option_ptr_local_forms 42
run_x86 issue770_option_ptr_mut_label 42
# #789 — a BARE `Option.Some(p)` / `Option.None` takes the fold of the type its position expects: an
# `Option(ptr(T))` parameter (it was passed as the two-word enum block, and the callee dereferenced the
# discriminant) and a folded local's re-assignment (refused as a "NARROWER binding"). The list walk.
run_x86 issue789_option_ptr_list_walk 42
# #797 — a `Some(...)` literal stored into an `Option(ptr(T))` struct field is its one folded word, in every
# field-store form (local, through a pointer, by-ref param, nested, global, array element); it stored None.
run_x86 issue797_option_ptr_field_store 42
# #808 — `[Option(ptr(T)); N]` is N folded words: the literal, the element store and the element read of a
# local array, an array parameter (by value and `in out`) and an array field; a `Some` element read 0.
run_x86 issue808_option_ptr_array 42
# #809 — a direct `match` over an `Option(ptr(T))` field reached through a mutable global, an array element
# or a pointer (`deref(p).next`) is typed from the field's declaration; it was refused as untyped.
run_x86 issue809_option_ptr_field_match 42
# #826 — a global struct whose `Option(ptr(T))` field precedes other fields: each `.data` cell is sized by the
# field's declared type (the folded field took two words and shifted every later field).
run_x86 issue826_option_ptr_global_struct_field 42
# #846 — `deref(p) = S(…)` pushes each field by its declared type: a folded `Option(ptr(T))` field literal
# stores its one folded word (a `Some` stored the 0 placeholder).
run_x86 issue846_option_ptr_deref_struct_lit 42
# #823 — a `mut` global of type `Option(ptr(T))` is one folded word in `.data`; its store, read, `match`
# and argument hand-off use the fold (it was a two-word enum whose payload had lost its pointee).
run_x86 issue823_option_ptr_global 42
# #824 — a global `[Option(ptr(T)); N]` is N folded words: its `.data` image, element stores and reads, and
# a direct `match` on an element (a match-binding stack's shape); each element was a two-word enum.
run_x86 issue824_option_ptr_global_array 42
# #828 — nested calls passing `Option(ptr(T))` values with no frame home (field reads, call results, an
# element, a global): every staged folded word fits the measured agg-temp pool (#815).
run_x86 issue828_option_ptr_nested_args 42
# #892 — an aggregate literal stored through a pointer (`deref(p) = E.V(…)` / `S(…)`) is built by the frame
# writer and copied whole: an aggregate component or a bare `Option.Some(p)` stored $0 and displaced the rest.
run_x86 issue892_deref_store_agg_lit 42
# #836 — a wide (hidden result pointer) struct or enum returned as a literal keeps its aggregate fields.
run_x86 issue836_sret_agg_lit 42
# #861 — a local initialized from an ordinary enum payload's `ptr(S)` binding (`m := deref(q)`, `r := q`)
# is typed: the struct copy and the typed pointer (both read 0 untyped).
run_x86 issue861_payload_ptr_local 42
# #899 — an annotated enum local (`h : Option(S) = Option.None`) takes its declared width; the bare literal
# head sized `T` as one word and under-reserved it.
run_x86 issue899_annotated_enum_local 42
# #825 — `ptr(G[i])` of a struct-element array global takes the element stride, so reads and writes
# through it agree with `G[i]` (it took the word stride and pointed into an earlier element).
run_x86 issue825_global_struct_elem_addr 42
# #829 — a loop nest deeper than 64 leaves each loop through its own label (the 65th loop frame was
# dropped and every later break jumped to another loop).
run_x86 issue829_deep_loop_nest 42
# #852 — `Option(ptr(T))` as a payload component of another enum's variant: one folded payload word in the
# local store and the return registers, and the match binding typed as the folded Option.
run_x86 issue852_option_ptr_enum_payload 42
# #858 — a field read through an ordinary enum payload's `ptr(S)` binding (one payload, a component of a
# multi-payload variant, `ptr(mut S)`, a generic `ptr(T)`, statement/value/tail matches) read 0.
run_x86 issue858_enum_ptr_payload_field 42
# #864 — a scalar module global or constant passed as a bare call argument is its value whatever the
# calling function's first parameter is; behind a by-reference first parameter (`Option(ptr(T))`, a
# struct, an enum, a `str`) the argument lowering read the first parameter's frame slot instead.
run issue864_global_arg 42
run_x86 issue864_global_arg_str 42
# #865 — a local annotated `Option(ptr(T))` and initialized from a component of a multi-payload variant's
# pattern is the one-word folded Option: it can be walked with `match` (the AST list migrations' shape).
run_x86 issue865_option_ptr_payload_local 42
# #1576 (IR-19) — the folded `Option(ptr(T))` now crosses a CALL on the SHARED IR: a parameter is the
# address of a caller-owned copy of its one word, a one-word result comes back in the result register,
# and `match` tests that word against 0 instead of a discriminant the folded shape never stores. The
# absent case WRITES the null pattern, so a local that answered `Some` and is re-assigned `None`
# answers `None` after it and never the pointer the earlier `Some` left behind. The aarch64, riscv64
# and wasm selectors leave a signature that mentions a folded option — and every call to one — to the
# legacy emitter (`ir::sig_pins_legacy`), because their legacy emitters pass an aggregate as the
# unfolded tag and payload words; on those three the two fixtures below answer the SAME 42 (wasm
# traps 134) with byte-identical dumps as the parent, so they pin the IR-built side, not a value.
# `ir_option_ptr_local_twin` is the value regression: with no folded option in any signature its
# `main` is IR-built on all four backends, where the parent refused it and each legacy emitter trapped
# (133 aarch64/riscv64, 134 wasm).
run_x86 ir_option_ptr_local 42
run_x86 ir_option_ptr_cross 42
run_a64 ir_option_ptr_local 42
run_a64 ir_option_ptr_cross 42
run_rv64 ir_option_ptr_local 42
run_rv64 ir_option_ptr_cross 42
run_x86 ir_option_ptr_local_twin 42
run_a64 ir_option_ptr_local_twin 42
run_rv64 ir_option_ptr_local_twin 42
run_wat ir_option_ptr_local_twin 42
# #1723 / Memory §4.3 — `deref(p)` read WHOLE as an aggregate value on the shared IR. `ir_deref_agg_call`
# is the value regression for #1345's shape, `sum(deref(get(p)))`. Every function in it is IR-built on
# x86_64 and wasm, where the parent died (139 x86_64, 134 wasm). aarch64 and riscv64 leave a whole read
# through `deref` to their legacy emitter (`ir::fn_deref_whole`, #1727), so they trap as on the parent
# (133), and those are rows of scripts/known-deviations.tsv.
# `ir_deref_agg_read` and `ir_deref_folded_comp` answered 42 on the parent's x86_64 through the legacy
# emitter, so they pin a newly built shape. The row `ir #1723 deref fixtures` asks which of their
# functions the builder builds. Their `main` stays legacy on the twins and wasm: `ptr(e)` of an enum
# local is #1188's stub, and the folded component is #1724. Both are rows of scripts/known-deviations.tsv.
# `reject_enum_match_generic_deref` (#716) was a located refusal of the x86_64 legacy lowering, which
# could not see the enum type of `deref(gp(q))`. The shared IR reads it from `gp`'s declared
# `-> ptr(mut C)` and answers 42 on x86_64 (measured; the parent refused the build).
run_x86 reject_enum_match_generic_deref 42
run_x86 ir_deref_agg_call 42
run_wat ir_deref_agg_call 42
run_x86 ir_deref_agg_read 42
run_x86 ir_deref_folded_comp 42
# #1837 — an immutable struct global passed by value (Functions §2.1, §4.1): the parent died with 139.
run_x86 issue1837_immutable_struct_global_arg 42
run_a64 issue1837_immutable_struct_global_arg 42
run_rv64 issue1837_immutable_struct_global_arg 42
run_wat issue1837_immutable_struct_global_arg 42
# #1711 — `?` on a folded `Option(ptr(T))` tests the variant by its meaning and reads the one word; the
# parent compared the word with `Some`'s discriminant and loaded byte 8, an IR verifier refusal (70).
run_x86 ir_option_ptr_try 42
# #1497 / Declarations §5+§6.1 — after the block that declared a local `C` closes, `C.k` is the module
# constant's field again. `lower::slot_declared_before` asked only whether the slot was declared EARLIER,
# not whether its block was still open, so the read took the dead local's slot. Fails on the parent
# (#1502's tip) with 5 (case 1, class 1: the dead local's 50 where 7 is due). x86_64 only: aarch64,
# riscv64 and wasm trap on the block-local declaration (#1502's fail-loud stub; wasm's own #1496 trap
# follows it), known deviations.
run_x86 issue1497_block_scoped_shadow_const 99
run alloc_with_elision 42
## MEM-5 nested lexical allocator scope: omitted `with_capacity` follows inner ambient, then restores
## outer ambient; an explicit `ptr(outer)` remains explicit even inside the nested scope.
run ambient_alloc_nested_shadow 42
run alias_injection 42
## Issue #580 / Modules §3+§6 + Tooling §5 — a `::` HEAD THAT NAMES NOTHING.
##
## THE DEFECT. Measured on the parent (`origin/main` 73a6632): `reject_unresolved_qual_head.al`
## BUILT at rc 0 and the artifact RAN to 7 — the head `zzz` was ignored and the call bound to the
## root's own `aa`. Every resolver in the tree matches a qualified callee by its TAIL segment
## alone, so nothing read the head at all. The refusal is one located `check` verdict on all four
## surfaces, which is the property #508 established and the reason the emit rows are here too.
build_reject_has reject_unresolved_qual_head "no module, type, or alias named"
check_reject_has reject_unresolved_qual_head "no module, type, or alias named"
emit_reject_has wat reject_unresolved_qual_head "no module, type, or alias named"
emit_reject_has aarch64 reject_unresolved_qual_head "no module, type, or alias named"
emit_reject_has riscv64 reject_unresolved_qual_head "no module, type, or alias named"
## THE CLOSED SET, one witness per arm. Each of these five heads has a kind mask of exactly ONE
## bit (1, 2, 4, 8, 16 — the `#580 HEAD` census rows on fd 99 print it), so deleting that arm from
## `sema::sema_qual_head_kinds` makes exactly the named row below stop compiling. A closed set
## whose member nothing exercises is decorative, not closed.
run_x86 qual_head_module 61
check_accept qual_head_module
run_x86 qual_head_type 63
check_accept qual_head_type
run_x86 qual_head_alias 64
check_accept qual_head_alias
run_x86 qual_head_reexport 65
check_accept qual_head_reexport
run_x86 qual_head_intrinsic 66
check_accept qual_head_intrinsic
## Modules §7 — an `@extern` import is a declaration like any other, so a head that reaches one is
## NOT an unresolved name. `check` only: the point is the resolution, not a link against a C object.
check_accept qual_head_extern
run ufcs_push_local 42
run ambient_hashmap 42
## Comptime §3.3 — a comptime type argument INFERRED from a `str` view argument, and the fail-loud reject
## when no rule can infer it. A view slot records the view KIND, never a type SPAN, so inference failed and
## the call did NOT stop: it took the first VALUE argument for the erased type argument and passed nothing —
## `println(s)` printed `0`. Same dropped fact made `alloc::hashmap::rehash` hash a garbage register once a
## map outgrew 8 buckets (`hash(k)` with an un-inferable `K`), which no fixture had ever reached.
run_x86 generic_view_targ_infer 42
run_x86 hashmap_rehash_grow 42
## Stdlib §6 / §2.6 — a `str` KEY: `HashMap(str, V)` was REJECTED outright. `typeinfo(str)` is the
## opaque §4.1 `Str` kind, for which the structural `hash(T, v)` had no arm — it fell through to
## `u64(v)`, which refuses a two-word view — and inside the instance the key PARAMETER carries no
## readable `str` annotation, so `hash(key)` / `eq(existing, key)` inferred no comptime type argument
## either (Comptime §3.3 reject). Two equal-content views in SEPARATE mmap allocations, so a
## `{ptr,len}` hash or equality cannot pass; the 7th insert forces the rehash, whose `hash(K, k)` is
## the explicit spelling and must agree with `insert`'s implicit one.
run_x86 hashmap_str_key 42
run ambient_hashmap_struct 42
## NESTED-aggregate structural eq through the derive: a nested field must compare ALL its words, not
## word 0 only (the derive recurses explicitly `eq(f.type, …)`, so a struct-in-struct key is exact).
run hashmap_nested_key 42
## Stdlib §2.6 / Memory §4.5 — a POINTER key through `HashMap`, in CHECKED code (#1081). The derive
## had no `Pointer` arm: `hash` fell through to `u64(v)`, a `T(value)` conversion over a pointer that
## Types §4.4 gives no class to (it was accepted SILENTLY - measured rc=88, the address's low byte -
## so nothing went red). The arm now spells the crossing `unchecked bitcast(usize, …)` in the GENERATED
## body, so no key call here carries a grant of the author's own. Pins §2.6's "equal pointers hash
## alike, different pointers need not": a second handle on the same address lands in the same bucket and
## is found, a different address holding the SAME value is not, a rehash keeps every key, and a
## pointer-bearing STRUCT key walks the field into the same arm.
run_x86 issue1081_derive_ptr_key 42
## std::random — splitmix64 PRNG: determinism (same seed → same stream) + range + state advance
run random_prng 42
## std::time — clock_gettime(2): monotonic non-decreasing + realtime-after-epoch + to_nanos conversion.
run std_time 42
## std::math — pure-Alatyr f64 fns: sqrt (Newton), abs, fmin/fmax, floor/ceil/trunc (incl. neg floor).
run std_math 42
run std_math_more 42
## std::math transcendentals — each in its own program (exp/ln/sin/cos + sqrt), one deep-float fn per
## build to stay under the frozen seed's compile-time emit-scratch ceiling (several together OOM emit).
run math_exp 42
run math_ln 42
run math_sin 42
run math_cos 42
run math_sqrt 42
## std::path — POSIX lexical decomposition (allocation-free str views): basename/dirname/extension/
## stem/is_absolute across trailing-slash, dotless, and leading-dot cases.
run std_path 42
run ambient_string 42
## #355 alloc::string::push / push_str report the NEW byte length (Stdlib appendix §6: a fallible
## mutator with no natural result carries a usize count in its Ok arm — the new length), not the
## number of bytes appended. Both forwarded alloc::strbuf, whose writers report what they wrote.
## Rows cover repeated appends, an EMPTY push_str (unchanged length, not 0), the 1/2/3/4-byte UTF-8
## char widths, a growth across a reallocation, and a char as the first append.
run issue355_string_push_len 42
## alloc::vec accessors: at (bounds-checked Option read), first/last, swap_remove (O(1) unordered).
run vec_access 42
## #354 alloc::vec::reserve is fallible: a request that cannot be represented in `usize` returns
## Err(SizeTooLarge) instead of trapping (each of `len + additional`, the capacity doubling, and
## `new_cap * size(T)` was a bare checked operator and aborted with SIGILL). The no-op, ordinary
## growth, post-refusal-still-usable, and representable OutOfMemory rows are the controls.
run issue354_vec_reserve_overflow 42
## alloc::deque — a double-ended queue (ring buffer): push/pop both ends, wrap-around, growth (cap 2
## → forced doubling + re-linearize), front/back/dq_at reads.
run deque_ops 42
## #1302 — a multi-word enum or struct element read back through a generic container instance
## (`vec::get` at `Option(u64)`, deque `pop_front`/`pop_back` and hashmap `get` at a struct, a
## multi-payload enum and `Option(u64)`) kept one word. NON-VACUOUS: on the parent `1262da5d` (x86_64)
## the fixture stops with SIGSEGV (rc 139).
run issue1302_container_elem_enum 42
## #1334 — `deref(p) = o` with `o` a niche-folded `Option(ptr(T))` wrote a second word past the
## pointee. NON-VACUOUS: on the parent `1262da5d` (x86_64) the fixture returns 100.
run issue1334_folded_deref_store 42
## #1330: a `for` loop variable whose name an ended sibling scope bound keeps its own index word
run issue1330_for_var_reuses_name_scalar 42
run issue1330_for_var_reuses_name_struct 42
## #1364 — `Option(E).Some(deref(p))` through a pointer PARAMETER at a multi-word enum (concrete, generic
## at `T = EN`, generic at `T = Option(u64)`) lost the payload. NON-VACUOUS: on the parent `32f0f6e8`
## (x86_64) the fixture returns 100.
run issue1364_deref_param_enum_payload 42
## alloc::oset — an ordered set (sorted array): insert keeps it sorted + duplicate-free via a caller
## `less` comparator (binary search + tail byte-shift, growth), contains (O(log n)), sorted as_slice.
run oset_ops 42
run omap_ops 42
## alloc::omap with a MULTI-WORD STRUCT value type — insert out of key order (shifts + two grows) +
## overwrite, then read every field back through the `omap_values` slice. Guards the generic-aggregate
## `deref(ptr(V))` element store/shift (`deref(vd) = deref(vs)` / `deref(vslot) = value` with V a struct).
run omap_struct_value 42
## #1307 — a load/store through a `ptr(mut K)` local inside an instance at `K = i8` / `u16` moves the
## instance's width and sign, not a word: the shape of the `omap_insert` / `omap_grow` key moves
## (the parent overwrote the slots after the store and exits 10).
run issue1307_instance_ptr_width 42
## A generic enum-INSTANCE whose type-param monomorphizes to a MULTI-WORD STRUCT delivers the WHOLE
## payload through construction + return-register + match-binding: `Option(V)`/`Result(V, _)` with V a
## 2-word struct (from a by-ref struct param). Formerly truncated word 1 (same-fn bind) / crashed the
## compiler (checked slot-offset underflow reading a by-ref struct-param payload).
run generic_enum_struct_payload 42
## std::serialize — little-endian binary encode/decode over an arena: put/get for u8..u64, i8..i64,
## bool, f64 (bit-identical), and length-prefixed byte/str blobs through a bounds-checked Reader cursor.
run serialize_roundtrip 42
run enum_struct_payload 42
run enum_dot_match 42
run slice_param 42
run slice_struct_param 42
run slice_struct_local_arg 42
## #1181: nested for over Slice(u8) elements — the slice length survives the outer element binding
run_x86 issue1181_nested_for_slice_len 42
## #1182: an ANNOTATED struct-element view local `xs : Slice(P) = t[0..2]` reads as a local, not a param
run issue1182_annotated_view_local 42
run issue1243_call_elem_array 75
run issue1243_call_elem_wide 27
## #1289: a range view with a non-zero low bound over a byte-tier struct array (2-byte elements) starts
## at element `lo`, read, written and iterated (x86_64 at da8f96af: 1 and 1, the base scaled by a word)
run issue1289_byte_tier_view_lo 42
run issue1289_byte_tier_view_for 42
## its review row: a struct-element fixed-array PARAMETER keeps the by-value read (139 on the PR's first
## head f9a2e2d4; 132 before #1287, which bounds the loop by the static N).
run issue1182_for_array_param_agg 42
## #1287: `for` over a fixed-array PARAMETER of every element kind (str, word, struct, enum, u8, i8, f64)
run issue1287_for_array_param 42
## #1388: `for` over a byte-element fixed-array LOCAL (`[u8; N]`, `[i8; N]`): its bytes are packed in the
## frame, and the loop read the first frame word as a data pointer (139 on x86_64 at da8f96af)
run issue1388_for_local_u8_array 42
run issue1388_for_local_i8_array 42
## its review's blocking row: the same parameters indexed. #1287 gave a `str` element the two-word
## view kind (eek 4) and left the enum (eek 3, #1404), non-plain-scalar struct and float (eek 9)
## parameters with no bounds block at all, so `xs[i]` past the static N read the caller's memory and
## answered a word of it where the word, byte and plain-struct kinds trapped 132. One block now
## compares the raw index against `fixed_array_param_len` for every element kind of a `[T; N]`
## parameter; each unchecked kind owns a row here. The in-bounds control runs first in each fixture.
run_x86_trap issue1287_param_str_index_oob 132
run_x86_trap issue1287_param_enum_index_oob 132
run_x86_trap issue1287_param_struct_index_oob 132
run_x86_trap issue1287_param_f64_index_oob 132
## #1405: a struct/enum-element `Slice(P)` PARAMETER passed on to a call forwards its pointer to the pair
run issue1405_slice_param_forward 42
run slice_enum_param 42
## the .len FIELD (vs the .len() method) on a slice PARAM: must double-deref the caller's {ptr,len}
## block (was reading a garbage slot word). Scalar + str element.
run slice_len_field 42
## a str-ELEMENT Slice(str): the element binds eek 4 / stride 2, so a whole-value read (e := parts[i])
## and a field read (e.len) both deliver the full {ptr,len} pair (was a silent word-1 drop). Built over
## a raw mmap page (the up-growing shape std::os::args yields).
run slice_str_read 42
## a typed array-slice bound to a LOCAL (s := arr[lo..hi]) then passed as an ARG — must hand the callee
## the local's ADDRESS (block pointer), not word 0 (data ptr); else s.len read a garbage len. Scalar + str.
run slice_local_arg 42
## alloc::string::join over a Slice(str) — the str-element whole-value read inside a loop (bound to a
## local, passed to push_str), driven by `parts.len()` (the METHOD; `.len` field on a slice param is a
## separate, now-fixed miscompile). Verifies the joined result via as_str.
run str_join 42
run shift_ops 42
run bitwise_not 42
## narrow-width `~` masks to the operand width (`~213u8` = 42, not 0xFF…2A). x86-only (narrow arith).
## narrow `~` masking (the `x^(-1)` desugar → mask to operand width) on all four backends.
run narrow_bitnot 42
run linked_deref 42
run linked_walk 42
run deref_field_direct 42
run nested_enum_copy 42
run capture_array 42
run ambient_push_loop 42
run ambient_strmap 42
run comptime_match_bare 42
run implicit_typearg 42
run match_call_bind 42
run display_render 42
run display_nested 42
run display_brand 42
run display_brand_float 42
run display_enum 42
run display_generic_enum 42
run display_result 42
run display_tuple 42
run tuple_lit_arg 42
run tuple_mixed_value 42
run display_array 42
run display_nested_agg 42
run display_array_struct 42
run display_tuple_agg 42
run display_enum_multi 42
run println_enum 42
run print_one 42
run variadic_print 42
## §5 bare-prelude: a bare `print`/`println(...)` call injects std/fmt (the qualified form was
## already reachable) — closes the §3/§5 acceptance form `print("value = {}\n", 42)`.
run bare_prelude_print 42
run print_literal_hole 42
run print_str_hole 42
## I11 stdout golden over the three reported silent `str`-argument repros in STATEMENT position, where the
## failure left no trace at all: a view FIELD, a `sub(…)`/range/array-element view, and `println(s)`.
run_x86_out view_arg_print_out 42
run print_float_hole 42
run print_escape 42
run str_match 42
## base/str `trim`/`trim_start`/`trim_end` (ASCII-ws trimming → a str VIEW, no allocation) reached via
## the ambient `base::` root (a user program pulls `lib/base/str.al` by a `base::str::…` / `strm :=
## base::str` reference — the third lib tier alongside `alloc::`/`std::`).
run str_trim 42
## base/str trim_matches / trim_start_matches / trim_end_matches: strip a specific byte (views).
run str_trim_matches 42
## base/str ASCII case folding (allocation-free, byte-level): eq_ignore_ascii_case + to_ascii_lower/
## upper + the is_ascii_* classifiers, via the base:: root.
run str_case 42
## base/str search + parse, now `pub` (were defined but unreachable): starts_with/ends_with/contains_str/
## count_str/find_str/index_of/parse_uint/parse_int/str_cmp, via the base:: root.
run str_search 42
## base/str right-to-left search: rindex_of (last byte) + rfind_str (last substring).
run str_rsearch 42
## base/str strip_prefix/strip_suffix (str views): peel a known lead/tail if present, else unchanged.
run str_strip 42
## base/str byte helpers: count_byte + common_prefix_len (allocation-free).
run str_byte_ops 42
## base/char classification + folding, now pub: is_digit/is_alpha/is_alnum/is_whitespace/is_hex_digit,
## to_lower/to_upper (ASCII), hex_value (Option(u32)), via the base:: root.
run char_class 42
## Issue #364 library half: `base::char::to_char` is `pub`, so the §4.6 conversion-constructor that
## Stdlib §3.2 gives to `char(n)` is in scope at a call site (§4.6 "Scope, not coherence"; TYP-14).
## On the parent the qualified call was refused by `check` on all four backends.
run issue364_to_char_pub 42
## base/slice READ-ONLY functional toolkit (len/reduce/count_if/any/all/contains/find/first/last, fn-value
## predicates) + base/cmp min/max/clamp — now pub. Slices passed directly (arr[0..N]).
run slice_toolkit 42
## a GENERIC index WRITE s[i]=x on a Slice(T) param — the element T is now substituted at bind so the
## param binds by-ref (was is_ref=false → the write overwrote the slot / a read returned the block ptr).
run slice_generic_write 42
run_rv64 slice_generic_write 42
## Issue #213 residual: RV64/Linux same-module monomorphized Slice(u32) parameter write. The fixture
## checks the write, neighbouring elements, and read-after-write; its row-private control checks OOB.
run_rv64 slice_generic_u32_write 42
issue213_rv64_slice_controls_test
## The AArch64 generic Slice(T) write path is also used transitively by base::slice::sort's sift_down.
run_a64 slice_generic_write 42
## §7.2: a fn RETURNING Slice(T) by value — was a silent miscompile (bound as a bare scalar → .len read 0, [i]
## garbage; bind did NOT fix it). Now binds an ek-5 {ptr,len} slice; direct `.len`/`.ptr` read %rdx/%rax, direct
## `f(…)[i]` fails loud (bind first). a64/rv64/wasm trap. = 42.
run slice_return_byvalue 42
## `.len`/`.ptr` taken DIRECTLY on a str-returning CALL was 0 in every operand position while the bound form
## `s := rd(); s.len` was right — the two spellings disagreed. (The Slice-returning-call case was already handled;
## this adds the str pair beside it.)
run str_ret_call_field 42
## a bare `Slice(` in a file with no other prelude trigger did not pull in lib/base/slice.al, so a `Slice(T)`
## FIELD silently sized as ONE word (.len read 0 and the next field overlapped) — while the same program with
## any `Option` mention worked. The trigger is vetoed by a file-local `Slice :=` so self-declared Slices win.
run bare_slice_field 30
## INDEXING a 2-word pair FIELD (`Slice(T)` / `str`) was two independent silent faults: the READ applied inline
## `[T; N]` math (field word 0 + i*stride) to a {ptr,len} pair, and the STORE gave every range slice the str
## BYTE-view reading, so `S(v = xs[0..3])` stored xs's first ELEMENT as the data pointer. `.len` is `hi-lo` either
## way — which is exactly why the existing .len fixtures stayed green over the bug. A `str` field indexed by [i]
## returned the LEN word. Distinguished from an inline array field by the field's declared type span, so the
## arr_field_elem_* / arr_elem_agg_* paths are byte-identical.
run slice_field_elem 66
## the same pair field read through a BY-REFERENCE struct param (a wide param is a pointer, so `.len` must load
## through it) — was 0.
run slice_field_byref 56
## `return xs[lo..hi]` from a `-> Slice(T)` fn: Expr::Slice had no emit_struct_value arm and delivered 0.
run slice_range_return 36
## #1181 — a `[str; N]` / `[Slice(u8); N]` element and a `Slice(Slice(u8))` param element are the two-word
## view pair (Types §7), whatever the literal element's syntax. NON-VACUOUS on the parent at 1262da5d (x86_64):
## the first, third and fourth were refused, the second exited 20, the fifth trapped (132). A wider
## `Slice(T)` element is refused where it is declared until an index into it loads a `T` (#1341).
run slice_array_elem_len 23
run slice_slice_param_index 32
run slice_array_elem_view_locals 23
run str_array_elem_vars 23
run slice_view_local_field 33
build_reject_has reject_slice_wide_array_elem "supported on x86_64 only for Slice(u8)"
build_reject_has reject_slice_wide_param_elem "supported on x86_64 only for Slice(u8)"
## #1181 — `t[i] = <view>` stores the whole pair into a `[Slice(u8); N]` / `[str; N]` element. NON-VACUOUS on the
## parent (main d09e472b, x86_64): the Slice store was refused, and the str store kept the old length (exit 1).
run slice_array_elem_store 42
run str_array_elem_store 42
## #1349 — `.len` on an element of a `[Slice(u8); N]` struct field: the parent exited 2 (due 23); refused, located.
build_reject_has reject_view_field_array_len "is not supported on x86_64 (#1349)"
## COMPILER SIGSEGV at CHECK time (139) on `t := s` where `s : Slice(T)` is a PARAM: a fresh `x := <value>`
## binding seeded the local's type-NAME span from the PACKED `Result(Ty, CheckErr)` carrier, which keeps only the
## TAG — so ns/nl were stack garbage (typically a whole ABSOLUTE address). `Slice` resolves to a NOMINAL struct
## decl, which armed the leak probe and made it dereference that garbage. The frozen seed carries the same
## line and the same out-of-bounds read; it just lands on a benign word — latent UB in BOTH compilers, not a
## regression. Note `Slice(u8)`/`Slice(u32)` param copies are CORRECT today, which is why no blanket reject was
## added: it would refuse spec-valid working code. 4 + 7 = 11.
run slice_param_copy_local 11
## #1180 — a range slice `xs[lo..hi]` of a `Slice(T)` PARAM (bound, indexed, iterated; u64, str and struct
## elements) is a view of the param's elements. The range base was the caller's {ptr, len} block, not its
## data pointer. NON-VACUOUS on the parent at 9b9fea98 (x86_64): they exit 30, 30, 0 and 0.
run slice_param_range_u64 21
run slice_param_range_for 21
run slice_param_range_str 21
run slice_param_range_struct 46
## #1180 review: a range of an ANNOTATED struct-element view LOCAL `ys : Slice(P) = t[0..3]` is not a
## parameter's range (`is_param`, #1182). 46 on the parent; the first #1180 head crashed (139).
run slice_view_local_annotated_range 42
## a plain Var-to-Var copy of a VIEW (`t := s` for a `str` / `Slice(T)`) matched NO aggregate branch — a str slot
## (ek 4) and a slice slot (ek 5) both report ek 0 from var_agg_info — so only ONE word was reserved and stored:
## `t.len` read the neighbouring slot (0), and for a PARAM source the single stored word was the block ADDRESS,
## so the data pointer was wrong too. Narrow elements survived by accident: bind_param only recognizes a view for
## a known-scalar element set, so `Slice(u8)`/`Slice(u32)` bound as an ordinary 2-word STRUCT and copied fine —
## the fixture locks those widths as must-stay-correct. THIS FIX NEEDED A RESEED: the compiler's own source hit
## the bug in four places (`mut r := ""` … `r = nn` left len 0, so `if r == ""` was ALWAYS TRUE and the
## param-derived narrow type was silently discarded in aarch64/riscv64/wat; and a per-profile flag override took
## the default's length in cli.al). Copy-then-index and `Slice(Pt)` went from loud rejects to correct.
run view_var_copy 42
run view_var_reassign 11
## `q := s.ptr; deref(q)` loaded 8 BYTES because the slot carried no pointee type. It only LOOKED correct in
## return position — the exit code truncates mod 256 back to the first byte — while a comparison saw the full
## word and took the wrong branch. (A textbook case of the mod-256 gotcha masking a real bug.)
run view_ptr_deref_byte 100
## #340 / Grammar §2.5 — whitespace before `:` / `:=` does not move a typed local's layout or an
## inferred byte pointer's load width across the old 512-byte recovery window. NON-VACUOUS: 0 and 1 at
## the 502- and 508-space bindings on `8f1dba16` / `88890003` (x86_64).
run issue340_window_typed_array 42
run_x86 issue340_window_byte_ptr 42
## Types §6.4/§4.5: a raw pointer carries no arithmetic indexing of its own, so `p[i]` on a scalar-pointer local
## must be REJECTED, not read. Five spellings used to leaq the pointer's own frame slot and read the surrounding
## frame (0 / a neighbouring element / 95 / 80 / 104). Working spellings: deref(p), bytes(s)[i], Slice(u8)(…)[i].
build_reject_has reject_index_scalar_ptr "indexing a SCALAR local/param"
## Types §6.4 / Grammar §3.4 (#425): the untyped element-address TAIL of `emit_index_addr` used to
## resolve a base it could not name to frame slot 0 and read the caller's own frame. Nine spellings were
## silent wrong values (`xs[lo..hi][i]` 0 not 42, `s[lo..hi][i]` 6 not 98, an array-slice store lost,
## `[a,b,c][i]` 0, `deref(p)[i]` 0, `(if c {xs} else {ys})[i]` 0, `ptr(xs)[i]` 0, `Slice(T)(…)[i]` 0, a
## global `[str; N]`'s `G[i][j]` 5 not 90); the tail now refuses and names the line. A census on the
## parent measured 1161 arrivals at that tail (1144 over `test/*.al`, 17 over `src/` + `lib/`), every one
## a name-matched `Var`, so no working shape moves — `index_base_tail_controls` pins fifteen of them,
## nine reaching the tail and six claimed by a recognizer above it, each with its own failure code. The
## non-x86 tails are separate code and untouched: they still emit for this shape and TRAP at runtime
## (a133/rv133/wasm134), which is the acceptable half of correct-or-trap, so no `emit_reject_has` row.
build_reject_has reject_index_base_not_a_place "index BASE is not a named array/slice place"
## Issue #495 — the two shapes the str-element array GLOBAL fix leaves as located refusals rather than
## silent wrong values. (1) A whole-element WRITE `G[i] = <str>`: the only store arm that could claim it
## is the scalar one, which puts ONE word at `LABEL + i*8` — element 0's LENGTH word for `G[1]` — so it
## corrupts a neighbour and leaves the named element untouched. On the parent that corruption was masked
## because no element read worked either; with the read correct it would surface as a plausible byte.
## (2) A MIXED array global whose first element is a str and whose later ones are not: element 0 fixes
## the 2-word stride, and sema accepts the mixed literal, so the emitter refuses instead of imaging two
## widths. Both compiled with rc 0 on the parent. The non-x86 tails are separate code and untouched.
build_reject_has reject_global_str_array_elem_write "scalar store would write one word mid-element"
build_reject_has reject_global_str_array_mixed_elems "MIXES \`str\` elements with non-str ones"
run_x86 index_base_tail_controls 42
check_accept index_base_tail_controls
## Grammar §3.4 / Types §9.4 (#422): a RANGE SLICE used DIRECTLY as an index base, `xs[lo..hi][i]`, is
## one primary plus two postfix steps and needs no intermediate binding. It answered frame slot 0's
## word (`xs[1..3][0]` -> 0, not 42) until #425 made that refusal loud; the recognizer above the tail
## now composes the element address off `emit_arr_slice_pair`'s {ptr, len}, so the direct and the bound
## spelling name the same byte. `index_base_tail_controls` rows 16-34 pin the values — `lo > 0` so an
## ignored offset cannot pass, and a length-1 view whose length and element differ so returning the
## length cannot pass either. The OUT-OF-VIEW index is a separate row because it TRAPS: the view's own
## runtime length is the bound, so index 2 of a 2-element view raises SIGILL (132) instead of reading
## `xs[3]` = 55 past the view. Both rows are x86-only; the non-x86 tails are separate code, still emit
## a fail-loud trap for this shape (a133 / rv133 / wasm134) and are unchanged.
run_x86_trap arr_slice_direct_index_oob 132
## #1274: an out-of-range index into a view LOCAL of any non-scalar element kind traps on x86_64
run_x86_trap issue1274_struct_view_oob_field 132
run_x86_trap issue1274_struct_view_oob_copy 132
run_x86_trap issue1274_struct_view_oob_store 132
run_x86_trap issue1274_struct_view_oob_annotated 132
run_x86_trap issue1274_enum_view_oob 132
run_x86_trap issue1274_str_view_oob 132
run_x86_trap issue1274_ptr_view_oob 132
run_x86_trap issue1274_f64_view_oob 132
run issue1274_view_in_range 42
check_accept arr_slice_direct_index_oob
## Grammar §3.4 / Types §9.4 (#422), the NON-x86 residual. The paragraph above described the tree
## before this: aarch64, riscv64 and WAT had no lowering for `xs[lo..hi][i]` at all, so every arm of
## their `Expr::Index` chains — each of which keys on a bare `Var` base — missed an `Expr::Slice`
## base and the shape reached their fail-loud default (measured on `main` `d590e90`: a133 / rv133 /
## wasm134, while `v := xs[lo..hi]; v[i]` answered 42 on the same compiler). Each of the three now
## composes the element address off the {ptr, len} its OWN slice-binding path already stores, under
## one shared claim rule (`lower_ctx::direct_slice_index_claim`).
##
## The value rows come first, on all four backends, because a trap is not the pass condition here:
## the direct and the bound spelling must name the SAME byte. The fixture's codes name the wrong
## ANSWERS a partial fix produces (a zero, `lo` ignored, one element either side, the view's length)
## rather than only the failing line (#386), and it carries the WASM scratch-local control — bounds
## and index each recovered through another checked index in one expression.
run issue422_direct_range_slice_index 42
run_a64 issue422_direct_range_slice_index 42
run_rv64 issue422_direct_range_slice_index 42
run_wat issue422_direct_range_slice_index 42
check_accept issue422_direct_range_slice_index
## The OUT-OF-VIEW index on the three non-x86 backends. These rows pass on the parent too — it
## trapped for a DIFFERENT reason (no lowering at all) — so they are a CONTROL, not the regression
## evidence: they are what keeps the new bounds check honest, because without them nothing asserts
## that index 2 of a two-element view still traps on a64/rv64/wasm rather than quietly reading
## `xs[3]` = 55. The unchecked half of the same address math (55, not a trap) is asserted as a value
## in `issue422_direct_range_slice_index`. The codes differ from x86's 132 because the trap
## instruction does: `brk` raises SIGTRAP (133) and wasmtime's `unreachable` exits 134.
run_a64 arr_slice_direct_index_oob 133
run_rv64 arr_slice_direct_index_oob 133
run_wat arr_slice_direct_index_oob 134
## Grammar §3.4 / Types §6.4 / appendix 160 §3.5 (#422), the PACKED BYTE element — the last element
## kind for which the two spellings of ONE access still disagreed on x86_64. `xs[lo..hi][i]` with
## `xs : [u8; N]` (and `[i8; N]` / `[bits8; N]`) was REFUSED at compile time by the located refusal
## below the recognizer, while `v := xs[lo..hi]; v[i]` answered 42 / 93 on the same compiler
## (measured on `main` `c00eae90`, seed 0.2.21, native x86_64). The element is now read through the
## view's OWN `{ptr, len}` pair at the element's OWN width: `emit_arr_slice_pair` already scales `lo`
## by 1 for a packed byte kind, and the load is `movzbq` / `movsbq` at `(%rbx,%rax,1)` — Types §6.4's
## "the stride is `T`'s size rounded up to its alignment; element access is `base + i × stride`", where
## `sizeof(u8)` is one byte. x86_64 is the only backend this moves: aarch64, riscv64 and WAT store
## `[u8; N]` one WORD per element and already answered 42 / 93 both ways, so their rows are CONTROLS
## that they do not move, and the x86_64 `run` row is the regression. Float (eek 9) and struct/enum
## (eek 2/3/7) elements keep their existing located reject / fail-loud trap and stay with #422/#494.
run issue422_direct_range_slice_byte_index 42
run_a64 issue422_direct_range_slice_byte_index 42
run_rv64 issue422_direct_range_slice_byte_index 42
run_wat issue422_direct_range_slice_byte_index 42
check_accept issue422_direct_range_slice_byte_index
## The OUT-OF-VIEW index of the same packed byte view: the bound is the VIEW's runtime length, so
## index 2 of {42, 93} TRAPS (x86_64 132 `ud2`) instead of reading `xs[3]` = 55 past the view. On the
## parent x86_64 never reached the trap — the build was refused — so this row is a regression there
## too; a64/rv64/wasm trapped 133/133/134 on the parent for their own reason and are CONTROLS. The
## `unchecked` half of the same address math (55, no trap) is a value row in the fixture above.
run_x86_trap issue422_direct_range_slice_byte_oob 132
run_a64 issue422_direct_range_slice_byte_oob 133
run_rv64 issue422_direct_range_slice_byte_oob 133
run_wat issue422_direct_range_slice_byte_oob 134
check_accept issue422_direct_range_slice_byte_oob
## BYTES bounded return ABI: `[u8; N]` with 1 <= N <= 16 is returned as one or two packed words and
## indexed both after binding and directly. The bound form remains x86-only; the direct form is also
## covered on AArch64 by its matching x0/x1 carrier. The wider/non-u8 direct forms below remain located rejects.
run_x86 array_return_bound_u8 42
check_accept array_return_bound_u8
run_x86 array_return_direct_u8 42
check_accept array_return_direct_u8
run_a64 array_return_direct_u8 42
## BYTES increment: the packed return carrier extends to two words for 9..16 u8 elements. The two
## direct rows deliberately sum a HIGH-word read (index 8 / 15) with a LOW-word read (index 2, value 5)
## to 47: the new x86 `cmpq $8, %rcx` / AArch64 `cmp x0, #8` word selector has a low branch that a
## last-index-only fixture never enters, so a lowering that answered from the high word for every
## index would pass. 47 is distinct from 42, from 5, from a doubled high read and from a doubled low one.
run_x86 array_return_bound_u8_9 42
check_accept array_return_bound_u8_9
run_x86 array_return_bound_u8_16 42
check_accept array_return_bound_u8_16
run_x86 array_return_direct_u8_9 47
check_accept array_return_direct_u8_9
run_x86 array_return_direct_u8_16 47
check_accept array_return_direct_u8_16
run_a64 array_return_direct_u8_9 47
run_a64 array_return_direct_u8_16 47
run_x86 array_return_forward_u8_16 42
check_accept array_return_forward_u8_16
run_x86 array_return_arg_u8_16 42
check_accept array_return_arg_u8_16
## I11 / Types §6.4 / OP-3: unsupported fixed-array RETURN shapes still reject rather than truncating a
## result or treating return registers as an inline array. The mutable `k` locks dynamic-index diagnostics.
build_reject_has reject_index_call_array_return "unsupported fixed-array return shape"
build_reject_has reject_index_call_array_return_i8_4 "unsupported fixed-array return shape"
build_reject_has reject_index_call_array_return_u8_17 "unsupported fixed-array return shape"
build_reject_has reject_bind_array_return_u8_17 "unsupported fixed-array return shape"
## `.len` of a STRUCT-element slice LOCAL read the first element's SECOND word (a silent wrong length; the slot's
## sns/snl hold the element TYPE span so it fell to the by-ref double-deref). Locks .len / .len() / an offset view
## against a scalar-element local and a Slice(Pt) PARAM.
run slice_struct_elem_len 19
## the MUTATING base::slice ops (now pub): sort / sort_by (comparator) / map_in_place / filter_into.
run slice_mutate 42
## Bounded AArch64 generic-library mono slice: injected base::slice::sort on a scalar Slice(T).
## The other injected generic slice entry points remain deliberately gated.
run a64_generic_slice_sort 42
run_a64 a64_generic_slice_sort 42
## appendix §160 sort CONFORMANCE: an introsort-class algorithm (a quadratic worst case is
## NON-CONFORMING) — was a selection sort (O(n²)); now heapsort (O(n log n) worst-case). Locks
## correctness on the adversarial reversed input + duplicates + edges + sort_by + a 20k reversed sort.
run sort_conformance 42
## an ENUM-returning call passed DIRECTLY as an argument (use(mk(...))) — the enum dual of a struct-
## returning call arg: emit_arg materializes the disc+payload into an agg-temp and passes it by-ref
## (was the scalar path → word-0-only → crash).
run enum_ret_call_arg 42
## a str payload in a GENERIC enum instance (Option(str)): the 2-word {ptr,len} rides both payload
## registers (was truncated to word 0 → the len came back 0). str-var, str-literal, and None arms.
run option_str_payload 42
## a str-returning call passed DIRECTLY as an argument (trim_end(trim_start(s)), takes(trim(s))) — the
## str dual: materialize {ptr,len} into an agg-temp, pass by-ref (was scalar path → garbage len/crash).
run str_ret_call_arg 42
## allocating str utilities in alloc::string (to_ascii_lowercase/uppercase/replace → a NEW owned
## String over the arena), read back through as_str (owned→borrowed str bridge; constructed via
## str_at, since an aggregate→aggregate bitcast drops word 1).
run str_alloc 42
run option_result_transform 42
run tail_enum_match 42
run generic_enum_ret 42
run enum_sret_wide 42
## enum-return ABI beyond 2 words: a call returning an enum whose payload is itself a MULTI-WORD enum
## (`R.Fail(Err.Bad(x))`) delivers + stages the WHOLE payload, not just its word 0 (inner disc). Both
## the intermediate-binding (`r := run(); match r`) and the direct (`match run()`) staging paths.
run enum_ret_nested_payload 42
run enum_ret_nested_direct 42
run bitcast_ptr_struct 42
run bitcast_ptr_struct_deref 42
run slice_struct_over_arena 42
run subword_ptr_deref 42
## Issue #345: the permitted token spacing inside a `ptr( … )` bitcast target must resolve the same
## one-byte pointee as the canonical spelling. A regressed spelling reads a full word (298) and
## returns its own code, so this row names which spelling widened rather than only that one did.
run issue345_ptr_target_spacing 42
## Issue #441: an integer→POINTER `bitcast` must LOWER on aarch64 and riscv64, not answer with a
## fail-loud stub. The `run` row is the x86_64 verdict and the sweeps' corpus entry; the explicit
## `run_a64`/`run_rv64` rows are what can FAIL on the parent, because a clean trap is an ACCEPTED
## sweep verdict and a corpus row records whatever it observes — neither can turn 133 into a failure.
## Both preserved pointer arms are covered: a sub-word pointee, and a pointer-to-user-type pointee
## (whose file carries no wasm assertion — wasm still stubs that arm and traps, which the sweeps accept).
run issue441_bitcast_int_to_ptr 42
run_a64 issue441_bitcast_int_to_ptr 42
run_rv64 issue441_bitcast_int_to_ptr 42
run issue441_bitcast_int_to_ptr_struct 42
run_a64 issue441_bitcast_int_to_ptr_struct 42
run_rv64 issue441_bitcast_int_to_ptr_struct 42
## Issue #441 (control): the third preserved non-scalar target — a bare USER TYPE name — is NOT one
## machine word and has no aggregate-value path on aarch64/riscv64, so it must stay fail-loud there
## rather than become a wrong value. 133 is the SIGTRAP status of that located fence, not an exit code.
run issue441_bitcast_aggregate_target_fence 42
run_a64 issue441_bitcast_aggregate_target_fence 133
run_rv64 issue441_bitcast_aggregate_target_fence 133
run ptr_ret_infer 42
run ambient_hashmap_value 42
run option_map 42
run generic_3param 42
run size_scalar_tparam 42
run result_map 42
run result_and_then 42
run ufcs_option_expect 42
run result_unwrap_ufcs 42
run result_method_dispatch 42
run result_ok_ufcs 42
run result_map_ufcs 42
run option_map_ufcs 42
run option_map_ufcs_struct 42
build_reject_has reject_map_ufcs_direct_struct "match recv.map(f)"
## #1212 — `Option(T).Some(deref(p))` of a multi-word struct (`vec::get` / `try_at` / `pop`, a pointer
## parameter, a local store) delivered word 0 alone. NON-VACUOUS: on the parent `992bd767` (x86_64) the
## fixture returns 100. The direct `match vec::get(S, …)` stays refused, now naming what it refuses, and
## a payload wider than six words is refused at its constructor; both located (generated programs).
run issue1212_option_deref_struct 42
## #1212 / Modules §4.1 — `vec::get` through a type alias of a three-word struct keeps every field; the
## direct `match` is refused, naming a direct `match` on a generic call. NON-VACUOUS: 3 on `cdcecb5c`.
run_x86 issue1212_alias_vec_get 42
build_reject_has issue1212_alias_vec_get_direct_reject "truncates the scrutinee to its first word"
issue1212_located_refusals_test
issue1809_deref_arr_refusals_test
run unwrap_bound_generic_call 42
build_reject_has reject_unwrap_bound_paramladen_call "implicit-UFCS call to a multi-type-parameter"

# Grammar §4 operator precedence & associativity conformance.
# NOTE: keep these table lines comment-free — the *_sweep.sh scripts `read -r _ name want` from
# `^run [a-z]` lines and would fold a trailing comment into `want`.
# bitwise_precedence: `a | b & c` must group `a | (b & c)` = 42 (distinct tiers &>^>|), not the old (a|b)&c = 2.
run bitwise_precedence 42
# reject_chained_comparison: comparisons are non-associative — `a < b < c` must be a Parse-stage reject.
build_reject_has reject_chained_comparison "comparison operators are non-associative"
# cmp_paren_pair: a parenthesized `(a<b) == (c>d)` pair must NOT be false-rejected by the non-assoc guard.
run cmp_paren_pair 42

# tracer: the WASM→WAT backend round-trips integer arithmetic through wat2wasm+wasmtime.
check_reexport_wat
run_wat wasm_add 42
run_wat wasm_sub 42
run_wat wasm_mul 42
run_wat wasm_div 42
run_wat wasm_param 42
run_wat wasm_call 42
run_wat wasm_nested_call 42
run_wat wasm_if 42
run_wat wasm_bool 42
run_wat wasm_cmp_value 42
## #716 — `bool` is not an arithmetic operand (Types §4.2/§4.3); `check_expr`'s `Bin` arm refuses it
## now that it runs. The parent accepted this and ran it to 42.
check_reject reject_bool_int_arith
build_reject reject_bool_int_arith
## #716 — `bitcast(i64, <bool>)` is not an equal-width reinterpretation (Types §4.4); once the operand's
## `bool` type is computed the `i64` function refuses it. The parent accepted it.
check_reject reject_bitcast_bool_to_word
## #726 — an array literal is not a scalar struct-field value (Types §9.4); `check_expr`'s `ArrayLit` arm
## types it now that it runs. The parent accepted it.
check_located reject_struct_field_array_lit 9
build_reject reject_struct_field_array_lit
## #726 — a call's result has its callee's declared type (Types §4.2/§4.3); `check_expr`'s `Call` arm
## answers it now that it runs. The parent accepted this and ran it to 42.
check_located reject_call_result_bool_arith 8
build_reject reject_call_result_bool_arith
## #726 — a field read has the field's declared type (Types §4.2/§4.3); `check_expr`'s `Field` arm
## answers it now that it runs. The parent accepted this and ran it to 42.
check_located reject_field_bool_arg 7
build_reject reject_field_bool_arg
## Issue #725 — a CALL used as an arithmetic or comparison operand takes the callee's declared result
## signedness on every backend. On the parent aarch64/riscv64/wasm divided a negative `i64` result
## unsigned (185 / 1), took its `%` unsigned (103), and compared a `u64` result signed (1).
run issue725_call_div_signed 42
run_wat issue725_call_div_signed 42
run_a64 issue725_call_div_signed 42
run_rv64 issue725_call_div_signed 42
run issue725_call_mod_signed 42
run_wat issue725_call_mod_signed 42
run_a64 issue725_call_mod_signed 42
run_rv64 issue725_call_mod_signed 42
run issue725_call_cmp_unsigned 42
run_wat issue725_call_cmp_unsigned 42
run_a64 issue725_call_cmp_unsigned 42
run_rv64 issue725_call_cmp_unsigned 42
## #765 / Types §3.2 — `/` and `%` with an `i64` struct field (of a local, a parameter or a call
## result) divide signed. NON-VACUOUS: the twins answered 1 at `b8cf45d`, x86_64 answered 1 on the
## call-result field at `3e5d7b4`.
run issue765_signed_field_div 42
run_wat wasm_locals 42
run_wat wasm_local_mix 42
run_wat wasm_reassign 42
run_wat wasm_while 42
run_wat wasm_stmt_if 42
run_wat wasm_loop_sum 36
run_wat wasm_factorial 120
## cross-backend: existing scalar programs must agree x86_64 (run) == WASM (run_wat)
run_wat smoke 42
run_wat signed_local_divmod 42
run_wat int_literal_float_unchecked 99
run_wat int_literal_float_module_const 99
run_wat module_const_shadowed_name 99
run_wat issue597_shadowed_const_struct_field 99
run_wat issue1495_local_shadow_const_struct_expr 99
run_wat bitcast_cmp_signedness 99
run_wat inline_call 42
run_wat stack_args 42
run_wat early_return_result 42
run_wat module_mut_global 42
run_wat module_const 42
run_wat scalar_ops_library 42
run_wat int_cmp_library 42
run_wat checked_wat_shift_oob 134
run_wat unchecked_wat_shift_mask 42
run_wat section_global 42
run_wat bool_literal 42
run_wat check_typed_local 42
run_wat wasm_struct 42
run_wat wasm_struct_assign 42
run_wat wasm_struct_param 42
run_wat wasm_struct_return 42
run_wat wasm_struct_return_mut 42
run_wat wasm_nested_field 42
run_wat wasm_nested_field_write 42
run_wat wasm_enum 42
run_wat wasm_enum_payload 42
run_wat wasm_enum_param 42
run_wat wasm_enum_return 42
run_wat wasm_enum_global 42
run_wat wasm_enum_global_payload 42
run_wat wasm_value_match 42
run_wat wasm_value_match_local 42
run_wat enum_global_direct_match 42
run_wat wasm_array 42
run_wat wasm_array_index 42
run_wat wasm_struct_global 42
run_wat module_struct_const 42
run_wat module_mut_struct_global 42
run_wat wasm_stmt_match 42
run_wat wasm_struct_lit_arg 42
run_wat wasm_enum_lit_arg 42
run_wat agg_call_arg 42
run_wat ufcs_call_recv 42
run_wat ufcs_call_args 42
run_wat_out wasm_println 'hello, wasm' 42
run_wat_out wasm_print_multi 'abc' 42
run_wat_out wasm_print_val 'val = 42' 42
run_wat_out wasm_print_two '40 and 2' 42
run_wat_out wasm_print_escape $'a\nb\nc' 42
run_wat_out wasm_print_tpl_nl $'val = 42\nx' 42
## Issue #443 — the WAT `{}` hole renderer against the x86_64 golden (see the x86 row above).
run_wat_out print_hole_signed_render "$print_hole_signed_want" 42
## Issue #457 — the same four backends against the #457 golden (see the x86 row above).
run_wat_out print_hole_signed_shapes "$print_hole_shapes_want" 42
## Issue #486 — the same four backends against the #486 golden (see the x86 row above).
run_wat_out print_hole_unary_minus "$print_hole_minus_want" 42
run_wat_out print_tail_no_result $'k = 42\ndone' 0
run_wat operator_compare 42
run_wat hex_literal 42
run_wat wasm_nested_local 45
run_wat wasm_value_match_local_decl 42
run_wat cross_match_local 42
run_wat wat_loop_expr_value 42
run_wat wat_labeled_value_break 25
run_wat wat_labeled_value_break_aggregate 134
run_wat wat_labeled_value_break_ptr_bitcast 134
run_wat wat_labeled_value_break_global_bitcast 134
## #2193, #2049: what is used only in a `break` value, in the body of a value loop, or in the place of a
## field store is emitted. The parent failed each at the linker; a defaulted argument in a value loop's
## body was dropped instead (2 for 40).
run issue2193_break_value_call 42
run_a64 issue2193_break_value_call 42
run_rv64 issue2193_break_value_call 42
run_wat issue2193_break_value_call 42
run issue2193_loop_value_body 42
run_wat issue2193_loop_value_body 42
run issue2193_loop_value_literals 42
run_wat wat_commented_bitcast 134
run_wat wat_target_comment_bitcast 134
run_wat wat_inline_comment_bitcast 134
run_wat wat_grouped_comment_global_bitcast 134
run_wat wat_labeled_break 21
run_wat wat_labeled_continue 21
## Issue #44: named continue targets the outer statement while and range-for; value-loop and other
## unsupported control-flow paths remain covered by their existing fail-loud corpus rows.
run_wat loop_expr_labels 42
run_wat for_break_labels 42
check_backend_determinism
check_large_source
check_ir_dev_verb
check_ir_build
check_trap_names
check_sign_census
check_sema_lib_bodies
check_sema_ct_records
check_sema_spell_records
check_twin_package
check_twin_package_env
check_twin_build_flag
## aarch64 backend (scalar kernel): cross-validate against the same expected exits as
## the x86_64 / WASM backends — literals, params, locals+reassignment, arithmetic/comparison/bitwise,
## direct calls, value+statement `if`, `while`, `return`.
run_a64 smoke 42
run_a64 wasm_param 42
run_a64 wasm_call 42
run_a64 wasm_nested_call 42
run_a64 wasm_locals 42
run_a64 wasm_reassign 42
run_a64 wasm_if 42
run_a64 wasm_cmp_value 42
run_a64 wasm_bool 42
run_a64 wasm_stmt_if 42
run_a64 wasm_while 42
run_a64 wasm_loop_sum 36
run_a64 wasm_factorial 120
run_a64 signed_local_divmod 42
run_a64 int_literal_float_unchecked 99
run_a64 int_literal_float_module_const 99
run_a64 module_const_shadowed_name 99
run_a64 issue597_shadowed_const_struct_field 99
run_a64 issue1495_local_shadow_const_struct_expr 99
run_a64 bitcast_cmp_signedness 99
## I11/CG-7 scoping: `unchecked` drops the aarch64 div-by-zero guard → raw `sdiv x,x,0` = 0.
run_a64 unchecked_div_zero 0
## `unchecked` drops the guard, so these document HARDWARE behaviour and legitimately differ per target
## (Concurrency §6.2): x86 faults, a64 yields 0 / MIN, rv64 yields all-ones / MIN.
run_a64 unchecked_udiv_zero 41
run_a64 unchecked_rem_zero 41
run_a64 unchecked_div_min_neg1 41
run_x86 unchecked_udiv_zero 136
run_x86 unchecked_rem_zero 136
run_x86 unchecked_div_min_neg1 136
## I11/CG-8 scoping: `unchecked` drops the aarch64 `+` overflow guard → raw `add` wraps u64 MAX+1 = 0.
run_a64 unchecked_add_ovf 0
## I11/CG-8 scoping for `*`/`-`: `unchecked` drops the guard → 6148914691236517206*3 wraps to 2; 0-214 low-byte 42.
run_a64 unchecked_mul_ovf 2
run_a64 unchecked_sub_ovf 42
## wasm delivers main's result MODULO 256 like the OS does (#683); before, `proc_exit` got the whole
## word (2^64 - 214) and wasmtime refused it with exit 1.
run_wat unchecked_sub_ovf 42
run_a64 inline_call 42
run_a64 stack_args 42
run_a64 stack_float_args 42
run_a64 early_return_result 42
run_a64 module_const 42
run_a64 module_mut_global 42
run_a64 section_global 42
run_a64_symbols issue41_a64_fn_mangling 42 std__probe__answer issue41_a64_fn_mangling__main
## §8.2 aarch64 value structs (scalar fields): construct `p := S(f=…)`, field read `p.f`, field write,
## and struct PARAMS by-reference (read-only; a field write through a param traps).
run_a64 wasm_struct 42
run_a64 wasm_struct_assign 42
run_a64 wasm_struct_param 42
## §8.2 aarch64 enums: construct {disc, payload}, value match on discriminant with PAYLOAD BINDING
## (E::Some(x) => x); statement-body arms deferred (fail-loud). wasm_enum unit match; wasm_enum_payload
## binds and uses the payload.
run_a64 wasm_enum 42
run_a64 wasm_enum_payload 42
run_a64 wasm_stmt_match 42
## §8.2 aarch64 arrays: construct `a := [e0,…]` (frame slots) + `a[i]` read + `a[i] = v` (runtime index).
run_a64 wasm_array 42
run_a64 wasm_array_index 42
## §8.2 aarch64 nested locals (tree-wide slot resolution): `:=` in while/if/match-arm bodies.
run_a64 wasm_nested_local 45
run_a64 wasm_value_match_local_decl 42
run_a64 cross_match_local 42
run_a64 issue345_narrow_signed_bitcast 42
run_rv64 issue345_narrow_signed_bitcast 42
run_wat issue345_narrow_signed_bitcast 42
run_a64 raw_asm_a64 42
run_a64 naked_a64 42
run_a64 raw_asm_a64_sub 42
## §8.2 aarch64 print: literal + `{}`-template print/println via direct write(1,…) + __print_u64 (itoa).
run_a64_out wasm_println 'hello, wasm' 42
run_a64_out wasm_print_multi 'abc' 42
run_a64_out wasm_print_val 'val = 42' 42
run_a64_out wasm_print_two '40 and 2' 42
## Issue #443 — the aarch64 `{}` hole renderer against the x86_64 golden (see the x86 row above).
run_a64_out print_hole_signed_render "$print_hole_signed_want" 42
## Issue #457 — the same four backends against the #457 golden (see the x86 row above).
run_a64_out print_hole_signed_shapes "$print_hole_shapes_want" 42
## Issue #486 — the same four backends against the #486 golden (see the x86 row above).
run_a64_out print_hole_unary_minus "$print_hole_minus_want" 42
run_a64_out print_tail_no_result $'k = 42\ndone' 0
## riscv64 backend (scalar kernel + scalar globals): cross-validate against the same
## expected exits as the x86_64 / WASM / aarch64 backends.
run_rv64 smoke 42
run_rv64 wasm_param 42
run_rv64 wasm_call 42
run_rv64 wasm_nested_call 42
run_rv64 wasm_locals 42
run_rv64 wasm_reassign 42
run_rv64 wasm_if 42
run_rv64 wasm_cmp_value 42
run_rv64 wasm_bool 42
run_rv64 wasm_stmt_if 42
run_rv64 wasm_while 42
run_rv64 wasm_loop_sum 36
run_rv64 wasm_factorial 120
run_rv64 signed_local_divmod 42
run_rv64 int_literal_float_unchecked 99
run_rv64 int_literal_float_module_const 99
run_rv64 module_const_shadowed_name 99
run_rv64 issue597_shadowed_const_struct_field 99
run_rv64 issue1495_local_shadow_const_struct_expr 99
run_rv64 bitcast_cmp_signedness 99
run_rv64 unchecked_udiv_zero 42
run_rv64 unchecked_rem_zero 41
run_rv64 unchecked_div_min_neg1 41
run_rv64 inline_call 42
run_rv64 stack_args 42
run_rv64 stack_float_args 42
run_rv64 early_return_result 42
run_rv64 module_const 42
run_rv64 module_mut_global 42
run_rv64 section_global 42
## §8.3 riscv64 value structs (scalar fields): construct, field read, field write, struct PARAMS by-ref.
run_rv64 wasm_struct 42
run_rv64 wasm_struct_assign 42
run_rv64 wasm_struct_param 42
## §8.3 riscv64 enums: construct + discriminant match with PAYLOAD BINDING (stmt-body arms deferred).
run_rv64 wasm_enum 42
run_rv64 wasm_enum_payload 42
run_rv64 wasm_stmt_match 42
## §8.3 riscv64 arrays: construct + `a[i]` read + `a[i] = v` (runtime index, manual scaled address).
run_rv64 wasm_array 42
run_rv64 wasm_array_index 42
## §8.3 riscv64 nested locals (tree-wide slot resolution): `:=` in while/if/match-arm bodies.
run_rv64 wasm_nested_local 45
run_rv64 wasm_value_match_local_decl 42
run_rv64 cross_match_local 42
run_rv64 raw_asm_rv64 42
run_rv64 naked_rv64 42
run_rv64 raw_asm_rv64_sub 42
## §8.3 riscv64 print: literal + `{}`-template print/println via direct write(1,…) + __print_u64 (itoa).
run_rv64_out wasm_println 'hello, wasm' 42
run_rv64_out wasm_print_multi 'abc' 42
run_rv64_out wasm_print_val 'val = 42' 42
run_rv64_out wasm_print_two '40 and 2' 42
## Issue #443 — the riscv64 `{}` hole renderer against the x86_64 golden (see the x86 row above).
run_rv64_out print_hole_signed_render "$print_hole_signed_want" 42
## Issue #457 — the same four backends against the #457 golden (see the x86 row above).
run_rv64_out print_hole_signed_shapes "$print_hole_shapes_want" 42
## Issue #486 — the same four backends against the #486 golden (see the x86 row above).
run_rv64_out print_hole_unary_minus "$print_hole_minus_want" 42
run_rv64_out print_tail_no_result $'k = 42\ndone' 0

## Issue #306: axis-only coverage for mixed-width struct fields and narrow aggregate arguments.
## The local mixed-width, pointer-path, and narrow aggregate fixtures run on every supported backend;
## the pointer-path body is x86-only because its existing non-x86 boundary is intentionally fail-loud.
run issue306_mixed_width_local 42
run issue306_mixed_width_paths 42
run issue306_narrow_aggregate_byval 42
run_wat issue306_mixed_width_local 42
run_wat issue306_mixed_width_paths 42
run_wat issue306_narrow_aggregate_byval 42
run_a64 issue306_mixed_width_local 42
run_a64 issue306_mixed_width_paths 42
run_a64 issue306_narrow_aggregate_byval 42
run_rv64 issue306_mixed_width_local 42
run_rv64 issue306_mixed_width_paths 42
run_rv64 issue306_narrow_aggregate_byval 42

## Issue #507 / Declarations §5 + §7.2 — an UNDECLARED name as an OPERAND inside an `if` or `while`
## condition. `sema::check_program`'s statement-position name walk answered "clean" for every `Bin`
## node and the `while` condition ran no name walk at all, so these programs BUILT CLEAN and the
## branch was chosen by whatever frame word the position resolved to. The two `if` spellings are
## separate measurements because they took OPPOSITE branches on the parent: 62 with a same-named
## sibling local, 73 with `vv` declared nowhere. The `while` operand form entered the loop and only
## its planted guard stopped it (99), and the bare-name `while` form — a row the issue's table did not
## reach — was accepted too (7). The discarded-expression row is the same walk in the position it was
## written for, where the `Bin` arm was equally blind: `vv + 1` built clean and exited 7.
##
## The compound rows assert the located compound class, which is what the already-landed
## `reject_sema_line_3/4/7` rows assert for the identical `Bin`-rooted shape in `return` position;
## a `Bin` AST node carries no source span of its own, so the located child's line is the diagnostic.
## The four already-refused positions are CONTROLS: they were green on the parent too and must keep
## exactly their own message class.
build_reject_has issue507_if_cond_operand_unbound_sibling "check: invalid at line 14 in issue507_if_cond_operand_unbound_sibling"
build_reject_has issue507_if_cond_operand_unbound_absent "check: invalid at line 10 in issue507_if_cond_operand_unbound_absent"
build_reject_has issue507_while_cond_operand_unbound "check: invalid at line 9 in issue507_while_cond_operand_unbound"
build_reject_has issue507_while_cond_bare_unbound "check: unbound name at line 7 in issue507_while_cond_bare_unbound"
build_reject_has issue507_exprstmt_operand_unbound "check: invalid at line 6 in issue507_exprstmt_operand_unbound"
build_reject_has issue507_if_cond_bare_unbound_control "check: unbound name at line 5 in issue507_if_cond_bare_unbound_control"
build_reject_has issue507_binding_unbound_control "check: unbound name at line 5 in issue507_binding_unbound_control"
build_reject_has issue507_return_unbound_control "check: unbound name at line 5 in issue507_return_unbound_control"
build_reject_has issue507_tail_unbound_control "check: unbound name at line 5 in issue507_tail_unbound_control"
## The over-reach fence: the LEGAL shapes that now pass through the operand descent — struct-field and
## local operands, `and`/`or`/`not` chains, a nested user call as an operand, a global compared before
## its textual declaration, the same shapes in a `while` condition, and a discarded `Bin` expression
## statement. 42 on the parent and 42 after the fix, on all four backends. The type-builtin operand is
## proved by the library instead (`lib/alloc/vec.al:266`, `lib/alloc/deque.al:50`): `size(T)` traps at
## run on aarch64/riscv64/wasm on the parent too, and a cross-backend fixture must stay below 126.
run issue507_cond_declared_names_control 42
check_accept issue507_cond_declared_names_control

## Issue #513 / spec Types §9.4 — an ENUM-VARIANT CONSTRUCTOR whose payload count differs from the
## count its variant DECLARES. §9.4's first bullet forbids implicit zero-initialization, so an omitted
## payload has no value; measured on the parent, `Pay.B(7)` for `B(u64, u64)` built clean on ALL FOUR
## backends and ran to 7 — the second word read as a zero the specification does not provide. The
## reverse direction was equally silent (three values into a two-payload variant ran to 15, dropping
## the third), and so were both directions on a ONE-payload variant (2 supplied ran to 7, 0 supplied
## ran to 0) and a ZERO-payload variant given a value (ran to 9). The generic row proves the rule
## reaches a prelude instance, whose variant-NAME rule already fired on the parent.
##
## Every needle names the VARIANT and the count its declaration asks for — a diagnostic that only said
## "arity" would not tell the author which of an enum's variants was wrong or what it wanted — and the
## refusal is `check`'s, so it is byte-identical on x86_64, aarch64, riscv64 and wasm.
build_reject_has issue513_variant_arity_too_few "enum variant constructor arity: \`B\` declares 2 component(s), 1 supplied"
build_reject_has issue513_variant_arity_too_many "enum variant constructor arity: \`B\` declares 2 component(s), 3 supplied"
build_reject_has issue513_variant_arity_one_surplus "enum variant constructor arity: \`A\` declares 1 component(s), 2 supplied"
build_reject_has issue513_variant_arity_one_empty "enum variant constructor arity: \`A\` declares 1 component(s), 0 supplied"
build_reject_has issue513_variant_arity_nullary_surplus "enum variant constructor arity: \`N\` declares 0 component(s), 1 supplied"
build_reject_has issue513_variant_arity_generic_too_few "enum variant constructor arity: \`Ok\` declares 1 component(s), 0 supplied"
## The over-reach fence: the shapes that go through the new count comparison and must stay accepted —
## three DIFFERENT declared counts (1, 2, 3) in one enum, both nullary spellings (`E.N` and `E.N()`,
## which the parser normalizes to the same zero-payload constructor node), and the prelude's generic
## `Result`/`Option` instances. 42 on the parent and 42 after the fix, on all four backends.
run issue513_variant_arity_correct_control 42
check_accept issue513_variant_arity_correct_control
run issue513_variant_arity_nullary_control 42
check_accept issue513_variant_arity_nullary_control
run issue513_variant_arity_generic_control 42
check_accept issue513_variant_arity_generic_control
## Issue #510 / Declarations §5 — a DISCARDED expression statement's value must not become the
## enclosing function's result. The parser gives a fn body a statement list plus an OPTIONAL trailing
## expression, so in `{ q : u64 = 7  q + 1  42 }` the LAST statement has `nx == 0` while the value is
## the tail; `emit_wat_body` passed `tail_value` regardless, and on that flag a trailing expression
## statement is emitted as `(return …)`, leaving the tail as dead code. Measured on the parent, the
## discarded-then-tail shape answered 42 on x86_64, aarch64 and riscv64 and 8 on wasm — a clean build,
## no trap, no diagnostic. Three more shapes went the same way: a nested `return` before the discarded
## statement (wasm 8 where the others said 40) and a trailing statement `match` (wasm 5 where the
## others said 43); the explicit-`return` spelling already agreed at 41 and is kept as the companion
## the issue's second criterion asks for.
##
## Registered with `run` (not `run_x86`) so the a64/rv64/wasm sweeps execute both fixtures, PLUS an
## explicit `run_wat` row for each: the sweeps accept a clean trap, and this defect is a clean wrong
## VALUE that a trap-tolerant verdict would never have gone red on.
run issue510_exprstmt_discarded_value 42
run_wat issue510_exprstmt_discarded_value 42
check_accept issue510_exprstmt_discarded_value
## The over-eagerness fence, and the reason `drop` is the right instruction rather than skipping the
## statement: an expression statement with a real SIDE EFFECT must still execute, and the tail
## position the fix gates on must still deliver. `bump` mutates a module global and returns its
## ARGUMENT, so the leaked statement value (12) cannot alias the answer (42); on the parent wasm
## answered 110, i.e. it delivered the discarded call's 12. The same global read from `main` is 42 on
## every backend before and after, which is the proof that both `bump` calls ran, and `q + 1` written
## as a trailing expression still answers 8.
run issue510_exprstmt_effect_and_tail 42
run_wat issue510_exprstmt_effect_and_tail 42
check_accept issue510_exprstmt_effect_and_tail

## Issue #523 — a LOCATED diagnostic whose offending node was built by a parse-time DESUGAR, and
## therefore carries a span that is NOT a source offset. `parser::synth_ident_span` and
## `parser::synth_hof_name` write a name into the persistent AST arena and rebase its address into a
## `src`-relative handle (`base_abs - src`, modularly), so `(src + s)` recovers the NAME — which is all
## the handle is for — while `s` itself lies outside the source buffer, below it here, so it is a
## near-`usize`-max value.
##
## Measured on the parent (71ea8df), all three producers: rc=132, SIGILL, and an EMPTY stderr — no
## diagnostic at all. The trap is the span ENCODE, `s * 4` in `sema::unbound_err`, which overflows on
## the checked multiply before any renderer runs; a handle small enough to survive the encode would
## then have made the renderer count newlines from the file base all the way to an arena address.
## Backtrace on the parent: `sema.unbound_err` <- `unbound_code` <- `check_expr_da_mode`, with the
## offending span in `%rdi` as `0xffffffffdffffb00`.
##
## `build_reject` alone would have PASSED on that trap — it asks only for a nonzero exit — so these
## rows use `check_build_located`, which requires rc exactly 1 from BOTH `check` and the build, the
## named diagnostic, the exact line, and no output artifact. rc=132 fails every one of those.
##
## The line asserted is the line of the SURFACE CONSTRUCT — the `defer`, the `@alloc`, the capturing
## call the programmer wrote — because the location now falls back to the desugar's own arguments,
## which are the user's own expressions. `issue523_defer_real_span` is `issue523_defer_synth_span` with
## the `defer ` removed and the same header length: the same refusal reached through an ordinary lexer
## span must name the SAME line 21. That pair is the location predicate checked by BEHAVIOUR in both
## directions — a predicate that answered "synthesized" for every span would stop the trap and
## silently unlocate the whole compiler, and the control is what rules it out.
##
## The diagnostic is the front end's, so all four surfaces must produce it: `check` and `-o` here, and
## the three emit entry points below, which have their own history of emitting code for a program `-o`
## rejects.
check_build_located issue523_defer_synth_span 21 "unbound name"
check_build_located issue523_defer_real_span 21 "unbound name"
check_build_located issue523_alloc_synth_span 23 "unbound name"
check_build_located issue523_hof_synth_span 30 "unbound name"
emit_reject_has wat issue523_defer_synth_span "unbound name at line 21 in issue523_defer_synth_span"
emit_reject_has aarch64 issue523_defer_synth_span "unbound name at line 21 in issue523_defer_synth_span"
emit_reject_has riscv64 issue523_defer_synth_span "unbound name at line 21 in issue523_defer_synth_span"
emit_reject_has wat issue523_defer_real_span "unbound name at line 21 in issue523_defer_real_span"
emit_reject_has aarch64 issue523_defer_real_span "unbound name at line 21 in issue523_defer_real_span"
emit_reject_has riscv64 issue523_defer_real_span "unbound name at line 21 in issue523_defer_real_span"
emit_reject_has wat issue523_alloc_synth_span "unbound name at line 23 in issue523_alloc_synth_span"
emit_reject_has aarch64 issue523_alloc_synth_span "unbound name at line 23 in issue523_alloc_synth_span"
emit_reject_has riscv64 issue523_alloc_synth_span "unbound name at line 23 in issue523_alloc_synth_span"
emit_reject_has wat issue523_hof_synth_span "unbound name at line 30 in issue523_hof_synth_span"
emit_reject_has aarch64 issue523_hof_synth_span "unbound name at line 30 in issue523_hof_synth_span"
emit_reject_has riscv64 issue523_hof_synth_span "unbound name at line 30 in issue523_hof_synth_span"

## Issue #646 — a SIGNED local whose name is ALSO bound, untyped, in an inner scope of the same
## function took the UNSIGNED overflow guard on `+`/`-`/`*` while its comparison stayed SIGNED. At
## k = -1 the two disagreed and the guard's `ud2` fired on a program the language defines
## (Types §3.2; Concurrency §6.1 traps only an operation that OVERFLOWS, and -1 + 1 does not).
##
## Measured on the parent (b61bfa4): x86_64 compiles and links clean, then rc=132, SIGILL. A plain
## value assertion would have PASSED there — the program never returns a wrong number, it dies — so
## the row that catches this is the exit code itself. aarch64/riscv64/wasm already answer 42 for
## this shape (their annotation scan reads the function's top-level statements, not the slot map),
## which is why the sweeps' trap-tolerant verdict is not what proves it either.
run accept_rebound_local_signed_guard 42
check_accept accept_rebound_local_signed_guard
## Issue #651 — the SAME disagreement in the three non-x86 backends' own annotation SCAN, which
## walked only the function body's TOP-LEVEL statement list. A local declared inside a block, and a
## local inferred from arithmetic, therefore fell to those backends' UNSIGNED default: the guard
## shapes trapped (a64/rv64 133, wasm 134) and the `/`, `%`, `shr` shapes ran to completion with the
## WRONG NUMBER. Measured on the parent (f81caf6, the #646 repair, and identically on b61bfa4).
##
## x86_64 answers 42 on the parent and is registered as the CONTROL: the defect is on the other
## three surfaces, so those three rows are the ones that fail first and they are registered here
## rather than left to the corpus walk.
run accept_block_scoped_signed_local 42
run_a64 accept_block_scoped_signed_local 42
run_rv64 accept_block_scoped_signed_local 42
run_wat accept_block_scoped_signed_local 42
check_accept accept_block_scoped_signed_local
## Issue #693 — a FIELD ACCESS on an ENUM-typed value. Seven positions, reads and a store alike, were
## accepted by `check` and by `build` for the life of the compiler: the read answered a fabricated 0
## and the store was dropped, with no diagnostic on any surface. Two of the seven make it a wrong
## VALUE rather than a missing message — `v.a + 5` exited 5 (so the read really was 0 on a
## `B(11, 22)` value) and `if v.a == 0` exited 7 (so control flow was chosen by that zero) — and the
## store row exited 42 with the write silently discarded. Every parent exit status quoted in the
## fixture headers was read OUTSIDE a pipeline; the first pass of the original measurement read them
## through a pipe and reported the opposite verdict.
##
## Each row is asserted TWICE, because the two surfaces fail differently: `build_reject_has` drives
## `-o` and additionally proves no artifact was left behind, `check_reject_has` drives the
## type-check-only verb and additionally proves nothing reached stdout. The needle carries the class,
## the line and the module, so a refusal that loses its location fails the row.
build_reject_has issue693_enum_field_tail "not through a field name at line 12 in issue693_enum_field_tail"
build_reject_has issue693_enum_field_local_init "not through a field name at line 7 in issue693_enum_field_local_init"
build_reject_has issue693_enum_field_call_arg "not through a field name at line 8 in issue693_enum_field_call_arg"
build_reject_has issue693_enum_field_binop "not through a field name at line 10 in issue693_enum_field_binop"
build_reject_has issue693_enum_field_return "not through a field name at line 7 in issue693_enum_field_return"
build_reject_has issue693_enum_field_if_cond "not through a field name at line 14 in issue693_enum_field_if_cond"
build_reject_has issue693_enum_field_store "not through a field name at line 10 in issue693_enum_field_store"
check_reject_has issue693_enum_field_tail "not through a field name at line 12 in issue693_enum_field_tail"
check_reject_has issue693_enum_field_local_init "not through a field name at line 7 in issue693_enum_field_local_init"
check_reject_has issue693_enum_field_call_arg "not through a field name at line 8 in issue693_enum_field_call_arg"
check_reject_has issue693_enum_field_binop "not through a field name at line 10 in issue693_enum_field_binop"
check_reject_has issue693_enum_field_return "not through a field name at line 7 in issue693_enum_field_return"
check_reject_has issue693_enum_field_if_cond "not through a field name at line 14 in issue693_enum_field_if_cond"
check_reject_has issue693_enum_field_store "not through a field name at line 10 in issue693_enum_field_store"
## The three EMIT-to-stdout surfaces, on the two rows that travel DIFFERENT paths through the checker:
## the tail READ is judged by the expression walk, the STORE by the statement place. A reject fixture
## alone does not prove the non-x86 surfaces refuse (AGENTS.md, "What the gates prove"), and these
## rows additionally assert that nothing was emitted to stdout.
emit_reject_has wat issue693_enum_field_tail "not through a field name at line 12 in issue693_enum_field_tail"
emit_reject_has aarch64 issue693_enum_field_tail "not through a field name at line 12 in issue693_enum_field_tail"
emit_reject_has riscv64 issue693_enum_field_tail "not through a field name at line 12 in issue693_enum_field_tail"
emit_reject_has wat issue693_enum_field_store "not through a field name at line 10 in issue693_enum_field_store"
emit_reject_has aarch64 issue693_enum_field_store "not through a field name at line 10 in issue693_enum_field_store"
emit_reject_has riscv64 issue693_enum_field_store "not through a field name at line 10 in issue693_enum_field_store"
## The four CONTROLS. Each is green on the parent AND on this branch — that is the point: they are
## what makes the seven rejections above a narrowing rather than a blunt instrument. The struct read
## keeps its member table; the enum-INSIDE-a-struct row is the neighbouring class of #447/#448/#449/
## #462/#465/#504 and is untouched; `match` is the access form an enum actually has; and the raw
## union is the shape the census found, which shares the front end's aggregate kind with an enum and
## must NOT be refused (Types §6.3).
run issue693_struct_field_control 55
check_accept issue693_struct_field_control
run issue693_enum_in_struct_field_control 61
check_accept issue693_enum_in_struct_field_control
run issue693_match_control 33
check_accept issue693_match_control
run issue693_union_member_control 77
check_accept issue693_union_member_control
## Issue #703 — a FIELD ACCESS whose owner is a declared builtin SCALAR (an integer, `bool` or float
## local, parameter or module global) is refused at the access (Modules §2, Types §6.1). Parent
## verdicts (main f00fcd8c, native x86_64, read outside a pipeline): check 0, build 0, and the program
## answered the fabricated zero (`x.a` tail 0, `if x.a == 0` 7, the store 3 with the write dropped).
## Bounded slice: an unannotated local, and a `u16`/`i16`/`i8`/`char`/`f32`/`f64` local or parameter,
## record no type span in the sema local table and stay accepted, as do non-scalar owners (#703 residual).
## Each row is asserted on `build` and `check`; the tail and store rows on the three emit surfaces too.
build_reject_has issue703_scalar_field_tail "a scalar has no field to name at line 6 in issue703_scalar_field_tail"
build_reject_has issue703_scalar_field_if_cond "a scalar has no field to name at line 6 in issue703_scalar_field_if_cond"
build_reject_has issue703_scalar_field_store "a scalar has no field to name at line 6 in issue703_scalar_field_store"
build_reject_has issue703_scalar_field_param "a scalar has no field to name at line 3 in issue703_scalar_field_param"
build_reject_has issue703_scalar_field_global "a scalar has no field to name at line 4 in issue703_scalar_field_global"
build_reject_has issue703_scalar_field_local_init "a scalar has no field to name at line 5 in issue703_scalar_field_local_init"
build_reject_has issue703_scalar_field_bool "a scalar has no field to name at line 5 in issue703_scalar_field_bool"
check_reject_has issue703_scalar_field_tail "a scalar has no field to name at line 6 in issue703_scalar_field_tail"
check_reject_has issue703_scalar_field_if_cond "a scalar has no field to name at line 6 in issue703_scalar_field_if_cond"
check_reject_has issue703_scalar_field_store "a scalar has no field to name at line 6 in issue703_scalar_field_store"
check_reject_has issue703_scalar_field_param "a scalar has no field to name at line 3 in issue703_scalar_field_param"
check_reject_has issue703_scalar_field_global "a scalar has no field to name at line 4 in issue703_scalar_field_global"
check_reject_has issue703_scalar_field_local_init "a scalar has no field to name at line 5 in issue703_scalar_field_local_init"
check_reject_has issue703_scalar_field_bool "a scalar has no field to name at line 5 in issue703_scalar_field_bool"
emit_reject_has wat issue703_scalar_field_tail "a scalar has no field to name at line 6 in issue703_scalar_field_tail"
emit_reject_has aarch64 issue703_scalar_field_tail "a scalar has no field to name at line 6 in issue703_scalar_field_tail"
emit_reject_has riscv64 issue703_scalar_field_tail "a scalar has no field to name at line 6 in issue703_scalar_field_tail"
emit_reject_has wat issue703_scalar_field_store "a scalar has no field to name at line 6 in issue703_scalar_field_store"
emit_reject_has aarch64 issue703_scalar_field_store "a scalar has no field to name at line 6 in issue703_scalar_field_store"
emit_reject_has riscv64 issue703_scalar_field_store "a scalar has no field to name at line 6 in issue703_scalar_field_store"
## The control: a struct field through a pointer, a tuple position, a union member, a slice view's and a
## str's length keep compiling and answer 21 on the parent and after.
run issue703_scalar_owner_controls 21
check_accept issue703_scalar_owner_controls
## Issue #703 residual — the owners the first slice left open, refused with the same located class: a
## `u16`/`char`/`f64`/`i16` local or parameter, an unannotated local (an integer literal, a `u64` call)
## and an unannotated module global, judged by their recorded value type where no declared span exists;
## and a tuple position `.N` on a scalar, which `check` accepted while `build` stopped in the lower.
## Parent verdicts (main e77d025e, native x86_64): check 0 on every row; the field rows answered the
## fabricated zero (exit 0, or 7 where it chose a branch), the stores dropped the write (exit 3), and the
## tuple rows built only up to a non-located lower panic.
build_reject_has issue703_scalar_field_subword_local "a scalar has no field to name at line 6 in issue703_scalar_field_subword_local"
build_reject_has issue703_scalar_field_char_if "a scalar has no field to name at line 6 in issue703_scalar_field_char_if"
build_reject_has issue703_scalar_field_float_param "a scalar has no field to name at line 4 in issue703_scalar_field_float_param"
build_reject_has issue703_scalar_field_subword_store "a scalar has no field to name at line 6 in issue703_scalar_field_subword_store"
build_reject_has issue703_scalar_field_unannotated "a scalar has no field to name at line 5 in issue703_scalar_field_unannotated"
build_reject_has issue703_scalar_field_unannotated_call "a scalar has no field to name at line 6 in issue703_scalar_field_unannotated_call"
build_reject_has issue703_scalar_field_global_unannotated "a scalar has no field to name at line 5 in issue703_scalar_field_global_unannotated"
build_reject_has issue703_scalar_tuple_pos "a scalar has no field to name at line 6 in issue703_scalar_tuple_pos"
build_reject_has issue703_scalar_tuple_pos_store "a scalar has no field to name at line 6 in issue703_scalar_tuple_pos_store"
check_reject_has issue703_scalar_field_subword_local "a scalar has no field to name at line 6 in issue703_scalar_field_subword_local"
check_reject_has issue703_scalar_field_char_if "a scalar has no field to name at line 6 in issue703_scalar_field_char_if"
check_reject_has issue703_scalar_field_float_param "a scalar has no field to name at line 4 in issue703_scalar_field_float_param"
check_reject_has issue703_scalar_field_subword_store "a scalar has no field to name at line 6 in issue703_scalar_field_subword_store"
check_reject_has issue703_scalar_field_unannotated "a scalar has no field to name at line 5 in issue703_scalar_field_unannotated"
check_reject_has issue703_scalar_field_unannotated_call "a scalar has no field to name at line 6 in issue703_scalar_field_unannotated_call"
check_reject_has issue703_scalar_field_global_unannotated "a scalar has no field to name at line 5 in issue703_scalar_field_global_unannotated"
check_reject_has issue703_scalar_tuple_pos "a scalar has no field to name at line 6 in issue703_scalar_tuple_pos"
check_reject_has issue703_scalar_tuple_pos_store "a scalar has no field to name at line 6 in issue703_scalar_tuple_pos_store"
emit_reject_has wat issue703_scalar_field_subword_local "a scalar has no field to name at line 6 in issue703_scalar_field_subword_local"
emit_reject_has aarch64 issue703_scalar_field_subword_local "a scalar has no field to name at line 6 in issue703_scalar_field_subword_local"
emit_reject_has riscv64 issue703_scalar_field_subword_local "a scalar has no field to name at line 6 in issue703_scalar_field_subword_local"
emit_reject_has wat issue703_scalar_tuple_pos "a scalar has no field to name at line 6 in issue703_scalar_tuple_pos"
emit_reject_has aarch64 issue703_scalar_tuple_pos "a scalar has no field to name at line 6 in issue703_scalar_tuple_pos"
emit_reject_has riscv64 issue703_scalar_tuple_pos "a scalar has no field to name at line 6 in issue703_scalar_tuple_pos"
## The control: legal member reads on span-less owners (an unannotated struct, tuple, str, struct global
## and str global, and a field through a `ptr(P)` parameter) keep compiling and answer 18.
run issue703_vty_owner_controls 18
check_accept issue703_vty_owner_controls
## Issue #774 (the `if`/`while` half) — a BARE NUMERIC CONDITION is refused (Control Flow §4: "A
## numeric scalar is not truthy (it provides no `is_true`, Stdlib §2.1): a numeric condition uses an
## explicit comparison yielding `bool` (`if n != 0 { … }`), never a bare `if n { … }`"; §6 gives
## `while` the same condition). Parent verdicts (`origin/main` `2d6e05f4`, native x86_64, every rc read
## outside a pipeline): `check` 0 and `build` 0 on all three rows, and each took the branch or spun the
## loop on the word — the annotated `u64` and the unannotated `p := 10` (default `i64`, Types §9.1)
## answered 1, the `while` ran to completion. The existing tolerant test already stops a KNOWN non-bool
## (`if 1` and `if p + 1` both answer a `Mismatch`), so these three rows are exactly the hole: a bare
## NAME whose kind the checker does not surface. A rule about an ill-formed program, independent of the
## target, so one refusal covers all four backends and no deviation row is owed.
build_reject_has issue774_if_numeric_cond_immutable "a bare numeric condition is ill-formed at line 7 in issue774_if_numeric_cond_immutable"
build_reject_has issue774_if_numeric_cond "a bare numeric condition is ill-formed at line 7 in issue774_if_numeric_cond"
build_reject_has issue774_if_numeric_cond_unannotated "a bare numeric condition is ill-formed at line 6 in issue774_if_numeric_cond_unannotated"
build_reject_has issue774_while_numeric_cond "a bare numeric condition is ill-formed at line 6 in issue774_while_numeric_cond"
check_reject_has issue774_if_numeric_cond "a bare numeric condition is ill-formed at line 7 in issue774_if_numeric_cond"
check_reject_has issue774_if_numeric_cond_immutable "a bare numeric condition is ill-formed at line 7 in issue774_if_numeric_cond_immutable"
check_reject_has issue774_if_numeric_cond_unannotated "a bare numeric condition is ill-formed at line 6 in issue774_if_numeric_cond_unannotated"
check_reject_has issue774_while_numeric_cond "a bare numeric condition is ill-formed at line 6 in issue774_while_numeric_cond"
emit_reject_has wat issue774_if_numeric_cond "a bare numeric condition is ill-formed at line 7 in issue774_if_numeric_cond"
emit_reject_has wat issue774_if_numeric_cond_immutable "a bare numeric condition is ill-formed at line 7 in issue774_if_numeric_cond_immutable"
emit_reject_has aarch64 issue774_if_numeric_cond "a bare numeric condition is ill-formed at line 7 in issue774_if_numeric_cond"
emit_reject_has aarch64 issue774_if_numeric_cond_immutable "a bare numeric condition is ill-formed at line 7 in issue774_if_numeric_cond_immutable"
emit_reject_has riscv64 issue774_if_numeric_cond "a bare numeric condition is ill-formed at line 7 in issue774_if_numeric_cond"
emit_reject_has riscv64 issue774_if_numeric_cond_immutable "a bare numeric condition is ill-formed at line 7 in issue774_if_numeric_cond_immutable"
emit_reject_has wat issue774_while_numeric_cond "a bare numeric condition is ill-formed at line 6 in issue774_while_numeric_cond"
emit_reject_has aarch64 issue774_while_numeric_cond "a bare numeric condition is ill-formed at line 6 in issue774_while_numeric_cond"
emit_reject_has riscv64 issue774_while_numeric_cond "a bare numeric condition is ill-formed at line 6 in issue774_while_numeric_cond"
## The control: the conditions §4 and §8.1 make legal — a `bool` local (which §4 NAMES as the
## condition), an explicit comparison, and `and` over two bools — keep compiling and answer 7 = 1 + 2 +
## 4 on the parent and after. A refusal that fires here is over-broad.
run issue774_truthy_cond_controls 7
check_accept issue774_truthy_cond_controls
## Issue #1464 — a FIELD ACCESS whose OWNER is a FUNCTION VALUE is refused at the access (Functions §1.5
## gives a function value the representation of one machine word, a code address; Modules §2 gives `.` a
## field, a tuple position or a UFCS call; Types §6.1 gives `.N` to tuples ONLY). Parent verdicts
## (`origin/main` `aab6ce1a`, native x86_64, every rc read outside a pipeline): `check` 0 and `build` 0
## on all four rows, and each answered a fabricated 0 — the local bound to a named function (`g := f`
## then `g.a`), the function's own NAME in value position (`f.a`), the tuple position (`g.0`), and the
## store (`g.a = 4`, which landed nowhere). A rule about an ill-formed program, independent of the target,
## so it belongs in `check`: one refusal for all four backends, and no deviation row is owed.
build_reject_has issue1464_fnval_field "a function value has no field to name at line 8 in issue1464_fnval_field"
build_reject_has issue1464_fnval_field_global "a function value has no field to name at line 6 in issue1464_fnval_field_global"
build_reject_has issue1464_fnval_tuple_pos "a function value has no field to name at line 8 in issue1464_fnval_tuple_pos"
build_reject_has issue1464_fnval_field_store "a function value has no field to name at line 8 in issue1464_fnval_field_store"
check_reject_has issue1464_fnval_field "a function value has no field to name at line 8 in issue1464_fnval_field"
check_reject_has issue1464_fnval_field_global "a function value has no field to name at line 6 in issue1464_fnval_field_global"
check_reject_has issue1464_fnval_tuple_pos "a function value has no field to name at line 8 in issue1464_fnval_tuple_pos"
check_reject_has issue1464_fnval_field_store "a function value has no field to name at line 8 in issue1464_fnval_field_store"
emit_reject_has wat issue1464_fnval_field "a function value has no field to name at line 8 in issue1464_fnval_field"
emit_reject_has aarch64 issue1464_fnval_field "a function value has no field to name at line 8 in issue1464_fnval_field"
emit_reject_has riscv64 issue1464_fnval_field "a function value has no field to name at line 8 in issue1464_fnval_field"
emit_reject_has wat issue1464_fnval_tuple_pos "a function value has no field to name at line 8 in issue1464_fnval_tuple_pos"
emit_reject_has aarch64 issue1464_fnval_tuple_pos "a function value has no field to name at line 8 in issue1464_fnval_tuple_pos"
emit_reject_has riscv64 issue1464_fnval_tuple_pos "a function value has no field to name at line 8 in issue1464_fnval_tuple_pos"
emit_reject_has wat issue1464_fnval_field_store "a function value has no field to name at line 8 in issue1464_fnval_field_store"
emit_reject_has aarch64 issue1464_fnval_field_store "a function value has no field to name at line 8 in issue1464_fnval_field_store"
emit_reject_has riscv64 issue1464_fnval_field_store "a function value has no field to name at line 8 in issue1464_fnval_field_store"
## The same refusal decided by the owner's DECLARED type rather than its spelling (#1469 review): a
## parameter `h : fn() -> u64` (Functions §1.5 "passed") and a struct field `h : fn() -> u64` ("stored"),
## read as `s.h.a` and written as `s.h.a = 4`. Parent verdicts (`origin/main` `f7011080`, native x86_64):
## the parameter and field reads `check` 0, `build` 0, a fabricated 0; the nested store `check` 0 and a
## build-time frame-slot refusal that names no owner kind.
build_reject_has issue1464_fnval_param_field "a function value has no field to name at line 6 in issue1464_fnval_param_field"
build_reject_has issue1464_fnval_struct_field "a function value has no field to name at line 9 in issue1464_fnval_struct_field"
build_reject_has issue1464_fnval_struct_field_store "a function value has no field to name at line 9 in issue1464_fnval_struct_field_store"
check_reject_has issue1464_fnval_param_field "a function value has no field to name at line 6 in issue1464_fnval_param_field"
check_reject_has issue1464_fnval_struct_field "a function value has no field to name at line 9 in issue1464_fnval_struct_field"
check_reject_has issue1464_fnval_struct_field_store "a function value has no field to name at line 9 in issue1464_fnval_struct_field_store"
emit_reject_has wat issue1464_fnval_param_field "a function value has no field to name at line 6 in issue1464_fnval_param_field"
emit_reject_has aarch64 issue1464_fnval_param_field "a function value has no field to name at line 6 in issue1464_fnval_param_field"
emit_reject_has riscv64 issue1464_fnval_param_field "a function value has no field to name at line 6 in issue1464_fnval_param_field"
emit_reject_has wat issue1464_fnval_struct_field "a function value has no field to name at line 9 in issue1464_fnval_struct_field"
emit_reject_has aarch64 issue1464_fnval_struct_field "a function value has no field to name at line 9 in issue1464_fnval_struct_field"
emit_reject_has riscv64 issue1464_fnval_struct_field "a function value has no field to name at line 9 in issue1464_fnval_struct_field"
emit_reject_has wat issue1464_fnval_struct_field_store "a function value has no field to name at line 9 in issue1464_fnval_struct_field_store"
emit_reject_has aarch64 issue1464_fnval_struct_field_store "a function value has no field to name at line 9 in issue1464_fnval_struct_field_store"
emit_reject_has riscv64 issue1464_fnval_struct_field_store "a function value has no field to name at line 9 in issue1464_fnval_struct_field_store"
## Its control: a UFCS call through a function-typed parameter (`h.apply()`, Modules §2), a direct call
## of one, and a function-typed field bound then called keep compiling and answer 42 on the parent and
## after, on x86_64. A refusal that fires here is over-broad. `run_x86`, as for the owner-kind control
## below: every twin traps on an indirect call through a function value (`undefined/builtin callee h`,
## #1196), so their cells are rows of scripts/known-deviations.tsv under #1196 and leave when it lands.
run_x86 issue1464_fnval_typed_controls 42
## The control: the six owner kinds #1464 must leave ALONE, one row each of the #703 item-3 census —
## a struct field and a struct field through a pointer (Types §6.1), a raw union member (§6.3, which
## REQUIRES it stays accepted), and a slice view's, a fixed array's and a `str`'s length (§6.4/§7).
## It answers 135 = 42 + 42 + 42 + 3 + 3 + 3 on the parent and after, on x86_64. `run_x86` because the
## twins trap on three of the six terms (#1489: raw union member, field through a call-returned pointer,
## `str` length); their cells are rows of scripts/known-deviations.tsv, and when #1489 lands this row
## becomes `run … 135` and the rows leave. No `check_accept` beside it: that verb registers `accept` on
## every backend, which contradicts the header's `run 135` on the twins (fixture_expect's (a)); the
## x86_64 build runs the same checker, so a refusal here fails `run_x86` (the #263 and #1081 shape).
run_x86 issue1464_owner_kind_controls 135
## The over-reach fence for the predicate's other direction is the four fixtures whose desugared callee
## span IS synthesized and which must keep COMPILING and answering their own values —
## `ambient_alloc_scalar` and `ambient_alloc_attr` (42, four backends), `map_capture` (42, `run_x86`
## plus `check_accept`) and `callfield_ptr_ret` (106). All four are already registered in this table
## and all four are pinned per backend by the corpus oracle, so no row is added here: a duplicate
## would assert nothing the existing rows do not, and the oracle is the stronger record.
## Issue #1416 — the same #703 refusal for an owner whose DECLARED type is a user `brand` over a scalar
## (`Id := brand(u64)`, a brand over a brand over `u64`, a brand over `bits64`): a brand keeps the
## representation it brands (Types §5.4) and a scalar has no field (§6.1). Parent verdicts (main
## 879c02eb, native x86_64, read outside a pipeline): check 0 on all seven rows; the reads answered the
## fabricated 0, the store answered 3 with the write dropped, the chain row ran (7), and the tuple row
## built only up to a non-located lower message. A census of `check` over all 2119 `test/*.al` files,
## parent against fix, flips exactly these seven.
build_reject_has issue1416_brand_field_tail "a scalar has no field to name at line 8 in issue1416_brand_field_tail"
build_reject_has issue1416_brand_field_store "a scalar has no field to name at line 8 in issue1416_brand_field_store"
build_reject_has issue1416_brand_tuple_pos "a scalar has no field to name at line 8 in issue1416_brand_tuple_pos"
build_reject_has issue1416_brand_field_param "a scalar has no field to name at line 7 in issue1416_brand_field_param"
build_reject_has issue1416_brand_field_global "a scalar has no field to name at line 8 in issue1416_brand_field_global"
build_reject_has issue1416_brand_field_bits "a scalar has no field to name at line 8 in issue1416_brand_field_bits"
build_reject_has issue1416_brand_field_chain "a scalar has no field to name at line 7 in issue1416_brand_field_chain"
check_reject_has issue1416_brand_field_tail "a scalar has no field to name at line 8 in issue1416_brand_field_tail"
check_reject_has issue1416_brand_field_store "a scalar has no field to name at line 8 in issue1416_brand_field_store"
check_reject_has issue1416_brand_tuple_pos "a scalar has no field to name at line 8 in issue1416_brand_tuple_pos"
check_reject_has issue1416_brand_field_param "a scalar has no field to name at line 7 in issue1416_brand_field_param"
check_reject_has issue1416_brand_field_global "a scalar has no field to name at line 8 in issue1416_brand_field_global"
check_reject_has issue1416_brand_field_bits "a scalar has no field to name at line 8 in issue1416_brand_field_bits"
check_reject_has issue1416_brand_field_chain "a scalar has no field to name at line 7 in issue1416_brand_field_chain"
emit_reject_has wat issue1416_brand_field_store "a scalar has no field to name at line 8 in issue1416_brand_field_store"
emit_reject_has aarch64 issue1416_brand_field_store "a scalar has no field to name at line 8 in issue1416_brand_field_store"
emit_reject_has riscv64 issue1416_brand_field_store "a scalar has no field to name at line 8 in issue1416_brand_field_store"
emit_reject_has wat issue1416_brand_tuple_pos "a scalar has no field to name at line 8 in issue1416_brand_tuple_pos"
emit_reject_has aarch64 issue1416_brand_tuple_pos "a scalar has no field to name at line 8 in issue1416_brand_tuple_pos"
emit_reject_has riscv64 issue1416_brand_tuple_pos "a scalar has no field to name at line 8 in issue1416_brand_tuple_pos"
## Its control: a brand over a STRUCT keeps its fields — a parameter `q : Q` with `Q := brand(P)` reads
## `q.a + q.b` and the program answers 21 on the parent and after. A refusal that fires here is the
## over-reach the issue warns about (resolving a brand must not decide by the underlying's kind alone).
run issue1416_brand_field_control 21
## #912/#913 — a struct literal with a struct-typed field, delivered by value (returned in registers
## or carried as an enum payload). x86_64 built it one pushed word per FIELD, so a one-word nested
## struct pushed the `$0` placeholder (w.k.ty read 0, #913) and a wider one read past the field list
## and crashed the compiler (#912). The literal is now built whole and its words delivered. 42 on
## x86_64; aarch64/riscv64/wasm implement a subset and fail loud (trap) on the nested field read,
## which the sweeps accept — the forbidden verdict is a normal wrong exit, not a trap.
run issue913_struct_lit_nested_field 42

## #966 — the `unchecked` literal fold, and the fallback it caused. Four shapes, each pinned to the
## value the model and x86_64 agree on. The fold did not look through `Unchecked` (`ib_lit_fold`
## answered None for the block), so a literal-only expression inside `unchecked` never folded: the walk
## descended and asked each `Num` its OWN type — `VcLit`, no context having reached it, Types §2.3 —
## and the function was refused as `sema-gap literal: expr Num`. Falling back to the LEGACY emitter is
## where the value went wrong, and it went wrong SILENTLY:
##  * `unchecked_cmp_unsigned` (#969): the legacy comparison materialized its operands as SIGNED, so
##    `unchecked (1 - v24) > p22.k2` — unsigned operands, where the subtraction wraps to a huge value
##    and the test is false — read as signed and came out TRUE. NON-VACUOUS: the frozen seed answers
##    **101 on aarch64, riscv64 AND wasm** where 42 is due; x86_64 was already right.
##  * `unchecked_div_signed` (#965): the legacy signed `%` / `/` emitted a bare `cdq`, which traps on
##    INT64_MIN and, worse, disagrees with the truncated rule the language states. NON-VACUOUS: the
##    frozen seed answers **50 on all three twins** where 42 is due.
##  * `nested_agg_arg` (#967): the same refusal pushed the function onto the legacy wasm emitter,
##    which builds an aggregate in expression position through the single global `$__tmp`; the nested
##    enum-literal arguments overwrite it and the outer struct literal yields the INNER block's address
##    (the un-reduced program answered 2 where 11 was due). Progen seed 2074802946, reduced by hand:
##    the frozen seed TRAPS on all three twins here, so this row holds the shape ANSWERED and correct.
##  * `enum_payload_literal_ctx`: the same refusal through an enum PAYLOAD argument, where the payload
##    type is the context of the expression in that position. The frozen seed TRAPS here (loud, not
##    wrong); the row holds the shape so it stays answered on all four.
## Closing the fold/context gap removes the fallback, so every one of these is built by the shared IR.
run issue966_unchecked_cmp_unsigned 42
run issue966_unchecked_div_signed 42
run issue966_nested_agg_arg_wasm 11
run issue966_enum_payload_literal_ctx 2

## #1268 — a literal-only `+ - *` takes its position's type as its context (Declarations §3.4, Types
## §9.1/§9.2): a module constant's annotation, a conversion's `T`, a stored field's type, an array
## literal's element type, a type parameter's argument, a union member's type, and the native signed
## default in a `print` hole. Each was an unsigned subtraction that borrowed and trapped.
run accept_literal_ctx_module_const 42
run accept_literal_ctx_conversion 42
run_a64 accept_literal_ctx_conversion 42
run_rv64 accept_literal_ctx_conversion 42
run_wat accept_literal_ctx_conversion 42
run accept_literal_ctx_field_assign 42
run_a64 accept_literal_ctx_field_assign 42
run_rv64 accept_literal_ctx_field_assign 42
run_wat accept_literal_ctx_field_assign 42
run accept_literal_ctx_array_elems 42
run_a64 accept_literal_ctx_array_elems 42
run_rv64 accept_literal_ctx_array_elems 42
run_wat accept_literal_ctx_array_elems 42
run accept_literal_ctx_generic_arg 42
run_a64 accept_literal_ctx_generic_arg 42
run_rv64 accept_literal_ctx_generic_arg 42
run_wat accept_literal_ctx_generic_arg 42
run accept_literal_ctx_union_ctor 42
run_x86_out accept_literal_ctx_print_hole 42
run_a64_out accept_literal_ctx_print_hole '-1 -7' 42
run_rv64_out accept_literal_ctx_print_hole '-1 -7' 42
run_wat_out accept_literal_ctx_print_hole '-1 -7' 42
## The control: a `u64` field is an unsigned context, so the same `5 - 6` still traps, never a wrapped value.
run trap_literal_ctx_field_u64 132
run_a64 trap_literal_ctx_field_u64 133
run_rv64 trap_literal_ctx_field_u64 133
run_wat trap_literal_ctx_field_u64 134

## #1283 - Types §9.1 / Declarations §3.4 at the ASSIGNMENT place. The representability check existed
## at the annotated binding, the array element, the `T(v)` constructor and the call argument, but not at
## a `=` re-assignment or a field store, so `x = 300` / `s.f = 300` into a `u8` were accepted and the
## place held 300 / 44. The five refusals are sema's, so they are backend-independent; the control is
## the in-range half of the same rule and must run on all four backends.
check_build_located reject_narrow_lit_reassign 10 "type mismatch"
check_build_located reject_narrow_arith_reassign 7 "comptime overflow"
check_build_located reject_narrow_lit_field_store 11 "type mismatch"
check_build_located reject_narrow_arith_field_store 8 "comptime overflow"
check_build_located reject_narrow_lit_reassign_signed 11 "type mismatch"
## #1473: `u16` and `i16`, the two widths besides `i8` that `resolve_ty` once left out, each pinned by
## an out-of-range write to an annotated binding (`i8` is pinned by the row above).
check_build_located reject_narrow_lit_reassign_u16 10 "type mismatch"
check_build_located reject_narrow_lit_reassign_i16 11 "type mismatch"
run accept_narrow_reassign_range 42
run_a64 accept_narrow_reassign_range 42
run_rv64 accept_narrow_reassign_range 42
run_wat accept_narrow_reassign_range 42

## #973 — the same fallback, through a gap #966 did not close. `ib_bx_if` built each branch of an
## `if`-in-value-position with `ib_bx`, which asks the expression its OWN type; the bare literal branch
## `else { 1000 }` has none (`VcLit`), so the branch refused, `g13` was refused as `sema-gap literal`
## at that `1000`, and the function fell back to a legacy emitter — where aarch64 and riscv64 built the
## aggregate literal in argument position into the SAME frame slot as the nested call's own aggregate and
## delivered `p15.k3` where 1 was due. NON-VACUOUS: before the fix those two twins answer **3 where 2
## is due**, x86_64 and wasm answer 2. Progen seed 2074800535, reduced by the nightly reducer and then
## by machine; hand-narrowing does not reproduce it — the shape needs the whole set of temporaries.
run issue973_if_branch_context 2
run issue977_struct_lit_field_ctx 2
## #1139 — a binding of an aggregate-returning call under an `unchecked` grant (`s := unchecked mk(41)`,
## `s := unchecked { mk(41) }`). The grant changes only the verification mode (Concurrency §6.2,
## CG-7), but the binding was sized and stored as one scalar word. NON-VACUOUS on the parent at
## 55fa477 (x86_64): the struct rows built and exited 0 where 42 is due, the wide (hidden result
## pointer) row segfaulted (139), and the enum row was refused at build. `_wraps` proves the grant
## still reaches the call's arguments (`M + 42` wraps instead of trapping).
run unchecked_call_struct3 42
run unchecked_call_struct2 42
run unchecked_block_struct3 42
run unchecked_call_struct_wraps 42
run unchecked_call_struct_wide 42
run unchecked_call_ptr_struct 42
run unchecked_call_enum 42
## #1177 — `for s in <iterable>` over two-word `str` elements: a `Slice(str)` param, a local
## `[str; N]`, a range of one written in the loop header, and a `Slice(str)`-returning call. The
## loop variable was bound as one word, or copied from the param's {ptr, len} block. NON-VACUOUS on
## the parent at 2cf60b45 (x86_64): they exited 1, 12, 11, 1 and 0 where 5, 32, 35, 32 and 15 are
## due. A range of a `Slice(str)` PARAM in the header (`xs[1..n]`) is #1180.
run for_slice_str_param 5
run for_str_array 32
run for_slice_str_range 35
run for_slice_str_call 32
run for_slice_str_bytes 15
## A GENERIC `-> Slice(T)` call with `T = str`: the call arm takes `slice_ret_elem`'s answer, not a
## private copy that matched only the literal `Slice(str)` return (review of PR #1224). NON-VACUOUS: the
## parent at 2cf60b45 (x86_64) exited 1, and so did the PR's first head 1618dd05.
run for_slice_str_call_generic 32
## #1211 — `for p in r` over a `Slice(T)` a CALL returned, `T` a struct, enum or `str`: bound first
## (`r := pass(…)`) or iterated directly. x86_64 bound `r` as the nominal two-word `Slice` struct, and a
## direct call iterable knew only a `str` element, so the loop var was one word. NON-VACUOUS on the parent
## 869eeb34 (x86_64): the fixture is refused at build (`r[1].a`); without that row it exits 1, not 42.
run for_slice_call_agg 42
## #1211's review row: the same call-bound views INDEXED. #1211 binds `r := pass(…)` as a slice
## view, so the read goes through the view path — which is bounds-checked by #1293, the PR this one
## stacks on. Stacked alone, `r[2]` past a two-element view read the next element and answered its
## field: 3 over `Slice(str)` (main trapped) and 6 over `Slice(P)` (main refused it at build). Each
## fixture runs its in-bounds control first, so the row is non-vacuous on #1211's own fix too.
run_x86_trap issue1211_call_slice_str_index_oob 132
run_x86_trap issue1211_call_slice_struct_index_oob 132

## #989 — an enum VALUE read through `deref(p)` was emitted as a null enum: `emit_enum_value` sent
## `Expr::Deref` to its catch-all, which built discriminant 0 with an empty payload. So `at`/`get` on
## a `Vec(E)` returned the first variant with zeros whatever was stored. NON-VACUOUS: on the parent
## `55fa477` (x86_64) the fixture exits 101 — element 0, `C(40)`, read back as a zeroed variant.
run issue989_vec_multi_payload_enum 42
## #395, #988 — a `deref(p)` inside a generic instance, where `p : ptr(mut T)` and `T` is a sub-word
## type, loaded and stored 8 bytes: `deref_pointee_bytes` read `p`'s pointee as the raw spelling `T`
## and fell to the 8-byte default. Every `Vec(u8/u16/u32/i8)` read through `at`/`try_at`/`get` widened
## its neighbours into the value and every `set` clobbered them. NON-VACUOUS: on the parent `55fa477`
## (x86_64) the fixture exits 100 — the `Vec(u8)` element 0 read back as 0xD3952A, not 42.
run issue395_vec_subword_generic_deref 42

## #1209 — a struct copied or read through `deref(unchecked bitcast(ptr(J), arg))` is the whole `J`
## (Memory, `deref`; CG-7). NON-VACUOUS: on the parent 9b9fea98 (x86_64) they exit 132 (a garbage `j.t` underflows `- 7`), 139 and 139.
run issue1209_deref_bitcast_struct 42
run issue1209_deref_bitcast_ptr_fields 42
run issue1209_deref_bitcast_field_inline 42
## #986 — `<call>.expect(m)` and a statement `<call>?` were unwrapped inline with success hardcoded to
## variant 0, wrong for the library `Option` (`{None, Some}`), and a struct payload bound with
## `x := <call>.expect(m)` kept only word 0. NON-VACUOUS: on the parent `55fa477` (x86_64) the fixture
## exits 1 — `some42().expect("v")` panicked on `Some(42)`.
run issue986_expect_call_receiver 42
## #986 — the value of `<call>.expect(m)` over a two-word struct, passed straight as an argument, is
## refused instead of delivering one word. NON-VACUOUS: on the parent `55fa477` (x86_64) it built rc 0
## and the program died with SIGSEGV (rc 139).
build_reject_has issue986_expect_multiword_value_reject "only one word would arrive (#986)"
## #988 — `v.push(x)` on a `Vec(u32)` infers `T` from the receiver; below two words the instance was
## tagged by the receiver's NAME and `size(T)` inside it fell to 8 bytes, so every UFCS push on a
## sub-word `Vec` stored with an 8-byte stride. NON-VACUOUS: on the parent with the #395 fix (x86_64)
## the fixture exits 100 — the `Vec(u32)` element 1 read 0.
run issue988_vec_ufcs_subword_instance 42
## #1230 — the receiver's type comes from the binding the occurrence sees (Declarations §5–§6): a copy
## of another local, a name rebound in an inner block, a fn's tail expression, a method call's result.
## NON-VACUOUS: on the parent 19b25a58 (x86_64) the fixture exits 100.
run issue1230_ufcs_receiver_binding 42
## …and a receiver whose type is not read (copied out of a struct field) is refused at its line; the
## parent built it and ran to 100.
build_reject_has issue1230_ufcs_receiver_unread_reject "cannot be inferred from its receiver"

## #987 — `v[i]`, `v[i] = x` and `v[lo..hi]` on a `Vec` are `at`, `index_set` and `index_range`
## (Types §4.5, Stdlib appendix §6); they were the built-in index over the handle's own words.
## NON-VACUOUS: on the parent `7bb90a3a` (x86_64) the fixture exits 100 — `v[0]` did not read 40.
run issue987_vec_index_ops 42

## #987 — `v.at(i)` / `v.index_set(i, x)` / `v.index_range(lo, hi)` infer `T` through the auto-ref
## `ptr(Vec(T))` parameter. NON-VACUOUS: on the parent `7bb90a3a` (x86_64) the build is refused —
## the generic call "cannot be inferred here".
run issue987_vec_ufcs_autoref 42

## #987 — `v[i].f = x` on a `Vec` is refused: `v[i]` is `at`, a value. NON-VACUOUS: on the parent
## `7bb90a3a` (x86_64) the build fails (rc 1) with an unrelated lowering message, without the needle.
build_reject_has issue987_vec_index_field_write "a value, not a place"

issue987_lib_spelling_test

## #1321 — `for x in xs` over struct/enum elements kept its hidden index at `slot(x) + stride`, which
## is the body's first local, so a body binding a local reset the index and the loop ran once.
## NON-VACUOUS: on the parent `c5fc685d` (x86_64) the fixture exits 1.
run for_aggregate_body_local 42

## #1406 — a program that DECLARES a function named `sub` was lowered as the internal str-view
## `sub(s, start, len)`, because the classifier and two emit arms keyed on the callee TEXT alone. The
## crash is one arm (`emit_sub_pair` dereferenced the null `arg_expr_at` answer for an argument the call
## does not have); the other is a valid program refused. NON-VACUOUS on the parent c00eae90 (x86_64):
## the first SIGSEGVs at 139 with no diagnostic, the second is refused at 1; `check` answers 0 on both.
## Each has the identical program under `take` measured green on that parent, which is the post-fix shape.
run issue1406_declared_sub_slice_ret 42
run issue1406_declared_sub_value 42
## #1403: a `for` over a `Slice(T)` local bound WITHOUT an annotation. x86_64-only (`run_x86`, so the
## arch sweeps' `^run [a-z]` grep skips it): the width fix is in x86_64's `for` arm, and the other
## backends' misses are rows of scripts/known-deviations.tsv (#1201 aarch64/riscv64, #1186 wasm).
run_x86 issue1403_for_slice_bound_no_annotation 42
## #1403 / Types §6.4, Control Flow §6 — `for` over a `u8`/`i8` slice in the issue's remaining shapes.
## NON-VACUOUS: 1, 139, 132 and 0 on `e77d025e` / `cdcecb5c` (x86_64).
run_x86 issue1403_for_byte_slice_rows 42
## #1502 / Declarations §5+§6.1 — a local declared in a nested block of one function with a module
## constant's name must leave the constant alone; another function's read after it ran answers the
## constant. aarch64, riscv64 (`.data` label) and wasm (`global.set`) stored the local into the constant's
## own cell: the parent fde7acec answers 5 there (case 1, class 1), 99 on x86_64. Those three now trap on
## the declaration (fail-loud stub), known deviations under #1502.
run issue1502_block_local_module_binding 99
## #1318 — a single `match` payload typed `Slice(T)` of struct/enum/str elements is bound as a slice
## view, not as the nominal two-word `Slice` struct (whose `for` copied one word per element).
## NON-VACUOUS: on the parent `cc1064e3` (x86_64) the build is refused at `ps[1].a`, and without that
## check the fixture exits 2 (a struct-element sum read the wrong words).
run match_slice_payload_for 42
## #1434 — a declared `shl`/`shr` is a call to THAT declaration, not the intrinsic keyed on the text:
## a one-argument user `shl` reached `emit_shift_pair`, which read argument positions 1 and 2 of a
## one-argument call. NON-VACUOUS: on the parent (x86_64) both builds are refused with exit 139.
run issue1434_declared_shl_value 42
run issue1434_declared_shr_value 42
run issue1434_declared_shl_two_args 42
run issue1434_declared_shr_two_args 42
## #1434 (the rest of it) — every name-keyed intrinsic arm asks one predicate, `lower_layout::intrinsic_callee`;
## each fixture reaches the legacy x86_64 path (an f64 literal) and failed on the parent (139, 40, 32 or 1).
run issue1434_declared_size_legacy 42
run issue1434_declared_align_legacy 42
run issue1434_declared_len_legacy 42
run issue1434_declared_str_at_legacy 42
run issue1434_declared_str_eq_legacy 42
run issue1434_declared_byte_at_legacy 42
run issue1434_declared_bytes_legacy 42
run issue1434_declared_panic_legacy 42
run issue1434_declared_forget_legacy 42
## #1719 — a call to such a program-declared fn whose arguments it does not accept is refused, located,
## until spec#166 decides shadowing against overloading; each reject row compiled silently on the parent.
check_build_located reject_issue1719_declared_len_str 11 "type mismatch"
check_build_located reject_issue1719_declared_len_str_param_ufcs 7 "type mismatch"
check_build_located reject_issue1719_declared_len_view 8 "type mismatch"
run accept_issue1719_declared_len_u64 42
run accept_issue1719_declared_len_array_param 42
check_build_located reject_issue1719_fc_align_u64_to_str 12 "type mismatch"
check_build_located reject_issue1719_fc_byte_at_field 13 "type mismatch"
check_build_located reject_issue1719_fc_len_deref_field 12 "type mismatch"
check_build_located reject_issue1719_fc_len_slice_field 14 "type mismatch"
check_build_located reject_issue1719_fc_len_str_field 13 "type mismatch"
check_build_located reject_issue1719_fc_len_str_to_ptr 12 "type mismatch"
check_build_located reject_issue1719_fc_len_u64_to_str 12 "type mismatch"
check_build_located reject_issue1719_fc_len_ufcs_field 13 "type mismatch"
check_build_located reject_issue1719_fc_len_view_expr 12 "type mismatch"
check_build_located reject_issue1719_fc_panic_field 13 "type mismatch"
check_build_located reject_issue1719_fc_shl_str_field 13 "type mismatch"
check_build_located reject_issue1719_fc_size_u64_to_str 12 "type mismatch"
check_build_located reject_issue1719_fc_str_at_str_to_ptr 12 "type mismatch"
check_build_located reject_issue1719_fc_str_eq_fields 13 "type mismatch"
run accept_issue1719_fc_len_deref_u64_field 42
run accept_issue1719_fc_len_ptr_u8 42
run accept_issue1719_fc_len_str_field_str 42
run accept_issue1719_fc_len_u64_call 42
run accept_issue1719_fc_len_u8_widen 42
run accept_issue1719_fc_len_ufcs_u64 42
run accept_issue1719_fc_str_eq_str_fields 42
## #1718 — a program-declared `bitcast` is a call to that declaration (Grammar §2.3; Declarations §6.1): the
## parser builds the reinterpret only for two arguments, and beside a program `bitcast` only when the first
## argument is a type (the call only the prelude accepts).
## NON-VACUOUS on the parent da8f96af: the two-argument row answered 34 on every backend, the zero- and
## one-argument rows were refused at parse time.
run issue1718_declared_bitcast_two_args 42
run issue1718_declared_bitcast_zero_args 42
run issue1718_declared_bitcast_one_arg 42
run issue1718_declared_bitcast_type_arg 42
check_build_located reject_issue1718_bitcast_one_arg_undeclared 7 "unbound name"
run array_assign_same_type 42
check_build_located reject_array_deref_elem 5 "type mismatch"
check_build_located reject_array_deref_len 5 "type mismatch"
check_build_located reject_array_deref_assign 5 "type mismatch"
check_build_located reject_array_assign_len 6 "type mismatch"

## #992 — `alloc::with(ar)` inside a match arm, and a match inside `alloc::with`, pass the ambient
## `ptr(ar)` to a call that omits its allocator (Memory §5.2.1); the splice never walked a `match`.
## NON-VACUOUS: on the parent `488186d7` (x86_64) the fixture exits 1 — the allocator trap.
run issue992_alloc_with_match_arm 42

## #1256 — a generic call returning its type parameter (`mk(S1, x)`, `vec::at(S1, ptr(v), i)`) passed
## straight as an argument pushed its first returned word as the callee's by-reference block pointer, and
## a `-> T` instance at `T = Option(u64)` returned the discriminant alone. NON-VACUOUS: on the parent
## `c5fc685d` (x86_64) the fixture dies with SIGSEGV (139).
run issue1256_generic_ret_arg 42
## #1324 — a generic `-> T` call at an enum wider than seven words (`mk(Option(S9), …)`) has no hidden
## result pointer yet; both positions are refused at the call. NON-VACUOUS: on the parent `992bd767`
## (x86_64) the bound form built and returned 10 (a wrong value), the passed form ran to SIGSEGV (139).
build_reject_has issue1324_wide_gen_enum_bound "generic call returning an enum wider than seven words is not supported yet"
build_reject_has issue1324_wide_gen_enum_arg "generic call returning an enum wider than seven words is not supported yet"
## #1684 — an `out` / `in out` SCALAR bound to a place that is not a plain frame local: the x86_64
## `emit_out_scalar_arg` claimed only a `Var` and asked `entry_of`, whose unbound sentinel is frame entry
## 0. A module GLOBAL therefore passed `leaq -8(%rbp)` — the caller's own first frame word — and the
## callee wrote THERE while the global kept its old value (a silent wrong value); an array ELEMENT fell to
## the value path, which loaded THROUGH the element address, so the callee stored through the element's
## VALUE as a pointer. NON-VACUOUS: on the parent `1b3b22e0` (native x86_64) the element fixture exits
## **139 (SIGSEGV)** and the two global fixtures answer **12** and **105** where 21 and 111 are due.
## x86_64-scoped (`run_x86`, sweep-excluded): the fix is in the legacy x86 lower, and `alatyr ir`
## declines every one of these functions (`NotYet(signature: parameter with a mode)` / `NotYet(expr
## Call)`), so no IR shape is being papered over (#980). aarch64 answers 139 for the element shape too —
## measured on this tree, filed as #1692; it is not this row's claim.
run_x86 issue1684_out_array_elem 21
run_x86 issue1684_out_global_scalar 22
run_x86 issue1684_inout_global 111
## #1684, review of PR #1694 (B1): a ONE-BYTE element (`[u8; N]`, packed) bound to an out/in-out u8. The
## x86_64 callee stores a whole word through its place, so passing the element's address wrote eight bytes
## over one: the PR's first head d4461e92 answered 3 (`b[2]` zeroed) and 5 (the next local overwritten),
## where its parent 1b3b22e0 died with SIGSEGV (139). Refused at the argument until the callee writes at
## the declared width. The control row holds the refusal to one-byte elements: u16/u32/i32/bool elements
## sit in 8-byte cells and still answer 42.
build_reject_has issue1684_out_u8_elem_mid "a byte-packed array element is not supported as an out/in-out place argument on x86_64 yet"
build_reject_has issue1684_out_u8_elem_last "a byte-packed array element is not supported as an out/in-out place argument on x86_64 yet"
run_x86 issue1684_out_narrow_word_elem 42
## #1681 — an `@inline` callee that is ALSO comptime-variadic. The call-site dispatch took the `@inline`
## expander first, and `emit_inline_call` binds every parameter as an ordinary value: it never set
## `cx.pack_args`, so the body's `comptime for a in args` unrolled ZERO times and only the trailing
## expression survived. NON-VACUOUS: on the parent `1b3b22e0` (native x86_64, default, `x86-legacy` and
## `x86-ir` alike) the fixtures exit **2** and **12** where 42 is due; the same callees WITHOUT `@inline`
## answer 42 and 132 (`test/variadic_sum.al`, `test/variadic_accum.al`). The fix routes a comptime
## variadic to `emit_variadic_body`, the one expander that threads the pack (§7.1), which still emits no
## `call`, so CG-10's `@inline` contract holds.
run_x86 issue1681_inline_variadic_tail 42
run_x86 issue1681_inline_variadic_fixed 42
## #1827 / Memory §4.3 — `deref(deref(p)).f` through a pointer-to-pointer. NON-VACUOUS: 0 on the
## Stage1 of `a5fc9766` and the 0.6.0 seed (x86_64).
run issue1827_deref_deref_param 42
run_x86 issue1827_deref_deref_field 42
## #1983 / ABI appendix §3.3 — a no-result `main` exits 0, not with the register its body left behind.
## Registered as plain `run`, so the sweeps carry it to aarch64, riscv64 and wasm.
run issue1983_noresult_main_exit 0
## #2037 / Modules §6.1, §6.7 — two modules each declare a global `X` (and a const `Y`): the twins
## qualify the data label by its module when the name collides. NON-VACUOUS: assemble/1 on aarch64,
## riscv64 and wasm at the parent (two cells under one bare label).
run issue2037_same_name_globals_two_modules 42
run_a64 issue2037_same_name_globals_two_modules 42
run_rv64 issue2037_same_name_globals_two_modules 42
run_wat issue2037_same_name_globals_two_modules 42
## #1712 / Functions §2.3 — `in out` / `out` scalar parameters write the caller's local, also when a
## callee passes its own `in out` parameter on. NON-VACUOUS: wasm run/134 at the parent (the legacy
## callee's trap at the write; 12 before #1694).
run issue1712_inout_scalar_local_place 42
run_a64 issue1712_inout_scalar_local_place 42
run_rv64 issue1712_inout_scalar_local_place 42
run_wat issue1712_inout_scalar_local_place 42

## #719: a generic enum result passed directly as an argument.
run issue719_generic_enum_direct_arg 42
run_a64 issue719_generic_enum_direct_arg 42
run_rv64 issue719_generic_enum_direct_arg 42
run_wat issue719_generic_enum_direct_arg 42
## #719: the same with a multi-word payload.
run issue719_multiword_enum_direct_arg 42
run_a64 issue719_multiword_enum_direct_arg 42
run_rv64 issue719_multiword_enum_direct_arg 42
run_wat issue719_multiword_enum_direct_arg 42
## #855: an enum literal as a match scrutinee.
run issue855_enum_literal_match 42
run_a64 issue855_enum_literal_match 42
run_rv64 issue855_enum_literal_match 42
run_wat issue855_enum_literal_match 42
## #1478: a field of an element of an array built by calls.
run issue1478_call_built_array_elements 12
run_a64 issue1478_call_built_array_elements 12
run_rv64 issue1478_call_built_array_elements 12
run_wat issue1478_call_built_array_elements 12
## #2088: a module-global element store evaluates its index before its value.
run issue2088_store_global_order 32
run_a64 issue2088_store_global_order 32
run_rv64 issue2088_store_global_order 32
run_wat issue2088_store_global_order 32

# ==================================================================================================
# THE DRIVER, part 2 — self-test, schedule, execute, report.
# ==================================================================================================
E2E_PHASE=dispatch
_e2e_check_armed || exit 1
E2E_RECORDED="$E2E_N"
if [ -n "${ALATYR_E2E_LIST_ROWS:-}" ]; then
  if [ -n "$SHARD" ]; then
    for ((i = 1; i <= E2E_RECORDED; i++)); do
      _e2e_shard_of "$i" "${E2E_ROW[i]}" "$SHARD_N"
      [ "$E2E_SHARD_OF" = "$SHARD_K" ] && printf '%s\t%s\n' "$i" "${E2E_ROW[i]}"
    done
    exit 0
  fi
  for ((i = 1; i <= E2E_RECORDED; i++)); do printf '%s\n' "${E2E_ROW[i]}"; done
  exit 0
fi

## A `*_has` needle that appears in its OWN fixture's comments makes the assertion VACUOUS — but ONLY
## if the helper greps the SOURCE. It does not: `fmt_test_has` and `fmt_test_has_all` grep `$o1`, the
## FORMATTER'S output (see their bodies). A needle taken from the fixture's own `##` comment is then
## exactly the right needle — it asserts what Tooling §4.3.4 demands, that the comment survives
## VERBATIM through `fmt`. `fmt_test`'s own check compares only the `##` COUNT, so it catches a
## DELETED comment but not a REWRITTEN one; the needle is the only thing that catches the rewrite.
##
## This check was added on the opposite reading and flagged twenty such rows, all legitimate, and
## caused one to be deleted (#1444, then #1448 — both mine, both corrected here). It is retired rather
## than deleted: the recording phase and the baseline reporting stay, so a future `*_has` helper that
## DOES grep the source is caught. The list of such helpers is `SOURCE_GREPPING_HAS` and is empty,
## deliberately; adding a helper name to it is the way to re-arm this for that helper.
NEEDLE_BASELINE="$ROOT/scripts/needle.baseline"
SOURCE_GREPPING_HAS=""
_e2e_needle_check() {
  local i kind name needle line key n_new=0 n_base=0 n_unused=0 seen="" base=""
  [ -f "$NEEDLE_BASELINE" ] && base="$(grep -v '^#' "$NEEDLE_BASELINE" | grep -v '^$' || true)"
  for i in $(seq 1 "$E2E_RECORDED"); do
    eval "set -- ${E2E_ROW[$i]}"
    kind="$1"
    case "$kind" in $SOURCE_GREPPING_HAS) ;; *) continue ;; esac
    name="$2"; shift 3
    [ -f "$E2E_TEST/$name.al" ] || continue
    for needle in "$@"; do
      grep '^[[:space:]]*##' "$E2E_TEST/$name.al" | grep -qF -- "$needle" || continue
      key="$name	$needle"
      seen="$seen$key
"
      if [ -n "${ALATYR_E2E_NEEDLE_LIST:-}" ]; then printf '%s\n' "$key"; continue; fi
      if printf '%s\n' "$base" | grep -qxF -- "$key"; then
        n_base=$((n_base+1))
      else
        echo "FAIL needle_$name: the needle [$needle] appears in this fixture's own \`##\` comments, so"
        echo "     the assertion greps a string it planted itself and cannot fail. Either reword the"
        echo "     comment, or choose a needle the comment does not contain."
        n_new=$((n_new+1))
      fi
    done
  done
  if [ -n "$base" ]; then
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      printf '%s' "$seen" | grep -qxF -- "$line" || { n_unused=$((n_unused+1)); echo "allow-unused needle: ${line%%	*}"; }
    done <<< "$base"
  fi
  if [ "$n_base" != 0 ] || [ "$n_unused" != 0 ]; then
    ## `*** e2e` so `full.sh`'s existing summary grep surfaces it on the console. The debt is only
    ## worth carrying if it is visible on EVERY run; buried in a log it decays like the prose did.
    echo "*** e2e: $n_base *_has assertion(s) CANNOT FAIL — the needle is in the fixture's own comments ***"
    echo "     (grandfathered in scripts/needle.baseline; each is a vacuous row. Fixing one removes its line.)"
  fi
  [ "$n_new" = 0 ] || { echo "FAIL: $n_new new vacuous *_has assertion(s); see above"; return 1; }
  return 0
}
if [ -n "${ALATYR_E2E_NEEDLE_LIST:-}" ]; then _e2e_needle_check; exit 0; fi
_e2e_needle_check || fail=1

## Run ONE row: private scratch, private `fail`, output captured, wall time recorded.
## Called in a subshell, so nothing a row does to a shell variable can reach another row.
# The `_rx_` prefix is not decoration. Bash has DYNAMIC scope: a `local t0` here is visible to
# everything the row calls, and `native_test_runner_test` assigns `t0`/`t1` itself (it times `-j1` vs
# `-j4`). It therefore overwrote this function's own clock and the row's recorded duration came out as
# minus 1.8e15 ms. Nothing a helper can plausibly name may collide with a driver local.
_row_exec() { # idx
  local _rx_idx="$1" _rx_t0 _rx_t1
  T="$WORK/s/$_rx_idx"
  rm -rf "$T"; mkdir -p "$T" || { echo 1 0 > "$WORK/rc/$_rx_idx"; return; }
  fail=0
  E2E_PHASE=run
  # `EPOCHREALTIME`'s decimal separator follows LC_NUMERIC — with a comma locale the arithmetic below
  # would abort — so both separators are stripped. (`LC_ALL=C` is exported above as well; this is belt
  # and braces, because getting it wrong reads as a runner bug in an unrelated row.)
  _rx_t0=${EPOCHREALTIME//[.,]/}
  eval "t_${E2E_ROW[_rx_idx]}" > "$WORK/out/$_rx_idx" 2>&1
  _rx_t1=${EPOCHREALTIME//[.,]/}
  printf '%s %s\n' "$fail" "$(( (_rx_t1 - _rx_t0) / 1000 ))" > "$WORK/rc/$_rx_idx"
}

_e2e_runtime_timeout_probe() {
  _e2e_exec_timed 0.1s sleep 30 >/dev/null 2>&1
  local _e2e_rc=$?
  ## Drive the REAL reporting helper — the one every row calls — and not a private copy of its
  ## decision. The first cut of this probe wrote its own FAIL line and set `fail` itself, which left
  ## `_e2e_runtime_failure` (the function that decides whether a ceiling breach is a failure AT ALL)
  ## with no self-test: measured on this tree, turning its `timeout` arm into a note kept the entire
  ## suite green. That is the #470 shape inside the detector itself.
  if _e2e_runtime_failure "e2e_timeout_probe" "$_e2e_rc"; then return; fi
  echo "FAIL e2e_timeout_probe: child returned rc=$_e2e_rc state=$E2E_RUNTIME_STATE"
  fail=1
}

## THE GATE OF THE GATE (AGENTS.md: "an invariant nobody has seen fail is decoration").
##
## This runs on EVERY invocation, before the suite, and proves by experiment that the machinery still
## detects. It drives the REAL helpers through the REAL `E2E_PHASE=run` path, over throwaway fixtures
## in a private fixture root, and asserts the verdict each one must produce. If any of these stops
## behaving, the suite is not run at all: a green gate whose detector is broken is worse than a red one.
_e2e_selftest() {
  local d="$WORK/selftest" keep_test="$E2E_TEST" bad=0
  mkdir -p "$d"
  printf 'main := fn() -> u64 {\n  return 42\n}\n'                    > "$d/gate_ok.al"
  printf 'main := fn() -> u64 {\n  return 41\n}\n'                    > "$d/gate_wrong_exit.al"
  printf 'main := fn() -> u64 {\n  return nonexistent_name_xyz\n}\n'  > "$d/gate_no_compile.al"
  E2E_TEST="$d"
  _st() { # expect(ok|fail), label, kind, args…
    local expect="$1" label="$2"; shift 2
    T="$WORK/s/selftest"; rm -rf "$T"; mkdir -p "$T"
    fail=0
    E2E_PHASE=run
    "$@" > "$d/last.out" 2>&1
    local got=fail; [ "$fail" = 0 ] && got=ok
    if [ "$got" = "$expect" ]; then
      echo "ok   e2e_selftest($label): $expect, as required"
    else
      echo "FAIL e2e_selftest($label): the runner said '$got', it must say '$expect'"
      sed 's/^/     | /' "$d/last.out"
      bad=1
    fi
  }
  # 1. a correct program passes …
  _st ok   accept              run gate_ok 42
  # 2. … and a WRONG EXIT CODE is caught. (Plant this by hand in a real fixture and the run must go
  #    red naming it — that experiment is what this row makes permanent.)
  _st fail wrong_exit          run gate_wrong_exit 42
  # 3. a fixture that STOPS COMPILING is a failure, not a skip.
  _st fail does_not_build      run gate_no_compile 42
  # 4. a fixture that is ABSENT is a failure (MISS), not a silent pass.
  _st fail absent_fixture      run gate_no_such_fixture 42
  # 5. a hanging child is a located FAIL row, and the self-test itself returns.
  _st fail runtime_timeout     _e2e_runtime_timeout_probe
  if grep -qF 'FAIL e2e_timeout_probe: runtime timeout after 0.1s' "$d/last.out"; then
    echo "ok   e2e_selftest(runtime_timeout): bounded child produced a concrete FAIL row"
  else
    echo "FAIL e2e_selftest(runtime_timeout): timeout row was not concrete"
    bad=1
  fi
  # 5a. … and it was RE-OBSERVED before being reported. A mechanism that gave up after the first
  #     attempt would produce exactly the row above, so the count is what separates the two.
  if [ "$E2E_RUNTIME_ATTEMPTS" = "$((E2E_RUNTIME_RETRIES + 1))" ]; then
    echo "ok   e2e_selftest(runtime_reobserve_hang): a hanging child was observed $E2E_RUNTIME_ATTEMPTS time(s) and still failed"
  else
    echo "FAIL e2e_selftest(runtime_reobserve_hang): a hanging child was observed $E2E_RUNTIME_ATTEMPTS time(s), want $((E2E_RUNTIME_RETRIES + 1))"
    bad=1
  fi
  # 5b. THE OTHER DIRECTION. A child that breaches the ceiling once and then finishes must NOT be
  #     reported, and the caller must see the SECOND observation's status — not 124, and not a
  #     fabricated success. Without this row, an "eraser" that swallowed every timeout would pass 5
  #     and 5a as long as it swallowed nothing that hangs forever. The first attempt drops a marker
  #     and sleeps past the deadline; the second finds the marker and exits 42.
  local starve_mark="$d/runtime_starve.mark" starve_rc starve_state
  if [ "$E2E_RUNTIME_RETRIES" -ge 1 ]; then
    rm -f "$starve_mark"
    _e2e_exec_timed 0.3s bash -c 'if [ -e "$1" ]; then exit 42; fi; : > "$1"; sleep 30' _ "$starve_mark" >/dev/null 2>&1
    starve_rc=$?; starve_state="$E2E_RUNTIME_STATE"
    if [ "$starve_state" = exited ] && [ "$starve_rc" = 42 ] && [ "$E2E_RUNTIME_ATTEMPTS" = 2 ]; then
      echo "ok   e2e_selftest(runtime_reobserve_starved): a one-off ceiling breach is re-observed and its second status reported"
    else
      echo "FAIL e2e_selftest(runtime_reobserve_starved): rc=$starve_rc state=$starve_state attempts=$E2E_RUNTIME_ATTEMPTS, want 42/exited/2"
      bad=1
    fi
  else
    ## The knob exists to REPRODUCE the pre-#537 behaviour on purpose, so it must be impossible to
    ## mistake such a run for a gate verdict. `***` so the console summary carries it.
    echo "*** e2e: ALATYR_E2E_RUNTIME_RETRIES=0 — a ceiling breach is reported from ONE observation, taken"
    echo "         under whatever load the machine happened to carry. That is the pre-#537 behaviour and it"
    echo "         cannot tell a hang from starvation; this run is NOT a gate verdict. ***"
  fi
  # 6. a legal timeout-looking child status is preserved when the completion marker is present.
  local status_124 status_137 state_124 state_137 capture_status capture_state capture_output
  _e2e_exec_timed 0.1s bash -c 'exit 124' >/dev/null 2>&1; status_124=$?; state_124="$E2E_RUNTIME_STATE"
  _e2e_exec_timed 0.1s bash -c 'exit 137' >/dev/null 2>&1; status_137=$?; state_137="$E2E_RUNTIME_STATE"
  if [ "$state_124" = exited ] && [ "$status_124" = 124 ] && [ "$state_137" = exited ] && [ "$status_137" = 137 ]; then
    echo "ok   e2e_selftest(runtime_status): preserved child exits 124 and 137"
  else
    echo "FAIL e2e_selftest(runtime_status): 124=$status_124/$state_124 137=$status_137/$state_137"
    bad=1
  fi
  _e2e_exec_capture_combined "$d/runtime_capture.out" bash -c 'printf "runtime stdout\n"; printf "runtime stderr\n" >&2; exit 124'
  capture_status=$?
  capture_state="$E2E_RUNTIME_STATE"
  capture_output="$(<"$d/runtime_capture.out")"
  if [ "$capture_state" = exited ] && [ "$capture_status" = 124 ] \
    && [ "$capture_output" = $'runtime stdout\nruntime stderr' ]; then
    echo "ok   e2e_selftest(runtime_capture): preserved combined stdout/stderr and status 124"
  else
    echo "FAIL e2e_selftest(runtime_capture): status=$capture_status state=$capture_state output=[$capture_output]"
    bad=1
  fi
  # 7. `build_reject` is satisfied only by a NON-ZERO build …
  _st ok   build_reject_hit    build_reject gate_no_compile
  # 8. … and must NOT be satisfied by a program that builds fine.
  _st fail build_reject_miss   build_reject gate_ok
  # 9. `build_reject_has`'s NEEDLE is load-bearing: an unsatisfiable needle must fail even though the
  #    build did fail (this is the difference between `build_reject` and `build_reject_has`).
  _st fail needle_unsatisfiable build_reject_has gate_no_compile 'no compiler will ever print this'
  # 10. … while the real diagnostic satisfies it.
  _st ok   needle_satisfied    build_reject_has gate_no_compile 'unbound name at line 2 in gate_no_compile'
  # 11. `check_accept`/`check_reject` are not interchangeable.
  _st ok   check_accept_hit    check_accept gate_ok
  _st fail check_accept_miss   check_accept gate_no_compile
  _st ok   check_reject_hit    check_reject gate_no_compile
  _st fail check_reject_miss   check_reject gate_ok
  # 12. artifacts land in the ROW's scratch directory and nowhere else — the property that makes two
  #     rows naming one fixture safe. A helper writing to a name-keyed path under `target/` would
  #     leave this file unwritten (and clobber the other row's binary).
  T="$WORK/s/selftest"; rm -rf "$T"; mkdir -p "$T"; fail=0; E2E_PHASE=run
  run gate_ok 42 > "$d/last.out" 2>&1
  if [ -f "$T/e2e_gate_ok.out" ] && [ ! -e "$ROOT/target/e2e_gate_ok.out" ]; then
    echo "ok   e2e_selftest(row_isolation): the row's artifact is under \$T, not target/"
  else
    echo "FAIL e2e_selftest(row_isolation): artifact not confined to \$T ($T)"
    bad=1
  fi
  # 13. arming really happened: the table-facing name is the recording stub, and the CLONE is the
  #     helper itself (not the stub, and not a textual approximation of it — cloning the clone
  #     reproduces it exactly, which is the `declare -f` round-trip the whole scheme rests on).
  if declare -f run | grep -q '_dispatch run'; then
    echo "ok   e2e_selftest(armed): the table-facing helper is the recording stub"
  else
    echo "FAIL e2e_selftest(armed): 'run' was not armed — the table would execute inline, serially"
    bad=1
  fi
  if declare -f t_run | grep -q '_dispatch'; then
    echo "FAIL e2e_selftest(clone): t_run is the stub, not the helper — every row would be a no-op"
    bad=1
  else
    local b2
    b2="$(declare -f t_run)"; b2="${b2#t_run}"
    eval "_e2e_clone_probe$b2"
    if [ "$(declare -f t_run | tail -n +2)" = "$(declare -f _e2e_clone_probe | tail -n +2)" ]; then
      echo "ok   e2e_selftest(clone): the helper survives the declare -f round trip byte-identically"
    else
      echo "FAIL e2e_selftest(clone): the declare -f round trip is not faithful"
      bad=1
    fi
    unset -f _e2e_clone_probe
  fi
  # 14. THE COMPLETENESS DECIDER, in every direction it has (issue #600). `_e2e_completeness_check`
  #     and `_e2e_report`'s lost-row branch are the only three lines that make `rows=`/`executed=`
  #     mean anything, and nothing drove them: measured, dropping one row from `_e2e_dispatch` and
  #     turning both into notes left the suite printing `*** e2e: all green ***` with
  #     `executed=0 lost=1 assertions=0` — a run that executed NOTHING, reported green.
  #     Everything this function is defined after is reachable from here: the self-test is CALLED
  #     below `_e2e_report`'s definition, not at the point of its own.
  local comp_out comp_rc
  comp_out="$(_e2e_completeness_check 5 5 0 5 '' 2>&1)"; comp_rc=$?
  if [ "$comp_rc" = 0 ] && [ -z "$comp_out" ]; then
    echo "ok   e2e_selftest(complete_run): a run that covered its table is not an accusation"
  else
    echo "FAIL e2e_selftest(complete_run): rc=$comp_rc out=[$comp_out]"; bad=1
  fi
  comp_out="$(_e2e_completeness_check 4 5 1 5 '' 2>&1)"; comp_rc=$?
  case "$comp_rc:$comp_out" in
    1:*'executed 4 of 5 rows'*'1 were lost'*)
      echo "ok   e2e_selftest(lost_row_counts): a row the runner lost is a failure, named and counted" ;;
    *) echo "FAIL e2e_selftest(lost_row_counts): rc=$comp_rc out=[$comp_out]"; bad=1 ;;
  esac
  comp_out="$(_e2e_completeness_check 5 5 0 9 '' 2>&1)"; comp_rc=$?
  case "$comp_rc:$comp_out" in
    1:*'recorded 9 rows but only 5 were selected'*)
      echo "ok   e2e_selftest(unselected_rows): an unfiltered run that lost table rows is a failure" ;;
    *) echo "FAIL e2e_selftest(unselected_rows): rc=$comp_rc out=[$comp_out]"; bad=1 ;;
  esac
  #     …and the eraser control: a FILTERED run legitimately selects fewer rows, and a decider that
  #     refused every short selection would make `scripts/e2e_fast.sh` permanently red.
  _e2e_completeness_check 5 5 0 9 'some-filter' >/dev/null 2>&1
  if [ $? = 0 ]; then
    echo "ok   e2e_selftest(filtered_selection): a filtered run may select fewer rows than recorded"
  else
    echo "FAIL e2e_selftest(filtered_selection): a filtered run was called incomplete"; bad=1
  fi
  #     A run can be short in BOTH ways at once, and neither line may swallow the other.
  comp_out="$(_e2e_completeness_check 4 5 1 9 '' 2>&1)"
  if [ "$(printf '%s\n' "$comp_out" | grep -c '^FAIL:')" = 2 ]; then
    echo "ok   e2e_selftest(both_shortfalls): the two completeness failures are reported separately"
  else
    echo "FAIL e2e_selftest(both_shortfalls): out=[$comp_out]"; bad=1
  fi
  # 15. …and the REAL reporter's lost-row branch, which is the one that notices in the first place.
  #     Driven over row 1 of the real table with its result files removed — exactly the state
  #     `_row_exec` leaves when it never ran. `COSTFILE` is redirected so the schedule the next run
  #     reads is untouched.
  local keep_n="$E2E_N" keep_cost="$COSTFILE"
  COSTFILE="$d/selftest_cost.tsv"
  E2E_N=1
  rm -f "$WORK/rc/1" "$WORK/out/1"
  fail=0
  _e2e_report > "$d/report_lost.out" 2>&1
  if [ "$fail" = 1 ] && [ "$E2E_LOST" = 1 ] && [ "$E2E_EXECUTED" = 0 ] &&
     grep -q 'the runner produced no result for this row' "$d/report_lost.out"; then
    echo "ok   e2e_selftest(report_lost_row): a row with no result is a located FAIL, not a smaller run"
  else
    echo "FAIL e2e_selftest(report_lost_row): fail=$fail lost=$E2E_LOST executed=$E2E_EXECUTED"
    sed 's/^/     | /' "$d/report_lost.out"
    bad=1
  fi
  #     The eraser control for it: a row that DID produce a result is not a lost row.
  printf '0 5\n' > "$WORK/rc/1"; : > "$WORK/out/1"
  fail=0
  _e2e_report > "$d/report_ok.out" 2>&1
  if [ "$fail" = 0 ] && [ "$E2E_LOST" = 0 ] && [ "$E2E_EXECUTED" = 1 ]; then
    echo "ok   e2e_selftest(report_present_row): a row that produced a result is counted as executed"
  else
    echo "FAIL e2e_selftest(report_present_row): fail=$fail lost=$E2E_LOST executed=$E2E_EXECUTED"; bad=1
  fi
  rm -f "$WORK/rc/1" "$WORK/out/1" "$d/selftest_cost.tsv" "$d/selftest_cost.tsv.new"
  E2E_N="$keep_n"; COSTFILE="$keep_cost"
  E2E_EXECUTED=0; E2E_LOST=0; E2E_FAILED=0
  # 16. THE EXTERNAL-SCRIPT VERDICT. An `ext_test` row's whole verdict is another script's exit
  #     status, so a script that stops turning its own findings into a non-zero exit is invisible.
  #     Measured on the parent with `package_cli_test.sh`'s `exit "$fail"` neutered: the suite said
  #     `*** e2e: all green ***` with `FAIL noarg_help: …` in its own replayed output.
  printf 'ok   probe: fine\n' > "$d/ext_clean.log"
  printf 'ok   probe: fine\nFAIL probe: it is not fine\n' > "$d/ext_accusing.log"
  local ext_out ext_rc
  _ext_verdict extprobe 0 "$d/ext_clean.log" > "$d/ext1.out" 2>&1; ext_rc=$?
  if [ "$ext_rc" = 0 ] && grep -qx 'ok   extprobe(ext): exit 0' "$d/ext1.out"; then
    echo "ok   e2e_selftest(ext_clean): a clean external script is one ok row"
  else
    echo "FAIL e2e_selftest(ext_clean): rc=$ext_rc out=[$(cat "$d/ext1.out")]"; bad=1
  fi
  _ext_verdict extprobe 3 "$d/ext_clean.log" > "$d/ext2.out" 2>&1; ext_rc=$?
  if [ "$ext_rc" = 1 ] && grep -q 'exit 3' "$d/ext2.out"; then
    echo "ok   e2e_selftest(ext_status): a non-zero external status is a failure"
  else
    echo "FAIL e2e_selftest(ext_status): rc=$ext_rc out=[$(cat "$d/ext2.out")]"; bad=1
  fi
  ext_out="$(_ext_verdict extprobe 0 "$d/ext_accusing.log" 2>&1)"; ext_rc=$?
  case "$ext_rc:$ext_out" in
    1:*'holds 1 FAIL line(s)'*)
      echo "ok   e2e_selftest(ext_disagreement): exit 0 with a FAIL line in its own output is a failure" ;;
    *) echo "FAIL e2e_selftest(ext_disagreement): rc=$ext_rc out=[$ext_out]"; bad=1 ;;
  esac
  unset -f _st
  E2E_TEST="$keep_test"
  E2E_PHASE=dispatch
  fail=0
  [ "$bad" = 0 ] && return 0
  echo "*** e2e: THE SELF-TEST FAILED — the runner no longer detects the failures it must detect."
  echo "*** e2e: the suite was NOT run: a green result from a broken detector is worse than a red one. ***"
  return 1
}

## Longest-first scheduling. Row cost varies by four orders of magnitude (a `check_accept` is ~40 ms;
## `ext_test env_size_test` is 83 s), and with 12 workers the makespan is dominated by whether the
## long rows START early. Costs come from the PREVIOUS run of this worktree (`target/e2e_cost.tsv`,
## keyed by the row's own command text, so reordering the table cannot misattribute them); an unknown
## row sorts last. This affects the ORDER ROWS START, never the order they are PRINTED, so the log is
## unaffected — deleting the cost file changes the wall time and nothing else.
COSTFILE="$ROOT/target/e2e_cost.tsv"
_e2e_schedule() {
  local i key cost
  declare -A prev=()
  if [ -f "$COSTFILE" ]; then
    while IFS="$(printf '\t')" read -r cost key; do
      [ -n "${key:-}" ] && prev["$key"]="$cost"
    done < "$COSTFILE"
  fi
  : > "$WORK/sched.in"
  for ((i = 1; i <= E2E_N; i++)); do
    key="${E2E_ROW[i]}"
    cost="${prev[$key]:-0}"
    printf '%s\t%s\n' "$cost" "$i"
  done >> "$WORK/sched.in"
  sort -k1,1nr -k2,2n "$WORK/sched.in" | cut -f2 > "$WORK/sched.txt"
}

## Run the schedule on `$JOBS` workers. With `ALATYR_JOBS=1` this is a strict serial run in table
## order (the schedule still applies, but one row at a time cannot interleave).
_e2e_dispatch() {
  local running=0 idx
  while read -r idx; do
    while [ "$running" -ge "$JOBS" ]; do wait -n 2>/dev/null; running=$((running - 1)); done
    ( _row_exec "$idx" ) &
    running=$((running + 1))
  done < "$WORK/sched.txt"
  while [ "$running" -gt 0 ]; do wait -n 2>/dev/null; running=$((running - 1)); done
}

## Print every row's output in TABLE ORDER and account for all of it.
_e2e_report() {
  local i rc ms executed=0 lost=0 failed=0
  : > "$COSTFILE.new"
  for ((i = 1; i <= E2E_N; i++)); do
    if [ ! -f "$WORK/rc/$i" ] || [ ! -f "$WORK/out/$i" ]; then
      echo "FAIL row $i (${E2E_ROW[i]}): the runner produced no result for this row"
      lost=$((lost + 1)); fail=1
      continue
    fi
    read -r rc ms < "$WORK/rc/$i"
    # Bash prints its OWN job-status line when a child dies of a signal ("… 12345 Illegal instruction
    # …"), on the shell's stderr — which, for a row, is this file. Dozens of fixtures trap on purpose,
    # so 37 such lines are normal, and each carries a PID: two runs of an unchanged tree could never
    # produce identical logs, and a diff between runs would be useless. Only the PID varies, so the PID
    # is replaced. The line is NOT dropped — a message from the shell is still a message.
    sed 's|^\(scripts/e2e\.sh: line [0-9]*: \)[0-9][0-9]*\( \)|\1<pid>\2|' "$WORK/out/$i"
    executed=$((executed + 1))
    [ "$rc" = 0 ] || { failed=$((failed + 1)); fail=1; }
    # The recorded duration is the runner's own bookkeeping, so an impossible value means a helper
    # overwrote a driver variable through bash's dynamic scope (that has happened — see `_row_exec`).
    # Say so instead of silently poisoning the schedule: whatever else that helper clobbered is next.
    case "$ms" in
      ''|*[!0-9]*) echo "FAIL row $i (${E2E_ROW[i]}): recorded duration '$ms' is not a number — a helper"
                   echo "     assigned to one of the driver's own variables (dynamic scope); see _row_exec"
                   fail=1; ms=0 ;;
      *) [ "$ms" -le 86400000 ] || { echo "FAIL row $i (${E2E_ROW[i]}): recorded duration ${ms}ms is impossible"; fail=1; ms=0; } ;;
    esac
    printf '%s\t%s\n' "$ms" "${E2E_ROW[i]}" >> "$COSTFILE.new"
  done
  mv -f "$COSTFILE.new" "$COSTFILE" 2>/dev/null || true
  E2E_EXECUTED="$executed"; E2E_LOST="$lost"; E2E_FAILED="$failed"
}

## THE COMPLETENESS DECIDER (issue #600) — the only thing that says a run which did not execute
## its own table is a FAILURE rather than a smaller run. Both halves live here, and together with
## `_e2e_report`'s lost-row branch they are the three lines that make `rows=`/`executed=` mean
## anything: measured on the parent, dropping one row from `_e2e_dispatch` and turning both of
## these into notes left the suite printing `*** e2e: all green ***` with
## `executed=0 lost=1 assertions=0`. Nothing else in this file compares what ran with what was
## recorded — there is no floor on `assertions=` — so a run that executed NOTHING was green.
##
## Factored out under its own name so `_e2e_selftest` can drive the real decision, in the shape
## #584 (`_e2e_runtime_failure`), #585 (`sweep_check_total`) and #599 (`allowed`) established.
## Returns 0 only when the run covered its table.
_e2e_completeness_check() { # executed, selected, lost, recorded, filter
  local _cc_ex="$1" _cc_n="$2" _cc_lost="$3" _cc_rec="$4" _cc_filter="$5" _cc_bad=0
  if [ "$_cc_ex" != "$_cc_n" ]; then
    echo "FAIL: executed $_cc_ex of $_cc_n rows — $_cc_lost were lost by the runner, not by a test"
    _cc_bad=1
  fi
  # Unfiltered, every row the table recorded must have been selected. `recorded` is printed either
  # way, so a filtered run cannot be mistaken for full coverage by reading the counts.
  if [ -z "$_cc_filter" ] && [ "$_cc_n" != "$_cc_rec" ]; then
    echo "FAIL: the table recorded $_cc_rec rows but only $_cc_n were selected, with no filter set"
    _cc_bad=1
  fi
  return "$_cc_bad"
}

if [ -n "$FILTER" ]; then
  echo "=== e2e: FILTERED run (ALATYR_E2E_FILTER='$FILTER') — this is NOT the gate ==="
fi
# The self-test resets the global `fail` on its way out (`:12543`, `:12641`, `:12722`, `:12734`,
# `:12772`) and it runs at top level, so every guard that fired BEFORE it was erased: the suite
# printed `*** e2e: all green ***` and exited 0 over its own `FAIL` lines (#1449). Four guards were
# toothless this way, the vacuous-needle check of #1126 S2 among them — which is how #1444 landed
# carrying a needle that cannot fail while three consecutive gates named it on the console. A self-test
# reports its own health through its exit code (`|| exit 1`); it has no business resetting the verdict
# of the run that hosts it. Same isolation the re-observation ledger right below already gets.
_suite_fail="$fail"
_e2e_selftest || exit 1
fail="$_suite_fail"
## The self-test's own probes deliberately breach the ceiling (rows 5 and 5b), so the re-observation
## ledger starts empty for the SUITE. Otherwise every run would report two breaches it manufactured.
: > "$WORK/runtime-reobserved"

# Apply the filter, if any, by dropping unselected rows from the recorded table. The gate never sets
# one; the iteration front end (scripts/e2e_fast.sh) does.
if [ -n "$FILTER" ]; then
  declare -a KEEP=()
  keptn=0
  for ((i = 1; i <= E2E_N; i++)); do
    if [ "${#FILTER_SUBS[@]}" -gt 0 ]; then
      for _fs in "${FILTER_SUBS[@]}"; do
        case "${E2E_ROW[i]}" in *"$_fs"*) keptn=$((keptn + 1)); KEEP[keptn]="${E2E_ROW[i]}"; break ;; esac
      done
      continue
    fi
    case "${E2E_ROW[i]}" in *"$FILTER"*) keptn=$((keptn + 1)); KEEP[keptn]="${E2E_ROW[i]}" ;; esac
  done
  [ "$keptn" -gt 0 ] || { echo "FAIL: no row matches the filter '$FILTER'"; exit 1; }
  unset E2E_ROW
  declare -a E2E_ROW=()
  for ((i = 1; i <= keptn; i++)); do E2E_ROW[i]="${KEEP[i]}"; done
  E2E_N="$keptn"
fi

## One shard of the table (#2073). The selection is recorded with each row's TABLE index, so the e2e
## part can prove the shards together ran every row once; a shard alone is never the gate's E2E.
if [ -n "$SHARD" ]; then
  echo "=== e2e: SHARD $SHARD_K/$SHARD_N — one of $SHARD_N; the gate's e2e part judges their union ==="
  declare -a KEEP=()
  keptn=0
  : > "$WORK/shard-rows.tsv"
  for ((i = 1; i <= E2E_N; i++)); do
    _e2e_shard_of "$i" "${E2E_ROW[i]}" "$SHARD_N"
    [ "$E2E_SHARD_OF" = "$SHARD_K" ] || continue
    keptn=$((keptn + 1)); KEEP[keptn]="${E2E_ROW[i]}"
    printf '%s\t%s\n' "$i" "${E2E_ROW[i]}" >> "$WORK/shard-rows.tsv"
  done
  [ "$keptn" -gt 0 ] || { echo "FAIL: shard $SHARD selects no row (E2E_SHARD_ALONE names no row of the table?)"; exit 1; }
  unset E2E_ROW
  declare -a E2E_ROW=()
  for ((i = 1; i <= keptn; i++)); do E2E_ROW[i]="${KEEP[i]}"; done
  E2E_N="$keptn"
fi

echo "=== e2e: $E2E_N rows, $E2E_KINDS assertion kinds, -j$JOBS (compiler: $CC) ==="
_e2e_schedule
_e2e_dispatch
_e2e_report

# The counts. `assertions` is the number of verdict lines the rows emitted — the label set a coverage
# comparison is made over; a runner that dropped rows would show it falling. `skipped` counts
# environment gates (an absent cross-toolchain is not a failure); `missing` counts absent fixtures,
# which ARE failures and are already reflected in `failed`.
E2E_ASSERTIONS=$(grep -chE '^(ok|FAIL|MISS|skip) ' "$WORK"/out/* 2>/dev/null | awk '{s += $1} END {print s + 0}')
E2E_SKIPPED=$(grep -ch '^skip ' "$WORK"/out/* 2>/dev/null | awk '{s += $1} END {print s + 0}')
E2E_MISSING=$(grep -ch '^MISS ' "$WORK"/out/* 2>/dev/null | awk '{s += $1} END {print s + 0}')
## A shard selects fewer rows than the table by design, like a filter; the e2e part judges the union.
_e2e_completeness_check "$E2E_EXECUTED" "$E2E_N" "$E2E_LOST" "$E2E_RECORDED" "$FILTER${SHARD:+shard:$SHARD}" || fail=1
# Ceiling breaches that were RE-OBSERVED instead of reported (issue #537). Zero is the normal number.
# Anything else is the only evidence a run leaves that it was contending with something for the machine,
# so it goes on the console and into the summary line rather than into a log nobody opens.
## `awk END{NR}`, not `grep -c ''`: grep returns 1 for an EMPTY file, so `|| echo 0` fired on top of
## grep's own `0` and the count became the two-line string "0\n0" — which then compared unequal to 0
## and printed the "busy machine" banner on every green run.
E2E_REOBSERVED=$(awk 'END{print NR+0}' "$WORK/runtime-reobserved" 2>/dev/null || echo 0)
if [ "${E2E_REOBSERVED:-0}" != 0 ]; then
  echo "*** e2e: $E2E_REOBSERVED runtime ceiling breach(es) were re-observed before being judged (a breach is measured twice; only a child that breaches every attempt is reported) ***"
  awk -F'\t' '{printf "     re-observed: row %s, attempt %s, ceiling %s, child %s\n", $1, $3, $2, $4}' "$WORK/runtime-reobserved"
fi
echo "*** e2e: rows=$E2E_N recorded=$E2E_RECORDED executed=$E2E_EXECUTED lost=$E2E_LOST assertions=$E2E_ASSERTIONS skipped=$E2E_SKIPPED missing=$E2E_MISSING failed=$E2E_FAILED reobserved=${E2E_REOBSERVED:-0} jobs=$JOBS filter='$FILTER'${SHARD:+ shard=$SHARD} ***"
[ "$fail" = 0 ] && echo "*** e2e: all green ***" || echo "*** e2e: FAILURES ***"
exit "$fail"

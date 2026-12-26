#!/usr/bin/env bash
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CC="${ALATYR:-$ROOT/target/debug/alatyr}"
PKG="$ROOT/test/package/profile_cli"

if [ ! -x "$CC" ]; then
  echo "FAIL package_cli: compiler not found at $CC" >&2
  echo "build it first with: seed/alatyr build package.al" >&2
  exit 1
fi

fail=0

# Tooling §2.2 — the toolchain passes the ENTRY DECLARATION's own linker symbol to `ld -e`, so the
# built ELF's `e_entry` must land on that symbol. Nothing else in this suite reads `e_entry`: an exit
# code and a present symbol are both satisfied by an executable entered somewhere else entirely, which
# is how a wrong `ld -e` stayed invisible. Print every `T`/`t` symbol defined at `e_entry`, one per
# line, so the caller asserts a whole-line match instead of a substring.
elf_entry_symbols() {
  local bin="$1" ep addr kind name
  ep=$(readelf -h "$bin" 2>/dev/null | sed -n 's/^ *Entry point address: *//p' | tr -d '[:space:]')
  [ -n "$ep" ] || return 0
  nm "$bin" 2>/dev/null | while read -r addr kind name; do
    [ -n "$name" ] || continue
    case "$kind" in T|t) ;; *) continue ;; esac
    case "$addr" in ''|*[!0-9a-fA-F]*) continue ;; esac
    [ "$((16#$addr))" = "$((ep))" ] && printf '%s\n' "$name"
  done
}

run_noarg_help() {
  out=$(mktemp)
  err=$(mktemp)
  help_out=$(mktemp)
  help_err=$(mktemp)
  (cd "$PKG" && "$CC") >"$out" 2>"$err"
  got=$?
  (cd "$PKG" && "$CC" --help) >"$help_out" 2>"$help_err"
  help_rc=$?
  if [ "$got" = "40" ] && [ ! -s "$out" ] \
    && [ "$help_rc" = "0" ] && [ ! -s "$help_err" ] \
    && cmp -s "$err" "$help_out" \
    && grep -qF 'Usage: alatyr <command> [options]' "$err" \
    && grep -qF '  plan     ' "$err"; then
    echo "ok   noarg_help: same help on stderr, rc 40; explicit help rc 0"
  else
    echo "FAIL noarg_help: rc=$got/help_rc=$help_rc or no-argument help stream/content mismatch"
    fail=1
  fi
  rm -f "$out" "$err" "$help_out" "$help_err"
}

run_help_version() {
  tmp=$(mktemp -d)
  out=$(mktemp)
  err=$(mktemp)
  want=$(mktemp)
  help_ok=1
  for arg in --help -h help; do
    (cd "$tmp" && "$CC" "$arg") >"$out" 2>"$err"
    got=$?
    if [ "$got" != "0" ] || [ ! -s "$out" ] || [ -s "$err" ] \
      || ! grep -qF 'Usage: alatyr <command> [options]' "$out" \
      || ! grep -qF '  fmt      ' "$out"; then
      help_ok=0
    fi
  done
  # TOOL-21 (issue #1000): the line carries TWO axes — the implementation's own version (`app.version`,
  # TOOL-15) and the specification revision it is answerable to (`src/spec_revision.al`). Both numbers
  # here are hardcoded on purpose, exactly as the version has always been: `scripts/spec_pin_check.sh`
  # is what keeps this line and that constant in step, so a pin move that forgets this file fails the
  # cheap pre-build stage instead of going red here with a diagnostic that never names a version.
  # The revision is a TARGET, not conformance (compiler#1000; spec 9438d00, Overview §6 and TOOL-21):
  # the line says so and names where the known deviations are published (#1126 S3).
  printf 'alatyr 0.8.29, spec 1.15.0 (a target revision, not conformance; known deviations: https://github.com/alatyr-programming-language/compiler/blob/main/scripts/known-deviations.issues.tsv)\n' >"$want"
  version_ok=1
  for arg in --version -V version; do
    (cd "$tmp" && "$CC" "$arg") >"$out" 2>"$err"
    got=$?
    if [ "$got" != "0" ] || ! cmp -s "$out" "$want" || [ -s "$err" ]; then
      version_ok=0
    fi
  done
  if [ "$help_ok" = "1" ] && [ "$version_ok" = "1" ] \
    && [ -z "$(find "$tmp" -mindepth 1 -print -quit)" ]; then
    echo "ok   help_version: aliases succeed without manifest reads or artifacts"
  else
    echo "FAIL help_version: help/version aliases, output, or side-effect contract mismatch"
    fail=1
  fi
  rm -f "$out" "$err" "$want"
  rm -rf "$tmp"
}

# TOOL-21 — top-level help names the options the dispatcher parses, and `<command> --help`/`-h` and
# `help <command>` answer that command's usage on stdout with rc 0, from an empty directory, reading
# no manifest and creating nothing (`new --help` used to scaffold a package named `--help`). Only a
# few anchors are asserted: the spec makes the wording quality-of-implementation. Measured on the
# parent (seed 0.2.16, empty directory): `build --help` rc 40 "unrecognised command or flag",
# `new --help` rc 0 with a `--help/` package created, `fmt --help` rc 1 "cannot open source file",
# `help build` rc 0 with the top-level text, which named none of the options.
run_command_help() {
  tmp=$(mktemp -d)
  out=$(mktemp)
  err=$(mktemp)
  ok=1
  why=""
  (cd "$tmp" && "$CC" --help) >"$out" 2>"$err"
  rc=$?
  for anchor in '--manifest <path>' '--target <name>' '--release' '--profile <name>' \
    '-o <exe>' '  help ' '  version ' '-V'; do
    grep -qF -- "$anchor" "$out" || { ok=0; why="$why top:$anchor"; }
  done
  [ "$rc" = "0" ] && [ ! -s "$err" ] || { ok=0; why="$why top:rc=$rc"; }
  for verb in new build run test check plan fmt; do
    for form in "$verb --help" "$verb -h" "help $verb"; do
      # shellcheck disable=SC2086 # $form is two words by construction
      (cd "$tmp" && "$CC" $form) >"$out" 2>"$err"
      rc=$?
      if [ "$rc" != "0" ] || [ -s "$err" ] || ! grep -qF "Usage: alatyr $verb" "$out"; then
        ok=0; why="$why [$form]:rc=$rc"
      fi
    done
  done
  (cd "$tmp" && "$CC" build --release -h) >"$out" 2>"$err"
  rc=$?
  { [ "$rc" = "0" ] && grep -qF 'Usage: alatyr build' "$out"; } || { ok=0; why="$why build-late-h:rc=$rc"; }
  (cd "$tmp" && "$CC" test --help) >"$out" 2>&1
  { grep -qF -- '-j <n>' "$out" && grep -qF -- '-k ' "$out"; } || { ok=0; why="$why test-flags"; }
  (cd "$tmp" && "$CC" run --help) >"$out" 2>&1
  grep -qF -- '-- <args>' "$out" || { ok=0; why="$why run-sep"; }
  [ -z "$(find "$tmp" -mindepth 1 -print -quit)" ] || { ok=0; why="$why side-effect"; }
  # An unknown help topic is a Config diagnostic, not help.
  (cd "$tmp" && "$CC" help biuld) >"$out" 2>"$err"
  rc=$?
  { [ "$rc" = "40" ] && [ ! -s "$out" ] && [ -s "$err" ]; } || { ok=0; why="$why topic:rc=$rc"; }
  # After `run`'s `--`, a `--help` belongs to the program, not to the compiler.
  (cd "$tmp" && "$CC" new demo) >/dev/null 2>&1
  (cd "$tmp" && "$CC" run demo/package.al -- --help) >"$out" 2>"$err"
  rc=$?
  { [ "$rc" = "0" ] && grep -qF 'Alatyr package ready' "$out"; } || { ok=0; why="$why run-tail:rc=$rc"; }
  if [ "$ok" = "1" ]; then
    echo "ok   command_help: help lists parsed options; per-command usage rc 0 on stdout, no side effects"
  else
    echo "FAIL command_help:$why"
    fail=1
  fi
  rm -f "$out" "$err"
  rm -rf "$tmp"
}

run_new_scaffold() {
  tmp=$(mktemp -d)
  new_out=$(mktemp)
  new_err=$(mktemp)
  run_out=$(mktemp)
  run_err=$(mktemp)
  want_out=$(mktemp)
  (cd "$tmp" && "$CC" new demo) >"$new_out" 2>"$new_err"
  new_rc=$?
  run_rc=99
  if [ "$new_rc" = "0" ] && [ -f "$tmp/demo/package.al" ] && [ -f "$tmp/demo/src/main.al" ]; then
    (cd "$tmp" && "$CC" run demo/package.al) >"$run_out" 2>"$run_err"
    run_rc=$?
  fi
  printf 'Alatyr package ready\n' >"$want_out"
  if [ "$new_rc" = "0" ] \
    && [ ! -s "$new_out" ] && [ ! -s "$new_err" ] \
    && [ -f "$tmp/demo/package.al" ] && [ -f "$tmp/demo/src/main.al" ] \
    && grep -qF 'std::io::print("Alatyr package ready\n")' "$tmp/demo/src/main.al" \
    && [ "$run_rc" = "0" ] && cmp -s "$run_out" "$want_out" && [ ! -s "$run_err" ]; then
    echo "ok   new_scaffold: generated package runs with success text"
  else
    echo "FAIL new_scaffold: rc new=$new_rc run=$run_rc or generated package/output mismatch"
    fail=1
  fi
  rm -f "$new_out" "$new_err" "$run_out" "$run_err" "$want_out"
  rm -rf "$tmp"
}

run_zero_tests() {
  tmp=$(mktemp -d)
  out=$(mktemp)
  err=$(mktemp)
  want=$(mktemp)
  (cd "$tmp" && "$CC" new zero) >/dev/null 2>&1
  setup_rc=$?
  test_rc=99
  if [ "$setup_rc" = "0" ]; then
    (cd "$tmp" && "$CC" test zero/package.al) >"$out" 2>"$err"
    test_rc=$?
  fi
  printf 'alatyr test: 0 tests\n' >"$want"
  if [ "$test_rc" = "0" ] && cmp -s "$out" "$want" && [ ! -s "$err" ]; then
    echo "ok   zero_tests: rc 0 with explicit count"
  else
    echo "FAIL zero_tests: rc $test_rc or zero-test output mismatch"
    fail=1
  fi
  rm -f "$out" "$err" "$want"
  rm -rf "$tmp"
}

# Tooling §4.1 — the REPORT (#1145). Every test runs whatever the others did; a failure's line carries its
# detail (the `Err` message, a trapping test's standard error); a summary counts both outcomes; the exit
# status is the number of failures. The whole report is compared, so a detail on the wrong line, a missing
# newline or a test that did not run cannot pass. `-k` and `-j` must not change a byte of it.
write_report_tests() { # file
  cat >"$1" <<'EOF'
@test("first passes") fn() {
  if 1 + 1 != 2 { panic("math") }
}
@test("second fails softly") fn() -> Result(usize, str) {
  Result(usize, str).Err("soft failure message")
}
@test("third traps") fn() {
  panic("hard failure message")
}
@test("fourth passes") fn() {
  if 2 + 2 != 4 { panic("math") }
}
@test("fifth has an empty message") fn() -> Result(usize, str) {
  Result(usize, str).Err("")
}
@test("sixth ends its message with a newline") fn() -> Result(usize, str) {
  Result(usize, str).Err("two\nlines\n")
}
@test("seventh passes and writes to stderr") fn() -> Result(usize, str) {
  std::io::eprint("a passing test's note\n")
  Result(usize, str).Ok(0)
}
EOF
}

run_test_report() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/p/src"
  printf 'app := Package(version = "0.1.0")\n' >"$tmp/p/package.al"
  write_report_tests "$tmp/p/src/main.al"
  cat >"$tmp/want" <<'EOF'
test first passes: ok
test second fails softly: FAIL (soft): soft failure message
test third traps: FAIL (trap): hard failure message
test fourth passes: ok
test fifth has an empty message: FAIL (soft)
test sixth ends its message with a newline: FAIL (soft): two
lines
test seventh passes and writes to stderr: ok
alatyr test: 3 passed, 4 failed
EOF
  printf "a passing test's note\n" >"$tmp/want.err"
  for opts in "" "-k" "-j4" "-j 2 -k"; do
    (cd "$tmp/p" && "$CC" test $opts) >"$tmp/out" 2>"$tmp/err"; rc=$?
    if [ "$rc" = 4 ] && cmp -s "$tmp/out" "$tmp/want" && cmp -s "$tmp/err" "$tmp/want.err"; then
      echo "ok   test_report: [test $opts] runs all seven, with each failure's detail and the summary"
    else
      echo "FAIL test_report: [test $opts] rc=$rc want 4, stderr=$(cat "$tmp/err"), report:"; diff "$tmp/want" "$tmp/out"; fail=1
    fi
  done
  # Controls: an all-passing run says so and exits 0, through an appending file too; and 256 failures —
  # a multiple of the exit status's range — still exit nonzero.
  (cd "$tmp/p" && "$CC" test passes) >>"$tmp/pass.out" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && [ "$(tail -1 "$tmp/pass.out")" = "alatyr test: 3 passed, 0 failed" ]; then
    echo "ok   test_report: a passing run ends in its summary and exits 0"
  else
    echo "FAIL test_report: passing run rc=$rc output=$(cat "$tmp/pass.out")"; fail=1
  fi
  i=0
  while [ "$i" -lt 256 ]; do
    printf '@test("t%s") fn() -> Result(usize, str) { Result(usize, str).Err("e%s") }\n' "$i" "$i"; i=$((i + 1))
  done >"$tmp/p/src/main.al"
  (cd "$tmp/p" && "$CC" test -j8) >"$tmp/out" 2>"$tmp/err"; rc=$?
  if [ "$rc" = 255 ] && [ "$(tail -1 "$tmp/out")" = "alatyr test: 0 passed, 256 failed" ] \
    && grep -qxF 'test t255: FAIL (soft): e255' "$tmp/out" && [ "$(grep -c '^test ' "$tmp/out")" = 256 ]; then
    echo "ok   test_report: 256 failures exit 255, not 0"
  else
    echo "FAIL test_report: 256 failures rc=$rc want 255: $(tail -2 "$tmp/out")"; fail=1
  fi
  rm -rf "$tmp"
}

# The same runner on the two cross targets: every test runs, the summary counts, the status counts.
# Their legacy emitters, which build every test body, lower neither a `panic` message (#2287) nor a `str`
# payload, so only what the test itself wrote is due as detail; QEMU's own line about a trapped child is not
# compared.
run_cross_test_report() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/src"
  cat >"$tmp/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  targets = [
    Target(name = "a64", arch = Arch.aarch64, os = Os.linux, env = Env.gnu, container = Container.elf),
    Target(name = "rv", arch = Arch.riscv64, os = Os.linux, env = Env.gnu, container = Container.elf),
  ]
)
EOF
  cat >"$tmp/src/main.al" <<'EOF'
@test("one passes") fn() {
  if 1 + 1 != 2 { panic("math") }
}
@test("two traps") fn() {
  panic("stop")
}
@test("three passes") fn() -> Result(usize, str) {
  return Result.Ok(0)
}
EOF
  for t in a64 rv; do
    (cd "$tmp" && "$CC" test --target "$t" package.al) >"$tmp/out" 2>"$tmp/err"; rc=$?
    if [ "$rc" = 1 ] && [ "$(sed -n 1p "$tmp/out")" = "test one passes: ok" ] \
      && grep -q '^test two traps: FAIL (trap)' "$tmp/out" && grep -qx 'test three passes: ok' "$tmp/out" \
      && [ "$(tail -1 "$tmp/out")" = "alatyr test: 2 passed, 1 failed" ]; then
      echo "ok   cross_test_report($t): a trap does not stop the later test; summary and status count it"
    else
      echo "FAIL cross_test_report($t): rc=$rc want 1, output=$(cat "$tmp/out") stderr=$(cat "$tmp/err")"; fail=1
    fi
  done
  rm -rf "$tmp"
}

# Tooling §4.1 — `alatyr test [<substring>]` (#1144): the filter is the one operand that is not a `.al`
# path. It needs no manifest path before it, and an option's value is not a filter.
run_test_operands() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/src"
  printf 'app := Package(version = "0.1.0", targets = [Target(name = "host")])\n' >"$tmp/package.al"
  write_report_tests "$tmp/src/main.al"
  printf 'test fourth passes: ok\nalatyr test: 1 passed, 0 failed\n' >"$tmp/want"
  for args in "fourth" "package.al fourth" "fourth package.al" "--target host fourth" "--release fourth" \
    "-j2 -k fourth" "--manifest package.al fourth" "our"; do
    (cd "$tmp" && "$CC" test $args) >"$tmp/out" 2>"$tmp/err"; rc=$?
    if [ "$rc" = 0 ] && cmp -s "$tmp/out" "$tmp/want" && [ ! -s "$tmp/err" ]; then
      echo "ok   test_operands: [test $args] runs the one matching test"
    else
      echo "FAIL test_operands: [test $args] rc=$rc output=$(cat "$tmp/out") stderr=$(cat "$tmp/err")"; fail=1
    fi
  done
  # An option's value that is not a `.al` path is not the filter: all seven run, four of them failing.
  (cd "$tmp" && "$CC" test --target host) >"$tmp/out" 2>"$tmp/err"; rc=$?
  if [ "$rc" = 4 ] && [ "$(tail -1 "$tmp/out")" = "alatyr test: 3 passed, 4 failed" ]; then
    echo "ok   test_operands: [test --target host] selects the target, not a filter"
  else
    echo "FAIL test_operands: [test --target host] rc=$rc output=$(cat "$tmp/out") stderr=$(cat "$tmp/err")"; fail=1
  fi
  # Nothing matches: the zero-test report. Two filters: a diagnostic naming the second.
  (cd "$tmp" && "$CC" test nomatch) >"$tmp/out" 2>"$tmp/err"; rc=$?
  if [ "$rc" = 0 ] && [ "$(cat "$tmp/out")" = "alatyr test: 0 tests" ] && [ ! -s "$tmp/err" ]; then
    echo "ok   test_operands: a filter that matches nothing reports 0 tests"
  else
    echo "FAIL test_operands: no match rc=$rc output=$(cat "$tmp/out") stderr=$(cat "$tmp/err")"; fail=1
  fi
  (cd "$tmp" && "$CC" test fourth third) >"$tmp/out" 2>"$tmp/err"; rc=$?
  if [ "$rc" = 40 ] && [ ! -s "$tmp/out" ] && grep -qF 'config: unrecognised command or flag `third`' "$tmp/err"; then
    echo "ok   test_operands: a second filter is a Config diagnostic naming it"
  else
    echo "FAIL test_operands: two filters rc=$rc output=$(cat "$tmp/out") stderr=$(cat "$tmp/err")"; fail=1
  fi
  rm -rf "$tmp"
}

# #572 — a bare file LIST collects the tests of every listed file, root and sibling. The failing test is
# the load-bearing row: a collector that finds nothing cannot report a failure.
run_bare_list_tests() {
  tmp=$(mktemp -d)
  cat >"$tmp/a.al" <<'EOF'
@test("a passes") fn() { }
main := fn() -> u64 { return 0 }
EOF
  cat >"$tmp/b.al" <<'EOF'
@test("b fails") fn() -> Result(usize, str) { Result(usize, str).Err("from b") }
@test("b passes") fn() { }
EOF
  for order in "a.al b.al" "b.al a.al"; do
    (cd "$tmp" && "$CC" test $order) >"$tmp/out" 2>"$tmp/err"; rc=$?
    if [ "$rc" = 1 ] && [ "$(tail -1 "$tmp/out")" = "alatyr test: 2 passed, 1 failed" ] \
      && grep -qx 'test a passes: ok' "$tmp/out" && grep -qx 'test b passes: ok' "$tmp/out" \
      && grep -qx 'test b fails: FAIL (soft): from b' "$tmp/out"; then
      echo "ok   bare_list_tests: [test $order] runs the three tests of both files"
    else
      echo "FAIL bare_list_tests: [test $order] rc=$rc output=$(cat "$tmp/out") stderr=$(cat "$tmp/err")"; fail=1
    fi
  done
  (cd "$tmp" && "$CC" test a.al) >"$tmp/out" 2>"$tmp/err"; rc=$?
  if [ "$rc" = 0 ] && [ "$(tail -1 "$tmp/out")" = "alatyr test: 1 passed, 0 failed" ]; then
    echo "ok   bare_list_tests: one file runs its one test"
  else
    echo "FAIL bare_list_tests: one file rc=$rc output=$(cat "$tmp/out") stderr=$(cat "$tmp/err")"; fail=1
  fi
  rm -rf "$tmp"
}

# Tooling §4 / TOOL-3 — a bare file list has one target, unnamed, for the host (#571). A named `--target`
# selects nothing there and is refused before anything is written; it was dropped, and the x86_64 artifact
# reported as success. The controls read the artifact's own machine field (ELF `e_machine`, 62 = x86-64).
elf_machine() { od -An -tu2 -j18 -N2 "$1" 2>/dev/null | tr -d ' '; }
run_bare_list_target() {
  tmp=$(mktemp -d)
  printf 'main := fn() -> u64 { return b::answer() }\n' >"$tmp/a.al"
  printf 'pub answer := fn() -> u64 { return 42 }\n' >"$tmp/b.al"
  printf 'main := fn() -> u64 { return 42 }\n' >"$tmp/one.al"
  tried=0; refused=0
  for files in "a.al b.al" "one.al"; do
    for name in aarch64 riscv64 wasm x86_64 nonesuch; do
      for form in "build --target $name $files" "build $files --target $name" "run --target $name $files" \
        "check --target $name $files" "test --target $name $files" "plan --target $name $files" \
        "-o out.bin --target $name $files"; do
        (cd "$tmp" && "$CC" $form) >"$tmp/out" 2>"$tmp/err"; rc=$?
        tried=$((tried + 1))
        if [ "$rc" = 40 ] && [ ! -s "$tmp/out" ] && [ ! -e "$tmp/target" ] && [ ! -e "$tmp/out.bin" ] \
          && grep -qF "alatyr: config: --target \`$name\` names no target" "$tmp/err"; then
          refused=$((refused + 1))
        else
          echo "FAIL bare_list_target: [$form] rc=$rc want 40, output=$(cat "$tmp/out") stderr=$(cat "$tmp/err")"; fail=1
          rm -rf "$tmp/target" "$tmp/out.bin"
        fi
      done
    done
  done
  [ "$tried" = 70 ] && [ "$refused" = 70 ] && echo "ok   bare_list_target: a named --target is refused in all 70 invocations, nothing written"
  for opts in "" "--target all"; do
    rm -rf "$tmp/target"
    (cd "$tmp" && "$CC" build $opts a.al b.al) >"$tmp/out" 2>"$tmp/err"; rc=$?
    "$tmp/target/debug/a" >/dev/null 2>&1; got=$?
    if [ "$rc" = 0 ] && [ "$got" = 42 ] && [ "$(elf_machine "$tmp/target/debug/a")" = 62 ]; then
      echo "ok   bare_list_target: [build $opts a.al b.al] is the one host target"
    else
      echo "FAIL bare_list_target: [build $opts a.al b.al] rc=$rc exit=$got machine=$(elf_machine "$tmp/target/debug/a") stderr=$(cat "$tmp/err")"; fail=1
    fi
  done
  # The single-file verbs read one file; a second argument was ignored just as silently.
  for verb in wat aarch64 riscv64 fmt; do
    (cd "$tmp" && "$CC" "$verb" one.al a.al) >"$tmp/out" 2>"$tmp/err"; rc=$?
    (cd "$tmp" && "$CC" "$verb" one.al) >"$tmp/out1" 2>/dev/null; rc1=$?
    if [ "$rc" = 40 ] && [ ! -s "$tmp/out" ] && [ "$rc1" = 0 ] && [ -s "$tmp/out1" ] \
      && grep -qF "config: \`$verb\` takes one source file, not also \`a.al\`" "$tmp/err"; then
      echo "ok   bare_list_target: [$verb one.al a.al] names the argument it would have ignored"
    else
      echo "FAIL bare_list_target: [$verb one.al a.al] rc=$rc, one file rc=$rc1, stderr=$(cat "$tmp/err")"; fail=1
    fi
  done
  rm -rf "$tmp"
}

run_cross_target_test() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/src"
  cat >"$tmp/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(name = "cross", arch = Arch.aarch64, os = Os.linux, env = Env.gnu, container = Container.elf,
           entry = "_start", output = "cross-target"),
    Target(name = "rv", arch = Arch.riscv64, os = Os.linux, env = Env.gnu, container = Container.elf,
           entry = "_start", output = "cross-target"),
  ]
)
EOF
  cat >"$tmp/src/main.al" <<'EOF'
main := fn() -> u64 { return 42 }

_start := fn() -> u64 { return 7 }

@test("cross target test")
fn() -> Result(usize, str) {
  return Result.Ok(0)
}
EOF
  (cd "$tmp" && "$CC" test --target cross package.al) >"$tmp/a64.out" 2>"$tmp/a64.err"
  a64_rc=$?
  a64_artifact="$tmp/target/cross/debug/cross-target.test"
  if [ "$a64_rc" = 0 ] && grep -qF 'test cross target test: ok' "$tmp/a64.out" \
    && [ ! -s "$tmp/a64.err" ] && [ -x "$a64_artifact" ]; then
    echo "ok   cross_target_test: AArch64 target assembles, runs under QEMU, and reports the test"
  else
    echo "FAIL cross_target_test: AArch64 rc=$a64_rc output=$(cat "$tmp/a64.out" 2>/dev/null) stderr=$(cat "$tmp/a64.err" 2>/dev/null)"
    fail=1
  fi
  (cd "$tmp" && "$CC" test --target rv package.al cross) >"$tmp/rv.out" 2>"$tmp/rv.err"
  rv_rc=$?
  rv_artifact="$tmp/target/rv/debug/cross-target.test"
  if [ "$rv_rc" = 0 ] && grep -qF 'test cross target test: ok' "$tmp/rv.out" \
    && [ ! -s "$tmp/rv.err" ] && [ -x "$rv_artifact" ]; then
    echo "ok   cross_target_test: RISC-V target and description filter work under QEMU"
  else
    echo "FAIL cross_target_test: RISC-V rc=$rv_rc output=$(cat "$tmp/rv.out" 2>/dev/null) stderr=$(cat "$tmp/rv.err" 2>/dev/null)"
    fail=1
  fi
  rm -rf "$tmp/target"
  (cd "$tmp" && "$CC" build --target cross package.al) >"$tmp/build.out" 2>"$tmp/build.err"
  build_rc=$?
  if [ "$build_rc" = 1 ] && grep -qF 'config: non-x86 targets are supported only by `test`' "$tmp/build.err" \
    && [ ! -e "$tmp/target" ]; then
    echo "ok   cross_target_test: non-test non-x86 command fails closed without an x86 impostor"
  else
    echo "FAIL cross_target_test: non-x86 build rc=$build_rc output=$(cat "$tmp/build.out" 2>/dev/null) stderr=$(cat "$tmp/build.err" 2>/dev/null)"
    fail=1
  fi
  rm -rf "$tmp"
}

run_machine_schema() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/src"
  cat >"$tmp/src/main.al" <<'EOF'
main := fn() -> u64 {
  mut x : u64 = 0
  comptime if target.os == Os.linux { x = x + 1 }
  comptime if target.env == Env.gnu { x = x + 2 }
  comptime if target.container == Container.elf { x = x + 4 }
  comptime if target.os == Os.android { x = x + android_only() }
  if x == 7 { return 42 }
  if x == 5 { return pick() }
  return 7
}

android_only := fn() -> u64 when target.os == Os.android { return 14 }
pick := fn() -> u64 when target.env == Env.gnu { return 42 }
pick := fn() -> u64 when target.env == Env.musl { return 17 }
pick := fn() -> u64 when target.env == Env.bionic { return 23 }
pick := fn() -> u64 when target.env == Env.none { return 19 }
EOF

  cat >"$tmp/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(
      name = "linux",
      machine = Machine.Linux(Arch.x86_64, Env.gnu, Startup.raw),
      output = "machine-schema"
    ),
  ]
)
EOF
  (cd "$tmp" && "$CC" plan --target linux package.al) >"$tmp/plan.out" 2>"$tmp/plan.err"
  plan_rc=$?
  if [ "$plan_rc" = 0 ] && [ ! -s "$tmp/plan.out" ] && [ ! -s "$tmp/plan.err" ] \
    && grep -q meta[[:space:]]arch[[:space:]]x86_64 "$tmp/target/debug/plan.tsv" \
    && grep -q meta[[:space:]]os[[:space:]]linux "$tmp/target/debug/plan.tsv" \
    && grep -q meta[[:space:]]env[[:space:]]gnu "$tmp/target/debug/plan.tsv" \
    && grep -q meta[[:space:]]container[[:space:]]elf "$tmp/target/debug/plan.tsv"; then
    echo "ok   machine_schema: published Linux projections are deterministic"
  else
    echo "FAIL machine_schema: plan rc=$plan_rc stdout=$(cat "$tmp/plan.out" 2>/dev/null) stderr=$(cat "$tmp/plan.err" 2>/dev/null)"
    fail=1
  fi
  rm -rf "$tmp/target"
  (cd "$tmp" && "$CC" run --target linux package.al) >"$tmp/linux.out" 2>"$tmp/linux.err"
  linux_rc=$?
  if [ "$linux_rc" = 42 ] && [ ! -s "$tmp/linux.out" ] && [ ! -s "$tmp/linux.err" ]; then
    echo "ok   machine_schema: Linux Machine projections select the declared target"
  else
    echo "FAIL machine_schema: Linux Machine run rc=$linux_rc stdout=$(cat "$tmp/linux.out" 2>/dev/null) stderr=$(cat "$tmp/linux.err" 2>/dev/null)"
    fail=1
  fi

  cat >"$tmp/package.al" <<EOF
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(
      name = "musl",
      machine = Machine.Linux(Arch.x86_64, Env.musl, Startup.raw),
      output = "machine-schema-musl"
    ),
  ]
)
EOF
  rm -rf "$tmp/target"
  (cd "$tmp" && "$CC" run --target musl package.al) >"$tmp/musl.out" 2>"$tmp/musl.err"
  musl_rc=$?
  if [ "$musl_rc" = 17 ] && [ ! -s "$tmp/musl.out" ] && [ ! -s "$tmp/musl.err" ]; then
    echo "ok   machine_schema: Linux environment projection selects the musl declaration"
  else
    echo "FAIL machine_schema: Linux musl run rc=$musl_rc stdout=$(cat "$tmp/musl.out" 2>/dev/null) stderr=$(cat "$tmp/musl.err" 2>/dev/null)"
    fail=1
  fi

  cat >"$tmp/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(
      name = "android",
      machine = Machine.Android(Arch.aarch64, 21, Startup.raw),
      kind = Kind.source
    ),
  ]
)
EOF
  rm -rf "$tmp/target"
  (cd "$tmp" && "$CC" check --target android package.al) >"$tmp/android.out" 2>"$tmp/android.err"
  android_rc=$?
  if [ "$android_rc" = 0 ] && [ ! -s "$tmp/android.out" ] && [ ! -s "$tmp/android.err" ] && [ ! -e "$tmp/target" ]; then
    echo "ok   machine_schema: Android API 21 validates without artifact/tool invocation"
  else
    echo "FAIL machine_schema: Android API 21 check rc=$android_rc stdout=$(cat "$tmp/android.out" 2>/dev/null) stderr=$(cat "$tmp/android.err" 2>/dev/null)"
    fail=1
  fi

  cat >"$tmp/package.al" <<EOF
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(name = "linux-aarch64", machine = Machine.Linux(Arch.aarch64, Env.gnu, Startup.raw), kind = Kind.source),
    Target(name = "linux-riscv64", machine = Machine.Linux(Arch.riscv64, Env.gnu, Startup.raw), kind = Kind.source),
    Target(name = "freebsd", machine = Machine.Freebsd(Arch.x86_64, Startup.raw), kind = Kind.source),
    Target(name = "windows", machine = Machine.Windows(Arch.x86_64, Subsystem.console, Startup.raw), kind = Kind.source),
    Target(name = "macos", machine = Machine.Macos(Arch.aarch64, Startup.raw), kind = Kind.source),
    Target(name = "android-aarch64", machine = Machine.Android(Arch.aarch64, 21, Startup.raw), kind = Kind.source),
    Target(name = "bare", machine = Machine.Bare(Arch.riscv64, Env.none), kind = Kind.source)
  ]
)
EOF
  variant_checks=0
  variant_checks_ok=0
  for variant in linux-aarch64 linux-riscv64 freebsd windows macos android-aarch64 bare; do
    variant_checks=$((variant_checks + 1))
    rm -rf "$tmp/target"
    (cd "$tmp" && "$CC" check --target "$variant" package.al) >"$tmp/variant.out" 2>"$tmp/variant.err"
    variant_rc=$?
    if [ "$variant_rc" = 0 ] && [ ! -s "$tmp/variant.out" ] && [ ! -s "$tmp/variant.err" ] && [ ! -e "$tmp/target" ]; then
      variant_checks_ok=$((variant_checks_ok + 1))
    else
      echo "FAIL machine_schema: $variant validation rc=$variant_rc stdout=$(cat "$tmp/variant.out" 2>/dev/null) stderr=$(cat "$tmp/variant.err" 2>/dev/null)"
      fail=1
    fi
  done
  if [ "$variant_checks_ok" = "$variant_checks" ]; then
    echo "ok   machine_schema: supported 64-bit Machine variants validate through check"
  fi

  cat >"$tmp/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(
      name = "api",
      machine = Machine.Android(Arch.x86_64, 20, Startup.raw)
    ),
  ]
)
EOF
  rm -rf "$tmp/target"
  (cd "$tmp" && "$CC" build --target api package.al) >"$tmp/api.out" 2>"$tmp/api.err"
  api_rc=$?
  if [ "$api_rc" != 0 ] && grep -qF "config: Android API must be at least 21" "$tmp/api.err" \
    && grep -qF "at line" "$tmp/api.err" && [ ! -e "$tmp/target" ]; then
    echo "ok   machine_schema: Android API below 21 is a located pre-tool rejection"
  else
    echo "FAIL machine_schema: Android API 20 rc=$api_rc stdout=$(cat "$tmp/api.out" 2>/dev/null) stderr=$(cat "$tmp/api.err" 2>/dev/null)"
    fail=1
  fi

  cat >"$tmp/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(
      name = "pair",
      machine = Machine.Windows(Arch.aarch64, Subsystem.console, Startup.raw)
    ),
  ]
)
EOF
  rm -rf "$tmp/target"
  (cd "$tmp" && "$CC" build --target pair package.al) >"$tmp/pair.out" 2>"$tmp/pair.err"
  pair_rc=$?
  if [ "$pair_rc" != 0 ] && grep -qF "config: Machine variant/architecture combination is unsupported" "$tmp/pair.err" \
    && grep -qF "at line" "$tmp/pair.err" && [ ! -e "$tmp/target" ]; then
    echo "ok   machine_schema: invalid Machine pair is a located pre-tool rejection"
  else
    echo "FAIL machine_schema: Windows/AArch64 rc=$pair_rc stdout=$(cat "$tmp/pair.out" 2>/dev/null) stderr=$(cat "$tmp/pair.err" 2>/dev/null)"
    fail=1
  fi

  cat >"$tmp/package.al" <<EOF
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(
      name = "mixed",
      machine = Machine.Linux(Arch.x86_64, Env.gnu, Startup.raw),
      os = Os.linux
    ),
  ]
)
EOF
  rm -rf "$tmp/target"
  (cd "$tmp" && "$CC" build --target mixed package.al) >"$tmp/mixed.out" 2>"$tmp/mixed.err"
  mixed_rc=$?
  if [ "$mixed_rc" != 0 ] && grep -qF "config: Target.machine owns arch/os/env/container projections" "$tmp/mixed.err" \
    && grep -qF "at line" "$tmp/mixed.err" && [ ! -e "$tmp/target" ]; then
    echo "ok   machine_schema: Machine rejects mixed legacy projections"
  else
    echo "FAIL machine_schema: mixed target rc=$mixed_rc stdout=$(cat "$tmp/mixed.out" 2>/dev/null) stderr=$(cat "$tmp/mixed.err" 2>/dev/null)"
    fail=1
  fi

  rm -rf "$tmp"
}

# Tooling §2.2/§2.6 / issue #262 — a successful manifest-driven build reports only its selected profile,
# resolved target and produced artifact on stderr. Keep stdout empty for future machine-readable
# surfaces, reject the summary on a failed build, and rebuild the same package to pin that this
# observability line does not alter the artifact bytes.
run_build_summary() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/src" "$tmp/fail/src"
  cat >"$tmp/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [Target(
    arch = Arch.x86_64,
    os = Os.linux,
    env = Env.gnu,
    container = Container.elf,
    entry = "_start",
    output = "summary-app",
  )],
)
EOF
  printf 'main := fn() -> u64 { return 42 }\n' >"$tmp/src/main.al"
  cat >"$tmp/fail/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [Target(
    arch = Arch.x86_64,
    os = Os.linux,
    env = Env.gnu,
    container = Container.elf,
    entry = "_start",
    output = "failed-summary",
  )],
)
EOF
  printf 'main := fn() -> u64 { return\n' >"$tmp/fail/src/main.al"

  (cd "$tmp" && "$CC" build --profile release package.al) >"$tmp/first.out" 2>"$tmp/first.err"
  first_rc=$?
  artifact="$tmp/target/release/summary-app"
  first_summary=$(cat "$tmp/first.err")
  first_hash=""
  if [ -f "$artifact" ]; then first_hash=$(sha256sum "$artifact"); fi
  if [ "$first_rc" = 0 ] \
    && [ ! -s "$tmp/first.out" ] \
    && [ "$first_summary" = "built: profile=release target=x86_64-linux-gnu-elf artifact=target/release/summary-app" ] \
    && [ "$(wc -l <"$tmp/first.err")" = 1 ] \
    && [ -x "$artifact" ] \
    && [ -n "$first_hash" ]; then
    echo "ok   build_summary: exact profile/target/artifact summary on stderr, stdout stays empty"
  else
    echo "FAIL build_summary: rc=$first_rc stdout=$(cat "$tmp/first.out") stderr=$(cat "$tmp/first.err") artifact=$artifact"
    fail=1
  fi

  (cd "$tmp" && "$CC" build --profile release package.al) >"$tmp/second.out" 2>"$tmp/second.err"
  second_rc=$?
  second_hash=""
  if [ -f "$artifact" ]; then second_hash=$(sha256sum "$artifact"); fi
  if [ "$second_rc" = 0 ] && [ ! -s "$tmp/second.out" ] \
    && [ "$(cat "$tmp/second.err")" = "$first_summary" ] \
    && [ "$first_hash" = "$second_hash" ]; then
    echo "ok   build_summary: repeated successful build keeps summary and artifact bytes unchanged"
  else
    echo "FAIL build_summary: repeated build rc=$second_rc or summary/artifact changed"
    fail=1
  fi

  (cd "$tmp/fail" && "$CC" build package.al) >"$tmp/fail.out" 2>"$tmp/fail.err"
  fail_rc=$?
  if [ "$fail_rc" != 0 ] && ! grep -q '^built:' "$tmp/fail.err"; then
    echo "ok   build_summary: failed package build has no success summary"
  else
    echo "FAIL build_summary: failed build rc=$fail_rc emitted success summary or unexpectedly succeeded"
    fail=1
  fi
  rm -rf "$tmp"
}

# Tooling §2.2/§2.6 / issue #262 — `--quiet` and `-q` suppress only the successful build summary;
# the selected artifact, exit status, and stdout remain unchanged.
run_quiet_build() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/src"
  cat >"$tmp/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [Target(
    arch = Arch.x86_64,
    os = Os.linux,
    env = Env.gnu,
    container = Container.elf,
    entry = "_start",
    output = "quiet-app",
  )],
)
EOF
  printf 'main := fn() -> u64 { return 42 }\n' >"$tmp/src/main.al"
  (cd "$tmp" && "$CC" build package.al) >"$tmp/base.out" 2>"$tmp/base.err"
  base_rc=$?
  artifact="$tmp/target/debug/quiet-app"
  base_hash=""
  if [ -f "$artifact" ]; then base_hash=$(sha256sum "$artifact"); fi
  quiet_ok=1
  for arg in --quiet -q; do
    rm -rf "$tmp/target"
    (cd "$tmp" && "$CC" build "$arg" package.al) >"$tmp/quiet.out" 2>"$tmp/quiet.err"
    quiet_rc=$?
    quiet_hash=""
    if [ -f "$artifact" ]; then quiet_hash=$(sha256sum "$artifact"); fi
    if [ "$quiet_rc" != "0" ] || [ -s "$tmp/quiet.out" ] || [ -s "$tmp/quiet.err" ] \
      || [ "$quiet_hash" != "$base_hash" ] || [ ! -x "$artifact" ]; then
      quiet_ok=0
    fi
  done
  if [ "$base_rc" = "0" ] && [ -n "$base_hash" ] && [ "$quiet_ok" = "1" ]; then
    echo "ok   quiet_build: --quiet/-q suppress summary without changing artifact or stdout"
  else
    echo "FAIL quiet_build: rc=$base_rc or quiet output/artifact contract mismatch"
    fail=1
  fi
  rm -rf "$tmp"
}

# Tooling §2.2 / issue #262 — `--verbose` and `-v` are build-only observation flags. They report the
# manifest, selected profile/target, every resolved module, and the assemble/link outputs on stderr;
# stdout, exit status and the artifact bytes must remain identical to an ordinary build.
run_verbose_build() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/src"
  cat >"$tmp/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [Target(
    arch = Arch.x86_64,
    os = Os.linux,
    env = Env.gnu,
    container = Container.elf,
    entry = "_start",
    output = "verbose-app",
  )],
)
EOF
  printf 'pub answer := fn() -> u64 { return 35 }\n' >"$tmp/src/helper.al"
  printf 'main := fn() -> u64 { return helper::answer() + 7 }\n' >"$tmp/src/main.al"
  (cd "$tmp" && "$CC" build package.al) >"$tmp/base.out" 2>"$tmp/base.err"
  base_rc=$?
  artifact="$tmp/target/debug/verbose-app"
  base_hash=""
  if [ -f "$artifact" ]; then base_hash=$(sha256sum "$artifact"); fi
  verbose_ok=1
  first_verbose_err=""
  for arg in --verbose -v; do
    rm -rf "$tmp/target"
    (cd "$tmp" && "$CC" build "$arg" package.al) >"$tmp/verbose.out" 2>"$tmp/verbose.err"
    verbose_rc=$?
    verbose_hash=""
    if [ -f "$artifact" ]; then verbose_hash=$(sha256sum "$artifact"); fi
    "$artifact" >/dev/null 2>&1
    verbose_run_rc=$?
    if [ "$verbose_rc" != "0" ] || [ "$verbose_run_rc" != "42" ] \
      || [ -s "$tmp/verbose.out" ] || [ "$verbose_hash" != "$base_hash" ] \
      || ! grep -qF 'verbose: manifest=package.al' "$tmp/verbose.err" \
      || ! grep -qF 'verbose: profile=debug' "$tmp/verbose.err" \
      || ! grep -qF 'verbose: target=x86_64-linux-gnu-elf' "$tmp/verbose.err" \
      || ! grep -qF 'verbose: modules' "$tmp/verbose.err" \
      || ! grep -qF 'verbose: module=src/helper.al' "$tmp/verbose.err" \
      || ! grep -qF 'verbose: module=src/main.al' "$tmp/verbose.err" \
      || ! grep -qF 'verbose: assemble=target/debug/verbose-app.s' "$tmp/verbose.err" \
      || ! grep -qF 'verbose: link=target/debug/verbose-app' "$tmp/verbose.err"; then
      verbose_ok=0
    fi
    if [ -z "$first_verbose_err" ]; then
      first_verbose_err="$tmp/verbose-first.err"
      cp "$tmp/verbose.err" "$first_verbose_err"
    elif ! cmp -s "$first_verbose_err" "$tmp/verbose.err"; then
      verbose_ok=0
    fi
  done
  if [ "$base_rc" = "0" ] && [ -n "$base_hash" ] && [ "$verbose_ok" = "1" ]; then
    echo "ok   verbose_build: --verbose/-v report deterministic build facts without changing output"
  else
    echo "FAIL verbose_build: rc=$base_rc or verbose output/artifact contract mismatch"
    fail=1
  fi
  rm -rf "$tmp"
}

run_expect() {
  name="$1"
  want="$2"
  shift 2
  (cd "$PKG" && "$CC" "$@") >/dev/null 2>&1
  got=$?
  if [ "$got" = "$want" ]; then
    echo "ok   $name: rc $got"
  else
    echo "FAIL $name: rc $got want $want"
    fail=1
  fi
}

# Tooling §4 / Stdlib §7 — compiler profile selectors stop at the `run` program-argument separator.
# The temporary package returns a distinct value for each exact argv shape and selected profile, so a
# profile-looking token cannot pass by merely preserving argv length or by selecting the wrong profile.
run_profile_program_args() {
  local tmp="$ROOT/target/profile-program-args"
  rm -rf "$tmp"
  mkdir -p "$tmp/src"
  cat >"$tmp/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  profile_flags = [
    FlagDecl(name = "release_path", type = bool, default = false),
  ],
  profiles = [
    Profile(
      name = "release",
      flags = [FlagSet(name = "release_path", value = true)],
    ),
  ],
  targets = [
    Target(
      arch = Arch.x86_64,
      os = Os.linux,
      env = Env.gnu,
      container = Container.elf,
      entry = "_start",
      output = "profile-program-args",
    ),
  ],
)
EOF
  cat >"$tmp/src/main.al" <<'EOF'
main := fn() -> u64 {
  arena_result := std::os::arena(131072)
  mut ok : u64 = 0
  match arena_result {
    Result::Ok(own) => {
      mut ar := std::os::region(ptr(own))
      av := std::os::args(ptr(mut ar))
      if av.len == 2 {
        arg := av[1]
        if arg == "--release" {
          comptime if build.release_path { ok = 42 } else { ok = 7 }
        } else if arg == "neutral-arg" {
          comptime if build.release_path { ok = 43 } else { ok = 41 }
        }
      } else if av.len == 3 {
        if av[1] == "--profile" and av[2] == "release" {
          comptime if build.release_path { ok = 42 } else { ok = 7 }
        }
      }
      std::os::free(own)
    }
    Result::Err(e) => { panic("package_cli_test: OS arena allocation failed") }
  }
  return ok
}
EOF

  profile_case() {
    local name="$1" want="$2"
    shift 2
    (cd "$tmp" && "$CC" "$@") >/dev/null 2>&1
    local got=$?
    if [ "$got" = "$want" ]; then
      echo "ok   $name: rc $got"
    else
      echo "FAIL $name: rc $got want $want"
      fail=1
    fi
  }

  profile_case profile_arg_default_release 7 run package.al -- --release
  profile_case profile_arg_default_named 7 run package.al -- --profile release
  profile_case profile_arg_default_neutral 41 run package.al -- neutral-arg
  profile_case profile_arg_explicit_release 42 run --release package.al -- --release
  profile_case profile_arg_explicit_named 42 run --profile release package.al -- --profile release
  profile_case profile_arg_explicit_neutral 43 run --release package.al -- neutral-arg
  rm -rf "$tmp"
}

# Modules §8 / Tooling §2.4 — PATH DEPENDENCIES.
#
# (1) DECLARING a dependency must not move the root package's own emission. Adding a `dependencies`
#     field alone used to make discovery return an EMPTY module list, fall back to compiling
#     `package.al` (the manifest) as a single-file program, and fail at link on an undefined `main`.
# (2) USING one through its ALIAS namespace (`d::math::answer()`) must resolve: a dependency's items
#     live under `<alias>::<module>::…`, so the dependency's module is named `d__math` and the call
#     mangles onto `d__math__answer` — not onto a flat `math__answer`.
# Both are driven through `check`, `run` and the built artifact, which must agree on 42.
run_path_dep() {
  d="$1"; want_sym="$2"
  p="$ROOT/test/package/$d"
  [ -f "$p/package.al" ] || { echo "FAIL path_dep($d): no $p/package.al"; fail=1; return; }
  rm -rf "$p/target"
  (cd "$p" && "$CC" check package.al) >/dev/null 2>&1; got=$?
  if [ "$got" = 0 ]; then echo "ok   path_dep($d): check 0"; else echo "FAIL path_dep($d): check rc $got want 0"; fail=1; fi
  (cd "$p" && "$CC" run package.al) >/dev/null 2>&1; got=$?
  if [ "$got" = 42 ]; then echo "ok   path_dep($d): run 42"; else echo "FAIL path_dep($d): run rc $got want 42"; fail=1; fi
  (cd "$p" && "$CC" build package.al) >/dev/null 2>&1
  exe=$(find "$p/target/debug" -maxdepth 1 -type f ! -name '*.s' ! -name '*.o' 2>/dev/null | head -1)
  if [ -x "${exe:-/nonexistent}" ]; then
    "$exe" >/dev/null 2>&1; got=$?
    if [ "$got" = 42 ]; then echo "ok   path_dep($d): artifact 42"; else echo "FAIL path_dep($d): artifact rc $got want 42"; fail=1; fi
    if nm "$exe" | grep -qE " T $want_sym\$"; then
      echo "ok   path_dep($d): symbol $want_sym"
    else
      echo "FAIL path_dep($d): symbol $want_sym missing"; fail=1
    fi
  else
    echo "FAIL path_dep($d): build produced no artifact"; fail=1
  fi
  rm -rf "$p/target"
}

# Modules §8 / Tooling §2.4 — an unsupported or unresolvable dependency DECLARATION is a LOCATED
# Config diagnostic for every package command, never a silently different artifact: a `DepSource.Git`
# source is not resolved in this slice, and a path dependency with no `package.al` cannot be honoured.
run_dep_config_diag() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/git/src" "$tmp/miss/src"
  printf 'main := fn() -> u64 { return 1 }\n' > "$tmp/git/src/main.al"
  cp "$tmp/git/src/main.al" "$tmp/miss/src/main.al"
  cat > "$tmp/git/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
  dependencies = [
    Dependency(name = "g", source = DepSource.Git("https://example.invalid/g.git", GitRef.Branch("main"))),
  ],
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "g")])
EOF
  cat > "$tmp/miss/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
  dependencies = [
    Dependency(name = "absent", alias = "a", source = DepSource.Path("../absent")),
  ],
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "m")])
EOF
  for case in git miss; do
    case "$case" in
      git)  want="config: a git dependency source is not supported yet" ;;
      miss) want="config: a path dependency has no package manifest" ;;
    esac
    for cmd in check build run; do
      out=$( cd "$tmp/$case" && "$CC" "$cmd" package.al 2>&1 >/dev/null ); got=$?
      if [ "$got" = 1 ] && printf '%s' "$out" | grep -qF "$want" && printf '%s' "$out" | grep -qE 'at line [0-9]+ in '; then
        echo "ok   dep_config_diag($case/$cmd): rc 1 + located diagnostic"
      else
        echo "FAIL dep_config_diag($case/$cmd): rc=$got out=$out"; fail=1
      fi
    done
    [ -e "$tmp/$case/target" ] && { echo "FAIL dep_config_diag($case): a rejected configuration still produced target/"; fail=1; }
  done
  rm -rf "$tmp"
}

# Tooling §2.4 / Manifest appendix §3 — the manifest scanner must follow the STRUCTURE of the
# Package/Dependency values, not spellings in a raw byte search. A qualified DepSource variant may
# contain trivia before its call, a misspelled variant is an explicit configuration error, and an
# unknown field must not disappear merely because the manifest checker has not evaluated that value.
run_manifest_structural_config() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp"/{lower,spaced_git,spaced_path,unknown_package,unknown_dependency,comments_strings,spaced_alias}/src
  for case in lower spaced_git spaced_path unknown_package unknown_dependency comments_strings; do
    printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/$case/src/main.al"
  done
  cat > "$tmp/lower/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
  dependencies = [Dependency(name = "g", source = DepSource.git("https://example.invalid/g.git", GitRef.Branch("main")))],
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "lower")])
EOF
  cat > "$tmp/spaced_git/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
  dependencies = [Dependency(name = "g", source = DepSource.Git ("https://example.invalid/g.git", GitRef.Branch("main")))],
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "spaced-git")])
EOF
  cat > "$tmp/spaced_path/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
  dependencies = [Dependency(name = "absent", source = DepSource.Path ("../absent"))],
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "spaced-path")])
EOF
  cat > "$tmp/unknown_package/package.al" <<'EOF'
app := Package(version = "0.1.0", mystery = "ignored", source_dir = "src", target_dir = "target",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "unknown-package")])
EOF
  cat > "$tmp/unknown_dependency/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
  dependencies = [Dependency(name = "absent", mystery = "ignored", source = DepSource.Path ("../absent"))],
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "unknown-dependency")])
EOF
  cat > "$tmp/comments_strings/package.al" <<'EOF'
# DepSource.Path ("../missing") and Dependency (mystery = "ignored") are comments, not declarations.
app := Package(version = "0.1.0", description = "DepSource.Git (https://example.invalid/ghost.git) # literal",
  source_dir = "src", target_dir = "target",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "comments-strings")])
EOF
  for case in lower spaced_git spaced_path unknown_package unknown_dependency; do
    out=$(cd "$tmp/$case" && "$CC" check package.al 2>&1); got=$?
    case "$case" in
      lower)           want='unknown DepSource variant git' ;;
      spaced_git)     want='a git dependency source is not supported yet' ;;
      spaced_path)    want='a path dependency has no package manifest' ;;
      unknown_package) want='Package field mystery' ;;
      unknown_dependency) want='Dependency field mystery' ;;
    esac
    if [ "$got" = 1 ] && printf '%s' "$out" | grep -qF "$want" && printf '%s' "$out" | grep -qE 'at line [0-9]+ in '; then
      echo "ok   manifest_structural_config($case): rc 1 + located diagnostic"
    else
      echo "FAIL manifest_structural_config($case): rc=$got out=$out (want $want)"; fail=1
    fi
  done
  out=$(cd "$tmp/comments_strings" && "$CC" check package.al 2>&1); got=$?
  if [ "$got" = 0 ] && [ -z "$out" ]; then
    echo "ok   manifest_structural_config(comments_strings): comments and string contents ignored"
  else
    echo "FAIL manifest_structural_config(comments_strings): rc=$got out=$out"; fail=1
  fi

  # `Dependency (` plus a source field before a later alias exercises the association boundary: the
  # alias must come from the same complete record, not from bytes before the source expression.
  mkdir -p "$tmp/spaced_alias/dep/src"
  printf 'main := fn() -> u64 { return d::math::answer() }\n' > "$tmp/spaced_alias/src/main.al"
  printf 'pub answer := fn() -> u64 { return 42 }\n' > "$tmp/spaced_alias/dep/src/math.al"
  cat > "$tmp/spaced_alias/dep/package.al" <<'EOF'
depapp := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "dep")])
EOF
  cat > "$tmp/spaced_alias/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
  dependencies = [Dependency (
    source = DepSource.Path ("dep"), alias = "d", name = "dep"
  )],
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "spaced-alias")])
EOF
  out=$(cd "$tmp/spaced_alias" && "$CC" check package.al 2>&1); got=$?
  if [ "$got" = 0 ] && [ -z "$out" ]; then
    echo "ok   manifest_structural_config(spaced_alias): trivia and post-source alias preserved"
  else
    echo "FAIL manifest_structural_config(spaced_alias): rc=$got out=$out"; fail=1
  fi
  rm -rf "$tmp"
}

# usage: write_prelude_package <dir> <main source>   a one-target package around one module
write_prelude_package() {
  mkdir -p "$1/src"
  cat >"$1/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  targets = [
    Target(
      name = "app",
      machine = Machine.Linux(Arch.x86_64, Env.gnu, Startup.raw),
      kind = Kind.executable,
      output = "app"
    ),
  ]
)
EOF
  printf '%s\n' "$2" >"$1/src/main.al"
}

# usage: check_prelude_package <name> <main source> [<module> <its source> [<root source>]]   runs to 42
check_prelude_package() {
  tmp=$(mktemp -d "$ROOT/target/package-prelude.XXXXXX")
  write_prelude_package "$tmp" "$2"
  if [ $# -ge 4 ]; then printf '%s\n' "$4" >"$tmp/src/$3.al"; fi
  if [ $# -ge 5 ]; then printf '%s\n' "$5" >>"$tmp/package.al"; fi
  (cd "$tmp" && "$CC" run package.al) >"$tmp/out" 2>"$tmp/err"
  prc=$?
  if [ "$prc" = 42 ]; then
    echo "ok   package-prelude($1): 42"
  else
    echo "FAIL package-prelude($1): rc=$prc"
    cat "$tmp/err"
    fail=1
  fi
  rm -rf "$tmp"
}

# #2266, #642 — Stdlib §1: the base tier is available everywhere, unqualified. Each package below names
# one base-prelude item and nothing else that would load the prelude.
run_package_prelude() {
  check_prelude_package Option 'main := fn() -> i32 { o := Option(i32).Some(42); match o { Some(v) => { v }; None => { 1 } } }'
  check_prelude_package u128 'main := fn() -> i32 { a := u128(words = [40, 0]); b := u128(words = [2, 0]); c := a + b; if c == u128(words = [42, 0]) { 42 } else { 1 } }'
  check_prelude_package uint 'main := fn() -> i32 { a := uint(192)(words = [40, 0, 0]); b := uint(192)(words = [2, 0, 0]); c := a + b; if c == uint(192)(words = [42, 0, 0]) { 42 } else { 1 } }'
  check_prelude_package Slice 'H := struct { v : Slice(u64), k : i32 }
main := fn() -> i32 { mut a := [u64(1), 2, 3]; h := H(v = Slice(u64)(ptr = ptr(a[0]), len = 3), k = 39); if h.v.len == 3 { h.k + 3 } else { 1 } }'
  check_prelude_package arena_over 'main := fn() -> i32 { mut buf : [bits8; 64] = [0; 64]; ar := arena_over(ptr(mut buf[0]), 64); if ar.cap == 64 { 42 } else { 1 } }'
  check_prelude_package Arena 'cap_of := fn(ar : Arena) -> usize { ar.cap }
main := fn() -> i32 { mut buf : [bits8; 64] = [0; 64]; if cap_of(Arena(base = ptr(mut buf[0]), cap = 64, off = 0)) == 64 { 42 } else { 1 } }'
  check_prelude_package AllocError 'f := fn(e : AllocError) -> i32 { match e { OutOfMemory => { 42 }; BadAlignment => { 1 }; SizeTooLarge => { 2 } } }
main := fn() -> i32 { f(AllocError.OutOfMemory) }'
  check_prelude_package assert 'main := fn() -> i32 { mut n := 41; n = n + 1; assert(n == 42); n }'
  check_prelude_package min 'main := fn() -> i32 { min(i32, 42, 77) }'
  check_prelude_package max 'main := fn() -> i32 { max(i32, 42, 7) }'
  check_prelude_package clamp 'main := fn() -> i32 { clamp(i32, 99, 1, 42) }'
  # The word stands in `package.al`, the root module, and in no other file.
  for w in 'max(i32, 1, 42)' 'match Option(i32).Some(42) { Some(v) => { v }; None => { 1 } }' 'match Result(i32, i32).Ok(42) { Ok(v) => { v }; Err(e) => { e } }'; do
    check_prelude_package "root-file-${w%%(*}" 'main := fn() -> i32 { code() }' zed 'pub z := 1' "code := fn() -> i32 { $w }"
  done
}

# The controls: a package that declares its own `Option` or `Arena` keeps it, and an enum's own variant
# `Slice` is not the prelude's type.
run_package_prelude_owned() {
  check_prelude_package own-Option 'Option := fn(T : type) -> type { enum { Some(T), None, Unknown } }
main := fn() -> i32 { o := Option(i32).Unknown; match o { Some(v) => { v }; None => { 1 }; Unknown => { 42 } } }'
  check_prelude_package own-Arena 'Arena := struct { live : bool, n : i32 }
main := fn() -> i32 { ar := Arena(live = true, n = 42); if ar.live { ar.n } else { 1 } }'
  check_prelude_package own-Slice-variant 'Cut := enum { Slice(i32, i32), Whole }
main := fn() -> i32 { c := Cut.Slice(40, 2); match c { Slice(a, b) => { a + b }; Whole => { 1 } } }'
  # A program's own `Option` or `Result` beside a word that loads a prelude module. `max` and `clamp` are a
  # local and a field here; the last rows need the library's own `Option` as well, in one program.
  own_opt='Option := fn(T : type) -> type { enum { Some(T), None, Unknown } }'
  arms='{ Some(v) => { v }; None => { 1 }; Unknown => { 2 } }'
  check_prelude_package own-Option-max-local "$own_opt
main := fn() -> i32 { max := 3; o := Option(i32).Some(39); match o { Some(v) => { v + max }; None => { 1 }; Unknown => { 2 } } }"
  check_prelude_package own-Result-clamp-field 'Result := fn(T : type, E : type) -> type { enum { Ok(T), Err(E), Maybe } }
R := struct { clamp : i32 }
main := fn() -> i32 { r := R(clamp = 40); o := Result(i32, i32).Ok(2); match o { Ok(v) => { v + r.clamp }; Err(e) => { e }; Maybe => { 1 } } }'
  check_prelude_package own-Option-assert-max "$own_opt
main := fn() -> i32 { o := Option(i32).Some(2); assert(1 == 1); match o { Some(v) => { max(i32, v, 42) }; None => { 1 }; Unknown => { 2 } } }"
  check_prelude_package own-Option-char "$own_opt
main := fn() -> i32 { c : char = 'a'; o := Option(i32).Some(42); if c != 'a' { return 7 }; match o $arms }"
  check_prelude_package own-Option-u128-local "$own_opt
main := fn() -> i32 { u128 := 2; o := Option(i32).Some(40); match o { Some(v) => { v + u128 }; None => { 1 }; Unknown => { 2 } } }"
  check_prelude_package own-Option-Slice "$own_opt
main := fn() -> i32 { mut a := [u64(1), 2, 3]; s := Slice(u64)(ptr = ptr(a[0]), len = 3); o := Option(i32).Some(39); match o { Some(v) => { v + i32(s.len) }; None => { 1 }; Unknown => { 2 } } }"
  check_prelude_package own-Option-library-Option "$own_opt
main := fn() -> i32 { r := Result(i32, i32).Ok(42); k := base::option::unwrap_or(i32, base::result::ok(i32, i32, r), 7); o := Option(i32).Unknown; match o { Some(v) => { v }; None => { 1 }; Unknown => { k } } }"
  check_prelude_package own-Option-in-a-module 'main := fn() -> i32 { r := Result(i32, i32).Ok(1); o := Option(i32).Some(2); match o { Some(v) => { lib::run() + v }; None => { 1 } } }' \
    lib "$own_opt
pub run := fn() -> i32 { max := 1; o := Option(i32).Some(39); match o { Some(v) => { v + max }; None => { 1 }; Unknown => { 2 } } }"
  # The root's own enum, matched in the root while the prelude is loaded: the arms were compared with the
  # library's `AllocError`.
  check_prelude_package own-AllocError-in-the-root 'main := fn() -> i32 { code(1) }' zed 'pub z := 1' 'AllocError := enum { Full, Bad(i32) }
code := fn(n : i32) -> i32 { r := Result(i32, i32).Ok(1); e := AllocError.Bad(41 + n); match e { Full => { 0 }; Bad(k) => { k } } }'
}

# Modules §3, §5; Declarations §6.1 — a bare name is what the calling module, or its nearest ancestor,
# declares or binds, whatever the prelude declares. `main`, `cmp`, `slice` and `option` are modules
# under the root here; the last three share the last segment of a library module's name, which is no scope.
run_package_prelude_nearest() {
  for f in max min; do
    check_prelude_package "root-$f" "main := fn() -> i32 { a : i32 = 1; b : i32 = 77; $f(a, b) }" zed 'pub z := 1' "$f := fn(a : i32, b : i32) -> i32 { 42 }"
  done
  check_prelude_package root-clamp 'main := fn() -> i32 { a : i32 = 1; clamp(a, a, a) }' zed 'pub z := 1' 'clamp := fn(a : i32, b : i32, c : i32) -> i32 { 42 }'
  check_prelude_package root-sort 'main := fn() -> i32 { o := Option(i32).Some(1); a : i32 = 41; match o { Some(v) => { sort(a, v) }; None => { 1 } } }' zed 'pub z := 1' 'sort := fn(a : i32, b : i32) -> i32 { a + b }'
  check_prelude_package root-binds-max 'main := fn() -> i32 { a : i32 = 1; max(a, a) }' zed 'pub max := fn(a : i32, b : i32) -> i32 { 42 }' 'max := zed::max'
  check_prelude_package root-generic-from-cmp 'main := fn() -> i32 { cmp::run() }' cmp 'pub run := fn() -> i32 { max(i32, 1, 77) }' 'max := fn(T : type, a : T, b : T) -> T { 42 }'
  check_prelude_package root-concrete-from-cmp 'main := fn() -> i32 { cmp::run() }' cmp 'pub run := fn() -> i32 { a : i32 = 1; max(a, a) }' 'max := fn(a : i32, b : i32) -> i32 { 42 }'
  check_prelude_package root-binding-from-cmp 'main := fn() -> i32 { o := Option(i32).Some(1); cmp::run() }
pub top := fn(a : i32, b : i32) -> i32 { 42 }' cmp 'pub run := fn() -> i32 { a : i32 = 1; max(a, a) }' 'max := main::top'
  check_prelude_package root-generic-from-option 'main := fn() -> i32 { o := Option(i32).Some(1); option::run() }' option 'pub run := fn() -> i32 { unwrap_or(i32, 1, 42) }' 'unwrap_or := fn(T : type, a : T, b : T) -> T { b }'
  check_prelude_package root-generic-from-slice 'main := fn() -> i32 { o := Option(i32).Some(1); slice::run() }' slice 'pub run := fn() -> i32 { sort(i32, 42) }' 'sort := fn(T : type, a : T) -> T { a }'
  check_prelude_package root-Arena-from-alloc 'main := fn() -> i32 { o := Option(i32).Some(1); alloc::run() }' alloc 'pub run := fn() -> i32 { a := Arena(n = 42, live = true); if a.live { a.n } else { 1 } }' 'Arena := struct { n : i32, live : bool }'
  # The controls: the prelude's own function where nothing on the chain declares the name.
  check_prelude_package prelude-from-cmp 'main := fn() -> i32 { cmp::run() }' cmp 'pub run := fn() -> i32 { max(i32, 1, 42) }'
}

# Declarations §6.1, Modules §2, §3, §5 — a word of the prelude is the program's own wherever the program
# binds it, whether the prelude is loaded or not. `@` stands for the word in each template; every program
# is valid and runs to 42 with the program's own binding. The loader line uses `Result`, so no template binds that word at the root.
# usage: check_own_word <kind> <words> <main source> [<source of the module zed>]
check_own_word() {
  own_ldr='ldr := fn() -> i32 { r := Result(i32, i32).Ok(1); match r { Ok(v) => { v }; Err(e) => { e } } }'
  for w in $2; do
    own_main=$(printf '%s' "$3" | sed "s/@/$w/g")
    own_zed=$(printf '%s' "${4:-pub z := 1}" | sed "s/@/$w/g")
    check_prelude_package "own-word-$1-$w" "$own_main" zed "$own_zed"
    check_prelude_package "own-word-$1-$w-loaded" "$own_ldr
$own_main" zed "$own_zed"
  done
}

run_package_own_words() {
  two='pub two := fn() -> i32 { 2 }'
  rec='pub @ := struct { k : i32 }'
  sum='pub @ := enum { Aa(i32), Bb }'
  inc='pub @ := fn(a : i32) -> i32 { a + 1 }'
  arms='match e { Aa(v) => { v }; Bb => { 1 } }'
  # A value: a local, a parameter, a pattern's binding, a field, a variant.
  check_own_word match 'clamp max' 'E := enum { A(i32), B }
main := fn() -> i32 { e := E.A(42); match e { A(@) => { @ }; B => { 1 } } }'
  check_own_word param 'uint assert' 'f := fn(@ : i32) -> i32 { @ }
main := fn() -> i32 { f(@ = 42) }'
  check_own_word param-fn 'char bits8' 'f := fn(@ : fn(i32) -> i32, n : i32) -> i32 { @(n) }
inc := fn(a : i32) -> i32 { a + 1 }
main := fn() -> i32 { f(inc, 41) }'
  check_own_word field 'Slice clamp' 'R := struct { @ : i32 }
main := fn() -> i32 { r := R(@ = 42); r.@ }'
  check_own_word variant 'Option Slice' 'E := enum { @(i32, i32), Zz }
main := fn() -> i32 { e := E.@(40, 2); match e { @(v, w) => { v + w }; Zz => { 1 } } }'
  # A function, called and by method, its own or through a binding and a listed projection.
  check_own_word method 'max assert' '@ := fn(a : i32, b : i32) -> i32 { a - b }
main := fn() -> i32 { n : i32 = 44; n.@(2) }'
  check_own_word binding-method 'max min' '@ := zed::@
main := fn() -> i32 { n : i32 = 41; n.@() }' "$inc"
  check_own_word projection 'min clamp' '(@, two) := zed
main := fn() -> i32 { n : i32 = 39; @(n) + two() }' "$inc
$two"
  # A type, its own or through a binding (renamed too) and a listed projection.
  check_own_word struct 'Arena AllocError' '@ := struct { k : i32 }
f := fn(v : @) -> i32 { v.k }
main := fn() -> i32 { f(@(k = 42)) }'
  check_own_word binding-struct 'Option AllocError' '@ := zed::@
f := fn(v : @) -> i32 { v.k }
main := fn() -> i32 { f(@(k = 42)) }' "$rec"
  check_own_word binding-enum 'Option AllocError' "@ := zed::@
main := fn() -> i32 { e : @ = @.Aa(42); $arms }" "$sum"
  check_own_word renamed-enum 'Option AllocError' "@ := zed::Own
main := fn() -> i32 { e := @.Aa(42); $arms }" 'pub Own := enum { Aa(i32), Bb }'
  check_own_word projection-struct 'Option AllocError' '(@, two) := zed
main := fn() -> i32 { v := @(k = 40); v.k + two() }' "$rec
$two"
  # A path names the module's own, whatever the prelude or the built-in conversion of the name is.
  check_own_word path 'assert max char bits8' 'main := fn() -> i32 { n : i32 = 41; zed::@(n) }' "$inc"
  check_own_word path-struct 'Option Arena' 'f := fn(v : zed::@) -> i32 { v.k }
main := fn() -> i32 { f(zed::@(k = 42)) }' "$rec"
  check_own_word path-enum 'Option Result' "main := fn() -> i32 { e := zed::@.Aa(42); $arms }" "$sum"
  check_own_word module-binding 'assert arena_over' 'g := zed
main := fn() -> i32 { g::@(41) }' "$inc"
  # Without another prelude word only: with the prelude loaded these stop on an older fault, which the
  # parent has too.
  check_prelude_package own-word-match-u128 'E := enum { A(i32), B }
main := fn() -> i32 { e := E.A(42); match e { A(u128) => { u128 }; B => { 1 } } }' zed 'pub z := 1'
  check_prelude_package own-word-param-fn-max 'f := fn(max : fn(i32) -> i32, n : i32) -> i32 { max(n) }
inc := fn(a : i32) -> i32 { a + 1 }
main := fn() -> i32 { f(inc, 41) }' zed 'pub z := 1'
  check_prelude_package own-word-binding-struct-Arena 'Arena := zed::Arena
f := fn(v : Arena) -> i32 { v.k }
main := fn() -> i32 { f(Arena(k = 42)) }' zed 'pub Arena := struct { k : i32 }'
  # The converse: a sibling's `bits8` is not in scope in `main`, where the word is the conversion.
  check_prelude_package own-word-sibling-bits8 'ap := fn(f : fn(i32) -> i32) -> i32 { k : u32 = 41; f(i32(u8(bits8(k)))) }
inc := fn(a : i32) -> i32 { a + 1 }
main := fn() -> i32 { ap(inc) }' zed 'pub bits8 := fn(a : u32) -> u32 { a + 7 }'
}

# Declarations §6.1 — a module binds one of two functions that two other modules declare under one name with
# different signatures. The call's parameters and its result are the bound function's, whichever of the
# two modules sorts first; `usr` declares nothing of the name, and neither does the root.
run_package_binds_one_of_two() {
  for m in one:two two:one; do
    tmp=$(mktemp -d "$ROOT/target/package-prelude.XXXXXX")
    write_prelude_package "$tmp" 'main := fn() -> i32 { usr::run(41) }'
    printf 'pub pick := fn(a : i32, m : str) -> i32 { a + i32(m.len) }\n' >"$tmp/src/${m%:*}.al"
    printf 'pub pick := fn(m : str, i : usize) -> usize { i }\n' >"$tmp/src/${m#*:}.al"
    printf 'pick := %s::pick\npub run := fn(x : i32) -> i32 { pick(x, "m") }\n' "${m%:*}" >"$tmp/src/usr.al"
    (cd "$tmp" && "$CC" run package.al) >"$tmp/out" 2>"$tmp/err"
    prc=$?
    if [ "$prc" = 42 ]; then
      echo "ok   package-binds-one-of-two($m): 42"
    else
      echo "FAIL package-binds-one-of-two($m): rc=$prc"
      cat "$tmp/err"
      fail=1
    fi
    rm -rf "$tmp"
  done
}

# #1775 — a user module `char` in a program that also loads `base::char`, by a path or by the `char` type
# alone. A bare call in it names its own function, then its parent's (Modules §3, §5), never the library's:
# base `to_upper(97)` is 65 and base `is_digit(65)` is false. The parent of `char` is the package root, whose
# code stands in `package.al`. The last row is a generic beside `base::slice::sort`.
run_package_module_named_char() {
  own='pub to_upper := fn(c : u8) -> u8 { c - 55 }
pub run := fn() -> i32 { i32(to_upper(97)) }'
  check_prelude_package char-by-path 'main := fn() -> i32 { if base::char::to_upper(97) != 65 { return 1 }; char::run() }' char "$own"
  check_prelude_package char-by-type "main := fn() -> i32 { c : char = 'a'; if u32(c) != 97 { return 1 }; char::run() }" char "$own"
  check_prelude_package char-parent 'main := fn() -> i32 { if base::char::to_upper(97) != 65 { return 1 }; char::run() }' \
    char 'pub run := fn() -> i32 { if is_digit(65) { 42 } else { 7 } }' 'is_digit := fn(c : u8) -> bool { c == 65 }'
  check_prelude_package slice-generic 'main := fn() -> i32 { mut a : [i32; 3] = [3, 42, 2]; base::slice::sort(i32, a[0..3]); if a[2] != 42 { return 1 }; slice::run() }' \
    slice 'sort := fn(T : type, s : Slice(T)) -> T { s[0] }
pub run := fn() -> i32 { a : [i32; 2] = [42, 7]; sort(i32, a[0..2]) }'
}

# #1244 — `bitsN(x)` and `char(n)` in a function that also handles a function value: such a function is built
# by the legacy x86_64 emitter, which resolved the conversion by its name, called `<module>__bits8` or
# `<module>__char`, and stopped at the linker. Each program runs as a single file and as a package. The
# range check of `bits8(300)` traps (Types §4.2); 0xD800 is a surrogate, which `char(n)` refuses through
# `panic`, exit 1, and not yet through `trap()` (#1427). The programs stand here and not in `test/`: the
# other backends trap on a function value (#1189), and the shared IR builds none.
# usage: check_conv_fn_value <name> <exit code> <source>
check_conv_fn_value() {
  tmp=$(mktemp -d "$ROOT/target/package-prelude.XXXXXX")
  write_prelude_package "$tmp" "$3"
  for how in src/main.al package.al; do
    (cd "$tmp" && "$CC" run "$how") >"$tmp/out" 2>"$tmp/err"
    prc=$?
    if [ "$prc" = "$2" ]; then
      echo "ok   conv-fn-value($1, $how): $prc"
    else
      echo "FAIL conv-fn-value($1, $how): rc=$prc, expected $2"
      cat "$tmp/err"
      fail=1
    fi
  done
  rm -rf "$tmp"
}

run_package_conv_fn_value() {
  check_conv_fn_value bits 42 'eq8 := fn(b : bits8) -> bool { u8(b) == 98 }
eq16 := fn(b : bits16) -> bool { u16(b) == 9800 }
eq32 := fn(b : bits32) -> bool { u32(b) == 980000 }
eq64 := fn(b : bits64) -> bool { u64(b) == 98 }
main := fn() -> u64 {
  mut n : u64 = 97
  n = n + 1
  f8 := eq8
  f16 := eq16
  f32v := eq32
  f64v := eq64
  if not f8(bits8(98)) { return 1 }
  if not f8(bits8(n)) { return 2 }
  if not f16(bits16(n * 100)) { return 3 }
  if not f32v(bits32(n * 10000)) { return 4 }
  if not f64v(bits64(n)) { return 5 }
  42
}'
  check_conv_fn_value char 42 'holds := fn(c : char, f : fn(char) -> bool) -> bool { f(c) }
is_b := fn(c : char) -> bool { u32(c) == 98 }
main := fn() -> u64 {
  mut n : u32 = 97
  n = n + 1
  if not holds(char(n), is_b) { return 1 }
  if not holds(char(98), is_b) { return 2 }
  if holds(char(n + 1), is_b) { return 3 }
  f := is_b
  if f(char(n)) { 42 } else { 4 }
}'
  check_conv_fn_value bits8-traps 132 'any8 := fn(b : bits8) -> bool { true }
main := fn() -> u64 {
  mut n : u64 = 299
  n = n + 1
  f := any8
  if f(bits8(n)) { 7 } else { 8 }
}'
  check_conv_fn_value char-surrogate 1 'anyc := fn(c : char) -> bool { true }
main := fn() -> u64 {
  mut n : u32 = 55295
  n = n + 1
  f := anyc
  if f(char(n)) { 7 } else { 8 }
}'
}

# #535 — `lib/base/slice.al` from a package: its public functions resolve by path, and a private one is
# refused by visibility (Modules §3) both called and named as a value.
run_package_base_visibility() {
  check_prelude_package base-slice-sort 'main := fn() -> i32 { mut a : [i32; 3] = [3, 42, 2]; base::slice::sort(i32, a[0..3]); a[2] }'
  tmp=$(mktemp -d "$ROOT/target/package-visibility.XXXXXX")
  for form in 'base::slice::sift_down(i32, a[0..3], 3, 0)' 'f := base::slice::sift_down' 'f := helper::secret'; do
    rm -rf "$tmp/p"
    write_prelude_package "$tmp/p" "main := fn() -> i32 {
  mut a : [i32; 3] = [3, 42, 2]
  base::slice::sort(i32, a[0..3])
  $form
  42
}"
    printf 'secret := fn() -> i32 { 42 }\npub open := fn() -> i32 { secret() }\n' >"$tmp/p/src/helper.al"
    (cd "$tmp/p" && "$CC" check package.al) >"$tmp/out" 2>"$tmp/err"
    vrc=$?
    if [ "$vrc" = 1 ] && grep -qF 'check: invalid at line 4 in main' "$tmp/err"; then
      echo "ok   package-visibility($form): refused"
    else
      echo "FAIL package-visibility($form): rc=$vrc"
      cat "$tmp/err"
      fail=1
    fi
  done
  rm -rf "$tmp"
}

# MOD-11 (Modules §8, Tooling §2.4) — THE DEPENDENCY GRAPH IS ACYCLIC. A chain that returns to a
# package already on it is a Config diagnostic PRINTING THE CLOSING CHAIN of sources, never a silently
# deduplicated edge: a package is compiled against its dependencies' finished interfaces, so a cycle
# has no valid build order, and accepting one makes the artifact depend on traversal order. Before this
# slice a two- or three-package cycle BUILT (rc 0, an artifact on disk) because the BFS seen-set
# swallowed the closing edge, and `DepSource.Path(".")` — a package depending on itself — was reported
# as a MISSING MANIFEST at `/package.al`, because normalizing `./.` produced the empty string and the
# dependency path came out absolute.
#
# The fourth case is the one that keeps the rule honest: a DIAMOND (two parents depending on one child)
# is NOT a cycle. It must keep building, run to 42, and emit the child's symbol exactly ONCE — a cycle
# check built on the traversal path rather than the edge set gets this wrong in one direction or the
# other. All three commands are asserted, so `check` cannot accept a graph `build` rejects.
run_dep_cycle_diag() {
  tmp=$(mktemp -d)
  mkpkg() { # dir, output, dependency lines
    mkdir -p "$tmp/$1/src"
    printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/$1/src/main.al"
    { printf 'app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",\n'
      printf '  dependencies = [\n%s\n  ],\n' "$3"
      printf '  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "%s")])\n' "$2"
    } > "$tmp/$1/package.al"
  }
  dep() { printf '    Dependency(name = "%s", alias = "%s", source = DepSource.Path("%s")),' "$1" "$1" "$2"; }
  # (1) a package that depends on ITSELF
  mkpkg self s "$(dep me '.')"
  # (2) a -> b -> a
  mkpkg two/a a "$(dep b '../b')"
  mkpkg two/b b "$(dep a '../a')"
  # (3) a -> b -> c -> a
  mkpkg three/a a "$(dep b '../b')"
  mkpkg three/b b "$(dep c '../c')"
  mkpkg three/c c "$(dep a '../a')"
  for case in self two/a three/a; do
    for cmd in check build run; do
      out=$( cd "$tmp/$case" && "$CC" "$cmd" package.al 2>&1 >/dev/null ); got=$?
      if [ "$got" = 1 ] \
        && printf '%s' "$out" | grep -qF 'config: the package dependency graph has a cycle' \
        && printf '%s' "$out" | grep -qF ' -> ' \
        && printf '%s' "$out" | grep -qE 'at line [0-9]+ in '; then
        echo "ok   dep_cycle($case/$cmd): rc 1 + located closing chain"
      else
        echo "FAIL dep_cycle($case/$cmd): rc=$got out=$out"; fail=1
      fi
    done
    [ -e "$tmp/$case/target" ] && { echo "FAIL dep_cycle($case): a rejected configuration still produced target/"; fail=1; }
  done
  # (4) THE NEGATIVE: a diamond. root depends on a, b and c; a and b each depend on c. One child, two
  # parents, no cycle — and exactly one copy of the child's module in the program.
  mkdir -p "$tmp/dia/c/src"
  printf 'pub answer := fn() -> u64 { return 35 }\n' > "$tmp/dia/c/src/math.al"
  printf 'lib := Package(version = "0.1.0", source_dir = "src", target_dir = "target",\n  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "c")])\n' > "$tmp/dia/c/package.al"
  mkpkg dia/root root "$(dep a '../a')
$(dep b '../b')
$(dep c '../c')"
  printf 'main := fn() -> u64 { return 7 + c::math::answer() }\n' > "$tmp/dia/root/src/main.al"
  mkpkg dia/a a "$(dep c '../c')"
  mkpkg dia/b b "$(dep c '../c')"
  out=$( cd "$tmp/dia/root" && "$CC" check package.al 2>&1 ); got=$?
  if [ "$got" = 0 ] && [ -z "$out" ]; then
    echo "ok   dep_cycle(diamond/check): rc 0, no diagnostic"
  else
    echo "FAIL dep_cycle(diamond/check): rc=$got out=$out"; fail=1
  fi
  out=$( cd "$tmp/dia/root" && "$CC" build package.al 2>&1 ); got=$?
  if [ "$got" = 0 ] && [ -x "$tmp/dia/root/target/debug/root" ]; then
    "$tmp/dia/root/target/debug/root" >/dev/null 2>&1; arc=$?
    nsym=$(nm "$tmp/dia/root/target/debug/root" | grep -cE ' T c__math__answer')
    if [ "$arc" = 42 ] && [ "$nsym" = 1 ]; then
      echo "ok   dep_cycle(diamond/build): 42, the shared child emitted once"
    else
      echo "FAIL dep_cycle(diamond/build): artifact rc=$arc c__math__answer x$nsym (want 42, x1)"; fail=1
    fi
  else
    echo "FAIL dep_cycle(diamond/build): rc=$got out=$out"; fail=1
  fi
  unset -f mkpkg dep
  rm -rf "$tmp"
}

# MOD-10 (Modules §8, Tooling §2.4) — IDENTITY IN THE GRAPH IS THE SOURCE, NORMALIZED. An alias is
# package-local naming and never identifies a package; a path dependency is identified by its
# LEXICALLY-NORMALIZED ABSOLUTE path. Keying the graph by the relative spelling instead split ONE
# dependency into two whenever two parents spelled it differently: the same package was walked twice,
# its modules compiled twice under the same alias, and the build died on `c__math__answer' is already
# defined (rc 13) while `check` still returned 0. The same hole showed in the MOD-11 chain: an `a -> b`
# cycle printed `../b -> ../a -> ../b`, naming the ROOT package by the `../a` spelling `b`'s manifest
# used for it rather than as itself — the root was a THIRD node in the graph, distinct from its own
# dependency. So the chain being absolute is a direct witness that identity, not spelling, keys it.
#
# Normalization stays LEXICAL (no realpath): `..` pops a segment as text. Only the base is the
# kernel's resolved cwd, so two spellings differing by a symlink below it remain two sources — the
# same deliberate choice MOD-10 makes for two spellings of one git URL.
run_dep_spelling_identity() {
  tmp=$(mktemp -d)
  mkpkg() { # dir, output, dependency lines
    mkdir -p "$tmp/$1/src"
    printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/$1/src/main.al"
    { printf 'app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",\n'
      printf '  dependencies = [\n%s\n  ],\n' "$3"
      printf '  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "%s")])\n' "$2"
    } > "$tmp/$1/package.al"
  }
  dep() { printf '    Dependency(name = "%s", alias = "%s", source = DepSource.Path("%s")),' "$1" "$1" "$2"; }
  # A diamond over ONE child spelled TWO ways: `a` reaches it as `../c`, `b` as `../../sp/c`. Both
  # lexically normalize to the same absolute directory, so this is one package, not two.
  mkdir -p "$tmp/sp/c/src"
  printf 'pub answer := fn() -> u64 { return 35 }\n' > "$tmp/sp/c/src/math.al"
  printf 'lib := Package(version = "0.1.0", source_dir = "src", target_dir = "target",\n  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "c")])\n' > "$tmp/sp/c/package.al"
  mkpkg sp/root root "$(dep a '../a')
$(dep b '../b')
$(dep c '../c')"
  printf 'main := fn() -> u64 { return 7 + c::math::answer() }\n' > "$tmp/sp/root/src/main.al"
  mkpkg sp/a a "$(dep c '../c')"
  mkpkg sp/b b "$(dep c '../../sp/c')"
  out=$( cd "$tmp/sp/root" && "$CC" check package.al 2>&1 ); got=$?
  if [ "$got" = 0 ] && [ -z "$out" ]; then
    echo "ok   dep_spelling(check): rc 0, no diagnostic"
  else
    echo "FAIL dep_spelling(check): rc=$got out=$out"; fail=1
  fi
  out=$( cd "$tmp/sp/root" && "$CC" build package.al 2>&1 ); got=$?
  if [ "$got" = 0 ] && [ -x "$tmp/sp/root/target/debug/root" ]; then
    "$tmp/sp/root/target/debug/root" >/dev/null 2>&1; arc=$?
    nsym=$(nm "$tmp/sp/root/target/debug/root" | grep -cE ' T c__math__answer')
    if [ "$arc" = 42 ] && [ "$nsym" = 1 ]; then
      echo "ok   dep_spelling(build): two spellings resolved to ONE package"
    else
      echo "FAIL dep_spelling(build): artifact rc=$arc c__math__answer x$nsym (want 42, x1)"; fail=1
    fi
  else
    echo "FAIL dep_spelling(build): rc=$got out=$out"; fail=1
  fi
  # The cycle chain is now keyed by identity too: `a -> b -> a` names TWO sources, each by its absolute
  # path — the root is the same node as the `../a` its dependency reaches back through, not a third.
  mkpkg cyc/a a "$(dep b '../b')"
  mkpkg cyc/b b "$(dep a '../a')"
  out=$( cd "$tmp/cyc/a" && "$CC" check package.al 2>&1 >/dev/null ); got=$?
  chain=$(printf '%s' "$out" | sed -n 's/.*cycle (\(.*\)) at line.*/\1/p')
  narr=$(printf '%s' "$chain" | grep -o ' -> ' | grep -c .)
  head=${chain%% *}
  if [ "$got" = 1 ] && [ "$narr" = 2 ] && [ "${head#/}" != "$head" ]; then
    echo "ok   dep_spelling(cycle): 2 sources in the chain, keyed absolute"
  else
    echo "FAIL dep_spelling(cycle): rc=$got arrows=$narr chain=$chain"; fail=1
  fi
  unset -f mkpkg dep
  rm -rf "$tmp"
}

# Tooling §2.2 / §4 / §5 — `check` validates configuration, parsing and semantics without requiring an
# artifact-producing target. `Kind.source` is therefore a deliberate exception to the parity: `check`
# accepts it (rc 0, no artifact) and so does `test`, whose artifact is an executable of its own (§4.1),
# while `build` and `run` have nothing to produce and point at `check` (rc 40, never a value a passing
# program returns, #1147). Other unhonourable kinds remain rejected by every command.
#
# The assertion is deliberately a COMPARISON for the rejected shapes, not a table of expected strings:
# the commands must agree on the exit code AND print the same located diagnostic, byte for byte. The
# one intentional exception is checked explicitly so a future change cannot accidentally turn source
# validation back into an artifact-kind reject. Dependency-shape rejects are included because they
# must STAY shared — they run through one resolver today (`build_paths`, whose Config latch aborts every
# command), and this pins that they do.
run_check_build_parity() {
  tmp=$(mktemp -d)
  tgt() { printf 'targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, %sentry = "_start", output = "p")])' "$1"; }
  mkcase() { # name, manifest body after `source_dir`/`target_dir`
    mkdir -p "$tmp/$1/src"
    printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/$1/src/main.al"
    printf 'app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",\n  %s\n' "$2" > "$tmp/$1/package.al"
  }
  mkcase kind_source 'targets = [Target(kind = Kind.source)])'   # no artifact, so no `output` (Manifest §3.2)
  mkcase kind_bogus  "$(tgt 'kind = Kind.no_such_kind, ')"
  mkcase dep_git "dependencies = [Dependency(name = \"g\", source = DepSource.Git(\"https://example.invalid/g.git\", GitRef.Commit(\"0123456789abcdef0123456789abcdef01234567\")))],
  $(tgt '')"
  mkcase dep_missing "dependencies = [Dependency(name = \"absent\", alias = \"a\", source = DepSource.Path(\"../absent\"))],
  $(tgt '')"
  mkcase dep_selfcycle "dependencies = [Dependency(name = \"me\", alias = \"m\", source = DepSource.Path(\".\"))],
  $(tgt '')"
  # `run` and `test` compile the package too, so the parity spans all FOUR verbs, not just check/build.
  # The positive `Kind.shared_lib` build and its run/test boundary have a dedicated assertion below.
  for case in kind_source kind_bogus dep_git dep_missing dep_selfcycle; do
    cerr=$(mktemp); berr=$(mktemp); rerr=$(mktemp); terr=$(mktemp)
    ( cd "$tmp/$case" && rm -rf target && "$CC" check package.al >/dev/null 2>"$cerr" ); crc=$?
    cleft=0; [ -e "$tmp/$case/target" ] && cleft=1
    ( cd "$tmp/$case" && rm -rf target && "$CC" build package.al >/dev/null 2>"$berr" ); brc=$?
    bleft=0; [ -e "$tmp/$case/target" ] && bleft=1
    ( cd "$tmp/$case" && rm -rf target && "$CC" run package.al >/dev/null 2>"$rerr" ); rrc=$?
    ( cd "$tmp/$case" && rm -rf target && "$CC" test package.al >/dev/null 2>"$terr" ); trc=$?
    if [ "$case" = kind_source ]; then
      if [ "$crc" = 0 ] && [ ! -s "$cerr" ] && [ "$cleft" = 0 ] \
        && [ "$brc" = 40 ] && [ "$bleft" = 0 ] \
        && [ "$rrc" = 40 ] && [ "$trc" = 0 ] \
        && cmp -s "$berr" "$rerr" \
        && grep -qE 'config: Target.kind = Kind.source has no artifact to build or run; use `alatyr check` at line [0-9]+ in ' "$berr"; then
        echo "ok   check_build_parity(kind_source): check and test accept source, build/run point at check"
      else
        echo "FAIL check_build_parity(kind_source): check rc=$crc stderr=$(cat "$cerr") build=$brc run=$rrc test=$trc target(check=$cleft build=$bleft)"
        echo "     build: $(cat "$berr")"
        fail=1
      fi
      rm -f "$cerr" "$berr" "$rerr" "$terr"
      continue
    fi
    if [ "$rrc" != "$crc" ] || ! cmp -s "$cerr" "$rerr"; then
      echo "FAIL check_build_parity($case): run rc=$rrc want $crc (same diagnostic)"; fail=1; continue
    fi
    if [ "$trc" != "$crc" ] || ! cmp -s "$cerr" "$terr"; then
      echo "FAIL check_build_parity($case): test rc=$trc want $crc (same diagnostic)"; fail=1; continue
    fi
    if [ "$crc" = "$brc" ] && [ "$crc" != 0 ] && cmp -s "$cerr" "$berr" \
      && grep -qE 'at line [0-9]+ in ' "$cerr" && [ "$cleft" = 0 ] && [ "$bleft" = 0 ]; then
      echo "ok   check_build_parity($case): all four verbs rc $crc, same located diagnostic, no target/"
    else
      echo "FAIL check_build_parity($case): check rc=$crc build rc=$brc target(check=$cleft build=$bleft)"
      echo "     check: $(cat "$cerr")"
      echo "     build: $(cat "$berr")"
      fail=1
    fi
    rm -f "$cerr" "$berr"
  done
  unset -f tgt mkcase
  rm -rf "$tmp"
}

# Issue #36 / Tooling §2.2 / Manifest §3.2 / §4.2 / Modules §6.4 — the released shared-library
# surface is one x86_64/Linux/ELF package object: `check` accepts it without an artifact, `build`
# derives `lib<base>.so`, writes the v1 install path under `lib/`, and `run`/`test` reject it before
# code generation. The two explicitly unsupported target shapes must fail at the located Config
# boundary rather than reaching the host linker.
run_tool36_shared_lib() {
  p="$ROOT/test/package/tool17_target_kind/shared_lib"
  tmp=$(mktemp -d)
  out=$(mktemp)
  err=$(mktemp)
  want=$(mktemp)
  cat >"$want" <<'EOF'
meta	arch	x86_64
meta	container	elf
meta	env	gnu
meta	hermetic	yes
meta	machine	Linux
meta	os	linux
meta	package-version	0.1.0
meta	plan-version	1
meta	profile	debug
meta	toolchain	as,ld
artifact		debug	shared_lib	debug/libapp.so	lib/libapp.so
EOF

  positive="$tmp/positive"
  mkdir -p "$positive/src"
  cat >"$positive/src/api.al" <<'EOF'
pub probe := fn() -> u64 { return 42 }
@export("shared_exact") exact := fn() -> u64 { return 7 }
EOF
  cat >"$positive/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [Target(
    arch = Arch.x86_64,
    os = Os.linux,
    env = Env.gnu,
    container = Container.elf,
    kind = Kind.shared_lib,
  )],
)
EOF
  (cd "$positive" && "$CC" build --quiet package.al) >"$out" 2>"$err"
  positive_rc=$?
  positive_lib="$positive/target/debug/libapp.so"
  if [ "$positive_rc" = 0 ] && [ -f "$positive_lib" ] \
    && readelf -h "$positive_lib" 2>/dev/null | grep -qE 'Type:[[:space:]]+DYN[[:space:]]+\(Shared object file\)' \
    && nm -D "$positive_lib" 2>/dev/null | grep -qE ' T api__probe$' \
    && nm -D "$positive_lib" 2>/dev/null | grep -qE ' T shared_exact$' \
    && ! nm "$positive_lib" 2>/dev/null | grep -qE ' [Tt] _start$'; then
    echo "ok   tool36_shared_lib: temporary package keeps pub/@export surface and omits entry"
  else
    echo "FAIL tool36_shared_lib: temporary pub/@export package rc=$positive_rc artifact=$positive_lib stdout=$(cat "$out") stderr=$(cat "$err")"
    fail=1
  fi

  rm -rf "$p/target"
  (cd "$p" && "$CC" check package.al) >"$out" 2>"$err"
  check_rc=$?
  if [ "$check_rc" = 0 ] && [ ! -s "$out" ] && [ ! -s "$err" ] && [ ! -e "$p/target" ]; then
    echo "ok   tool36_shared_lib: check accepts shared_lib without an artifact"
  else
    echo "FAIL tool36_shared_lib: check rc=$check_rc stdout=$(cat "$out") stderr=$(cat "$err") target=$(test -e "$p/target" && echo yes || echo no)"
    fail=1
  fi

  rm -rf "$p/target"
  (cd "$p" && "$CC" build --quiet --plan package.al) >"$out" 2>"$err"
  build_rc=$?
  lib="$p/target/debug/libapp.so"
  if [ "$build_rc" = 0 ] && [ ! -s "$out" ] && [ -f "$lib" ] && cmp -s "$p/target/debug/plan.tsv" "$want"; then
    echo "ok   tool36_shared_lib: build emits default libapp.so and the v1 shared install plan"
  else
    echo "FAIL tool36_shared_lib: build rc=$build_rc artifact=$lib stdout=$(cat "$out") stderr=$(cat "$err")"
    fail=1
  fi

  # The test artifact is an executable whatever the package's kind (Tooling §4.1), under its own name.
  rm -rf "$p/target"
  (cd "$p" && "$CC" test package.al) >"$out" 2>"$err"
  rc=$?
  if [ "$rc" = 0 ] && [ -x "$p/target/debug/app.test" ] && [ ! -e "$p/target/debug/libapp.so" ]; then
    echo "ok   tool36_shared_lib: test builds app.test, not the library"
  else
    echo "FAIL tool36_shared_lib: test rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"
    fail=1
  fi

  for cmd in run; do
    rm -rf "$p/target"
    (cd "$p" && "$CC" "$cmd" package.al) >"$out" 2>"$err"
    rc=$?
    if [ "$rc" = 41 ] && [ ! -e "$p/target" ] \
      && grep -qF 'config: Target.kind = Kind.shared_lib can only be built as a library' "$err" \
      && grep -qE 'at line [0-9]+ in package.al' "$err"; then
      echo "ok   tool36_shared_lib: $cmd rejects shared_lib before code generation"
    else
      echo "FAIL tool36_shared_lib: $cmd rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"
      fail=1
    fi
  done

  for shape in none com; do
    d="$tmp/$shape"
    mkdir -p "$d/src"
    printf 'pub probe := fn() -> u64 { return 42 }\n' >"$d/src/api.al"
    if [ "$shape" = none ]; then
      cat >"$d/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [Target(
    arch = Arch.x86_64,
    os = Os.none,
    env = Env.none,
    container = Container.elf,
    kind = Kind.shared_lib,
  )],
)
EOF
      needle='config: Target.kind = Kind.shared_lib is incompatible with Os.none'
    else
      cat >"$d/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [Target(
    arch = Arch.x86_64,
    os = Os.linux,
    env = Env.gnu,
    container = Container.com,
    kind = Kind.shared_lib,
  )],
)
EOF
      needle='config: Target.kind = Kind.shared_lib is incompatible with Container.com'
    fi
    for cmd in check build; do
      rm -rf "$d/target"
      (cd "$d" && "$CC" "$cmd" package.al) >"$out" 2>"$err"
      rc=$?
      if [ "$rc" != 0 ] && [ ! -e "$d/target" ] && grep -qF "$needle" "$err" \
        && grep -qE 'at line [0-9]+ in package.al' "$err"; then
        echo "ok   tool36_shared_lib: $shape/$cmd is a located Config reject"
      else
        echo "FAIL tool36_shared_lib: $shape/$cmd rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"
        fail=1
      fi
    done
  done

  rm -f "$out" "$err" "$want"
  rm -rf "$p/target" "$tmp"
}

# TOOL-7 (Tooling §4.1) — THE TEST ARTIFACT OWNS ITS ENTRY. What `alatyr test` builds is a separate
# artifact whose entry point is the RUNNER's: the package's own entry — the manifest `Target.entry`
# symbol and any entry the program declares itself — is NOT linked into it. Before the rule, a program
# that declares its own entry was unbuildable under `test` for a reason unrelated to its tests: the
# assembler rejected the duplicate ("symbol `_start' is already defined", rc 13). The complementary
# half (TOOL-5) must not regress: `build`/`run` keep the program's entry and drop the `@test` items,
# checked here on the built artifact (entry symbol present as a global, no `__test` body linked).
run_test_entry_pkg() { # package dir, output artifact stem, entry symbol, report substring
  d="$1"; outnm="$2"; sym="$3"; want="$4"
  p="$ROOT/test/package/$d"
  [ -f "$p/package.al" ] || { echo "FAIL test_entry($d): no $p/package.al"; fail=1; return; }
  rm -rf "$p/target"
  report=$( (cd "$p" && "$CC" test package.al) 2>&1 ); got=$?
  if [ "$got" = 0 ] && case "$report" in *"test $want: ok"*) true ;; *) false ;; esac; then
    echo "ok   test_entry($d): test artifact links the runner's entry, not the package's"
  else
    echo "FAIL test_entry($d): rc=$got output=$report"; fail=1
  fi
  (cd "$p" && "$CC" run package.al) >/dev/null 2>&1; got=$?
  if [ "$got" = 42 ]; then echo "ok   test_entry($d): run keeps the package entry (42)"; else echo "FAIL test_entry($d): run rc $got want 42"; fail=1; fi
  if [ -x "$p/target/debug/$outnm" ] && [ -s "$p/target/debug/$outnm.s" ] && [ -s "$p/target/debug/$outnm.o" ]; then
    echo "ok   test_entry($d): TOOL-10 keeps run artifact and intermediates under target/"
  else
    echo "FAIL test_entry($d): TOOL-10 run artifact/intermediates missing from target/"; fail=1
  fi
  (cd "$p" && "$CC" build package.al) >/dev/null 2>&1
  # TOOL-10 leaves both the normal package artifact and the inspectable test artifact. Select the
  # manifest-declared output explicitly; taking the first directory entry can accidentally execute
  # `<output>.test` after a preceding `alatyr test`.
  exe="$p/target/debug/$outnm"
  if [ -x "${exe:-/nonexistent}" ]; then
    "$exe" >/dev/null 2>&1; got=$?
    if [ "$got" = 42 ]; then echo "ok   test_entry($d): artifact 42"; else echo "FAIL test_entry($d): artifact rc $got want 42"; fail=1; fi
    if nm "$exe" | grep -qE " T $sym\$"; then
      echo "ok   test_entry($d): build keeps the entry symbol $sym"
    else
      echo "FAIL test_entry($d): entry symbol $sym missing from the executable"; fail=1
    fi
    if nm "$exe" | grep -qE '__test'; then
      echo "FAIL test_entry($d): a @test body leaked into the executable"; fail=1
    else
      echo "ok   test_entry($d): executable omits the @test bodies"
    fi
  else
    echo "FAIL test_entry($d): build produced no artifact"; fail=1
  fi
  if [ -x "$p/target/debug/$outnm.test" ] && [ -s "$p/target/debug/$outnm.test.s" ] && [ -s "$p/target/debug/$outnm.test.o" ]; then
    echo "ok   test_entry($d): TOOL-10 keeps the test artifact and intermediates under target/"
  else
    echo "FAIL test_entry($d): TOOL-10 test artifact/intermediates missing from target/"; fail=1
  fi
  rm -rf "$p/target"
}

# #1142 — Manifest appendix §3.1 / Types §9.3: a `Machine` constructor names its components. Every variant
# takes them by name, in any order, a component left out keeping its default; the row reads the resolved
# projections back from `plan` (they were refused, or would be read by position). `plan` accepts only
# Linux, so the others are read through `check`, with a wrong value in the last place as the control that
# the argument was read at all.
run_machine_named() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/src"
  printf 'main := fn() -> u64 { return 42 }\n' >"$tmp/src/main.al"
  mk() { printf 'app := Package(version = "0.1.0",\n  targets = [Target(machine = %s)],\n)\n' "$1" >"$tmp/package.al"; rm -rf "$tmp/target"; }
  for row in \
    "gnu|Machine.Linux(arch = Arch.x86_64)" \
    "musl|Machine.Linux(env = Env.musl, arch = Arch.x86_64)" \
    "musl|Machine.Linux(startup = Startup.raw, env = Env.musl, arch = Arch.x86_64)" \
    "gnu|Machine.Linux(startup=Startup.raw,arch=Arch.x86_64,)" \
    "gnu|Machine.Linux(Arch.x86_64)" "musl|Machine.Linux(Arch.x86_64, Env.musl, Startup.raw)"; do
    want=${row%%|*}; mk "${row#*|}"
    (cd "$tmp" && "$CC" plan) >"$tmp/out" 2>"$tmp/err"; rc=$?
    got=$(awk -F'\t' '$1 == "meta" && $2 == "env" { print $3 }' "$tmp/target/debug/plan.tsv" 2>/dev/null)
    (cd "$tmp" && "$CC" run) >/dev/null 2>"$tmp/err.run"; ran=$?
    # `plan` names only GNU so far, and refuses musl by name: that message is its reading of `env`.
    [ "$want" = musl ] && [ "$rc" = 1 ] && grep -q 'plan currently supports only the GNU environment' "$tmp/err" && { rc=0; got=musl; }
    if [ "$rc" = 0 ] && [ "$got" = "$want" ] && [ "$ran" = 42 ]; then
      echo "ok   machine_named: ${row#*|} is env $want and runs"
    else
      echo "FAIL machine_named: ${row#*|} plan rc=$rc env=$got want $want, run=$ran: $(cat "$tmp/err" "$tmp/err.run")"; fail=1
    fi
  done
  for row in \
    "Machine.Freebsd(startup = Startup.raw, arch = Arch.x86_64)|Machine.Freebsd(startup = Startup.x, arch = Arch.x86_64)|requires Startup.raw or Startup.libc" \
    "Machine.Macos(startup = Startup.raw, arch = Arch.aarch64)|Machine.Macos(startup = Startup.x, arch = Arch.aarch64)|requires Startup.raw or Startup.libc" \
    "Machine.Windows(startup = Startup.raw, arch = Arch.x86_64)|Machine.Windows(subsystem = Subsystem.x, arch = Arch.x86_64)|requires a valid Subsystem" \
    "Machine.Android(api = 21, arch = Arch.aarch64)|Machine.Android(api = 20, arch = Arch.aarch64)|Android API must be at least 21" \
    "Machine.Bare(env = Env.none, arch = Arch.riscv64)|Machine.Bare(env = Env.gnu, arch = Arch.riscv64)|Machine.Bare requires Env.none"; do
    IFS='|' read -r good bad why <<<"$row"
    mk "$good, kind = Kind.source"
    (cd "$tmp" && "$CC" check) >"$tmp/out" 2>"$tmp/err"; rc=$?
    mk "$bad, kind = Kind.source"
    (cd "$tmp" && "$CC" check) >"$tmp/out" 2>"$tmp/err.bad"; rcb=$?
    if [ "$rc" = 0 ] && [ ! -s "$tmp/err" ] && [ "$rcb" != 0 ] && grep -qF "$why" "$tmp/err.bad"; then
      echo "ok   machine_named: $good is read by name"
    else
      echo "FAIL machine_named: $good rc=$rc $(cat "$tmp/err"); $bad rc=$rcb $(cat "$tmp/err.bad")"; fail=1
    fi
  done
  while IFS='|' read -r bad why; do
    mk "$bad"
    (cd "$tmp" && "$CC" build) >"$tmp/out" 2>"$tmp/err"; rc=$?
    if [ "$rc" != 0 ] && [ ! -e "$tmp/target" ] && grep -qE "config: $why at line 2 in " "$tmp/err"; then
      echo "ok   machine_named: $bad is refused"
    else
      echo "FAIL machine_named: $bad rc=$rc want [$why]: $(cat "$tmp/err")"; fail=1
    fi
  done <<'EOF'
Machine.Linux(arch = Arch.x86_64, subsystem = Subsystem.console)|Machine.Linux field subsystem
Machine.Bare(arch = Arch.x86_64, startup = Startup.raw)|Machine.Bare field startup
Machine.Linux(arch = Arch.x86_64, arch = Arch.x86_64)|Machine.Linux is given more than one arch
Machine.Linux(Arch.x86_64, env = Env.gnu)|Machine.Linux mixes named and positional arguments
Machine.Linux(env = Env.gnu)|Machine variant requires an Arch argument
Machine.Macos(Arch.aarch64, Startup.raw, Startup.raw)|Machine.Macos has too many arguments
Machine.Linux(arch = Arch.x86_64, env = Env.gnu, startup = Startup.raw,, bogus = 1)|Machine.Linux has an empty argument
Machine.Linux(Arch.x86_64,, Startup.raw)|Machine.Linux has an empty argument
EOF
  # A comment inside the constructor, and between the binding and its value, is not part of either.
  cat >"$tmp/package.al" <<'EOF'
app := ## the package
  Package(version = "0.1.0",
  targets = [Target(machine = Machine.Linux( ## the host
    startup = ## no libc
      Startup.raw, ## after a comma
    arch = Arch.x86_64 ## last, no comma
  ))],
)
EOF
  rm -rf "$tmp/target"
  (cd "$tmp" && "$CC" build --quiet) >"$tmp/out" 2>"$tmp/err"; rc=$?
  "$tmp/target/debug/app" >/dev/null 2>&1; got=$?
  if [ "$rc" = 0 ] && [ "$got" = 42 ]; then
    echo "ok   machine_named: comments around a component and before Package( are skipped"
  else
    echo "FAIL machine_named: commented manifest rc=$rc exit=$got files=[$(ls "$tmp/target/debug" 2>/dev/null | tr '\n' ' ')] $(cat "$tmp/err")"; fail=1
  fi
  # `fmt` keeps the names and the order they were written in, on one line and wrapped, and what it writes
  # still checks and formats to itself. The positional form keeps having none.
  while IFS='|' read -r ctor printed; do
    mk "$ctor"
    (cd "$tmp" && "$CC" check) >/dev/null 2>"$tmp/err.before"; before=$?
    "$CC" fmt "$tmp/package.al" >"$tmp/f1" 2>"$tmp/err"; rc=$?
    cp "$tmp/f1" "$tmp/package.al"
    (cd "$tmp" && "$CC" check) >/dev/null 2>"$tmp/err.after"; after=$?
    "$CC" fmt "$tmp/package.al" >"$tmp/f2" 2>>"$tmp/err"; rc2=$?
    if [ "$before$rc$after$rc2" = 0000 ] && tr -s ' \n' ' ' <"$tmp/f1" | grep -qF "$printed" && cmp -s "$tmp/f1" "$tmp/f2"; then
      echo "ok   machine_named: fmt keeps $ctor"
    else
      echo "FAIL machine_named: fmt $ctor: check $before, fmt $rc, check after $after, fmt again $rc2: $(cat "$tmp/f1" "$tmp/err" "$tmp/err.after")"; fail=1
    fi
  done <<'EOF'
Machine.Linux(arch = Arch.x86_64, startup = Startup.raw)|Machine.Linux(arch = Arch.x86_64, startup = Startup.raw)
Machine.Linux(env=Env.gnu, arch=Arch.x86_64)|Machine.Linux(env = Env.gnu, arch = Arch.x86_64)
Machine.Linux(Arch.x86_64, Env.gnu)|Machine.Linux(Arch.x86_64, Env.gnu)
Machine.Windows(startup = Startup.raw, subsystem = Subsystem.windows, arch = Arch.x86_64), kind = Kind.source|Machine.Windows( startup = Startup.raw, subsystem = Subsystem.windows, arch = Arch.x86_64, )
EOF
  # Only the manifest's `Package` value names components: a `Machine` of the program's own is an ordinary
  # receiver, in a module and in the root file beside the manifest, and a name there would be dropped.
  mk "Machine.Linux(arch = Arch.x86_64)"
  cp "$tmp/package.al" "$tmp/manifest"
  scale='scale := fn(m : u64, k : u64) -> u64 { return m * k }\nseven := fn() -> u64 {\n  Machine : u64 = 6\n  return Machine.scale(%s7)\n}\n'
  for at in module root; do
    for name in "" "typo = "; do
      cp "$tmp/manifest" "$tmp/package.al"
      if [ "$at" = module ]; then
        printf "${scale}main := fn() -> u64 { return seven() }\n" "$name" >"$tmp/src/main.al"
      else
        printf "$scale" "$name" >>"$tmp/package.al"
        printf 'main := fn() -> u64 { return 42 }\n' >"$tmp/src/main.al"
      fi
      (cd "$tmp" && "$CC" run) >"$tmp/out" 2>"$tmp/err"; rc=$?
      if [ -z "$name" ] && [ "$rc" = 42 ]; then
        echo "ok   machine_named: a value named Machine in the $at takes a method call"
      elif [ -n "$name" ] && [ "$rc" != 42 ] && grep -qF 'takes its arguments by position; `name = value` is not supported here' "$tmp/err"; then
        echo "ok   machine_named: a value named Machine in the $at refuses a named argument"
      else
        echo "FAIL machine_named: Machine.scale(${name}7) in the $at rc=$rc $(cat "$tmp/err")"; fail=1
      fi
    done
  done
  # `Package` is a name a program may give its own function. A call of it is no manifest, in a module or in
  # the root file beside the manifest: the names in it reached the program and were dropped (`c - b` ran as
  # `b - c`). The positional call runs, so each refusal below is about the name.
  own='sub3 := fn(m : u64, b : u64, c : u64) -> u64 { return m + b - c }\nPackage := fn(x : u64) -> u64 { return x }\n'
  while IFS='|' read -r decl pos named; do
    for at in module root; do
      for call in "$pos" "$named"; do
        cp "$tmp/manifest" "$tmp/package.al"
        if [ "$at" = module ]; then
          printf "$own"'%b\ngo := fn() -> u64 {\n%s\n}\nmain := fn() -> u64 { return go() }\n' "$decl" "$call" >"$tmp/src/main.al"
        else
          printf "$own"'%b\ngo := fn() -> u64 {\n%s\n}\n' "$decl" "$call" >>"$tmp/package.al"
          printf 'main := fn() -> u64 { return go() }\n' >"$tmp/src/main.al"
        fi
        (cd "$tmp" && "$CC" run) >"$tmp/out" 2>"$tmp/err"; rc=$?
        if [ "$call" = "$pos" ] && [ "$rc" = 42 ]; then
          echo "ok   machine_named: a program's own Package in the $at: $call is 42"
        elif [ "$call" = "$named" ] && [ "$rc" = 1 ] && grep -qF 'takes its arguments by position; `name = value` is not supported here' "$tmp/err"; then
          echo "ok   machine_named: a program's own Package in the $at: $call is refused"
        else
          echo "FAIL machine_named: a program's own Package in the $at: $call rc=$rc $(cat "$tmp/err")"; fail=1
        fi
      done
    done
  done <<'EOF'
|Machine : u64 = 40; return Package(x = Machine.sub3(3, 1))|Machine : u64 = 40; return Package(x = Machine.sub3(c = 1, b = 3))
Machine := enum { L(u64, u64) }\npick := fn(m : Machine) -> u64 { match m { L(a, b) => { return a - b } } }|return Package(x = pick(Machine.L(43, 1)))|return Package(x = pick(Machine.L(second = 1, first = 43)))
EOF
  unset -f mk
  rm -rf "$tmp"
}

# #1143 — TOOL-11 / Manifest §3.2: with no `output` the artifact is named after the manifest binding, with
# the kind's affix; the test artifact is `<binding>.test` for every kind (Tooling §4.1). It was `a.out`.
# The whole directory listing is compared, so an artifact left under the old name cannot hide.
run_default_output_name() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/src"
  printf 'pub answer := fn() -> u64 { return 42 }\nmain := fn() -> u64 { return answer() }\n@test("answers") fn() { if answer() != 42 { panic("no") } }\n' >"$tmp/src/main.al"
  while IFS='|' read -r binding targets built; do
    printf '%s Package(version = "0.1.0"%s)\n' "$binding" "$targets" >"$tmp/package.al"
    rm -rf "$tmp/target"
    (cd "$tmp" && "$CC" build --quiet) >"$tmp/out" 2>"$tmp/err"; rc=$?
    got=$(cd "$tmp/target/debug" 2>/dev/null && ls | grep -vE '\.s$|\.o\.s$' | grep -vxF "$built.o" | tr '\n' ' ')
    (cd "$tmp" && "$CC" test) >"$tmp/tout" 2>"$tmp/terr"; trc=$?
    want_test="${binding%% *}.test"
    case $targets in *output*) want_test="$built.test" ;; esac
    if [ "$rc" = 0 ] && [ "$got" = "$built " ] && [ "$trc" = 0 ] && [ -x "$tmp/target/debug/$want_test" ] \
      && grep -qx 'test answers: ok' "$tmp/tout"; then
      echo "ok   default_output: [$binding Package(…$targets)] builds $built, tests $want_test"
    else
      echo "FAIL default_output: [$binding$targets] rc=$rc files=[$got] want [$built]; test rc=$trc $(ls "$tmp/target/debug" 2>/dev/null | tr '\n' ' ') $(cat "$tmp/err" "$tmp/terr")"; fail=1
    fi
  done <<'EOF'
app :=||app
consumer  :=||consumer
app :=|, targets = [Target()]|app
app :=|, targets = [Target(kind = Kind.static_lib)]|libapp.a
app :=|, targets = [Target(kind = Kind.shared_lib)]|libapp.so
app :=|, targets = [Target(kind = Kind.object)]|app.o
app :=|, targets = [Target(output = "named.bin")]|named.bin
EOF
  # `run` of a library links its entry into a temporary file: the library's own name keeps the library, so
  # the next `build` archives into it and not into an executable.
  for row in "static_lib libapp.a" "object app.o"; do
    printf 'app := Package(version = "0.1.0", targets = [Target(kind = Kind.%s)])\n' "${row%% *}" >"$tmp/package.al"
    rm -rf "$tmp/target"
    (cd "$tmp" && "$CC" run) >"$tmp/out" 2>"$tmp/err"; ran=$?
    left=$(ls "$tmp/target/debug" 2>/dev/null | tr '\n' ' ')
    (cd "$tmp" && "$CC" build --quiet) >"$tmp/out" 2>>"$tmp/err"; rc=$?
    if [ "$ran" = 42 ] && [ -z "$left" ] && [ "$rc" = 0 ] && [ -e "$tmp/target/debug/${row#* }" ]; then
      echo "ok   default_output: run of a ${row%% *} leaves ${row#* } to build"
    else
      echo "FAIL default_output: run of a ${row%% *} rc=$ran left=[$left] build rc=$rc $(cat "$tmp/err")"; fail=1
    fi
  done
  rm -rf "$tmp"
}

# #1147 — Tooling §2.2: `Kind.source` merges its sources into the consumer. `check` and `test` accept it,
# `build`/`run` have no artifact and point at `check`, and a consumer with a path dependency on it runs.
run_source_dependency() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/lib/src" "$tmp/use/src"
  printf 'lib := Package(version = "0.1.0", targets = [Target(kind = Kind.source)])\n' >"$tmp/lib/package.al"
  printf 'pub answer := fn() -> u64 { return 42 }\n@test("answers") fn() { if answer() != 42 { panic("no") } }\n' >"$tmp/lib/src/api.al"
  printf 'use := Package(version = "0.1.0", dependencies = [Dependency(name = "lib", source = DepSource.Path("../lib"))])\n' >"$tmp/use/package.al"
  printf 'main := fn() -> u64 { return lib::api::answer() }\n' >"$tmp/use/src/main.al"
  (cd "$tmp/lib" && "$CC" check) >"$tmp/out" 2>"$tmp/err"; rc=$?
  (cd "$tmp/lib" && "$CC" test) >"$tmp/tout" 2>"$tmp/terr"; trc=$?
  if [ "$rc" = 0 ] && [ ! -s "$tmp/err" ] && [ "$trc" = 0 ] && grep -qx 'test answers: ok' "$tmp/tout"; then
    echo "ok   source_dependency: a source package checks and runs its tests"
  else
    echo "FAIL source_dependency: check rc=$rc $(cat "$tmp/err") test rc=$trc $(cat "$tmp/tout" "$tmp/terr")"; fail=1
  fi
  rm -rf "$tmp/lib/target"
  for cmd in build run; do
    (cd "$tmp/lib" && "$CC" "$cmd") >"$tmp/out" 2>"$tmp/err"; rc=$?
    if [ "$rc" = 40 ] && [ ! -e "$tmp/lib/target" ] && grep -qF 'has no artifact to build or run; use `alatyr check`' "$tmp/err"; then
      echo "ok   source_dependency: $cmd points at check, status 40"
    else
      echo "FAIL source_dependency: $cmd rc=$rc want 40: $(cat "$tmp/err")"; fail=1
    fi
  done
  # Manifest §3.2: a source package has no artifact, so an `output` names nothing.
  cp "$tmp/lib/package.al" "$tmp/lib.manifest"
  printf 'lib := Package(version = "0.1.0", targets = [Target(kind = Kind.source, output = "x")])\n' >"$tmp/lib/package.al"
  for cmd in check test build; do
    (cd "$tmp/lib" && "$CC" "$cmd") >"$tmp/out" 2>"$tmp/err"; rc=$?
    if [ "$rc" != 0 ] && [ ! -e "$tmp/lib/target" ] && grep -qF 'config: Target.output names no artifact: Target.kind = Kind.source has none at line 1' "$tmp/err"; then
      echo "ok   source_dependency: $cmd refuses an output under Kind.source"
    else
      echo "FAIL source_dependency: $cmd with an output rc=$rc: $(cat "$tmp/err")"; fail=1
    fi
  done
  cp "$tmp/lib.manifest" "$tmp/lib/package.al"
  (cd "$tmp/use" && "$CC" build --quiet) >"$tmp/out" 2>"$tmp/err"; rc=$?
  "$tmp/use/target/debug/use" >/dev/null 2>&1; got=$?
  (cd "$tmp/use" && "$CC" run) >/dev/null 2>"$tmp/rerr"; ran=$?
  if [ "$rc" = 0 ] && [ "$got" = 42 ] && [ "$ran" = 42 ] && [ ! -e "$tmp/lib/target" ]; then
    echo "ok   source_dependency: a consumer builds and runs, and the library leaves no artifact"
  else
    echo "FAIL source_dependency: consumer build rc=$rc exit=$got run=$ran $(cat "$tmp/err" "$tmp/rerr")"; fail=1
  fi
  rm -rf "$tmp"
}

# The same rule for a BARE FILE-LIST `test`, which has no manifest and therefore the default entry
# `_start`: the program declares it, the runner supplies its own, and only the runner's is linked.
run_test_entry_file() { # fixture stem, report substring
  f="$ROOT/test/$1.al"
  [ -f "$f" ] || { echo "FAIL test_entry($1): no $f"; fail=1; return; }
  report=$("$CC" test "$f" 2>&1); got=$?
  if [ "$got" = 0 ] && case "$report" in *"test $2: ok"*) true ;; *) false ;; esac; then
    echo "ok   test_entry($1): single-file program with its own entry tests green"
  else
    echo "FAIL test_entry($1): rc=$got output=$report"; fail=1
  fi
}

# TOOL-10 — a manifest-less `run` may use /tmp, but it must remove the executable and every
# intermediate it created before returning. Exercise both the ordinary single-object path and the
# opt-in split path.
#
# Asserted on the invocation's OWN files, not on a before/after snapshot of every `.alatyr-run-*`
# in /tmp. The snapshot form false-failed whenever a second gate ran concurrently — and worse, it
# could also PASS while leaking, if the other gate happened to remove a file in the same window.
# `cli.al` names the artifact `/tmp/.alatyr-run-<pid>` from the compiler's own getpid, and the
# derived `.s`/`.o` carry the same suffix, so the exact file set is knowable: run the compiler via
# `exec` inside the backgrounded subshell, which makes `$!` the compiler's own pid rather than a
# shell wrapper's, and require nothing bearing that suffix to survive. Independent of what any
# other process is doing in /tmp, and it names the leaked file instead of just reporting a delta.
run_manifestless_cleanup() {
  tmp=$(mktemp -d)
  cp "$ROOT/test/smoke.al" "$tmp/main.al"
  for split in off on; do
    if [ "$split" = on ]; then
      ( cd "$tmp"; export ALATYR_OSPLIT=1; exec "$CC" run main.al ) >/dev/null 2>&1 &
    else
      ( cd "$tmp"; exec "$CC" run main.al ) >/dev/null 2>&1 &
    fi
    pid=$!
    wait "$pid"; got=$?
    left=$(find /tmp -maxdepth 1 -name ".alatyr-run-$pid*" 2>/dev/null | sort | tr '\n' ' ')
    if [ "$got" != 42 ]; then
      echo "FAIL manifestless_cleanup($split): rc=$got, want 42"; fail=1
    elif [ -n "$left" ]; then
      echo "FAIL manifestless_cleanup($split): run leaked its own artifacts: $left"; fail=1
    else
      echo "ok   manifestless_cleanup($split): run removed its temporary artifact set"
    fi
  done
  rm -rf "$tmp"
}

# MODULE-GLOBAL-REF (Modules §3, Memory §2.2) — a module-level global reference that this module
# may NOT address must be a LOCATED REJECT, never a fresh frame local. The pre-fix emitter turned a
# cross-module READ into `movq -8(%rbp), %rax` (an uninitialised slot, silently 0), a cross-module
# WRITE into a frame store that smashed the stack (SIGSEGV), and the qualified `mod::G = v` into a
# silent no-op. Every case below is package-shaped (it needs two modules), so it lives here rather
# than in the single-file `build_reject` table.
run_pkg_check_build_located() { # package dir, source line, naming module, optional diagnostic needle
  d="$1"; line="$2"; module="$3"; needle="${4:-}"
  p="$ROOT/test/package/$d"
  [ -f "$p/package.al" ] || { echo "FAIL pkg_check_build_located($d): no $p/package.al"; fail=1; return; }
  if [ -n "$needle" ] && grep -R --include='*.al' -qF -- "$needle" "$p/src"; then
    echo "FAIL pkg_check_build_located($d): diagnostic needle appears in fixture source"; fail=1; return
  fi
  if [ -n "$needle" ]; then
    want="alatyr: check: $needle at line $line in $module"
  else
    want="alatyr: check: invalid at line $line in $module"
  fi
  rm -rf "$p/target"
  check_out=$( (cd "$p" && "$CC" check package.al) 2>&1 ); check_rc=$?
  rm -rf "$p/target"
  build_out=$( (cd "$p" && "$CC" build package.al) 2>&1 ); build_rc=$?
  rm -rf "$p/target"
  if [ "$check_rc" != 1 ] || [ "$build_rc" != 1 ]; then
    echo "FAIL pkg_check_build_located($d): check rc=$check_rc build rc=$build_rc, want 1/1"; fail=1
  elif [ "$check_out" != "$build_out" ]; then
    echo "FAIL pkg_check_build_located($d): check/build diagnostics differ"; fail=1
  elif [ "$check_out" != "$want" ]; then
    echo "FAIL pkg_check_build_located($d): got '$check_out', want '$want'"; fail=1
  else
    echo "ok   pkg_check_build_located($d): check/build rc 1, $want"
  fi
}

# Issue #656 / Control Flow §5.1 + Modules §1 — the two-module CONTROL, stated by the issue as its
# own acceptance test: two module sets that are byte-identical apart from the file NAME the enum's
# module sorts under must report the SAME verdict. Two independent `run_pkg_check_build_located`
# rows would not prove that: each only compares one package against a line number this file hands
# it, so a pair that agreed by accident, or a pair whose diagnostics differed in any other byte,
# would still pass twice. This helper compares the four streams to ONE expected line and to each
# other, and it first proves the premise — that the two consuming modules really are byte-identical
# and the two enum modules really are byte-identical — because a "same verdict" claim over two
# different programs is not a claim about module order at all.
run_issue656_module_order_pair() {
  local first="$ROOT/test/package/issue656_ptr_enum_module_first"
  local last="$ROOT/test/package/issue656_ptr_enum_module_last"
  local want="alatyr: check: type mismatch at line 2 in main"
  local p cmd out rc prev
  if ! cmp -s "$first/src/main.al" "$last/src/main.al"; then
    echo "FAIL issue656_module_order_pair: the two consuming modules are not byte-identical"; fail=1; return
  fi
  if ! cmp -s "$first/src/aenum.al" "$last/src/zenum.al"; then
    echo "FAIL issue656_module_order_pair: the two enum modules are not byte-identical"; fail=1; return
  fi
  if grep -R --include='*.al' -qF -- "type mismatch" "$first/src" "$last/src"; then
    echo "FAIL issue656_module_order_pair: diagnostic needle appears in fixture source"; fail=1; return
  fi
  prev=""
  for p in "$first" "$last"; do
    for cmd in check build; do
      rm -rf "$p/target"
      out=$( (cd "$p" && "$CC" "$cmd" package.al) 2>&1 ); rc=$?
      rm -rf "$p/target"
      if [ "$rc" != 1 ]; then
        echo "FAIL issue656_module_order_pair: $(basename "$p") $cmd rc=$rc, want 1"; fail=1; return
      fi
      if [ "$out" != "$want" ]; then
        echo "FAIL issue656_module_order_pair: $(basename "$p") $cmd got '$out', want '$want'"; fail=1; return
      fi
      if [ -n "$prev" ] && [ "$out" != "$prev" ]; then
        echo "FAIL issue656_module_order_pair: $(basename "$p") $cmd disagrees with the previous stream"; fail=1; return
      fi
      prev="$out"
    done
  done
  echo "ok   issue656_module_order_pair: both module orders, check and build, rc 1 and $want"
}

# The positive half: a package whose cross-module global references ARE legal must build, link and
# exit with its own expected value (read from the fixture, not assumed to be 42), through `run` and
# through the built artifact alike. `want_sym` (optional) is a `.data` label that must be present,
# proving the reference was addressed by the MOD-6 mangled symbol and not by a frame slot.
run_pkg_exit() { # package dir, artifact stem, want-exit, [want symbol ...]
  d="$1"; outnm="$2"; want="$3"; shift 3
  p="$ROOT/test/package/$d"
  [ -f "$p/package.al" ] || { echo "FAIL pkg_exit($d): no $p/package.al"; fail=1; return; }
  rm -rf "$p/target"
  (cd "$p" && "$CC" check package.al) >/dev/null 2>&1; got=$?
  if [ "$got" = 0 ]; then echo "ok   pkg_exit($d): check 0"; else echo "FAIL pkg_exit($d): check rc $got want 0"; fail=1; fi
  (cd "$p" && "$CC" run package.al) >/dev/null 2>&1; got=$?
  if [ "$got" = "$want" ]; then echo "ok   pkg_exit($d): run $want"; else echo "FAIL pkg_exit($d): run rc $got want $want"; fail=1; fi
  (cd "$p" && "$CC" build package.al) >/dev/null 2>&1
  exe="$p/target/debug/$outnm"
  if [ -x "$exe" ]; then
    "$exe" >/dev/null 2>&1; got=$?
    if [ "$got" = "$want" ]; then echo "ok   pkg_exit($d): artifact $want"; else echo "FAIL pkg_exit($d): artifact rc $got want $want"; fail=1; fi
    syms=$(nm "$exe")
    for sym in "$@"; do
      if printf '%s\n' "$syms" | grep -qE " $sym\$"; then
        echo "ok   pkg_exit($d): symbol $sym"
      else
        echo "FAIL pkg_exit($d): symbol $sym missing"; fail=1
      fi
    done
  else
    echo "FAIL pkg_exit($d): build produced no artifact at target/debug/$outnm"; fail=1
  fi
  rm -rf "$p/target"
}

# Tooling §4 / Manifest §3.2 — a manifest-less executable with no entry declaration is a Codegen
# reject, not an assembler/linker failure or a successful emit-to-stdout. Keep this fixture dynamic:
# it is a CLI regression, not another corpus row. `check` and raw IR inspection remain semantic-only;
# valid `main` and an explicit `_start` retain their existing executable behavior.
run_missing_entry_diag() {
  local tmp missing out err rc verb
  tmp=$(mktemp -d)
  missing="$tmp/missing.al"
  out=$(mktemp)
  err=$(mktemp)
  printf '## no entry declaration\nvalue := fn() -> u64 { return 7 }\n' >"$missing"

  (cd "$tmp" && "$CC" check missing.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 0 ] && [ ! -s "$out" ] && [ ! -s "$err" ] && [ ! -e "$tmp/target" ]; then
    echo "ok   missing_entry_diag: check is semantic-only and leaves no artifact"
  else
    echo "FAIL missing_entry_diag: check rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"; fail=1
  fi

  for verb in build run; do
    rm -rf "$tmp/target"
    (cd "$tmp" && "$CC" "$verb" missing.al) >"$out" 2>"$err"; rc=$?
    if [ "$rc" = 1 ] && [ ! -s "$out" ] \
      && grep -qF 'codegen: package entry does not resolve to a declaration at line 1 in missing' "$err" \
      && [ ! -e "$tmp/target" ]; then
      echo "ok   missing_entry_diag: $verb fails located Codegen before artifacts"
    else
      echo "FAIL missing_entry_diag: $verb rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"; fail=1
    fi
  done

  for verb in wat aarch64 riscv64; do
    (cd "$tmp" && "$CC" "$verb" missing.al) >"$out" 2>"$err"; rc=$?
    if [ "$rc" = 1 ] && [ ! -s "$out" ] \
      && grep -qF 'codegen: package entry does not resolve to a declaration at line 1 in missing' "$err"; then
      echo "ok   missing_entry_diag: $verb refuses before emitting output"
    else
      echo "FAIL missing_entry_diag: $verb rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"; fail=1
    fi
  done

  : >"$tmp/empty_root.al"
  for verb in build run wat aarch64 riscv64; do
    rm -rf "$tmp/target"
    (cd "$tmp" && "$CC" "$verb" empty_root.al) >"$out" 2>"$err"; rc=$?
    if [ "$rc" = 1 ] && [ ! -s "$out" ] \
      && grep -qF 'codegen: package entry does not resolve to a declaration at line 1 in empty_root' "$err" \
      && [ ! -e "$tmp/target" ]; then
      echo "ok   missing_entry_diag: $verb locates an empty root at line 1"
    else
      echo "FAIL missing_entry_diag: empty root $verb rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"; fail=1
    fi
  done

  printf 'value := fn() -> u64 { return 7 }\n' >"$tmp/other.al"
  (cd "$tmp" && "$CC" build empty_root.al other.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 1 ] && [ ! -s "$out" ] \
    && grep -qF 'codegen: package entry does not resolve to a declaration at line 1 in empty_root' "$err" \
    && [ ! -e "$tmp/target" ]; then
    echo "ok   missing_entry_diag: an empty root keeps its location before a following module"
  else
    echo "FAIL missing_entry_diag: empty root with following module rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"; fail=1
  fi

  : >"$tmp/empty_other.al"
  (cd "$tmp" && "$CC" build empty_root.al empty_other.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 1 ] && [ ! -s "$out" ] \
    && grep -qF 'codegen: package entry does not resolve to a declaration at line 1 in empty_root' "$err" \
    && ! grep -qF 'in empty_other' "$err" && [ ! -e "$tmp/target" ]; then
    echo "ok   missing_entry_diag: two empty files keep the selected root location"
  else
    echo "FAIL missing_entry_diag: two empty files rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"; fail=1
  fi

  printf 'E := enum { Zero, One }\n_start := fn() -> u64 {\n  mut x : u64 = 5\n  comptime v : E = E.One\n  comptime if v == E.One { x = 30 } else { x = 70 }\n  return x\n}\n' >"$tmp/bad.al"
  (cd "$tmp" && "$CC" build empty_root.al bad.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 1 ] && [ ! -s "$out" ] \
    && grep -qF 'at line 5 in bad' "$err" \
    && ! grep -qF 'in empty_root' "$err"; then
    echo "ok   missing_entry_diag: a non-empty module owns its Codegen diagnostic beside an empty file"
  else
    echo "FAIL missing_entry_diag: non-empty module beside empty root rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"; fail=1
  fi

  (cd "$tmp" && "$CC" ir missing.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 0 ] && [ -s "$out" ]; then
    echo "ok   missing_entry_diag: raw IR inspection remains available"
  else
    echo "FAIL missing_entry_diag: ir rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"; fail=1
  fi

  printf 'main := fn() -> u64 { return 42 }\n' >"$tmp/main.al"
  (cd "$tmp" && "$CC" run main.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 42 ]; then
    echo "ok   missing_entry_diag: declared main control runs 42"
  else
    echo "FAIL missing_entry_diag: main control rc=$rc stderr=$(cat "$err")"; fail=1
  fi
  for verb in wat aarch64 riscv64; do
    (cd "$tmp" && "$CC" "$verb" main.al) >"$out" 2>"$err"; rc=$?
    if [ "$rc" = 0 ] && [ -s "$out" ]; then
      echo "ok   missing_entry_diag: $verb main control still emits"
    else
      echo "FAIL missing_entry_diag: $verb main control rc=$rc stderr=$(cat "$err")"; fail=1
    fi
  done

  printf '_start := fn() { exit(42) }\n' >"$tmp/start.al"
  (cd "$tmp" && "$CC" run start.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 42 ]; then
    echo "ok   missing_entry_diag: explicit _start control runs 42"
  else
    echo "FAIL missing_entry_diag: _start control rc=$rc stderr=$(cat "$err")"; fail=1
  fi

  rm -rf "$tmp"
  rm -f "$out" "$err"
}

# Package/root controls for the same missing-entry check. These are dynamic fixtures: they prove
# that the conservative predicate does not reject the root-single-file and src/main.al forms, and
# that exact exports are honoured and bodyless imports are not mistaken for absent declarations.
run_missing_entry_package_controls() {
  local tmp out err rc root multi missing explicit want_line
  tmp=$(mktemp -d)
  out=$(mktemp)
  err=$(mktemp)
  root="$tmp/root"
  multi="$tmp/multi"
  missing="$tmp/missing"
  explicit="$tmp/explicit"
  mkdir -p "$root" "$multi/src" "$missing/src" "$explicit/src"

  cat >"$root/package.al" <<'EOF'
app := Package(
  version = "0.1.0", target_dir = "target",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu,
    container = Container.elf, entry = "_start", output = "root-main")],
)
main := fn() -> u64 { return 42 }
EOF
  (cd "$root" && "$CC" run package.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 42 ] && [ ! -s "$out" ] && [ ! -s "$err" ]; then
    echo "ok   missing_entry_diag: single-file root main control runs 42"
  else
    echo "FAIL missing_entry_diag: root main rc=$rc stderr=$(cat "$err")"; fail=1
  fi

  cat >"$multi/package.al" <<'EOF'
app := Package(
  version = "0.1.0", source_dir = "src", target_dir = "target",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu,
    container = Container.elf, entry = "_start", output = "multi-main")],
)
EOF
  printf 'main := fn() -> u64 { return 42 }\n' >"$multi/src/main.al"
  printf 'pub unused := fn() -> u64 { return 7 }\n' >"$multi/src/helper.al"
  (cd "$multi" && "$CC" run package.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 42 ] && [ ! -s "$out" ] && [ ! -s "$err" ]; then
    echo "ok   missing_entry_diag: multi-module src/main.al control runs 42"
  else
    echo "FAIL missing_entry_diag: src/main.al rc=$rc stderr=$(cat "$err")"; fail=1
  fi

  cat >"$missing/package.al" <<'EOF'
app := Package(
  version = "0.1.0", source_dir = "src", target_dir = "target",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu,
    container = Container.elf, output = "missing-entry")],
)
EOF
  printf 'value := fn() -> u64 { return 7 }\n' >"$missing/src/other.al"
  rm -rf "$missing/target"
  (cd "$missing" && "$CC" build package.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 1 ] && [ ! -s "$out" ] \
    && grep -qF 'codegen: package entry does not resolve to a declaration at line 1 in package' "$err" \
    && [ ! -e "$missing/target" ]; then
    echo "ok   missing_entry_diag: package without an entry rejects at the root source"
  else
    echo "FAIL missing_entry_diag: package missing entry rc=$rc stderr=$(cat "$err")"; fail=1
  fi

  cat >"$explicit/package.al" <<'EOF'
app := Package(
  version = "0.1.0", source_dir = "src", target_dir = "target",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu,
    container = Container.elf, entry = "_start", output = "explicit-missing")],
)
EOF
  printf 'value := fn() -> u64 { return 7 }\n' >"$explicit/src/other.al"
  want_line=$(grep -n 'entry = "_start"' "$explicit/package.al" | cut -d: -f1)
  rm -rf "$explicit/target"
  (cd "$explicit" && "$CC" build package.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 1 ] && [ ! -s "$out" ] \
    && grep -qF "codegen: package entry does not resolve to a declaration at line $want_line in package" "$err" \
    && [ ! -e "$explicit/target" ]; then
    echo "ok   missing_entry_diag: explicit _start rejects at the manifest entry span"
  else
    echo "FAIL missing_entry_diag: explicit missing entry rc=$rc want_line=$want_line stderr=$(cat "$err")"; fail=1
  fi

  # The span is the SELECTED Target's `entry` (Manifest §3.2): never another Target's, a comment's or a
  # string's, wherever `name` stands in the record. A Target that writes none has no field to point at.
  local many="$tmp/many" many_case many_entry many_line many_msg
  mkdir -p "$many/src"
  printf 'pub start := fn() { exit(42) }\n' >"$many/src/boot.al"
  for many_case in default omitted path; do
    many_msg='codegen: package entry does not resolve to a declaration'
    case "$many_case" in
      default) many_entry='entry = "_start",' many_line=8 ;;
      omitted) many_entry='## entry = "_start"' many_line=1 ;;
      path) many_entry='entry = "boot::nope",' many_line=8
        many_msg='codegen: package entry does not resolve to exactly one package declaration' ;;
    esac
    cat >"$many/package.al" <<EOF
app := Package(
  version = "0.1.0", source_dir = "src", target_dir = "target",
  targets = [
    Target(name = "a", arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf,
      entry = "boot::start", output = "a"),
    Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf,
      ## Target(name = "b", entry = "decoy")
      $many_entry
      name = "b", output = "b")],
)
EOF
    rm -rf "$many/target"
    (cd "$many" && "$CC" build --target b package.al) >"$out" 2>"$err"; rc=$?
    if [ "$rc" = 1 ] && [ ! -s "$out" ] && grep -qF "$many_msg at line $many_line in package" "$err"; then
      echo "ok   missing_entry_diag: --target b ($many_case entry) is located in its own record"
    else
      echo "FAIL missing_entry_diag: --target b ($many_case entry) rc=$rc want_line=$many_line stderr=$(cat "$err")"; fail=1
    fi
  done
  (cd "$many" && "$CC" run --target a package.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 42 ]; then
    echo "ok   missing_entry_diag: --target a beside a bad --target b runs 42"
  else
    echo "FAIL missing_entry_diag: --target a control rc=$rc stderr=$(cat "$err")"; fail=1
  fi

  # The GAS dump of a package owes a default entry only when its Target does: one with its own `entry`,
  # or of a library kind, is still dumped; one that needs the default and has none is refused.
  local dump_case dump_fields dump_rc
  for dump_case in own_entry library missing; do
    case "$dump_case" in
      own_entry) dump_fields='entry = "boot::start",' dump_rc=0 ;;
      library) dump_fields='kind = Kind.static_lib,' dump_rc=0 ;;
      missing) dump_fields='' dump_rc=1 ;;
    esac
    cat >"$many/package.al" <<EOF
app := Package(
  version = "0.1.0", source_dir = "src", target_dir = "target",
  targets = [Target(name = "a", arch = Arch.x86_64, os = Os.linux, env = Env.gnu,
    container = Container.elf, $dump_fields output = "a")],
)
EOF
    (cd "$many" && "$CC" package.al) >"$out" 2>"$err"; rc=$?
    if [ "$rc" = "$dump_rc" ] && { [ "$rc" = 0 ] && [ -s "$out" ] && [ ! -s "$err" ] ||
      { [ "$rc" = 1 ] && grep -qF 'codegen: package entry does not resolve to a declaration' "$err"; }; }; then
      echo "ok   missing_entry_diag: the GAS dump of a package ($dump_case) answers $dump_rc"
    else
      echo "FAIL missing_entry_diag: GAS dump ($dump_case) rc=$rc want=$dump_rc stderr=$(cat "$err")"; fail=1
    fi
  done

  printf '@export("_start") program_start := fn() { exit(42) }\n' >"$tmp/export_start.al"
  (cd "$tmp" && "$CC" run export_start.al) >"$out" 2>"$err"; rc=$?
  if [ "$rc" = 42 ]; then
    echo "ok   missing_entry_diag: exact-export _start control runs 42"
  else
    echo "FAIL missing_entry_diag: exact-export _start rc=$rc stderr=$(cat "$err")"; fail=1
  fi

  # These declarations exist even when their selected entry form is invalid. Pin the existing
  # downstream result as well as the absence of the missing-declaration diagnostic; entry ABI and
  # startup validity are residual scope, not a reason to call the path absent.
  local present_name present_source want_rc want_err want_sym verb active
  for present_name in extern_main extern_start syscall_main value_main; do
    want_sym=
    case "$present_name" in
      extern_main)
        present_source='main := @extern @abi(c) fn() -> u64'
        want_rc=14
        want_err='undefined reference to'
        want_sym='extern_main__main'
        ;;
      extern_start)
        present_source='_start := @extern @abi(c) fn()'
        want_rc=0
        want_err='cannot find entry symbol _start'
        ;;
      syscall_main)
        present_source='main := @abi(syscall) fn() -> u64'
        want_rc=14
        want_err='undefined reference to'
        want_sym='syscall_main__main'
        ;;
      value_main)
        present_source='main := 42'
        want_rc=14
        want_err='undefined reference to'
        want_sym='value_main__main'
        ;;
    esac
    printf '%s\n' "$present_source" >"$tmp/$present_name.al"
    rm -rf "$tmp/target"
    (cd "$tmp" && "$CC" build "$present_name.al") >"$out" 2>"$err"; rc=$?
    if [ "$rc" = "$want_rc" ] && [ ! -s "$out" ] \
      && grep -qF "$want_err" "$err" \
      && { [ -z "$want_sym" ] || grep -qF "$want_sym" "$err"; } \
      && ! grep -qF 'package entry does not resolve to a declaration' "$err"; then
      echo "ok   missing_entry_diag: $present_name retains its existing build result"
    else
      echo "FAIL missing_entry_diag: $present_name build rc=$rc want=$want_rc stderr=$(cat "$err")"; fail=1
    fi
    for verb in wat aarch64 riscv64; do
      (cd "$tmp" && "$CC" "$verb" "$present_name.al") >"$out" 2>"$err"; rc=$?
      if [ "$rc" = 0 ] && [ -s "$out" ] && [ ! -s "$err" ] \
        && ! grep -qF 'package entry does not resolve to a declaration' "$err"; then
        echo "ok   missing_entry_diag: $present_name $verb keeps its existing emission"
      else
        echo "FAIL missing_entry_diag: $present_name $verb rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"; fail=1
      fi
    done
  done

  # Guard folding is target-specific. An active entry keeps the old result; a false-guarded entry
  # is absent on that target and must take the located Codegen missing-entry path instead. Direct
  # WAT has no Machine variant, so even its `target.os == Os.linux` comparison is false (TOOL-27).
  local guard_name active
  for guard_name in guard_x86 guard_aarch64 guard_os_windows guard_os_linux guard_start_windows; do
    case "$guard_name" in
      guard_x86)
        printf 'main := fn() -> u64 when target.arch == Arch.x86_64 { return 42 }\n' >"$tmp/$guard_name.al"
        ;;
      guard_aarch64)
        printf 'main := fn() -> u64 when target.arch == Arch.aarch64 { return 42 }\n' >"$tmp/$guard_name.al"
        ;;
      guard_os_windows)
        printf 'main := fn() -> u64 when target.os == Os.windows { return 42 }\n' >"$tmp/$guard_name.al"
        ;;
      guard_os_linux)
        printf 'main := fn() -> u64 when target.os == Os.linux { return 42 }\n' >"$tmp/$guard_name.al"
        ;;
      guard_start_windows)
        printf '_start := fn() -> u64 when target.os == Os.windows { return 42 }\n' >"$tmp/$guard_name.al"
        ;;
    esac
    for verb in build wat aarch64 riscv64; do
      active=0
      if [ "$guard_name" = guard_x86 ] && [ "$verb" = build ]; then active=1; fi
      if [ "$guard_name" = guard_aarch64 ] && [ "$verb" = aarch64 ]; then active=1; fi
      if [ "$guard_name" = guard_os_linux ] && [ "$verb" != wat ]; then active=1; fi
      rm -rf "$tmp/target"
      (cd "$tmp" && "$CC" "$verb" "$guard_name.al") >"$out" 2>"$err"; rc=$?
      if [ "$active" = 1 ] && [ "$verb" = build ] && [ "$rc" = 0 ] && [ ! -s "$out" ] && [ ! -s "$err" ]; then
        echo "ok   missing_entry_diag: $guard_name $verb keeps the active entry"
      elif [ "$active" = 1 ] && [ "$verb" != build ] && [ "$rc" = 0 ] && [ -s "$out" ] && [ ! -s "$err" ]; then
        echo "ok   missing_entry_diag: $guard_name $verb keeps the active entry"
      elif [ "$active" = 0 ] && [ "$rc" = 1 ] && [ ! -s "$out" ] \
        && { [ "$verb" != build ] || [ ! -e "$tmp/target" ]; } \
        && grep -qF "codegen: package entry does not resolve to a declaration at line 1 in $guard_name" "$err"; then
        echo "ok   missing_entry_diag: $guard_name $verb rejects the false-guarded entry"
      else
        echo "FAIL missing_entry_diag: $guard_name $verb active=$active rc=$rc stdout=$(cat "$out") stderr=$(cat "$err")"; fail=1
      fi
    done
  done

  # The wrapper and the check must agree on one entry. A false-guarded `_start` beside an active
  # `main` must not suppress the wrapper; a module named `main` without a `main` must not capture the
  # call from the root; `@export("main")` answers only where the x86 wrapper can call it.
  local agree="$tmp/agree" agree_case agree_files agree_want agree_at
  mkdir -p "$agree"
  printf '_start := fn() -> u64 when target.os == Os.windows { return 7 }\nmain := fn() -> u64 { return 42 }\n' >"$agree/guarded_start.al"
  printf '@export("_start") boot := fn() -> u64 when target.os == Os.windows { return 7 }\nmain := fn() -> u64 { return 42 }\n' >"$agree/guarded_export.al"
  printf 'main := fn() -> u64 { return 42 }\n' >"$agree/zroot.al"
  printf 'pub value := fn() -> u64 { return 7 }\n' >"$agree/main.al"
  printf 'pub value := fn() -> u64 { return 7 }\n' >"$agree/other.al"
  printf '@export("main") foo := fn() -> u64 { return 42 }\n' >"$agree/export_main.al"
  printf '@test("main") fn() { }\n' >"$agree/test_main.al"
  printf '@test("_start") fn() { }\n' >"$agree/test_start.al"
  printf 'main := fn() when target.os == Os.windows { }\nmain := fn() -> u64 when target.os == Os.linux { return 42 }\n' >"$agree/two_mains.al"
  mkdir -p "$agree/t" "$agree/v"
  printf '@test("main") fn() { }\n' >"$agree/t/main.al"
  printf 'pub main := 7\n' >"$agree/v/main.al"
  for agree_case in guarded_start guarded_export root_beside_main root_beside_other export_main_root export_main_lone main_module_only \
    test_main test_start root_beside_test_main root_beside_value_main two_mains; do
    agree_want=42 agree_at=
    case "$agree_case" in
      guarded_start) agree_files='guarded_start.al' ;;
      guarded_export) agree_files='guarded_export.al' ;;
      root_beside_main) agree_files='zroot.al main.al' ;;
      root_beside_other) agree_files='zroot.al other.al' ;;
      export_main_root) agree_files='export_main.al other.al' ;;
      export_main_lone) agree_files='export_main.al'; agree_want=1 agree_at=export_main ;;
      main_module_only) agree_files='other.al main.al'; agree_want=1 agree_at=other ;;
      test_main) agree_files='test_main.al'; agree_want=1 agree_at=test_main ;;
      test_start) agree_files='test_start.al'; agree_want=1 agree_at=test_start ;;
      root_beside_test_main) agree_files='zroot.al t/main.al' ;;
      root_beside_value_main) agree_files='zroot.al v/main.al' ;;
      two_mains) agree_files='two_mains.al' ;;
    esac
    # shellcheck disable=SC2086
    (cd "$agree" && "$CC" run $agree_files) >"$out" 2>"$err"; rc=$?
    if [ "$rc" = "$agree_want" ] && [ ! -s "$out" ] \
      && { { [ "$agree_want" = 42 ] && [ ! -s "$err" ]; } \
        || { [ "$agree_want" = 1 ] && grep -qxF "codegen: package entry does not resolve to a declaration at line 1 in $agree_at" "$err"; }; }; then
      echo "ok   missing_entry_diag: $agree_case run agrees on one entry ($rc)"
    else
      echo "FAIL missing_entry_diag: $agree_case run rc=$rc want=$agree_want stderr=$(cat "$err")"; fail=1
    fi
  done
  # The direct verbs compile one file, so these rows are lone files. `wat` calls `$main`, which an
  # export does not define; aarch64 and riscv64 emit the exported label.
  for agree_case in guarded_start export_main test_main test_start; do
    for verb in wat aarch64 riscv64; do
      agree_want=0
      case "$agree_case:$verb" in test_*|export_main:wat) agree_want=1 ;; esac
      (cd "$agree" && "$CC" "$verb" "$agree_case.al") >"$out" 2>"$err"; rc=$?
      if [ "$agree_want" = 0 ] && [ "$rc" = 0 ] && [ -s "$out" ] && [ ! -s "$err" ]; then
        echo "ok   missing_entry_diag: $agree_case $verb still emits its active main"
      elif [ "$agree_want" = 1 ] && [ "$rc" = 1 ] && [ ! -s "$out" ] \
        && grep -qF "codegen: package entry does not resolve to a declaration at line 1 in $agree_case" "$err"; then
        echo "ok   missing_entry_diag: $agree_case $verb has no entry the backend can call"
      else
        echo "FAIL missing_entry_diag: $agree_case $verb rc=$rc want=$agree_want stderr=$(cat "$err")"; fail=1
      fi
    done
  done

  rm -rf "$tmp"
  rm -f "$out" "$err"
}

# Tooling §4 / Modules §6.1, §6.3 — a package entry is a declaration path, not an arbitrary linker
# argument. The negative package must fail in the driver's Codegen pre-emission check (with no target
# directory and therefore no assembler/linker artifacts); `check` remains semantic-only. The positive
# package proves that the same qualified path resolves through an exact `@export` symbol and reaches
# the intended entry in both `run` and the retained build artifact.
run_tool12_entry_resolution() {
  local root="$ROOT/test/package/tool12_entry_resolution"
  local bad="$root/negative" good="$root/positive"
  local bad_out bad_rc good_out good_rc artifact_rc syms
  local custom scalar void scalar_run_rc scalar_build_rc void_run_rc void_build_rc scalar_syms void_syms
  local scalar_artifact_rc void_artifact_rc entry_syms
  local expw expw_run_rc expw_build_rc expw_artifact_rc expw_syms
  local scalar_entry void_entry expw_entry
  rm -rf "$bad/target" "$good/target"

  bad_out=$(cd "$bad" && "$CC" check package.al 2>&1); bad_rc=$?
  if [ "$bad_rc" = 0 ] && [ -z "$bad_out" ] && [ ! -e "$bad/target" ]; then
    echo "ok   tool12_entry_resolution: unresolved entry check is semantic-only and leaves no artifact"
  else
    echo "FAIL tool12_entry_resolution: check rc=$bad_rc out=$bad_out or target/ exists"; fail=1
  fi

  bad_out=$(cd "$bad" && "$CC" build package.al 2>&1); bad_rc=$?
  if [ "$bad_rc" = 1 ] \
    && printf '%s' "$bad_out" | grep -qF 'alatyr: build: codegen: package entry does not resolve to exactly one package declaration at line 11 in package' \
    && [ ! -e "$bad/target" ]; then
    echo "ok   tool12_entry_resolution: unresolved entry fails located Codegen before tools and artifacts"
  else
    echo "FAIL tool12_entry_resolution: build rc=$bad_rc out=$bad_out or target/ exists"; fail=1
  fi

  good_out=$(cd "$good" && "$CC" check package.al 2>&1); good_rc=$?
  if [ "$good_rc" = 0 ] && [ -z "$good_out" ] && [ ! -e "$good/target" ]; then
    echo "ok   tool12_entry_resolution: exact-export control check 0 with no artifact"
  else
    echo "FAIL tool12_entry_resolution: control check rc=$good_rc out=$good_out"; fail=1
  fi

  good_out=$(cd "$good" && "$CC" run package.al 2>&1); good_rc=$?
  if [ "$good_rc" = 42 ] && [ -z "$good_out" ]; then
    echo "ok   tool12_entry_resolution: exact-export control run 42"
  else
    echo "FAIL tool12_entry_resolution: control run rc=$good_rc out=$good_out"; fail=1
  fi

  rm -rf "$good/target"
  good_out=$(cd "$good" && "$CC" build package.al 2>&1); good_rc=$?
  artifact="$good/target/debug/tool12-entry-exact"
  if [ "$good_rc" = 0 ] && [ -x "$artifact" ]; then
    "$artifact" >/dev/null 2>&1; artifact_rc=$?
    syms=$(nm "$artifact" 2>/dev/null)
    entry_syms=$(elf_entry_symbols "$artifact")
    if [ "$artifact_rc" = 42 ] && printf '%s\n' "$syms" | grep -qE ' [Tt] tool12_exact_entry$' \
      && printf '%s\n' "$entry_syms" | grep -qx 'tool12_exact_entry'; then
      echo "ok   tool12_entry_resolution: built exact-export control runs 42 and is entered at the selected symbol"
    else
      echo "FAIL tool12_entry_resolution: artifact rc=$artifact_rc, exact export missing, or e_entry=[$entry_syms]"; fail=1
    fi
  else
    echo "FAIL tool12_entry_resolution: control build rc=$good_rc out=$good_out or artifact missing"; fail=1
  fi
  rm -rf "$bad/target" "$good/target"

  # ABI §3.3 — an ordinary custom raw entry is called by a generated process wrapper. Keep these
  # packages dynamic so the fixtures do not enter the corpus oracle: both an i32 result and a
  # procedure must terminate through the wrapper rather than return into the loader's initial stack.
  custom=$(mktemp -d)
  scalar="$custom/scalar"
  void="$custom/void"
  expw="$custom/expw"
  mkdir -p "$scalar/src" "$void/src" "$expw/src"
  cat >"$scalar/package.al" <<'EOF'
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
      entry = "main::boot",
      output = "tool12-entry-i32",
    ),
  ],
)
EOF
  cat >"$void/package.al" <<'EOF'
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
      entry = "main::boot",
      output = "tool12-entry-void",
    ),
  ],
)
EOF
  cat >"$expw/package.al" <<'EOF'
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
      entry = "boot::start",
      output = "tool12-entry-export",
    ),
  ],
)
EOF
  # Modules §6.3 — an exact `@export` is the second of the two spellings Tooling §2.2 derives from.
  # This entry RETURNS instead of calling `exit`, so without the generated contract the ordinary `ret`
  # unwinds into the loader's initial stack; the wrapper must own `tool12_wrapped_export` (what `ld -e`
  # receives) while the body keeps its §6.1 label, so an ordinary internal call still returns.
  cat >"$expw/src/boot.al" <<'EOF'
start := @export("tool12_wrapped_export") fn() -> i32 {
  return again()
}

again := fn() -> i32 {
  return 42
}
EOF
  cat >"$expw/src/main.al" <<'EOF'
main := fn() -> u64 {
  return 7
}
EOF
  cat >"$scalar/src/main.al" <<'EOF'
boot := fn() -> i32 {
  return helper()
}

helper := fn() -> i32 {
  return 42
}
EOF
  cat >"$void/src/main.al" <<'EOF'
boot := fn() {
  return
}
EOF

  (cd "$scalar" && "$CC" run package.al) >/dev/null 2>&1; scalar_run_rc=$?
  (cd "$scalar" && "$CC" build package.al) >/dev/null 2>&1; scalar_build_rc=$?
  (cd "$void" && "$CC" run package.al) >/dev/null 2>&1; void_run_rc=$?
  (cd "$void" && "$CC" build package.al) >/dev/null 2>&1; void_build_rc=$?
  (cd "$expw" && "$CC" run package.al) >/dev/null 2>&1; expw_run_rc=$?
  (cd "$expw" && "$CC" build package.al) >/dev/null 2>&1; expw_build_rc=$?
  scalar="$scalar/target/debug/tool12-entry-i32"
  void="$void/target/debug/tool12-entry-void"
  expw="$expw/target/debug/tool12-entry-export"
  scalar_syms=$(nm "$scalar" 2>/dev/null)
  void_syms=$(nm "$void" 2>/dev/null)
  expw_syms=$(nm "$expw" 2>/dev/null)
  scalar_entry=$(elf_entry_symbols "$scalar")
  void_entry=$(elf_entry_symbols "$void")
  expw_entry=$(elf_entry_symbols "$expw")
  "$scalar" >/dev/null 2>&1; artifact_rc=$?
  scalar_artifact_rc=$artifact_rc
  "$void" >/dev/null 2>&1; artifact_rc=$?
  void_artifact_rc=$artifact_rc
  "$expw" >/dev/null 2>&1; artifact_rc=$?
  expw_artifact_rc=$artifact_rc
  # Tooling §2.2 — with no exact `@export` the derived symbol IS the §6.1 spelling, so the generated
  # wrapper owns `main__boot`, `e_entry` resolves to it, and the wrapped body carries the reserved
  # `__alatyr_raw_entry_body` label. Assert the entry address, not merely the symbols' presence.
  if [ "$scalar_run_rc" = 42 ] && [ "$scalar_build_rc" = 0 ] \
    && [ "$scalar_artifact_rc" = 42 ] \
    && printf '%s\n' "$scalar_syms" | grep -qE ' [Tt] __alatyr_raw_entry_body$' \
    && printf '%s\n' "$scalar_syms" | grep -qE ' [Tt] main__boot$' \
    && printf '%s\n' "$scalar_entry" | grep -qx 'main__boot'; then
    echo "ok   tool12_entry_resolution: custom i32 entry is entered at main__boot and returns 42"
  else
    echo "FAIL tool12_entry_resolution: custom i32 entry run=$scalar_run_rc build=$scalar_build_rc artifact=$scalar_artifact_rc e_entry=[$scalar_entry]"; fail=1
  fi
  if [ "$void_run_rc" = 0 ] && [ "$void_build_rc" = 0 ] \
    && [ "$void_artifact_rc" = 0 ] \
    && printf '%s\n' "$void_syms" | grep -qE ' [Tt] __alatyr_raw_entry_body$' \
    && printf '%s\n' "$void_syms" | grep -qE ' [Tt] main__boot$' \
    && printf '%s\n' "$void_entry" | grep -qx 'main__boot'; then
    echo "ok   tool12_entry_resolution: custom void entry is entered at main__boot and returns 0"
  else
    echo "FAIL tool12_entry_resolution: custom void entry run=$void_run_rc build=$void_build_rc artifact=$void_artifact_rc e_entry=[$void_entry]"; fail=1
  fi
  # Tooling §2.2 second spelling — the exact `@export` is what `ld -e` receives, so `e_entry` must
  # resolve to `tool12_wrapped_export` and NOT to the §6.1 label the body keeps for internal calls.
  if [ "$expw_run_rc" = 42 ] && [ "$expw_build_rc" = 0 ] \
    && [ "$expw_artifact_rc" = 42 ] \
    && printf '%s\n' "$expw_syms" | grep -qE ' [Tt] tool12_wrapped_export$' \
    && printf '%s\n' "$expw_syms" | grep -qE ' [Tt] boot__start$' \
    && printf '%s\n' "$expw_entry" | grep -qx 'tool12_wrapped_export' \
    && ! printf '%s\n' "$expw_entry" | grep -qx 'boot__start'; then
    echo "ok   tool12_entry_resolution: wrapped exact-export entry is entered at tool12_wrapped_export and returns 42"
  else
    echo "FAIL tool12_entry_resolution: exported wrapped entry run=$expw_run_rc build=$expw_build_rc artifact=$expw_artifact_rc e_entry=[$expw_entry]"; fail=1
  fi
  rm -rf "$custom"
}

# TOOL-15 / MOD-14 — the package manifest's private Package handle is visible only to the
# consuming package.  Keep this registration package-shaped: check, run and build all go through
# the same manifest path, while the negative rows compare the exact Config/Semantic diagnostics on
# both front-end surfaces.  The dependency fixture deliberately uses `name = "d"` with no alias;
# the dependency's `d__math` module must not inherit the root package's `app` binding.
run_tool15_manifest_handle() {
  local root="$ROOT/test/package/tool15_manifest_handle"
  local vis="$root/visibility"
  local dep="$root/dependency"
  local pub="$root/pub"
  local collision="$root/collision"
  local check_out build_out want check_rc build_rc run_rc artifact_rc nm_out nm_rc

  for p in "$vis" "$dep" "$pub" "$collision"; do
    if [ ! -f "$p/package.al" ]; then
      echo "FAIL tool15_manifest_handle: no $p/package.al"
      fail=1
    fi
    rm -rf "$p/target"
  done

  # MOD-14 shape is part of the registration contract: the local namespace is the dependency name.
  if grep -qF 'Dependency(name = "d", source = DepSource.Path("../dependency_dep"))' "$dep/package.al" \
    && ! grep -qE 'Dependency\([^)]*alias[[:space:]]*=' "$dep/package.al" \
    && grep -qF 'app.version' "$root/dependency_dep/src/math.al"; then
    echo "ok   tool15_dependency_shape: name=d, no alias, dependency probes app"
  else
    echo "FAIL tool15_dependency_shape: expected name=d without alias and app probe"; fail=1
  fi

  # Positive package handle: check, manifest-driven run and build must agree on 5.  The artifact
  # symbol scan is deliberately broader than `T app`: no linker-visible app/app__ symbol is allowed.
  (cd "$vis" && "$CC" check package.al) >/dev/null 2>&1; check_rc=$?
  if [ "$check_rc" = 0 ]; then echo "ok   tool15_visibility: check rc 0"; else echo "FAIL tool15_visibility: check rc=$check_rc want 0"; fail=1; fi
  (cd "$vis" && "$CC" run package.al) >/dev/null 2>&1; run_rc=$?
  if [ "$run_rc" = 5 ]; then echo "ok   tool15_visibility: run rc 5"; else echo "FAIL tool15_visibility: run rc=$run_rc want 5"; fail=1; fi
  (cd "$vis" && "$CC" build package.al) >/dev/null 2>&1; build_rc=$?
  if [ "$build_rc" != 0 ]; then
    echo "FAIL tool15_visibility: build rc=$build_rc want 0"; fail=1
  else
    echo "ok   tool15_visibility: build rc 0"
  fi
  artifact="$vis/target/debug/tool15-manifest-visibility"
  if [ -x "$artifact" ]; then
    "$artifact" >/dev/null 2>&1; artifact_rc=$?
    if [ "$artifact_rc" = 5 ]; then echo "ok   tool15_visibility: artifact rc 5"; else echo "FAIL tool15_visibility: artifact rc=$artifact_rc want 5"; fail=1; fi
    nm_out=$(nm "$artifact" 2>&1); nm_rc=$?
    if [ "$nm_rc" = 0 ] && ! printf '%s\n' "$nm_out" | grep -qE '(^|[[:space:]])[A-Za-z][[:space:]]+app($|_)'; then
      echo "ok   tool15_visibility: no app linker symbol"
    else
      echo "FAIL tool15_visibility: app linker symbol present or nm failed"; fail=1
    fi
  else
    echo "FAIL tool15_visibility: no target/debug/tool15-manifest-visibility artifact"; fail=1
  fi
  rm -rf "$vis/target"

  # Dependency isolation: both commands must fail with the same located diagnostic from d__math.
  want='alatyr: check: invalid at line 1 in d__math'
  check_out=$(cd "$dep" && "$CC" check package.al 2>&1); check_rc=$?
  build_out=$(cd "$dep" && "$CC" build package.al 2>&1); build_rc=$?
  if [ "$check_rc" = 1 ] && [ "$build_rc" = 1 ] && [ "$check_out" = "$want" ] && [ "$build_out" = "$want" ]; then
    echo "ok   tool15_dependency: check/build rc 1, app unavailable in d__math"
  else
    echo "FAIL tool15_dependency: check rc=$check_rc build rc=$build_rc check='$check_out' build='$build_out'"; fail=1
  fi
  rm -rf "$dep/target"

  # A manifest Package handle is configuration and cannot be published.
  want='alatyr: config: manifest binding '\''app'\'' must be private; `pub` is not allowed on a Package handle in package.al'
  check_out=$(cd "$pub" && "$CC" check package.al 2>&1); check_rc=$?
  build_out=$(cd "$pub" && "$CC" build package.al 2>&1); build_rc=$?
  if [ "$check_rc" = 1 ] && [ "$build_rc" = 1 ] && [ "$check_out" = "$want" ] && [ "$build_out" = "$want" ]; then
    echo "ok   tool15_pub_handle: check/build Config reject"
  else
    echo "FAIL tool15_pub_handle: check rc=$check_rc build rc=$build_rc check='$check_out' build='$build_out'"; fail=1
  fi
  rm -rf "$pub/target"

  # A root child module cannot share the manifest binding's name.
  want='alatyr: check: semantic duplicate name: manifest declaration '\''mylib'\'' in package.al conflicts with child module src/mylib.al'
  check_out=$(cd "$collision" && "$CC" check package.al 2>&1); check_rc=$?
  build_out=$(cd "$collision" && "$CC" build package.al 2>&1); build_rc=$?
  if [ "$check_rc" = 1 ] && [ "$build_rc" = 1 ] && [ "$check_out" = "$want" ] && [ "$build_out" = "$want" ]; then
    echo "ok   tool15_collision: check/build Semantic reject"
  else
    echo "FAIL tool15_collision: check rc=$check_rc build rc=$build_rc check='$check_out' build='$build_out'"; fail=1
  fi
  rm -rf "$collision/target"
}

# Modules §3/§4 — the LIBRARY-mode symbol surface of a `pub` declaration, which `lower_attrs::decl_is_pub`
# gates. Build a static-lib package and pin the `nm` binding letter of each named symbol: an UPPERCASE
# letter is a global (linkable by a consumer), lowercase is local. Two spellings of `pub` used to read as
# non-`pub` and so emitted LOCAL symbols — `pub mut NAME` (the only spelling a mutable global has) and a
# declaration on the FIRST line of the FIRST module (the concatenated module buffer leaves no whitespace
# before its `pub`). Measured before the fix: `d api__COUNT`, and an EMPTY archive for the first-line case
# (a library's DCE roots are its `pub` fns, so the only public entry was not a root at all).
run_lib_symbols() { # package dir, archive stem, "LETTER symbol" ...
  d="$1"; stem="$2"; shift 2
  p="$ROOT/test/package/$d"
  [ -f "$p/package.al" ] || { echo "FAIL lib_symbols($d): no $p/package.al"; fail=1; return; }
  rm -rf "$p/target"
  (cd "$p" && "$CC" build package.al) >/dev/null 2>&1
  obj="$p/target/debug/$stem.o"
  if [ ! -f "$obj" ]; then
    echo "FAIL lib_symbols($d): build produced no object at target/debug/$stem.o"; fail=1; rm -rf "$p/target"; return
  fi
  syms=$(nm "$obj")
  for want in "$@"; do
    if printf '%s\n' "$syms" | grep -qE " $want\$"; then
      echo "ok   lib_symbols($d): $want"
    else
      echo "FAIL lib_symbols($d): want '$want', got: $(printf '%s\n' "$syms" | tr '\n' ' ')"; fail=1
    fi
  done
  rm -rf "$p/target"
}

# TOOL-14 — manifest selection is independent of the shell's current directory, and a bare file list
# is a complete synthesized package. Keep this focused block opt-in so the package gate can continue to
# run its broad historical matrix while the implementation lane iterates on the new CLI boundary.
run_tool14_manifest_selection() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/pkg/src/nested" "$tmp/bare" "$tmp/empty" "$tmp/explicit"
  cat > "$tmp/pkg/package.al" <<'EOF'
app := Package(version = "0.1.0", source_dir = "src", target_dir = "target",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf,
                    entry = "_start", output = "upward")])
EOF
  printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/pkg/src/main.al"

  ( cd "$tmp/pkg/src/nested" && "$CC" build ) >"$tmp/up.out" 2>"$tmp/up.err"
  up_rc=$?
  if [ "$up_rc" = 0 ] && [ -x "$tmp/pkg/target/debug/upward" ]; then
    "$tmp/pkg/target/debug/upward" >/dev/null 2>&1
    up_run=$?
    if [ "$up_run" = 42 ]; then
      echo "ok   tool14_upward: nested cwd selected $tmp/pkg/package.al and built target/debug/upward"
    else
      echo "FAIL tool14_upward: artifact rc=$up_run want 42"
      fail=1
    fi
  else
    echo "FAIL tool14_upward: build rc=$up_rc, stderr=$(cat "$tmp/up.err")"
    fail=1
  fi

  printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/bare/root.al"
  printf 'pub helper := fn() -> u64 { return 1 }\n' > "$tmp/bare/helper.al"
  ( cd "$tmp/bare" && "$CC" build root.al helper.al ) >"$tmp/bare.out" 2>"$tmp/bare.err"
  bare_rc=$?
  if [ "$bare_rc" = 0 ] && [ -x "$tmp/bare/target/debug/root" ] && [ ! -e "$tmp/bare/target/debug/a.out" ]; then
    "$tmp/bare/target/debug/root" >/dev/null 2>&1
    bare_run=$?
    if [ "$bare_run" = 42 ]; then
      echo "ok   tool14_bare: first file root/stem root, artifact target/debug/root"
    else
      echo "FAIL tool14_bare: artifact rc=$bare_run want 42"
      fail=1
    fi
  else
    echo "FAIL tool14_bare: build rc=$bare_rc, expected target/debug/root; stderr=$(cat "$tmp/bare.err")"
    fail=1
  fi

  cp "$tmp/pkg/package.al" "$tmp/explicit/package.al"
  mkdir -p "$tmp/explicit/src"
  printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/explicit/src/main.al"
  ( cd "$tmp/empty" && "$CC" build --manifest "$tmp/explicit/package.al" ) >"$tmp/explicit.out" 2>"$tmp/explicit.err"
  explicit_rc=$?
  if [ "$explicit_rc" = 0 ] && [ -x "$tmp/explicit/target/debug/upward" ]; then
    echo "ok   tool14_manifest: --manifest selected the explicit package"
  else
    echo "FAIL tool14_manifest: rc=$explicit_rc, stderr=$(cat "$tmp/explicit.err")"
    fail=1
  fi

  ## TOOL-13/14 layout seam: manifest target_dir is package-relative, --target-dir is caller-owned,
  ## and both retain the selected profile directory. The zero-Package root uses its file stem.
  mkdir -p "$tmp/layout/src" "$tmp/zero" "$tmp/override/src" "$tmp/exact/src" "$tmp/exact/custom"
  cat > "$tmp/layout/package.al" <<'EOF'
app := Package(source_dir = "src", target_dir = "out",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf,
                    entry = "_start", output = "prog")])
EOF
  printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/layout/src/main.al"
  ( cd "$tmp/layout" && "$CC" build package.al ) >"$tmp/layout.out" 2>"$tmp/layout.err"
  layout_rc=$?
  if [ "$layout_rc" = 0 ] && [ -x "$tmp/layout/out/debug/prog" ] && [ ! -e "$tmp/layout/out/prog" ]; then
    echo "ok   tool14_layout: manifest target_dir=out -> out/debug/prog"
  else
    echo "FAIL tool14_layout: rc=$layout_rc, expected out/debug/prog; stderr=$(cat "$tmp/layout.err")"
    fail=1
  fi
  ( cd "$tmp/layout" && "$CC" build --target-dir relocated package.al ) >"$tmp/relocated.out" 2>"$tmp/relocated.err"
  relocated_rc=$?
  if [ "$relocated_rc" = 0 ] && [ -x "$tmp/layout/relocated/debug/prog" ]; then
    echo "ok   tool14_target_dir: --target-dir relocated -> relocated/debug/prog"
  else
    echo "FAIL tool14_target_dir: rc=$relocated_rc, expected relocated/debug/prog; stderr=$(cat "$tmp/relocated.err")"
    fail=1
  fi
  printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/zero/package.al"
  ( cd "$tmp/zero" && "$CC" build package.al ) >"$tmp/zero.out" 2>"$tmp/zero.err"
  zero_rc=$?
  if [ "$zero_rc" = 0 ] && [ -x "$tmp/zero/target/debug/package" ] && [ ! -e "$tmp/zero/target/debug/a.out" ]; then
    echo "ok   tool14_zero_package: root stem package -> target/debug/package"
  else
    echo "FAIL tool14_zero_package: rc=$zero_rc, expected target/debug/package; stderr=$(cat "$tmp/zero.err")"
    fail=1
  fi
  printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/override/src/main.al"
  cat > "$tmp/override/package.al" <<'EOF'
app := Package(source_dir = "src", target_dir = "out",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf,
                    entry = "_start", output = "prog")])
EOF
  ( cd "$tmp/override" && "$CC" build --release package.al ) >"$tmp/override.out" 2>"$tmp/override.err"
  override_rc=$?
  if [ "$override_rc" = 0 ] && [ -x "$tmp/override/out/release/prog" ]; then
    echo "ok   tool14_bare_profile: --release -> out/release/prog"
  else
    echo "FAIL tool14_bare_profile: rc=$override_rc, expected out/release/prog; stderr=$(cat "$tmp/override.err")"
    fail=1
  fi
  printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/exact/src/main.al"
  cat > "$tmp/exact/package.al" <<'EOF'
app := Package(source_dir = "src", target_dir = "out",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf,
                    entry = "_start", output = "prog")])
EOF
  exact="$tmp/exact/custom/result"
  ( cd "$tmp/exact" && "$CC" -o "$exact" package.al ) >"$tmp/exact.out" 2>"$tmp/exact.err"
  exact_rc=$?
  if [ "$exact_rc" = 0 ] && [ -x "$exact" ] && [ -s "$exact.s" ] && [ -s "$exact.o" ] \
    && [ ! -e "$tmp/exact/out" ] && [ ! -e "$tmp/exact/target" ] && [ ! -e "$exact.debug" ]; then
    echo "ok   tool14_exact_o: -o remains exact and bypasses target layout"
  else
    echo "FAIL tool14_exact_o: rc=$exact_rc, expected exact path only; stderr=$(cat "$tmp/exact.err")"
    fail=1
  fi

  printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/empty/root.al"
  ( cd "$tmp/empty" && "$CC" build --manifest "$tmp/explicit/package.al" root.al ) >"$tmp/conflict.out" 2>"$tmp/conflict.err"
  conflict_rc=$?
  if [ "$conflict_rc" != 0 ] && grep -qF 'config:' "$tmp/conflict.err" && grep -qF -- '--manifest' "$tmp/conflict.err"; then
    echo "ok   tool14_conflict: file list plus --manifest is a Config diagnostic"
  else
    echo "FAIL tool14_conflict: rc=$conflict_rc, stderr=$(cat "$tmp/conflict.err")"
    fail=1
  fi

  for cmd in run build check test; do
    ( cd "$tmp/empty" && "$CC" "$cmd" ) >"$tmp/noinput-$cmd.out" 2>"$tmp/noinput-$cmd.err"
    noinput_rc=$?
    if [ "$noinput_rc" = 40 ] && grep -qF 'config: no discoverable package.al and no file list' "$tmp/noinput-$cmd.err"; then
      echo "ok   tool14_noinput($cmd): rc 40 Config diagnostic"
    else
      echo "FAIL tool14_noinput($cmd): rc=$noinput_rc, stderr=$(cat "$tmp/noinput-$cmd.err")"
      fail=1
    fi
  done

  ## The corpus's x86 row uses `-o <artifact> package.al`, not `build package.al`. A lone manifest must
  ## keep the package module closure on that legacy output surface too, or every package.al row turns
  ## into a single inert manifest and dies at ld with an undefined `main`.
  o_tmp=$(mktemp -d)
  ( cd "$ROOT" && "$CC" -o "$o_tmp/module-fn-ancestor" test/package/module_fn_ancestor/package.al ) >"$tmp/o-manifest.out" 2>"$tmp/o-manifest.err"
  o_rc=$?
  o_run=127
  if [ "$o_rc" = 0 ] && [ -x "$o_tmp/module-fn-ancestor" ]; then
    "$o_tmp/module-fn-ancestor" >/dev/null 2>&1
    o_run=$?
  fi
  if [ "$o_rc" = 0 ] && [ "$o_run" = 42 ]; then
    echo "ok   tool14_o_manifest: -o package.al keeps package modules and runs 42"
  else
    echo "FAIL tool14_o_manifest: compile rc=$o_rc run=$o_run, stderr=$(cat "$tmp/o-manifest.err")"
    fail=1
  fi
  rm -rf "$o_tmp"
  rm -rf "$tmp"
}

# Tooling §4.2 / TOOL-20 — `plan` performs package resolution and writes only the deterministic v1
# TSV. The parent regression is the same fixture: before the command existed, `plan package.al` was
# parsed as a source path and failed with no plan file. Keep the expected bytes here so ordering,
# relative artifact/install paths, repeatability and the output-only boundary are all asserted together.
run_tool20_plan() {
  p="$ROOT/test/package/tool20_plan"
  rm -rf "$p/target"
  out=$(mktemp)
  err=$(mktemp)
  want=$(mktemp)
  repeat=$(mktemp)
  cat >"$want" <<'EOF'
meta	arch	x86_64
meta	container	elf
meta	env	gnu
meta	hermetic	yes
meta	machine	Linux
meta	os	linux
meta	package-version	0.1.0
meta	plan-version	1
meta	profile	debug
meta	toolchain	as,ld
artifact		debug	executable	debug/tool20-plan	bin/tool20-plan
EOF
  (cd "$p" && "$CC" plan package.al) >"$out" 2>"$err"
  plan_rc=$?
  if [ "$plan_rc" = 0 ] && [ ! -s "$out" ] && [ ! -s "$err" ] \
    && cmp -s "$p/target/debug/plan.tsv" "$want"; then
    echo "ok   tool20_plan: complete deterministic v1 TSV"
  else
    echo "FAIL tool20_plan: rc=$plan_rc stdout=$(cat "$out") stderr=$(cat "$err")"
    fail=1
  fi
  cp "$p/target/debug/plan.tsv" "$repeat" 2>/dev/null
  (cd "$p" && "$CC" plan --profile debug package.al) >"$out" 2>"$err"
  repeat_rc=$?
  if [ "$repeat_rc" = 0 ] && cmp -s "$p/target/debug/plan.tsv" "$repeat"; then
    echo "ok   tool20_plan: repeated run is byte-identical"
  else
    echo "FAIL tool20_plan: repeat rc=$repeat_rc or bytes changed"
    fail=1
  fi
  files=$(find "$p/target" -type f -printf '%P\n' 2>/dev/null | LC_ALL=C sort)
  if [ "$files" = "debug/plan.tsv" ] && [ ! -e "$p/target/debug/tool20-plan.s" ] \
    && [ ! -e "$p/target/debug/tool20-plan.o" ] && [ ! -e "$p/target/debug/tool20-plan" ]; then
    echo "ok   tool20_plan: output-only, no code-generation artifacts"
  else
    echo "FAIL tool20_plan: unexpected target files: $files"
    fail=1
  fi
  rm -rf "$p/target"
  (cd "$p" && "$CC" plan --target missing package.al) >"$out" 2>"$err"
  bad_rc=$?
  if [ "$bad_rc" != 0 ] && grep -qF 'config: --target names no Target in the manifest' "$err" \
    && grep -qF 'at line' "$err" && [ ! -e "$p/target" ]; then
    echo "ok   tool20_plan: invalid target is a located nonzero diagnostic"
  else
    echo "FAIL tool20_plan: invalid target rc=$bad_rc stderr=$(cat "$err")"
    fail=1
  fi
  (cd "$p" && "$CC" plan missing.al) >"$out" 2>"$err"
  missing_rc=$?
  if [ "$missing_rc" != 0 ] && grep -qF 'config: the input file does not exist' "$err" \
    && [ ! -e "$p/target" ]; then
    echo "ok   tool20_plan: missing bare input fails closed"
  else
    echo "FAIL tool20_plan: missing input rc=$missing_rc stderr=$(cat "$err")"
    fail=1
  fi

  # Tooling §4.2 / MOD-9 — dynamic-library records must be derived from real Lib fields, not comments,
  # and must survive comments between a field's `=` and its value. The parent implementation scans
  # those bytes naively: this fixture therefore fails before the structural lexer fix by reporting the
  # static library named `z`, omitting `m`, and capturing the quoted comment text as a name.
  dyn=$(mktemp -d)
  mkdir -p "$dyn/src"
  cat >"$dyn/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  libs = [
    Lib(
      # link = LinkMode.dynamic
      name = "z",
      link = LinkMode.static,
    ),
    Lib(
      name =
        # the scanner must ignore this quoted comment: "not-a-library"
        "m",
      link =
        # trivia after `=` is still part of the value
        LinkMode.dynamic,
    ),
    Lib(name = "a", link = LinkMode.dynamic),
    Lib(name = "m", link = LinkMode.dynamic),
  ],
  targets = [
    Target(
      arch = Arch.x86_64,
      os = Os.linux,
      env = Env.gnu,
      container = Container.elf,
      entry = "_start",
      output = "dynamic-plan"
    ),
  ]
)
EOF
  printf 'main := fn() -> u64 { return 0 }\n_start := fn() -> u64 { return 0 }\n' >"$dyn/src/main.al"
  cat >"$want" <<'EOF'
meta	arch	x86_64
meta	container	elf
meta	env	gnu
meta	hermetic	no
meta	machine	Linux
meta	os	linux
meta	package-version	0.1.0
meta	plan-version	1
meta	profile	debug
meta	toolchain	as,ld
artifact		debug	executable	debug/dynamic-plan	bin/dynamic-plan
dylib		a
dylib		m
EOF
  (cd "$dyn" && "$CC" plan package.al) >"$out" 2>"$err"
  dyn_rc=$?
  files=$(find "$dyn/target" -type f -printf '%P\n' 2>/dev/null | LC_ALL=C sort)
  if [ "$dyn_rc" = 0 ] && [ ! -s "$out" ] && [ ! -s "$err" ] \
    && cmp -s "$dyn/target/debug/plan.tsv" "$want" \
    && [ "$files" = "debug/plan.tsv" ]; then
    echo "ok   tool20_plan: dynamic records ignore comments, preserve values, sort, and deduplicate"
  else
    echo "FAIL tool20_plan: dynamic records rc=$dyn_rc files=$files stdout=$(cat "$out") stderr=$(cat "$err")"
    fail=1
  fi
  rm -rf "$dyn"
  rm -f "$out" "$err" "$want" "$repeat"
  rm -rf "$p/target"
}

# Tooling §4.2 / TOOL-20 — `build --plan` writes the same v1 plan after a successful build, without
# changing any build artifact. The parent failure-first is `build --plan package.al`: the old CLI
# rejects the flag before package resolution. Keep the successful artifact comparison and the failed
# build check in one focused case so the output-only and publish-after-success boundaries stay coupled.
run_tool20_build_plan() {
  p="$ROOT/test/package/tool20_plan"
  multi="$ROOT/test/package/multi_target_layout"
  tmp=$(mktemp -d)
  out=$(mktemp)
  err=$(mktemp)
  want=$(mktemp)
  host_want=$(mktemp)
  alternate_want=$(mktemp)
  baseline=$(mktemp)
  with_plan=$(mktemp)
  repeat=$(mktemp)
  cat >"$want" <<'EOF'
meta	arch	x86_64
meta	container	elf
meta	env	gnu
meta	hermetic	yes
meta	machine	Linux
meta	os	linux
meta	package-version	0.1.0
meta	plan-version	1
meta	profile	debug
meta	toolchain	as,ld
artifact		debug	executable	debug/tool20-plan	bin/tool20-plan
EOF

  rm -rf "$p/target"
  (cd "$p" && "$CC" build package.al) >"$out" 2>"$err"
  base_rc=$?
  if [ "$base_rc" = 0 ] && [ -x "$p/target/debug/tool20-plan" ]; then
    (cd "$p/target" && find . -type f ! -name plan.tsv -printf '%P\n' | LC_ALL=C sort | while IFS= read -r f; do sha256sum "$f"; done) >"$baseline"
  else
    echo "FAIL tool20_build_plan: baseline build rc=$base_rc"
    fail=1
  fi

  rm -rf "$p/target"
  (cd "$p" && "$CC" build --plan package.al) >"$out" 2>"$err"
  plan_rc=$?
  if [ "$plan_rc" = 0 ] && [ ! -s "$out" ] && cmp -s "$p/target/debug/plan.tsv" "$want"; then
    echo "ok   tool20_build_plan: build writes deterministic v1 plan"
  else
    echo "FAIL tool20_build_plan: build --plan rc=$plan_rc stdout=$(cat "$out") stderr=$(cat "$err")"
    fail=1
  fi
  (cd "$p/target" && find . -type f ! -name plan.tsv -printf '%P\n' | LC_ALL=C sort | while IFS= read -r f; do sha256sum "$f"; done) >"$with_plan"
  if cmp -s "$baseline" "$with_plan"; then
    echo "ok   tool20_build_plan: --plan leaves build artifacts byte-identical"
  else
    echo "FAIL tool20_build_plan: --plan changed non-plan artifact bytes"
    fail=1
  fi
  cp "$p/target/debug/plan.tsv" "$repeat"

  rm -rf "$p/target"
  (cd "$p" && "$CC" build --plan package.al) >"$out" 2>"$err"
  repeat_rc=$?
  if [ "$repeat_rc" = 0 ] && cmp -s "$p/target/debug/plan.tsv" "$repeat"; then
    echo "ok   tool20_build_plan: repeated build plan is byte-identical"
  else
    echo "FAIL tool20_build_plan: repeated build --plan rc=$repeat_rc or plan changed"
    fail=1
  fi

  mkdir -p "$tmp/failing/src"
  cat >"$tmp/failing/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf,
                    entry = "_start", output = "failed-plan")],
)
EOF
  printf 'main := fn() -> u64 { return\n' >"$tmp/failing/src/main.al"
  (cd "$tmp/failing" && "$CC" build --plan package.al) >"$out" 2>"$err"
  fail_rc=$?
  if [ "$fail_rc" != 0 ] && [ -s "$err" ] && [ ! -e "$tmp/failing/target/debug/plan.tsv" ]; then
    echo "ok   tool20_build_plan: failed build publishes no plan"
  else
    echo "FAIL tool20_build_plan: failed build rc=$fail_rc or published plan"
    fail=1
  fi

  cat >"$host_want" <<'EOF'
meta	arch	x86_64
meta	container	elf
meta	env	gnu
meta	hermetic	yes
meta	machine	Linux
meta	os	linux
meta	package-version	0.1.0
meta	plan-version	1
meta	profile	debug
meta	toolchain	as,ld
artifact	host	debug	executable	host/debug/multi-host	bin/multi-host
EOF
  cat >"$alternate_want" <<'EOF'
meta	arch	x86_64
meta	container	elf
meta	env	gnu
meta	hermetic	yes
meta	machine	Linux
meta	os	linux
meta	package-version	0.1.0
meta	plan-version	1
meta	profile	debug
meta	toolchain	as,ld
artifact	alternate	debug	executable	alternate/debug/multi-alternate	bin/multi-alternate
EOF

  # Tooling §4.2 — `plan --target all` emits one target-qualified plan beside each selected target's
  # eventual artifact. Each plan carries the target name and a path relative to the package target_dir.
  rm -rf "$multi/target"
  (cd "$multi" && "$CC" plan --target all package.al) >"$out" 2>"$err"
  all_plan_rc=$?
  multi_files=$(find "$multi/target" -type f -printf '%P\n' 2>/dev/null | LC_ALL=C sort)
  if [ "$all_plan_rc" = 0 ] && [ ! -s "$out" ] && [ ! -s "$err" ] \
    && cmp -s "$multi/target/host/debug/plan.tsv" "$host_want" \
    && cmp -s "$multi/target/alternate/debug/plan.tsv" "$alternate_want" \
    && [ "$multi_files" = "alternate/debug/plan.tsv
host/debug/plan.tsv" ]; then
    echo "ok   tool20_build_plan: multi-target plan writes target-qualified v1 plans"
  else
    echo "FAIL tool20_build_plan: multi-target plan rc=$all_plan_rc files=$multi_files stdout=$(cat "$out") stderr=$(cat "$err")"
    fail=1
  fi
  cp "$multi/target/host/debug/plan.tsv" "$repeat"
  cp "$multi/target/alternate/debug/plan.tsv" "$baseline"
  rm -rf "$multi/target"
  (cd "$multi" && "$CC" plan --target all package.al) >"$out" 2>"$err"
  all_plan_repeat_rc=$?
  if [ "$all_plan_repeat_rc" = 0 ] \
    && cmp -s "$multi/target/host/debug/plan.tsv" "$repeat" \
    && cmp -s "$multi/target/alternate/debug/plan.tsv" "$baseline"; then
    echo "ok   tool20_build_plan: repeated multi-target plan is byte-identical"
  else
    echo "FAIL tool20_build_plan: repeated multi-target plan rc=$all_plan_repeat_rc or bytes changed"
    fail=1
  fi

  # `build --plan --target all` must retain the normal build artifacts and add the same per-target plans.
  rm -rf "$multi/target"
  (cd "$multi" && "$CC" build --plan --target all package.al) >"$out" 2>"$err"
  all_build_plan_rc=$?
  if [ "$all_build_plan_rc" = 0 ] && [ ! -s "$out" ] \
    && [ -x "$multi/target/host/debug/multi-host" ] \
    && [ -x "$multi/target/alternate/debug/multi-alternate" ] \
    && cmp -s "$multi/target/host/debug/plan.tsv" "$host_want" \
    && cmp -s "$multi/target/alternate/debug/plan.tsv" "$alternate_want"; then
    echo "ok   tool20_build_plan: build --plan emits one plan per built target"
  else
    echo "FAIL tool20_build_plan: multi-target build --plan rc=$all_build_plan_rc stdout=$(cat "$out") stderr=$(cat "$err")"
    fail=1
  fi

  # All targets are checked before the first plan is published, so a later target configuration error
  # cannot leave a plausible plan for an earlier target.
  bad="$tmp/multi_target_layout_bad_plan"
  rm -rf "$multi/target"
  cp -r "$multi" "$bad"
  sed -i 's/output = "multi-alternate"/output = "bad\/name"/' "$bad/package.al"
  (cd "$bad" && "$CC" plan --target all package.al) >"$out" 2>"$err"
  bad_plan_rc=$?
  if [ "$bad_plan_rc" != 0 ] && [ -s "$err" ] && [ ! -e "$bad/target" ]; then
    echo "ok   tool20_build_plan: failed multi-target plan publishes no partial plan"
  else
    echo "FAIL tool20_build_plan: failed multi-target plan rc=$bad_plan_rc target=$(test -e "$bad/target" && echo yes || echo no)"
    fail=1
  fi
  (cd "$bad" && "$CC" build --plan --target all package.al) >"$out" 2>"$err"
  bad_build_plan_rc=$?
  if [ "$bad_build_plan_rc" != 0 ] && [ -s "$err" ] && [ ! -e "$bad/target" ]; then
    echo "ok   tool20_build_plan: failed multi-target build --plan publishes no partial plan"
  else
    echo "FAIL tool20_build_plan: failed multi-target build --plan rc=$bad_build_plan_rc target=$(test -e "$bad/target" && echo yes || echo no)"
    fail=1
  fi

  non_x86="$tmp/multi_target_layout_non_x86_plan"
  cp -r "$multi" "$non_x86"
  sed -i '/name = "alternate"/{n;s/Arch.x86_64/Arch.aarch64/;}' "$non_x86/package.al"
  (cd "$non_x86" && "$CC" plan --target all package.al) >"$out" 2>"$err"
  non_x86_rc=$?
  if [ "$non_x86_rc" != 0 ] && [ -s "$err" ] && [ ! -e "$non_x86/target" ]; then
    echo "ok   tool20_build_plan: unsupported later target is rejected before plan publication"
  else
    echo "FAIL tool20_build_plan: unsupported later target rc=$non_x86_rc target=$(test -e "$non_x86/target" && echo yes || echo no)"
    fail=1
  fi

  rm -f "$out" "$err" "$want" "$host_want" "$alternate_want" "$baseline" "$with_plan" "$repeat"
  rm -rf "$p/target" "$tmp"
}

if [ "${CROSS_TARGET_ONLY:-0}" = 1 ]; then
  run_cross_target_test
  exit "$fail"
fi

if [ "${MACHINE_SCHEMA_ONLY:-0}" = 1 ]; then
  run_machine_schema
  exit "$fail"
fi

if [ "${TOOL14_ONLY:-0}" = 1 ]; then
  run_tool14_manifest_selection
  exit "$fail"
fi

run_tool20_plan
run_tool20_build_plan
run_tool36_shared_lib

# TOOL-14 — invocation-level Config diagnostics must name an unrecognized command/flag before the
# source-path branch can turn it into the misleading missing-source-file failure. Capture the command's
# status directly (outside a pipeline), keep the diagnostic on stderr, and pin both the class and exact
# offending argument. The last row preserves the existing nonzero contract for a mistyped selector.
run_invocation_diagnostics() {
  tmp=$(mktemp -d)
  mkdir -p "$tmp/src"
  cat >"$tmp/package.al" <<'EOF'
app := Package(source_dir = "src",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf,
                    entry = "_start", output = "cli-diagnostics")])
EOF
  printf 'main := fn() -> u64 { return 42 }\n' >"$tmp/src/main.al"

  check_case() {
    name="$1"
    expected="$2"
    shift 2
    out="$tmp/$name.out"
    err="$tmp/$name.err"
    (cd "$tmp" && "$CC" "$@") >"$out" 2>"$err"
    got=$?
    if [ "$got" = 40 ] \
      && [ ! -s "$out" ] \
      && grep -qF 'alatyr: config: unrecognised command or flag `' "$err" \
      && grep -qF -- "$expected" "$err" \
      && ! grep -qF 'selfhost: cannot open source file' "$err"; then
      echo "ok   $name: Config rc 40 names $expected"
    else
      echo "FAIL $name: rc=$got stdout=$(cat "$out") stderr=$(cat "$err")"
      fail=1
    fi
  }

  check_case tool14_unknown_command biuld biuld package.al
  check_case tool14_unknown_flag_before --not-a-real-flag build --not-a-real-flag package.al
  check_case tool14_unknown_flag_after --not-a-real-flag build package.al --not-a-real-flag
  check_case tool14_mistyped_release --relese build --relese package.al
  rm -rf "$tmp"
}

# Issue #2 — the three remaining first-run failures must be diagnostics at the boundary where the
# compiler already knows the answer. Capture every status directly (never through a pipeline), keep
# the historical nonzero codes for `new`, and put a linker shim on PATH so the empty-source case proves
# that no `ld` invocation happens after the Config rejection.
run_issue2_package_diagnostics() {
  tmp=$(mktemp -d)

  mkdir -p "$tmp/existing"
  (cd "$tmp" && "$CC" new existing) >"$tmp/existing.out" 2>"$tmp/existing.err"
  existing_rc=$?
  if [ "$existing_rc" = 30 ] \
    && [ ! -s "$tmp/existing.out" ] \
    && grep -qF 'alatyr: config: new destination `existing` already exists' "$tmp/existing.err"; then
    echo "ok   issue2_new_existing: Config rc 30 names the occupied destination"
  else
    echo "FAIL issue2_new_existing: rc=$existing_rc stdout=$(cat "$tmp/existing.out") stderr=$(cat "$tmp/existing.err")"
    fail=1
  fi

  (cd "$tmp" && "$CC" new) >"$tmp/no-name.out" 2>"$tmp/no-name.err"
  no_name_rc=$?
  if [ "$no_name_rc" = 40 ] \
    && [ ! -s "$tmp/no-name.out" ] \
    && grep -qF 'alatyr: config: new requires a package name operand' "$tmp/no-name.err"; then
    echo "ok   issue2_new_missing_name: Config rc 40 names the missing operand"
  else
    echo "FAIL issue2_new_missing_name: rc=$no_name_rc stdout=$(cat "$tmp/no-name.out") stderr=$(cat "$tmp/no-name.err")"
    fail=1
  fi

  mkdir -p "$tmp/empty/src"
  cat >"$tmp/empty/package.al" <<'EOF'
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf,
                    entry = "_start", output = "empty-source")]
)
EOF
  shim=$(mktemp -d)
  ld_log="$tmp/ld.log"
  real_ld=$(command -v ld)
  cat >"$shim/ld" <<EOF
#!/bin/sh
printf '%s\n' invoked >> "$ld_log"
exec "$real_ld" "\$@"
EOF
  chmod +x "$shim/ld"
  (cd "$tmp/empty" && PATH="$shim:$PATH" "$CC" build package.al) >"$tmp/empty.out" 2>"$tmp/empty.err"
  empty_rc=$?
  if [ "$empty_rc" = 1 ] \
    && [ ! -s "$tmp/empty.out" ] \
    && grep -qF 'config: Package.source_dir contains no Alatyr modules' "$tmp/empty.err" \
    && grep -qF 'package root' "$tmp/empty.err" \
    && grep -qF 'source_dir' "$tmp/empty.err" \
    && grep -qF 'at line' "$tmp/empty.err" \
    && [ ! -e "$tmp/empty/target/debug/empty-source" ] \
    && [ ! -s "$ld_log" ]; then
    echo "ok   issue2_empty_source: Config rc 1 names package root/source_dir before codegen/link"
  else
    echo "FAIL issue2_empty_source: rc=$empty_rc stdout=$(cat "$tmp/empty.out") stderr=$(cat "$tmp/empty.err") artifact=$(test -e "$tmp/empty/target/debug/empty-source" && echo present || echo absent) ld=$(test -s "$ld_log" && echo invoked || echo not-invoked)"
    fail=1
  fi

  rm -rf "$shim" "$tmp"
}

if [ "${TOOL20_ONLY:-0}" = 1 ]; then
  exit "$fail"
fi

# Tooling §4: build, run, test, and check all accept the same profile selectors.
# `check` proves argument routing. `run` additionally proves the selected profile's
# manifest flag reaches `build.*` before lowering.
## #1975 — Tooling §4 (TOOL-10/13): `-o <path>` is an option of `build` (the artifact's complete path
## and name: no affix, target_dir not consulted) and of `check` (accepted, no artifact); more than one
## artifact under `-o` is a Config diagnostic. The parent refused every `build -o`/`check -o` as an
## unrecognised flag. A trailing `-o` (after the file list) keeps that diagnostic: the spec gives the CLI
## no argument order, so that form waits for it.
run_build_out_path() {
  local tmp rc run_rc
  tmp=$(mktemp -d)
  mkdir -p "$tmp/pkg/src" "$tmp/bare" "$tmp/chk"
  printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/bare/neg.al"
  ( cd "$tmp/bare" && "$CC" build -o "$tmp/bare/exact.bin" neg.al ) >"$tmp/o1" 2>"$tmp/e1"; rc=$?
  "$tmp/bare/exact.bin" >/dev/null 2>&1; run_rc=$?
  if [ "$rc" = 0 ] && [ -x "$tmp/bare/exact.bin" ] && [ "$run_rc" = 42 ] && [ ! -e "$tmp/bare/target/debug/neg" ]; then
    echo "ok   build_out_bare: build -o <path> <file.al> writes exactly <path> and nothing under target/"
  else
    echo "FAIL build_out_bare: rc=$rc run=$run_rc; stderr=$(cat "$tmp/e1")"; fail=1
  fi
  cat > "$tmp/pkg/package.al" <<'EOF'
app := Package(source_dir = "src", target_dir = "out",
  targets = [Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf,
                    entry = "_start", output = "prog")])
EOF
  printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/pkg/src/main.al"
  ( cd "$tmp/pkg" && "$CC" build -o "$tmp/named" package.al ) >"$tmp/o2" 2>"$tmp/e2"; rc=$?
  "$tmp/named" >/dev/null 2>&1; run_rc=$?
  if [ "$rc" = 0 ] && [ -x "$tmp/named" ] && [ "$run_rc" = 42 ] && [ ! -e "$tmp/pkg/out/debug/prog" ]; then
    echo "ok   build_out_manifest: build -o <path> package.al writes exactly <path>, target_dir not consulted"
  else
    echo "FAIL build_out_manifest: rc=$rc run=$run_rc; stderr=$(cat "$tmp/e2")"; fail=1
  fi
  ( cd "$ROOT/test/package/multi_target_layout" && "$CC" build -o "$tmp/many" --target all package.al ) >"$tmp/o3" 2>"$tmp/e3"; rc=$?
  if [ "$rc" != 0 ] && [ ! -e "$tmp/many" ] && grep -qF 'alatyr: config: --target all cannot be combined with -o' "$tmp/e3"; then
    echo "ok   build_out_target_all: build -o with --target all over two targets is a Config diagnostic"
  else
    echo "FAIL build_out_target_all: rc=$rc; stderr=$(cat "$tmp/e3")"; fail=1
  fi
  printf 'main := fn() -> u64 { return 42 }\n' > "$tmp/chk/c.al"
  ( cd "$tmp/chk" && "$CC" check -o "$tmp/chk/none.bin" c.al ) >"$tmp/o4" 2>"$tmp/e4"; rc=$?
  if [ "$rc" = 0 ] && [ ! -e "$tmp/chk/none.bin" ] && [ ! -e "$tmp/chk/target" ]; then
    echo "ok   check_out: check -o <path> is accepted and writes nothing"
  else
    echo "FAIL check_out: rc=$rc; stderr=$(cat "$tmp/e4")"; fail=1
  fi
  ( cd "$tmp/chk" && "$CC" build c.al -o "$tmp/chk/late.bin" ) >"$tmp/o5" 2>"$tmp/e5"; rc=$?
  if [ "$rc" != 0 ] && [ ! -e "$tmp/chk/late.bin" ] && grep -qF 'alatyr: config: unrecognised command or flag `-o`' "$tmp/e5"; then
    echo "ok   build_out_trailing: a -o after the file list keeps the unrecognised-flag diagnostic"
  else
    echo "FAIL build_out_trailing: rc=$rc; stderr=$(cat "$tmp/e5")"; fail=1
  fi
  ( cd "$tmp/chk" && "$CC" run -o "$tmp/chk/r.bin" c.al ) >"$tmp/o6" 2>"$tmp/e6"; rc=$?
  if [ "$rc" != 0 ] && [ ! -e "$tmp/chk/r.bin" ] && grep -qF 'alatyr: config: -o is supported only by `build` and `check`' "$tmp/e6"; then
    echo "ok   run_out_refused: run -o is a Config diagnostic, not a silent ignore"
  else
    echo "FAIL run_out_refused: rc=$rc; stderr=$(cat "$tmp/e6")"; fail=1
  fi
  "$CC" build --help >"$tmp/o7" 2>&1
  if grep -qE '^  -o <path> ' "$tmp/o7"; then
    echo "ok   build_out_help: build --help lists -o"
  else
    echo "FAIL build_out_help: -o missing from build --help"; fail=1
  fi
  rm -rf "$tmp"
}

run_noarg_help
run_help_version
run_command_help
run_new_scaffold
run_zero_tests
run_cross_target_test
run_machine_schema
run_invocation_diagnostics
run_issue2_package_diagnostics
run_expect profile_check_named 0 check --profile release package.al
run_expect profile_check_release 0 check --release package.al
run_expect profile_run_debug 7 run package.al
run_expect profile_run_named 42 run --profile release package.al
run_expect profile_run_release 42 run --release package.al
run_profile_program_args
run_build_summary
run_quiet_build
run_verbose_build
run_expect profile_test_parallel 0 test -j2 --profile release package.al
run_path_dep dep_declared main__main
run_path_dep dep_alias_use d__math__answer
run_dep_config_diag
run_manifest_structural_config
run_package_prelude
run_package_prelude_owned
run_package_prelude_nearest
run_package_own_words
run_package_binds_one_of_two
run_package_module_named_char
run_package_conv_fn_value
run_package_base_visibility
run_dep_cycle_diag
run_dep_spelling_identity
run_missing_entry_diag
run_missing_entry_package_controls
run_tool12_entry_resolution
run_check_build_parity
run_build_out_path
run_test_report
run_cross_test_report
run_test_operands
run_bare_list_tests
run_bare_list_target
run_machine_named
run_default_output_name
run_source_dependency
run_test_entry_file tool7_entry_start "program with its own entry"
run_test_entry_file tool7_entry_main_reached "a test reaches main"
run_manifestless_cleanup
run_test_entry_pkg tool7_entry tool7-entry _start "package entry is not linked into the test artifact"
run_test_entry_pkg tool7_entry_named tool7-entry-named launch "named entry is not linked into the test artifact"
run_test_entry_pkg test_entry_exclusion test-entry-exclusion _start "package _start is excluded while main and export remain"

# Modules §3 — a package whose EMITTED CALLS are the assertion, not just the exit code. `run_pkg_exit`
# checks the answer; this also pins WHICH function was called, because the whole defect class here is
# a call that lands on a same-named function in a module the program may not name. A `+sym` argument
# must appear as `call <sym>` in the emitted assembly; a `-sym` argument must not appear in it at all.
# Without the `-` half a fixture passes for the wrong reason the moment the decoy body is edited to
# agree with the real one (the pilot split's `decl_get` case was byte-invisible for exactly that
# reason). Kept x86_64-only, like the rest of the package fixtures.
run_pkg_callees() { # package dir, artifact stem, want-exit, [+want-callee | -forbidden-symbol ...]
  d="$1"; outnm="$2"; want="$3"; shift 3
  p="$ROOT/test/package/$d"
  [ -f "$p/package.al" ] || { echo "FAIL pkg_callees($d): no $p/package.al"; fail=1; return; }
  rm -rf "$p/target"
  (cd "$p" && "$CC" check package.al) >/dev/null 2>&1; got=$?
  if [ "$got" = 0 ]; then echo "ok   pkg_callees($d): check 0"; else echo "FAIL pkg_callees($d): check rc $got want 0"; fail=1; fi
  (cd "$p" && "$CC" run package.al) >/dev/null 2>&1; got=$?
  if [ "$got" = "$want" ]; then echo "ok   pkg_callees($d): run $want"; else echo "FAIL pkg_callees($d): run rc $got want $want"; fail=1; fi
  rm -rf "$p/target"
  (cd "$p" && "$CC" build package.al) >/dev/null 2>&1
  exe="$p/target/debug/$outnm"
  if [ -x "$exe" ]; then
    "$exe" >/dev/null 2>&1; got=$?
    if [ "$got" = "$want" ]; then echo "ok   pkg_callees($d): artifact $want"; else echo "FAIL pkg_callees($d): artifact rc $got want $want"; fail=1; fi
  else
    echo "FAIL pkg_callees($d): build produced no artifact at target/debug/$outnm"; fail=1
  fi
  gas=$(cat "$p"/target/debug/*.s 2>/dev/null)
  if [ -z "$gas" ]; then echo "FAIL pkg_callees($d): no emitted assembly under target/"; fail=1; fi
  for a in "$@"; do
    sym="${a#?}"
    case "$a" in
      +*)
        if printf '%s\n' "$gas" | grep -qE "^[[:space:]]*call[[:space:]]+$sym\$"; then
          echo "ok   pkg_callees($d): call $sym"
        else
          echo "FAIL pkg_callees($d): expected 'call $sym' in the emitted assembly"; fail=1
        fi ;;
      -*)
        if printf '%s\n' "$gas" | grep -qE "(^|[^A-Za-z0-9_])$sym([^A-Za-z0-9_]|\$)"; then
          echo "FAIL pkg_callees($d): the forbidden symbol $sym is present in the emitted assembly"; fail=1
        else
          echo "ok   pkg_callees($d): $sym absent"
        fi ;;
      *) echo "FAIL pkg_callees($d): argument '$a' needs a + or - prefix"; fail=1 ;;
    esac
  done
  rm -rf "$p/target"
}

run_pkg_check_build_located module_global_sibling_reject          2 other
run_pkg_check_build_located module_global_sibling_qual_reject     2 other
run_pkg_check_build_located module_global_sibling_write_reject    2 other
run_pkg_check_build_located module_global_sibling_arr_reject      2 other
run_pkg_check_build_located module_global_bare_nonancestor_reject 2 sub__child
## Modules §3 for EVERY declaration kind — a function, a type (struct and enum), a constant, an
## import/alias binding, a listed member projection (§4.1.1) and a signature-position type. Each of
## these compiled and RAN before 2026-08-20 (the check covered module GLOBALS only), silently
## ignoring the declaration's privacy; the constant case was the one already covered, by the
## module-global resolver, and keeps ITS diagnostic.
run_pkg_check_build_located visibility_fn_reject         4 main
run_pkg_check_build_located visibility_type_reject       3 main
run_pkg_check_build_located visibility_enum_reject       3 main
run_pkg_check_build_located visibility_alias_reject      4 main
run_pkg_check_build_located visibility_projection_reject 4 main
run_pkg_check_build_located visibility_sig_type_reject   5 main
run_pkg_check_build_located visibility_const_reject      3 main "qualified private constant is not visible from this module"
## Modules §4.3 — a re-export may name only `pub` items, so a DESCENDANT may READ its ancestor's
## private helper (legal, §3) but may not `pub`-bind it upward.
run_pkg_check_build_located visibility_reexport_reject 5 geo__child
## The positive half: every legal cross-module spelling the compiler supports still builds and runs.
## 55 = 7 (pub fn by path) + 10 (pub constant) + 3 (pub fn over a pub struct) + 6 (cross-module
## generic) + 2 (pub fn over a pub enum) + 11 (a DESCENDANT reading its ancestor's private fn,
## constant and type) + 7 (projected pub fn) + 7 (projected pub struct) + 2 (projected pub enum).
run_pkg_exit visibility_legal visibility-legal 55 "T geo__answer" "T geo__child__from_ancestor"
## `lower_attrs::decl_is_pub` — the two spellings it used to miss, pinned on the surface it gates.
run_lib_symbols visibility_pub_mut_lib       libvisibility-pub-mut.a       "D api__COUNT" "d api__PRIVATE_COUNT" "T api__bump"
run_lib_symbols visibility_pub_firstline_lib libvisibility-pub-firstline.a "T api__first_line_api" "t api__helper"
run_pkg_exit module_global_ancestor module-global-ancestor 42 "D geo__COUNT" "D geo__TAB" "D geo__MSG" "D geo__QCOUNT" "D geo__QTAB"
run_pkg_exit module_global_qualified module-global-qualified 42 "D geo__G" "D geo__TAB" "D geo__MSG"
run_pkg_exit module_global_shadow module-global-shadow 42 "D geo__G" "D geo__child__G"

## Modules §3 for a BARE CALL — the callee counterpart of the module-global family above, and the
## defect the pilot file-split ran into head-first. `mod_head_matches` matched only the calling
## module (or a last-segment lib path), never the ANCESTOR CHAIN, so `callee_decl_idx`'s fallback took
## the FIRST same-named declaration in declaration order: an unrelated module's non-`pub` duplicate,
## which §3 makes unnameable from there. Measured on the frozen seed before the fix:
## `module_fn_ancestor` returned 12 (`call aother__helper`), `module_fn_shadow` 32
## (`call aother__bump`), and both reject fixtures returned 23 (`call aone__helper`) instead of
## rejecting. The `-` assertions are what make these fixtures loud: a decoy call is a wrong VALUE
## today only because the decoy bodies DISAGREE, and equal bodies made the pilot's own case
## byte-invisible to the fixpoint, the corpus manifest, e2e and all three sweeps alike.
run_pkg_callees module_fn_ancestor module-fn-ancestor 42 +geo__helper +geo__gid__u64 -aother__helper -aother__gid
run_pkg_callees module_fn_shadow   module-fn-shadow   42 +geo__child__helper +geo__bump -aother__helper -aother__bump
run_pkg_check_build_located module_fn_sibling_reject   1 geo__child
run_pkg_check_build_located module_fn_ambiguous_reject 1 caller
## Issue #871 — two child modules with one stem (`src/a/x.al`, `src/b/x.al`) are two modules, and a module
## head is resolved relative to the module that writes it: `x` in `a` is `a::x`, `x` in the root is the
## root's own `src/x.al`. The resolver matched the head's LAST segment and the last candidate won, so
## both projections called `b__x__f` (the program answered 4 before the root `x` was added).
run_pkg_callees issue871_same_stem_children issue871-same-stem-children 42 +a__x__f +b__x__f +x__f
## …and a head that names neither child, matching only their last segment, is refused at build time
## (the check verb does not resolve call targets, so this one is build-only and located by source line).
p871="$ROOT/test/package/issue871_same_stem_ambiguous_reject"
rm -rf "$p871/target"
out871=$( (cd "$p871" && "$CC" build package.al) 2>&1 ); rc871=$?
rm -rf "$p871/target"
if [ "$rc871" != 0 ] && printf '%s\n' "$out871" | grep -qF 'names two different modules that both end in its last segment' \
   && printf '%s\n' "$out871" | grep -qF 'main := fn() -> u64 { return a::ga() + b::gb() + f() }'; then
  echo "ok   pkg_build_reject(issue871_same_stem_ambiguous_reject): rc $rc871, located ambiguity"
else
  echo "FAIL pkg_build_reject(issue871_same_stem_ambiguous_reject): rc $rc871, got '$out871'"; fail=1
fi
## Issue #655 — `sema::check_program` decided which modules to TRUST by looking for `__` in the
## mangled module name, and the parser mangles a nested submodule `src/geo/child.al` to `geo__child`.
## Every nested submodule of every package was therefore skipped WHOLESALE, `src/lower/*.al` (ten
## files, 12 007 lines of this compiler) included. Measured on the parent compiler, the reject
## package below answered `check` rc 0 AND `build` rc 0, linked, and its artifact exited 0: the
## unbound name lowered to `movq -8(%rbp), %rax`, an uninitialized frame slot — a silent wrong value,
## not a trap. The legal package is the other half: enabling the checker on nested submodules must
## not start refusing the ancestor-chain shape `src/lower/*.al` itself is built on (Modules §3).
run_pkg_check_build_located issue655_nested_unbound_reject 4 geo__child "unbound name"
run_pkg_exit issue655_nested_legal issue655-nested-legal 42 "T geo__child__run"
# Issue #557 / Control Flow §5.1 + Modules §1 — the same non-exhaustive `match` must be refused
# whichever way the package's modules sort. Both packages are byte-identical apart from the enum
# module's FILE NAME (`aenum.al` sorts before `main.al`, `zenum.al` after it); on the parent compiler
# the second one BUILT CLEANLY, because the enum-declaration lookup walked only the name-resolution
# prefix and so could not see a type declared in a later-sorted module.
run_pkg_check_build_located issue557_enum_module_first 4 main "type mismatch"
run_pkg_check_build_located issue557_enum_module_last 4 main "type mismatch"
# Issue #656 — the POINTER twin of the pair above, and the spelling that actually matters: #557 fixed
# the DIRECT annotation, while `resolve_ty`'s `is_ptr` branch went on resolving a `ptr(C)` pointee
# under the name-resolution prefix. Measured on the parent, this pair is the two-module control from
# the issue: `..._first` was refused at line 2 and `..._last` BUILT CLEANLY and linked an artifact,
# from byte-identical source. `src/aarch64.al` is this compiler's only module sorting before
# `src/ast.al`, and all 63 of its `_ =>` arms were measured invisible to this same check on the
# parent (each deleted in turn: 63 clean rc=0 compiles). 39 of them are restored here; the other 24
# are a DIFFERENT, order-independent gap — `match st` over an inferred `st := deref(stmt_p(…))`
# binding, equally invisible in `src/wat.al`, which sorts after `src/ast.al`.
run_issue656_module_order_pair

## Modules §3 + Types §4.1 for a bare TYPE NAME — the TYPE half of the same family, and the one that
## still blocked the file split. `lower_layout::struct_decl_of`/`enum_decl_of` took NO naming module at
## all and settled same-named candidates by DECLARATION ORDER (LAST wins — the opposite tie-break of
## the callee fallback, which was FIRST-wins), so a child's `Box.size()` sized a SIBLING's struct.
## Measured on the frozen seed before the fix: `module_type_ancestor` returned 7 (both the child and
## the grandchild sized `zother`s wider types), `module_type_shadow` 90 (46 + 44 instead of 22 + 20),
## and both reject fixtures BUILT and RAN — 50 and 58 — instead of rejecting. Each fixture brackets
## `geo.al` with a decoy sorting BEFORE it and one sorting AFTER, because the shapes in this family do
## not share a tie-break: the bare type resolver was LAST-wins, while the parser's struct field-order
## table and the `@require`/brand scan were FIRST-wins.
run_pkg_exit   module_type_ancestor module-type-ancestor 42
run_pkg_exit   module_type_shadow   module-type-shadow   42
run_pkg_check_build_located module_type_sibling_reject       1 geo__child
run_pkg_check_build_located module_type_enum_ambiguous_reject 1 user

## Issue #403 — Modules §3 on the BARE spelling, in all three shapes that had no visibility test at
## all. The rule was applied only in the QUALIFIED arm of `sema.al`'s resolver, so one declaration
## answered two ways depending on nothing but how the caller wrote its name: measured on `8f74bed`,
## all three of these packages built rc=0 and their artifacts exited 42, while the same references
## spelled `base::str::char_byte(…)` / `hid::Secret(…)` / `hid::secret` were already refused.
##   * `..._reject` is the issue's own reproducer: a private standard-library helper reached from an
##     EXTERNAL package (§3:90-92 — the `pub` chain to the root is the only way out of a package);
##   * `..._type_reject` is the same rule for a bare TYPE head — `sema_type_ambiguous` rejected only
##     an AMBIGUOUS bare name (`hits > 1`), never a private one;
##   * `..._fnvalue_reject` is a private function used as a VALUE, the one spelling with no other
##     guard: it is not a call, and `sema_global_ref_bad` excludes `is_fn` declarations.
run_pkg_check_build_located issue403_bare_private_reject         9 main
run_pkg_check_build_located issue403_bare_private_type_reject    3 main
run_pkg_check_build_located issue403_bare_private_fnvalue_reject 4 main
## The over-tightening control, and the reason this is a fixture rather than a line in the PR: a
## §3 test on the bare spelling can only be wrong in one direction. Every legal shape is exercised
## with its OWN rejection code — a `pub` base-tier name reached bare (Stdlib §1 injects the base
## prelude unqualified), a module naming its own private helper, a DESCENDANT naming its ancestor's
## private helper (§3:80-85), and a parse-time desugar whose callee span nobody wrote.
run_pkg_exit issue403_bare_private_legal issue403-bare-private-legal 42

# Issue #703 / Modules §2, §5 — the scalar-owner field refusal resolves a GLOBAL owner in the module
# of the access, never by a program-wide last-wins walk. The accept package declares `cfg` and `lim`
# as a struct global in one sibling and a scalar in the other, in both module orders: the previous
# head of #1309 refused `cfg.x` in `a` (line 4) because `z` sorts later; the seed answers 42. The
# reject package reads a field of `a`'s own scalar `cfg` while `z` declares a struct `cfg`: the seed
# refuses it only as `unbound name`, this slice with its own located class.
run_pkg_exit issue703_global_module_scope issue703-global-module-scope 42
# #1744: module-path calls the shared IR now builds on x86_64, beside one it still refuses for a type
# both modules declare, and a module-path call into an overload set the IR refuses (legacy picks the member).
run_pkg_exit issue1744_qualified_callee_ir issue1744-qualified-callee-ir 42
run_pkg_exit issue1744_qualified_overload_ir issue1744-qualified-overload-ir 42
# #1772: bare calls to a name several modules declare, built through the shared IR on x86_64 as the
# calling module binds them (own declaration, alias import, projection), beside decoys that would change
# the answer, and a bare call into the module's own overload set that keeps the legacy emitter.
run_pkg_exit issue1772_bare_callee_ir issue1772-bare-callee-ir 42
# #2292: the same for a name an ancestor module declares or imports (Modules §3, MOD-16).
run_pkg_exit issue2292_ancestor_callee_ir issue2292-ancestor-callee-ir 42
run_pkg_check_build_located issue703_global_module_scope_reject 2 a "a FIELD ACCESS on a SCALAR value: \`.\` selects a struct or union field, a tuple position \`.N\`, or a struct field through a pointer (Modules §2, Types §6.1), and a scalar has no field to name"
# A QUALIFIED owner is never decided by the scalar check: `z::cfg.x` names `z`'s struct global
# (Modules §2, MOD-3) although `a` declares a scalar `cfg`. The previous head of #1309 refused it with
# the scalar class at line 2 in a. The bare `invalid` pinned here is the separate defect #1336; when
# #1336 is fixed this row becomes `run_pkg_exit issue703_global_module_scope_qualified
# issue703-global-module-scope-qualified 42`.
run_pkg_check_build_located issue703_global_module_scope_qualified 2 a
# Issue #703 residual / Modules §2, MOD-3 — a QUALIFIED scalar owner: `z::n` names the sibling `z`'s
# pub scalar global, which has no field. The parent (main e77d025e) checked both at rc 0: the read
# answered 0 (exit 34) and the store landed nowhere (exit 39).
run_pkg_check_build_located issue703_qualified_scalar_read_reject 1 a "a FIELD ACCESS on a SCALAR value: \`.\` selects a struct or union field, a tuple position \`.N\`, or a struct field through a pointer (Modules §2, Types §6.1), and a scalar has no field to name"
run_pkg_check_build_located issue703_qualified_scalar_store_reject 2 a "a FIELD ACCESS on a SCALAR value: \`.\` selects a struct or union field, a tuple position \`.N\`, or a struct field through a pointer (Modules §2, Types §6.1), and a scalar has no field to name"
# Issue #1746 / Functions §2.2, Types §4.1, §4.3, Declarations §7.1 — a QUALIFIED call's arguments are
# judged against the declaration it names, in its own module, wherever that module sorts. The parent
# (main 637366a9) checked both reject packages at rc 0 and ran them (`util::len`, an intrinsic name;
# `util::pick`) to values read off a struct passed to `x : u64`. The control passes conforming arguments,
# a struct among them whose type `util` declares, and answers 42.
run_pkg_check_build_located issue1746_qualified_arg_intrinsic_reject 3 main "type mismatch"
run_pkg_check_build_located issue1746_qualified_arg_plain_reject 3 main "type mismatch"
run_pkg_exit issue1746_qualified_arg_control issue1746-qualified-arg-control 42
# Issue #2051 / Modules §1 — the parser's memory of a function result must not outlive its file. The earlier
# head of #2253 lost module `b`'s refusal to a `return` of module `a` and answered 3 for 6.
run_pkg_check_build_located issue2051_result_mark_module_neg 3 b "a LITERAL sub-pattern of a variant payload in a \`match\` whose value is a \`str\`, a struct or another aggregate, or of a type not known here, and is used before the function returns it: not supported yet (compiler limitation, #2051) - put the \`match\` in a function that returns it, or bind the payload and compare it in statements"
# Issue #2051 / Declarations §5 — a payload component is classified by the declaration the enum's own module
# sees. A scalar of the same name in an unrelated module hid the refusal: 3 for 2. In the control the
# module's own scalars stay accepted beside unrelated structs of their names.
run_pkg_check_build_located issue2051_wide_namesake_neg 5 m "a LITERAL sub-pattern in a variant with several payload components, of which one is not known to be a scalar: not supported yet (compiler limitation, #2051) - give the variant one struct for its payload, or scalar components only"
run_pkg_exit issue2051_scalar_namesake issue2051-scalar-namesake 42
# Issue #1753 / Functions §1.4 (FN-7), Modules §2 (MOD-3), §3, §5 — an unqualified call, UFCS included,
# names the fns of the caller's own module (else its nearest declaring ancestor), never a same-named fn
# of a child module. The parent (#1755 head e43bebee) checked all three reject packages at rc 0 and ran
# them to values read off a `W` passed to the root's `get(u64)` (129, 113, SIGSEGV on x86_64; traps on
# the twins), in either module order and with a library generic `get` present. The control reaches
# each module's own `get` by UFCS and answers 42.
run_pkg_check_build_located issue1753_method_recv_reject 5 main "type mismatch"
run_pkg_check_build_located issue1753_method_recv_reject_late 4 main "type mismatch"
run_pkg_check_build_located issue1753_method_recv_reject_libgen 6 main "type mismatch"
run_pkg_exit issue1753_method_recv_scoped issue1753-method-recv-scoped 42
run_pkg_check_build_located issue2562_type_position_reject 4 main "unbound name"
run_pkg_exit issue2562_type_position issue2562-type-position 42
# #1755 review B1 / Modules §3, §5 — an unqualified call never names a same-named fn of an unrelated
# module: `pick(mk())` is judged against the root's own `pick(u64)` and refused. #1755's first head
# (e43bebee) counted `zed::pick` into an overload set, skipped the check and answered 206.
run_pkg_check_build_located issue1746_bare_call_foreign_module_reject 4 main "type mismatch"
# Issue #1657 control, Modules §4.1 — a type projected, or named through a `pub T := a::T` alias, is one
# argument of a generic instance, beside an unrelated `other::T`: the one error is the real one after it.
run_pkg_check_build_located issue1657_after_reexported_argument_reject 4 main "type mismatch"
# #1700 (Functions §2.3, Types §4.1): the struct of a field place is found by its declaration. Two modules
# declare `S` with other field types; a lookup by name judged the control by the other one's field.
run_pkg_exit issue1700_same_named_struct issue1700-same-named-struct 42
run_pkg_check_build_located issue1700_same_named_struct_reject 7 main "type mismatch"
# #1915 review / #1920 — a bare call through `f := other::h`, a binding that renames a GENERIC function
# and shadows the ancestor's own `f`, is refused at the call by `check` and `build` alike. #1915's head
# cbc4e1a5 accepted it in `check` and the build failed at the linker (undefined `other__h`, rc 14).
run_pkg_check_build_located issue1915_renamed_generic_alias_reject 2 geo__child "a call through \`f\`, an alias that renames a generic function (\`f := M::g\`, Modules §4.1), is not supported yet, #1920 — call the generic function by its own name or path"
# Issue #1922 / Modules §5, Declarations §6.2 — a listed projection binds each name in its own module, so a
# declaration, or another projection, of one of them there is a second binding. The parent accepted both
# reject packages. The control's two `twice` differ in signature, an overload set.
run_pkg_check_build_located issue1922_decl_beside_projection_reject 3 main "duplicate name"
run_pkg_check_build_located issue1922_projection_beside_projection_reject 3 main "duplicate name"
run_pkg_check_build_located issue1922_decl_beside_alias_projection_reject 3 main "duplicate name"
run_pkg_check_build_located issue1777_alias_then_projection_reject 2 main "duplicate name"
run_pkg_check_build_located issue1777_projection_then_alias_reject 2 main "duplicate name"
run_pkg_exit issue1922_projection_overload issue1922-projection-overload 42

run_tool15_manifest_handle

# The gate-of-the-gate. `scripts/callee_module_check.sh` is the ONLY check that can see a call bound to
# an unrelated module's same-named duplicate, so a silently vacuous version of it (a parser change, a
# module-name convention change) would take the whole class of defects back into the dark. Drive it
# over a synthetic declaration tree and a synthetic assembly: once with the WRONG callee (it must
# report a VIOLATION and exit nonzero) and once with the right one (it must pass).
run_callee_gate_selftest() {
  t=$(mktemp -d)
  mkdir -p "$t/src/geo"
  printf 'helper := fn() -> u64 { return 0 }\n' > "$t/src/aother.al"
  printf 'helper := fn() -> u64 { return 20 }\n' > "$t/src/geo.al"
  printf 'pub run := fn() -> u64 { return helper() + 22 }\n' > "$t/src/geo/child.al"
  printf 'geo__child__run:\n  call aother__helper\n  ret\n' > "$t/bad.s"
  printf 'geo__child__run:\n  call geo__helper\n  ret\n' > "$t/good.s"
  out=$(bash "$ROOT/scripts/callee_module_check.sh" "$t/bad.s" "$t/src" 2>&1); rc=$?
  case "$rc:$out" in
    0:*) echo "FAIL callee_gate_selftest: the gate ACCEPTED a call to an unrelated module's duplicate"; fail=1 ;;
    *VIOLATION*) echo "ok   callee_gate_selftest: reports the wrong-module callee" ;;
    *) echo "FAIL callee_gate_selftest: rc=$rc but no VIOLATION line: $out"; fail=1 ;;
  esac
  out=$(bash "$ROOT/scripts/callee_module_check.sh" "$t/good.s" "$t/src" 2>&1); rc=$?
  if [ "$rc" = 0 ]; then echo "ok   callee_gate_selftest: accepts the ancestor's declaration"; else echo "FAIL callee_gate_selftest: rejected a correct call: $out"; fail=1; fi
  rm -rf "$t"
}

## The whole-program EMITTED-CALLEE invariant over the compiler's OWN assembly (see the script's
## header): for every emitted `call`, the callee's module must be the NEAREST module on the calling
## module's §3 chain that declares that name. This is the gate none of the existing ones could be:
## fixpoint, the corpus manifest, e2e and the sweeps were all green while `driver.al`'s bare `streq`
## emitted `call aarch64__streq` (a different body), `riscv64.al`'s bare `param_find` emitted
## `call aarch64__param_find`, and `lower.al`'s bare `node_ptr` emitted `call wat__node_ptr__*`
## despite `(… node_ptr …) := lower_ctx` saying otherwise.
run_callee_gate_selftest
if [ "${ALATYR_FULL_MODULE_CHECKS:-}" = 1 ]; then
  echo "note callee_module_check: scripts/full.sh runs it as its module-checks stage, beside FIXPOINT (#1873)"
elif [ -s "$ROOT/target/gas1.s" ]; then
  if bash "$ROOT/scripts/callee_module_check.sh" "$ROOT/target/gas1.s" >"$ROOT/target/callee_check.log" 2>&1; then
    echo "ok   callee_module_check: $(grep -c '^NONPUB' "$ROOT/target/callee_check.log") reported §3 non-pub reach(es), 0 violations"
  else
    echo "FAIL callee_module_check:"; grep -E '^(VIOLATION|callee_module_check)' "$ROOT/target/callee_check.log" | head -20; fail=1
  fi
else
  echo "SKIP callee_module_check: no target/gas1.s (run scripts/fixpoint.sh first)"
fi

# The gate-of-the-gate for the TYPE invariant. `scripts/type_module_check.sh` is the only check that can
# see an emitted type identity bound to an unrelated module's same-named declaration, so a silently
# vacuous version of it takes that whole class back into the dark — and it very nearly WAS vacuous once
# already: registering only the modules that DECLARE a type made it inspect 18 of the tree's 25
# monomorphized instances, because most instances live in modules that declare no type at all. So the
# self-test asserts BOTH verdicts AND a minimum instance count on the synthetic tree.
run_type_gate_selftest() {
  t=$(mktemp -d)
  # BAD tree: `Box` declared in TWO unrelated siblings, and a generic `Cell` in `holder` — a module
  # that declares no type at all, so the scan must register EVERY module to see its instance.
  mkdir -p "$t/bad/geo"
  printf 'Box := struct { a : u64 }\n' > "$t/bad/aone.al"
  printf 'Box := struct { a : u64, b : u64 }\n' > "$t/bad/atwo.al"
  printf 'pub Cell := fn(T : type) -> type { return struct { v : T } }\n' > "$t/bad/holder.al"
  printf 'pub run := fn() -> u64 { return 0 }\n' > "$t/bad/geo/child.al"
  printf 'geo__child__run:\n  call holder__Cell__Box\n  ret\nholder__Cell__Box:\n  ret\n' > "$t/bad.s"
  # GOOD tree: the same instance over a type exactly ONE module declares (the unique-declaration
  # leniency), and that declaration is `pub` — nothing for §3 to object to.
  mkdir -p "$t/good/geo"
  printf 'pub Box := struct { a : u64 }\n' > "$t/good/aone.al"
  printf 'pub Cell := fn(T : type) -> type { return struct { v : T } }\n' > "$t/good/holder.al"
  printf 'pub run := fn() -> u64 { return 0 }\n' > "$t/good/geo/child.al"
  printf 'geo__child__run:\n  call holder__Cell__Box\n  ret\nholder__Cell__Box:\n  ret\n' > "$t/good.s"
  out=$(bash "$ROOT/scripts/type_module_check.sh" "$t/bad.s" "$t/bad" 2>&1); rc=$?
  case "$rc:$out" in
    0:*) echo "FAIL type_gate_selftest: the gate ACCEPTED an ambiguous type binding"; fail=1 ;;
    *VIOLATION*) echo "ok   type_gate_selftest: reports the ambiguous type binding" ;;
    *) echo "FAIL type_gate_selftest: rc=$rc but no VIOLATION line: $out"; fail=1 ;;
  esac
  out=$(bash "$ROOT/scripts/type_module_check.sh" "$t/good.s" "$t/good" 2>&1); rc=$?
  if [ "$rc" = 0 ]; then echo "ok   type_gate_selftest: accepts the unique declaration"; else echo "FAIL type_gate_selftest: rejected a sound instance: $out"; fail=1; fi
  # The THIRD verdict: two `pub` candidates. The resolver keeps the tail-only answer there (a lost
  # qualified head may legitimately have meant either), so the gate must REPORT, not fail — and it
  # must not report nothing, which is how this class would go dark.
  mkdir -p "$t/pubamb/geo"
  printf 'pub Box := struct { a : u64 }\n' > "$t/pubamb/aone.al"
  printf 'pub Box := struct { a : u64, b : u64 }\n' > "$t/pubamb/atwo.al"
  printf 'pub Cell := fn(T : type) -> type { return struct { v : T } }\n' > "$t/pubamb/holder.al"
  printf 'pub run := fn() -> u64 { return 0 }\n' > "$t/pubamb/geo/child.al"
  cp "$t/good.s" "$t/pubamb.s"
  out=$(bash "$ROOT/scripts/type_module_check.sh" "$t/pubamb.s" "$t/pubamb" 2>&1); rc=$?
  case "$rc:$out" in
    0:*AMBIGPUB*) echo "ok   type_gate_selftest: reports the tail-only pub ambiguity without failing" ;;
    *) echo "FAIL type_gate_selftest: pub-ambiguity verdict wrong (rc=$rc): $out"; fail=1 ;;
  esac
  # NOT VACUOUS: the accepting run must actually have inspected the instance it accepted.
  case "$out" in
    *"1 distinct monomorphized instance symbol(s) inspected"*) echo "ok   type_gate_selftest: the scan saw the instance (not vacuous)" ;;
    *) echo "FAIL type_gate_selftest: the scan inspected no instance — vacuous: $out"; fail=1 ;;
  esac
  rm -rf "$t"
}

## The whole-program EMITTED-TYPE invariant over the compiler's OWN assembly: every monomorphized
## instance symbol `<mod>__<generic>__<Targ>` must name a type declaration `<mod>` may see under
## Modules §3. On the tree this reports 25 instances and 0 violations BOTH before and after
## TYPE-ANCESTOR — `src/`s modules are all top-level siblings (there is no ancestor chain in the
## compiler's own tree at all), so unlike the CALLEE half there was no latent wrong binding here to
## find. The gate exists for what comes next: the file split creates exactly those chains.
run_type_gate_selftest
if [ "${ALATYR_FULL_MODULE_CHECKS:-}" = 1 ]; then
  echo "note type_module_check: scripts/full.sh runs it as its module-checks stage, beside FIXPOINT (#1873)"
elif [ -s "$ROOT/target/gas1.s" ]; then
  if bash "$ROOT/scripts/type_module_check.sh" "$ROOT/target/gas1.s" >"$ROOT/target/type_check.log" 2>&1; then
    echo "ok   type_module_check: $(grep -oE '^type_module_check: [0-9]+ distinct' "$ROOT/target/type_check.log" | head -1 | grep -oE '[0-9]+') monomorphized instance(s), $(grep -c '^NONPUB' "$ROOT/target/type_check.log") reported §3 non-pub reach(es), $(grep -c '^AMBIGPUB' "$ROOT/target/type_check.log") tail-only pub ambiguity/ambiguities, 0 violations"
  else
    echo "FAIL type_module_check:"; grep -E '^(VIOLATION|type_module_check)' "$ROOT/target/type_check.log" | head -20; fail=1
  fi
else
  echo "SKIP type_module_check: no target/gas1.s (run scripts/fixpoint.sh first)"
fi

exit "$fail"

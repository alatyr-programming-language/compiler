#!/usr/bin/env bash
# scripts/pre_gate.sh — the lane's pre-gate: the part of the full gate a change can reach, in minutes (#1128).
#
# ## Why
#
# A lane had two choices: `scripts/dev.sh`, fast but blind to the corpus and the sweeps, or
# `scripts/full.sh`, ~50-60 min on omen and ~2 h on the GitHub runner. A red result was therefore
# usually found in the integrator's queue, not in the lane. This script runs, against one Stage1, the
# e2e rows and the backend sweeps the change can reach, and then NAMES every full-gate stage it did not
# run. It is never a verdict: a green pre-gate means "worth a full gate", and only `full.sh` lands.
#
# ## What it picks, from the files changed since <base> (committed, staged, unstaged and untracked)
#
# - every e2e row, when the compiler can change: any `src/` file, `package.al`, or `scripts/e2e.sh`
#   (the table itself). A compiler function is not named by any fixture, so no narrower choice is
#   sound;
# - otherwise the rows that mention a selected fixture: every changed `test/**.al`, and every fixture
#   that names a changed `lib/<dir>/<module>` (`<dir>::<module>`; `lib/base`, the prelude, runs every row) or a function whose definition a hunk touches;
#   past ALATYR_PRE_GATE_MAX_FIXTURES (400) selected fixtures it runs every row instead. A selected
#   fixture no e2e row names is judged by CORPUS MANIFEST and FIXTURE EXPECT, which it does not run
#   (an added or modified one by the FIXTURE PRECHECK below): it is named as theirs, and when no
#   selected fixture has a row, no e2e runs (#1294);
# - with every row, `env_size_test` runs one part of its four (the others repeat the same self-build) unless
#   src/cli.al, src/driver.al, the runtime or the test itself changed; NOT RUN names the parts left out;
# - the sweep of each backend whose emitter changed (`src/aarch64*` a64, `src/riscv64*` rv64,
#   `src/wat*` wasm); all three for any other compiler change except the x86-only emit files that
#   scripts/sweeps.sh also exempts; none for a `lib/`- or `test/`-only change (the full gate runs them);
# - FULL GATE SELF-TEST (`scripts/full.sh --self-test`, every decider's planted rows) for any `scripts/`
#   file or a change to the lane skill (#2078);
# - FIXTURE PRECHECK (scripts/fixture_precheck.sh, #2148) when a `test/**.al` was added or modified:
#   FIXTURE EXPECT's verdict on those fixtures, observed on the four backends by Stage1;
# - a Stage1 only when a planned stage runs one, or src/, package.al or seed/ changed; otherwise the
#   NOT RUN line names STAGE1 (#2078: three runs whose plan held no stage, 918-1225 s, were nothing but it).
#
# ## Time and the run log (#2078)
#
# The verdict line carries the wall time from the start of the plan. Every run appends one row to
# `<git common dir>/alatyr-pre-gate/runs.tsv` (ALATYR_PRE_GATE_STATE overrides the directory): date
# (UTC, at the verdict), base, head (`+dirty` when the tree is), seconds, verdict, ran, host, 1-min
# load at the start, tab-separated. Stage1s are cached beside it, keyed by content, and shared by
# every worktree of the clone.
#
# ## Usage (inside `nix develop`, on omen for the timing target of <= 600 s)
#
#   bash scripts/pre_gate.sh [<base>]   base defaults to `git merge-base HEAD refs/remotes/origin/main`
#   bash scripts/pre_gate.sh --plan [<base>]   print the plan and run nothing
#   bash scripts/pre_gate.sh --self-test       the planner, on planted change sets
#   bash scripts/pre_gate.sh --stage1          Stage1 into target/debug/alatyr, from the cache or the seed
#
# Output: the plan, each stage's own output, then `pre-gate: GREEN|RED ran=<stages> not-run=<stages>`.
# Exit 0 green, 1 red, 2 could not run. Logs go to target/pre_gate/, never a shared path.
set -u
ulimit -c 0 2>/dev/null || true
export LC_ALL=C
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

PG_X86_ONLY="src/lower.al src/regalloc.al src/lower_asm.al"   # = scripts/sweeps.sh X86_ONLY
PG_MAX="${ALATYR_PRE_GATE_MAX_FIXTURES:-400}"

## The planner, pure: changed paths on stdin, one per line. Prints `e2e all|rows|none`, one
## `sweep <name>` line per sweep, in a64 rv64 wasm order, and `selftest` when a gate script or the lane
## skill changed (#2078): those are judged by FULL GATE SELF-TEST, which needs no Stage1.
pre_gate_plan() {
  local f e2e=none a64=0 rv64=0 wasm=0 x86only selftest=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in
      scripts/*|.agents/skills/alatyr-lane/*) selftest=1 ;;
    esac
    case "$f" in
      src/aarch64.al|src/aarch64/*) e2e=all; a64=1 ;;
      src/riscv64.al|src/riscv64/*) e2e=all; rv64=1 ;;
      src/wat.al|src/wat/*) e2e=all; wasm=1 ;;
      src/*|package.al)
        e2e=all; x86only=0
        for w in $PG_X86_ONLY; do [ "$f" = "$w" ] && x86only=1; done
        [ "$x86only" = 1 ] || { a64=1; rv64=1; wasm=1; } ;;
      scripts/e2e.sh) e2e=all ;;
      # lib/base is the ambient prelude: it reaches every program, so every row runs. Any other
      # lib/<dir>/<m>.al is reached through `<dir>::<m>` (std::channel, alloc::hashmap).
      lib/base/*) e2e=all ;;
      lib/*.al|test/*.al) [ "$e2e" = all ] || e2e=rows ;;
    esac
  done
  echo "e2e $e2e"
  [ "$a64" = 0 ] || echo "sweep a64"
  [ "$rv64" = 0 ] || echo "sweep rv64"
  [ "$wasm" = 0 ] || echo "sweep wasm"
  [ "$selftest" = 0 ] || echo "selftest"
}

## The rows an `e2e all` plan leaves to the full gate, pure: changed paths on stdin, `!<row>` lines for
## ALATYR_E2E_FILTER_FILE out. `env_size_test` repeats ONE self-build eight times for confidence, in four parts,
## and the four were half of the suite's row-seconds (1414 of 2920 s, omen, 2026-12-26). Part 1 (every other check
## of that script and two of the builds) stays; parts 2-4 stay too when the change reaches the spawn path or the
## test.
pre_gate_e2e_left() {
  local f
  while IFS= read -r f; do
    case "$f" in src/cli.al|src/cli/*|src/driver.al|src/rt.al|src/rt/*|src/host.al|scripts/env_size_test.sh|scripts/e2e.sh) return 0 ;; esac
  done
  printf '!ext_test env_size_test part-%s-of-4\n' 2 3 4
}

## Whether this run builds (or reuses) a Stage1, pure (#2078): $1 the e2e plan after the row selection,
## $2 the planned sweeps, $3 1 when the FIXTURE PRECHECK runs (#2148: it observes with Stage1), changed
## paths on stdin. Prints `stage1 need` or `stage1 skip`. Stage1 is a
## function of src/, package.al and the seed alone, so when none of them changed it is the base's Stage1,
## which the base's own landing gate built; and when no planned stage runs it, building it judges nothing
## this change can reach. The week of 2026-12-11 measured three pre-gates whose plan held no stage at
## 918-1225 s, every second of it that Stage1 (`ran=stage1`).
pre_gate_stage1_need() {
  local e2e="$1" sweeps="$2" f need=0
  [ "$e2e" = none ] || need=1
  [ "${3:-0}" = 0 ] || need=1
  [ -z "${sweeps// /}" ] || need=1
  while IFS= read -r f; do
    case "$f" in src/*|package.al|seed/*) need=1 ;; esac
  done
  if [ "$need" = 1 ]; then echo "stage1 need"; else echo "stage1 skip"; fi
}

## Where runs are recorded and Stage1s cached (#2078): the clone's git common dir, which every worktree
## of one clone shares (on omen ~/Documents/alatyr-programming-language/compiler/.git/alatyr-pre-gate/),
## so a Stage1 one lane built is reused by the next lane on the same src/, and one log holds every
## lane's runs. ALATYR_PRE_GATE_STATE overrides it.
pre_gate_state() {
  [ -z "${ALATYR_PRE_GATE_STATE:-}" ] || { printf '%s\n' "$ALATYR_PRE_GATE_STATE"; return; }
  local c; c="$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  printf '%s\n' "$c/alatyr-pre-gate"
}

## Stage1 into target/debug/alatyr, from the clone's cache or the seed (#2078). $1 the build log. Run in
## $ROOT. Returns 0 built, 3 reused, 1 the seed could not build the tree. `--stage1` runs it alone, for
## scripts/fixture_precheck.sh (#2148).
## The seed build is single-threaded and dominates the pre-gate: measured 431 s on omen at load 4-7
## (2026-10-30). Stage1 is a function of src/, package.al and the seed alone (the stdlib is read from the
## tree at run time: e2e links lib/ beside its compiler snapshot), so a Stage1 built from the same bytes
## is reused, keyed by the content of those inputs, uncommitted edits included. The cache is the clone's
## (#2078: $STATE/stage1/, shared by every worktree), so a lane's first run on a lib/ or test/ change
## reuses the Stage1 another lane built on the same base; it keeps the 8 newest.
pre_gate_stage1() {
  local blog="$1" state key cache tmp
  state="$(pre_gate_state)" || state="$ROOT/target/pre_gate_state"
  key="$( { find src -type f | sort | xargs sha256sum; sha256sum package.al seed/alatyr; } | sha256sum | cut -c1-16)"
  cache="$state/stage1/$key"
  if [ -x "$cache/alatyr" ] && mkdir -p target/debug && cp "$cache/alatyr" target/debug/alatyr.pg.$$ 2>/dev/null &&
     mv -f target/debug/alatyr.pg.$$ target/debug/alatyr; then
    echo "  Stage1 reused from $cache (same src/, package.al, seed)"
    return 3
  fi
  rm -f target/debug/alatyr target/debug/alatyr.pg.$$
  if ! ./seed/alatyr build package.al > "$blog" 2>&1 || [ ! -x target/debug/alatyr ]; then return 1; fi
  # Published by one rename, so a lane reading the cache never sees half a binary; a lost race keeps
  # the winner's copy, which is built from the same bytes.
  tmp="$state/stage1/.tmp.$$"
  { mkdir -p "$tmp" && cp target/debug/alatyr "$tmp/alatyr" && { [ -e "$cache" ] || mv "$tmp" "$cache"; }
    rm -rf "$tmp"
    ls -1t "$state/stage1" | tail -n +9 | while IFS= read -r old; do rm -rf "${state:?}/stage1/$old"; done
  } 2>/dev/null || echo "  (could not publish Stage1 to $cache)"
  echo "  Stage1 built by the seed and published to $cache"
  return 0
}

## One row of runs.tsv, pure: date base head seconds verdict ran host load1, tab-separated, one line.
## `scripts/metrics.sh` reads it by column NUMBER, so a new column goes at the end, never between.
pre_gate_row() {
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" "$(printf '%s' "$6" | tr '\t\n' '  ')" "$7" "$8"
}
PG_TSV_HEADER='# date	base	head	seconds	verdict	ran	host	load1 — one row per scripts/pre_gate.sh run (#2078)'

## The fixtures a `test/`/`lib/` change selects, as e2e row substrings (path under test/, no `.al`).
## $1 base; changed paths on stdin.
pre_gate_fixtures() {
  local base="$1" f names=() mods=() n
  while IFS= read -r f; do
    case "$f" in
      test/*.al) [ -f "$ROOT/$f" ] && { n="${f#test/}"; echo "${n%.al}"; } ;;
      lib/*.al)
        n="${f#lib/}"; mods+=("${n%%/*}::$(basename "$f" .al)")
        # the function each hunk sits in (git's hunk header) and every definition a hunk adds or drops
        while IFS= read -r n; do names+=("$n"); done < <(
          { git -C "$ROOT" diff -U0 "$base" -- "$f" | sed -nE 's/^@@ [^@]* @@ (pub )?([A-Za-z_][A-Za-z0-9_]*) *:=.*/\2/p'
            git -C "$ROOT" diff -U0 "$base" -- "$f" | sed -nE 's/^[-+](pub )?([A-Za-z_][A-Za-z0-9_]*) *:= *(@[a-z(),]+ *)?fn.*/\2/p'
          } | sort -u) ;;
    esac
  done
  [ "${#mods[@]}" -gt 0 ] || return 0
  local pat="" m
  for m in "${mods[@]}" "${names[@]}"; do pat="$pat|$m"; done
  # -w (whole words) rather than \b, which git grep -E does not honour on every platform
  git -C "$ROOT" grep -lwE "${pat#|}" -- 'test/*.al' 'test/**/*.al' 2>/dev/null |
    sed -e 's#^test/##' -e 's#\.al$##' | sort -u
}

## The e2e plan for the selected fixtures, pure: $1 the e2e rows (ALATYR_E2E_LIST_ROWS=1 scripts/e2e.sh),
## $2 the selected fixtures, $3 the cap. Prints `e2e rows|all|none`, then `row <name>` for each fixture
## some row names (by substring, as e2e.sh's filter matches) and `corpus <name>` for each that none
## names. A fixture only CORPUS MANIFEST and FIXTURE EXPECT judge has no row, and e2e.sh rightly refuses
## a filter that keeps none, so a set of such fixtures plans `e2e none` instead of a red pre-gate (#1294).
pre_gate_select() {
  local rows="$1" sel="$2" max="$3" f n=0 nrow=0 out=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    n=$((n + 1))
    if grep -qF -- "$f" "$rows"; then nrow=$((nrow + 1)); out="${out}row $f"$'\n'; else out="${out}corpus $f"$'\n'; fi
  done < "$sel"
  if [ "$n" -gt "$max" ]; then echo "e2e all"; elif [ "$nrow" = 0 ]; then echo "e2e none"; else echo "e2e rows"; fi
  printf '%s' "$out"
}

## All changed paths since $1: committed, staged, unstaged, untracked.
pre_gate_changed() {
  { git -C "$ROOT" diff --name-only "$1"
    git -C "$ROOT" ls-files --others --exclude-standard; } | sort -u
}

## Every stage heading of a full.sh text on stdin, one per line: `echo "### NAME (…) ###"` or with single
## quotes. The NOT RUN line is built from it, so a heading it misses silently drops a stage from that list.
pre_gate_headings() {
  sed -nE "s/^echo [\"']### ([A-Za-z0-9 .-]+[A-Za-z0-9]).*/\\1/p"
}

pre_gate_self_test() {
  local bad=0 got want
  t() { got="$(printf '%s\n' $2 | pre_gate_plan | tr '\n' ' ')"; want="$3"
        if [ "$got" = "$want" ]; then echo "  ok   $1"; else echo "  FAIL $1: got '$got' want '$want'"; bad=1; fi; }
  t 'docs only: nothing to run' 'README.md docs/x.md' 'e2e none '
  t 'a fixture: its rows, no sweep' 'test/foo.al' 'e2e rows '
  t 'a lib module: rows, no sweep' 'lib/std/io.al' 'e2e rows '
  t 'the prelude reaches every program: all rows' 'lib/base/option.al' 'e2e all '
  t 'an alloc module: rows' 'test/x.al lib/alloc/hashmap.al' 'e2e rows '
  t 'the prelude after a rows-change: all' 'lib/std/io.al lib/base/slice.al' 'e2e all '
  t 'the riscv64 emitter: all rows + its sweep' 'src/riscv64.al' 'e2e all sweep rv64 '
  t 'an aarch64 sub-file: all rows + its sweep' 'src/aarch64/emit.al' 'e2e all sweep a64 '
  t 'the wat emitter + a fixture' 'test/foo.al src/wat.al' 'e2e all sweep wasm '
  t 'x86-only emit file: all rows, no sweep' 'src/lower.al' 'e2e all '
  t 'front end: all rows + every sweep' 'src/sema.al' 'e2e all sweep a64 sweep rv64 sweep wasm '
  t 'the e2e table: all rows + the gate self-test' 'scripts/e2e.sh' 'e2e all selftest '
  t 'package.al: everything' 'package.al' 'e2e all sweep a64 sweep rv64 sweep wasm '
  t 'a rows-change after an all-change stays all' 'src/lower.al test/x.al' 'e2e all '
  t 'a gate script: the gate self-test, no e2e' 'scripts/queue.sh' 'e2e none selftest '
  t 'the lane skill: the gate self-test' '.agents/skills/alatyr-lane/SKILL.md' 'e2e none selftest '
  t 'another skill: nothing' '.agents/skills/alatyr-integrate/SKILL.md' 'e2e none '
  # The rows an `e2e all` plan leaves to the full gate: the repeated self-builds, unless the change reaches them.
  left() { got="$(printf '%s\n' $2 | pre_gate_e2e_left | grep -c .)"
           if [ "$got" = "$3" ]; then echo "  ok   e2e left: $1"; else echo "  FAIL e2e left: $1: got $got rows want $3"; bad=1; fi; }
  left 'a lowering change: three repeats' 'src/lower.al test/x.al' 3
  left 'the spawn path: none' 'src/lower.al src/cli.al' 0
  left 'the runtime: none' 'src/rt.al' 0
  left 'the test itself: none' 'scripts/env_size_test.sh' 0
  got="$(printf 'src/x.al\n' | pre_gate_e2e_left | sed 's/^!//' | grep -xFf - "$ROOT/scripts/e2e.sh" | sort -u | grep -c .)"
  if [ "$got" = 3 ]; then echo "  ok   e2e left: each is a row of the real table"
  else echo "  FAIL e2e left: $got of 3 are rows of scripts/e2e.sh"; bad=1; fi
  # Whether a Stage1 is built (#2078): only when a planned stage runs one or one of its inputs changed.
  s1() { got="$(printf '%s\n' $4 | pre_gate_stage1_need "$2" "$3")"
         if [ "$got" = "stage1 $5" ]; then echo "  ok   stage1: $1"; else echo "  FAIL stage1: $1: got '$got' want 'stage1 $5'"; bad=1; fi; }
  s1 'docs only: skip' none '' 'README.md docs/x.md' skip
  s1 'scripts only: skip' none '' 'scripts/queue.sh .agents/skills/alatyr-lane/SKILL.md' skip
  s1 'nothing changed: skip' none '' '' skip
  s1 'e2e rows: need' rows '' 'test/x.al' need
  s1 'every row: need' all '' 'scripts/e2e.sh' need
  s1 'a sweep alone: need' none 'a64 ' 'docs/x.md' need
  s1 'the seed changed, no stage planned: need' none '' 'seed/alatyr' need
  s1 'package.al, no stage planned: need' none '' 'package.al' need
  s1 'a src file, no stage planned: need' none '' 'src/x.al' need
  got="$(printf 'test/x.al\n' | pre_gate_stage1_need none '' 1)"
  if [ "$got" = 'stage1 need' ]; then echo "  ok   stage1: a fixture only the pre-check judges: need (#2148)"
  else echo "  FAIL stage1: the fixture pre-check observes with Stage1: got '$got'"; bad=1; fi
  got="$(pre_gate_row 2026-12-11T10:00:00Z b h 42 GREEN $'selftest\te2e:all\nstage1' omen 4.5)"
  if [ "$got" = "$(printf '2026-12-11T10:00:00Z\tb\th\t42\tGREEN\tselftest e2e:all stage1\tomen\t4.5')" ] && [ "$(printf '%s\n' "$got" | grep -c '')" = 1 ]
  then echo "  ok   row: eight tab-separated columns on one line, a tab or newline in ran= folded"
  else echo "  FAIL row: got '$got'"; bad=1; fi
  got="$(printf '%s\n' 'echo "### E2E ###"' "echo '### FMT CORPUS (every file) ###'" 'echo "### SIGN CENSUS (self-test) ###"' \
    '  echo "### NOT A STAGE ###"' 'echo "plain"' | pre_gate_headings | tr '\n' '|')"
  if [ "$got" = 'E2E|FMT CORPUS|SIGN CENSUS|' ]; then echo "  ok   headings: double- and single-quoted, not indented ones"
  else echo "  FAIL headings: got '$got'"; bad=1; fi
  n="$(pre_gate_headings < "$ROOT/scripts/full.sh" | wc -l | tr -d ' ')"
  m="$(grep -cE "^echo [\"']### " "$ROOT/scripts/full.sh")"
  if [ "$n" = "$m" ] && [ "$n" -gt 0 ]; then echo "  ok   headings: all $n of full.sh's stage lines parsed"
  else echo "  FAIL headings: parsed $n of $m stage lines in full.sh"; bad=1; fi
  # The fixture selection, on a scratch repository in this checkout's target/: a module user, a
  # caller of the function a hunk touches, a changed fixture, and one bystander that must stay out.
  local r="$ROOT/target/pre_gate_selftest"
  rm -rf "$r"; mkdir -p "$r/lib/alloc" "$r/test/sub"
  printf 'pub grow := fn(x : u64) -> u64 {\n  x + 1\n}\n' > "$r/lib/alloc/vec.al"
  printf 'main := fn() -> u64 { alloc::vec::len(1) }\n' > "$r/test/user.al"
  printf 'main := fn() -> u64 { grow(1) }\n' > "$r/test/sub/caller.al"
  printf 'main := fn() -> u64 { 42 }\n' > "$r/test/edited.al"
  printf 'main := fn() -> u64 { regrow(1) }\n' > "$r/test/bystander.al"
  ( cd "$r" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm base ) || bad=1
  printf 'pub grow := fn(x : u64) -> u64 {\n  x + 2\n}\n' > "$r/lib/alloc/vec.al"
  printf 'main := fn() -> u64 { 41 }\n' > "$r/test/edited.al"
  got="$(printf 'lib/alloc/vec.al\ntest/edited.al\n' | ROOT="$r" pre_gate_fixtures HEAD | sort | tr '\n' ' ')"
  want='edited sub/caller user '
  if [ "$got" = "$want" ]; then echo "  ok   fixtures: module user, function caller, edited fixture; not the bystander"
  else echo "  FAIL fixtures: got '$got' want '$want'"; bad=1; fi
  rm -rf "$r"
  # The e2e plan for the selected fixtures (#1294): a fixture no row names is the corpus's, and a set of
  # only those plans no e2e rather than a filter e2e.sh refuses ("no row matches the filter").
  mkdir -p "$r"
  printf '%s\n' 'run issue12_ok 42' 'build_reject_has issue13_rej needle' > "$r/rows"
  sel() { printf '%s\n' "$@" | grep -v '^$' > "$r/sel"; pre_gate_select "$r/rows" "$r/sel" 2 | tr '\n' ' '; }
  for c in "a fixture a row names: rows|issue12_ok|e2e rows row issue12_ok " \
           "only fixtures no row names: no e2e, each named|issue99_corpus|e2e none corpus issue99_corpus " \
           "mixed: rows for the named, the rest the corpus's|issue13_rej issue98_corpus|e2e rows row issue13_rej corpus issue98_corpus " \
           "past the cap: every row|issue12_ok issue13_rej issue97_corpus|e2e all row issue12_ok row issue13_rej corpus issue97_corpus " \
           "nothing selected: no e2e||e2e none "; do
    IFS='|' read -r name fx want <<< "$c"
    # shellcheck disable=SC2086
    got="$(sel $fx)"
    if [ "$got" = "$want" ]; then echo "  ok   select: $name"; else echo "  FAIL select: $name: got '$got' want '$want'"; bad=1; fi
  done
  rm -rf "$r"
  # The driver, end to end in --plan mode, on a scratch repository whose e2e table names no row for a new
  # fixture: the plan is `e2e=none`, never the filter that e2e.sh refuses (the parent planned `rows`).
  mkdir -p "$r/scripts" "$r/test"
  cp "$ROOT/scripts/pre_gate.sh" "$ROOT/scripts/fixture_precheck.sh" "$r/scripts/"
  printf '#!/usr/bin/env bash\n[ -n "${ALATYR_E2E_LIST_ROWS:-}" ] && echo "run old 42"\n' > "$r/scripts/e2e.sh"
  printf 'echo "### E2E ###"\necho "### CORPUS MANIFEST ###"\n' > "$r/scripts/full.sh"
  printf 'main := fn() -> u64 { 42 }\n' > "$r/test/old.al"
  ( cd "$r" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm base ) || bad=1
  printf 'main := fn() -> u64 { 42 }\n## expect: run 42\n' > "$r/test/corpus_only.al"
  got="$(bash "$r/scripts/pre_gate.sh" --plan HEAD 2>&1 | sed -n 's/^pre-gate: plan //p')"
  if [ "$got" = 'e2e=none sweeps=none fixture-precheck' ]; then echo "  ok   driver: a new fixture no row names plans no e2e, and the fixture pre-check (#2148)"
  else echo "  FAIL driver: a new fixture no row names: got '$got' want 'e2e=none sweeps=none fixture-precheck'"; bad=1; fi
  printf '\n' >> "$r/test/old.al"
  got="$(bash "$r/scripts/pre_gate.sh" --plan HEAD 2>&1 | sed -n 's/^pre-gate: plan //p')"
  if [ "$got" = 'e2e=rows (1 fixtures: old …) sweeps=none fixture-precheck' ]; then echo "  ok   driver: beside an edited fixture with a row, only that row runs"
  else echo "  FAIL driver: mixed: got '$got'"; bad=1; fi
  # The driver in run mode (#2078), on the same scratch repository, which has no seed: a docs-only change
  # builds no Stage1, says so on NOT RUN, and appends a GREEN row to the clone's runs.tsv; a changed gate
  # script runs the gate self-test, and a planted failing decider there is RED, in the verdict and the row.
  ( cd "$r" && git checkout -q -- test && rm -f test/corpus_only.al && mkdir -p docs && echo x > docs/x.md )
  out="$(env -u ALATYR_PRE_GATE_STATE bash "$r/scripts/pre_gate.sh" HEAD 2>&1)"; rc=$?
  tsv="$r/.git/alatyr-pre-gate/runs.tsv"
  if [ "$rc" = 0 ] && printf '%s\n' "$out" | grep -qE '^pre-gate: GREEN in [0-9]+s ran=none red=none$' &&
     printf '%s\n' "$out" | grep -q '^pre-gate: NOT RUN .*STAGE1(no_src' && [ ! -e "$r/target/debug/alatyr" ] &&
     [ "$(grep -vc '^#' "$tsv" 2>/dev/null)" = 1 ] && [ "$(grep -v '^#' "$tsv" | awk -F'\t' '{ print NF, $5, $6 }')" = '8 GREEN none' ]
  then echo "  ok   run: docs only builds no Stage1, names it NOT RUN, and logs one GREEN row in the clone's runs.tsv"
  else echo "  FAIL run: docs only: rc $rc, out: $(printf '%s' "$out" | tail -3 | tr '\n' '|') tsv: $(tr '\t\n' ',|' < "$tsv" 2>/dev/null)"; bad=1; fi
  printf '%s\n' '[ "${1:-}" = --self-test ] && { echo "FAIL planted decider"; exit 1; }' 'echo "### FULL GATE SELF-TEST ###"' \
    'echo "### E2E ###"' > "$r/scripts/full.sh"
  out="$(env -u ALATYR_PRE_GATE_STATE bash "$r/scripts/pre_gate.sh" HEAD 2>&1)"; rc=$?
  if [ "$rc" = 1 ] && printf '%s\n' "$out" | grep -qE '^pre-gate: RED in [0-9]+s ran=selftest red=selftest$' &&
     [ "$(grep -v '^#' "$tsv" | tail -1 | cut -f5)" = RED ]
  then echo "  ok   run: a changed gate script runs the gate self-test, and its planted failure is RED, row too"
  else echo "  FAIL run: planted self-test failure: rc $rc, out: $(printf '%s' "$out" | tail -3 | tr '\n' '|')"; bad=1; fi
  sed -i.bak 1d "$r/scripts/full.sh" && rm -f "$r/scripts/full.sh.bak"
  out="$(env -u ALATYR_PRE_GATE_STATE bash "$r/scripts/pre_gate.sh" HEAD 2>&1)"; rc=$?
  if [ "$rc" = 0 ] && printf '%s\n' "$out" | grep -qE '^pre-gate: GREEN in [0-9]+s ran=selftest red=none$' &&
     ! printf '%s\n' "$out" | grep -q '^pre-gate: NOT RUN .*FULL_GATE_SELF-TEST'
  then echo "  ok   run: a passing gate self-test is GREEN and leaves the NOT RUN list"
  else echo "  FAIL run: passing self-test: rc $rc, out: $(printf '%s' "$out" | tail -3 | tr '\n' '|')"; bad=1; fi
  rm -rf "$r"
  echo "pre_gate self-test: $([ "$bad" = 0 ] && echo PASS || echo FAIL)"
  return "$bad"
}

mode=run
case "${1:-}" in
  --self-test) pre_gate_self_test; exit $? ;;
  --stage1) cd "$ROOT" || exit 2; mkdir -p target; pre_gate_stage1 target/pre_gate_stage1.log; rc=$?
            [ "$rc" != 1 ] || { tail -20 target/pre_gate_stage1.log; echo "pre-gate: the seed could not build the tree"; exit 1; }
            exit 0 ;;
  --plan) mode=plan; shift ;;
esac
cd "$ROOT" || exit 2
base="${1:-}"
if [ -z "$base" ]; then
  base="$(git merge-base HEAD refs/remotes/origin/main 2>/dev/null)" || { echo "pre-gate: no merge-base with refs/remotes/origin/main; pass <base>"; exit 2; }
fi
git rev-parse --verify --quiet "$base^{commit}" >/dev/null || { echo "pre-gate: base '$base' does not resolve"; exit 2; }

# The clock starts before the plan: listing the e2e rows is part of what a lane waits for (#2078).
s0=$(date +%s)
load0="$(cut -d' ' -f1 /proc/loadavg 2>/dev/null || uptime | sed -E 's/.*load averages?: *([0-9.,]+).*/\1/; s/,$//')"
LOG="$ROOT/target/pre_gate"; rm -rf "$LOG"; mkdir -p "$LOG"
pre_gate_changed "$base" > "$LOG/changed"
plan="$(pre_gate_plan < "$LOG/changed")"
e2e="$(printf '%s\n' "$plan" | sed -n 's/^e2e //p')"
sweeps="$(printf '%s\n' "$plan" | sed -n 's/^sweep //p' | tr '\n' ' ')"
selftest=0; ! printf '%s\n' "$plan" | grep -qx selftest || selftest=1
if [ "$e2e" = rows ]; then
  pre_gate_fixtures "$base" < "$LOG/changed" > "$LOG/selected"
  ALATYR_E2E_LIST_ROWS=1 bash scripts/e2e.sh > "$LOG/rows" 2> "$LOG/rows.err" && [ -s "$LOG/rows" ] ||
    { cat "$LOG/rows.err"; echo "pre-gate: ALATYR_E2E_LIST_ROWS=1 scripts/e2e.sh listed no rows"; exit 2; }
  pre_gate_select "$LOG/rows" "$LOG/selected" "$PG_MAX" > "$LOG/select"
  e2e="$(sed -n 's/^e2e //p' "$LOG/select")"
  sed -n 's/^row //p' "$LOG/select" > "$LOG/fixtures"
  sed -n 's/^corpus //p' "$LOG/select" > "$LOG/corpus_only"
  nf="$(grep -c '' "$LOG/selected")"
  [ "$e2e" != all ] || echo "pre-gate: $nf fixtures selected (> $PG_MAX): every row"
  nc="$(grep -c '' "$LOG/corpus_only")"
  [ "$e2e" = all ] || [ "$nc" = 0 ] || echo "pre-gate: $nc selected fixture(s) no e2e row names; the FIXTURE PRECHECK judges the added and modified ones, and CORPUS MANIFEST and FIXTURE EXPECT the rest (NOT RUN below): $(head -8 "$LOG/corpus_only" | tr '\n' ' ')…"
fi
# The FIXTURE PRECHECK (#2148): FIXTURE EXPECT's verdict on every fixture added or modified since <base>,
# whatever else the plan holds (the full gate stops its serial run on the same red).
bash scripts/fixture_precheck.sh --select "$base" > "$LOG/precheck_fixtures" 2> "$LOG/precheck_select.err" ||
  { cat "$LOG/precheck_select.err"; echo "pre-gate: scripts/fixture_precheck.sh --select failed"; exit 2; }
precheck=0; [ ! -s "$LOG/precheck_fixtures" ] || precheck=1
echo "pre-gate: base $(git rev-parse --short "$base"), $(grep -c '' "$LOG/changed") changed path(s)"
echo "pre-gate: plan e2e=$e2e$([ "$e2e" = rows ] && echo " ($(grep -c '' "$LOG/fixtures") fixtures: $(head -8 "$LOG/fixtures" | tr '\n' ' ')…)") sweeps=${sweeps:-none}$([ "$selftest" = 0 ] || echo ' selftest')$([ "$precheck" = 0 ] || echo ' fixture-precheck')"
stage1="$(pre_gate_stage1_need "$e2e" "$sweeps" "$precheck" < "$LOG/changed" | sed 's/^stage1 //')"
[ "$stage1" = need ] || echo "pre-gate: no Stage1: no src/, package.al or seed/ change, and no planned stage runs one"
[ "$mode" = run ] || exit 0

ran=(); red=()
STATE="$(pre_gate_state)" || STATE="$ROOT/target/pre_gate_state"
## The verdict line, and its row in $STATE/runs.tsv. $1 GREEN|RED; the row is appended whatever the
## verdict, and a log that cannot be written is said, never a changed exit status.
pre_gate_finish() {
  local secs=$(( $(date +%s) - s0 )) head row
  echo "pre-gate: $1 in ${secs}s ran=${ran[*]:-none} red=${red[*]:-none}"
  head="$(git rev-parse HEAD)"; [ -z "$(git status --porcelain --untracked-files=normal)" ] || head="$head+dirty"
  row="$(pre_gate_row "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(git rev-parse "$base")" "$head" "$secs" "$1" "${ran[*]:-none}" "$(hostname -s 2>/dev/null || hostname)" "$load0")"
  { mkdir -p "$STATE" && { [ -s "$STATE/runs.tsv" ] || printf '%s\n' "$PG_TSV_HEADER" > "$STATE/runs.tsv"; } &&
    printf '%s\n' "$row" >> "$STATE/runs.tsv"; } 2>/dev/null ||
    echo "pre-gate: could not append the run to $STATE/runs.tsv"
}
if [ "$selftest" = 1 ]; then
  # A gate script or the lane skill changed: the gate's own first stage, the planted self-tests of every
  # decider. It runs before Stage1, which it does not need, so a broken decider is red in seconds.
  echo "### FULL GATE SELF-TEST ###"
  bash scripts/full.sh --self-test > "$LOG/selftest.log" 2>&1
  rc=$?
  grep -E '^(FAIL|.*self-test: (PASS|FAIL))' "$LOG/selftest.log" | tail -12
  ran+=(selftest); [ "$rc" = 0 ] || red+=(selftest)
fi
if [ "$stage1" = need ]; then
echo "### STAGE1 ###"
pre_gate_stage1 "$LOG/stage1.log"; rc=$?
case "$rc" in
  0) ran+=(stage1) ;;
  3) ran+=(stage1:cached) ;;
  *) tail -20 "$LOG/stage1.log"; echo "pre-gate: the seed could not build the tree"
     ran+=(stage1); red+=(stage1); pre_gate_finish RED; exit 1 ;;
esac
fi
if [ "$precheck" = 1 ]; then
  # On this run's Stage1 (target/debug/alatyr, newer than src/ and lib/), before the e2e rows: minutes.
  echo "### FIXTURE PRECHECK ###"
  ALATYR_CORPUS_CC="$ROOT/target/debug/alatyr" bash scripts/fixture_precheck.sh "$base" > "$LOG/precheck.log" 2>&1
  rc=$?
  grep -E '^(fixture precheck: |  GATE: )' "$LOG/precheck.log" | head -40
  ran+=(fixture-precheck); [ "$rc" = 0 ] || red+=(fixture-precheck)
fi
if [ "$e2e" != none ]; then
  echo "### E2E ($e2e) ###"
  if [ "$e2e" = rows ]; then
    ALATYR_E2E_REBUILD=stale ALATYR_E2E_FILTER_FILE="$LOG/fixtures" bash scripts/e2e.sh > "$LOG/e2e.log" 2>&1
  else
    pre_gate_e2e_left < "$LOG/changed" > "$LOG/e2e_left"
    if [ -s "$LOG/e2e_left" ]; then
      ALATYR_E2E_REBUILD=stale ALATYR_E2E_FILTER_FILE="$LOG/e2e_left" bash scripts/e2e.sh > "$LOG/e2e.log" 2>&1
    else
      ALATYR_E2E_REBUILD=stale bash scripts/e2e.sh > "$LOG/e2e.log" 2>&1
    fi
  fi
  rc=$?
  grep -E '^(FAIL|\*\*\* e2e)' "$LOG/e2e.log" | head -30
  ran+=("e2e:$e2e"); [ "$rc" = 0 ] || red+=(e2e)
fi
for s in $sweeps; do
  echo "### SWEEP $s ###"
  ALATYR_SWEEP_CC="$ROOT/target/debug/alatyr" bash "scripts/${s}_sweep.sh" > "$LOG/$s.log" 2>&1
  rc=$?
  grep -E '^(WRONG|FAIL|.*sweep.*(match|wrong|PASS|FAIL))' "$LOG/$s.log" | tail -8
  ran+=("sweep:$s"); [ "$rc" = 0 ] || red+=("sweep:$s")
done
# Every full-gate stage, by its own heading, less the two this script covers: the list cannot go stale.
# FULL GATE SELF-TEST leaves the list only when this run ran it.
covered='E2E|SWEEPS'; [ "$selftest" = 0 ] || covered="$covered|FULL GATE SELF-TEST"
[ "$precheck" = 0 ] || covered="$covered|FIXTURE PRECHECK"
not_run="$(pre_gate_headings < scripts/full.sh | grep -vxE "$covered" | sed 's/ /_/g' | tr '\n' ' ')"
[ "$e2e" = all ] || not_run="E2E(rest) $not_run"
[ ! -s "$LOG/e2e_left" ] || not_run="E2E($(sed 's/^!ext_test //' "$LOG/e2e_left" | tr ' \n' '_,' | sed 's/,$//')) $not_run"
for s in a64 rv64 wasm; do case " $sweeps " in *" $s "*) ;; *) not_run="sweep:$s $not_run" ;; esac; done
# A skipped Stage1 is said by name (#2078): the base's Stage1, which no planned stage needed.
[ "$stage1" = need ] || not_run="STAGE1(no_src/package.al/seed_change,_no_stage_uses_it) $not_run"
verdict=GREEN; [ "${#red[@]}" = 0 ] || verdict=RED
pre_gate_finish "$verdict"
echo "pre-gate: NOT RUN (the full gate runs them): $not_run"
[ "$verdict" = GREEN ]

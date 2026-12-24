#!/usr/bin/env bash
# scripts/fixture_precheck.sh — the FIXTURE EXPECT verdict on the fixtures a change adds or modifies, in
# minutes, before the expensive stages (#2148, epic #2070).
#
# ## Why
#
# PR #2140 took three ~3-hour solo lands on omen, each red only at FIXTURE EXPECT, ~2 hours in, for its two
# NEW fixtures: no `## expect:` and no corpus.manifest row (`unstated=2`); a `main` with parameters, so
# wasm stopped at `assemble` (`unlisted=2`); `## expect: run 42` beside an e2e row `check_accept` (`(a)=2`).
# Each of these depends only on the changed fixtures, so this script observes those alone on the four
# backends (scripts/corpus_manifest.sh --observe: the walk's own obs_* code) and runs FIXTURE EXPECT's
# verdict on them alone (scripts/fixture_expect.sh --gate --only). There is one source of truth for both
# halves, and only the selection here is new.
#
# Its findings are a subset of FIXTURE EXPECT's on the same tree: the same decider, on the same fixtures,
# from the same observation code. Only the table-wide findings (another fixture's orphan row, an issue no
# row names) are left to the full stage. So a red here means FIXTURE EXPECT is red, and scripts/full.sh
# stops its serial run on it. A green here is not that stage's green.
#
# ## What it selects
#
# Every `test/**.al` added or modified since <base> (committed, staged, unstaged and untracked; a
# rename counts as added; a deleted fixture is nothing to observe).
#
# ## Usage (inside `nix develop`; the observation needs the cross tools and a compiler)
#
#   bash scripts/fixture_precheck.sh [<base>]   base defaults to `git merge-base refs/remotes/origin/main HEAD`
#   bash scripts/fixture_precheck.sh --select <base>   print the selection and run nothing (pre_gate.sh)
#   bash scripts/fixture_precheck.sh --self-test   the selection and the verdict, on planted fixtures
#
# The compiler is ALATYR_CORPUS_CC (corpus_manifest.sh's own variable; pre_gate.sh passes the Stage1 it
# installed), else Stage1 put into target/debug/alatyr by `scripts/pre_gate.sh --stage1`: from the clone's
# cache, keyed by the content of src/, package.al and the seed, or built by the seed and published there.
# Output: the selected fixtures, FIXTURE EXPECT's `GATE:` line, one `fixture precheck: FINDING <class>
# <item>` line per finding, then `fixture precheck: GREEN|RED fixtures=<n> in <s>s`, or `… NONE` when
# nothing was selected. Exit 0 green or none, 1 red, 2 could not run. Logs go to target/fixture-precheck/.
set -u
ulimit -c 0 2>/dev/null || true
export LC_ALL=C
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

## The fixtures to judge, pure over git: $1 base. One `test/….al` per line, sorted, only files that exist.
fp_select() {
  { git -C "$ROOT" diff --name-only --no-renames --diff-filter=AM "$1" -- 'test/*.al'
    git -C "$ROOT" ls-files --others --exclude-standard -- 'test/*.al'; } |
    sort -u | while IFS= read -r f; do [ -f "$ROOT/$f" ] && printf '%s\n' "$f"; done
}

## The `--list` name of each class FIXTURE EXPECT's `GATE: FAIL` line counts, in its order.
FP_CLASSES='(a):a malformed:malformed stale:stale unlisted:unlisted changed:changed orphan:orphan unissued:unissued table:issues unobserved:pending unstated:unstated'

## The run. $1 base. Prints as the header says; returns 0, 1 or 2.
fp_run() {
  local base="$1" log="$ROOT/target/fixture-precheck" s0=$SECONDS n rc out cls c k
  rm -rf "$log"; mkdir -p "$log" || return 2
  fp_select "$base" > "$log/fixtures"
  n="$(grep -c '' "$log/fixtures")"
  echo "fixture precheck: base $(git -C "$ROOT" rev-parse --short "$base"), $n added or modified fixture(s)$([ "$n" = 0 ] || echo ": $(head -8 "$log/fixtures" | tr '\n' ' ')$([ "$n" -le 8 ] || echo …)")"
  if [ "$n" = 0 ]; then echo "fixture precheck: NONE fixtures=0 in $((SECONDS - s0))s"; return 0; fi
  ## Stage1 from the clone's content-keyed cache, else the seed (scripts/pre_gate.sh --stage1): the seed
  ## build is the cost of this script, measured at more than 10 minutes on omen, and a lane's pre-gate or an
  ## earlier pre-check on the same src/, package.al and seed already built it
  if [ -z "${ALATYR_CORPUS_CC:-}" ]; then
    ( cd "$ROOT" && bash scripts/pre_gate.sh --stage1 ) > "$log/stage1.log" 2>&1 || {
      tail -15 "$log/stage1.log" | sed 's/^/  | /'
      echo "fixture precheck: no Stage1 (scripts/pre_gate.sh --stage1, $log/stage1.log)"
      echo "fixture precheck: NOT RUN fixtures=$n in $((SECONDS - s0))s"; return 2; }
    grep -E '^  Stage1 ' "$log/stage1.log" | sed 's/^  /fixture precheck: /'
  fi
  bash "$ROOT/scripts/corpus_manifest.sh" --observe "$log/fixtures" "$log/observed.manifest" > "$log/observe.log" 2>&1
  rc=$?
  grep -E '^corpus manifest: (compiler|OBSERVED|WARNING)' "$log/observe.log"
  if [ "$rc" != 0 ] || [ ! -s "$log/observed.manifest" ]; then
    tail -15 "$log/observe.log" | sed 's/^/  | /'
    echo "fixture precheck: the observation could not run (corpus_manifest.sh --observe rc=$rc, $log/observe.log)"
    echo "fixture precheck: NOT RUN fixtures=$n in $((SECONDS - s0))s"; return 2
  fi
  ALATYR_E2E_LIST_ROWS=1 bash "$ROOT/scripts/e2e.sh" > "$log/rows" 2> "$log/rows.err" && [ -s "$log/rows" ] || {
    cat "$log/rows.err"; echo "fixture precheck: ALATYR_E2E_LIST_ROWS=1 scripts/e2e.sh listed no rows"
    echo "fixture precheck: NOT RUN fixtures=$n in $((SECONDS - s0))s"; return 2; }
  fe() { bash "$ROOT/scripts/fixture_expect.sh" --only "$log/fixtures" --rows "$log/rows" --observed "$log/observed.manifest" "$@"; }
  fe --gate > "$log/verdict" 2>&1
  rc=$?
  grep -E '^ *GATE: ' "$log/verdict"
  case "$rc" in
    0) echo "fixture precheck: GREEN fixtures=$n in $((SECONDS - s0))s"; return 0 ;;
    1) ;;
    *) cat "$log/verdict"; echo "fixture precheck: NOT RUN fixtures=$n in $((SECONDS - s0))s (fixture_expect.sh rc=$rc)"; return 2 ;;
  esac
  ## one line per finding, from FIXTURE EXPECT's own lists, for every class its GATE line counts
  for c in $FP_CLASSES; do
    cls="${c%%:*}"; k="${c#*:}"
    grep -qE "[ (]$(printf '%s' "$cls" | sed 's/[()]/\\&/g')=[1-9]" "$log/verdict" || continue
    fe --list "$k" 2> /dev/null | while IFS= read -r out; do
      printf 'fixture precheck: FINDING %s %s\n' "$cls" "$(printf '%s' "$out" | tr '\t' ' ')"
    done
  done
  echo "fixture precheck: RED fixtures=$n in $((SECONDS - s0))s — FIXTURE EXPECT will be red on these (scripts/fixture_expect.sh --list <class>)"
  return 1
}

## The self-test, on a scratch repository in this checkout's target/: the real fixture_expect.sh and
## fixture_oracle.sh, a stub e2e.sh table, and a stub corpus_manifest.sh whose --observe answers from a
## planted observation table (the walk itself is corpus_manifest.sh's, proved by its own self-tests and
## by the timed run on omen recorded in #2148). #2140's three red states and a clean one.
fp_self_test() {
  local r="$ROOT/target/fixture_precheck_selftest" bad=0 got T
  T="$(printf '\t')"
  rm -rf "$r"; mkdir -p "$r/scripts" "$r/test/sub" || return 2
  cp "$ROOT/scripts/fixture_precheck.sh" "$ROOT/scripts/fixture_expect.sh" "$ROOT/scripts/fixture_oracle.sh" "$r/scripts/"
  cat > "$r/scripts/e2e.sh" <<'EOF'
#!/usr/bin/env bash
[ -n "${ALATYR_E2E_LIST_ROWS:-}" ] && cat "$(dirname "$0")/rows.planted"
EOF
  cat > "$r/scripts/corpus_manifest.sh" <<'EOF'
#!/usr/bin/env bash
# stub: --observe LIST OUT answers each listed fixture from obs.planted (backend path phase exit), else run/42
[ "$1" = --observe ] || exit 2
d="$(cd "$(dirname "$0")" && pwd)"; : > "$d/observed.called"
while IFS= read -r f; do
  for b in x86_64 aarch64 riscv64 wasm; do
    o="$(awk -F'\t' -v b="$b" -v f="$f" '$1 == b && $2 == f { print $3 "\t" $4 }' "$d/obs.planted")"
    printf '%s\t%s\t%s\th\th\n' "$b" "$f" "${o:-run	42}"
  done
done < "$2" > "$3"
echo "corpus manifest: OBSERVED (stub)"
EOF
  printf 'run old 42\n' > "$r/scripts/rows.planted"; : > "$r/scripts/obs.planted"
  printf '# backend\tpath\tobserved\tissue\n' > "$r/scripts/known-deviations.tsv"
  printf '# issue\trule\tdifference\trows|none\n' > "$r/scripts/known-deviations.issues.tsv"
  printf 'format=alatyr-corpus-manifest-v2\n' > "$r/scripts/corpus.manifest"
  printf 'main := fn() -> u64 { 42 }\n## expect: run 42\n' > "$r/test/old.al"
  printf 'main := fn() -> u64 { 7 }\n## expect: run 7\n' > "$r/test/gone.al"
  printf 'x\n' > "$r/README.md"
  ( cd "$r" && git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm base ) || return 2
  ## sel WANT: the selection after the planted edits
  ( cd "$r" && rm test/gone.al && echo y >> README.md && printf '\n' >> test/old.al &&
    printf 'main := fn() -> u64 { 42 }\n## expect: run 42\n' > test/sub/new.al )
  got="$(ROOT="$r" fp_select HEAD | tr '\n' ' ')"
  if [ "$got" = 'test/old.al test/sub/new.al ' ]; then echo "  ok   select: a modified and an untracked fixture; not a deleted one, not a non-fixture"
  else echo "  FAIL select: got '$got'"; bad=1; fi
  ( cd "$r" && git checkout -q -- . && rm -f test/sub/new.al && git -c user.name=t -c user.email=t@t commit -qm none --allow-empty )
  ## pc NAME WANT-RC NEEDLE: run the driver against the first commit; NEEDLE must be a line of its output
  pc() {
    local out rc
    rm -f "$r/scripts/observed.called"
    out="$(ALATYR_CORPUS_CC=/stub bash "$r/scripts/fixture_precheck.sh" HEAD~1 2>&1)"; rc=$?
    if [ "$rc" = "$2" ] && printf '%s\n' "$out" | grep -qF -- "$3"; then echo "  ok   $1"
    else echo "  FAIL $1: rc $rc (want $2), no line '$3' in: $(printf '%s' "$out" | tail -6 | tr '\n' '|')"; bad=1; fi
  }
  pc "no changed fixture: NONE, nothing observed" 0 'fixture precheck: NONE fixtures=0'
  [ ! -e "$r/scripts/observed.called" ] || { echo "  FAIL no changed fixture: the walk ran"; bad=1; }
  ## #2140 state 1: a new fixture with no directive and no manifest row
  printf 'main := fn() -> u64 { 42 }\n' > "$r/test/cf13_new.al"
  printf 'run old 42\ncheck_accept cf13_new\n' > "$r/scripts/rows.planted"
  pc "#2140 state 1: no directive, no manifest row is UNSTATED" 1 'fixture precheck: FINDING unstated cf13_new'
  ## #2140 state 2: `main` with parameters — wasm stops at assemble, a miss with no deviation row
  printf 'main := fn(argc : u64) -> u64 { 42 }\n## expect: run 42\n' > "$r/test/cf13_new.al"
  printf 'run old 42\nrun cf13_new 42\n' > "$r/scripts/rows.planted"
  printf 'wasm\ttest/cf13_new.al\tassemble\t1\n' > "$r/scripts/obs.planted"
  pc "#2140 state 2: a header the wasm observation misses, no row, is UNLISTED" 1 'fixture precheck: FINDING unlisted wasm test/cf13_new.al assemble/1 #?'
  ## #2140 state 3: `## expect: run 42` beside the e2e row `check_accept`
  printf 'main := fn() -> u64 { 42 }\n## expect: run 42\n' > "$r/test/cf13_new.al"
  printf 'run old 42\ncheck_accept cf13_new\n' > "$r/scripts/rows.planted"; : > "$r/scripts/obs.planted"
  pc "#2140 state 3: header run 42, registration check_accept, is (a)" 1 'fixture precheck: FINDING (a) cf13_new x86_64: header run 42 (directive), registered accept'
  ## the clean state, and a red one in a modified fixture beside it
  printf 'run old 42\nrun cf13_new 42\n' > "$r/scripts/rows.planted"
  pc "a clean new fixture: GREEN" 0 'fixture precheck: GREEN fixtures=1'
  printf 'x86_64\ttest/old.al\trun\t41\n' > "$r/scripts/obs.planted"; printf '\n' >> "$r/test/old.al"
  pc "a modified fixture whose observation misses its header: RED" 1 'fixture precheck: FINDING unlisted x86_64 test/old.al run/41 #?'
  ## an observation that could not run is 2, never a green
  printf '#!/usr/bin/env bash\nexit 2\n' > "$r/scripts/corpus_manifest.sh"
  pc "the observation could not run: NOT RUN, exit 2" 2 'fixture precheck: NOT RUN fixtures=2'
  rm -rf "$r"
  echo "fixture precheck self-test: $([ "$bad" = 0 ] && echo PASS || echo FAIL)"
  return "$bad"
}

case "${1:-}" in
  --self-test) fp_self_test; exit $? ;;
  --select)
    git -C "$ROOT" rev-parse --verify --quiet "${2:-}^{commit}" > /dev/null || { echo "fixture precheck: --select needs a base" >&2; exit 2; }
    fp_select "$2"; exit 0 ;;
  -h|--help) sed -n '2,/^set -u/p' "$0" | sed '$d'; exit 0 ;;
esac
base="${1:-}"
if [ -z "$base" ]; then
  base="$(git -C "$ROOT" merge-base refs/remotes/origin/main HEAD 2>/dev/null || git -C "$ROOT" merge-base main HEAD 2>/dev/null)" ||
    { echo "fixture precheck: no merge-base with refs/remotes/origin/main or main; pass <base>"; exit 2; }
fi
git -C "$ROOT" rev-parse --verify --quiet "$base^{commit}" > /dev/null || { echo "fixture precheck: base '$base' does not resolve"; exit 2; }
fp_run "$base"

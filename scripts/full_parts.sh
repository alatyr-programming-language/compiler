#!/usr/bin/env bash
# scripts/full_parts.sh — the ONE verdict of a full gate run as parallel parts (#1568).
#
# ## Why
#
# One `scripts/full.sh --force-sweeps` on a 4-core GitHub runner took 82 minutes (run 42653954256): 18 of
# them FIXPOINT, then 64 of stages run one after another although they share nothing but the compiler
# under test. `.github/workflows/gate.yml` therefore runs `full.sh` once per part, FIXPOINT one of them (#1873)
# (ALATYR_FULL_PART, the table in scripts/full.sh, `full.sh --parts`), each on its own runner, and this
# script turns the part logs into the gate's verdict. Every reader (the lanes, the reviewers, the
# integrator) greps a run for one `*** FULL GATE` line and one `xbackend diff:` line, so the aggregate
# has to keep that contract exactly. A part that is missing, cancelled, red, or that ran other stages
# than its own must read as red, never as green.
#
# ## What GREEN means here
#
#   - every part of the table left a log, and each log names this gate object;
#   - each log carries exactly one `--- full part <part>: GREEN ---` and no line containing
#     `*** FULL GATE` (only this script prints one, so a run and its gate.log hold exactly one);
#   - each log's `full part: <part> ran=` list is exactly the table's stages for that part, so every
#     stage ran exactly once over the whole run;
#   - exactly one `xbackend diff: paths=` line across all the logs;
#   - the sweeps part reports `sweeps STATUS=RAN`. Any other status prints the same "SWEEPS DID NOT RUN"
#     verdict full.sh prints.
#
# ## What class a verdict has (#2071, #2105)
#
# Every verdict is followed by one line, `*** FULL GATE CLASS: <class> ***`, naming exactly one of
# green / infra / pr / baseline / oracle-owed / reseed-owed (verdict_class below says how), so a reader
# can tell "fix your PR" from "the integrator owes a step" and "the runner broke" without reading the
# logs, and scripts/metrics.sh counts a green run as green from its own line. The verdict itself stays
# the one line that starts `*** FULL GATE:`; the class line does not start that way.
#
# Usage:  bash scripts/full_parts.sh --collect <download-dir> <gate-object-sha> <parts-dir> <gate.log>
#         bash scripts/full_parts.sh --aggregate <dir-of-<part>.log> <gate-object-sha>
#         bash scripts/full_parts.sh --classify [<gate.log or verdict block>]   (stdin when omitted)
#         bash scripts/full_parts.sh --with-class < <verdict block>   (full.sh's serial verdict, #2146)
#         bash scripts/full_parts.sh --self-test
set -u
export LC_ALL=C
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

## The coverage names full.sh's serial verdict defaults to `NO COVERAGE LINE` (#1598)
FULL_PARTS_COVER_REQUIRED="ird fc ig"

## verdict_class [FILE] -> stdout: the ONE cause class of a verdict block (#2071), read from FILE or stdin:
## the aggregate's own output, or the `*** FULL GATE` block of an older gate.log that has no class line
## (scripts/metrics.sh replays those). The first rule that holds wins:
##   green        the verdict is GREEN, with or without the sweeps;
##   infra        the gate could not judge: a part with no log or no verdict (cancelled, timed out, lost
##                runner), a log naming another object, a bare `before-parts` (no cause recorded) or one
##                whose cause exited 126/127, a stage failure line saying rc=126/127, no verdict at all;
##   pr           any other red: a red stage below that is none of the owed or moved ones, a FIXPOINT red
##                that is not a stale seed, a refused part, a broken self-test, a part that ran the wrong
##                stages;
##   baseline     only ratchet stages are red, and each is named in a `moved stages:` line: a ceiling or
##                floor moved, and the baseline follows (or the PR returns under it);
##   oracle-owed  `corpus-manifest` red, alone or with a stale-seed FIXPOINT: the feature PR's expected,
##                unpublished oracle mismatch (AGENTS.md "Oracles and landing");
##   reseed-owed  the RESEED OWED verdict (#2043), or FIXPOINT alone with seed != Stage1 == Stage2.
## A FIXPOINT red from before #2043 is read as a stale seed exactly when its `DIFFER: seed=A gas1=B gas2=B`
## line has gas1 == gas2 != seed (the sizes; the line #2043's decider was built on).
verdict_class() {
  awk '
    function add(list, arr,   n, i, a) { n = split(list, a, ","); for (i = 1; i <= n; i++) if (a[i] != "") arr[a[i]] = 1 }
    v == "" && /^\*\*\* FULL GATE: GREEN/       { v = "green" }
    v == "" && /^\*\*\* FULL GATE: RESEED OWED/ { v = "reseed" }
    v == "" && /^\*\*\* FULL GATE: FAILURES/    { v = "fail" }
    v == "" && /^\*\*\* FULL GATE: REFUSED/     { v = "refused" }
    /^      red stages: /   { s = $0; sub(/^      red stages: /, "", s); add(s, red); next }
    /^      moved stages: / { s = $0; sub(/^      moved stages: /, "", s); add(s, moved); next }
    /^    part [a-z0-9-]+: no log/ || /part verdict lines, want 1/ || /its log names gate object/ ||
      /no gate object was named/ { infra = 1; next }
    ## consequences of a part that stopped early, which its own line already classifies
    /the sweeps part reported no STATUS/ || /^    0 .xbackend diff: paths=. lines/ || /^    part [a-z0-9-]+: 0 .ran=. lines/ { next }
    /^    part [a-z0-9-]+: the gate.s own self-test failed/ { pr = 1; next }
    /^    part [a-z0-9-]+: --- full part [a-z0-9-]+: REFUSED/ { pr = 1; next }
    /^    part [a-z0-9-]+: --- full part [a-z0-9-]+: (FAILURES|RESEED OWED)/ { next }
    /^    part [a-z0-9-]+: / || /^    [0-9]+ .xbackend diff: paths=. lines/ { pr = 1; next }
    /a reseed is owed too/ { owed = 1 }
    /^ +full_fp +DIFFER: seed=[0-9]+ gas1=[0-9]+ gas2=[0-9]+/ {
      split($0, f, /[ =]+/); for (i in f) { if (f[i] == "seed") a = f[i + 1]; if (f[i] == "gas1") b = f[i + 1]; if (f[i] == "gas2") c = f[i + 1] }
      if (b == c && a != b) fpstale = 1
    }
    /^ +full_[a-z_0-9-]+ / && /(rc=|exited )12[67]([^0-9]|$)/ { infra = 1 }
    END {
      if (v == "green") { print "green"; exit }
      if (v == "reseed") { print "reseed-owed"; exit }
      if (v == "refused") { print "pr"; exit }
      if (v != "fail") { print "infra"; exit }
      for (s in red) {
        if (s ~ /^before-parts/) {
          if (s !~ /^before-parts\[.+\]$/ || s ~ /unattributed/ || s ~ /rc=12[67]([^0-9]|$)/) infra = 1; else pr = 1
        } else if (s == "fixpoint") { if (fpstale) reseed = 1; else pr = 1 }
        else if (s == "corpus-manifest") oracle = 1
        else if (s in moved) base = 1
        else pr = 1
      }
      if (infra) print "infra"; else if (pr) print "pr"; else if (base) print "baseline"
      else if (oracle) print "oracle-owed"; else if (reseed || owed) print "reseed-owed"; else print "infra"
    }' "${1:-/dev/stdin}"
}

## aggregate TABLE DIR OBJECT -> stdout: the verdict, and right after it its class, exactly one line
## `*** FULL GATE CLASS: <class> ***` (#2071, verdict_class; GREEN's too, #2105). The verdict ends at its
## first line closing with `***` (GREEN without the sweeps spans three lines). The verdict line stays the
## one line starting `*** FULL GATE:`; readers that count verdicts count that prefix (scripts/queue.sh).
## rc: 0 GREEN, 3 RESEED OWED, 1 anything else, as aggregate_body.
aggregate() {
  local out rc
  out="$(aggregate_body "$@")"; rc=$?
  printf '%s\n' "$out" | with_class
  return "$rc"
}

## with_class -> stdin: a verdict block starting at its `*** FULL GATE:` line; stdout: the same block with
## its one class line inserted right after the verdict. The ONE place that places and derives the class
## line, for the aggregate and for full.sh's serial verdict (#2146), which prints `red stages:` and
## `moved stages:` lines in the aggregate's shape for verdict_class to read.
with_class() {
  local out k
  out="$(cat)"
  k="$(printf '%s\n' "$out" | awk '/\*\*\*$/ { print NR; exit }')"
  printf '%s\n' "$out" | head -n "${k:-1}"
  echo "*** FULL GATE CLASS: $(printf '%s\n' "$out" | verdict_class) ***"
  printf '%s\n' "$out" | tail -n +"$(( ${k:-1} + 1 ))"
}

## classify [FILE] -> stdout: the class of a finished gate.log (or verdict block), from FILE or stdin: its
## one `*** FULL GATE CLASS:` line when it carries exactly one (the aggregate's own answer), else
## verdict_class over the verdict block, which starts at the first `*** FULL GATE:` line (a gate.log
## holds every part's output first, whose own reason lines must not be read as the verdict's). A log
## with no verdict line is infra.
classify() {
  local t c
  [ -z "${1:-}" ] || [ -r "$1" ] || { echo "full parts: --classify: cannot read '$1'" >&2; return 2; }
  t="$(cat "${1:-/dev/stdin}")"
  c="$(printf '%s\n' "$t" | sed -n 's/^\*\*\* FULL GATE CLASS: \([a-z-]*\) \*\*\*$/\1/p')"
  case "$c" in
    green|pr|baseline|oracle-owed|reseed-owed|infra) echo "$c"; return 0 ;;
  esac
  printf '%s\n' "$t" | awk '/^\*\*\* FULL GATE:/ { p = 1 } p' | verdict_class
}

## aggregate_body TABLE DIR OBJECT -> stdout: the verdict; 0 GREEN, 3 RESEED OWED (#2043: only the FIXPOINT
## part not green, and it found exactly a stale seed with Stage1 == Stage2), 1 anything else
aggregate_body() {
  local table="$1" dir="$2" obj="$3" bad=0 p want got log n red sw="" xb=0 reasons="" owed="" st
  why() { reasons="${reasons}    $*"$'\n'; bad=1; }
  [ -n "$obj" ] || why "no gate object was named"
  for p in $(printf '%s\n' "$table" | awk '{ print $1 }' | uniq); do
    log="$dir/$p.log"
    if [ ! -s "$log" ]; then why "part $p: no log (the job did not run, was cancelled, or uploaded nothing)"; continue; fi
    n="$(grep -c "^gate object: $obj " "$log")"
    [ "$n" = 1 ] || why "part $p: its log names gate object $obj $n time(s), want 1"
    [ "$(grep -c '\*\*\* FULL GATE' "$log")" = 0 ] || why "part $p: carries a whole-gate verdict line, which only the aggregate prints"
    n="$(grep -cE '^--- full part [a-z0-9-]+: (GREEN|FAILURES|REFUSED|RESEED OWED)' "$log")"
    st="$(grep -m1 -oE '^  full gate self-test failed \(rc=[0-9]+\)' "$log" | grep -oE 'rc=[0-9]+')"
    if [ "$n" = 0 ] && [ -n "$st" ]; then
      ## full.sh exits before any stage when its own self-test fails: a PR fault, not a lost runner (#2071)
      why "part $p: the gate's own self-test failed ($st) before any stage ran"
    elif [ "$n" != 1 ]; then why "part $p: $n part verdict lines, want 1 (the job stopped before its verdict?)"
    elif grep -qx -- "--- full part $p: RESEED OWED ---" "$log"; then
      ## #2043: only the part that ran FIXPOINT, with no red stage and its one reseed=owed line. A
      ## RESEED OWED anywhere else is not a verdict this script knows, so it is red.
      if ! printf '%s\n' "$table" | awk -v p="$p" '$1 == p && $2 == "fixpoint" { f = 1 } END { exit !f }'; then
        why "part $p: says RESEED OWED, but FIXPOINT is not one of its stages"
      elif [ -n "$(grep -E "^full part: $p red=" "$log" | tail -1 | sed "s/^full part: $p red=//")" ]; then
        why "part $p: says RESEED OWED beside red stages: $(grep -E "^full part: $p red=" "$log" | tail -1)"
      elif [ "$(grep -cx "full part: $p reseed=owed" "$log")" != 1 ]; then
        why "part $p: says RESEED OWED without exactly one 'full part: $p reseed=owed' line"
      else
        owed="$(grep -m1 '^fixpoint: RESEED OWED — ' "$log" | sed 's/^fixpoint: RESEED OWED — //')"
        owed="${owed:-seed != Stage1, Stage1 == Stage2}"
      fi
    elif ! grep -qx -- "--- full part $p: GREEN ---" "$log"; then
      why "part $p: $(grep -E '^--- full part ' "$log")"
      red="$(grep -E "^full part: $p red=" "$log" | tail -1 | sed "s/^full part: $p red=//")"
      [ -z "$red" ] || why "  red stages: $red"
      ## #2071: the red stages that are a ratchet's ceiling or floor moving (full.sh full_moved)
      red="$(grep -E "^full part: $p moved=" "$log" | tail -1 | sed "s/^full part: $p moved=//")"
      [ -z "$red" ] || why "  moved stages: $red"
      grep -A12 -E '^--- full part ' "$log" | grep -E '^    full_[a-z_0-9-]+ ' | head -8 | sed 's/^/  /' > "$dir/.why"
      while IFS= read -r n; do reasons="${reasons}    $n"$'\n'; done < "$dir/.why"; rm -f "$dir/.why"
    fi
    want="$(printf '%s\n' "$table" | awk -v p="$p" '$1 == p { print $2 }' | sort | tr '\n' ',')"
    n="$(grep -c "^full part: $p ran=" "$log")"
    got="$(grep "^full part: $p ran=" "$log" | tail -1 | sed "s/^full part: $p ran=//" | tr ',' '\n' | grep -v '^$' | sort | tr '\n' ',')"
    if [ "$n" != 1 ]; then why "part $p: $n 'ran=' lines, want 1"
    elif [ "$want" != "$got" ]; then why "part $p: ran {${got%,}}, its stages are {${want%,}}"; fi
    xb=$((xb + $(grep -c '^xbackend diff: paths=' "$log")))
    [ "$p" = sweeps ] && sw="$(grep -E '^full part: sweeps STATUS=' "$log" | tail -1 | sed 's/^full part: sweeps STATUS=//')"
  done
  for log in "$dir"/*.log; do
    [ -e "$log" ] || continue
    p="$(basename "$log" .log)"
    printf '%s\n' "$table" | awk -v p="$p" '$1 == p { f = 1 } END { exit !f }' || why "part $p: a log for a part the table does not name (gate.yml's matrix and the table differ)"
  done
  [ "$xb" = 1 ] || why "$xb 'xbackend diff: paths=' lines across the parts, want exactly 1"
  if printf '%s\n' "$table" | awk '$1 == "sweeps"' | grep -q . && [ -z "$sw" ]; then why "the sweeps part reported no STATUS"; fi
  if [ "$bad" != 0 ]; then
    echo "*** FULL GATE: FAILURES ***"
    echo "  the parts of gate object ${obj:-?} (scripts/full_parts.sh, #1568):"
    printf '%s' "$reasons"
    [ -z "$owed" ] || echo "  (the fixpoint part also found the seed stale with Stage1 == Stage2: a reseed is owed too, once the rest is fixed)"
    return 1
  fi
  if [ -n "$owed" ]; then
    ## #2043: every part green but the fixpoint part, which found exactly a stale seed. Never GREEN; rc 3.
    if [ "$sw" = RAN ]; then echo "*** FULL GATE: RESEED OWED (sweeps RAN) ***"
    else echo "*** FULL GATE: RESEED OWED — and the SWEEPS DID NOT RUN (sweeps STATUS=$sw) ***"; fi
    echo "    Every part is green except FIXPOINT, which found $owed."
    echo "    NOT LANDABLE as it is: the integrator promotes the seed (AGENTS.md \"Reproducibility\"), and the"
    echo "    promoted tree's own gate must say GREEN. A lane says \"reseed owed\" in its PR and stops."
    echo "    gate object:     $obj"
    return 3
  fi
  if [ "$sw" = RAN ]; then echo "*** FULL GATE: GREEN (sweeps RAN) ***"
  else
    echo "*** FULL GATE: GREEN — but the SWEEPS DID NOT RUN (sweeps STATUS=$sw): the aarch64/"
    echo "    riscv64/wasm backends were NOT exercised by the sweeps. Re-run with --force-sweeps before"
    echo "    landing any change that can reach a backend. ***"
  fi
  echo "    gate object:     $obj, $(printf '%s\n' "$table" | awk '{ print $1 }' | uniq | wc -l | tr -d ' ') parts in parallel"
  ## Each coverage value once over the run, under the first part (table order) that reports it: the
  ## pre-build stages run in every part, so their lines would otherwise print once per part (#1598).
  for p in $(printf '%s\n' "$table" | awk '{ print $1 }' | uniq); do
    grep -E '^full part cover: [a-z]+ ' "$dir/$p.log" | sed "s/^full part cover: /$p /"
  done | awk '!seen[$2]++ { p = $1; sub(/^[^ ]+ /, ""); print "    [" p "] " $0 }'
  ## The values the serial verdict prints as `NO COVERAGE LINE` when empty (full.sh: ird_cover, fc_line,
  ## ig_line) say so here too, rather than dropping out of the verdict unseen.
  for n in $FULL_PARTS_COVER_REQUIRED; do
    grep -qE "^full part cover: $n " "$dir"/*.log 2>/dev/null || echo "    [?] $n NO COVERAGE LINE"
  done
  return 0
}

## collect TABLE DOWNLOADED SHA PARTSDIR GATELOG -> copies every part log the matrix uploaded
## (DOWNLOADED/gate-SHA-<anything>/parts/*.log) into PARTSDIR, not only the table's, so a matrix part
## the table does not name reaches the aggregate, which refuses it (#1598); appends them to GATELOG in
## table order, then any extra part. gate.yml's verdict job runs it, so the self-test can plant the
## artifacts it reads.
collect() {
  local table="$1" dl="$2" sha="$3" pd="$4" gl="$5" f p parts
  mkdir -p "$pd"
  for f in "$dl"/gate-"$sha"-*/parts/*.log; do
    [ -f "$f" ] && cp "$f" "$pd/$(basename "$f")"
  done
  parts="$(printf '%s\n' "$table" | awk '{ print $1 }' | uniq)"
  for p in $parts; do [ -f "$pd/$p.log" ] && cat "$pd/$p.log" >> "$gl"; done
  for f in "$pd"/*.log; do
    [ -f "$f" ] || continue
    printf '%s\n' "$parts" | grep -qx "$(basename "$f" .log)" || cat "$f" >> "$gl"
  done
  return 0
}

## workflow_parts_ok GATEYML -> 0 when every `run: |` block that writes `parts/` (a `tee` or a `>` into
## it) runs `mkdir -p parts` before that line, or hands parts/ to --collect, which creates it
workflow_parts_ok() {
  awk '
    /^ *(- name:|- uses:)/ || /^ *run: \|/ { made = 0 }
    /mkdir -p parts/ || /--collect / { made = 1 }
    /(tee|>>?) *"?parts\// && !made { print "  gate.yml:" NR ": writes parts/ before creating it" > "/dev/stderr"; bad = 1 }
    END { exit bad }' "$1"
}

## guards_match_table FULLSH TABLE -> 0 when every `if full_part_runs X; then` of FULLSH names a stage of
## TABLE once, and every TABLE stage has exactly one guard; prints each mismatch
guards_match_table() {
  local g t rc=0
  g="$(sed -nE 's/^if full_part_runs ([a-z0-9-]+); then$/\1/p' "$1" | sort)"
  t="$(printf '%s\n' "$2" | awk '{ print $2 }' | sort)"
  [ -z "$(printf '%s\n' "$g" | uniq -d)" ] || { echo "  guarded twice: $(printf '%s\n' "$g" | uniq -d | tr '\n' ' ')"; rc=1; }
  [ -z "$(printf '%s\n' "$t" | uniq -d)" ] || { echo "  in the table twice: $(printf '%s\n' "$t" | uniq -d | tr '\n' ' ')"; rc=1; }
  [ -z "$(comm -23 <(printf '%s\n' "$g" | uniq) <(printf '%s\n' "$t" | uniq))" ] || { echo "  guarded, not in the table: $(comm -23 <(printf '%s\n' "$g" | uniq) <(printf '%s\n' "$t" | uniq) | tr '\n' ' ')"; rc=1; }
  [ -z "$(comm -13 <(printf '%s\n' "$g" | uniq) <(printf '%s\n' "$t" | uniq))" ] || { echo "  in the table, never guarded: $(comm -13 <(printf '%s\n' "$g" | uniq) <(printf '%s\n' "$t" | uniq) | tr '\n' ' ')"; rc=1; }
  return "$rc"
}

## matrix_matches_table GATEYML TABLE -> 0 when the parts gate.yml runs (each literal
## `ALATYR_FULL_PART: <part>` of a job of its own, and the `part: [...]` matrix) are TABLE's parts, each
## once; prints each mismatch (#2106: a part added to the table and not to the matrix is otherwise only
## found by a red hosted gate)
matrix_matches_table() {
  local w t rc=0
  [ "$(grep -cE '^ *part: \[.*\] *$' "$1")" = 1 ] || { echo "  gate.yml: not exactly one 'part: [...]' matrix line"; rc=1; }
  w="$({ sed -nE 's/^ *ALATYR_FULL_PART: ([a-z0-9-]+) *$/\1/p' "$1"
         sed -nE 's/^ *part: \[(.*)\] *$/\1/p' "$1" | tr ',' '\n' | tr -d ' '; } | grep -v '^$' | sort)"
  t="$(printf '%s\n' "$2" | awk '{ print $1 }' | sort -u)"
  [ -z "$(printf '%s\n' "$w" | uniq -d)" ] || { echo "  run twice by gate.yml: $(printf '%s\n' "$w" | uniq -d | tr '\n' ' ')"; rc=1; }
  [ -z "$(comm -23 <(printf '%s\n' "$w" | uniq) <(printf '%s\n' "$t"))" ] || { echo "  run by gate.yml, not in the table: $(comm -23 <(printf '%s\n' "$w" | uniq) <(printf '%s\n' "$t") | tr '\n' ' ')"; rc=1; }
  [ -z "$(comm -13 <(printf '%s\n' "$w" | uniq) <(printf '%s\n' "$t"))" ] || { echo "  in the table, never run by gate.yml: $(comm -13 <(printf '%s\n' "$w" | uniq) <(printf '%s\n' "$t") | tr '\n' ' ')"; rc=1; }
  return "$rc"
}

self_test() {
  local d rc=0 n=0 T O=0123abcd FULL_PARTS_COVER_REQUIRED=ird
  d="$(mktemp -d)"; trap 'rm -rf "$d"' RETURN
  chk() { n=$((n + 1)); if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  FAIL $1: got [$2] want [$3]"; rc=1; fi; }
  T='a s1
a s2
corpus xb
sweeps sweeps'
  part() { # part ran-list [extra-line...]
    local p="$1" r="$2"; shift 2
    { echo "gate object: $O  base: b  runner: 4 cpu"; echo "*** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 (9 lines) ***"
      echo "full part: $p ran=$r"; [ "$p" = sweeps ] && echo "full part: sweeps STATUS=RAN"
      [ "$p" = corpus ] && echo "xbackend diff: paths=9 rows=9"
      echo "full part cover: ce shared by every part"; echo "full part cover: $p covered"
      [ "$p" = corpus ] && echo "full part cover: ird 4 disagree"
      for x in "$@"; do echo "$x"; done
      echo "--- full part $p: GREEN ---"; } > "$d/r/$p.log"
  }
  green() { rm -rf "$d/r"; mkdir -p "$d/r"; part a s1,s2; part corpus xb; part sweeps sweeps; }
  run() { aggregate "$T" "$d/r" "${1-$O}" > "$d/out" 2>&1; echo "$?:$(grep -c '^\*\*\* FULL GATE:' "$d/out")"; }
  ## cls -> the verdict's class line, `rc:class:count` (#2071): every red verdict carries exactly one
  cls() { aggregate "$T" "$d/r" "$O" > "$d/out" 2>&1; echo "$?:$(sed -n 's/^\*\*\* FULL GATE CLASS: \(.*\) \*\*\*$/\1/p' "$d/out" | tr '\n' ' ' | sed 's/ $//'):$(grep -c '^\*\*\* FULL GATE CLASS:' "$d/out")"; }
  redp() { # part red-stages [moved] [line after the verdict...]
    local p="$1" r="$2" m="${3:-}"; shift; shift; [ $# -gt 0 ] && shift
    sed -i.b "s/^--- full part $p: GREEN ---\$/--- full part $p: FAILURES ---/" "$d/r/$p.log"
    { echo "full part: $p red=$r"; echo "full part: $p moved=$m"; for x in "$@"; do echo "$x"; done; } >> "$d/r/$p.log"; }

  green; chk "control: every part green and complete is GREEN, with exactly one verdict line" "$(run)" "0:1"
  chk "control: the green verdict says the sweeps ran" "$(grep -c '^\*\*\* FULL GATE: GREEN (sweeps RAN) \*\*\*$' "$d/out")" "1"
  chk "control: the green verdict carries each part's coverage" "$(grep -c '^    \[[a-z]*\] ' "$d/out")" "5"
  chk "control: a coverage line every part reports prints once, under the first part" "$(grep -c '^    \[a\] ce shared by every part$' "$d/out")" "1"
  chk "control: no required coverage value is missing" "$(grep -c 'NO COVERAGE LINE' "$d/out")" "0"
  green; sed -i.b '/^full part cover: ird /d' "$d/r/corpus.log"; run > /dev/null
  chk "plant: a required coverage value no part reports says NO COVERAGE LINE" "$(grep -c '^    \[?\] ird NO COVERAGE LINE$' "$d/out")" "1"
  green; rm "$d/r/corpus.log"; chk "plant: a missing part (cancelled, skipped) is red" "$(run)" "1:1"
  green; : > "$d/r/a.log"; chk "plant: an empty part log is red" "$(run)" "1:1"
  green; sed -i.b 's/: GREEN ---$/: FAILURES ---/' "$d/r/a.log"; echo "full part: a red=s2" >> "$d/r/a.log"; chk "plant: a red part is red" "$(run)" "1:1"
  chk "control: a red part's verdict names its red stage" "$(grep -c 'red stages: s2' "$d/out")" "1"
  green; sed -i.b 's/^--- full part a: GREEN ---$/--- full part a: REFUSED before any stage ran ---/' "$d/r/a.log"; chk "plant: a refused part is red" "$(run)" "1:1"
  green; sed -i.b '/^--- full part/d' "$d/r/a.log"; chk "plant: a part that stopped before its verdict is red" "$(run)" "1:1"
  green; sed -i.b 's/^--- full part a: GREEN/--- full part corpus: GREEN/' "$d/r/a.log"
  chk "plant: a part log carrying ANOTHER part's green is red" "$(run)" "1:1"
  green; part a s1; chk "plant: a part that skipped one of its stages is red" "$(run)" "1:1"
  green; part a s1,s2,xb; chk "plant: a part that ran another part's stage is red" "$(run)" "1:1"
  green; part a s1,s1,s2; chk "plant: a stage that ran twice in its part is red" "$(run)" "1:1"
  green; echo "full part: a ran=s1" >> "$d/r/a.log"; chk "plant: two ran lines in one part are red" "$(run)" "1:1"
  green; echo "*** FULL GATE: GREEN (sweeps RAN) ***" >> "$d/r/a.log"; chk "plant: a part carrying a whole-gate verdict is red" "$(run)" "1:1"
  green; echo "x *** FULL GATE PART a: GREEN ***" >> "$d/r/a.log"; chk "plant: a part carrying any '*** FULL GATE' text is red" "$(run)" "1:1"
  green; part a s1,s2 "xbackend diff: paths=9 rows=9"; chk "plant: two xbackend diff lines are red" "$(run)" "1:1"
  green; sed -i.b '/^xbackend diff/d' "$d/r/corpus.log"; chk "plant: no xbackend diff line is red" "$(run)" "1:1"
  green; part extra s9; chk "plant: a part the table does not name is red" "$(run)" "1:1"
  green; chk "plant: a log naming another gate object is red" "$(run fedcba98)" "1:1"
  green; chk "plant: no gate object named is red" "$(run '')" "1:1"
  green; sed -i.b 's/STATUS=RAN/STATUS=SKIPPED/' "$d/r/sweeps.log"; run > /dev/null
  chk "control: sweeps that did not run are green but say so" "$(grep -c 'SWEEPS DID NOT RUN' "$d/out")" "1"
  green; sed -i.b '/STATUS=/d' "$d/r/sweeps.log"; chk "plant: a sweeps part with no STATUS is red" "$(run)" "1:1"

  ## #2043: RESEED OWED. A table with a fixpoint part; its part says RESEED OWED the way full.sh does.
  local T0="$T"
  T='fixpoint fixpoint
fixpoint module-checks
a s1
a s2
corpus xb
sweeps sweeps'
  owedp() { # [red-stages] — the fixpoint part, RESEED OWED
    { echo "gate object: $O  base: b  runner: 4 cpu"; echo "DIFFER: seed=8 gas1=9 gas2=9"
      echo "fixpoint: RESEED OWED — seed != Stage1, Stage1 == Stage2 (9 lines)"
      echo "full part: fixpoint ran=fixpoint,module-checks"; echo "full part: fixpoint red=${1:-}"
      echo "full part: fixpoint reseed=owed"; echo "--- full part fixpoint: RESEED OWED ---"; } > "$d/r/fixpoint.log"; }
  owedg() { green; owedp; }
  owedg; chk "control: the fixpoint part RESEED OWED, every other part green, is RESEED OWED (rc 3), one verdict line" "$(run)" "3:1"
  chk "control: the RESEED OWED verdict line is exact and says the sweeps ran" "$(grep -c '^\*\*\* FULL GATE: RESEED OWED (sweeps RAN) \*\*\*$' "$d/out")" "1"
  chk "control: the RESEED OWED verdict never reads as GREEN" "$(grep -c 'FULL GATE: GREEN' "$d/out")" "0"
  chk "control: the RESEED OWED verdict names what FIXPOINT found" "$(grep -c 'found seed != Stage1, Stage1 == Stage2 (9 lines)' "$d/out")" "1"
  owedg; sed -i.b 's/: GREEN ---$/: FAILURES ---/' "$d/r/a.log"; echo "full part: a red=s2" >> "$d/r/a.log"
  chk "plant: RESEED OWED beside a red non-fixpoint part is FAILURES" "$(run)" "1:1"
  chk "control: that FAILURES still says a reseed is owed too" "$(grep -c 'a reseed is owed too' "$d/out")" "1"
  owedg; rm "$d/r/corpus.log"; chk "plant: RESEED OWED beside a missing part is FAILURES" "$(run)" "1:1"
  owedg; owedp module-checks; chk "plant: a fixpoint part RESEED OWED beside its own red stage is FAILURES" "$(run)" "1:1"
  owedg; sed -i.b '/reseed=owed/d' "$d/r/fixpoint.log"; chk "plant: RESEED OWED without its reseed=owed line is FAILURES" "$(run)" "1:1"
  owedg; sed -i.b '/^--- full part a: GREEN ---$/d' "$d/r/a.log"; printf 'full part: a reseed=owed\n--- full part a: RESEED OWED ---\n' >> "$d/r/a.log"
  chk "plant: RESEED OWED from a part that does not run FIXPOINT is FAILURES" "$(run)" "1:1"
  owedg; sed -i.b 's/^--- full part fixpoint: RESEED OWED ---$/--- full part fixpoint: FAILURES ---/' "$d/r/fixpoint.log"
  chk "plant: a fixpoint part FAILURES (Stage1 != Stage2) is FAILURES" "$(run)" "1:1"
  owedg; echo "--- full part fixpoint: GREEN ---" >> "$d/r/fixpoint.log"; chk "plant: a fixpoint part with RESEED OWED and GREEN lines is FAILURES" "$(run)" "1:1"
  owedg; sed -i.b 's/STATUS=RAN/STATUS=SKIPPED/' "$d/r/sweeps.log"; run > /dev/null
  chk "control: RESEED OWED with sweeps that did not run says so" "$(grep -c '^\*\*\* FULL GATE: RESEED OWED — and the SWEEPS DID NOT RUN (sweeps STATUS=SKIPPED) \*\*\*$' "$d/out")" "1"

  ## #2071: the cause class. Each class planted once at least; every verdict carries exactly one class
  ## line, right after the verdict, GREEN's too (#2105).
  fpg() { green; part fixpoint fixpoint,module-checks; }
  fpg; chk "class green: a GREEN verdict carries the class line green, not infra" "$(cls)" "0:green:1"
  chk "control: GREEN's class line follows the verdict line" "$(sed -n 2p "$d/out")" "*** FULL GATE CLASS: green ***"
  chk "control: GREEN's class line keeps one '*** FULL GATE:' verdict line" "$(grep -c '^\*\*\* FULL GATE:' "$d/out")" "1"
  fpg; sed -i.b 's/STATUS=RAN/STATUS=SKIPPED/' "$d/r/sweeps.log"
  chk "class green: GREEN without the sweeps is green" "$(cls)" "0:green:1"
  chk "control: its class line follows the whole three-line verdict" "$(sed -n 4p "$d/out")" "*** FULL GATE CLASS: green ***"
  fpg; redp a s2; chk "class pr: a red ordinary stage" "$(cls)" "1:pr:1"
  chk "control: the class line follows the verdict line" "$(sed -n 2p "$d/out")" "*** FULL GATE CLASS: pr ***"
  chk "control: the class line keeps one '*** FULL GATE:' verdict line" "$(grep -c '^\*\*\* FULL GATE:' "$d/out")" "1"
  fpg; rm "$d/r/corpus.log"; chk "class infra: a missing part (cancelled, timed out, lost runner)" "$(cls)" "1:infra:1"
  fpg; rm "$d/r/corpus.log"; redp a s2; chk "class infra: a missing part wins over a red stage elsewhere" "$(cls)" "1:infra:1"
  fpg; sed -i.b '/^--- full part a:/d' "$d/r/a.log"; chk "class infra: a part that stopped before its verdict" "$(cls)" "1:infra:1"
  fpg; sed -i.b '/^--- full part a:/d' "$d/r/a.log"; echo "  full gate self-test failed (rc=1)" >> "$d/r/a.log"
  chk "class pr: a part whose gate self-test failed before any stage" "$(cls)" "1:pr:1"
  chk "control: that part's reason names the self-test" "$(grep -c "part a: the gate's own self-test failed (rc=1) before any stage ran" "$d/out")" "1"
  ## run 48754889212: every part, the sweeps and corpus parts too, stopped on a failed gate self-test
  fpg; for p in a corpus sweeps fixpoint; do sed -i.b '/^--- full part /d; /^full part: /d; /^xbackend diff/d' "$d/r/$p.log"; echo "  full gate self-test failed (rc=1)" >> "$d/r/$p.log"; done
  chk "class pr: every part stopped on a failed self-test (no sweeps STATUS, no xbackend line)" "$(cls)" "1:pr:1"
  fpg; for p in a corpus sweeps fixpoint; do sed -i.b '/^--- full part /d; /^full part: /d; /^xbackend diff/d' "$d/r/$p.log"; done
  chk "class infra: every part stopped with no verdict and no self-test failure" "$(cls)" "1:infra:1"
  fpg; part a s1,s2 "xbackend diff: paths=9 rows=9"; chk "class pr: two xbackend diff lines (the gate's wiring changed)" "$(cls)" "1:pr:1"
  fpg; redp a 'before-parts[unattributed]'; chk "class infra: before-parts with no recorded cause" "$(cls)" "1:infra:1"
  fpg; redp a 'before-parts[strict-forms rc=1]'; chk "class pr: before-parts naming a failed pre-build check" "$(cls)" "1:pr:1"
  fpg; redp a 'before-parts[part-stage1 rc=127]'; chk "class infra: before-parts whose cause exited 127" "$(cls)" "1:infra:1"
  fpg; redp a s2 '' '    full_e2e                     FAIL tests: the background walks exited rc=127'
  chk "class infra: a stage failure line with rc=127" "$(cls)" "1:infra:1"
  fpg; redp a s2 '' '    full_e2e                     FAIL row_x: rc=1'; chk "class pr: a stage failure line with rc=1" "$(cls)" "1:pr:1"
  fpg; redp a s2 s2; chk "class baseline: the only red stage moved a ceiling" "$(cls)" "1:baseline:1"
  chk "control: the verdict lists the moved stage" "$(grep -c '^      moved stages: s2$' "$d/out")" "1"
  fpg; redp a s1,s2 s2; chk "class pr: a moved stage beside a red stage that did not move" "$(cls)" "1:pr:1"
  fpg; redp a s2 s1; chk "class pr: a red stage the part did not name as moved" "$(cls)" "1:pr:1"
  fpg; redp corpus corpus-manifest; chk "class oracle-owed: corpus-manifest alone" "$(cls)" "1:oracle-owed:1"
  owedg; redp corpus corpus-manifest; chk "class oracle-owed: corpus-manifest beside a RESEED OWED fixpoint" "$(cls)" "1:oracle-owed:1"
  owedg; redp corpus corpus-manifest; redp a s2 s2; chk "class baseline: a movement beside an owed oracle and seed" "$(cls)" "1:baseline:1"
  owedg; chk "class reseed-owed: the RESEED OWED verdict" "$(cls)" "3:reseed-owed:1"
  fpg; redp fixpoint fixpoint '' '    full_fp                      DIFFER: seed=8 gas1=9 gas2=9'
  chk "class reseed-owed: a FIXPOINT red that is a stale seed (gas1 == gas2 != seed)" "$(cls)" "1:reseed-owed:1"
  fpg; redp fixpoint fixpoint '' '    full_fp                      DIFFER: seed=8 gas1=9 gas2=10'
  chk "class pr: a FIXPOINT red with Stage1 != Stage2" "$(cls)" "1:pr:1"
  fpg; redp fixpoint fixpoint; chk "class pr: a FIXPOINT red with no DIFFER line" "$(cls)" "1:pr:1"
  fpg; sed -i.b 's/^--- full part a: GREEN ---$/--- full part a: REFUSED before any stage ran ---/' "$d/r/a.log"
  chk "class pr: a part refused before any stage (an unstaged fixture)" "$(cls)" "1:pr:1"
  fpg; part a s1 ; chk "class pr: a part that skipped one of its stages" "$(cls)" "1:pr:1"
  ## --classify reads the verdict block of a whole gate.log, not the part output before it (#2105): each
  ## class in -> that class out, from the class line, and from the same log with its class line removed
  ## (a run from before #2071, or a green from before #2105). Row: `line:classify:classify-without-line`.
  clf() { aggregate "$T" "$d/r" "$O" > "$d/v" 2>&1; cat "$d/r"/*.log "$d/v" > "$d/g.log"
    sed '/^\*\*\* FULL GATE CLASS:/d' "$d/g.log" > "$d/g0.log"
    echo "$(sed -n 's/^\*\*\* FULL GATE CLASS: \(.*\) \*\*\*$/\1/p' "$d/g.log"):$(bash "$ROOT/scripts/full_parts.sh" --classify "$d/g.log"):$(bash "$ROOT/scripts/full_parts.sh" --classify < "$d/g0.log")"; }
  fpg; chk "--classify green: a whole green gate.log" "$(clf)" "green:green:green"
  fpg; sed -i.b 's/STATUS=RAN/STATUS=SKIPPED/' "$d/r/sweeps.log"; chk "--classify green: green without the sweeps" "$(clf)" "green:green:green"
  fpg; redp a s2; chk "--classify pr" "$(clf)" "pr:pr:pr"
  fpg; redp a s2 s2; chk "--classify baseline" "$(clf)" "baseline:baseline:baseline"
  fpg; redp corpus corpus-manifest; chk "--classify oracle-owed" "$(clf)" "oracle-owed:oracle-owed:oracle-owed"
  owedg; chk "--classify reseed-owed: the RESEED OWED verdict" "$(clf)" "reseed-owed:reseed-owed:reseed-owed"
  fpg; redp fixpoint fixpoint '' '    full_fp                      DIFFER: seed=8 gas1=9 gas2=9'
  chk "--classify reseed-owed: a stale-seed FIXPOINT red" "$(clf)" "reseed-owed:reseed-owed:reseed-owed"
  fpg; rm "$d/r/corpus.log"; chk "--classify infra: a missing part" "$(clf)" "infra:infra:infra"
  fpg; redp a s2 s2; clf > /dev/null; sed 's/^\*\*\* FULL GATE CLASS: baseline \*\*\*$/*** FULL GATE CLASS: pr ***/' "$d/g.log" > "$d/g1.log"
  chk "--classify: the log's own class line is the answer" "$(bash "$ROOT/scripts/full_parts.sh" --classify "$d/g1.log")" "pr"
  fpg; clf > /dev/null; sed '/^\*\*\* FULL GATE/d' "$d/g.log" > "$d/g2.log"
  chk "--classify infra: a gate.log with no '*** FULL GATE' line (the verdict job never ran)" "$(bash "$ROOT/scripts/full_parts.sh" --classify "$d/g2.log")" "infra"
  chk "--classify infra: an empty gate.log" "$(bash "$ROOT/scripts/full_parts.sh" --classify /dev/null)" "infra"
  chk "--classify: a missing file is an error, not a class" "$(bash "$ROOT/scripts/full_parts.sh" --classify "$d/nope" 2>/dev/null; echo "rc=$?")" "rc=2"
  ## Verdict blocks from before #2071, as the replay (scripts/metrics.sh) meets them: runs of 2026-12-04..11.
  vb() { printf '%s\n' '*** FULL GATE: FAILURES ***' '  the parts of gate object 0 (scripts/full_parts.sh, #1568):' "$@" | verdict_class; }
  chk "replay infra: before-parts in every part, no cause (run 47426348438)" "$(vb '    part e2e: --- full part e2e: FAILURES ---' '      red stages: before-parts' '    part ir: --- full part ir: FAILURES ---' '      red stages: before-parts')" "infra"
  chk "replay reseed-owed: fixpoint alone, gas1 == gas2 (run 47578395239)" "$(vb '    part fixpoint: --- full part fixpoint: FAILURES ---' '      red stages: fixpoint' '          full_fp                      DIFFER: seed=2271424 gas1=2283163 gas2=2283163')" "reseed-owed"
  chk "replay pr: fixpoint alone, gas1 != gas2 (run 47525213880)" "$(vb '    part fixpoint: --- full part fixpoint: FAILURES ---' '      red stages: fixpoint' '          full_fp                      DIFFER: seed=2228794 gas1=2230324 gas2=2230837')" "pr"
  chk "replay infra: a part with no log beside red stages (run 47391943884)" "$(vb '    part e2e: --- full part e2e: FAILURES ---' '      red stages: e2e' '    part sweeps: no log (the job did not run, was cancelled, or uploaded nothing)')" "infra"
  chk "replay: a verdict block with no verdict line is infra" "$(printf 'x\n' | verdict_class)" "infra"
  chk "replay: a GREEN block is green" "$(printf '*** FULL GATE: GREEN (sweeps RAN) ***\n' | verdict_class)" "green"
  ## #2146: full.sh's serial verdict through --with-class, in the shape full.sh prints it. `sv` gives
  ## "<class>:<line 2>:<count of '*** FULL GATE:' lines>:<count of class lines>".
  sv() { printf '%s\n' "$@" | bash "$ROOT/scripts/full_parts.sh" --with-class > "$d/sv"
    echo "$(sed -n 's/^\*\*\* FULL GATE CLASS: \(.*\) \*\*\*$/\1/p' "$d/sv"):$(sed -n 2p "$d/sv" | cut -c1-19):$(grep -c '^\*\*\* FULL GATE:' "$d/sv"):$(grep -c '^\*\*\* FULL GATE CLASS:' "$d/sv")"; }
  SF='*** FULL GATE: FAILURES ***'; SS='  stages that failed (from the per-stage logs of this run):'
  chk "serial pr: fixture-expect red, its indented GATE: FAIL named (the #2140 land)" \
    "$(sv "$SF" '      red stages: fixture-expect' "$SS" '    full_fixture_expect          GATE: FAIL — (a)=0 unstated=2')" "pr:*** FULL GATE CLASS:1:1"
  chk "serial baseline: only the x86 legacy ceiling moved" \
    "$(sv "$SF" '      red stages: x86-legacy' '      moved stages: x86-legacy' "$SS")" "baseline:*** FULL GATE CLASS:1:1"
  chk "serial pr: a moved ratchet beside another red stage" \
    "$(sv "$SF" '      red stages: x86-legacy,e2e' '      moved stages: x86-legacy' "$SS")" "pr:*** FULL GATE CLASS:1:1"
  chk "serial oracle-owed: corpus-manifest alone" \
    "$(sv "$SF" '      red stages: corpus-manifest' "$SS")" "oracle-owed:*** FULL GATE CLASS:1:1"
  chk "serial reseed-owed: fixpoint alone with gas1 == gas2 != seed" \
    "$(sv "$SF" '      red stages: fixpoint' "$SS" '    full_fp                      DIFFER: seed=1 gas1=2 gas2=2')" "reseed-owed:*** FULL GATE CLASS:1:1"
  chk "serial pr: a pre-stage check with its cause" \
    "$(sv "$SF" '      red stages: before-parts[strict-forms rc=1]' "$SS")" "pr:*** FULL GATE CLASS:1:1"
  chk "serial infra: a stage tool that could not run (rc=127)" \
    "$(sv "$SF" '      red stages: e2e' "$SS" '    full_e2e                     FAIL e2e: rc=127')" "infra:*** FULL GATE CLASS:1:1"
  chk "plant: the serial block before #2146 (no red stages line) could only read as infra" \
    "$(sv "$SF" "$SS" '    NO per-stage log carries a failure line — the cause is in this script'"'"'s')" "infra:*** FULL GATE CLASS:1:1"
  chk "serial reseed-owed: the RESEED OWED verdict" \
    "$(sv '*** FULL GATE: RESEED OWED (sweeps RAN) ***' '    Every stage is green except FIXPOINT')" "reseed-owed:*** FULL GATE CLASS:1:1"
  chk "serial pr: a refusal before any stage" "$(sv '*** FULL GATE: REFUSED — x ***')" "pr:*** FULL GATE CLASS:1:1"
  sv '*** FULL GATE: GREEN — but the SWEEPS DID NOT RUN (sweeps STATUS=SKIPPED): the aarch64/' '    riscv64 x' '    landing x. ***' '    corpus enum:     y' > /dev/null
  chk "serial green: the class line follows the whole three-line verdict" "$(sed -n 4p "$d/sv"):$(sed -n 5p "$d/sv")" "*** FULL GATE CLASS: green ***:    corpus enum:     y"
  T="$T0"

  green; echo "full part cover: zz a  b|c — d	e" >> "$d/r/a.log"; run > /dev/null
  chk "control: a coverage value keeps its spaces, tabs and punctuation" "$(grep -cF "    [a] zz a  b|c — d	e" "$d/out")" "1"

  ## collect: the artifacts as download-artifact@v4 lays them out (one directory per artifact)
  coll() { rm -rf "$d/dl" "$d/p" "$d/g.log"; green
    for p in a corpus sweeps; do mkdir -p "$d/dl/gate-$O-$p/parts"; cp "$d/r/$p.log" "$d/dl/gate-$O-$p/parts/"; done; }
  coll; collect "$T" "$d/dl" "$O" "$d/p" "$d/g.log"
  chk "control: collect copies the table's parts" "$(ls "$d/p" | tr '\n' ' ')" "a.log corpus.log sweeps.log "
  chk "control: collect writes gate.log in table order" "$(grep -o '^--- full part [a-z]*' "$d/g.log" | tr '\n' '|')" "--- full part a|--- full part corpus|--- full part sweeps|"
  coll; mkdir -p "$d/dl/gate-$O-extra/parts"; part extra s9; cp "$d/r/extra.log" "$d/dl/gate-$O-extra/parts/"
  collect "$T" "$d/dl" "$O" "$d/p" "$d/g.log"; aggregate "$T" "$d/p" "$O" > "$d/out" 2>&1
  chk "plant: an uploaded part the table does not name reaches the aggregate and is red" "$?:$(grep -c 'part extra: a log for a part the table does not name' "$d/out")" "1:1"
  chk "control: an extra part's log follows the table's in gate.log" "$(grep -o '^--- full part [a-z]*' "$d/g.log" | tail -1)" "--- full part extra"
  coll; mkdir -p "$d/dl/gate-$O/parts" "$d/dl/gate-fedcba98-x/parts"; echo decoy > "$d/dl/gate-$O/parts/zz.log"; echo decoy > "$d/dl/gate-fedcba98-x/parts/yy.log"
  collect "$T" "$d/dl" "$O" "$d/p" "$d/g.log"
  chk "control: collect ignores the aggregate's artifact and another object's" "$(ls "$d/p" | tr '\n' ' ')" "a.log corpus.log sweeps.log "

  ## The workflow's own shell (#1646 review N4): each step that tees into parts/ makes it first, since
  ## tee opens its file before full.sh runs, and a missing directory turns every part red.
  chk "the real gate.yml: every step that writes parts/ creates it first" "$(workflow_parts_ok "$ROOT/.github/workflows/gate.yml"; echo $?)" "0"
  sed '/^          mkdir -p parts$/d' "$ROOT/.github/workflows/gate.yml" > "$d/g.yml"
  chk "plant: a gate.yml whose part step tees into parts/ without creating it is refused" "$(workflow_parts_ok "$d/g.yml" 2>/dev/null; echo $?)" "1"

  printf 'if full_part_runs s1; then\nfi\nif full_part_runs s2; then\nfi\nif full_part_runs xb; then\nfi\nif full_part_runs sweeps; then\nfi\n' > "$d/f.sh"
  guards_match_table "$d/f.sh" "$T" > /dev/null; chk "control: one guard per table stage matches" "$?" "0"
  printf 'if full_part_runs s9; then\n' >> "$d/f.sh"; guards_match_table "$d/f.sh" "$T" > /dev/null
  chk "plant: a guard whose stage is in no part is refused" "$?" "1"
  printf 'if full_part_runs s1; then\nif full_part_runs xb; then\nif full_part_runs sweeps; then\n' > "$d/f.sh"
  guards_match_table "$d/f.sh" "$T" > /dev/null; chk "plant: a table stage with no guard is refused" "$?" "1"
  printf 'if full_part_runs s1; then\nif full_part_runs s1; then\nif full_part_runs s2; then\nif full_part_runs xb; then\nif full_part_runs sweeps; then\n' > "$d/f.sh"
  guards_match_table "$d/f.sh" "$T" > /dev/null; chk "plant: a stage guarded twice is refused" "$?" "1"
  guards_match_table "$ROOT/scripts/full.sh" "$(bash "$ROOT/scripts/full.sh" --parts)"
  chk "the real scripts/full.sh: every guard is a table stage and every table stage is guarded once" "$?" "0"
  ## #1873: FIXPOINT runs once, in a part of its own rather than on the critical path of every part
  ## (38-59 of each part's 66-96 minutes, run 44932527031), together with module-checks, the one stage
  ## that reads what it writes (target/gas1.s) and that a part without it SKIPPED silently.
  chk "the real scripts/full.sh: FIXPOINT's part is FIXPOINT and module-checks" "$(bash "$ROOT/scripts/full.sh" --parts | awk '$2 == "fixpoint" { p = $1 } { s[$1] = s[$1] "," $2 } END { print p ":" s[p] }')" "fixpoint:,fixpoint,module-checks"
  ## #2106: gate.yml runs exactly the table's parts, each once, and the aggregate over the REAL table
  ## requires every one of them (strict-typed and census included): a part that did not run is red.
  local TR G="$ROOT/.github/workflows/gate.yml" p
  TR="$(bash "$ROOT/scripts/full.sh" --parts)"
  matrix_matches_table "$G" "$TR"; chk "the real gate.yml: its jobs and part matrix run exactly the table's parts, each once" "$?" "0"
  for p in $(sed -nE 's/^ *part: \[(.*)\] *$/\1/p' "$G" | tr ',' ' '); do
    sed -E "/^ *part: \[/{ s/\[$p, /[/; s/, $p([],])/\1/; }" "$G" > "$d/m.yml"
    matrix_matches_table "$d/m.yml" "$TR" > /dev/null; chk "plant: a gate.yml matrix without the part '$p' is refused" "$?" "1"
  done
  sed -E 's/^( *part: \[.*)\]/\1, extra]/' "$G" > "$d/m.yml"
  matrix_matches_table "$d/m.yml" "$TR" > /dev/null; chk "plant: a matrix part the table does not name is refused" "$?" "1"
  sed -E 's/^( *part: \[.*)\]/\1, fixpoint]/' "$G" > "$d/m.yml"
  matrix_matches_table "$d/m.yml" "$TR" > /dev/null; chk "plant: a part run by its own job and by the matrix is refused" "$?" "1"
  matrix_matches_table "$G" "$(printf '%s\n' "$TR" | grep -v '^census ')" > /dev/null; chk "plant: a matrix part whose stages left the table is refused" "$?" "1"
  T0="$T"; T="$TR"
  realg() { rm -rf "$d/r"; mkdir -p "$d/r"; local q
    for q in $(printf '%s\n' "$T" | awk '{ print $1 }' | uniq); do part "$q" "$(printf '%s\n' "$T" | awk -v q="$q" '$1 == q { print $2 }' | paste -sd, -)"; done; }
  realg; chk "control: every part of the real table green and complete is GREEN" "$(run)" "0:1"
  for p in $(printf '%s\n' "$T" | awk '{ print $1 }' | uniq); do
    realg; rm "$d/r/$p.log"; chk "plant: the real table without part '$p' is not GREEN" "$(run):$(grep -c "part $p: no log" "$d/out")" "1:1:1"
  done
  T="$T0"
  [ "$rc" = 0 ] && echo "full parts self-test: $n checks, 0 failed" || echo "full parts self-test: FAILED"
  return "$rc"
}

case "${1:-}" in
  --aggregate) aggregate "$(bash "$ROOT/scripts/full.sh" --parts)" "${2:?the directory of part logs}" "${3:-}" ;;
  --collect) collect "$(bash "$ROOT/scripts/full.sh" --parts)" "${2:?the download directory}" "${3:?the gate object}" "${4:?the parts directory}" "${5:?the gate log}" ;;
  --classify) classify "${2:-}" ;;
  --with-class) with_class ;;
  --self-test) self_test ;;
  -h|--help|'') sed -n '2,/^set -u/p' "${BASH_SOURCE[0]}" | sed '$d'; [ -n "${1:-}" ] ;;
  *) echo "full parts: unknown argument '$1' (try --help)" >&2; exit 2 ;;
esac

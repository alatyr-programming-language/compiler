#!/usr/bin/env bash
# scripts/full.sh — the AUTHORITATIVE integration gate for a src/ change.
#
# The INPUT-SET check first (scripts/corpus_enum_check.sh: the git index and the worktree must name
# the same `.al` corpus, 0.085 s measured, no compiler needed — a fixture that is written but never `git
# add`ed is invisible to the two oracle stages and visible to e2e and all three sweeps, and no later
# stage can see that, issue #645). Then the SPEC-PIN join (scripts/spec_pin_check.sh: the five places
# that state the specification revision — `src/spec_revision.al`, README.md, AGENTS.md "The pin",
# scripts/package_cli_test.sh's expected `--version` line, seed/VERSION — must name ONE number, no
# compiler needed, issue #1000). Then fixpoint (byte-for-byte self-reproduction: seed == Stage1 == Stage2) + the full e2e suite + the
# per-file four-backend CORPUS MANIFEST (scripts/corpus_manifest.sh: every tracked test/*.al on all four
# backends, ~1.5 min) + the `fmt` ARBITER over both corpora (scripts/fmt_corpus.sh: `run(fmt(x)) == run(x)`
# and `fmt(fmt(x)) == fmt(x)` over every tracked test/*.al, plus idempotence over the compiler's own
# src/+lib/ modules — the ONLY thing that sees a silent source rewrite, ~1 min at --jobs 8) + the IDIOM
# gate (scripts/idiom_gate.sh: a duplicate-DECISION detector against a reviewed baseline, ~2 s, no
# compiler needed) + the CONDITIONAL sweeps (scripts/sweeps.sh skips them for an x86-emit-only change). A skipped sweep is
# NOT a passed sweep: this script reads sweeps.sh's `STATUS=` line and says so in the verdict, so a
# GREEN gate can never be mistaken for one that exercised the non-x86 backends. Run this in the
# integration worktree before merging; a green result is the bar for landing a source change. For a
# reseed (seed != Stage1 expected), verify Stage2 == Stage3 separately (see "Reproducibility" in AGENTS.md).
#
# Usage (inside `nix develop`):  bash scripts/full.sh [--force-sweeps] [<base-ref>]
#                                bash scripts/full.sh --self-test
#                                bash scripts/full.sh --shared-build <dir>   (gate.yml's build job, #2073)
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; cd "$ROOT" || exit 1

_full_gate_filter_guard() {
  if [ -n "${ALATYR_E2E_FILTER:-}" ]; then
    echo "FAIL: authoritative scripts/full.sh refuses non-empty ALATYR_E2E_FILTER; use scripts/e2e_fast.sh <filter> or run filtered scripts/e2e.sh directly." >&2
    return 2
  fi
  if [ -n "${ALATYR_E2E_FILTER_FILE:-}" ]; then
    echo "FAIL: authoritative scripts/full.sh refuses ALATYR_E2E_FILTER_FILE; it selects rows for scripts/pre_gate.sh, and a file of drop lines would leave a nearly complete run." >&2
    return 2
  fi
  ## One shard of E2E is never the gate's E2E (#2073): only `--e2e-shard` sets it, for e2e.sh alone.
  if [ -n "${ALATYR_E2E_SHARD:-}" ]; then
    echo "FAIL: authoritative scripts/full.sh refuses ALATYR_E2E_SHARD; gate.yml's shard jobs run 'full.sh --e2e-shard <k> <dir>' and the e2e part judges their union." >&2
    return 2
  fi
  return 0
}

_full_gate_filter_self_test() {
  local _full_probe_output _full_probe_rc
  _full_probe_output="$(
    ALATYR_E2E_FILTER=__full_gate_filter_probe__ bash "$ROOT/scripts/full.sh" 2>&1
  )"
  _full_probe_rc=$?
  if [ "$_full_probe_rc" = 0 ]; then
    echo "FAIL full gate self-test: filtered full.sh invocation exited successfully" >&2
    return 1
  fi
  case "$_full_probe_output" in
    *"FULL GATE: GREEN"*)
      echo "FAIL full gate self-test: filtered invocation announced an authoritative green result" >&2
      return 1
      ;;
  esac
  if [ "$_full_probe_rc" != 2 ]; then
    echo "FAIL full gate self-test: filtered full.sh exited with $_full_probe_rc, want 2" >&2
    return 1
  fi
  case "$_full_probe_output" in
    *"ALATYR_E2E_FILTER"*"scripts/e2e_fast.sh"*"scripts/e2e.sh"*) ;;
    *)
      echo "FAIL full gate self-test: rejection did not name the filter and allowed iteration paths" >&2
      return 1
      ;;
  esac
  echo "ok   full gate self-test: non-empty ALATYR_E2E_FILTER is rejected before the gate"
  _full_probe_output="$(ALATYR_E2E_FILTER_FILE=/dev/null bash "$ROOT/scripts/full.sh" 2>&1)"
  _full_probe_rc=$?
  case "$_full_probe_rc:$_full_probe_output" in
    2:*"refuses ALATYR_E2E_FILTER_FILE"*) echo "ok   full gate self-test: an inherited ALATYR_E2E_FILTER_FILE is rejected before the gate (#2070)" ;;
    *) echo "FAIL full gate self-test: full.sh with ALATYR_E2E_FILTER_FILE exited $_full_probe_rc without refusing it" >&2; return 1 ;;
  esac
  _full_probe_output="$(ALATYR_E2E_SHARD=1/4 bash "$ROOT/scripts/full.sh" 2>&1)"
  _full_probe_rc=$?
  case "$_full_probe_rc:$_full_probe_output" in
    2:*"refuses ALATYR_E2E_SHARD"*) echo "ok   full gate self-test: an inherited ALATYR_E2E_SHARD is rejected before the gate (#2073)" ;;
    *) echo "FAIL full gate self-test: full.sh with ALATYR_E2E_SHARD=1/4 exited $_full_probe_rc without refusing it" >&2; return 1 ;;
  esac
}

# The failure-shaped line the red-gate summary looks for in each per-stage log (#1491). A `failed=N`
# counter counts only as its own word: the IR DIFF coverage line carries `dump-failed=1` and
# `verify-failed=N`, which are reported, not gating, and matched an unanchored `failed=[1-9]` — so every
# red gate listed full_ir_diff as failed whatever that stage's verdict was.
# A stage's own verdict line may sit at column 0 or under the two-space indent most stage scripts print
# (#2146: fixture_expect.sh's `  GATE: FAIL — … unstated=2` went unnamed); deeper indents are nested output.
_FULL_STAGE_FAIL_RE='^(  )?(FAIL|GATE: FAIL|DIFFER|Terminated)|WRONG=[1-9]|(^|[^-])failed=[1-9]|exited [1-9]'

_full_stage_summary_self_test() {
  local line want got
  while IFS='|' read -r want line; do
    if printf '%s\n' "$line" | grep -qE "$_FULL_STAGE_FAIL_RE"; then got=hit; else got=miss; fi
    if [ "$got" != "$want" ]; then
      echo "FAIL full gate self-test: stage summary pattern gave $got, want $want, on: $line" >&2
      return 1
    fi
  done <<'EOF'
miss|ir diff: programs=2484 agree=713 disagree=4 attributed=3 unexplained=1 verify-failed=0 dump-failed=1
miss|ir diff: programs=2484 verify-failed=2 dump-failed=0
hit|*** e2e: rows=3264 executed=3264 lost=0 assertions=4360 skipped=0 missing=0 failed=2 reobserved=0 ***
hit|pilots: libraries=3 tests=11 programs=3 cases=6 failed=1
miss|pilots: libraries=3 tests=11 programs=3 cases=6 failed=0
hit|FAIL golden ig_agg: the built IR and every refusal equal the golden report
hit|  GATE: FAIL — (a)=0 malformed=0 stale=0 unlisted=0 changed=0 orphan=0 unissued=0 table=0 unobserved=0 unstated=2; all must be 0 (see --list <name>)
miss|  GATE: ok — every directive is met on every backend of this walk
hit|  FAIL: Stage1 != Stage2 in the emitted GAS
miss|    FAIL planted: a nested self-test line
EOF
  echo "ok   full gate self-test: the red-gate stage summary skips dump-failed=/verify-failed= counters (#1491) and names an indented GATE: FAIL (#2146)"
}

## RESEED OWED (#2043). The most common red was FIXPOINT alone with `seed != Stage1` and `Stage1 ==
## Stage2`: the committed seed is stale against src/, which only the integrator's promotion answers, and
## every lane and the integrator read logs by hand to tell it from a real red (41 of 96 gate.yml runs
## failed over 2026-11-30..12-07; in 16 of the 40 readable ones the fixpoint part was the only red
## part). So it has its own verdict, `*** FULL GATE: RESEED OWED …`, exactly when that is the ONLY red:
## any other red stage, a Stage1 != Stage2 disagreement or an empty Stage1 emission stays FAILURES. The
## verdict never contains `FULL GATE: GREEN`, and the gate exits 3, so every reader that lands on GREEN
## (queue.sh, land.sh) still refuses it until a promotion.
##
## full_fp_reseed_owed RC LOG SEED-GAS GAS1 GAS2 EPOCH -> 0 when this run's FIXPOINT is that case. It does
## not take fixpoint.sh's word alone: the line must be there, and the three GAS files THIS run wrote must
## say the same (Stage1 == Stage2, non-empty, the seed apart).
full_fp_reseed_owed() {
  local m
  [ "$1" = 4 ] || return 1
  [ "$(grep -c '^fixpoint: RESEED OWED — seed != Stage1, Stage1 == Stage2 (' "$2" 2>/dev/null)" = 1 ] || return 1
  grep -qE '^(fixpoint: DIVERGED|mid-promotion:|FAIL)' "$2" 2>/dev/null && return 1
  [ -s "$4" ] && [ -s "$5" ] && [ -f "$3" ] || return 1
  for m in "$3" "$4" "$5"; do
    [ "$(stat -c %Y "$m" 2>/dev/null || stat -f %m "$m")" -ge "$6" ] || return 1
  done
  cmp -s "$4" "$5" && ! cmp -s "$3" "$4"
}
## full_verdict_kind FAIL RESEED-OWED -> GREEN, RESEED-OWED or FAILURES: any other red wins (#2043)
full_verdict_kind() {
  if [ "$1" != 0 ]; then echo FAILURES; elif [ "$2" = 1 ]; then echo RESEED-OWED; else echo GREEN; fi
}
_full_reseed_owed_self_test() {
  local d e rc=0 n=0 got
  d="$(mktemp -d)"; e=$(( $(date +%s) - 5 ))
  ck() { n=$((n + 1)); [ "$2" = "$3" ] || { echo "FAIL full gate self-test: $1: got $2, want $3" >&2; rc=1; }; }
  plant() { # seed gas1 gas2 log-line...
    printf '%s' "$1" > "$d/s"; printf '%s' "$2" > "$d/1"; printf '%s' "$3" > "$d/2"; shift 3
    { echo "DIFFER: seed=1 gas1=1 gas2=1"; printf '%s\n' "$@"; } > "$d/log"; }
  owed() { full_fp_reseed_owed "${1:-4}" "$d/log" "$d/s" "$d/1" "$d/2" "${2:-$e}"; echo $?; }
  L='fixpoint: RESEED OWED — seed != Stage1, Stage1 == Stage2 (1 lines)'
  plant 'a' 'b' 'b' "$L";                   ck "control: seed != Stage1 == Stage2 is RESEED OWED" "$(owed)" 0
  plant 'a' 'b' 'c' "$L";                   ck "plant: Stage1 != Stage2 (gas1 != gas2) is not RESEED OWED, whatever the log says" "$(owed)" 1
  plant 'a' 'b' 'c' 'fixpoint: DIVERGED — x'; ck "plant: a DIVERGED fixpoint is not RESEED OWED" "$(owed)" 1
  plant 'a' '' '' "$L";                     ck "plant: an empty Stage1 emission is not RESEED OWED" "$(owed)" 1
  plant 'b' 'b' 'b' "$L";                   ck "plant: seed == Stage1 is not RESEED OWED (it would have been green)" "$(owed)" 1
  plant 'a' 'b' 'b';                        ck "plant: no RESEED OWED line from fixpoint.sh is not RESEED OWED" "$(owed)" 1
  plant 'a' 'b' 'b' "$L" "$L";              ck "plant: two RESEED OWED lines are not RESEED OWED" "$(owed)" 1
  plant 'a' 'b' 'b' "$L" 'mid-promotion: x'; ck "plant: a mid-promotion run is not RESEED OWED" "$(owed)" 1
  plant 'a' 'b' 'b' "$L" 'FAIL: x';         ck "plant: a FAIL line in the fixpoint log is not RESEED OWED" "$(owed)" 1
  plant 'a' 'b' 'b' "$L";                   ck "plant: fixpoint.sh rc 2 (a build failed) is not RESEED OWED" "$(owed 2)" 1
  plant 'a' 'b' 'b' "$L";                   ck "plant: GAS older than this run is not RESEED OWED" "$(owed 4 $((e + 3600)))" 1
  ck "control: nothing red is GREEN" "$(full_verdict_kind 0 0)" GREEN
  ck "control: RESEED OWED alone is RESEED-OWED" "$(full_verdict_kind 0 1)" RESEED-OWED
  ck "plant: RESEED OWED beside any other red stage is FAILURES" "$(full_verdict_kind 1 1)" FAILURES
  ck "plant: a red stage without it is FAILURES" "$(full_verdict_kind 1 0)" FAILURES
  rm -rf "$d"
  [ "$rc" = 0 ] && echo "ok   full gate self-test: RESEED OWED only for seed != Stage1 == Stage2 and nothing else red ($n checks, #2043)"
  return "$rc"
}

## X86 LEGACY, a stage of its own (#2071). The legacy ratchet runs inside `ir_census.sh --gate` with the
## verifier and fails the same rc, so its red used to be printed as `ir-verifier` although the verifier
## accepted every function (3 of 38 red runs, 2026-12-04..11). Two deciders over that one log:
##
## full_irv_x86_only RC LOG -> 0 when the census's failure is the x86 legacy gate's alone: rc 1, the x86
## legacy FAIL banner, the backends' own pass line (the targets slice ran to its analysis), the verifier's
## pass banner wherever the verifier reported at all (the whole census, run serially; the targets slice of
## #2073 step 3 has no verifier), and no other `*** … FAIL` line. The census stage (ir-verifier serially,
## ir-targets in parts) is then not red for it; x86-legacy is.
full_irv_x86_only() {
  [ "$1" = 1 ] && grep -q '^\*\*\* x86 legacy gate: FAIL' "$2" &&
    grep -q '^ir targets gate: all four backends lower from the shared IR' "$2" &&
    { ! grep -q '^ir census gate: ' "$2" || grep -q '^\*\*\* ir census gate: the verifier accepted all ' "$2"; } &&
    ! grep -E '^\*\*\* .*FAIL' "$2" | grep -vq '^\*\*\* x86 legacy gate: FAIL'
}
## full_x86_legacy LOG -> ok (a measurement, every set at or below its ceiling), moved (the ratchet's
## FAIL: a count rose above its ceiling, every ratchet line a FAIL, NOTE or ACKNOWLEDGED one — a baseline
## movement, full_moved), or red (no measurement, the census incomplete, a baseline it cannot read).
full_x86_legacy() {
  grep -qE '^x86 legacy gate: src=' "$1" || { echo red; return; }
  if ! grep -q '^\*\*\* x86 legacy gate: FAIL' "$1"; then echo ok
  elif grep -q '^\*\*\* x86 legacy gate: FAIL — the emission census is incomplete' "$1"; then echo red
  elif grep -q '^x86 legacy ratchet: FAIL — ' "$1" &&
       ! grep '^x86 legacy ratchet: ' "$1" | grep -vqE '^x86 legacy ratchet: (FAIL — |NOTE — |[a-z]+ is [0-9]+ ABOVE the ceiling .*ACKNOWLEDGED\.$)'; then echo moved
  else echo red; fi
}
## full_x86_legacy_say STAGE-LOG -> the stage's own verdict line. Never the census's lines again: irc_run
## already printed them, and land.sh's follow reader needs the held `x86 legacy gate: every set …` line
## exactly once in the gate log (a re-echo here refused #2077's own green landing, 2026-12-12).
full_x86_legacy_say() {
  if grep -q '^x86 legacy gate: every set at or below' "$1" && ! grep -q '^\*\*\* x86 legacy gate: FAIL' "$1"; then
    echo "  ok x86-legacy: every set at or below its ceiling (the census's line above)"
  else
    echo "  x86-legacy: red (the census's FAIL lines above, and $1)"
  fi
}
_full_x86_legacy_self_test() {
  local d rc=0 n=0 V M B R I T C
  d="$(mktemp -d)"
  ck() { n=$((n + 1)); [ "$2" = "$3" ] || { echo "FAIL full gate self-test: $1: got $2, want $3" >&2; rc=1; }; }
  C='ir census gate: corpus 9/9 built'
  T='ir targets gate: all four backends lower from the shared IR, at or above the baseline'
  V="$C"$'\n''*** ir census gate: the verifier accepted all 9 built functions, and every run reported ***'$'\n'"$T"
  M='x86 legacy gate: src=1 lib=1 corpus=1 refused=1 total=3'
  B='*** x86 legacy gate: FAIL — x86_64 emits more functions through the legacy emitter (above) ***'
  R='x86 legacy ratchet: FAIL — x86_64 refuses MORE corpus programs than the ceiling: 927 -> 930'
  I='*** x86 legacy gate: FAIL — the emission census is incomplete (a broken walk, or the self-build, above) ***'
  lg() { printf '%s\n' "$@" > "$d/l"; }
  only() { full_irv_x86_only "$1" "$d/l"; echo $?; }
  lg "$V" "$M" "x86 legacy gate: every set at or below its legacy ceiling (src=1)"
  ck "control: a measured legacy gate at its ceilings is ok" "$(full_x86_legacy "$d/l")" ok
  lg "$V" "$M" "$R" "$B";        ck "control: a ceiling rise alone is a movement" "$(full_x86_legacy "$d/l")" moved
  ck "control: the census failing on the legacy gate alone leaves ir-verifier green" "$(only 1)" 0
  ck "plant: the same log with census rc 2 stays ir-verifier's red" "$(only 2)" 1
  lg "$C" "$T" "$M" "$R" "$B";   ck "plant: a verifier that reported without its pass banner keeps the census stage red" "$(only 1)" 1
  lg "$T" "$M" "$R" "$B";        ck "control: the targets slice (no verifier) failing on the legacy gate alone leaves ir-targets green" "$(only 1)" 0
  lg "$M" "$R" "$B";             ck "plant: without the backends' pass line (the slice did not reach its analysis) it stays red" "$(only 1)" 1
  lg "$V" "$M" "$R" "$B" '*** ir targets gate: FAIL — a backend lost IR coverage (above) ***'
  ck "plant: another FAIL banner beside it stays ir-verifier's red" "$(only 1)" 1
  lg "$V" "$M" "$R" "x86 legacy ratchet: no measurement for lib" "$B"
  ck "plant: a rise beside an unreadable measurement is red, not a movement" "$(full_x86_legacy "$d/l")" red
  lg "$V" "$M" "    tests: the background walks exited rc=127" "$I"
  ck "plant: an incomplete census is red, not a movement" "$(full_x86_legacy "$d/l")" red
  lg "$V" "x86 legacy gate: every set at or below its legacy ceiling (src=1)"
  ck "plant: no 'x86 legacy gate: src=' measurement is red" "$(full_x86_legacy "$d/l")" red
  lg "$V" "$M" "$B";             ck "plant: the FAIL banner with no ratchet FAIL line is red" "$(full_x86_legacy "$d/l")" red
  lg "$V" "$M";                  ck "control: no legacy FAIL banner is not the legacy gate's failure" "$(only 1)" 1
  lg "$M" "x86 legacy gate: every set at or below its legacy ceiling (src=1)"
  ck "plant: the stage re-printed a census line land.sh's follow reader counts (it needs exactly one)" \
    "$(full_x86_legacy_say "$d/l" | grep -cE '^(x86 legacy (gate|ratchet):|\*\*\* )')" 0
  ck "control: a held legacy gate says ok in the stage's own words" "$(full_x86_legacy_say "$d/l")" \
    "  ok x86-legacy: every set at or below its ceiling (the census's line above)"
  lg "$M" "$R" "$B";             ck "control: a ceiling rise is not said ok" "$(full_x86_legacy_say "$d/l" | cut -c1-17)" "  x86-legacy: red"
  rm -rf "$d"
  [ "$rc" = 0 ] && echo "ok   full gate self-test: the x86 legacy ratchet is its own stage, and a ceiling rise is a movement ($n checks, #2071)"
  return "$rc"
}
## The part bookkeeping a red verdict is classified from (#2071): what `before-parts` names, the moved
## list, and a `stage <name>: <n>s` line per stage. A fake two-part table, driven in subshells.
_full_part_marks_self_test() {
  local rc=0 n=0 out
  ck() { n=$((n + 1)); [ "$2" = "$3" ] || { echo "FAIL full gate self-test: $1: got [$2], want [$3]" >&2; rc=1; }; }
  drive() { # part, then shell code run between the pre-build checks and the stages
    ( FULL_PART_TABLE=$'x s1\nx s2\ny s3'; FULL_PART="$1"; FULL_PART_RED=""; FULL_PART_RAN=""; FULL_PART_MOVED=""
      FULL_PART_ANY=0; fail=0; _fp_cur=""; _fp_pre_red=""; _fp_pre_fail=0; _fp_s1_rc=0; _clk_name=""; _clk_t=$SECONDS
      eval "$2"
      for s in s1 s2 s3; do if full_part_runs "$s"; then eval "${3:-:}"; fi; done
      full_clock ""; full_part_mark
      echo "red=$FULL_PART_RED moved=$FULL_PART_MOVED ran=$FULL_PART_RAN" ) 2>&1; }
  out="$(drive x 'full_pre_end spec-pin 0; fail=1; full_pre_end strict-forms 1')"
  ck "plant: a failed pre-build check is named in before-parts with its rc" "$(printf '%s\n' "$out" | tail -1)" "red=before-parts[strict-forms rc=1] moved= ran=s1,s2"
  ck "control: every pre-build check and every stage of the part prints its wall time" "$(printf '%s\n' "$out" | grep -oE '^stage [a-z0-9-]+:' | grep -v '^stage setup-before-' | tr '\n' ' ')" "stage spec-pin: stage strict-forms: stage s1: stage s2: "
  out="$(drive y 'fail=1; full_pre_end spec-pin 0; full_pre_end wildcard-arms 2')"
  ck "plant: a pre-check that set fail with rc 0, and a later one with rc 2, are both named" "$(printf '%s\n' "$out" | tail -1)" "red=before-parts[spec-pin rc=0;wildcard-arms rc=2] moved= ran=s3"
  out="$(drive y '_fp_s1_rc=127; fail=1')"
  ck "plant: the part's own Stage1 build is named with its rc" "$(printf '%s\n' "$out" | tail -1)" "red=before-parts[part-stage1 rc=127] moved= ran=s3"
  out="$(drive y 'fail=1')"
  ck "plant: a red before the stages with no recorded cause says unattributed" "$(printf '%s\n' "$out" | tail -1)" "red=before-parts[unattributed] moved= ran=s3"
  out="$(drive x '' '[ "$s" = s2 ] && { fail=1; full_moved s2; }')"
  ck "control: a stage that moved a ceiling is red and listed as moved" "$(printf '%s\n' "$out" | tail -1)" "red=s2 moved=s2 ran=s1,s2"
  out="$(drive x '' 'fail=0')"
  ck "control: no red, no cause" "$(printf '%s\n' "$out" | tail -1)" "red= moved= ran=s1,s2"
  out="$(drive '' 'fail=1; full_pre_end spec-pin 0' '[ "$s" = s3 ] && { fail=1; full_moved s3; }')"
  ck "plant: the serial run (no part) records its red stages and causes too (#2146)" "$(printf '%s\n' "$out" | tail -1)" "red=before-parts[spec-pin rc=0],s3 moved=s3 ran=s1,s2,s3"
  out="$(drive '' '' '[ "$s" = s2 ] && fail=1')"
  ck "plant: a serial red in the middle stage is named, the stages after it stay clean (#2146)" "$(printf '%s\n' "$out" | tail -1)" "red=s2 moved= ran=s1,s2,s3"
  [ "$rc" = 0 ] && echo "ok   full gate self-test: before-parts names its cause, moved stages and stage wall times are recorded ($n checks, #2071)"
  return "$rc"
}

## PARTS (#1568). The stages fall into parts that share nothing but the compiler under test (Stage1
## built by the seed, which each part without E2E rebuilds for itself, as E2E does for the serial run),
## so `.github/workflows/gate.yml` runs them as parallel jobs, each on its own runner, and the
## authoritative verdict is `scripts/full_parts.sh --aggregate`: GREEN only when every part ran exactly
## its stages and went GREEN. With ALATYR_FULL_PART unset (the merge queue on omen, a lane's own run)
## every stage runs in order, as before. Every part runs the cheap pre-build stages itself. FIXPOINT is a
## part of its own (#1873), with the one stage that reads what it writes (module-checks, over
## target/gas1.s); the other parts take Stage1 from gate.yml's build job, which builds it from the seed
## once and runs the self-test once (#2073, SHARED BUILD below), and read nothing of FIXPOINT's. Without
## that job (ALATYR_FULL_SHARED_BUILD unset) each part rebuilds Stage1 from the seed, as before.
## FIXPOINT run in all four parts was 38-59 of each part's 66-96 minutes (run 44932527031). Its part
## measures the Stage2 FIXPOINT leaves in target/debug/alatyr, so a stage over Stage2 (#1824) belongs
## there. This table is the ONE place that says which stage belongs to which part. A stage it does not
## name refuses the gate, and the aggregate refuses a stage that ran twice or not at all. Dependencies
## decide the grouping: fixture-expect and xbackend read the corpus manifest's observed walk. Time
## decides the rest (#2073 step 2; run 48754808561, minutes on a 4-core runner after the 12-minute build
## job): E2E alone was 74, so gate.yml runs it as FULL_E2E_SHARDS shard jobs and the e2e part judges
## their union (E2E SHARDS below); fmt-corpus, idiom and pilots (8) left it for a part of their own,
## `fmt`. The ir part was 58: ir-verifier alone is 28 (its census self-build already overlaps the corpus
## passes), so sign-census (6), strict-typed (16) and ir-diff (5) are the part `ir-checks`. The census
## itself was then 36 of the ir part's 38 (run 48777949506), so it is two stages, `ir-verifier` and
## `ir-targets`, in parts of their own (step 3, THE IR CENSUS IN TWO STAGES below). #2106 (run
## 49149156581, seconds): ir-checks was 2563 (strict-typed 1454, sign-census 593, ir-diff 415) and corpus
## 2082 (corpus-manifest 955, ptrint-gate 943, the other six <= 13 each), so no part runs two heavy stages:
## strict-typed is a part of its own, and brand-census, ptrint-census, ptrint-gate and seed-forms are the part
## `census`, away from corpus-manifest and the two stages that read its observed walk.
FULL_PART_TABLE='fixpoint fixpoint
fixpoint module-checks
e2e e2e
fmt fmt-corpus
fmt idiom
fmt pilots
corpus corpus-manifest
corpus fixture-expect
corpus axis
corpus xbackend
census brand-census
census ptrint-census
census ptrint-gate
census seed-forms
ir ir-verifier
ir-targets ir-targets
ir-targets x86-legacy
ir-checks sign-census
ir-checks ir-diff
strict-typed strict-typed
sweeps sweeps
sweeps progen
sweeps container-matrix'
FULL_PART="${ALATYR_FULL_PART:-}"
FULL_PART_RAN=""; FULL_PART_RED=""; FULL_PART_MOVED=""; FULL_PART_ANY=0; _fp_cur=""

## full_part_runs STAGE -> 0 when STAGE runs in this invocation (every stage when no part is chosen), and
## records that it ran. A stage the table does not name sets fail and does not run.
## full_refused / full_refused_end -> the head and tail of a refusal before any stage ran. In part mode a
## refusal is that part's verdict, `--- full part <p>: REFUSED … ---`, so the run keeps one `*** FULL GATE`
## line (the aggregate's) even when every part refuses (#1570 review N4).
full_refused() { if [ -n "$FULL_PART" ]; then printf -- '--- full part %s: REFUSED' "$FULL_PART"; else printf '*** FULL GATE: REFUSED'; fi; }
## A serial refusal is a verdict, so its class line follows it (#2146), from the same verdict_class.
full_refused_end() {
  if [ -n "$FULL_PART" ]; then printf -- '---'
  else printf '***\n*** FULL GATE CLASS: %s ***' "$(printf '*** FULL GATE: REFUSED ***\n' | bash "$ROOT/scripts/full_parts.sh" --classify)"; fi
}

full_part_runs() {
  local owner
  owner="$(printf '%s\n' "$FULL_PART_TABLE" | awk -v s="$1" '$2 == s { print $1 }')"
  if [ -z "$owner" ]; then
    echo "  FAIL full parts: stage '$1' is in no part of FULL_PART_TABLE (scripts/full.sh, #1568)"
    fail=1; return 1
  fi
  if [ -n "$FULL_PART" ] && [ "$owner" != "$FULL_PART" ]; then full_clock ""; return 1; fi
  full_clock "$1"
  FULL_PART_RAN="${FULL_PART_RAN:+$FULL_PART_RAN,}$1"
  full_part_mark "$1"   # the serial verdict names its red stages too (#2146)
  return 0
}

## STAGE WALL TIMES (#2071): `stage <name>: <seconds>s` for every stage, so the critical path of a part
## can be read from its log (#2070 T-time). full_clock NEXT ends the stage that was running (nothing
## printed when none was) and starts NEXT ("" for none: the time until the next stage of this part is
## printed as `stage setup-before-<stage>:`, the part's own Stage1 build among it). The pre-build checks
## end through full_pre_end; `setup` is the self-test and the corpus enumeration before them.
_clk_name=""; _clk_t=0
full_clock() {
  if [ -n "$_clk_name" ]; then echo "stage $_clk_name: $((SECONDS - _clk_t))s"; _clk_t=$SECONDS
  elif [ -n "${1:-}" ]; then
    [ "$((SECONDS - _clk_t))" = 0 ] || echo "stage setup-before-$1: $((SECONDS - _clk_t))s"; _clk_t=$SECONDS
  fi
  _clk_name="${1:-}"
}

## full_pre_end NAME RC -> the pre-build check NAME has ended with RC: print its wall time, and when it
## set `fail`, record it as the cause a part's `before-parts` red names (#2071: one run was red in every
## part with `before-parts` and nothing else, and its cause could not be read).
_fp_pre_red=""; _fp_pre_fail=0
full_pre_end() {
  echo "stage $1: $((SECONDS - _clk_t))s"; _clk_t=$SECONDS; _clk_name=""
  if [ "$2" != 0 ] || { [ "$fail" != 0 ] && [ "$_fp_pre_fail" = 0 ]; }; then _fp_pre_red="${_fp_pre_red:+$_fp_pre_red;}$1 rc=$2"; fi
  _fp_pre_fail="$fail"
}

## full_moved STAGE -> STAGE's red is a ratchet's ceiling or floor moving, and nothing else in it failed.
## The part says so in `full part: <p> moved=`; scripts/full_parts.sh reads it as the `baseline` class
## when every red stage is one (#2071). Call it only where the stage has proved that is its only red.
full_moved() { FULL_PART_MOVED="${FULL_PART_MOVED:+$FULL_PART_MOVED,}$1"; }

## full_part_mark [NEXT] -> name the stage that just ended in FULL_PART_RED when it set `fail` (in part
## mode and, since #2146, serially: the serial verdict prints the list for its class line), then start NEXT
## clean. Only the verdicts read `fail`, so clearing it between stages changes
## nothing but the attribution; FULL_PART_ANY keeps the OR. A red before the first part stage (the
## pre-build stages) is named `before-parts`; FIXPOINT is a stage of its own part, `fixpoint` (#1873).
## Several stages print only a parenthetical on stdout, so without this a red part could not name its
## cause (#1570 review N2). `before-parts` carries its cause in brackets (#2071): the pre-build checks
## that failed and their rc (full_pre_end), and the part's own Stage1 build when it failed —
## `before-parts[strict-forms rc=1]`; `unattributed` when nothing recorded one.
full_part_mark() {
  local why
  if [ "$fail" != 0 ]; then
    why="$_fp_pre_red"
    [ "${_fp_s1_rc:-0}" = 0 ] || why="${why:+$why;}part-stage1 rc=$_fp_s1_rc"
    FULL_PART_RED="${FULL_PART_RED:+$FULL_PART_RED,}${_fp_cur:-before-parts[${why:-unattributed}]}"; FULL_PART_ANY=1
  fi
  fail=0; _fp_cur="${1:-}"
}

## full_failed_stages -> stdout: the first failure-shaped line of each stage log THIS run wrote. `fail=1`
## is set at ~60 sites and most print only a parenthetical note, so a red gate was undiagnosable from its
## own log: five PRs were refused overnight on one base with every echoed stage clean and no cause named
## (#1447). A line beginning `ok` is a planted negative test reporting itself, so it stays out.
full_failed_stages() {
  local found=0 slog off
  echo "  stages that failed (from the per-stage logs of this run):"
  while IFS= read -r slog; do
    [ -n "$slog" ] || continue
    off=$(grep -E "$_FULL_STAGE_FAIL_RE" "$slog" 2>/dev/null | grep -vE '^[[:space:]]*ok[[:space:]]' | head -1)
    [ -n "$off" ] || continue
    printf '    %-28s %s\n' "$(basename "$slog" .log)" "${off:0:150}"
    found=$((found + 1))
  done < <(find "$LOGDIR" -maxdepth 1 -name 'full_*.log' -newermt "@$gate_started_epoch" 2>/dev/null | sort)
  [ "$found" = 0 ] && echo "    NO per-stage log carries a failure line — the cause is in this script's"
  [ "$found" = 0 ] && echo "    own output above, or a stage wrote no log at all."
  return 0
}

## full_part_verdict -> the verdict of ONE part, then exit. It prints `--- full part <p>: …` and never a line
## containing `*** FULL GATE`, which only the aggregate may print (scripts/full_parts.sh): every reader takes
## the one `*** FULL GATE` line, so a part's green cannot be read as the gate's.
full_part_verdict() {
  local v n
  full_clock ""
  full_part_mark
  fail="${FULL_PART_ANY:-0}"
  echo "full part: $FULL_PART ran=$FULL_PART_RAN"
  echo "full part: $FULL_PART red=${FULL_PART_RED:-}"
  echo "full part: $FULL_PART moved=${FULL_PART_MOVED:-}"
  [ "$FULL_PART" = sweeps ] && echo "full part: sweeps STATUS=${sw_status:-UNKNOWN}"
  for v in ce_cover sp_cover wa_cover cf_cover sf_cover cm_cover fc_line ig_line sfr_cover irv_cover st_cover ird_cover pg_cover cmx_cover pl_cover; do
    n="${!v:-}"; [ -n "$n" ] && printf 'full part cover: %s %s\n' "${v%_*}" "$n"
  done
  case "$(full_verdict_kind "$fail" "$full_reseed_owed")" in
    FAILURES) echo "--- full part $FULL_PART: FAILURES ---"; full_failed_stages ;;
    RESEED-OWED)
      # The aggregate reads both lines (scripts/full_parts.sh): only the part that ran FIXPOINT may
      # say it, with no red stage (#2043). Exit 3, like the serial verdict: not GREEN.
      echo "full part: $FULL_PART reseed=owed"
      echo "--- full part $FULL_PART: RESEED OWED ---"; exit 3 ;;
    *) echo "--- full part $FULL_PART: GREEN ---" ;;
  esac
  exit "$fail"
}

## SHARED BUILD (#2073). Each part built its own Stage1 from the seed (10-19 minutes on a hosted runner,
## run 48652134606) and repeated this script's self-test. gate.yml's `build` job now runs
## `full.sh --shared-build DIR` once: the self-test, then Stage1 from the seed, written to DIR as
## `alatyr`, `alatyr.sha256`, `object` (the commit it built), `self-test.rc` and the logs. A part run
## with ALATYR_FULL_SHARED_BUILD=DIR takes that Stage1 instead of building one and does not repeat the
## self-test, after checking all of it below. The FIXPOINT part never takes it: building Stage1 from the
## seed and comparing it with Stage2 is that stage, so it builds its own and does not wait for the job.
## full_part_has STAGE -> 0 when the chosen part's stages include STAGE (the table decides, not names)
full_part_has() {
  [ -n "$FULL_PART" ] && printf '%s\n' "$FULL_PART_TABLE" | awk -v p="$FULL_PART" -v s="$1" '$1 == p && $2 == s { f = 1 } END { exit !f }'
}
## full_sha256 and full_shared_build_bad live in scripts/shared_build.sh, which sweeps.sh sources too (#2117)
. "$ROOT/scripts/shared_build.sh"
## full_e2e_took_shared E2E_LOG SNAPSHOT SHARED -> 0 when E2E measured the shared Stage1: it did not
## rebuild (e2e.sh prints `=== building Stage1` when it does) and its snapshot is that binary, byte for byte
full_e2e_took_shared() {
  ! grep -q '^=== building Stage1' "$1" 2>/dev/null && [ -s "$2" ] && cmp -s "$2" "$3"
}
_full_shared_build_self_test() {
  local d rc=0 n=0 O=0123abcd
  d="$(mktemp -d)"
  ck() { n=$((n + 1)); [ "$2" = "$3" ] || { echo "FAIL full gate self-test: $1: got [$2], want [$3]" >&2; rc=1; }; }
  good() { rm -rf "$d/s"; mkdir -p "$d/s"; printf 'stage1 bytes\n' > "$d/s/alatyr"
    full_sha256 "$d/s/alatyr" > "$d/s/alatyr.sha256"; echo "$O" > "$d/s/object"; echo 0 > "$d/s/self-test.rc"; }
  bad() { [ -n "$(full_shared_build_bad "$d/s" "${1:-$O}")" ] && echo 1 || echo 0; }
  good; ck "control: a complete shared build of this object is taken" "$(bad)" 0
  good; ck "plant: a shared build of another object is refused" "$(bad fedcba98)" 1
  good; ck "plant: no gate object named is refused" "$(full_shared_build_bad "$d/s" '' | grep -c .)" 1
  good; echo 1 > "$d/s/self-test.rc"; ck "plant: a build whose self-test failed is refused" "$(bad)" 1
  good; rm "$d/s/self-test.rc"; ck "plant: a build that never recorded its self-test is refused" "$(bad)" 1
  good; printf 'other bytes\n' > "$d/s/alatyr"; ck "plant: a Stage1 that is not the recorded one is refused" "$(bad)" 1
  good; rm "$d/s/alatyr.sha256"; ck "plant: a Stage1 with no recorded sha256 is refused" "$(bad)" 1
  good; rm "$d/s/alatyr"; ck "plant: a build with no Stage1 is refused" "$(bad)" 1
  good; rm -rf "$d/s"; ck "plant: a missing shared build is refused" "$(bad)" 1
  good; cp "$d/s/alatyr" "$d/snap"; echo '*** e2e: all green ***' > "$d/e2e.log"
  ck "control: E2E that measured the shared Stage1 is accepted" "$(full_e2e_took_shared "$d/e2e.log" "$d/snap" "$d/s/alatyr"; echo $?)" 0
  echo '=== building Stage1 (seed builds the current tree) ===' >> "$d/e2e.log"
  ck "plant: E2E that rebuilt Stage1 is refused" "$(full_e2e_took_shared "$d/e2e.log" "$d/snap" "$d/s/alatyr"; echo $?)" 1
  echo '*** e2e: all green ***' > "$d/e2e.log"; printf 'other bytes\n' > "$d/snap"
  ck "plant: E2E whose snapshot is another binary is refused" "$(full_e2e_took_shared "$d/e2e.log" "$d/snap" "$d/s/alatyr"; echo $?)" 1
  rm -f "$d/snap"; ck "plant: E2E with no snapshot is refused" "$(full_e2e_took_shared "$d/e2e.log" "$d/snap" "$d/s/alatyr"; echo $?)" 1
  rm -rf "$d"
  [ "$rc" = 0 ] && echo "ok   full gate self-test: a part takes the shared Stage1 only of its own object, self-test passed, hash matching ($n checks, #2073)"
  return "$rc"
}

## E2E SHARDS (#2073 step 2). E2E alone took 74 minutes on a hosted runner (run 48754808561), and
## two of its rows were two thirds of its row-seconds. The longer, env_size_test, is now four rows
## (`part-1-of-4`..`part-4-of-4`, two self-builds each; 34-43 min as one row in runs
## 48777949506/48777964721, 870-1975 s as two rows of four, #2110). Those four rows are e2e.sh's
## E2E_SHARD_ALONE. gate.yml runs E2E as FULL_E2E_SHARDS jobs, `full.sh --e2e-shard <k> <dir>`
## (ALATYR_E2E_SHARD=k/n for scripts/e2e.sh, which puts each of those rows in a shard alone, 1 to 4,
## and every other row, osplit_arena_mode_test among them, in shard 5), each on the build job's
## Stage1. Each leaves
## in <dir>: `shard` (k/n), `object`, `rc`, `e2e.log`, `rows.tsv` (the table index and text of every row
## it ran) and `snapshot.sha256` (the binary e2e.sh measured). The E2E stage of the e2e part, handed
## their directories (ALATYR_FULL_E2E_SHARDS), runs no row itself: it is green only when the n shards
## are exactly 1..n of this object, each green and measuring the shared Stage1, and their rows put
## together are this tree's whole table, each row once (`ALATYR_E2E_LIST_ROWS`). That is the
## completeness e2e.sh proves for one run (#600), proved over the union. Without shards (omen, a lane's
## run) the stage runs e2e.sh whole, as before.
FULL_E2E_SHARDS=5
## full_e2e_shards_bad DIR OBJECT STAGE1_SHA256 N TABLE -> stdout: why the shard directories under DIR
## (each `*/shard`, at any depth up to 3) are not this object's whole E2E, one reason a line; nothing
## when they are. TABLE is a file of every row of this tree's table, one a line, in table order.
full_e2e_shards_bad() {
  local dir="$1" obj="$2" sha="$3" n="$4" table="$5" f s k got seen="" rows
  [ -d "$dir" ] || { echo "no shard directory '$dir'"; return 0; }
  rows="$(mktemp)"
  while IFS= read -r f; do
    s="$(dirname "$f")"; got="$(cat "$f" 2>/dev/null)"; k="${got%%/*}"
    case "$got" in
      [1-9]*/"$n") ;;
      *) echo "shard ${s##*/}: says '$got', the gate runs shards 1..$n"; continue ;;
    esac
    case "$k" in *[!0-9]*) echo "shard ${s##*/}: says '$got', not <k>/$n"; continue ;; esac
    if [ "$k" -gt "$n" ]; then echo "shard $got: there are only $n shards"; continue; fi
    case " $seen " in *" $k "*) echo "shard $got: reported twice"; continue ;; esac
    seen="$seen $k"
    [ "$(cat "$s/object" 2>/dev/null)" = "$obj" ] || echo "shard $got: ran object '$(cat "$s/object" 2>/dev/null)', this part gates '$obj'"
    [ "$(cat "$s/rc" 2>/dev/null)" = 0 ] || echo "shard $got: rc='$(cat "$s/rc" 2>/dev/null)', want 0"
    [ "$(grep -cx '\*\*\* e2e: all green \*\*\*' "$s/e2e.log" 2>/dev/null)" = 1 ] || echo "shard $got: its e2e.log does not say '*** e2e: all green ***' exactly once"
    grep -qE "^\*\*\* e2e: rows=[0-9]+ .* filter='' shard=$k/$n \*\*\*\$" "$s/e2e.log" 2>/dev/null || echo "shard $got: its e2e.log has no unfiltered counts line for shard $k/$n"
    [ -n "$sha" ] && [ "$(cat "$s/snapshot.sha256" 2>/dev/null)" = "$sha" ] || echo "shard $got: measured the binary '$(cat "$s/snapshot.sha256" 2>/dev/null)', the shared Stage1 is '$sha'"
    if [ -f "$s/rows.tsv" ]; then cat "$s/rows.tsv" >> "$rows"; else echo "shard $got: no rows.tsv (which rows it ran is unknown)"; fi
  done < <(find "$dir" -mindepth 1 -maxdepth 3 -name shard -type f | sort)
  for k in $(seq 1 "$n"); do
    case " $seen " in *" $k "*) ;; *) echo "shard $k/$n: missing (its job did not run, failed early, or uploaded nothing)" ;; esac
  done
  ## The union, by table index and text: every row once, nothing else.
  if ! diff <(awk '{ print NR "\t" $0 }' "$table") <(sort -t "$(printf '\t')" -k1,1n -s "$rows") > "$rows.diff"; then
    echo "the shards' rows are not this tree's table, each row once: $(grep -c '^<' "$rows.diff") table row(s) not run, $(grep -c '^>' "$rows.diff") run row(s) not in the table or run twice"
    grep -E '^[<>]' "$rows.diff" | head -3 | sed 's/^/  /'
  fi
  rm -f "$rows" "$rows.diff"
  return 0
}
_full_e2e_shards_self_test() {
  local d rc=0 n=0 O=0123abcd S=5ha k
  d="$(mktemp -d)"
  ck() { n=$((n + 1)); [ "$2" = "$3" ] || { echo "FAIL full gate self-test: $1: got [$2], want [$3]" >&2; rc=1; }; }
  printf 'run a 42 \nrun b 7 \next_test heavy \nrun a 42 \nrun c 0 \n' > "$d/table"
  shard() { # k rows-as-table-indices…
    local k="$1" s="$d/x/art-$1" i; shift; mkdir -p "$s"
    echo "$k/3" > "$s/shard"; echo "$O" > "$s/object"; echo 0 > "$s/rc"; echo "$S" > "$s/snapshot.sha256"
    printf "*** e2e: rows=%s recorded=5 executed=%s lost=0 filter='' shard=%s/3 ***\n*** e2e: all green ***\n" "$#" "$#" "$k" > "$s/e2e.log"
    : > "$s/rows.tsv"; for i in "$@"; do printf '%s\t%s\n' "$i" "$(sed -n "${i}p" "$d/table")" >> "$s/rows.tsv"; done
  }
  good() { rm -rf "$d/x"; shard 1 3; shard 2 1 4; shard 3 2 5; }
  bad() { [ -n "$(full_e2e_shards_bad "$d/x" "${1:-$O}" "$S" 3 "$d/table")" ] && echo 1 || echo 0; }
  good; ck "control: three green shards of this object whose rows are the table, each once, are accepted" "$(bad)" 0
  good; sort -r "$d/x/art-2/rows.tsv" > "$d/r"; mv "$d/r" "$d/x/art-2/rows.tsv"; ck "control: a shard's rows in another order are accepted" "$(bad)" 0
  why() { full_e2e_shards_bad "$d/x" "$O" "$S" 3 "$d/table" | grep -c -- "$1"; }
  good; rm -rf "$d/x/art-2"; ck "plant: a missing shard is refused, by name" "$(why 'shard 2/3: missing')" 1
  good; mkdir -p "$d/x/again"; cp "$d/x/art-2/"* "$d/x/again/"; ck "plant: a shard reported twice is refused, by name" "$(why 'shard 2/3: reported twice')" 1
  good; shard 4 3; ck "plant: a shard beyond n is refused" "$(bad)" 1
  good; for k in 1 2 3; do sed -i.b "s|/3|/4|" "$d/x/art-$k/shard"; done; ck "plant: shards of another n are refused" "$(bad)" 1
  good; ck "plant: shards of another object are refused" "$(bad fedcba98)" 1
  good; echo 1 > "$d/x/art-3/rc"; ck "plant: a shard whose rc is 1 is refused" "$(bad)" 1
  good; sed -i.b 's/all green/FAILURES/' "$d/x/art-1/e2e.log"; ck "plant: a shard that is not all green is refused" "$(bad)" 1
  good; sed -i.b "s/filter=''/filter='run a'/" "$d/x/art-1/e2e.log"; ck "plant: a filtered shard is refused" "$(bad)" 1
  good; echo other > "$d/x/art-2/snapshot.sha256"; ck "plant: a shard that measured another binary is refused" "$(bad)" 1
  good; sed -i.b '/^4	/d' "$d/x/art-2/rows.tsv"; ck "plant: a table row no shard ran is refused" "$(bad)" 1
  good; printf '1\trun a 42 \n' >> "$d/x/art-3/rows.tsv"; ck "plant: a row run in two shards is refused" "$(bad)" 1
  good; printf 'run a 43 \n' > "$d/t2"; sed -n '2,5p' "$d/table" >> "$d/t2"; mv "$d/table" "$d/t1"; mv "$d/t2" "$d/table"
  ck "plant: shards of another table (a row's text differs) are refused" "$(bad)" 1; mv "$d/t1" "$d/table"
  good; rm "$d/x/art-3/rows.tsv"; ck "plant: a shard with no rows.tsv is refused" "$(bad)" 1
  rm -rf "$d/x"; mkdir -p "$d/x"; ck "plant: no shard at all is refused" "$(bad)" 1
  ## The real e2e.sh: its FULL_E2E_SHARDS shards partition its table, shards 1-4 are E2E_SHARD_ALONE's
  ## env_size_test parts, and osplit_arena_mode_test runs with every other row in shard 5 (#2110).
  ALATYR_E2E_LIST_ROWS=1 bash "$ROOT/scripts/e2e.sh" > "$d/real" 2>&1
  : > "$d/realsh"
  for k in $(seq 1 "$FULL_E2E_SHARDS"); do ALATYR_E2E_LIST_ROWS=1 ALATYR_E2E_SHARD="$k/$FULL_E2E_SHARDS" bash "$ROOT/scripts/e2e.sh" >> "$d/realsh" 2>&1; done
  ck "the real e2e.sh: its $FULL_E2E_SHARDS shards hold every table row once" "$(sort -t "$(printf '\t')" -k1,1n "$d/realsh" | cut -f2- | cmp -s - "$d/real" && [ -s "$d/real" ] && echo same)" same
  for k in 1 2 3 4; do
    ck "the real e2e.sh: shard $k runs env_size_test part-$k-of-4 alone" "$(ALATYR_E2E_LIST_ROWS=1 ALATYR_E2E_SHARD="$k/$FULL_E2E_SHARDS" bash "$ROOT/scripts/e2e.sh" | cut -f2-)" "ext_test env_size_test part-$k-of-4 "
  done
  ck "the real e2e.sh: shard 5 runs osplit_arena_mode_test" "$(ALATYR_E2E_LIST_ROWS=1 ALATYR_E2E_SHARD="5/$FULL_E2E_SHARDS" bash "$ROOT/scripts/e2e.sh" | cut -f2- | grep -cx 'ext_test osplit_arena_mode_test ')" 1
  ## The real assignment judged by the real judge: shard directories holding exactly the rows the real
  ## e2e.sh assigns are accepted, and the same with one row in no shard, or in two, are refused.
  real() { # plant: none | lost | twice
    local k s; rm -rf "$d/x"
    for k in $(seq 1 "$FULL_E2E_SHARDS"); do
      s="$d/x/art-$k"; mkdir -p "$s"
      echo "$k/$FULL_E2E_SHARDS" > "$s/shard"; echo "$O" > "$s/object"; echo 0 > "$s/rc"; echo "$S" > "$s/snapshot.sha256"
      printf "*** e2e: rows=1 recorded=1 executed=1 lost=0 filter='' shard=%s/%s ***\n*** e2e: all green ***\n" "$k" "$FULL_E2E_SHARDS" > "$s/e2e.log"
      ALATYR_E2E_LIST_ROWS=1 ALATYR_E2E_SHARD="$k/$FULL_E2E_SHARDS" bash "$ROOT/scripts/e2e.sh" > "$s/rows.tsv" 2>&1
    done
    case "$1" in
      lost) sed -i.b '1d' "$d/x/art-$FULL_E2E_SHARDS/rows.tsv" ;;
      twice) head -1 "$d/x/art-1/rows.tsv" >> "$d/x/art-$FULL_E2E_SHARDS/rows.tsv" ;;
    esac
    [ -n "$(full_e2e_shards_bad "$d/x" "$O" "$S" "$FULL_E2E_SHARDS" "$d/real")" ] && echo 1 || echo 0
  }
  ck "control: the real e2e.sh's $FULL_E2E_SHARDS shards are accepted as this table, each row once" "$(real none)" 0
  ck "plant: the real assignment with a row in no shard is refused" "$(real lost)" 1
  ck "plant: the real assignment with a row in two shards is refused" "$(real twice)" 1
  ck "plant: the real e2e.sh refuses a shard and a filter together" "$(ALATYR_E2E_LIST_ROWS=1 ALATYR_E2E_SHARD=1/2 ALATYR_E2E_FILTER=run bash "$ROOT/scripts/e2e.sh" 2>&1 | grep -c 'select rows two ways')" 1
  ck "plant: the real e2e.sh refuses shard 3 of 2" "$(ALATYR_E2E_LIST_ROWS=1 ALATYR_E2E_SHARD=3/2 bash "$ROOT/scripts/e2e.sh" > /dev/null 2>&1; echo $?)" 1
  rm -rf "$d"
  [ "$rc" = 0 ] && echo "ok   full gate self-test: the e2e part takes its shards only as this object's whole table, each row once, all green, on the shared Stage1 ($n checks, #2073)"
  return "$rc"
}

if [ "${1:-}" = "--parts" ]; then printf '%s\n' "$FULL_PART_TABLE"; exit 0; fi
_full_gate_filter_guard || exit $?
if [ -n "$FULL_PART" ] && ! printf '%s\n' "$FULL_PART_TABLE" | awk -v p="$FULL_PART" '$1 == p { f = 1 } END { exit !f }'; then
  echo "FAIL: ALATYR_FULL_PART='$FULL_PART' names no part of FULL_PART_TABLE (scripts/full.sh --parts)" >&2
  exit 2
fi
if [ "${1:-}" = "--self-test" ]; then
  _full_gate_filter_self_test
  _full_gate_filter_self_test_rc=$?
  [ "$_full_gate_filter_self_test_rc" = 0 ] || exit "$_full_gate_filter_self_test_rc"
  _full_stage_summary_self_test || exit 1
  _full_reseed_owed_self_test || exit 1
  _full_shared_build_self_test || exit 1
  bash "$ROOT/scripts/sweeps.sh" --self-test || exit 1
  _full_e2e_shards_self_test || exit 1
  _full_x86_legacy_self_test || exit 1
  _full_part_marks_self_test || exit 1
  # The INPUT-SET decider's gate-of-the-gate (issue #645). It belongs here, with the gate's other
  # self-tests, for the reason that issue records: on a healthy tree the enumeration check never
  # reaches its own failure verdict, so a neutered decider would go on printing a green line for
  # ever. Eleven planted trees drive the decider directly, and four of them are CONTROLS that must
  # stay green, so a decider that simply always failed would score zero here rather than full marks.
  bash "$ROOT/scripts/corpus_enum_check.sh" --self-test
  _full_corpus_enum_self_test_rc=$?
  [ "$_full_corpus_enum_self_test_rc" = 0 ] || exit "$_full_corpus_enum_self_test_rc"
  # The WILDCARD-ARM decider's gate-of-the-gate (issue #658, the #600 rule). Same reason as the one
  # above it: on a tree that adds no wildcard arm the check never reaches its own failure verdict, so
  # a neutered decider would print a green line for ever. Eleven planted trees drive the decider
  # directly, and FIVE of them are controls that must stay green — an unchanged tree, a removal, an
  # acknowledged arm, the integer/comptime exemptions, and an arm quoted in prose — so a decider that
  # simply always failed scores zero here rather than full marks. Measured: an always-pass decider
  # loses the five addition cases, an always-fail decider loses the five controls, and a scanner that
  # stops skipping comments loses the prose control.
  bash "$ROOT/scripts/wildcard_arm_check.sh" --self-test
  _full_wildcard_self_test_rc=$?
  [ "$_full_wildcard_self_test_rc" = 0 ] || exit "$_full_wildcard_self_test_rc"
  # The STRICT-FORMS decider's gate-of-the-gate (issue #691, the #600 rule), for the wildcard check's
  # reason: on a tree that adds no strict form the check never reaches its own failure verdict. Every
  # rule is refused by name on a planted addition, every escape marker is proved to work, and the
  # controls (an unchanged tree, a removal and a move between files, acknowledged forms, forms quoted
  # in prose and strings) must stay green — so an always-pass decider loses the plants, an always-fail
  # decider loses the controls, and a scanner that stops skipping comments loses the prose control.
  bash "$ROOT/scripts/strict_forms_check.sh" --self-test
  _full_strict_self_test_rc=$?
  [ "$_full_strict_self_test_rc" = 0 ] || exit "$_full_strict_self_test_rc"
  # The SEED-FORMS registry's gate-of-the-gate (strict_forms.md §8, the #600 rule). On a tree whose
  # seed still miscompiles every registered form, the check never reaches its own failure verdicts:
  # a form regressed in the tree, the seed now handling a form (the retirement signal), or the tree
  # now handling a `tree` row. So fifteen planted registries drive it with a fake compiler, and four
  # of them are CONTROLS that must stay green. Measured: an always-OK decider loses the three verdict
  # plants, an always-failing decider loses the three controls that reach it (the fourth declares an
  # empty registry), and dropping the orphan walk loses the orphan plant.
  bash "$ROOT/scripts/seed_forms_check.sh" --self-test
  _full_seed_forms_self_test_rc=$?
  [ "$_full_seed_forms_self_test_rc" = 0 ] || exit "$_full_seed_forms_self_test_rc"
  # The fixed-array parameter plan's synthesized-name list (#1641): on a tree whose list is complete
  # the check never refuses, so a planted driver name, a planted literal-name pick and a name dropped
  # from the list must each be refused, and the unchanged tree must pass.
  bash "$ROOT/scripts/ir_ap_names_check.sh" --self-test
  _full_ir_ap_names_self_test_rc=$?
  [ "$_full_ir_ap_names_self_test_rc" = 0 ] || exit "$_full_ir_ap_names_self_test_rc"
  # The FIXTURE EXPECT stage (#1126 S1): its (a) and malformed counts are a verdict, and the rest are
  # what S2's known-deviations list is cut from, so a reader that cannot see a disagreement must not
  # pass. Planted fixtures drive every class: a header/registration disagreement, the x86_64 row that
  # differs from its registration, a conflict, a pin, each malformed shape (no colon, a status over
  # 255), the twins' classes, every reason the generator holds a fixture back (#1178's formatter hold
  # included), and `--gate` failing on (a) and malformed while passing beside (b) and (c). The known
  # deviations (#1126 S2) have their own plants: a listed deviation passes, and each of an unlisted one,
  # a changed observation, a stale row, an orphan row, an unnamed or unknown issue, an issue no row
  # names, an issue marked `none` that rows name, and an unsorted list fails.
  bash "$ROOT/scripts/fixture_expect.sh" --self-test
  _full_fixture_expect_self_test_rc=$?
  [ "$_full_fixture_expect_self_test_rc" = 0 ] || exit "$_full_fixture_expect_self_test_rc"
  # The FIXTURE PRECHECK (#2148) stops the serial gate on its red, so its selection and verdict are
  # planted: #2140's three red states (unstated, unlisted, (a)) must be RED, a clean fixture GREEN, no
  # changed fixture NONE with no walk, and an observation that could not run 2, never a green.
  bash "$ROOT/scripts/fixture_precheck.sh" --self-test
  _full_fixture_precheck_self_test_rc=$?
  [ "$_full_fixture_precheck_self_test_rc" = 0 ] || exit "$_full_fixture_precheck_self_test_rc"
  # The SPEC-PIN decider's gate-of-the-gate (issue #1000), for the enumeration check's reason: on a tree
  # that agrees, the pin check never reaches its own failure verdict, so a neutered decider would print
  # the same green line forever. Thirteen planted trees drive it — FOUR controls that must stay green (two
  # of them the halves that must SKIP out loud rather than pass quietly), SIX disagreements each named
  # with both numbers, and THREE refusals for a constant that is absent, doubled or malformed.
  bash "$ROOT/scripts/spec_pin_check_test.sh"
  _full_spec_pin_self_test_rc=$?
  [ "$_full_spec_pin_self_test_rc" = 0 ] || exit "$_full_spec_pin_self_test_rc"
  # The lane's pre-gate planner (#1128, #1294) is not a gate stage, but a lane trusts its plan: planted
  # change sets drive the planner, the fixture selection, the split of fixtures no e2e row names, and the
  # driver in --plan mode, so a planner that turns a corpus-only fixture into a refused filter is red here.
  bash "$ROOT/scripts/pre_gate.sh" --self-test
  _full_pre_gate_self_test_rc=$?
  [ "$_full_pre_gate_self_test_rc" = 0 ] || exit "$_full_pre_gate_self_test_rc"
  # AGENTS.md's line limit (#1130): a decider that never refuses would print the same green line forever.
  bash "$ROOT/scripts/agents_size_check.sh" --self-test
  _full_agents_size_self_test_rc=$?
  [ "$_full_agents_size_self_test_rc" = 0 ] || exit "$_full_agents_size_self_test_rc"
  # The changelog-fragment decider (#1566): on a tree that adds no Unreleased line it never reaches its
  # refusal, so planted names, bodies and additions must fail and five controls must stay green.
  bash "$ROOT/scripts/changelog_fragments.sh" --self-test > /dev/null
  _full_changelog_fragments_self_test_rc=$?
  [ "$_full_changelog_fragments_self_test_rc" = 0 ] || exit "$_full_changelog_fragments_self_test_rc"
  # The parts' aggregate (#1568): a missing, red, partial or doubled part must read red, and every stage
  # guard of this file must name exactly one table stage. Planted part logs drive it; controls stay green.
  _full_parts_self_test_out="$(bash "$ROOT/scripts/full_parts.sh" --self-test 2>&1)"
  _full_parts_self_test_rc=$?
  [ "$_full_parts_self_test_rc" = 0 ] || printf '%s\n' "$_full_parts_self_test_out" | grep -E '^(FAIL|full parts self-test)'
  [ "$_full_parts_self_test_rc" = 0 ] && printf '%s\n' "$_full_parts_self_test_out" | tail -1
  [ "$_full_parts_self_test_rc" = 0 ] || exit "$_full_parts_self_test_rc"
  # The scripted seed promotion's deciders (#1129): the version order, the label normalization, the
  # convergence verdict, the bump, the owed-marker and atomic-set refusals and the cadence. Measured:
  # a convergence check that ignores the binary, or a cadence that reads gh's silence as "not due",
  # loses its plant.
  bash "$ROOT/scripts/promote.sh" --self-test
  _full_promote_self_test_rc=$?
  [ "$_full_promote_self_test_rc" = 0 ] || exit "$_full_promote_self_test_rc"
  bash "$ROOT/scripts/land.sh" --self-test
  _full_land_self_test_rc=$?
  [ "$_full_land_self_test_rc" = 0 ] || exit "$_full_land_self_test_rc"
  # The deferred xbackend follow's reader (#2079): planted repositories — the line is the tree's or
  # origin/main history's, never a ref's; a carrier that does not check refuses; the window class.
  bash "$ROOT/scripts/pending_follow.sh" --self-test
  _full_pending_follow_self_test_rc=$?
  [ "$_full_pending_follow_self_test_rc" = 0 ] || exit "$_full_pending_follow_self_test_rc"
  # The progen nightly's issue hook (#1128): which backend a finding blames, and open / comment /
  # reopen on its marker. A hook nobody has seen decide is a hook that opens nothing on a red night.
  python3 "$ROOT/scripts/progen_report.py" --self-test || exit 1
  # The merge queue's deciders (#1127): the reviewed-head marker and the bisection plan, against a
  # fake gate in which one PR of three is red. Measured: a driver that drops the rest of a split set
  # loses the plan checks; taking the first marker instead of the last loses the marker check.
  bash "$ROOT/scripts/queue.sh" --self-test
  _full_queue_self_test_rc=$?
  [ "$_full_queue_self_test_rc" = 0 ] || exit "$_full_queue_self_test_rc"
  # The weekly report's two local deciders (#1131): the lead-time median and the header-versus-x86_64-row
  # comparison. The report itself needs `gh` and runs on a workstation, so nothing in the gate would
  # otherwise execute it; eight planted inputs, including a prose header that must NOT be compared and an
  # aarch64 row that must not count as x86_64, keep the deciders honest without the network.
  bash "$ROOT/scripts/metrics.sh" --self-test
  _full_metrics_self_test_rc=$?
  [ "$_full_metrics_self_test_rc" = 0 ] || exit "$_full_metrics_self_test_rc"
  # The lane skill's issue selector (#1219): it needs jq, which the dev shell did not provide, and nothing
  # ran its cases, so the breakage was silent.
  bash "$ROOT/.agents/skills/alatyr-lane/select_issue_test.sh" || exit 1
  # The fast loop ends with its build's verdict and never compiles the package a second time (#1166).
  bash "$ROOT/scripts/dev.sh" --self-test || exit 1
  exit $?
fi

## The build job of gate.yml (#2073): the self-test and Stage1, once, for every part but FIXPOINT's.
if [ "${1:-}" = "--shared-build" ]; then
  SB="${2:?usage: full.sh --shared-build <dir>}"
  [ -z "$FULL_PART" ] || { echo "FAIL: --shared-build serves the parts; it is not one (ALATYR_FULL_PART='$FULL_PART')" >&2; exit 2; }
  rm -rf "$SB"; mkdir -p "$SB"; SB="$(cd "$SB" && pwd)"
  git rev-parse HEAD > "$SB/object"
  echo "### FULL GATE SELF-TEST (once, for every part that takes this build) ###"
  bash "$ROOT/scripts/full.sh" --self-test 2>&1 | tee "$SB/self-test.log"
  _full_self_test_rc=${PIPESTATUS[0]}
  echo "$_full_self_test_rc" > "$SB/self-test.rc"
  [ "$_full_self_test_rc" = 0 ] || { echo "  full gate self-test failed (rc=$_full_self_test_rc)"; exit 1; }
  echo "### SHARED BUILD: Stage1 from the seed, once, for the parts ###"
  rm -f target/alatyr target/alatyr.s target/alatyr.o target/debug/alatyr target/debug/alatyr.s target/debug/alatyr.o
  _sb_t0=$(date +%s)
  seed/alatyr build package.al > "$SB/stage1.log" 2>&1
  _sb_rc=$?
  if [ "$_sb_rc" != 0 ] || [ ! -x target/debug/alatyr ]; then
    echo "  FAIL shared build: the seed did not build Stage1 into target/debug/alatyr (rc=$_sb_rc, $SB/stage1.log)"
    tail -20 "$SB/stage1.log" | sed 's/^/    /'
    exit 1
  fi
  cp target/debug/alatyr "$SB/alatyr"
  full_sha256 "$SB/alatyr" > "$SB/alatyr.sha256"
  _sb_why="$(full_shared_build_bad "$SB" "$(git rev-parse HEAD)")"
  [ -z "$_sb_why" ] || { echo "  FAIL shared build: $_sb_why"; exit 1; }
  echo "shared build: object=$(cat "$SB/object") stage1 sha256=$(cat "$SB/alatyr.sha256") self-test rc=0 seed build $(( $(date +%s) - _sb_t0 ))s"
  exit 0
fi

## One E2E shard (#2073, E2E SHARDS above): gate.yml's e2e shard job k. Not a part and no verdict: the
## e2e part judges what this leaves in <dir>. It runs on the build job's Stage1 only.
if [ "${1:-}" = "--e2e-shard" ]; then
  _es_k="${2:-}"; ES="${3:?usage: full.sh --e2e-shard <k> <dir>}"
  [ -z "$FULL_PART" ] || { echo "FAIL: --e2e-shard is a shard of the e2e part, not a part (ALATYR_FULL_PART='$FULL_PART')" >&2; exit 2; }
  case "$_es_k" in [1-9]|[1-9][0-9]) ;; *) echo "FAIL: --e2e-shard wants a shard number 1..$FULL_E2E_SHARDS, got '$_es_k'" >&2; exit 2 ;; esac
  [ "$_es_k" -le "$FULL_E2E_SHARDS" ] || { echo "FAIL: --e2e-shard $_es_k: there are $FULL_E2E_SHARDS shards (FULL_E2E_SHARDS)" >&2; exit 2; }
  rm -rf "$ES"; mkdir -p "$ES"; ES="$(cd "$ES" && pwd)"
  echo "$_es_k/$FULL_E2E_SHARDS" > "$ES/shard"; git rev-parse HEAD > "$ES/object"; echo 1 > "$ES/rc"
  echo "### E2E SHARD $_es_k/$FULL_E2E_SHARDS (judged with the other shards by the e2e part) ###"
  _es_why="$(full_shared_build_bad "${ALATYR_FULL_SHARED_BUILD:-}" "$(git rev-parse HEAD)")"
  [ -z "$_es_why" ] || { echo "  FAIL e2e shard: $_es_why (ALATYR_FULL_SHARED_BUILD)"; exit 1; }
  bash scripts/corpus_enum_check.sh > "$ES/corpus_enum.log" 2>&1 || { echo "  FAIL e2e shard: the git index and the worktree do not name the same .al corpus"; cat "$ES/corpus_enum.log"; exit 1; }
  rm -f target/alatyr target/alatyr.s target/alatyr.o target/debug/alatyr target/debug/alatyr.s target/debug/alatyr.o
  mkdir -p target/debug
  cp "$ALATYR_FULL_SHARED_BUILD/alatyr" target/debug/alatyr && chmod 755 target/debug/alatyr || { echo "  FAIL e2e shard: could not install the shared Stage1"; exit 1; }
  export ALATYR_FULL_MODULE_CHECKS=1   # as the serial E2E sees it (MODULE CHECKS below)
  ALATYR_E2E_SHARD="$_es_k/$FULL_E2E_SHARDS" ALATYR_E2E_REBUILD=stale bash scripts/e2e.sh > "$ES/e2e.log" 2>&1
  _es_rc=$?
  cp target/e2e/shard-rows.tsv "$ES/rows.tsv" 2>/dev/null
  full_sha256 target/e2e/cc/bin/alatyr > "$ES/snapshot.sha256"
  grep -E '^\*\*\* e2e' "$ES/e2e.log"
  if ! full_e2e_took_shared "$ES/e2e.log" target/e2e/cc/bin/alatyr "$ALATYR_FULL_SHARED_BUILD/alatyr"; then
    echo "  FAIL e2e shard: did not measure the shared Stage1 (it rebuilt, or its snapshot is another binary)" | tee -a "$ES/e2e.log"
    _es_rc=1
  fi
  [ "$_es_rc" = 0 ] || grep -E '^(FAIL|MISS)' "$ES/e2e.log" | head -20 | sed 's/^/  /'
  echo "$_es_rc" > "$ES/rc"
  echo "e2e shard: $(cat "$ES/shard") object=$(cat "$ES/object") rows=$(wc -l < "$ES/rows.tsv" 2>/dev/null | tr -d ' ') rc=$_es_rc"
  exit "$_es_rc"
fi

## A part given the build job's output (#2073) checks it and does not repeat the self-test; any other run
## runs it here, the FIXPOINT part included.
SHARED_BUILD=""
if [ -n "$FULL_PART" ] && [ -n "${ALATYR_FULL_SHARED_BUILD:-}" ]; then
  if full_part_has fixpoint; then
    echo "$(full_refused) — the part that runs FIXPOINT builds its own Stage1 from the seed; it was handed"
    echo "    ALATYR_FULL_SHARED_BUILD (gate.yml, #2073). $(full_refused_end)"
    exit 1
  fi
  _sb_why="$(full_shared_build_bad "$ALATYR_FULL_SHARED_BUILD" "$(git rev-parse HEAD)")"
  if [ -n "$_sb_why" ]; then
    echo "$(full_refused) — $_sb_why (ALATYR_FULL_SHARED_BUILD, #2073). $(full_refused_end)"
    exit 1
  fi
  SHARED_BUILD="$(cd "$ALATYR_FULL_SHARED_BUILD" && pwd)"
  echo "### FULL GATE SELF-TEST (run once by gate.yml's build job, not here) ###"
  echo "  passed there for gate object $(cat "$SHARED_BUILD/object"): $(grep -cE '^ *ok ' "$SHARED_BUILD/self-test.log" 2>/dev/null) ok lines, rc=0"
else
  echo "### FULL GATE SELF-TEST ###"
  bash "$ROOT/scripts/full.sh" --self-test
  _full_self_test_rc=$?
  [ "$_full_self_test_rc" = 0 ] || { echo "  full gate self-test failed (rc=$_full_self_test_rc)"; exit 1; }
fi

## The e2e part judges gate.yml's E2E shards instead of running e2e.sh (#2073, E2E SHARDS above). Only
## that part, and only on the shared build the shards ran on.
E2E_SHARDS_DIR=""
if [ -n "${ALATYR_FULL_E2E_SHARDS:-}" ]; then
  if ! full_part_has e2e || [ -z "$SHARED_BUILD" ]; then
    echo "$(full_refused) — ALATYR_FULL_E2E_SHARDS is for the part that runs E2E, on the build job's Stage1"
    echo "    (ALATYR_FULL_SHARED_BUILD); this run is part '${FULL_PART:-<serial>}' (#2073). $(full_refused_end)"
    exit 1
  fi
  E2E_SHARDS_DIR="$(cd "$ALATYR_FULL_E2E_SHARDS" 2>/dev/null && pwd)" || E2E_SHARDS_DIR="$ALATYR_FULL_E2E_SHARDS"
fi

SWEEP_ARGS=()
if [ "${1:-}" = "--force-sweeps" ]; then SWEEP_ARGS+=(--force); shift; fi
[ -n "${1:-}" ] && SWEEP_ARGS+=("$1")

fail=0
full_reseed_owed=0   # FIXPOINT's one promotable red (#2043); read only by the verdicts, never as `fail`

# Logs live in this checkout's own target/, never a fixed /tmp path: every worktree runs this script, and a
# shared path means two lanes silently overwrite each other's evidence (and then read the other's).
LOGDIR="$ROOT/target"; mkdir -p "$LOGDIR"
# When this run began. A conditional stage (a sweep that did not run) leaves its log from an
# earlier run in target/, so the attribution at the end must ask which logs are THIS run's —
# otherwise a stale log is blamed for a red gate it never took part in (#1447).
gate_started_epoch=$(date +%s)
FP_LOG="$LOGDIR/full_fp.log"; E2E_LOG="$LOGDIR/full_e2e.log"; CM_LOG="$LOGDIR/full_corpus_manifest.log"

# The INPUT-SET check, and it runs FIRST on purpose. Every stage below enumerates its input either
# from the git INDEX (corpus manifest, both fmt walks) or from the WORKTREE (e2e, the three sweeps,
# the compiler build), and a fixture that is written but never `git add`ed exists for the second
# group and not for the first. That is not a stage failure anywhere: the corpus oracle's row-count
# identity (`rows == sources × 4 − excluded`) is computed from the same index enumeration as the
# rows, so both sides shrink together and the gate goes GREEN describing a corpus it never saw
# (measured by the #422 lane at rows=8208; issue #645). Nothing after this line can detect it, so
# the divergence is refused here and the gate STOPS — running six minutes of stages over an input
# set nobody chose produces evidence that must not be read.
echo "### CORPUS ENUMERATION (git index vs worktree) ###"
CE_LOG="$LOGDIR/full_corpus_enum.log"
bash scripts/corpus_enum_check.sh > "$CE_LOG" 2>&1
ce_rc=$?
cat "$CE_LOG"
ce_cover="$(grep -E "^corpus enum: index=" "$CE_LOG" | tail -1 | sed 's/^corpus enum: //')"
if [ "$ce_rc" != 0 ]; then
  echo "$(full_refused) before any stage ran — the git index and the worktree do not name the"
  echo "    same .al corpus (see above). The oracle stages and the executing stages would describe"
  echo "    different trees, and a GREEN verdict from this run would be meaningless. $(full_refused_end)"
  exit 1
fi
# A check that printed no counts cannot be told apart from one that enumerated nothing.
if [ -z "$ce_cover" ]; then
  echo "$(full_refused) — scripts/corpus_enum_check.sh printed no 'index=' coverage line, so"
  echo "    what it compared is unknown. $(full_refused_end)"
  exit 1
fi
full_pre_end setup "$ce_rc"   # the self-test and the corpus enumeration (#2071)

# The SPEC-PIN check (issue #1000). A text join over the five places this repository states one number —
# `src/spec_revision.al`, README.md, AGENTS.md "The pin", scripts/package_cli_test.sh's expected
# `--version` line, and seed/VERSION's CURRENT SEED note — so it needs no compiler and costs well under a
# second, which is why it sits here with the other cheap pre-build stages rather than after six minutes of
# building. TOOL-21 makes `version` report the specification revision it conforms to; this is what stops
# that reported number from being a different one from the prose's. Like the wildcard check below and
# UNLIKE the enumeration check above it does not stop the gate: a disagreement cannot make the later
# stages measure the wrong tree, it just must not reach `main` unremarked. The tag half SKIPs out loud on
# a machine that holds only this repository — every gate runner — and the skip is carried in the same
# coverage line so a green here says what was and was not compared.
echo '### SPEC PIN (one revision, five places) ###'
SP_LOG="$LOGDIR/full_spec_pin.log"
bash scripts/spec_pin_check.sh > "$SP_LOG" 2>&1
sp_rc=$?
grep -E "^(spec pin:|\*\*\* spec pin)" "$SP_LOG"
sp_cover="$(grep -E "^spec pin: revision=" "$SP_LOG" | tail -1 | sed 's/^spec pin: //')"
if [ "$sp_rc" != "0" ]; then
  echo "  FAILURES (from $SP_LOG):"; grep -E "^spec pin: FAIL" "$SP_LOG" | head -20 | sed 's/^/    /'
  fail=1
fi
# The same proof-of-work rule as every stage above: agreement with nothing must not read as agreement.
if [ -z "$sp_cover" ]; then
  echo "  (scripts/spec_pin_check.sh printed no 'revision=' coverage line — what it compared is unknown,"
  echo "   treating as a failure)"
  fail=1; sp_cover="UNKNOWN — no coverage line"
fi
full_pre_end spec-pin "$sp_rc"

# AGENTS.md stays at most 150 lines (#1130): rules there, reasons in docs/rationale/. A text count, cheap,
# and like the pin check it does not stop the gate.
echo '### AGENTS.md SIZE (rules only, at most 150 lines) ###'
bash scripts/agents_size_check.sh; _as_rc=$?
[ "$_as_rc" = 0 ] || fail=1
full_pre_end agents-size "$_as_rc"

# The fixed-array parameter plan holds every name the compiler calls without writing it (#1641): a
# helper that synthesizes or picks a callee by a literal name must find that name in ir::ap_synth_name.
echo '### IR ARRAY-PARAM SYNTHESIZED NAMES (every synthesized callee name is held) ###'
bash scripts/ir_ap_names_check.sh; _apn_rc=$?
[ "$_apn_rc" = 0 ] || fail=1
full_pre_end ir-ap-names "$_apn_rc"

# CHANGELOG FRAGMENTS (#1566): a new entry is its own file `changelog.d/<issue>-<slug>.md`, so no two
# PRs edit one anchor; a line ADDED under CHANGELOG.md's `## Unreleased` against the merge base is
# refused, like the strict forms. A text scan, well under a second; it does not stop the gate.
echo '### CHANGELOG FRAGMENTS (one entry, one new file; nothing added under ## Unreleased) ###'
CF_LOG="$LOGDIR/full_changelog_fragments.log"
bash scripts/changelog_fragments.sh --check > "$CF_LOG" 2>&1
cf_rc=$?
grep -E "^(changelog fragments|\*\*\* changelog fragments|    \+ )" "$CF_LOG"
cf_cover="$(grep -E "^changelog fragments: base=" "$CF_LOG" | tail -1 | sed 's/^changelog fragments: //')"
[ "$cf_rc" = 0 ] || fail=1
if [ -z "$cf_cover" ]; then
  echo "  (scripts/changelog_fragments.sh printed no 'base=' coverage line — what it checked is unknown,"
  echo "   treating as a failure)"
  fail=1; cf_cover="UNKNOWN — no coverage line"
fi
full_pre_end changelog-fragments "$cf_rc"

# The WILDCARD-ARM check (issue #658). A pure source scan like the idiom gate — no compiler, ~8 s —
# and it runs here, before the six minutes of building, because the author of a new `_ =>` arm should
# hear about it at the cheapest moment. It holds NO oracle file: it counts the arms over enumerable
# scrutinees in the MERGE BASE and in this tree and refuses an unacknowledged increase, so there is no
# committed number to regenerate and nothing for two lanes to conflict over. Unlike the enumeration
# check above it does not stop the gate: an added wildcard arm does not make the later stages measure
# the wrong tree, it just must not reach `main` unremarked.
echo '### WILDCARD ARMS (a new `_ =>` over an enumerable scrutinee) ###'
WA_LOG="$LOGDIR/full_wildcard_arms.log"
bash scripts/wildcard_arm_check.sh > "$WA_LOG" 2>&1
wa_rc=$?
grep -E "^(wildcard arms|\*\*\* wildcard arms|    )" "$WA_LOG"
wa_cover="$(grep -E "^wildcard arms: base=" "$WA_LOG" | tail -1 | sed 's/^wildcard arms: //')"
if [ "$wa_rc" != 0 ]; then
  echo "  FAILURES (from $WA_LOG):"; grep -E "^wildcard arms: FAIL|^    \+ " "$WA_LOG" | head -20 | sed 's/^/    /'
  fail=1
fi
# A check that printed no counts cannot be told apart from one that scanned nothing — the same
# proof-of-work rule every stage below follows.
if [ -z "$wa_cover" ]; then
  echo "  (scripts/wildcard_arm_check.sh printed no 'base=' coverage line — what it counted is"
  echo "   unknown, treating as a failure)"
  fail=1; wa_cover="UNKNOWN — no coverage line"
fi
full_pre_end wildcard-arms "$wa_rc"

# The STRICT-FORMS check, lexical half (issue #691). A pure source scan like the wildcard check above,
# for the same reasons and in the same place: no compiler, ~3 s, no oracle file — it counts the forms
# AGENTS.md "Strict forms" retires in the MERGE BASE and in this tree and refuses an unacknowledged
# increase per rule. It does not stop the gate. The typed half (implicit pointer crossings and null
# sentinels, which need the checker's types) runs after the build, below.
echo '### STRICT FORMS (lexical: unchecked, kind literals, inline `?` values) ###'
SF_LOG="$LOGDIR/full_strict_forms.log"
bash scripts/strict_forms_check.sh > "$SF_LOG" 2>&1
sf_rc=$?
grep -E "^(strict forms|\*\*\* strict forms|    )" "$SF_LOG"
sf_cover="$(grep -E "^strict forms: base=" "$SF_LOG" | tail -1 | sed 's/^strict forms: //')"
if [ "$sf_rc" != 0 ]; then
  echo "  FAILURES (from $SF_LOG):"; grep -E "^strict forms: FAIL|^    \+ " "$SF_LOG" | head -20 | sed 's/^/    /'
  fail=1
fi
if [ -z "$sf_cover" ]; then
  echo "  (scripts/strict_forms_check.sh printed no 'base=' coverage line — what it counted is unknown,"
  echo "   treating as a failure)"
  fail=1; sf_cover="UNKNOWN — no coverage line"
fi
full_pre_end strict-forms "$sf_rc"

# The FIXTURE PRECHECK (#2148). FIXTURE EXPECT's verdict on the fixtures this change adds or modifies,
# observed on the four backends by Stage1 (scripts/fixture_precheck.sh: corpus_manifest.sh --observe, then
# fixture_expect.sh --gate --only). It runs in minutes, and only when a fixture changed. #2140 was red three
# times at FIXTURE EXPECT, each time ~2 hours into a serial run, for its two new fixtures. Its findings are a
# subset of FIXTURE EXPECT's on this tree (the same decider and observation code, on fewer fixtures), so a
# red here is a red gate: the serial run stops with that verdict instead of spending hours to reach it. A
# pre-check that could not run is no finding, and FIXTURE EXPECT judges the fixtures as before. A part does
# not run it: gate.yml's parts run beside each other, and the corpus part reaches FIXTURE EXPECT anyway.
if [ -z "$FULL_PART" ]; then
echo "### FIXTURE PRECHECK (added or modified fixtures: directive, their walk, e2e registration; before FIXPOINT) ###"
FPC_LOG="$LOGDIR/full_fixture_precheck.log"
bash scripts/fixture_precheck.sh > "$FPC_LOG" 2>&1
fpc_rc=$?
grep -E '^(fixture precheck: |corpus manifest: compiler|  GATE: )' "$FPC_LOG"
full_pre_end fixture-precheck "$([ "$fpc_rc" = 1 ] && echo 1 || echo 0)"
if [ "$fpc_rc" = 1 ]; then
  {
    echo "*** FULL GATE: FAILURES ***"
    echo "      red stages: fixture-precheck"
    echo "  the FIXTURE PRECHECK is red (#2148): FIXTURE EXPECT is red on this tree, so the serial gate stopped"
    echo "  before FIXPOINT; no later stage ran. The findings ($FPC_LOG):"
    grep -E '^fixture precheck: FINDING ' "$FPC_LOG" | head -40 | sed 's/^/    /'
  } > "$LOGDIR/fixture_precheck_verdict.txt"
  head -n 1 "$LOGDIR/fixture_precheck_verdict.txt"
  echo "*** FULL GATE CLASS: $(bash scripts/full_parts.sh --classify "$LOGDIR/fixture_precheck_verdict.txt") ***"
  tail -n +2 "$LOGDIR/fixture_precheck_verdict.txt"
  exit 1
elif [ "$fpc_rc" != 0 ]; then
  echo "  (the pre-check could not run, rc=$fpc_rc: no finding; FIXTURE EXPECT below judges these fixtures)"
fi
fi

if full_part_runs fixpoint; then
echo "### FIXPOINT ###"
bash scripts/fixpoint.sh > "$FP_LOG" 2>&1
fp_rc=$?
grep -iE "TOOL-1 FIXPOINT|FAIL|^fixpoint: (RESEED OWED|DIVERGED)" "$FP_LOG"
if grep -q "TOOL-1 FIXPOINT: seed == Stage1 == Stage2" "$FP_LOG"; then :
elif full_fp_reseed_owed "$fp_rc" "$FP_LOG" target/gas_seed.s target/gas1.s target/gas2.s "$gate_started_epoch"; then
  # Not `fail`: the one red a promotion answers (#2043). The verdict says RESEED OWED only when no
  # other stage is red; it is never GREEN and never landable as it is.
  full_reseed_owed=1
  echo "  (fixpoint: RESEED OWED — the committed seed is stale against src/ and Stage1 == Stage2 in this run's"
  echo "   GAS; the integrator promotes, see \"Reproducibility\" in AGENTS.md. Not a green fixpoint.)"
else
  echo "  (fixpoint NOT green — a reseed change needs the 3-stage check; see \"Reproducibility\" in AGENTS.md and docs/rationale/reproducibility.md)"; fail=1
fi
fi

# The whole-program MODULE invariants over the compiler's OWN assembly (callee_module_check.sh,
# type_module_check.sh; their headers say what they hold). They read target/gas1.s, Stage1's emission of
# the compiler, which only FIXPOINT writes, so they run beside it, in its part (#1873). They ran inside
# E2E's package_cli_test.sh, which SKIPs them without a gas1.s: on a part runner without FIXPOINT that
# skip was silent and green. Here a missing or stale gas1.s is red. package_cli_test.sh leaves them to
# this stage whenever full.sh runs it (ALATYR_FULL_MODULE_CHECKS), so a serial run does them once.
export ALATYR_FULL_MODULE_CHECKS=1
if full_part_runs module-checks; then
echo "### MODULE CHECKS (emitted callee and type identities over Stage1's GAS of the compiler) ###"
if [ ! -s target/gas1.s ] || [ "$(stat -c %Y target/gas1.s 2>/dev/null || stat -f %m target/gas1.s)" -lt "$gate_started_epoch" ]; then
  echo "  FAIL module checks: no target/gas1.s written by this run's FIXPOINT ($FP_LOG)"
  fail=1
else
  for _mc in callee type; do
    _mc_log="$LOGDIR/full_${_mc}_check.log"
    if bash "scripts/${_mc}_module_check.sh" target/gas1.s > "$_mc_log" 2>&1; then
      echo "ok   ${_mc}_module_check: $(grep -E "^type_module_check: [0-9]+ distinct mono" "$_mc_log" | head -1 | grep -oE '[0-9]+ distinct' | sed 's/$/ instance(s), /')$(grep -c '^NONPUB' "$_mc_log") reported §3 non-pub reach(es), $(grep -c '^AMBIGPUB' "$_mc_log") tail-only pub ambiguities, 0 violations"
    else
      # The FAIL line goes into the stage log too, so full_failed_stages names this stage (#1874 review).
      echo "  FAIL ${_mc}_module_check: violations in target/gas1.s" | tee -a "$_mc_log"
      grep -E "^(VIOLATION|${_mc}_module_check)" "$_mc_log" | head -20 | sed 's/^/    /'
      fail=1
    fi
  done
fi
fi

# Run in order, E2E rebuilds Stage1 from the seed into target/debug/alatyr and every later stage measures
# that binary; FIXPOINT leaves Stage2 there. A part with neither E2E nor FIXPOINT rebuilds Stage1 the same
# way here, so it measures the compiler the serial gate measures, also on a FIXPOINT-red tree, where the
# two binaries differ (#1570 review N1). The FIXPOINT part keeps the Stage2 it built (#1824). The rule
# follows the table, not part names. Given the build job's Stage1 (#2073), every part but FIXPOINT's
# takes it, E2E's part included, and E2E then measures it instead of rebuilding (checked after E2E).
if [ -n "$SHARED_BUILD" ]; then
  echo "### PART $FULL_PART: Stage1 shared by gate.yml's build job (built once from the seed, sha256 $(cat "$SHARED_BUILD/alatyr.sha256")) ###"
  rm -f target/alatyr target/alatyr.s target/alatyr.o target/debug/alatyr target/debug/alatyr.s target/debug/alatyr.o
  mkdir -p target/debug
  if ! { cp "$SHARED_BUILD/alatyr" target/debug/alatyr && chmod 755 target/debug/alatyr && cmp -s "$SHARED_BUILD/alatyr" target/debug/alatyr; }; then
    echo "  FAIL part $FULL_PART: could not install the shared Stage1 into target/debug/alatyr" | tee "$LOGDIR/full_part_stage1.log"
    fail=1
  fi
elif [ -n "$FULL_PART" ] && ! full_part_has e2e && ! full_part_has fixpoint; then
  echo "### PART $FULL_PART: Stage1 from the seed (what E2E leaves for the serial gate's later stages) ###"
  rm -f target/alatyr target/alatyr.s target/alatyr.o target/debug/alatyr target/debug/alatyr.s target/debug/alatyr.o
  seed/alatyr build package.al > "$LOGDIR/full_part_stage1.log" 2>&1
  _fp_s1_rc=$?
  if [ "$_fp_s1_rc" != 0 ] || [ ! -x target/debug/alatyr ]; then
    echo "  FAIL part $FULL_PART: the seed did not build Stage1 into target/debug/alatyr (rc=$_fp_s1_rc, $LOGDIR/full_part_stage1.log)"
    fail=1
  fi
fi

if full_part_runs e2e; then
echo "### E2E ###"
if [ -n "$E2E_SHARDS_DIR" ]; then
  ## gate.yml's shard jobs ran the rows; this stage judges their union (#2073, E2E SHARDS above).
  echo "  the $FULL_E2E_SHARDS shards of gate.yml's e2e shard jobs, judged together (#2073):"
  : > "$E2E_LOG"
  while IFS= read -r _es_f; do
    _es_d="$(dirname "$_es_f")"
    { echo "=== e2e shard $(cat "$_es_f") ($_es_d) ==="; cat "$_es_d/e2e.log" 2>/dev/null; } >> "$E2E_LOG"
    echo "    shard $(cat "$_es_f"): rc=$(cat "$_es_d/rc" 2>/dev/null) rows=$(wc -l < "$_es_d/rows.tsv" 2>/dev/null | tr -d ' ') $(grep -E '^\*\*\* e2e: (all green|FAILURES)' "$_es_d/e2e.log" 2>/dev/null | head -1)"
    grep -E '^(FAIL|MISS)' "$_es_d/e2e.log" 2>/dev/null | head -10 | sed 's/^/      /'
  done < <(find "$E2E_SHARDS_DIR" -mindepth 1 -maxdepth 3 -name shard -type f 2>/dev/null | sort)
  ALATYR_E2E_LIST_ROWS=1 bash scripts/e2e.sh > "$LOGDIR/full_e2e_table.txt" 2>&1
  _es_why="$(full_e2e_shards_bad "$E2E_SHARDS_DIR" "$(git rev-parse HEAD)" "$(awk 'NR == 1 { print $1 }' "$SHARED_BUILD/alatyr.sha256")" "$FULL_E2E_SHARDS" "$LOGDIR/full_e2e_table.txt")"
  if [ -n "$_es_why" ]; then
    printf '%s\n' "$_es_why" | sed 's/^/  FAIL e2e shards: /' | tee -a "$E2E_LOG"
    fail=1
  else
    echo "  e2e shards: $FULL_E2E_SHARDS of $FULL_E2E_SHARDS green on the shared Stage1; their rows are this tree's table, $(wc -l < "$LOGDIR/full_e2e_table.txt" | tr -d ' ') rows, each once" | tee -a "$E2E_LOG"
  fi
elif [ -n "$SHARED_BUILD" ]; then
  ALATYR_E2E_REBUILD=stale bash scripts/e2e.sh > "$E2E_LOG" 2>&1
else
  bash scripts/e2e.sh > "$E2E_LOG" 2>&1
fi
if [ -z "$E2E_SHARDS_DIR" ]; then
grep -iE "\*\*\* e2e" "$E2E_LOG"
grep -q "\*\*\* e2e: all green \*\*\*" "$E2E_LOG" || { echo "  FAILURES:"; grep -i "^FAIL" "$E2E_LOG" | head; fail=1; }
fi
if [ -n "$SHARED_BUILD" ] && [ -z "$E2E_SHARDS_DIR" ]; then
  if full_e2e_took_shared "$E2E_LOG" target/e2e/cc/bin/alatyr "$SHARED_BUILD/alatyr"; then
    echo "  e2e measured the shared Stage1 (snapshot == build job's binary, no rebuild)"
  else
    echo "  FAIL e2e: did not measure the shared Stage1 (it rebuilt, or its snapshot is another binary)" | tee -a "$E2E_LOG"
    fail=1
  fi
fi

# The corpus manifest is UNCONDITIONAL, and that is deliberate. The sweeps may skip because an
# x86-emit-only change provably cannot alter non-x86 output; no such argument exists for the manifest,
# whose x86_64 column is exactly what an x86 emitter refactor moves. It reuses the compiler this gate
# already built (fixpoint.sh leaves Stage2 in target/debug/alatyr, and the script refuses one older than
# src/|lib/), logs into this checkout's own target/, and prints its own gate-of-the-gate.
fi
if full_part_runs corpus-manifest; then
echo "### CORPUS MANIFEST ###"
bash scripts/corpus_manifest.sh --check > "$CM_LOG" 2>&1
cm_rc=$?
grep -E "^corpus manifest: (  sha256|detector|re-observation|WARNING|rows=|scope|match|MISMATCH|WROTE)" "$CM_LOG"
cm_cover="$(grep -E "^corpus manifest: rows=" "$CM_LOG" | tail -1 | sed 's/^corpus manifest: //')"
if [ "$cm_rc" != 0 ]; then
  echo "  FAILURES (tail of $CM_LOG):"; tail -30 "$CM_LOG" | sed 's/^/    /'
  fail=1
fi
# A manifest that printed no coverage line exercised nothing we can name; that must not read as a pass.
if [ -z "$cm_cover" ]; then
  echo "  (scripts/corpus_manifest.sh printed no 'rows=' coverage line — what it observed is unknown,"
  echo "   treating as a failure)"
  fail=1; cm_cover="UNKNOWN — no coverage line"
fi

# The `fmt` ARBITER. `alatyr fmt` has NO fail-loud channel for a wrong RENDERING — it exits 0 and
# writes source — so a mis-rendered form is a SILENT MISCOMPILE of the user's own program, and this is
# the only gate that can see it. Two walks: the test corpus (behaviour AND idempotence) and the
# compiler's own src/+lib/ modules (idempotence only — a module has no `_start`, so there is nothing to
# run). The second walk is not optional politeness: `fmt` was non-idempotent on SIX of these modules
# while every other gate stayed green, and on the `deref(p) = v` shape the reparse dropped the STORE.
# It logs into this checkout's target/, and the compiler it uses is the Stage1 SNAPSHOT the E2E step
# above left at target/e2e/cc/bin/alatyr — not target/debug/alatyr, which the fixpoint step leaves
# behind but which a later `build` in this same checkout would replace under us. That makes this step
# ORDER-DEPENDENT on the E2E step: fmt_corpus.sh honours $ALATYR and fails loud when it is absent
# (it falls back to target/debug/alatyr only when $ALATYR is unset), so a reordering breaks visibly
# rather than measuring a different compiler than the one the row counts above belong to. In a part
# without E2E (`fmt`, #2073) there is no snapshot: it measures target/debug/alatyr, the Stage1 that part
# installed from the build job (hash-checked) or built from the seed, the binary E2E's snapshot copies,
# and no stage of that part builds the compiler after it.
fi
if full_part_runs fmt-corpus; then
echo "### FMT CORPUS (fmt arbiter: test/ programs + src/ & lib/ modules) ###"
FC_LOG="$LOGDIR/full_fmt_corpus.log"
FC_CC="$ROOT/target/e2e/cc/bin/alatyr"
if [ -n "$FULL_PART" ] && ! full_part_has e2e; then FC_CC="$ROOT/target/debug/alatyr"; fi
ALATYR="$FC_CC" bash scripts/fmt_corpus.sh --jobs 8 > "$FC_LOG" 2>&1
fc_rc=$?
# `fmt corpus selftest` is surfaced beside the coverage lines for the same reason the sweeps surface
# theirs: it is the non-vacuity check on the two wall-clock ceilings and the ALLOW deciders, and a
# gate that hides whether its own self-test ran cannot be told apart from one that skipped it.
grep -E "^(fmt corpus selftest|fmt corpus walk=|\*\*\* fmt corpus)" "$FC_LOG"
fc_cover="$(grep -cE "^fmt corpus walk=" "$FC_LOG")"
fc_line="$(grep -E "^fmt corpus walk=" "$FC_LOG" | tr '\n' '|' | sed 's/|$//')"
if [ "$fc_rc" != 0 ]; then
  echo "  FAILURES (from $FC_LOG):"; grep -E "^REGRESSION" "$FC_LOG" | head -20 | sed 's/^/    /'
  fail=1
fi
# TWO walks must each print a coverage line. One line means a walk was skipped and the green would be
# reporting on half the input.
if [ "$fc_cover" != 2 ]; then
  echo "  (scripts/fmt_corpus.sh printed $fc_cover of 2 expected 'fmt corpus walk=' coverage lines —"
  echo "   one of the two walks did not report, so what it observed is unknown; treating as a failure)"
  fail=1
fi

# The IDIOM gate. A ratchet: it needs no compiler — a pure source scan, so it can never
# collide with another lane over target/debug/alatyr. It fails only on a duplicate decision that is NOT in
# scripts/idiom.baseline, and it runs its own gate-of-the-gate first (five planted defects that every
# rule must fire on, and a clean twin that none may fire on) — so a green here means the detector was
# alive when it said so.
fi
if full_part_runs idiom; then
echo "### IDIOM (duplicate-decision detector: a decision outside scripts/idiom.baseline fails) ###"
IG_LOG="$LOGDIR/full_idiom.log"
bash scripts/idiom_gate.sh > "$IG_LOG" 2>&1
ig_rc=$?
grep -E "^(idiom: gate-of-the-gate|idiom gate:|\*\*\* idiom gate)" "$IG_LOG"
ig_cover="$(grep -cE "^idiom gate: files=" "$IG_LOG")"
ig_line="$(grep -E "^idiom gate: (files|stride-sites)=" "$IG_LOG" | tail -1)"
if [ "$ig_rc" != 0 ]; then
  echo "  FAILURES (from $IG_LOG):"; grep -E "^  NEW |^idiom: FAIL" "$IG_LOG" | head -20 | sed 's/^/    /'
  fail=1
fi
if [ "$ig_cover" != 1 ]; then
  echo "  (scripts/idiom_gate.sh printed no 'idiom gate: files=' proof-of-work line — what it walked is"
  echo "   unknown, treating as a failure)"
  fail=1
fi

# FIXTURE EXPECT (#1126). The verdict on every fixture that states its expectation (`## expect:`):
# on each backend, THIS walk's observation (the CORPUS MANIFEST stage leaves it whole at
# target/corpus-manifest/observed.manifest) meets the directive, or the pair is a row of
# scripts/known-deviations.tsv whose `observed` is exactly what the walk saw, under an issue of
# scripts/known-deviations.issues.tsv. Since S3 the committed corpus.manifest no longer holds those
# fixtures' rows (only the sources with no directive yet, and the directive sources that print), so a
# behaviour fix on them lands with its code, its fixture and the deletion of its own deviation rows, and
# no oracle commit. `--gate` FAILS on a header that contradicts its own registration, a malformed
# directive, a missed directive with no row (UNLISTED), a row that no longer reproduces (STALE: the fix
# deletes its own row), a row whose observation moved (CHANGED), a row no directive speaks for (ORPHAN),
# a row with no issue, a pair the walk did not observe, a fixture with neither a directive nor a
# committed manifest row (UNSTATED: a new fixture states its expectation), and unusable input (#1128: no
# stage prints a finding and passes). Whether each issue in the table is still OPEN is the one fact this
# stage cannot see: the gate runs with no GitHub credentials (queue.sh strips them), so
# `scripts/land.sh` PHASE 2 asks `gh` before a landing and refuses a closed one. Its self-test runs
# under `full.sh --self-test`.
fi
if full_part_runs fixture-expect; then
echo "### FIXTURE EXPECT (directive vs this walk and known deviations; registration) ###"
FE_LOG="$LOGDIR/full_fixture_expect.log"
bash scripts/fixture_expect.sh --gate --observed "$ROOT/target/corpus-manifest/observed.manifest" > "$FE_LOG" 2>&1
fe_rc=$?
cat "$FE_LOG"
if [ "$fe_rc" != 0 ]; then
  echo "  scripts/fixture_expect.sh --gate exited $fe_rc (1: a finding above; 2: unusable input) — see $FE_LOG"
  fail=1
fi

# The AXIS gate (#1128: no report-only stage). A ratchet over scripts/axis.baseline in both directions:
# an empty coverage cell not in the baseline, or a baseline line whose cell is filled, fails. Its
# self-test (a planted fixture fills one empty cell and is removed) runs first. No compiler needed.
fi
if full_part_runs axis; then
echo "### AXIS (coverage cells: an empty cell outside scripts/axis.baseline, or a stale line, fails) ###"
AX_LOG="$LOGDIR/full_axis.log"
{ bash scripts/axis_gate.sh --self-test && bash scripts/axis_gate.sh; } > "$AX_LOG" 2>&1
ax_rc=$?
grep -E "^axis gate: (self-test|reviewed|empty cells)|^  (NEW|STALE) " "$AX_LOG" | head -20
if [ "$ax_rc" != 0 ] || ! grep -qE "^axis gate: reviewed baseline=" "$AX_LOG"; then
  echo "  FAILURES (from $AX_LOG): rc=$ax_rc"; fail=1
fi

# The #299 BRAND CENSUS's planted non-vacuity (`scripts/brand_census.sh planted`). The census counts
# brand crossings on file descriptor 99 and is what #544 stage 0's refusals were licensed by, so a
# blind counter is not a harmless one: #679 was a counter that could not fire on any array element,
# and it survived four slices because nothing ran its self-test. `planted` feeds it known crossings,
# which must produce rows of the named class, and legal programs, which must produce none while
# proving by their `sinks=` count that they were visited. It uses the Stage2 compiler the fixpoint
# step leaves at target/debug/alatyr and writes only under target/brand_census.
fi
if full_part_runs brand-census; then
echo "### BRAND CENSUS (planted: crossings must count, legal programs must not) ###"
BC_LOG="$LOGDIR/full_brand_census.log"
bash scripts/brand_census.sh planted > "$BC_LOG" 2>&1
bc_rc=$?
grep -E "^  planted cases=|^\*\*\* brand census" "$BC_LOG"
if [ "$bc_rc" != 0 ]; then
  echo "  FAILURES (from $BC_LOG):"; grep -E " BAD | BLIND " "$BC_LOG" | head -20 | sed 's/^/    /'
  fail=1
fi
if ! grep -qE "^  planted cases=[0-9]+  failures=0$" "$BC_LOG"; then
  echo "  (scripts/brand_census.sh printed no 'planted cases=N  failures=0' line — what it ran is unknown,"
  echo "   treating as a failure)"
  fail=1
fi

# The #529 PTRINT CENSUS's planted non-vacuity (`scripts/ptrint_census.sh planted`), next to the
# brand census for the same reason. It counts the places where the implicit `usize <-> ptr(T)` seam
# decides a verdict, on file descriptor 98, and #529's slices are licensed by it. Its NEGATIVE fixture
# (explicit `unchecked bitcast` only) went from 0 rows to 6 when the checker began typing a bitcast by
# its operand, and nothing noticed: the census then counted ~350 explicit casts as seam crossings.
# `planted` must fire in both directions on a program built to trip it, put exactly one row inside a
# grant, and give ZERO rows on the explicit twin. Same Stage2 compiler, writes only under
# target/ptrint_census.
fi
if full_part_runs ptrint-census; then
echo "### PTRINT CENSUS (planted: seam crossings must count, explicit bitcasts must not) ###"
PC_LOG="$LOGDIR/full_ptrint_census.log"
bash scripts/ptrint_census.sh planted > "$PC_LOG" 2>&1
pc_rc=$?
grep -E "^  planted rows=|^  NEGATIVE fixture|^\*\*\* ptrint census" "$PC_LOG"
if [ "$pc_rc" != 0 ]; then
  echo "  FAILURES (from $PC_LOG): scripts/ptrint_census.sh planted exited $pc_rc"
  fail=1
fi
if ! grep -qE "^  NEGATIVE fixture \(explicit bitcasts only\): check rc=0 rows=0 tag_compat calls=[1-9]" "$PC_LOG"; then
  echo "  (scripts/ptrint_census.sh printed no 'NEGATIVE fixture … rc=0 rows=0 tag_compat calls=N' line —"
  echo "   the explicit twin was not proven clean, treating as a failure)"
  fail=1
fi

# THE CENSUS ITSELF, in the gate (#529 step 3). The stage above proves the counter CAN fire; it pins
# nothing, so no ptrint number was ever in the gate and "OP-CMP = 0" described a run nobody repeated.
# `gate` runs the census over src/, lib/ and every tracked fixture, ratchets `places` and `blind-lib`
# against scripts/ptrint_census.baseline, and prints `op-cmp=UNMEASURED` while the OP-CMP hook is
# unproven — a zero from a hook that has never fired is silence, and this line must not let it read as
# cleanliness. Same Stage2 compiler; writes only under target/ptrint_census. ~5 min at jobs=8.
fi
if full_part_runs ptrint-gate; then
echo "### PTRINT CENSUS GATE (places and blind-lib ratcheted; unproven classes reported UNMEASURED) ###"
# Prove the ratchet can refuse BEFORE trusting it to hold: a ratchet nobody has seen fail is a ratchet
# that has never been checked, and this stage's whole claim is that growth becomes impossible.
bash scripts/ptrint_census.sh self-test || fail=1
PCG_LOG="$LOGDIR/full_ptrint_gate.log"
bash scripts/ptrint_census.sh gate > "$PCG_LOG" 2>&1
pcg_rc=$?
grep -E "^ptrint census gate:|^ptrint ratchet:|^  op-cmp=UNMEASURED|^  coverage:" "$PCG_LOG"
if [ "$pcg_rc" != 0 ]; then
  echo "  FAILURES (from $PCG_LOG): scripts/ptrint_census.sh gate exited $pcg_rc"
  fail=1
fi
if ! grep -q "^ptrint census gate: places=[0-9]* op-cmp=" "$PCG_LOG"; then
  echo "  (scripts/ptrint_census.sh printed no 'ptrint census gate: places=… op-cmp=…' line —"
  echo "   the census produced no number, treating as a failure)"
  fail=1
fi

# The SEED-FORMS registry (strict_forms.md §8; owner decision on #785). Each form the frozen seed
# miscompiles has a planted program under scripts/seed_forms/ (outside the `test/*.al` corpus), and
# scripts/seed_forms.tsv gives its due exit value. A `seed` row needs the Stage2 compiler the fixpoint
# step left at target/debug/alatyr to answer the due value, and the seed NOT to. So a promotion that
# fixes a form turns this stage red, with the workaround sites to clean up, and the entry retires. A
# `tree` row is a tree defect that a workaround comment blamed on the seed. It must still fail in the
# tree, so the fix that lands for it has to move the row to `seed`.
fi
if full_part_runs seed-forms; then
echo "### SEED FORMS (registry: the seed must still miscompile each form, the tree must not) ###"
SFR_LOG="$LOGDIR/full_seed_forms.log"
SEED_FORMS_TREE="$ROOT/target/debug/alatyr" bash scripts/seed_forms_check.sh > "$SFR_LOG" 2>&1
sfr_rc=$?
grep -E "^(seed forms: rows=|\*\*\* seed forms|seed forms: FAIL)" "$SFR_LOG"
sfr_cover="$(grep -E "^seed forms: rows=" "$SFR_LOG" | tail -1 | sed 's/^seed forms: //')"
if [ "$sfr_rc" != 0 ]; then
  echo "  FAILURES (from $SFR_LOG): scripts/seed_forms_check.sh exited $sfr_rc"
  fail=1
fi
if [ -z "$sfr_cover" ]; then
  echo "  (scripts/seed_forms_check.sh printed no 'rows=' coverage line — what it ran is unknown,"
  echo "   treating as a failure)"
  fail=1; sfr_cover="UNKNOWN — no coverage line"
fi

# The IR VERIFIER stage (`docs/ir.md` §5, `docs/ir-slice-1.md` §5.2). The shared IR's builder runs over
# every function of the tracked test/ corpus, lib/ and src/ (`alatyr ir`), and the verifier runs on
# every function it builds. A refusal is a located internal error, so ANY `VerifyFailed` line, an `ir`
# run's internal-error exit 70, a crash, a timeout or a run with no summary fails the gate. The stage
# proves it can fail before it is believed: `ir_census.sh --self-test` feeds the decision planted report
# directories (a clean one that must pass, one per failure class that must fail by name), and the
# census refuses to count anything until `alatyr ir --self-test` has shown every verifier rule refusing
# its planted violation. Inert: nothing emitted depends on the IR before slice 1c.
fi
## THE IR CENSUS IN TWO STAGES (#2073 step 3). scripts/ir_census.sh --gate took 36 of the ir part's 38
## minutes on a four-core runner (run 48777949506), and it did not wait for its x86 self-build (`waited 0s
## after the corpus passes`): it ran the corpus passes and then the src/ builder walk, one process on one
## core (1367 s on omen), in series. So the census is two slices (`--part`), each a stage of its
## own part: `ir-verifier` (the builder and verifier over the corpus, lib/ and src/, with the lib/ and src/
## walks beside the corpus pass, and the src/lib floors) and `ir-targets` (the four backends' selections
## and floors, x86_64's emission census and its ceilings, with the self-build beside them). The slices
## partition the census's work and its checks and read the same baselines, so every number is still
## measured once and held by the same line. Run serially (no part: omen, the merge queue) the first stage
## runs the whole census once (`--part all`), so the self-build still overlaps every corpus pass, and the
## second reads its lines from that one log, target/full_ir_verify.log, which land.sh's PHASE 6c reads.
## irc_run PART -> runs the census slice PART (or, serially, the whole census once) into $IRV_LOG, and
## sets irc_rc to its exit; prints its summary lines.
IRV_LOG="$LOGDIR/full_ir_verify.log"
irc_ran_all=""
irc_run() {
  irc_rc=0; irc_slice="$1"
  if [ -z "$FULL_PART" ]; then
    [ -n "$irc_ran_all" ] && return 0
    irc_ran_all=1; irc_slice=all
    ALATYR="$ROOT/target/debug/alatyr" bash scripts/ir_census.sh --gate --quiet --part all --jobs "${ALATYR_IR_JOBS:-8}" >> "$IRV_LOG" 2>&1
  else
    ALATYR="$ROOT/target/debug/alatyr" bash scripts/ir_census.sh --gate --quiet --part "$1" --jobs "${ALATYR_IR_JOBS:-8}" >> "$IRV_LOG" 2>&1
  fi
  irc_rc=$?
  grep -E "^(ir_census self-test:|ir self-test:|  (set|corpus|lib/|src/) |ir census gate:|\*\*\* ir census gate|ir coverage per backend:|  backend |  (x86_64|aarch64|riscv64|wasm) +[0-9]|ir targets gate:|\*\*\* ir targets|ir targets ratchet:|ir src ratchet:|\*\*\* ir src ratchet|  ack: |x86 emission census|  (generic instances:|broken walks|refused )|x86 legacy (gate|ratchet):|\*\*\* x86 legacy|ir census phases)" "$IRV_LOG"
}
## irc_fail -> the census slice failed: say so with its failure lines, and fail the stage
irc_fail() {
  echo "  FAILURES (from $IRV_LOG): scripts/ir_census.sh --gate --part $irc_slice rc=$irc_rc"
  grep -E "^(FAIL|  failed corpus runs|    |  VERIFIER REFUSALS|\*\*\* )" "$IRV_LOG" | head -20 | sed 's/^/  /'
  fail=1
}
## irc_needs LINE-REGEX WHAT -> the census printed a line matching LINE-REGEX, or WHAT is unknown: a failure
irc_needs() {
  grep -qE "$1" "$IRV_LOG" && return 0
  echo "  (scripts/ir_census.sh --gate printed no '${1#^}' line — $2 is unknown, treating as a failure)"
  fail=1; return 1
}
if full_part_runs ir-verifier; then
echo "### IR VERIFIER (every built function of test/, lib/, src/ must verify; planted refusals must fail) ###"
bash scripts/ir_census.sh --self-test > "$IRV_LOG" 2>&1
irv_st_rc=$?
[ "$irv_st_rc" = 0 ] || { echo "  FAILURES (from $IRV_LOG): census self-test rc=$irv_st_rc"; grep -E '^FAIL' "$IRV_LOG" | head -20 | sed 's/^/  /'; fail=1; }
irc_run verify
## #2071: the x86 legacy ratchet fails the census rc, but it is a stage of its own, `x86-legacy`, below.
## Serially this stage runs the whole census, so it leaves that rc to x86-legacy exactly when the x86
## legacy FAIL banner is the census's ONLY `*** … FAIL` line (full_irv_x86_only); any other failure stays
## this stage's.
[ "$irc_rc" = 0 ] || full_irv_x86_only "$irc_rc" "$IRV_LOG" || irc_fail
irv_cover="$(grep -E "^ir census gate: " "$IRV_LOG" | tail -1 | sed 's/^ir census gate: //')"
if [ -z "$irv_cover" ]; then
  echo "  (scripts/ir_census.sh --gate printed no 'ir census gate:' coverage line — what it verified is"
  echo "   unknown, treating as a failure)"
  fail=1; irv_cover="UNKNOWN — no coverage line"
fi
irc_needs "^ir src ratchet: " "the src/ and lib/ builder floor"
fi
## The targets slice: each backend's coverage, held by its floor (`docs/ir.md` §6, §7.2), and what x86_64
## still emits through the legacy emitter (#1993), held by the ceilings. Each line absent means
## unmeasured: a failure.
if full_part_runs ir-targets; then
echo "### IR TARGETS (each backend's IR selections at its floor; x86_64's legacy emission under its ceilings) ###"
[ -n "$FULL_PART" ] && : > "$IRV_LOG"
irc_run targets
[ "$irc_rc" = 0 ] || full_irv_x86_only "$irc_rc" "$IRV_LOG" || irc_fail   # the x86 legacy ratchet's red is x86-legacy's (#2071)
irc_needs "^ir coverage per backend:" "whether the four backends lower from the shared IR"
for be in x86_64 aarch64 riscv64 wasm; do irc_needs "^  $be +[0-9]" "whether $be lowers from the shared IR"; done
irc_needs "^(ir targets gate: |\*\*\* ir targets)" "the coverage floors' verdict"
irc_needs "^x86 legacy gate: src=" "what x86_64 emits through the legacy emitter"

# The X86 LEGACY ratchet (#1993), a stage of its own (#2071): what x86_64 still emits through the legacy
# emitter, and the corpus programs it refuses, may not rise above scripts/ir_census.x86legacy.baseline.
# ir_census.sh --gate measures it in the census run above (the targets slice in parts, the whole census
# serially), and this stage reads that log
# (full_x86_legacy). A ceiling rise is a red that names itself a movement (full_moved: the verdict's
# `baseline` class); no measurement or an incomplete census is a red of its own. The FAIL line goes into
# the stage log, so full_failed_stages names this stage with its cause.
fi
if full_part_runs x86-legacy; then
echo "### X86 LEGACY (x86_64 functions through the legacy emitter, and refused programs, may not rise) ###"
X86L_LOG="$LOGDIR/full_x86_legacy.log"
if [ -z "${IRV_LOG:-}" ] || [ ! -s "$IRV_LOG" ]; then
  echo "  FAIL x86-legacy: no IR census log from this run's IR census stage — nothing was measured" | tee "$X86L_LOG"
  fail=1
else
  grep -E '^(x86 emission census|x86 legacy (gate|ratchet):|\*\*\* x86 legacy)' "$IRV_LOG" > "$X86L_LOG"
  case "$(full_x86_legacy "$IRV_LOG")" in
    ok) ;;
    moved)
      echo "  FAIL x86-legacy: a legacy count rose above its ceiling — $(grep -m1 '^x86 legacy ratchet: FAIL — ' "$IRV_LOG" | sed 's/^x86 legacy ratchet: FAIL — //')" | tee -a "$X86L_LOG"
      fail=1; full_moved x86-legacy ;;
    *)
      _x86l_why="$(awk '/^  broken walks or rows:/ { f = 1; next } f && /^    / { sub(/^ +/, ""); print; exit } f { f = 0 }' "$IRV_LOG")"
      [ -n "$_x86l_why" ] || _x86l_why="$(grep -m1 -E '^x86 emission census: the self-build failed|^x86 legacy ratchet: ' "$IRV_LOG")"
      echo "  FAIL x86-legacy: not measured or not readable — ${_x86l_why:-no 'x86 legacy gate: src=' line}" | tee -a "$X86L_LOG"
      fail=1 ;;
  esac
  full_x86_legacy_say "$X86L_LOG"
fi

# The SIGNEDNESS CENSUS's record-context self-test (`docs/ir-slice-1.md` §8.5, step e4). The census
# itself only reports, but the record keys it reads are what 1e will switch x86's queries onto, so its
# planted programs run here: a generic instance's operand is unknown with no context and typed in its
# instance; a `comptime for` member's and a pack element's are typed only in their own iteration.
fi
if full_part_runs sign-census; then
echo "### SIGN CENSUS (self-test, then the corpus ratchet: signedness from sema, not from shape) ###"
SC_LOG="$LOGDIR/full_sign_census_selftest.log"
ALATYR="$ROOT/target/debug/alatyr" bash scripts/sign_census.sh --self-test > "$SC_LOG" 2>&1
sc_rc=$?
grep -E "^(FAIL|sign_census self-test:)" "$SC_LOG"
if [ "$sc_rc" != 0 ] || ! grep -qE "^sign_census self-test: [0-9]+ checks, 0 failed$" "$SC_LOG"; then
  echo "  FAILURES (from $SC_LOG): sign census self-test rc=$sc_rc"
  fail=1
fi
# The corpus run, gated. Until now only the SELF-TEST ran here: the design's second clause — width and
# signedness are attributes of the value, derived ONCE from sema (§3.8) — had a proof that the instrument
# works and no number for the tree. Measured over 2319 programs it is NOT yet true on the twins: x86_64
# disagrees with sema's recorded signedness at 4 of 17587 decisions (its queries were switched onto the
# table), aarch64 at 165 of 448, riscv64 at 156 of 424, wasm at 158 of 435. Each one is a `/ % < > <= >=`
# where the emitter chose signedness from the expression's SHAPE — the #764/#765/#766 family, found by
# the census rather than by a generator's luck. The ratchet holds the line so the family cannot grow while
# the slices close it; the counts are printed, because a held number nobody reads is not a gate.
SCC_LOG="$LOGDIR/full_sign_census.log"
ALATYR="$ROOT/target/debug/alatyr" bash scripts/sign_census.sh --gate --only corpus --list 8 --jobs "${ALATYR_IR_JOBS:-8}" > "$SCC_LOG" 2>&1
scc_rc=$?
grep -E "^(sign census — |  (backend|x86_64|aarch64|riscv64|wasm) |sign census counts |sign census gate:|\*\*\* sign census gate)" "$SCC_LOG"
if [ "$scc_rc" != 0 ]; then
  echo "  FAILURES (from $SCC_LOG): sign census gate rc=$scc_rc"
  grep -E "^(sign ratchet:|\*\*\* sign census gate)" "$SCC_LOG" | head -8 | sed 's/^/  /'
  fail=1
fi
if ! grep -q '^sign census counts corpus:' "$SCC_LOG"; then
  echo "  (the sign census printed no machine-readable counts line — whether the twins agree with sema is"
  echo "   unknown, treating as a failure)"
  fail=1
fi

# The STRICT-FORMS check, typed half (issue #691). `p == 0` with `p : ptr(T)` is invisible to a
# tokenizer, and the checker already names it: the #529 instrument writes each implicit usize<->ptr
# crossing to fd 98. The Stage2 compiler checks the MERGE BASE and this tree (the base from its own
# extraction, with the compiler copied into its target/ so it reads the base lib/) and refuses a new
# implicit crossing, or a new null sentinel counting explicit and implicit forms together. Its planted
# proof runs first: a new `p != 0` must add a row and its explicit twin must not, or the count is blind.
fi
if full_part_runs strict-typed; then
echo "### STRICT FORMS (typed: implicit pointer crossings and null sentinels) ###"
ST_LOG="$LOGDIR/full_strict_typed.log"
bash scripts/strict_forms_check.sh --typed-self-test > "$ST_LOG" 2>&1
st_st_rc=$?
bash scripts/strict_forms_check.sh --typed >> "$ST_LOG" 2>&1
st_rc=$?
grep -E "^(strict forms typed|\*\*\* strict forms typed|strict forms: FAIL|    \+ )" "$ST_LOG"
st_cover="$(grep -E "^strict forms typed: base=" "$ST_LOG" | tail -1 | sed 's/^strict forms typed: //')"
if [ "$st_st_rc" != 0 ] || [ "$st_rc" != 0 ]; then
  echo "  FAILURES (from $ST_LOG): typed self-test rc=$st_st_rc, typed check rc=$st_rc"
  fail=1
fi
if [ -z "$st_cover" ]; then
  echo "  (scripts/strict_forms_check.sh --typed printed no 'base=' coverage line — treating as a failure)"
  fail=1; st_cover="UNKNOWN — no coverage line"
fi

# The CROSS-BACKEND ratchet (#683). It needs no compiler: it is a join over the CORPUS MANIFEST stage's
# whole observation of this run (target/corpus-manifest/observed.manifest). Since #1126 S3 the committed
# scripts/corpus.manifest holds only part of the corpus, so the ratchet never reads it.
#
# There used to be a second, REPORTING-ONLY stage here, `scripts/xbackend_report.sh`, which asked
# one narrower question of the same rows (does a twin exit normally with a different, quiet answer?)
# and exited 0 whatever it found. #1128 removed it: nothing in this script prints a finding and
# passes. Measured: a planted quiet wrong value (riscv64 41 where x86_64 runs 42, on
# test/accept_limit_no_unchecked_neg.al) made the report print the row and exit 0, while
# `xbackend_diff.sh --ratchet` failed with "UNEXPLAINED quiet disagreements GREW 0 -> 1". The one
# row shape only the report used to show was a quiet answer on a HW-DEFINED or RAW-ESCAPE path,
# which leaves every other count; the ratchet now holds `hw-defined=` and `raw-escape=` on their own
# (a wasm `unchecked_div_zero` trap turned quiet 7: report exit 0, old ratchet exit 0, now FAIL 8 -> 9).
fi
if full_part_runs xbackend; then
echo "### CROSS-BACKEND (xbackend_diff: RATCHET, growth gates) ###"
XB_LOG="$LOGDIR/full_xbackend.log"
: > "$XB_LOG"
## The WIDER question (#683): every (phase, exit) disagreement between x86_64 and a
## twin, classified — traps, crashes, build-step failures and twins accepting what x86_64 refuses, not
## only quiet wrong values. `--ratchet`, NOT `--count`: the count used to be reporting-only
## (`--count` ended in `exit 0` whatever it printed), so a PR that ADDED a disagreement passed and the
## only trace was a number in a log nobody read — that is how `paths` reached 950. The ratchet holds
## the line without pretending the backlog is empty: the count may not GROW, and it never demands zero
## (the 833 TRAP paths are unimplemented lowerings, IR slices 3–8, not defects this change introduced).
## Growing the count, or a missing/malformed baseline, sets `fail`; so does a broken self-test or a
## missing proof line. Lowering the count passes and says to tighten the baseline in the same PR.
bash scripts/xbackend_diff.sh --self-test >> "$XB_LOG" 2>&1
xd_st_rc=$?
## THE LINE (#2079). The merge queue defers a landing's xbackend move into the next merge it composes
## (`Baselines-follow:`), so between a landing G and that merge, main's committed line lags G's own
## measurement. The line this gate is held to comes only from protected, reproducible sources — the
## tree under test, or the merge on origin/main (as this checkout has it, never fetched here) that
## carried the base's follow, checked by land.sh follow_merge_ok — and pending_follow.sh prints it, its
## numbers and its source. Nothing a pusher can force (refs/queue/*) is read. A carrier on origin/main
## that does not check is a red of its own: history is broken, and the gate does not guess.
PF_DIR_X="$LOGDIR/pending-follow"; PF_LOG="$LOGDIR/full_pending_follow.log"
bash scripts/pending_follow.sh --resolve "$PF_DIR_X" > "$PF_LOG" 2>&1
pf_rc=$?
cat "$PF_LOG"
XB_LINE="$ROOT/scripts/xbackend_diff.baseline"
[ -f "$PF_DIR_X/scripts/xbackend_diff.baseline" ] && XB_LINE="$PF_DIR_X/scripts/xbackend_diff.baseline"
if [ "$pf_rc" != 0 ] || [ "$(grep -c '^pending follow applied: ' "$PF_LOG")" != 1 ]; then
  echo "  scripts/pending_follow.sh could not say which xbackend line holds (rc=$pf_rc, above): RED (#2079)"
  fail=1
fi
bash scripts/xbackend_diff.sh --ratchet --baseline "$XB_LINE" "$ROOT/target/corpus-manifest/observed.manifest" >> "$XB_LOG" 2>&1
xd_rc=$?
## THE WINDOW (#2079). Before the carrying merge lands, a gate on G reads the committed line, and G's
## own admitted coverage counts as existing paths. When that alone turns the ratchet red — the same
## measurement holds with --base G^1, the view G's own gate had — the red is class `baseline`, never the
## PR's: the stage stays red, and a re-gate after the carrying merge lands answers. Classification only.
if [ "$xd_rc" = 1 ] && [ "$xd_st_rc" = 0 ] && [ "$pf_rc" = 0 ]; then
  if bash scripts/pending_follow.sh --window "$PF_DIR_X" "$ROOT/target/corpus-manifest/observed.manifest" "$XB_LINE" "$LOGDIR/full_xbackend_window.log"; then
    declare -F full_moved >/dev/null && full_moved xbackend   # #2071's `baseline` class, where it has landed
  fi
fi
## `xbackend x86fix:` names each row the x86fix figure holds outside the line (#1526), so the gate log
## the queue and a hand landing read (`land.sh --xbackend-follow`) can name them in the baseline commit.
grep -E "^(xbackend_diff self-test:|xbackend diff:|xbackend ratchet:|xbackend x86fix:)" "$XB_LOG"
if [ "$xd_st_rc" != 0 ] || [ "$xd_rc" != 0 ] || [ "$(grep -cE '^xbackend diff: paths=' "$XB_LOG")" != 1 ]; then
  echo "  scripts/xbackend_diff.sh failed its self-test or its RATCHET (the disagreement count grew"
  echo "  past scripts/xbackend_diff.baseline, or the baseline is missing/malformed), or printed no"
  echo "  'xbackend diff: paths=' proof-of-work line (from $XB_LOG):"
  grep -E "^  FAIL |^xbackend ratchet:" "$XB_LOG" | head -8 | sed 's/^/    /'
  fail=1
fi

# The x86 DIFFERENTIAL of the shared IR (`docs/ir.md` §7.1 rule 5, IR slice 1d). Every corpus program
# with a function the IR builds and `src/lower/isel.al` selects is built and run through the legacy x86
# emitter and through the IR selector — the default path and a dev verb, `x86-ir` before the x86 flip
# and `x86-legacy` after it; ir_diff.sh asks the compiler which, and refuses a side that is not what
# its name says — and the two exits and stdouts are compared. Each
# disagreement is a triage item (an IR bug, or a legacy x86 bug the IR answers per the specification —
# #872's narrowing, the signedness family), so a single row does not set `fail`. The COUNT of
# rows that the program's own `## expect:` does not settle against the legacy emitter (`held=`) is
# ratcheted below by scripts/ir_diff.baseline, and growth does. A broken self-test, an unreadable run, or a proof line that walked no
# program with a selected function does: "found nothing" must be told apart from "compared nothing".
fi
if full_part_runs ir-diff; then
echo "### IR DIFF (x86 IR selector vs legacy emitter: the held count is RATCHETED by scripts/ir_diff.baseline) ###"
IRD_LOG="$LOGDIR/full_ir_diff.log"
bash scripts/ir_diff.sh --self-test > "$IRD_LOG" 2>&1
ird_st_rc=$?
ALATYR="$ROOT/target/debug/alatyr" bash scripts/ir_diff.sh --quiet --jobs "${ALATYR_IR_JOBS:-8}" >> "$IRD_LOG" 2>&1
ird_rc=$?
grep -E "^(ir_diff self-test:|ir diff:|  DISAGREE |  VERIFIER REFUSALS|    test/)" "$IRD_LOG"
ird_cover="$(grep -E "^ir diff: " "$IRD_LOG" | tail -1 | sed 's/^ir diff: //')"
ird_withir="$(sed -nE 's/^ir diff: programs=[0-9]+ with-ir=([0-9]+) .*/\1/p' "$IRD_LOG" | tail -1)"
if [ "$ird_st_rc" != 0 ] || [ "$ird_rc" != 0 ] || [ -z "$ird_withir" ] || [ "$ird_withir" = 0 ]; then
  echo "  scripts/ir_diff.sh failed its self-test, could not take the differential, or printed no"
  echo "  'ir diff:' line with a program compared (from $IRD_LOG):"
  grep -E "^(FAIL |ir_diff: )" "$IRD_LOG" | head -5 | sed 's/^/    /'
  fail=1
fi

# The COPY LIFT gate (criterion 2, "the emitters' private copies go away"). `scripts/copy_lift.py`
# answers which duplicated decisions can be deleted TODAY — identical x3, no backend global, and no
# backend-local callee anywhere in the transitive closure. It holds that count at zero, so "can be
# deleted and was not" becomes a gate failure rather than a note in a doc; the blocked families are
# printed with their blockers, which is the queue for the next slice. Proven to refuse before trusted:
# a planted identical triple makes it exit 1, a missing baseline exits 2.
python3 scripts/copy_lift.py --self-test || fail=1
CL_LOG="$LOGDIR/full_copy_lift.log"
python3 scripts/copy_lift.py --gate > "$CL_LOG" 2>&1
cl_rc=$?
grep -E "^copy lift gate:|^  LIFTABLE " "$CL_LOG"
if [ "$cl_rc" = 1 ]; then
  echo "  FAILURES (from $CL_LOG): a family of private copies can be deleted and is still in the tree"
  fail=1
elif [ "$cl_rc" != 0 ]; then
  echo "  FAILURES (from $CL_LOG): the copy-lift gate could not judge (exit $cl_rc) — an unheld count is not a pass"
  fail=1
fi

# "reporting only" is how five disagreements between the two x86 paths stayed invisible for a cycle:
# the numbers were printed, the gate was green, and nothing named them. The findings stay non-gating
# as a differential (a wrong value is xbackend_diff's to gate), but the COUNT of programs where the
# two paths disagree is held, so it cannot grow and every row still in it stays named here. A row where
# the IR gives the answer the program states and `emit_fn` does not is outside the count: it says the
# emitter #1992 deletes is wrong, and holding it made each new fixture of such a defect raise the number
# (50 by 2026-12-25), which left room for an IR defect to take the place of a row that went away.
IRD_BASE="$ROOT/scripts/ir_diff.baseline"
ird_now="$(sed -nE 's/^ir diff: .* held=([0-9]+)$/\1/p' "$IRD_LOG" | tail -1)"
if [ -z "$ird_now" ]; then
  echo "  ir_diff printed no held= count: the differential did not complete."
  fail=1
elif [ ! -f "$IRD_BASE" ]; then
  echo "  no scripts/ir_diff.baseline: the held count is unheld. Record it with"
  echo "    bash scripts/ir_diff.sh --quiet --jobs ${ALATYR_IR_JOBS:-8} | sed -nE 's/^ir diff: .* held=([0-9]+)$/\1/p' | tail -1 > scripts/ir_diff.baseline"
  echo "  after naming each program the count covers, or set it by hand to what is explained."
  fail=1
else
  # only the first line is the number: the file's prose is full of corpus counts, and taking every
  # digit in it would build a baseline no regression could ever exceed.
  ird_base="$(head -1 "$IRD_BASE" | tr -dc '0-9')"
  if [ -z "$ird_base" ]; then
    echo "  scripts/ir_diff.baseline holds no number."
    fail=1
  elif [ "$ird_now" -gt "$ird_base" ]; then
    echo "  IR DIFF REGRESSION: held=$ird_now, baseline $ird_base. The two x86 paths diverge on"
    echo "  more programs than the recorded, explained set; each new row is a defect in the shared IR"
    echo "  path or in the emitter, and neither is fixed by raising the baseline."
    grep -E "^  DISAGREE " "$IRD_LOG" | grep -v ' LEGACY-WRONG ' | head -10 | sed 's/^/    /'
    fail=1
  else
    echo "  held=$ird_now at or below baseline $ird_base; the rows it covers:"
    grep -E "^  DISAGREE " "$IRD_LOG" | grep -v ' LEGACY-WRONG ' | sed 's/^/    /'
  fi
fi

fi
if full_part_runs sweeps; then
echo "### SWEEPS (conditional) ###"
# Given the build job's Stage1, sweeps.sh runs on it instead of rebuilding it from the seed, and refuses
# a target/debug/alatyr that is not it, so progen and the container matrix below measure the checked
# binary too (#2117). Empty (serial gate, or no shared build) means what it always did: the seed builds.
ALATYR_FULL_SHARED_BUILD="$SHARED_BUILD" bash scripts/sweeps.sh "${SWEEP_ARGS[@]}" 2>&1 | tee "$LOGDIR/full_sweeps.log"
[ "${PIPESTATUS[0]}" = 0 ] || fail=1
sw_status="$(grep -oE '^sweeps: STATUS=[A-Z]+' "$LOGDIR/full_sweeps.log" | tail -1 | cut -d= -f2)"
if [ -z "$sw_status" ]; then
  echo "  (scripts/sweeps.sh printed no STATUS line — the sweep outcome is unknown, treating as a failure)"
  fail=1; sw_status=UNKNOWN
fi

# The SEEDED PROGRAM GENERATOR (#582), now IN THE GATE. Criterion 4 is "no wrong value, no crash, on
# any backend", and until now that sentence was held by nobody: `progen.py` existed and was run by
# hand, so "progen green" meant somebody remembered to run it. Every fixture under test/ is one point
# someone thought to write; progen generates programs valid BY CONSTRUCTION and runs each on all four
# backends, so a disagreement needs no expected value to be found — which is exactly the class of bug
# the fixtures structurally miss, and why it belongs beside the sweeps rather than in a nightly nobody
# reads.
#
# The seed range is FIXED so the gate is reproducible: the same tree answers the same way twice, and a
# seed that once failed keeps failing until it is fixed. `ALATYR_PROGEN_SEEDS` widens the count for a
# nightly without changing what the pinned range means. The self-test runs first, by the house rule
# that a check must prove it can fail before it is believed.
#
# `progen.py run` exits non-zero on WRONG, REFUSED or CRASH — and REFUSED is included because a
# program valid by construction that the compiler refuses IS a defect, so this stage is stricter than
# the criterion it holds. It does NOT exit non-zero on HANG, so the summary is read here too: a
# backend that hangs is not a green night either. No summary line means nothing ran — unknown, so a
# failure, by the same rule as every other coverage line in this script.
fi
if full_part_runs progen; then
echo "### PROGEN (seeded generator: one program, four backends, no expected value needed) ###"
PG_LOG="$LOGDIR/full_progen.log"
python3 scripts/progen.py self-test > "$PG_LOG" 2>&1
pg_st_rc=$?
grep -E "^progen self-test:" "$PG_LOG" | tail -1 | sed 's/^/  /'
if [ "$pg_st_rc" != 0 ]; then
  echo "  FAIL progen self-test: rc=$pg_st_rc — the generator's own differential is not proven, so"
  echo "   a green run below would mean nothing"
  fail=1
fi
# No silent fallback to a compiler that is not there: if the binary is missing, every generated
# program "refuses" for the same reason and the counts would still read clean.
if [ ! -x "$ROOT/target/debug/alatyr" ]; then
  echo "  FAIL progen: no executable at $ROOT/target/debug/alatyr — the stage would report a green"
  echo "   built on nothing, so it refuses to run at all"
  fail=1; pg_cover="NOT RUN — no compiler"
fi
pg_seeds="${ALATYR_PROGEN_SEEDS:-300}"
pg_start="${ALATYR_PROGEN_START:-1}"
if [ "$pg_seeds" -lt 1 ] 2>/dev/null; then
  echo "  FAIL progen: ALATYR_PROGEN_SEEDS=$pg_seeds generates no program at all — a run that"
  echo "   compares nothing is not a green night, whatever it prints"
  fail=1
fi
python3 scripts/progen.py run --seed "$pg_start" --count "$pg_seeds" \
  --jobs "${ALATYR_PROGEN_JOBS:-4}" --cc "$ROOT/target/debug/alatyr" >> "$PG_LOG" 2>&1
pg_rc=$?
pg_line="$(grep -E '^progen: seeds=' "$PG_LOG" | tail -1)"
pg_hang="$(printf '%s' "$pg_line" | grep -oE 'hang=[0-9]+' | cut -d= -f2)"
if [ -z "$pg_line" ]; then
  echo "  (progen printed no summary line — whether any program ran is unknown, treating as a failure)"
  fail=1; pg_cover="UNKNOWN — no progen summary"
else
  echo "  $pg_line"
  grep -E '^progen coverage:' "$PG_LOG" | tail -1 | sed 's/^/  /'
  # `progen.py` fails on compared==0 only when attempted>0; a count of 0 slips past its own rule,
  # so the compared count is checked here too — zero cross-backend comparisons prove nothing.
  pg_cmp="$(grep -E '^progen coverage:' "$PG_LOG" | tail -1 | grep -oE 'compared=[0-9]+' | cut -d= -f2)"
  [ "${pg_cmp:-0}" != 0 ] || { echo "  FAIL progen: compared=0 — no program was compared across two backends"; fail=1; }
  [ "${pg_hang:-0}" != 0 ] && { echo "  FAIL progen: hang=$pg_hang — a backend that never answered is not green"; fail=1; }
  pg_cover="$(printf '%s' "$pg_line" | sed 's/^progen: //;s/ out=.*//')"
fi
if [ "$pg_rc" != 0 ]; then
  echo "  FAIL progen: rc=$pg_rc (WRONG, REFUSED or CRASH; artifacts and a reproduce: command are named in $PG_LOG)"
  grep -E '^(WRONG|CRASH|REFUSED|TIMEOUT|progen: NO program)' "$PG_LOG" | head -12 | sed 's/^/    /'
  fail=1
fi
# The REGRESSION LIST (#1128): every past progen finding that was fixed, replayed with its own forms, so
# a fixed finding cannot return unseen. Each row must produce exactly one agreeing program; a malformed
# row, a run with no summary, or a replayed count short of the row count is a failure, not a skip.
PGR_LIST="$ROOT/scripts/progen_regress.tsv"
PGR_LOG="$LOGDIR/full_progen_regress.log"
: > "$PGR_LOG"
pgr_rows=0; pgr_ok=0
if [ ! -f "$PGR_LIST" ]; then
  echo "  FAIL progen regress: no $PGR_LIST — the replay of past findings is unheld"; fail=1
else
  # `|| [ -n … ]` keeps a last row that has no trailing newline (read fails on it, but has filled it).
  while IFS=$'\t' read -r pgr_seed pgr_forms pgr_issue pgr_rest || [ -n "$pgr_seed" ]; do
    case "$pgr_seed" in ''|'#'*) continue ;; esac
    pgr_rows=$((pgr_rows + 1))
    if ! [[ "$pgr_seed" =~ ^[0-9]+$ ]] || [ -z "$pgr_forms" ] || ! [[ "$pgr_issue" =~ ^#[0-9]+$ ]] || [ -n "$pgr_rest" ]; then
      echo "  FAIL progen regress: malformed row (want seed<TAB>forms<TAB>#issue): $pgr_seed $pgr_forms $pgr_issue $pgr_rest"
      fail=1; continue
    fi
    pgr_fa=(); [ "$pgr_forms" = all ] || pgr_fa=(--forms "$pgr_forms")
    pgr_out="$(python3 scripts/progen.py run --seed "$pgr_seed" --count 1 "${pgr_fa[@]}" \
      --cc "$ROOT/target/debug/alatyr" --out "$ROOT/target/progen_regress" 2>&1 < /dev/null)"
    pgr_rc=$?
    printf '%s\n' "$pgr_out" >> "$PGR_LOG"
    if [ "$pgr_rc" = 0 ] && printf '%s\n' "$pgr_out" | grep -qE '^progen: seeds=.* agree=1 .*hang=0 '; then
      pgr_ok=$((pgr_ok + 1))
    else
      echo "  FAIL progen regress: seed $pgr_seed ($pgr_forms, $pgr_issue) no longer agrees (rc=$pgr_rc):"
      printf '%s\n' "$pgr_out" | grep -E '^(WRONG|CRASH|REFUSED|HANG|MODEL|progen: )' | head -3 | sed 's/^/    /'
      fail=1
    fi
  done < "$PGR_LIST"
  echo "  progen regress: replayed=$pgr_ok/$pgr_rows rows of scripts/progen_regress.tsv"
  [ "$pgr_rows" -gt 0 ] || { echo "  FAIL progen regress: the list holds no row"; fail=1; }
fi

# The CONTAINER MATRIX (#1124): element shape x container x operation, one generated program per cell
# that stores known values in a library container and exits 42 only if every read equals what was
# stored. On x86_64 every WRONG, TRAP, CRASH and REFUSED cell must have its row, under an open issue, in
# scripts/container-matrix.deviations.tsv, and every row must still reproduce: the fix deletes its own
# rows. A TRAP is the checked-failure `ud2` (rc 132) where the generator specifies none (#1415); a
# segfault, another signal or a timeout is a CRASH (#1277). The self-test runs first: a planted wrong
# read must come out WRONG, a planted trap TRAP and a planted segfault CRASH, each turning the rule red,
# or a green matrix below would mean nothing.
fi
if full_part_runs container-matrix; then
echo "### CONTAINER MATRIX (x86_64: WRONG/TRAP/CRASH/REFUSED held by scripts/container-matrix.deviations.tsv) ###"
CMX_LOG="$LOGDIR/full_container_matrix.log"
cmx_cover="NOT RUN"
if [ ! -x "$ROOT/target/debug/alatyr" ]; then
  echo "  FAIL container matrix: no executable at $ROOT/target/debug/alatyr"; fail=1
else
  rm -rf "$ROOT/target/container_matrix" "$ROOT/target/container_matrix_selftest"
  python3 scripts/container_matrix.py --self-test "$ROOT/target/debug/alatyr" \
    "$ROOT/target/container_matrix_selftest" > "$CMX_LOG" 2>&1
  cmx_st=$?
  grep -E '^container matrix self-test: [0-9]+ failed' "$CMX_LOG" | tail -1 | sed 's/^/  /'
  if [ "$cmx_st" != 0 ]; then
    echo "  FAIL container matrix self-test: rc=$cmx_st"
    grep -E '^FAIL ' "$CMX_LOG" | head -8 | sed 's/^/    /'
    fail=1
  fi
  python3 scripts/container_matrix.py --jobs "${ALATYR_MATRIX_JOBS:-4}" --gate "$ROOT/target/debug/alatyr" \
    "$ROOT/target/container_matrix" >> "$CMX_LOG" 2>&1
  cmx_rc=$?
  cmx_line="$(grep -E '^container matrix: cells=' "$CMX_LOG" | tail -1)"
  if [ -z "$cmx_line" ]; then
    echo "  FAIL container matrix: no summary line; whether any cell ran is unknown"; fail=1
    cmx_cover="UNKNOWN — no summary"
  else
    echo "  $cmx_line"
    cmx_cover="${cmx_line#container matrix: }"
  fi
  if [ "$cmx_rc" != 0 ]; then
    echo "  FAIL container matrix: rc=$cmx_rc (the cells and rows are named in $CMX_LOG)"
    grep -E '^FAIL ' "$CMX_LOG" | head -12 | sed 's/^/    /'
    fail=1
  fi
fi
# The PILOTS stage (#1125): the packages under pilots/ are written as a user would write them, so
# they reach shapes the corpus does not. scripts/pilots.sh builds each from a copy under target/ with
# the tree compiler, runs a library's `alatyr test` (every `@test` must report ok) and a program to
# its stated exit value. Its self-test plants a wrong check first: a stage that cannot fail is not
# evidence.
fi
if full_part_runs pilots; then
echo "### PILOTS (pilot packages: library tests and programs, x86_64) ###"
PL_LOG="$LOGDIR/full_pilots.log"
ALATYR="$ROOT/target/debug/alatyr" bash scripts/pilots.sh --self-test > "$PL_LOG" 2>&1
pl_st_rc=$?
grep -E "^pilots self-test:" "$PL_LOG" | tail -1 | sed 's/^/  /'
[ "$pl_st_rc" = 0 ] || { echo "  FAIL pilots self-test: rc=$pl_st_rc — the stage is not proven to fail"; fail=1; }
ALATYR="$ROOT/target/debug/alatyr" bash scripts/pilots.sh >> "$PL_LOG" 2>&1
pl_rc=$?
grep -E "^  (ok|FAIL) " "$PL_LOG" | sed 's/^/  /'
pl_line="$(grep -E '^pilots: libraries=' "$PL_LOG" | tail -1)"
if [ -z "$pl_line" ]; then
  echo "  (pilots printed no summary line — treating as a failure)"
  fail=1; pl_cover="UNKNOWN — no pilots summary"
else
  echo "  $pl_line"
  pl_cover="${pl_line#pilots: }"
fi
[ "$pl_rc" = 0 ] || { echo "  FAIL pilots: rc=$pl_rc (log: $PL_LOG)"; fail=1; }

fi

[ -z "$FULL_PART" ] || full_part_verdict  # a part prints its own verdict and exits (#1568)
full_clock ""   # the last stage's wall time (#2071)
full_part_mark  # the last stage's red, if any; `fail` is again the OR of every stage's (#2146)
fail="$FULL_PART_ANY"

## THE SERIAL VERDICT'S CLASS (#2146). Every verdict is followed by exactly one `*** FULL GATE CLASS:
## <class> ***` line, as the aggregate's is (scripts/full_parts.sh). The block is written whole, then
## `full_parts.sh --with-class` inserts the line, from the `red stages:`/`moved stages:` lines this run
## recorded, by the one verdict_class there. The group below is not a subshell, so `fail=3` holds.
SERIAL_VERDICT="$LOGDIR/serial_verdict.txt"
full_verdict="$(full_verdict_kind "$fail" "$full_reseed_owed")"
{
if [ "$full_verdict" = FAILURES ]; then
  echo "*** FULL GATE: FAILURES ***"
  echo "      red stages: $FULL_PART_RED"
  [ -z "$FULL_PART_MOVED" ] || echo "      moved stages: $FULL_PART_MOVED"
  [ "$full_reseed_owed" = 1 ] && echo "  (FIXPOINT also found the seed stale with Stage1 == Stage2: a reseed is owed too, once the rest is fixed)"
  full_failed_stages
elif [ "$full_verdict" = RESEED-OWED ]; then
  # #2043: every stage green but FIXPOINT, and FIXPOINT found exactly a stale seed. Not GREEN, rc 3.
  if [ "$sw_status" = "RAN" ]; then echo "*** FULL GATE: RESEED OWED (sweeps RAN) ***"
  else echo "*** FULL GATE: RESEED OWED — and the SWEEPS DID NOT RUN (sweeps STATUS=$sw_status) ***"; fi
  echo "    Every stage is green except FIXPOINT, which found seed != Stage1 and Stage1 == Stage2"
  echo "    ($(grep -m1 '^fixpoint: RESEED OWED' "$FP_LOG" | sed 's/^fixpoint: RESEED OWED — //')). NOT LANDABLE"
  echo "    as it is: the integrator promotes the seed (AGENTS.md \"Reproducibility\"), and the promoted"
  echo "    tree's own gate must say GREEN. A lane says \"reseed owed\" in its PR and stops."
  fail=3
elif [ "$sw_status" = "RAN" ]; then
  echo "*** FULL GATE: GREEN (sweeps RAN) ***"
  echo "    corpus enum:     $ce_cover"
  echo "    spec pin:        $sp_cover"
  echo "    wildcard arms:   $wa_cover"
  echo "    strict forms:    $sf_cover"
  echo "    changelog frags: $cf_cover"
  echo "    strict typed:    $st_cover"
  echo "    seed forms:      $sfr_cover"
  echo "    ir verifier:     $irv_cover"
  echo "    ir diff:         ${ird_cover:-NO COVERAGE LINE} (count ratcheted)"
  echo "    corpus manifest: $cm_cover"
  echo "    fmt arbiter:     ${fc_line:-NO COVERAGE LINE}"
  echo "    idiom gate:      ${ig_line:-NO COVERAGE LINE}"
  echo "    progen:          ${pg_cover:-NO SUMMARY LINE}"
  echo "    container matrix: $cmx_cover"
  echo "    pilots:          ${pl_cover:-NO SUMMARY LINE}"
else
  echo "*** FULL GATE: GREEN — but the SWEEPS DID NOT RUN (sweeps STATUS=$sw_status): the aarch64/"
  echo "    riscv64/wasm backends were NOT exercised by the sweeps. Re-run with --force-sweeps before"
  echo "    landing any change that can reach a backend. ***"
  echo "    corpus enum:     $ce_cover"
  echo "    spec pin:        $sp_cover"
  echo "    wildcard arms:   $wa_cover"
  echo "    strict forms:    $sf_cover"
  echo "    changelog frags: $cf_cover"
  echo "    strict typed:    $st_cover"
  echo "    seed forms:      $sfr_cover"
  echo "    ir verifier:     $irv_cover"
  echo "    ir diff:         ${ird_cover:-NO COVERAGE LINE} (count ratcheted)"
  echo "    corpus manifest: $cm_cover"
  echo "    fmt arbiter:     ${fc_line:-NO COVERAGE LINE}"
  echo "    idiom gate:      ${ig_line:-NO COVERAGE LINE}"
  echo "    progen:          ${pg_cover:-NO SUMMARY LINE}"
  echo "    container matrix: $cmx_cover"
  echo "    pilots:          ${pl_cover:-NO SUMMARY LINE}"
fi
} > "$SERIAL_VERDICT"
if ! _sv_out="$(bash "$ROOT/scripts/full_parts.sh" --with-class < "$SERIAL_VERDICT")" ||
   [ "$(printf '%s\n' "$_sv_out" | grep -c '^\*\*\* FULL GATE CLASS: ')" != 1 ]; then
  ## the classifier itself broke: the verdict stands, and the class says the gate could not judge
  _sv_out="$(head -n 1 "$SERIAL_VERDICT")"$'\n''*** FULL GATE CLASS: infra ***'$'\n'"$(tail -n +2 "$SERIAL_VERDICT")"
fi
printf '%s\n' "$_sv_out"
exit "$fail"

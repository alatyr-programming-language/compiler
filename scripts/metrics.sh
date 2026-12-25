#!/usr/bin/env bash
# scripts/metrics.sh — the weekly process and correctness report posted on the roadmap issue (#1131).
#
# A plan that cannot see its own trend drifts: between the 2026-10-23 audit and 2026-10-29 the open-issue
# count rose from 261 to 299 and nobody was told, because the numbers had been measured by hand once.
# This script measures them the same way every week. Every number it prints comes from a command below —
# `gh` for the issue and PR queue, `git` for what reached `main`, and the repository's own files for the
# correctness debt — and a quantity whose data does not exist yet prints `n/a` with the issue that will
# supply it, never a guess and never a zero.
#
# Usage:
#   scripts/metrics.sh [--days N] [--repo OWNER/NAME] [--no-fetch] [--list]
#   scripts/metrics.sh --self-test
#
#   --days N     the window, in days (default 7)
#   --repo R     the GitHub repository (default alatyr-programming-language/compiler)
#   --no-fetch   do not `git fetch origin main` first; report on the local origin/main as it is
#   --list       after the block, list the x86_64 rows that disagree with their fixture's header
#   --self-test  run the planted checks of the two local deciders (median, header vs row) and exit
#
# Runs from any checkout with `gh` authenticated, on macOS or Linux: every date is computed inside jq
# (`now`, `fromdateiso8601`), so neither BSD nor GNU `date` syntax is assumed. Needs bash, git, gh, jq,
# awk. It writes a private `mktemp -d` directory under target/, which it removes, and the per-run verdict
# class cache target/metrics-gate/, which it keeps.
#
# What each line measures, so that a reader can re-derive it:
#   issues      `gh issue list --state all`: open now; createdAt and closedAt inside the window. PRs are
#               not issues and are not counted. A closed duplicate counts as closed.
#   debt        open issues carrying the label; "older than 30 d" is createdAt more than 30 days ago.
#   landings    `git log --first-parent origin/main --since`: every commit that moved main in the window,
#               and how many of them are merges (a PR landing; the rest are oracle, baseline and reseed
#               commits the landing procedure appends). The window uses committer time.
#   lead time   `gh pr list --state merged`: mergedAt − createdAt for every PR merged in the window; the
#               median of an even count is the mean of the two middle values.
#   x86_64 rows the x86_64 rows of scripts/corpus.manifest whose observed result differs from what the
#               fixture's header declares, as read by scripts/fixture_oracle.sh `oracle` (the one reader
#               of that declaration, #683). A row with no declaration is not compared; the count of
#               fixtures that declare anything is printed beside it, so the denominator is visible. Once
#               scripts/known-deviations.tsv exists (#1126 S2) its rows per backend are reported instead.
#   gate time   `gh run list --workflow gate.yml`: the last ten completed (green or red) hosted runs,
#               updatedAt − startedAt, and their median (#2070). Cancelled runs are skipped: they did not
#               run to a verdict.
#   per landing the window's gate.yml runs (every conclusion) divided by its merged PRs (#2070, #2078).
#   follows     first-parent subjects of the window that are a published baselines follow (#2070).
#   reseed-owed open issues and PRs labelled reseed-owed, each aged from the last time its timeline
#               added the label (#2070: none older than 24 h).
#   queue wait  per merged PR, its last `queue-head:` comment before the merge to the merge: median,
#               longest, and the PRs over 4 h (#2070); PRs with no such comment are counted apart.
#   gate verdicts  every gate.yml run created in the window, by the cause class of its verdict (#2071:
#               green / pr / baseline / oracle-owed / reseed-owed / infra, read from the run's gate-<sha>
#               artifact, cached per run id and classifier in target/metrics-gate/), and its cancelled
#               runs split into superseded by a later run of the same branch and other.
#   crit-1 cancels  the #2070 criterion-1 cancel rate (#2119): the `other` (abandoned) cancels of the
#               gate verdicts row over all its runs; superseded ones are queue recomposition, excluded.
#   seed        `scripts/promote.sh due` (#1129), given the open `reseed-owed` count above and the date
#               of the last commit on origin/main that touched seed/alatyr: due on an owed issue, a live
#               `seed` row in scripts/seed_forms.tsv, or seven days; `n/a` when it cannot tell.
set -u
export LC_ALL=C

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

DAYS=7
REPO=alatyr-programming-language/compiler
FETCH=1
LIST=0

## median_hours: one duration in seconds per line on stdin -> the median, in hours with one decimal, or
## `n/a` for an empty input. The one decider this script owns about lead time; the self-test drives it.
## awk, not jq: the full gate runs this self-test inside `nix develop`, whose flake carries no jq.
median_hours() {
  sort -n | awk '{ v[NR] = $1 }
    END {
      if (NR == 0) { print "n/a"; exit }
      m = (NR % 2 == 1) ? v[(NR + 1) / 2] : (v[NR / 2] + v[NR / 2 + 1]) / 2
      print int(m / 3600 * 10 + 0.5) / 10
    }'
}

## queue_wait: `PR<TAB>seconds` per merged PR on stdin (seconds from its last `queue-head:` comment
## before the merge to the merge; `-` when it never entered the queue) -> one line: the median and the
## longest wait, how many waited over 4 h and which (#2070 criterion 2: none), and how many landed
## without the queue. awk, for the same reason as median_hours.
queue_wait() {
  awk -F'\t' '
    $2 == "-" { off++; next }
    { n++; v[n] = $2 + 0; if ($2 + 0 > 4 * 3600) { over++; who = who " #" $1 } if ($2 + 0 > mx) mx = $2 + 0 }
    END {
      if (n == 0) { printf "n/a — no merged PR entered the queue"; if (off) printf " (%d landed without it)", off; print ""; exit }
      for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (v[j] < v[i]) { t = v[i]; v[i] = v[j]; v[j] = t }
      m = (n % 2 == 1) ? v[(n + 1) / 2] : (v[n / 2] + v[n / 2 + 1]) / 2
      printf "median %.1f h, longest %.1f h over %d queued PRs; %d over 4 h", m / 3600, mx / 3600, n, over + 0
      if (over) printf " (%s)", substr(who, 2)
      printf "; %d landed without the queue\n", off + 0
    }'
}

## pre_gate_wait: one pre-gate wall time in seconds per line on stdin -> one line: the median and the
## longest in minutes, over how many runs, and how many answered over 10 min (#2070 criterion 2:
## pre-gate ≤10 min). awk, for the same reason as median_hours. Empty input -> n/a.
pre_gate_wait() {
  awk '
    { n++; v[n] = $1 + 0; if ($1 + 0 > 600) over++; if ($1 + 0 > mx) mx = $1 + 0 }
    END {
      if (n == 0) { print "n/a — no pre-gate run recorded in the window"; exit }
      for (i = 1; i <= n; i++) for (j = i + 1; j <= n; j++) if (v[j] < v[i]) { t = v[i]; v[i] = v[j]; v[j] = t }
      m = (n % 2 == 1) ? v[(n + 1) / 2] : (v[n / 2] + v[n / 2 + 1]) / 2
      printf "median %.1f min, longest %.1f min over %d runs; %d over 10 min\n", m / 60, mx / 60, n, over + 0
    }'
}

## x86_disagreements MANIFEST TESTDIR-PREFIX -> one line per declaring fixture:
##   verdict <TAB> path <TAB> declared <TAB> observed
## verdict is `agree`, `DISAGREE` or `unobserved` (the fixture has no x86_64 row). `declared` is the
## answer of fixture_oracle.sh `oracle`: `reject` or `exit:N`. A `reject` declaration is met by any
## terminal phase other than `run`; `exit:N` only by phase `run` with exit N.
x86_disagreements() { # manifest, glob-root (the directory that holds test/)
  local manifest="$1" root="$2" f o
  # shellcheck source=fixture_oracle.sh
  . "$ROOT/scripts/fixture_oracle.sh"
  # Only a file with a candidate line in its 30-line header can declare anything; `oracle` decides.
  ( cd "$root" && awk 'FNR <= 30 && tolower($0) ~ /^##[[:space:]]*(expected|build_reject)/ { print FILENAME; nextfile }' test/*.al ) |
    while IFS= read -r f; do
      o="$(oracle "$root/$f")"
      [ "$o" = none ] && continue
      printf '%s\t%s\n' "$f" "$o"
    done |
    awk -F'\t' -v OFS='\t' '
      NR == FNR { if ($1 == "x86_64") { phase[$2] = $3; code[$2] = $4 } ; next }
      {
        p = $1; d = $2
        if (!(p in phase)) { print "unobserved", p, d, "-"; next }
        obs = phase[p] "/" code[p]
        if (d == "reject") ok = (phase[p] != "run")
        else { n = d; sub(/^exit:/, "", n); ok = (phase[p] == "run" && code[p] == n) }
        print (ok ? "agree" : "DISAGREE"), p, d, obs
      }' "$manifest" -
}

## gate_tally: one row per gate.yml run on stdin, `id <TAB> branch <TAB> createdAt <TAB> status <TAB>
## conclusion <TAB> class` (class: what scripts/full_parts.sh says of the run's verdict, empty when it was
## not read) -> the `gate verdicts` row (#2071). A completed run that is neither green, red nor cancelled
## (timed out, failed to start) is red `infra`, as is a red run whose verdict could not be read. A
## cancelled run is `superseded` when a later run of the same branch exists in the input, else `other`
## (cancelled by hand, or replaced under a new branch name).
## gate_tally crit1 -> instead, the #2070 criterion-1 cancel rate over the same rows and the same split
## (#2119, goal owner 2026-12-14): only the `other` (abandoned) cancels count against the 10 % cap; a
## superseded one is the landing queue recomposing a stack when main advances, and a later run of the
## same branch carries its verdict, so it is reported but excluded.
gate_tally() {
  awk -F'\t' -v mode="${1:-}" '
    { id[NR] = $1; br[NR] = $2; at[NR] = $3; st[NR] = $4; co[NR] = $5; cl[NR] = $6
      if (!($2 in last) || $3 > last[$2]) last[$2] = $3 }
    END {
      split("pr baseline oracle-owed reseed-owed infra", known, " ")
      for (i = 1; i <= NR; i++) {
        if (st[i] != "completed") { run++; continue }
        if (co[i] == "cancelled") { can++; if (at[i] < last[br[i]]) sup++; else oth++; continue }
        c = (co[i] == "success" || co[i] == "failure") ? cl[i] : "infra"
        if (c == "green") { g++; continue }
        ok = 0; for (j = 1; j <= 5; j++) if (c == known[j]) ok = 1
        if (!ok) c = "infra"
        red++; k[c]++
      }
      if (mode == "crit1") {
        if (NR == 0) { print "n/a — no gate run in the window"; exit }
        p = 100 * oth / NR
        printf "%d/%d = %.1f%% (abandoned/other only; %d superseded-by-same-branch excluded as queue recomposition) — %s\n",
          oth, NR, p, sup, (oth * 10 <= NR) ? "within the 10% cap" : "OVER the 10% cap"
        exit
      }
      printf "%d runs: green %d; red %d (pr %d, baseline %d, oracle-owed %d, reseed-owed %d, infra %d); cancelled %d (superseded by the same branch %d, other %d)",
        NR, g, red, k["pr"], k["baseline"], k["oracle-owed"], k["reseed-owed"], k["infra"], can, sup, oth
      if (run) printf "; not finished %d", run
      printf "\n"
    }'
}

## gate_log_class GATELOG [CLASSIFIER] -> stdout: the cause class of one finished run's gate.log (#2071,
## #2105): its one `*** FULL GATE CLASS: <class> ***` line, else `CLASSIFIER --classify` (default
## scripts/full_parts.sh; runs from before the line existed). rc 1 and no output when neither gives one of
## the six classes: the caller neither caches nor trusts such an answer, so a broken classifier cannot
## turn into a permanent `infra` (#2105: green 0, infra 85 of 106).
gate_log_class() {
  local c
  c="$(sed -n 's/^\*\*\* FULL GATE CLASS: \([a-z-]*\) \*\*\*$/\1/p' "$1")"
  case "$c" in green|pr|baseline|oracle-owed|reseed-owed|infra) echo "$c"; return 0 ;; esac
  c="$(bash "${2:-$ROOT/scripts/full_parts.sh}" --classify "$1" 2>/dev/null)"
  case "$c" in green|pr|baseline|oracle-owed|reseed-owed|infra) echo "$c"; return 0 ;; esac
  return 1
}

## follow_count: first-parent subjects on stdin -> how many are a published baselines follow (#2070).
follow_count() { grep -c -E '^chore\(gates\): (baselines|IR coverage floors|IR src baseline|xbackend baseline) follows? ' || true; }

## composition_verdict DEV PIN FP MISSING -> the crit-5 (#2070) line; pure, the self-test drives it.
## DEV: the committed deviation-row count; PIN: SPEC_REVISION or empty; FP: the sped-up parts' self-test
## check count (empty = it did not pass); MISSING: the baseline files that are absent, space-separated.
## #2070 crit 5: the full gate's composition and thresholds un-weakened, each sped-up stage self-tested.
composition_verdict() {
  local dev="$1" pin="$2" fp="$3" miss="$4" msg=""
  [ -n "$pin" ] || msg="${msg} no SPEC_REVISION pin;"
  case "$dev" in ''|*[!0-9]*) msg="${msg} deviations unreadable;" ;; *) [ "$dev" -le 2266 ] || msg="${msg} deviations $dev > 2266;" ;; esac
  [ -n "$fp" ] || msg="${msg} the sped-up parts' self-test did not pass;"
  [ -z "$miss" ] || msg="${msg} missing baselines:$miss;"
  if [ -n "$msg" ]; then printf 'WEAKENED —%s\n' "$msg"; return 1; fi
  printf 'intact — sped-up parts self-test %s checks pass, deviations %s <= 2266, pin %s on the tag, x86-legacy/targets/src baselines present\n' "$fp" "$dev" "$pin"
}

## composition_intact: gather the crit-5 values from origin/main — build-free: the committed known-deviation
## rows in scripts/known-deviations.tsv, the SPEC_REVISION pin, the presence of the ceiling/floor/src baselines,
## and the sped-up parts' own self-test (scripts/full_parts.sh --self-test: matrix_matches_table and the aggregate
## over the real table, each planted once, #2106/#2105) — and judge them.
composition_intact() {
  local dev pin fp miss="" f table
  if table="$(git show refs/remotes/origin/main:scripts/known-deviations.tsv 2>/dev/null)"; then
    dev="$(printf '%s\n' "$table" | awk -F'\t' '!/^#/ && NF >= 4 { n++ } END { print n+0 }')"
  else
    dev=""
  fi
  pin="$(git show refs/remotes/origin/main:src/spec_revision.al 2>/dev/null | sed -n 's/.*SPEC_REVISION *:= *"\([0-9][0-9.]*\)".*/\1/p' | head -1)"
  fp="$(bash "$ROOT/scripts/full_parts.sh" --self-test 2>&1 | sed -n 's/^full parts self-test: \([0-9]*\) checks, 0 failed$/\1/p')"
  for f in ir_census.x86legacy.baseline ir_census.targets.baseline ir_census.src.baseline; do
    git cat-file -e "refs/remotes/origin/main:scripts/$f" 2>/dev/null || miss="$miss scripts/$f"
  done
  composition_verdict "$dev" "$pin" "$fp" "$miss"
}

self_test() {
  local d rc=0 got n=0
  mkdir -p "$ROOT/target" && d="$(mktemp -d "$ROOT/target/metrics-selftest.XXXXXX")" || return 2
  chk() { n=$((n + 1)); if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  FAIL $1 — got '$2', want '$3'"; rc=1; fi; }
  got="$(printf '' | median_hours)";                    chk "median of nothing is n/a"          "$got" "n/a"
  got="$(printf '3600\n' | median_hours)";              chk "median of one value"               "$got" "1"
  got="$(printf '36000\n3600\n7200\n' | median_hours)"; chk "median of an odd count is sorted"  "$got" "2"
  got="$(printf '3600\n7200\n10800\n360000\n' | median_hours)"
  chk "median of an even count is the mean of the middle two" "$got" "2.5"
  mkdir -p "$d/test"
  printf '## Expected exit: 42.\nmain := fn() -> u64 { return 42 }\n'      > "$d/test/ok.al"
  printf '## Expected exit: 42.\nmain := fn() -> u64 { return 0 }\n'       > "$d/test/wrong.al"
  printf '## build_reject — due\nmain := fn() -> u64 { return 1 }\n'       > "$d/test/rej.al"
  printf '## build_reject — due\nmain := fn() -> u64 { return 1 }\n'       > "$d/test/rej_runs.al"
  printf '## Expected behaviour per spec: it returns one\nmain := fn() -> u64 { return 1 }\n' > "$d/test/prose.al"
  printf '## Expected exit: 7.\nmain := fn() -> u64 { return 7 }\n'        > "$d/test/new.al"
  printf '%s\n' \
    "x86_64	test/ok.al	run	42	h	h" \
    "x86_64	test/wrong.al	run	0	h	h"   "aarch64	test/wrong.al	run	42	h	h" \
    "x86_64	test/rej.al	compile	1	h	h" \
    "x86_64	test/rej_runs.al	run	1	h	h" "x86_64	test/prose.al	run	9	h	h" > "$d/m"
  x86_disagreements "$d/m" "$d" | sort > "$d/out"
  got="$(grep -c '^agree' "$d/out")";      chk "a matching run and a refused build agree"          "$got" "2"
  got="$(awk -F'\t' '$1=="DISAGREE"{print $2}' "$d/out" | tr '\n' ' ')"
  chk "a wrong exit and a build_reject that ran disagree (aarch64 rows ignored)" "$got" "test/rej_runs.al test/wrong.al "
  got="$(awk -F'\t' '$1=="unobserved"{print $2}' "$d/out")"; chk "a fixture with no x86_64 row is unobserved" "$got" "test/new.al"
  got="$(grep -c 'prose' "$d/out")";       chk "a header without a declaration is not compared"    "$got" "0"
  ## #2071: the gate verdicts counter
  got="$(printf '%s\n' \
    "1	gate/a	2026-12-10T01:00:00Z	completed	cancelled	" \
    "2	gate/a	2026-12-10T02:00:00Z	completed	failure	pr" \
    "3	gate/b	2026-12-10T03:00:00Z	completed	cancelled	" \
    "4	gate/c	2026-12-10T04:00:00Z	completed	success	green" \
    "5	gate/c	2026-12-10T05:00:00Z	completed	success	reseed-owed" \
    "6	gate/d	2026-12-10T06:00:00Z	completed	failure	" \
    "7	gate/e	2026-12-10T07:00:00Z	completed	timed_out	" \
    "8	gate/e	2026-12-10T08:00:00Z	completed	failure	baseline" \
    "9	gate/f	2026-12-10T09:00:00Z	completed	failure	oracle-owed" \
    "10	gate/f	2026-12-10T10:00:00Z	in_progress		" \
    "11	gate/g	2026-12-10T11:00:00Z	completed	failure	bogus" | gate_tally)"
  chk "gate verdicts: classes counted, an unread or unknown verdict and a timeout are infra, cancels split" "$got" \
    "11 runs: green 1; red 7 (pr 1, baseline 1, oracle-owed 1, reseed-owed 1, infra 3); cancelled 2 (superseded by the same branch 1, other 1); not finished 1"
  ## #2119: the crit-1 cancel rate counts the abandoned (`other`) cancels only. The plant: three
  ## superseded cancels of one queue branch would put the raw rate at 4/10 = 40 %; excluded, it is 1/10.
  crit1_rows() { # N-other-cancels: a queue branch cancelled 3x then green, N abandoned branches, greens to 10
    local i r=0
    for i in 1 2 3; do r=$((r + 1)); printf '%s\tgate/q\t2026-12-10T0%s:00:00Z\tcompleted\tcancelled\t\n' "$r" "$i"; done
    r=$((r + 1)); printf '%s\tgate/q\t2026-12-10T04:00:00Z\tcompleted\tsuccess\tgreen\n' "$r"
    for i in $(seq 1 "$1"); do r=$((r + 1)); printf '%s\tgate/x%s\t2026-12-10T05:00:00Z\tcompleted\tcancelled\t\n' "$r" "$i"; done
    while [ "$r" -lt 10 ]; do r=$((r + 1)); printf '%s\tgate/g%s\t2026-12-10T06:00:00Z\tcompleted\tsuccess\tgreen\n' "$r" "$r"; done; }
  got="$(crit1_rows 1 | gate_tally crit1)"
  chk "crit1 plant: superseded cancels are excluded (raw 4/10 would be over the cap)" "$got" \
    "1/10 = 10.0% (abandoned/other only; 3 superseded-by-same-branch excluded as queue recomposition) — within the 10% cap"
  got="$(crit1_rows 2 | gate_tally crit1)"
  chk "crit1 plant: abandoned cancels alone over 10% are OVER the cap" "$got" \
    "2/10 = 20.0% (abandoned/other only; 3 superseded-by-same-branch excluded as queue recomposition) — OVER the 10% cap"
  got="$(crit1_rows 1 | gate_tally)"
  chk "crit1: the full breakdown still reports both buckets" "$got" \
    "10 runs: green 6; red 0 (pr 0, baseline 0, oracle-owed 0, reseed-owed 0, infra 0); cancelled 4 (superseded by the same branch 3, other 1)"
  got="$(printf '' | gate_tally crit1)"; chk "crit1: no run is n/a, not zero" "$got" "n/a — no gate run in the window"
  ## #2070: the follow-commit counter
  got="$(printf '%s\n' 'chore(gates): baselines follow the landing of #2022' \
    'chore(gates): xbackend baseline follows the landing of #1999' 'chore(gates): IR coverage floors follow the landing of #1' \
    'chore(gates): IR src baseline follows bare-return sentinel fix' 'merge #2066: lane/x' \
    'chore(seed): promote 0.8.13 -> 0.8.14' 'fix(gates): the follow commit of a baselines follow' | follow_count)"
  chk "follow commits: four published spellings count, a merge, a promotion and a fix do not" "$got" "4"
  got="$(printf 'merge #1: x\n' | follow_count)"; chk "follow commits: none counts 0" "$got" "0"
  ## #2070: the queue wait
  got="$(printf '1\t3600\n2\t18000\n3\t-\n4\t7200\n' | queue_wait)"
  chk "queue wait: median and longest of the queued, the over-4-h named, the unqueued counted apart" "$got" \
    "median 2.0 h, longest 5.0 h over 3 queued PRs; 1 over 4 h (#2); 1 landed without the queue"
  got="$(printf '9\t-\n' | queue_wait)"
  chk "queue wait: no queued PR is n/a, not zero" "$got" "n/a — no merged PR entered the queue (1 landed without it)"
  ## #2105: the per-run classify path, driven with a local gate.log per class (no network): the class line
  ## when the log has one, and scripts/full_parts.sh --classify on the same log without it (older runs).
  ## Each fixture carries part output above the verdict that would misclassify if it were read as the
  ## verdict's ("red stages: s9", a part's own FAILURES line).
  gl() { # name verdict-line [verdict-block-line...]
    local f="$d/gl-$1"; shift
    { printf '%s\n' 'gate object: 0123abcd  base: b  runner: 4 cpu' '--- full part e2e: FAILURES ---' '      red stages: s9' "$1"
      shift; printf '%s\n' "$@"; } > "$f"; }
  gl green '*** FULL GATE: GREEN (sweeps RAN) ***' '    gate object:     0123abcd, 4 parts in parallel'
  gl green-nosw '*** FULL GATE: GREEN — but the SWEEPS DID NOT RUN (sweeps STATUS=SKIPPED): the aarch64/' \
    '    riscv64/wasm backends were NOT exercised by the sweeps. Re-run with --force-sweeps before' '    landing any change that can reach a backend. ***'
  gl pr '*** FULL GATE: FAILURES ***' '    part a: --- full part a: FAILURES ---' '      red stages: s2'
  gl baseline '*** FULL GATE: FAILURES ***' '    part a: --- full part a: FAILURES ---' '      red stages: s2' '      moved stages: s2'
  gl oracle-owed '*** FULL GATE: FAILURES ***' '    part corpus: --- full part corpus: FAILURES ---' '      red stages: corpus-manifest'
  gl reseed-owed '*** FULL GATE: RESEED OWED (sweeps RAN) ***' '    Every part is green except FIXPOINT, which found seed != Stage1.'
  gl infra '*** FULL GATE: FAILURES ***' '    part sweeps: no log (the job did not run, was cancelled, or uploaded nothing)'
  printf '%s\n' 'gate object: 0123abcd' '--- full part e2e: GREEN ---' > "$d/gl-noverdict"
  ## with_line NAME CLASS: the same log as the aggregate writes it now, the class line after the verdict
  with_line() { awk -v c="$2" '{ print } /\*\*\*$/ && !done { print "*** FULL GATE CLASS: " c " ***"; done = 1 }' "$d/gl-$1" > "$d/gl-$1.new"; }
  ## class_rows CLASSIFIER -> one `name=got` per fixture, read with and without the class line
  class_rows() {
    local x c
    for x in green green-nosw pr baseline oracle-owed reseed-owed infra noverdict; do
      c="$(gate_log_class "$d/gl-$x" "$1")" || c="none"; printf '%s=%s ' "$x" "$c"
    done
    for x in green pr baseline oracle-owed reseed-owed infra; do
      with_line "$x" "$x"; c="$(gate_log_class "$d/gl-$x.new" "$1")" || c="none"; printf 'line-%s=%s ' "$x" "$c"
    done; }
  want_rows='green=green green-nosw=green pr=pr baseline=baseline oracle-owed=oracle-owed reseed-owed=reseed-owed infra=infra noverdict=infra line-green=green line-pr=pr line-baseline=baseline line-oracle-owed=oracle-owed line-reseed-owed=reseed-owed line-infra=infra '
  chk "gate classify: each class in, that class out; green is green, no verdict line is infra" "$(class_rows "$ROOT/scripts/full_parts.sh")" "$want_rows"
  with_line pr baseline; got="$(gate_log_class "$d/gl-pr.new")"
  chk "gate classify: the class line is read first" "$got" "baseline"
  ## plant: a classifier that treats green as infra (the #2105 symptom) turns the green rows red
  sed 's/if (v == "green") { print "green"; exit }/if (v == "green") { print "infra"; exit }/' "$ROOT/scripts/full_parts.sh" > "$d/planted.sh"
  got="$(class_rows "$d/planted.sh" | tr ' ' '\n' | grep -c '^green')"; got="$got:$(class_rows "$d/planted.sh" | tr ' ' '\n' | grep -cE '^green(-nosw)?=infra$')"
  chk "plant: a classifier reading green as infra is caught (both green rows read infra)" "$got" "2:2"
  printf 'exit 0\n' > "$d/mute.sh"; got="$(gate_log_class "$d/gl-green" "$d/mute.sh"; echo "rc=$?")"
  chk "plant: a classifier that answers nothing gives no class (never cached as infra)" "$got" "rc=1"
  printf 'echo bogus\n' > "$d/bogus.sh"; got="$(gate_log_class "$d/gl-green" "$d/bogus.sh"; echo "rc=$?")"
  chk "plant: a classifier that answers no known class gives no class" "$got" "rc=1"
  ## #2078: the pre-gate wall time
  got="$(printf '120\n300\n900\n' | pre_gate_wait)"
  chk "pre-gate: median and longest in minutes, the over-10-min counted" "$got" \
    "median 5.0 min, longest 15.0 min over 3 runs; 1 over 10 min"
  got="$(printf '60\n180\n' | pre_gate_wait)"
  chk "pre-gate: an even count is the mean of the middle two" "$got" \
    "median 2.0 min, longest 3.0 min over 2 runs; 0 over 10 min"
  got="$(printf '' | pre_gate_wait)"
  chk "pre-gate: no run is n/a, not zero" "$got" "n/a — no pre-gate run recorded in the window"
  got="$(printf '' | gate_tally)"
  chk "gate verdicts: no run counts nothing" "$got" "0 runs: green 0; red 0 (pr 0, baseline 0, oracle-owed 0, reseed-owed 0, infra 0); cancelled 0 (superseded by the same branch 0, other 0)"
  ## #2070 crit 5: the composition & thresholds verdict (deviations, pin, the sped-up parts' self-test,
  ## the ceiling/floor/src baselines). Each threshold planted loosened once; `verdict:rc` on one line.
  cv() { local o; o="$(composition_verdict "$@")"; printf '%s:%s' "$o" "$?"; }
  chk "crit5: all thresholds held is intact" "$(cv 31 1.15.0 40 '')" \
    "intact — sped-up parts self-test 40 checks pass, deviations 31 <= 2266, pin 1.15.0 on the tag, x86-legacy/targets/src baselines present:0"
  chk "crit5 plant: a loosened deviations ceiling is WEAKENED" "$(cv 3000 1.15.0 40 '')" "WEAKENED — deviations 3000 > 2266;:1"
  chk "crit5 plant: a removed pin is WEAKENED" "$(cv 31 '' 40 '')" "WEAKENED — no SPEC_REVISION pin;:1"
  chk "crit5 plant: a sped-up stage self-test not passing is WEAKENED" "$(cv 31 1.15.0 '' '')" "WEAKENED — the sped-up parts' self-test did not pass;:1"
  chk "crit5 plant: a dropped ceiling baseline is WEAKENED" "$(cv 31 1.15.0 40 ' scripts/ir_census.x86legacy.baseline')" "WEAKENED — missing baselines: scripts/ir_census.x86legacy.baseline;:1"
  chk "crit5 plant: an unreadable deviations count is WEAKENED" "$(cv x 1.15.0 40 '')" "WEAKENED — deviations unreadable;:1"
  ## Plant two different tables: #2070 names known-deviations.tsv, not the container matrix. The
  ## known table has 2314 rows and must be red even though the matrix has only 31. Mock the two
  ## external probes so this checks composition_intact itself without changing the checkout.
  awk 'BEGIN {
    print "# planted known deviations"
    for (i = 0; i < 2314; i++) printf "x86_64\ttest/planted-%d.al\trun/0\t#1\n", i
    print "# planted\tcomment\twith\tfields"
    print ""
    print "short\trow"
    print "x86_64\ttest/short.al\trun/0"
  }' > "$d/known-deviations.tsv"
  awk 'BEGIN {
    print "# planted container deviations"
    for (i = 0; i < 31; i++) printf "x86_64\tplanted-%d\tREFUSED\t#1\n", i
  }' > "$d/container-matrix.deviations.tsv"
  ci() {
    local o
    o="$(
      git() {
        case "$*" in
          "show refs/remotes/origin/main:scripts/known-deviations.tsv") cat "$d/known-deviations.tsv" ;;
          "show refs/remotes/origin/main:scripts/container-matrix.deviations.tsv") cat "$d/container-matrix.deviations.tsv" ;;
          "show refs/remotes/origin/main:src/spec_revision.al") printf '%s\n' 'pub SPEC_REVISION := "1.15.0"' ;;
          "cat-file -e refs/remotes/origin/main:scripts/"*) return 0 ;;
          *) return 1 ;;
        esac
      }
      bash() { printf '%s\n' 'full parts self-test: 40 checks, 0 failed'; }
      composition_intact
    )"
    printf '%s:%s' "$o" "$?"
  }
  chk "crit5 plant: the known-deviation table, not the container matrix, drives the ceiling" "$(ci)" \
    "WEAKENED — deviations 2314 > 2266;:1"
  rm -rf "$d"
  [ "$rc" = 0 ] && echo "metrics self-test: $n checks, 0 failed" || echo "metrics self-test: FAILED"
  return "$rc"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --days|--repo)
      [ $# -ge 2 ] || { echo "metrics.sh: $1 needs a value" >&2; exit 2; }
      case "$1" in --days) DAYS="$2" ;; *) REPO="$2" ;; esac
      shift 2 ;;
    --no-fetch) FETCH=0; shift ;;
    --list) LIST=1; shift ;;
    --self-test) self_test; exit $? ;;
    -h|--help) sed -n '2,/^set -u/p' "$ROOT/scripts/metrics.sh" | sed '$d'; exit 0 ;;
    *) echo "metrics.sh: unknown argument '$1' (try --help)" >&2; exit 2 ;;
  esac
done
case "$DAYS" in ''|*[!0-9]*|0) echo "metrics.sh: --days needs a positive integer" >&2; exit 2 ;; esac
for t in git gh jq awk; do
  command -v "$t" >/dev/null 2>&1 || { echo "metrics.sh: '$t' is not on PATH" >&2; exit 2; }
done

mkdir -p "$ROOT/target" && W="$(mktemp -d "$ROOT/target/metrics.XXXXXX")" || exit 2
trap 'rm -rf "$W"' EXIT

if [ "$FETCH" = 1 ]; then
  git fetch -q origin main || { echo "metrics.sh: git fetch origin main failed (use --no-fetch to report on the local ref)" >&2; exit 2; }
fi
MAIN="$(git rev-parse --short refs/remotes/origin/main)" || exit 2

## ---- issues ---------------------------------------------------------------------------------------
ISSUE_LIMIT=10000
gh issue list -R "$REPO" --state all -L "$ISSUE_LIMIT" \
  --json number,state,createdAt,closedAt,labels > "$W/issues.json" || { echo "metrics.sh: gh issue list failed" >&2; exit 2; }
n_all="$(jq length "$W/issues.json")"
[ "$n_all" -lt "$ISSUE_LIMIT" ] || { echo "metrics.sh: $n_all issues reached the list limit; the counts would be truncated" >&2; exit 2; }

q() { jq -r --argjson days "$DAYS" "(now - \$days * 86400) as \$cut | (now - 30 * 86400) as \$old | $1" "$W/issues.json"; }
open_n="$(q '[.[] | select(.state == "OPEN")] | length')"
opened_n="$(q '[.[] | select((.createdAt | fromdateiso8601) >= $cut)] | length')"
closed_n="$(q '[.[] | select(.closedAt != null and (.closedAt | fromdateiso8601) >= $cut)] | length')"
lab() { q "[.[] | select(.state == \"OPEN\" and any(.labels[]; .name == \"$1\"))] | length"; }
labold() { q "[.[] | select(.state == \"OPEN\" and any(.labels[]; .name == \"$1\") and (.createdAt | fromdateiso8601) < \$old)] | length"; }
wv_n="$(lab wrong-value)"; wv_old="$(labold wrong-value)"
p0_n="$(lab priority-0)"; p0_old="$(labold priority-0)"
fwv_n="$(lab fails-when-valid)"
week_from="$(jq -rn --argjson days "$DAYS" 'now - $days * 86400 | strftime("%Y-%m-%d %H:%M UTC")')"
today="$(jq -rn 'now | strftime("%Y-%m-%d %H:%M UTC")')"

## ---- landings and lead time ---------------------------------------------------------------------
git log --first-parent --since="$DAYS days ago" --format='%H %P' refs/remotes/origin/main > "$W/fp" || exit 2
land_n="$(wc -l < "$W/fp" | tr -d ' ')"
merge_n="$(awk 'NF > 2' "$W/fp" | wc -l | tr -d ' ')"
since_day="$(jq -rn --argjson days "$DAYS" '(now - $days * 86400) | strftime("%Y-%m-%d")')"
gh pr list -R "$REPO" --state merged --search "merged:>=$since_day" -L 1000 \
  --json number,createdAt,mergedAt,comments > "$W/prs.json" || { echo "metrics.sh: gh pr list failed" >&2; exit 2; }
jq -r --argjson days "$DAYS" '(now - $days * 86400) as $cut
  | .[] | select((.mergedAt | fromdateiso8601) >= $cut)
  | (.mergedAt | fromdateiso8601) - (.createdAt | fromdateiso8601)' "$W/prs.json" > "$W/lead"
pr_n="$(wc -l < "$W/lead" | tr -d ' ')"
lead_h="$(median_hours < "$W/lead")"
## Queue wait (#2070 criterion 2): from the last `queue-head:` line (the integrator's enqueue, written
## after review) posted before the merge, to the merge; only by an author queue.sh trusts
## (queue_marker_head: OWNER, MEMBER, COLLABORATOR). gh returns a PR's first 100 comments. A PR re-enqueued after a red or a conflict is
## measured from its last enqueue, so a hold or a stalled queue shows; the time before is lead time's.
jq -r --argjson days "$DAYS" '(now - $days * 86400) as $cut
  | .[] | select((.mergedAt | fromdateiso8601) >= $cut)
  | (.mergedAt | fromdateiso8601) as $m
  | ([.comments[]? | select(.authorAssociation == "OWNER" or .authorAssociation == "MEMBER" or .authorAssociation == "COLLABORATOR")
      | select(.body | test("(^|\n)queue-head: [0-9a-f]{40}"))
      | (.createdAt | fromdateiso8601) | select(. <= $m)] | max) as $q
  | "\(.number)\t\(if $q == null then "-" else ($m - $q) end)"' "$W/prs.json" > "$W/qwait"
queue_wait_line="$(queue_wait < "$W/qwait")"

## ---- correctness debt -----------------------------------------------------------------------------
if [ -f scripts/known-deviations.tsv ]; then
  dev_line="$(awk -F'\t' '!/^#/ && NF >= 4 { n[$1]++; t++ } END {
      printf "%d rows —", t; split("x86_64 aarch64 riscv64 wasm", b, " ")
      for (i = 1; i <= 4; i++) printf " %s %d", b[i], n[b[i]] + 0 }' scripts/known-deviations.tsv)"
  debt_label="known deviations (scripts/known-deviations.tsv)"
else
  x86_disagreements scripts/corpus.manifest "$ROOT" > "$W/x86"
  decl_n="$(wc -l < "$W/x86" | tr -d ' ')"
  dis_n="$(grep -c '^DISAGREE' "$W/x86")"
  unobs_n="$(grep -c '^unobserved' "$W/x86")"
  rows_n="$(awk -F'\t' '$1 == "x86_64"' scripts/corpus.manifest | wc -l | tr -d ' ')"
  dev_line="$dis_n of $decl_n fixtures that declare an outcome in their header ($rows_n x86_64 rows; $unobs_n declaring fixtures have no row)"
  debt_label="x86_64 rows ≠ header expectation"
fi

## ---- gate wall time ------------------------------------------------------------------------------
## The last ten completed (green or red) runs, and their median (#2070 criterion 2: median ≤ 45 min).
gate_line="$(gh run list -R "$REPO" --workflow gate.yml -L 60 \
    --json conclusion,status,startedAt,updatedAt 2>/dev/null |
  jq -r '[.[] | select(.status == "completed" and (.conclusion == "success" or .conclusion == "failure"))][:10]
    | map(((.updatedAt | fromdateiso8601) - (.startedAt | fromdateiso8601)) / 60 | round)
    | if length == 0 then "n/a — no completed hosted run"
      else (sort) as $s | ($s | length) as $n
        | (if $n % 2 == 1 then $s[($n - 1) / 2] else (($s[$n / 2 - 1] + $s[$n / 2]) / 2) end) as $med
        | "median \($med) min — \(map(tostring) | join(", ")) (last \(length) hosted gate.yml runs, newest first)" end')"
[ -n "$gate_line" ] || gate_line="n/a — gh run list failed"

## ---- landing tails (#2070 criterion 3) -------------------------------------------------------------
## "baselines follow" commits: first-parent commits of the window that land.sh/queue.sh publish beside a
## gated object (`chore(gates): baselines follow the landing of #N`, and its older spellings).
git log --first-parent --since="$DAYS days ago" --format='%s' refs/remotes/origin/main > "$W/fp_subj" || exit 2
follow_n="$(follow_count < "$W/fp_subj")"
## Open items labelled reseed-owed, and how long each has carried the label (from its timeline, the last
## time the label was added): the criterion is none older than one day.
## A failed list or a timeline that does not say when the label came is `n/a`, never a 0 (#2080 review).
reseed_line=""
if gh issue list -R "$REPO" --label reseed-owed --state open --json number -q '.[].number' > "$W/ro_n" 2>/dev/null &&
   gh pr list -R "$REPO" --label reseed-owed --state open --json number -q '.[].number' >> "$W/ro_n" 2>/dev/null; then
  : > "$W/ro_at"
  while read -r n; do
    [ -n "$n" ] || continue
    at="$(gh api "repos/$REPO/issues/$n/timeline" --paginate \
      -q '[.[] | select(.event == "labeled" and .label.name == "reseed-owed") | .created_at] | last // empty' 2>/dev/null | tail -n 1)"
    [ -n "$at" ] || { reseed_line="n/a — the timeline of #$n does not say when reseed-owed was added"; break; }
    printf '%s\t%s\n' "$n" "$at" >> "$W/ro_at"
  done < "$W/ro_n"
  [ -n "$reseed_line" ] || reseed_line="$(jq -R -r -s '[split("\n")[] | select(length > 0) | split("\t")
      | {n: .[0], h: ((now - (.[1] | fromdateiso8601)) / 3600 | floor)}]
    | "\(length) open, \([.[] | select(.h >= 24)] | length) older than 24 h"
      + (if length > 0 then " (" + (map("#\(.n) \(.h) h") | join(", ")) + ")" else "" end)' "$W/ro_at")"
fi
[ -n "$reseed_line" ] || reseed_line="n/a — gh failed"

## ---- gate verdicts by cause class (#2071) ----------------------------------------------------------
## Every gate.yml run created in the window. A finished green or red run is classified from its own
## `gate-<sha>` artifact by gate_log_class: the `*** FULL GATE CLASS:` line when the verdict carries one
## (every verdict since #2105, red ones since #2071), else `scripts/full_parts.sh --classify` over the
## verdict block. A run's class never changes, so it is cached by run id, under the hash of the classifier
## that read it (target/metrics-gate/<hash of scripts/full_parts.sh>/), and each run is downloaded once
## per classifier. Only one of the six classes is cached; anything else is read again next time.
GATE_RUN_LIMIT=500
if gh run list -R "$REPO" --workflow gate.yml -L "$GATE_RUN_LIMIT" \
     --json databaseId,headBranch,headSha,status,conclusion,createdAt > "$W/runs.json" 2>/dev/null; then
  ## newest first: when the list is full and its oldest run is still inside the window, runs are missing
  jq -e --argjson days "$DAYS" --argjson lim "$GATE_RUN_LIMIT" \
    'length < $lim or (.[-1].createdAt | fromdateiso8601) < (now - $days * 86400)' "$W/runs.json" > /dev/null ||
    echo "metrics.sh: $GATE_RUN_LIMIT gate.yml runs do not reach back over the window; the gate verdicts row undercounts" >&2
  GATE_CACHE="$ROOT/target/metrics-gate/$(git hash-object "$ROOT/scripts/full_parts.sh" | cut -c1-12)"
  mkdir -p "$GATE_CACHE"
  jq -r --argjson days "$DAYS" '(now - $days * 86400) as $cut
    | .[] | select((.createdAt | fromdateiso8601) >= $cut)
    | [.databaseId, .headBranch, .createdAt, .status, (.conclusion // ""), .headSha] | @tsv' "$W/runs.json" |
    while IFS=$'\t' read -r id br at st co sha; do
      cls=""
      if [ "$st" = completed ] && { [ "$co" = success ] || [ "$co" = failure ]; }; then
        cf="$GATE_CACHE/$id.class"
        cls="$(cat "$cf" 2>/dev/null)"
        ## a cache entry that is not a class (an empty answer cached before #2105) is read again
        case "$cls" in green|pr|baseline|oracle-owed|reseed-owed|infra) ;; *) cls="" ;; esac
        if [ -z "$cls" ]; then
          rm -rf "$W/dl"; mkdir -p "$W/dl"
          if gh run download "$id" -R "$REPO" -n "gate-$sha" -D "$W/dl" < /dev/null > /dev/null 2>&1 && [ -s "$W/dl/gate.log" ]; then
            if cls="$(gate_log_class "$W/dl/gate.log" < /dev/null)"; then printf '%s\n' "$cls" > "$cf"
            else
              ## never cached: a classifier that cannot answer is this script's fault, not the run's
              echo "metrics.sh: run $id: scripts/full_parts.sh gave no class for its gate.log; counted infra, not cached" >&2
              cls=infra
            fi
          else
            cls=infra   # no artifact: no verdict anyone can read. Not cached: the download may come back.
          fi
        fi
      fi
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$br" "$at" "$st" "$co" "$cls"
    done > "$W/gate_runs.tsv"
  verdicts_line="$(gate_tally < "$W/gate_runs.tsv")"
  crit1_cancel_line="$(gate_tally crit1 < "$W/gate_runs.tsv")"
  runs_n="$(wc -l < "$W/gate_runs.tsv" | tr -d ' ')"
  if [ "$pr_n" -gt 0 ]; then
    per_landing_line="$(awk -v r="$runs_n" -v p="$pr_n" 'BEGIN { printf "%.1f (%d gate.yml runs created in the window / %d PRs merged)", r / p, r, p }')"
  else
    per_landing_line="n/a — no PR merged in the window ($runs_n gate.yml runs)"
  fi
else
  verdicts_line="n/a — gh run list failed"
  crit1_cancel_line="n/a — gh run list failed"
  per_landing_line="n/a — gh run list failed"
fi

## ---- container matrix (#1124) and pilots (#1125) ---------------------------------------------------
## These two rows used to be hardcoded `n/a — no matrix report on main yet` / `no pilot exists on main
## yet`, written before either landed. Both HAVE landed: the matrix runs inside the full gate and its
## deviations table is committed, and `pilots/` holds four packages. A report that keeps saying a met
## exit criterion has not started is worse than no row — it is the number the milestone is read from.
## The per-cell verdict (cells/OK/WRONG/TRAP/REFUSED) is printed by the full gate into a log that is
## not committed, and this script must not build anything to get it; so the row states what IS committed
## on main and names where the verdict is printed.
cm_file="scripts/container-matrix.deviations.tsv"
if git cat-file -e "refs/remotes/origin/main:$cm_file" 2>/dev/null; then
  cm_rows="$(git show "refs/remotes/origin/main:$cm_file" | grep -vc '^#')"
  cm_wrong="$(git show "refs/remotes/origin/main:$cm_file" | grep -v '^#' | awk -F'\t' '$1 == "x86_64" && $3 ~ /^WRONG/' | wc -l | tr -d ' ')"
  cm_refused="$(git show "refs/remotes/origin/main:$cm_file" | grep -v '^#' | awk -F'\t' '$3 == "REFUSED"' | wc -l | tr -d ' ')"
  cm_issues="$(git show "refs/remotes/origin/main:$cm_file" | grep -v '^#' | awk -F'\t' '{print $4}' | sort | uniq -c | sort -rn | awk '{printf "%s(%s) ", $2, $1}')"
  cm_line="$cm_wrong x86_64 WRONG held by $cm_rows committed deviation rows ($cm_refused REFUSED, over ${cm_issues% }); the per-cell verdict is printed by the full gate as \`container matrix: cells=… WRONG=…\` and is not committed"
else
  cm_line="n/a — $cm_file is not on main (#1124)"
fi
pl_pkgs="$(git ls-tree --name-only refs/remotes/origin/main pilots/ 2>/dev/null | tr '\n' ' ')"
pl_n="$(git ls-tree --name-only refs/remotes/origin/main pilots/ 2>/dev/null | grep -c '/')"
if [ "$pl_n" -gt 0 ]; then
  pl_line="$pl_n packages on main (${pl_pkgs% }); the verdict is printed by the full gate as \`pilots: libraries=… failed=…\` and is not committed"
else
  pl_line="n/a — no pilot exists on main yet (#1125)"
fi

## ---- seed promotion cadence (#1129) ------------------------------------------------------------------
## scripts/promote.sh owns the decision; this report is what asks it every week. The owed count comes from
## the issue list above and the last promotion from origin/main, so the answer is about main, not this tree.
seed_last="$(git log -1 --format=%cs refs/remotes/origin/main -- seed/alatyr)"
# `lab` counts ISSUES. A reseed can also be owed by a PR — one whose fix changes code the compiler
# itself contains, so the frozen seed no longer reproduces it — and #1290 carries `reseed-owed` exactly
# that way. Counting issues only, the cadence answered "not due" while a landing-ready PR owed it.
seed_owed_issue="$(lab reseed-owed)"
seed_owed_pr="$(gh pr list -R "$REPO" --label reseed-owed --state open --json number 2>/dev/null | jq 'length' 2>/dev/null)"
[ -n "$seed_owed_pr" ] || seed_owed_pr=0
seed_line="$(bash scripts/promote.sh due --owed "$((seed_owed_issue + seed_owed_pr))" --last "$seed_last")"
seed_rc=$?
[ "$seed_owed_pr" -gt 0 ] && seed_line="$seed_line — $seed_owed_pr open PR(s) labelled reseed-owed ($(gh pr list -R "$REPO" --label reseed-owed --state open --json number -q '.[].number' 2>/dev/null | sed 's/^/#/' | tr '\n' ' '))"
seed_line="${seed_line#"${seed_line%%[! ]*}"}"
case $seed_rc in 0) seed_line="**due** — $seed_line (\`scripts/promote.sh prepare\`)" ;; 1) ;; *) seed_line="n/a — $seed_line" ;; esac

## ---- pre-gate wall time (#2078) ---------------------------------------------------------------------
## scripts/pre_gate.sh appends one row per run to `<git common dir>/alatyr-pre-gate/runs.tsv`
## (ALATYR_PRE_GATE_STATE overrides the directory), read here by column number as that script promises:
## field 1 the UTC date, field 4 the wall seconds, field 6 the stages that ran (`none` = a warm-up that
## built nothing and timed nothing, not an answer). The file is written on the box that runs pre-gate
## (omen) and is never committed; off that box, or before any run, it is absent and the row says so —
## never a false 0. The window is the same $since_day as everything else (the date sorts as a string).
pg_tsv="${ALATYR_PRE_GATE_STATE:-$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/alatyr-pre-gate}/runs.tsv"
if [ -s "$pg_tsv" ]; then
  pre_gate_line="$(awk -F'\t' -v cut="$since_day" '!/^#/ && $1 >= cut && $6 != "none" { print $4 }' "$pg_tsv" | pre_gate_wait)"
else
  pre_gate_line="n/a — no pre-gate runs recorded in $pg_tsv (#2078); pre_gate.sh writes it on the box it runs on (omen)"
fi

## ---- full gate composition & thresholds (#2070 crit 5) ----------------------------------------------
composition_line="$(composition_intact)"

## ---- the block --------------------------------------------------------------------------------------
cat <<EOF
### Metrics — $today (window: $DAYS days, since $week_from; origin/main $MAIN)

| | |
|---|---|
| open issues | $open_n (opened $opened_n, closed $closed_n in the window) |
| open \`wrong-value\` | $wv_n ($wv_old older than 30 days) |
| open \`priority-0\` | $p0_n ($p0_old older than 30 days) |
| open \`fails-when-valid\` | $fwv_n |
| landings on main (first-parent) | $land_n commits, $merge_n of them merges |
| PRs merged / median lead time | $pr_n / $lead_h h (opened → merged) |
| $debt_label | $dev_line |
| full gate composition & thresholds (crit 5) | $composition_line |
| container matrix \`WRONG\` cells | $cm_line |
| pilots on main | $pl_line |
| full-gate wall time, hosted | $gate_line |
| full-gate wall time, omen | n/a — omen runs are not recorded anywhere this script can read |
| gate verdicts, hosted (gate.yml, window) | $verdicts_line |
| cancelled for criterion 1, hosted (≤ 10 %) | $crit1_cancel_line |
| gate verdicts, omen queue | n/a — omen runs are not recorded anywhere this script can read |
| gate runs per landing | $per_landing_line |
| pre-gate wall time (omen) | $pre_gate_line |
| queue wait, last enqueue → landed | $queue_wait_line |
| "baselines follow" commits (first-parent) | $follow_n |
| open \`reseed-owed\` items | $reseed_line |
| seed promotion (last $seed_last) | $seed_line |

<sub>Produced by \`scripts/metrics.sh --days $DAYS\`; every number above comes from a command in that script.</sub>
EOF

if [ "$LIST" = 1 ] && [ -f "$W/x86" ]; then
  echo
  echo "x86_64 rows that disagree with the fixture header (declared vs observed phase/exit):"
  awk -F'\t' '$1 != "agree" { printf "  %-10s %s  declared %s, observed %s\n", $1, $2, $3, $4 }' "$W/x86"
fi

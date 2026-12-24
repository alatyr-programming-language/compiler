#!/usr/bin/env bash
# scripts/ir_census.sh — how much of the tree goes through the shared IR, why the rest does not, and
# whether the IR verifier accepts every function the builder builds (`docs/ir.md` §5, §7.1 rule 6;
# #683, `docs/ir-slice-1.md` §5.2).
#
# ## What it counts
#
# Every function the IR builder is handed, in three sets:
#
#   corpus   the functions DEFINED by each tracked `test/*.al` program (the manifest's `source_glob`; git's
#            `*` crosses `/`, so package fixtures count too), one `alatyr ir <file>` per program — the
#            twins' front half (ambient `lib/` closure, reachability prune), so exactly the functions a
#            twin emitter would see. A reject fixture that `check` refuses reaches no builder and is
#            counted as `refused-by-check`, not as a function.
#   lib/     every function of every `lib/**/*.al` module, one `alatyr ir --modules` over the whole
#            library (no prune: a library function counts whether or not a program reaches it).
#   src/     every function of the compiler's own modules (`src/**/*.al`), the same way.
#
# Each function's report line is one of
#   fn <module>::<name> Built                                    (then its verified IR, indented)
#   fn <module>::<name> NotYet(<construct>, <file>:<line>:<col>)  outside slice 1's subset
#   fn <module>::<name> NotYet(sema-gap <class>: <construct>, …)  sema left a value the builder needs
#                                                                 untyped (owner decision D6: counted,
#                                                                 never defaulted)
#   fn <module>::<name> VerifyFailed(<rule> at inst <n>)         the verifier refused a built function
# For each set the census prints the functions, how many were built, the NotYet split into "outside the
# subset" and "sema gaps", and the verifier refusals; then both kinds of reason, ranked. The builder is
# target-independent and no selector consumes a built function before slice 1c, so there is one "built"
# column; the per-target columns arrive with the selectors.
#
# A corpus program's functions are the lines whose module is the program's own (its file stem); the
# library functions the program pulled in are attributed to `lib/` by the separate library walk, so no
# function is counted twice.
#
# ## The verifier gate (`--gate`)
#
# Without `--gate` the census is REPORTING ONLY: its exit status says only whether it could take the
# census. With `--gate` it is the full gate's IR stage: it fails when the verifier refused ANY built
# function in any set (a `VerifyFailed` line, or the verb's internal-error exit 70), or when any
# `alatyr ir` run crashed, timed out or printed no summary. A verifier refusal is a located internal
# error (`docs/ir.md` §5), so it must stop the gate rather than become a census number.
#
# `--self-test` proves the decision is live without a compiler: it feeds the analysis planted report
# directories — a clean one that must pass, and one per failure class that must fail by name.
#
# ## Per-backend coverage (`--targets`)
#
# The table above answers a TARGET-INDEPENDENT question — what the builder builds — and says so: "the
# per-target columns arrive with the selectors". The selectors arrived with slice 1c (`src/<be>/isel.al`,
# hooked into each emitter's decl loop), and the columns never did. Until they do, "all four backends
# lower from the shared IR" (`docs/ir.md` §6, criterion 2 of the strict-compiler goal) is a claim no
# number backs, and the twins' private copies of each decision (`docs/ir.md` §2.4) have no census that
# could ever ALLOW their deletion — §7.2 deletes them "when the census allows", and there was nothing to
# allow.
#
# So `--targets` emits every corpus program through each backend's own verb and counts the marker each
# selector writes when it takes a function from the IR — one per selected function, in that backend's
# comment syntax, and written by that backend's selector alone (`src/<be>/isel.al`, wasm's living at
# `src/wat/isel.al` because its verb is `wat`):
#
#   x86_64   `alatyr x86-ir <f>`    `# ir: selected from the shared IR`
#   aarch64  `alatyr aarch64 <f>`    `// ir: selected from the shared IR`
#   riscv64  `alatyr riscv64 <f>`    `# ir: selected from the shared IR`
#   wasm     `alatyr wat <f>`        `(; ir: selected from the shared IR ;)`
#
# The count is per BACKEND, not derived from the builder: a selector can refuse an op the builder built,
# and wasm's frame model differs from the twins' register model, so its coverage is its own number.
# Emitting only — no assemble, no run — so this costs seconds and needs no cross toolchain.
#
# The numbers are held by a ratchet (`scripts/ir_census.targets.baseline`): each backend's selected
# function count may not SHRINK. A slice that lowers coverage is a regression to explain, not a pass;
# and when a backend's count reaches the builder's `built`, that backend is fully on the IR and §7.2
# may delete its private copies. A backend at ZERO is printed as such and fails the gate: a selector
# that selects nothing is not "lowering from the shared IR", whatever its file weighs.
#
# ## The builder's coverage of the compiler (`scripts/ir_census.src.baseline`)
#
# The per-backend ratchet holds the corpus; the src/ and lib/ "built" columns are held by a second one:
# under `--gate` each may not fall below its floor (`src=N`, `lib=N`), with the same issue-citing ack for
# an honest correction; growth passes with a NOTE, and the integrator raises the floor when landing. The
# gate line prints `src=<built>/<functions>=<P>%` (and `lib=`), so every gate log shows the progress
# toward the milestone stated in that ratio. See `src_ratchet` below.
#
# ## What x86_64 still emits through the legacy emitter (`scripts/ir_census.x86legacy.baseline`, #1993)
#
# `--targets` also counts, per set and per cause, the function definitions x86_64 emits through `emit_fn`
# rather than the IR selector: generic instance bodies, `@test` bodies, unchecked instances, the entry,
# and the functions the builder or the selector declined (`x86_walks` below). The table carries generic
# coverage by instance, and under `--gate` each set's legacy count is held by a CEILING: it may only
# fall. Epic #1992 deletes `emit_fn` when all of them reach 0. The count is observation only: no emitted
# byte depends on the census channel (fd 96). The number of corpus programs x86_64 refuses is held the
# same way (`refused`), so a program that stops emitting cannot pass for one whose functions moved to
# the IR (#2013). A program whose `## expect:` states that refusal is counted apart, as the reported-only
# `refused-expected` (#2072): refusing an ill-formed program is its correct verdict, not a lost program.
# The self-build and the test walk run in the background, beside the corpus passes.
#
# ## Usage
#
#   scripts/ir_census.sh [--gate] [--targets] [--jobs N] [--reasons N] [--quiet]
#   scripts/ir_census.sh --self-test
#     --gate       fail on any verifier refusal or failed run (the full gate's IR stage), or on src/ or
#                  lib/ builder coverage below its baseline; implies --targets, so the gate line carries
#                  the per-backend coverage it holds
#     --targets    measure per-BACKEND selection — how many functions each of the four emitters takes
#                  from the shared IR (see "Per-backend coverage" above)
#     --ratchet-write  write both baselines (per-backend, and src/ + lib/ built) from this run (a
#                  deliberate, reviewable act)
#     --jobs N     parallel `alatyr ir` invocations over the corpus (default 8)
#     --reasons N  how many ranked reasons to print per set and kind (default 12; 0 = all)
#     --quiet      print only the summary table
#
# The compiler is `$ALATYR` if set, else this checkout's `target/debug/alatyr`.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2
# `expect_scan`: what a fixture states (#1126), read to tell an expected refusal from a lost program (#2072).
. "$ROOT/scripts/fixture_oracle.sh"
AL="${ALATYR:-$ROOT/target/debug/alatyr}"
JOBS=8
NREASONS=12
QUIET=0
GATE=0
TARGETS=0
RATCHET_WRITE=0
SELFTEST=0
PART=all
BASELINE="$ROOT/scripts/ir_census.targets.baseline"
SRC_BASELINE="$ROOT/scripts/ir_census.src.baseline"
X86_BASELINE="$ROOT/scripts/ir_census.x86legacy.baseline"
while [ $# -gt 0 ]; do
  case "$1" in
    --gate) GATE=1; TARGETS=1; shift ;;
    --targets) TARGETS=1; shift ;;
    --ratchet-write) RATCHET_WRITE=1; TARGETS=1; shift ;;
    --self-test) SELFTEST=1; shift ;;
    --jobs) JOBS="$2"; shift 2 ;;
    --reasons) NREASONS="$2"; shift 2 ;;
    --quiet) QUIET=1; shift ;;
    --part) PART="${2:-}"; shift 2 || shift ;;
    *) echo "usage: $0 [--gate] [--targets] [--part verify|targets] [--jobs N] [--reasons N] [--quiet] | --self-test" >&2; exit 2 ;;
  esac
done
# --part: one slice of the census, for a gate part of its own (#2073 step 3). The two slices partition
# the work and the checks, and `all` (the default) is their union in one process:
#   verify   the builder and verifier over the corpus, lib/ and src/, and the src/lib floors
#   targets  the four backends' selections and their floors, and x86_64's emission census (self-build
#            and test walk) and its ceilings
# A slice reads the same baselines; `--ratchet-write` writes all three, so it needs `all`.
census_part_bes() {
  case "$1" in
    all|targets) printf 'x86_64 aarch64 riscv64 wasm' ;;
    verify) printf '' ;;
    *) return 1 ;;
  esac
}
CENSUS_BES="$(census_part_bes "$PART")" ||
  { echo "ir_census: --part '$PART' is neither verify nor targets (nor all)" >&2; exit 2; }
census_measures() { case " $CENSUS_BES " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
census_verifies() { case "$PART" in all|verify) return 0 ;; *) return 1 ;; esac; }
[ "$PART" = targets ] && TARGETS=1
[ "$RATCHET_WRITE" = 1 ] && [ "$PART" != all ] &&
  { echo "ir_census: --ratchet-write writes every baseline, so it takes the whole census, not --part $PART" >&2; exit 2; }
ulimit -c 0

# A report line's verdict, and its reason (the construct, after an optional `sema-gap <class>: `).
outside() { sed -nE 's/^[^ ]+	fn [^ ]+ NotYet\(([^,]*), .*/\1/p' "$1" | grep -v '^sema-gap ' || true; }
gaps() { sed -nE 's/^[^ ]+	fn [^ ]+ NotYet\((sema-gap [^,]*), .*/\1/p' "$1" || true; }
count_re() { grep -cE "$2" "$1" || true; }
ranked() {
  if [ "$NREASONS" = 0 ]; then sort | uniq -c | sort -k1,1nr -k2; else sort | uniq -c | sort -k1,1nr -k2 | head -n "$NREASONS"; fi
}

# ---- per-backend selection (`--targets`) -------------------------------------------------------------
# The verb each backend is emitted through, and the marker its selector writes once per function it
# takes from the shared IR. `src/<be>/isel.al` is the ONLY writer of its marker — `grep -n 'ir:
# selected' src/` shows exactly four lines, one per selector — so counting the marker counts selections
# and nothing else. Note `wasm` is emitted through the verb named `wat`.
sel_verb() { case "$1" in x86_64) printf 'x86-ir' ;; wasm) printf 'wat' ;; *) printf '%s' "$1" ;; esac; }
sel_marker() {
  case "$1" in
    aarch64) printf '// ir: selected from the shared IR' ;;
    wasm)    printf '(; ir: selected from the shared IR ;)' ;;
    *)       printf '# ir: selected from the shared IR' ;;
  esac
}

# count_selected <marker> <file> — how many times the marker appears (0 when the file is empty).
count_selected() { grep -cF -- "$1" "$2" 2>/dev/null || true; }

# targets <corpus-list> — emit every program through each backend's verb and count its selections.
# Writes `targets.txt`: `backend\tprograms\twith-IR\tfunctions\trefused`. Emitting only: no assemble,
# no run, so this needs no cross toolchain and costs seconds.
targets() {
  local CL="$1" be verb mk key
  : > "$W/targets.txt"
  for be in $CENSUS_BES; do
    : > "$W/sel.$be.list"
    while read -r f; do printf '%s\t%s\n' "$be" "$f" >> "$W/sel.$be.list"; done < "$CL"
    export -f one_sel sel_marker sel_verb count_selected
    xargs -P "$JOBS" -I{} bash -c 'one_sel "$@"' _ {} < "$W/sel.$be.list"
    phase "targets-$be"
    local nprogs=0 nwith=0 nfns=0 nref=0
    # One file per program (the `one()` pattern), never a shared append: 12 workers writing one file
    # would interleave.
    while read -r f; do
      key=$(printf '%s' "$f" | tr '/' '_')
      n=0; rc=missing
      if [ -f "$W/s.$be.$key.n" ]; then read -r n rc < "$W/s.$be.$key.n"; else rc=noout; fi
      nprogs=$((nprogs + 1))
      [ "$rc" = 0 ] || nref=$((nref + 1))
      if [ "${n:-0}" -gt 0 ]; then nwith=$((nwith + 1)); nfns=$((nfns + n)); fi
    done < "$CL"
    printf '%s\t%s\t%s\t%s\t%s\n' "$be" "$nprogs" "$nwith" "$nfns" "$nref" >> "$W/targets.txt"
  done
}

# one_sel <backend>TAB<file> — emit one program, record how many markers its text carries. xargs
# hands the whole line as ONE argument, so it is split here, not by the caller.
one_sel() {
  local line="$1" be f verb key out n rc
  be="${line%%	*}"; f="${line#*	}"
  verb=$(sel_verb "$be")
  key=$(printf '%s' "$f" | tr '/' '_')
  if [ "$be" = x86_64 ]; then
    # #1993: the same emission also writes one row per function definition on fd 96 (`ir::x86fn_emit`).
    timeout 60 "$AL" "$verb" "$f" > "$W/s.$be.$key.out" 2>"$W/s.$be.$key.err" 96>"$W/s.$be.$key.x86fn" < /dev/null
  else
    timeout 60 "$AL" "$verb" "$f" > "$W/s.$be.$key.out" 2>"$W/s.$be.$key.err" < /dev/null
  fi
  rc=$?
  n=$(count_selected "$(sel_marker "$be")" "$W/s.$be.$key.out")
  printf '%s %s\n' "${n:-0}" "$rc" > "$W/s.$be.$key.n"
}

# targets_report — print the per-backend table; 0 when every backend selects something.
targets_report() {
  echo "ir coverage per backend: functions each emitter takes from the shared IR (docs/ir.md §6)"
  printf '  %-9s %9s %8s %10s %9s\n' backend programs "with-IR" functions refused
  local be nprogs nwith nfns nref bad=0
  while IFS=$'\t' read -r be nprogs nwith nfns nref; do
    printf '  %-9s %9s %8s %10s %9s\n' "$be" "$nprogs" "$nwith" "$nfns" "$nref"
    [ "$nfns" -gt 0 ] || bad=$((bad + 1))
  done < "$W/targets.txt"
  echo "  (a selector refuses an op the builder built by returning false and rolling its StrBuf back, so"
  echo "   a backend count is its own; the refused column counts programs the verb would not emit at all.)"
  return $bad
}

# targets_ratchet <baseline> — each backend's function count may not SHRINK. 0 held, 1 GREW-DOWN,
# 2 the baseline is unusable. The baseline MUST name all four backends: one missing from it is a
# backend the ratchet does not hold, and it could fall to one selected function unseen — which is the
# hole this whole mode exists to close. Lines are validated, never filtered out: a line that does not
# parse is the baseline being broken, not a line to skip.
#
# ## An acknowledged decrease: `## <backend>-coverage-ok: #<issue> — <reason>`
# A count can fall for two opposite reasons, and the ratchet must tell them apart or it enforces the
# wrong one:
#   REGRESSION   a function the backend used to select from the IR now falls back to the private
#                emitter. Nothing excuses this; it fails, exactly as it always has.
#   CORRECTION   the baseline was inflated: some of those functions were being MIS-lowered, and the
#                selector now refuses them because the spec says so. The number was never honest, and
#                refusing to record the correction would keep the compiler in violation of the spec
#                just to hold a figure up (#1084 is exactly this: five x86_64 functions were counted
#                while the selector emitted a `call` for an `@inline` callee, which §3.5 forbids).
# The second is recorded, never hidden: the ack names the backend, cites the issue that establishes
# the violation, and says what restores the coverage. It prints on every run that uses it, so it
# cannot go quiet, and an ack with no citation is refused — a bare "trust me" is not a reason. Same
# discipline as the strict forms' `## <rule>-ok: <reason>` markers, moved from the source to the
# baseline.
targets_ratchet() {
  local f="$1"
  [ -s "$f" ] || { echo "ir targets ratchet: NO baseline at $f — write it with:" \
    ; echo "  scripts/ir_census.sh --targets --ratchet-write" >&2; return 2; }
  local be want have rc=0 seen="" ack="" short
  while read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
      \#\#[[:space:]]*[a-z0-9_]*-coverage-ok:*)
        ## Validated here, printed where it is used (below): an ack that excuses nothing must not
        ## print as though it did, and a malformed one must fail at parse time, not silently pass.
        be="${line#\#\# }"; be="${be%%-coverage-ok:*}"
        case "$be" in x86_64|aarch64|riscv64|wasm) ;; *) echo "ir targets ratchet: ack names no known backend: '$line'" >&2; return 2 ;; esac
        ack="${line#*-coverage-ok:}"; ack="$(printf '%s' "$ack" | sed 's/^ *//')"
        case "$ack" in *'#'[0-9]*) ;; *) echo "ir targets ratchet: the $be ack cites no issue — a reason must name one (#1084)" >&2; return 2 ;; esac
        continue ;;
      *=*) ;; *) echo "ir targets ratchet: malformed baseline line '$line'" >&2; return 2 ;;
    esac
    be="${line%%=*}"; want="${line#*=}"
    case "$want" in ''|*[!0-9]*) echo "ir targets ratchet: malformed baseline line '$line'" >&2; return 2 ;; esac
    case "$be" in x86_64|aarch64|riscv64|wasm) ;; *) echo "ir targets ratchet: unknown backend '$be' in baseline" >&2; return 2 ;; esac
    seen="$seen $be"
    have=$(awk -F'\t' -v b="$be" '$1 == b {print $4}' "$W/targets.txt")
    [ -n "$have" ] || { echo "ir targets ratchet: no measurement for $be" >&2; return 2; }
    if [ "$have" -lt "$want" ]; then
      ack="$(awk -v b="$be" '$0 ~ "^## "b"-coverage-ok:" {sub("^## [^-]*-coverage-ok:[[:space:]]*",""); print; exit}' "$f")"
      if [ -n "$ack" ]; then
        short=$((want - have))
        echo "ir targets ratchet: $be is $short BELOW the baseline $want -> $have, ACKNOWLEDGED."
        echo "  ack: $ack"
        echo "  The ack is in the baseline and repeated here so it cannot go quiet. The shortfall is a"
        echo "  debt, not a new floor: docs/ir.md §7.2 closes when this returns to $want, or the"
        echo "  baseline is lowered by $short in its own reviewed commit."
        continue
      fi
      echo "ir targets ratchet: FAIL — $be selected FEWER functions from the IR than the baseline: $want -> $have"
      echo "  A backend losing IR coverage is a regression to explain, not a pass (docs/ir.md §7.2)."
      echo "  If the baseline was inflated — those functions were mis-lowered and the selector now refuses"
      echo "  them per the spec — RECORD that, do not hide it. Add to this baseline:"
      echo "    ## $be-coverage-ok: #<issue> — <what was wrong, and what restores the coverage>"
      rc=1
    elif [ "$have" -gt "$want" ]; then
      echo "ir targets ratchet: $be GREW its IR coverage $want -> $have; raise the floor when landing."
    fi
  done < "$f"
  for be in x86_64 aarch64 riscv64 wasm; do
    case " $seen " in *" $be "*) ;; *) echo "ir targets ratchet: baseline names no $be — that backend is unheld" >&2; return 2 ;; esac
    ## A stale ack is a lie by omission: it says this backend is below its baseline when it is not,
    ## which means the coverage came back and nobody removed the excuse. Warn, do not fail — the
    ## number is right, the comment is out of date, and a gate that fails on a stale comment teaches
    ## people to delete comments rather than check them.
    ack=no; grep -q "^## $be-coverage-ok:" "$f" && ack=yes
    [ "$ack" = yes ] || continue
    have=$(awk -F'\t' -v b="$be" '$1 == b {print $4}' "$W/targets.txt")
    want="$(awk -F= -v b="$be" '$1 == b {print $2; exit}' "$f")"
    [ -n "$have" ] && [ -n "$want" ] && [ "$have" -ge "$want" ] &&
      echo "  NOTE: $be carries a coverage ack but is AT or ABOVE the baseline ($want -> $have); remove the stale line."
  done
  return $rc
}

# ---- the builder's own coverage of src/ and lib/ (`scripts/ir_census.src.baseline`) ------------------
# The targets ratchet above holds what each BACKEND selects from the corpus. Nothing held what the
# BUILDER builds of the compiler itself, and that is the number the shared-IR milestone is stated in
# ("the IR builds at least half of src/"): a slice could lose src/ functions to NotYet and the gate
# would stay green. This ratchet holds it, per set, with the same discipline as the targets ratchet:
#
#   src=<built>     the src/ functions the builder builds; it may not fall below this
#   lib=<built>     the same for lib/
#   ## <set>-coverage-ok: #<issue> — <reason>   an acknowledged CORRECTION (see targets_ratchet)
#
# Both sets must be named; a malformed line, an unknown set, or an ack citing no issue is rc 2. Below
# the floor without an ack is rc 1. ABOVE the floor passes with a note: an IR slice that grows coverage
# is not blocked, and the integrator raises the floor in the landing (`--ratchet-write`).
#
# set_built <set> / set_fns <set> — the counts analyse() wrote to `$W/<set>.fns`.
set_built() { count_re "$W/$1.fns" '	fn [^ ]+ Built$'; }
set_fns() { wc -l < "$W/$1.fns" | tr -d ' '; }
# ratio <built> <functions> — `built/functions=P%`, one decimal; a set of zero functions is 0.0%.
ratio() { awk -v b="$1" -v f="$2" 'BEGIN { printf "%d/%d=%.1f%%", b, f, (f > 0 ? 100 * b / f : 0) }'; }

src_ratchet() {
  local f="$1" line key want have rc=0 seen="" ack short
  [ -s "$f" ] || { echo "ir src ratchet: NO baseline at $f — write it with:" \
    ; echo "  scripts/ir_census.sh --targets --ratchet-write" >&2; return 2; }
  while read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
      \#\#[[:space:]]*[a-z]*-coverage-ok:*)
        key="${line#\#\# }"; key="${key%%-coverage-ok:*}"
        case "$key" in src|lib) ;; *) echo "ir src ratchet: ack names no known set: '$line'" >&2; return 2 ;; esac
        ack="${line#*-coverage-ok:}"
        case "$ack" in *'#'[0-9]*) ;; *) echo "ir src ratchet: the $key ack cites no issue — a reason must name one" >&2; return 2 ;; esac
        continue ;;
      *=*) ;; *) echo "ir src ratchet: malformed baseline line '$line'" >&2; return 2 ;;
    esac
    key="${line%%=*}"; want="${line#*=}"
    case "$want" in ''|*[!0-9]*) echo "ir src ratchet: malformed baseline line '$line'" >&2; return 2 ;; esac
    case "$key" in src|lib) ;; *) echo "ir src ratchet: unknown set '$key' in baseline" >&2; return 2 ;; esac
    case " $seen " in *" $key "*) echo "ir src ratchet: $key named twice in baseline" >&2; return 2 ;; esac
    seen="$seen $key"
  done < "$f"
  for key in src lib; do
    case " $seen " in *" $key "*) ;; *) echo "ir src ratchet: baseline names no $key — that set is unheld" >&2; return 2 ;; esac
  done
  for key in src lib; do
    want="$(awk -F= -v k="$key" '$1 == k {print $2; exit}' "$f")"
    have="$(set_built "$key")"
    ack="$(awk -v k="$key" '$0 ~ "^## "k"-coverage-ok:" {sub("^## [^-]*-coverage-ok:[[:space:]]*",""); print; exit}' "$f")"
    if [ "$have" -lt "$want" ]; then
      short=$((want - have))
      if [ -n "$ack" ]; then
        echo "ir src ratchet: $key/ is $short BELOW the baseline $want -> $have, ACKNOWLEDGED."
        echo "  ack: $ack"
        echo "  The shortfall is a debt, not a new floor: it closes when $key/ returns to $want, or the"
        echo "  baseline is lowered by $short in its own reviewed commit."
        continue
      fi
      echo "ir src ratchet: FAIL — the IR builder builds FEWER $key/ functions than the baseline: $want -> $have"
      echo "  Losing builder coverage of the compiler is a regression to explain, not a pass."
      echo "  If the baseline was inflated — those functions were built wrongly and the builder now refuses"
      echo "  them per the spec — RECORD that, do not hide it. Add to scripts/ir_census.src.baseline:"
      echo "    ## $key-coverage-ok: #<issue> — <what was wrong, and what restores the coverage>"
      rc=1
    else
      if [ "$have" -gt "$want" ]; then
        echo "ir src ratchet: NOTE — $key/ GREW its builder coverage $want -> $have; raise the floor when landing."
      fi
      [ -z "$ack" ] || echo "  NOTE: $key carries a coverage ack but is AT or ABOVE the baseline ($want -> $have); remove the stale line."
    fi
  done
  return $rc
}

# ---- what x86_64 still emits through the legacy emitter (#1993, epic #1992 criterion 2) ---------------
# The builder census above counts declarations; the targets count counts IR selections. Neither counts
# what x86_64 emits through `emit_fn`: a generic INSTANCE body (the builder refuses `CGeneric`, so the
# census sees the template once and its instances never), a `@test` body, an unchecked instance, and a
# function the builder or the selector declined. The compiler writes one row per function DEFINITION it
# emits, on fd 96 (`ir::x86fn_emit`, `src/lower/isel.al` `X86Emit`; inert unless the harness opens it):
#   #x86fn <path> <cause> <file>:<line>:<col> <module>::<name>[<T1>;<T2>;<T3>]
#   #x86fn-end rows=<n> lost=<n> legacy=<n>
# `legacy` is counted inside `emit_fn` itself (#2013), so it must equal the walk's `legacy` rows: a caller
# that writes no row (an alias, a second call on a line, a caller in another module) breaks the walk.
# Three walks open it: the x86_64 corpus emission of `--targets` (each program, and the lib/ functions
# it reaches), the self-build (`alatyr build package.al` into a scratch target dir: src/ and the lib/ it
# reaches), and `alatyr test` over every tracked source that declares a `@test` (the only walk that emits
# test bodies). A row's set is its file: `src/` (or the root `package.al`), `lib/`, `test/` (corpus);
# a pilot's walk is the set `pilots`, whole (`x86_collect`).
# A function is counted once per set by its identity (file, position, name, type arguments), and is
# LEGACY when any walk emitted it so. The gate holds each set's legacy count with a ceiling
# (`scripts/ir_census.x86legacy.baseline`): it may only fall, and the epic deletes `emit_fn` at 0.
#
# x86_walk_check <rows> — a walk's channel is whole: its last trailer counts every row, lost none,
# counts as many entries into `emit_fn` as there are `legacy` rows, and pairs each `legacy` row with the
# entry that follows it (`unpaired=0`). Every collected walk ran to the end
# of an emission (a corpus program only when x86_64 accepted it, rc 0), so an empty channel is broken
# too: a walk that failed before emission must not read as one that emitted nothing (#2013). Prints the
# reason and answers 1 otherwise.
x86_walk_check() {
  local f="$1" nrows nleg trail want lost leg unp re
  [ -s "$f" ] || { echo "the channel is empty: the walk ended before its emission did"; return 1; }
  nrows=$(grep -c '^#x86fn ' "$f" || true)
  nleg=$(grep -c '^#x86fn legacy ' "$f" || true)
  trail=$(grep '^#x86fn-end ' "$f" | tail -1)
  [ -n "$trail" ] || { echo "no #x86fn-end trailer after $nrows rows"; return 1; }
  re='^#x86fn-end rows=([0-9]+) lost=([0-9]+) legacy=([0-9]+) unpaired=([0-9]+)$'
  want=$(printf '%s' "$trail" | sed -nE "s/$re/\\1/p")
  lost=$(printf '%s' "$trail" | sed -nE "s/$re/\\2/p")
  leg=$(printf '%s' "$trail" | sed -nE "s/$re/\\3/p")
  unp=$(printf '%s' "$trail" | sed -nE "s/$re/\\4/p")
  [ -n "$want" ] && [ -n "$lost" ] && [ -n "$leg" ] && [ -n "$unp" ] || { echo "malformed trailer '$trail'"; return 1; }
  [ "$lost" = 0 ] || { echo "the channel lost $lost rows"; return 1; }
  [ "$want" = "$nrows" ] || { echo "the trailer counts $want rows, the channel holds $nrows"; return 1; }
  [ "$leg" = "$nleg" ] || { echo "emit_fn was entered $leg times, the channel holds $nleg legacy rows (a caller that writes no row)"; return 1; }
  [ "$unp" = 0 ] || { echo "$unp legacy rows and emit_fn entries are unpaired (a row with no call next, or a call with no row before it)"; return 1; }
  grep -vqE '^#x86fn(-end)? ' "$f" && { echo "a line that is not a row"; return 1; }
  return 0
}

# x86_collect <dir> — read every walk under <dir> (`<name>.rows`, `<name>.base`: the directory a
# relative file in its rows is relative to, repository-relative, empty for the root) into
# `<dir>/x86fn.tsv` (`set\tpath\tcause\tidentity`, one line per row) and `<dir>/x86fn.bad` (one line per
# broken walk, or per row whose file is in no set). An absolute file (lib/ is found beside the
# compiler, so its rows carry `<bin>/../lib/…`) is resolved once per distinct file.
#
# The name is the rest of the row and may hold spaces (`[u8; 16]`, `(u64, u64)`, a `@test` title). A
# function the compiler synthesised (a lifted lambda, `__hoflam<n>`) has `<no source>`: its set is its
# module's (a `lib/` module by name, else the walk's own set: src/ for the self-build, the corpus for
# the others), and its identity carries the walk, since its number is per program.
#
# Every row of a pilot's walk (`t.pilots_*`) is of the set `pilots`, the lib/ functions and instances it
# reaches included: they are counted there, and `lib` stays what the corpus and the self-build reach.
x86_collect() {
  local d="$1" r name base why rootreal home
  : > "$d/x86fn.tsv"; : > "$d/x86fn.bad"; : > "$d/x86fn.abs"
  # Runs that never became walks: a corpus timeout or crash, a missing run (`x86_corpus_walks`).
  [ -s "$d/walks.bad" ] && cat "$d/walks.bad" >> "$d/x86fn.bad"
  rootreal="$(realpath -m "$ROOT")"
  for r in "$d"/*.rows; do
    [ -e "$r" ] || continue
    name="$(basename "$r" .rows)"
    why="$(x86_walk_check "$r")" || { echo "$name: $why" >> "$d/x86fn.bad"; continue; }
    base=""; [ -f "$d/$name.base" ] && base="$(cat "$d/$name.base")"
    home=corpus; [ "$name" = self ] && home=src
    case "$name" in t.pilots_*) home=pilots ;; esac
    awk -v base="$base" -v walk="$name" -v home="$home" '$1 == "#x86fn" { print base "\t" walk "\t" home "\t" $0 }' "$r"
  done > "$d/x86fn.raw"
  # Distinct absolute files, resolved against the repository root once each.
  awk -F'\t' '{ split($4, w, " "); f = w[4]; sub(/:[0-9]+:[0-9]+$/, "", f); if (f ~ /^\//) print f }' "$d/x86fn.raw" | sort -u |
    while read -r a; do
      rr="$(realpath -m "$a")"
      case "$rr" in "$rootreal"/*) printf '%s\t%s\n' "$a" "${rr#"$rootreal"/}" ;; *) printf '%s\t%s\n' "$a" "$rr" ;; esac
    done > "$d/x86fn.abs"
  # The library's module names (`lib/alloc/vec.al` is `alloc__vec`), for a `<no source>` row.
  git -C "$ROOT" ls-files 'lib/*.al' 'lib/**/*.al' | sed -e 's|^lib/||' -e 's|\.al$||' -e 's|/|__|g' | sort -u > "$d/x86fn.libmods"
  awk -F'\t' -v bad="$d/x86fn.bad" '
    FILENAME == ARGV[1] { abs[$1] = $2; next }
    FILENAME == ARGV[2] { libmod[$1] = 1; next }
    {
      base = $1; walk = $2; home = $3; row = $4; n = split(row, w, " ")
      path = w[2]; cause = w[3]; loc = w[4]; k = 4
      if (loc == "<no" && w[5] == "source>") { loc = "<no source>"; k = 5 }
      name = row; for (i = 1; i <= k; i++) sub(/^[^ ]+ /, "", name)
      if (n <= k || (path != "ir" && path != "legacy") || cause !~ /^[a-z][a-z-]*$/) { print "malformed row: " row >> bad; next }
      if (k == 5) {
        mod = name; sub(/::.*/, "", mod)
        set = (home == "pilots") ? home : (mod in libmod) ? "lib" : home
        printf "%s\t%s\t%s\t<no source>@%s %s\n", set, path, cause, walk, name
        next
      }
      f = loc; sub(/:[0-9]+:[0-9]+$/, "", f); pos = substr(loc, length(f) + 1)
      if (f in abs) f = abs[f]
      else if (base != "") f = base "/" f
      if (home == "pilots") set = home
      else if (f ~ /^test\//) set = "corpus"
      else if (f ~ /^lib\//) set = "lib"
      else if (f ~ /^src\// || f == "package.al") set = "src"
      else { print "a row whose file is in no set: " row >> bad; next }
      printf "%s\t%s\t%s\t%s%s %s\n", set, path, cause, f, pos, name
    }' "$d/x86fn.abs" "$d/x86fn.libmods" "$d/x86fn.raw" > "$d/x86fn.tsv"
}

# x86_report <dir> — print the per-set, per-cause table and the generic coverage from `x86fn.tsv`, and
# write `<dir>/x86legacy.txt` (`set=<legacy count>` per set). A function is legacy in a set when any
# walk emitted it so; its cause is the first legacy cause seen (one function, one cause).
x86_report() {
  local d="$1" set
  awk -F'\t' '
    { key = $1 "\t" $4
      if (!(key in seen)) { seen[key] = 1; order[++n] = key }
      if ($2 == "legacy" && !(key in lcause)) lcause[key] = $3 }
    END { for (i = 1; i <= n; i++) { k = order[i]; split(k, p, "\t")
            if (k in lcause) printf "%s\tlegacy\t%s\t%s\n", p[1], lcause[k], p[2]
            else printf "%s\tir\t-\t%s\n", p[1], p[2] } }
  ' "$d/x86fn.tsv" > "$d/x86fn.distinct"
  echo "x86 emission census: function definitions x86_64 emits, IR-selected or legacy \`emit_fn\`, by cause (#1993)"
  printf '  %-8s %9s %8s %8s  %s\n' set functions ir legacy "legacy by cause"
  : > "$d/x86legacy.txt"
  for set in src lib corpus pilots; do
    local nf ni nl causes lbl="$set/"
    case "$set" in corpus|pilots) lbl="$set" ;; esac
    nf=$(awk -F'\t' -v s="$set" '$1 == s' "$d/x86fn.distinct" | wc -l | tr -d ' ')
    ni=$(awk -F'\t' -v s="$set" '$1 == s && $2 == "ir"' "$d/x86fn.distinct" | wc -l | tr -d ' ')
    nl=$(awk -F'\t' -v s="$set" '$1 == s && $2 == "legacy"' "$d/x86fn.distinct" | wc -l | tr -d ' ')
    causes=$(awk -F'\t' -v s="$set" '$1 == s && $2 == "legacy" { print $3 }' "$d/x86fn.distinct" | sort | uniq -c | sort -k1,1nr -k2 | awk '{ printf "%s%s=%s", (NR > 1 ? " " : ""), $2, $1 }')
    printf '  %-8s %9s %8s %8s  %s\n' "$lbl" "$nf" "$ni" "$nl" "${causes:--}"
    echo "$set=$nl" >> "$d/x86legacy.txt"
  done
  # The corpus programs x86_64 refused (`x86_corpus_walks`): held like a legacy count, so a program that
  # stops emitting cannot lower `corpus` unseen. A refusal its fixture states (#2072) is counted apart,
  # as `refused-expected`: reported only, never a ceiling, and never written to the baseline.
  local nref=0 nexp=0
  [ -f "$d/corpus.refused" ] && nref=$(wc -l < "$d/corpus.refused" | tr -d ' ')
  [ -f "$d/corpus.refused-expected" ] && nexp=$(wc -l < "$d/corpus.refused-expected" | tr -d ' ')
  printf '  refused  %9s programs x86_64 refused with no stated refusal (their rows are not counted; held)\n' "$nref"
  printf '  refused  %9s programs x86_64 refused as their `## expect:` states (refused-expected; reported only)\n' "$nexp"
  echo "refused=$nref" >> "$d/x86legacy.txt"
  echo "refused-expected=$nexp" >> "$d/x86legacy.txt"
  # Generic coverage by instance: an instance is a row with type arguments; its template is the same
  # identity without them. A template is covered when every instance any walk emitted is IR-selected.
  awk -F'\t' '
    index($4, "[") > 0 && $4 ~ /\]$/ { t = $1 "\t" substr($4, 1, index($4, "[") - 1); ni++; if ($2 == "ir") nir++
                 if (!(t in tpl)) { tpl[t] = 1; nt++ }; if ($2 == "legacy") leg[t] = 1 }
    END { nc = 0; for (t in tpl) if (!(t in leg)) nc++
          printf "  generic instances: %d emitted, %d IR-selected; templates: %d, covered (every instance IR-selected) %d\n", ni, nir + 0, nt + 0, nc }
  ' "$d/x86fn.distinct"
  if [ -s "$d/x86fn.bad" ]; then echo "  broken walks or rows:"; sed 's/^/    /' "$d/x86fn.bad"; fi
}

# x86legacy_ratchet <baseline> — each set's legacy count, and the corpus programs x86_64 refuses
# (`refused`, #2013), may not RISE. 0 held, 1 rose, 2 the baseline is unusable. The mirror of
# `src_ratchet`: all five keys named, lines validated, and a rise recorded,
# never hidden, by `## <set>-legacy-ok: #<issue> — <reason>` (a function honestly moved to legacy, e.g.
# a selector that now refuses a miscompiled op). A fall passes with a NOTE: lower the ceiling on landing.
# A line starting with `#` that is not an ack is PROSE (#2019): it says why a ceiling is the number it
# is — which programs it accepts, and why each refusal is right — and holds no count of its own.
x86legacy_ratchet() {
  local f="$1" line key want have rc=0 seen="" ack over
  [ -s "$f" ] || { echo "x86 legacy ratchet: NO baseline at $f — write it with:" \
    ; echo "  scripts/ir_census.sh --targets --ratchet-write" >&2; return 2; }
  while read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
      \#\#[[:space:]]*[a-z]*-legacy-ok:*)
        key="${line#\#\# }"; key="${key%%-legacy-ok:*}"
        case "$key" in src|lib|corpus|pilots|refused) ;; *) echo "x86 legacy ratchet: ack names no known set: '$line'" >&2; return 2 ;; esac
        ack="${line#*-legacy-ok:}"
        case "$ack" in *'#'[0-9]*) ;; *) echo "x86 legacy ratchet: the $key ack cites no issue — a reason must name one" >&2; return 2 ;; esac
        continue ;;
      \#*) continue ;;   # prose: a `#` line says WHY a ceiling is what it is; it holds no number
      *=*) ;; *) echo "x86 legacy ratchet: malformed baseline line '$line'" >&2; return 2 ;;
    esac
    key="${line%%=*}"; want="${line#*=}"
    [ "$key" != refused-expected ] || { echo "x86 legacy ratchet: refused-expected is reported only (#2072) and holds no ceiling; remove it from the baseline" >&2; return 2; }
    case "$want" in ''|*[!0-9]*) echo "x86 legacy ratchet: malformed baseline line '$line'" >&2; return 2 ;; esac
    case "$key" in src|lib|corpus|pilots|refused) ;; *) echo "x86 legacy ratchet: unknown set '$key' in baseline" >&2; return 2 ;; esac
    case " $seen " in *" $key "*) echo "x86 legacy ratchet: $key named twice in baseline" >&2; return 2 ;; esac
    seen="$seen $key"
  done < "$f"
  for key in src lib corpus pilots refused; do
    case " $seen " in *" $key "*) ;; *) echo "x86 legacy ratchet: baseline names no $key — that set is unheld" >&2; return 2 ;; esac
  done
  for key in src lib corpus pilots refused; do
    want="$(awk -F= -v k="$key" '$1 == k {print $2; exit}' "$f")"
    have="$(awk -F= -v k="$key" '$1 == k {print $2; exit}' "$W/x86legacy.txt")"
    [ -n "$have" ] || { echo "x86 legacy ratchet: no measurement for $key" >&2; return 2; }
    ack="$(awk -v k="$key" '$0 ~ "^## "k"-legacy-ok:" {sub("^## [^-]*-legacy-ok:[[:space:]]*",""); print; exit}' "$f")"
    if [ "$have" -gt "$want" ]; then
      over=$((have - want))
      if [ -n "$ack" ]; then
        echo "x86 legacy ratchet: $key is $over ABOVE the ceiling $want -> $have, ACKNOWLEDGED."
        echo "  ack: $ack"
        echo "  The excess is a debt, not a new ceiling: it closes when $key returns to $want, or the"
        echo "  ceiling is raised by $over in its own reviewed commit."
        continue
      fi
      if [ "$key" = refused ]; then
        echo "x86 legacy ratchet: FAIL — x86_64 refuses MORE corpus programs than the ceiling: $want -> $have"
        echo "  A refused program's functions leave the count (#2013): a program that stops emitting is a regression."
      else
        echo "x86 legacy ratchet: FAIL — x86_64 emits MORE $key functions through the legacy emitter than the ceiling: $want -> $have"
        echo "  Epic #1992 deletes \`emit_fn\` when every count is 0; a function moving back to it is a regression."
      fi
      echo "  If it is an honest correction (the IR path miscompiled it and now refuses it per the spec),"
      echo "  RECORD that. Add to scripts/ir_census.x86legacy.baseline:"
      echo "    ## $key-legacy-ok: #<issue> — <what was wrong, and what restores the IR path>"
      rc=1
    else
      if [ "$have" -lt "$want" ]; then
        echo "x86 legacy ratchet: NOTE — $key FELL $want -> $have; lower the ceiling when landing."
      fi
      [ -z "$ack" ] || echo "  NOTE: $key carries a legacy ack but is AT or BELOW the ceiling ($want -> $have); remove the stale line."
    fi
  done
  return $rc
}

# x86_bg_walks — the self-build and the test walk, into `$W/x86/`. `x86_bg_start` runs it in the
# background as soon as the census starts, so its wall time overlaps the corpus passes instead of
# following them (#2013: in series it took the gate's ir part from ~65 to ~113 min). Each walk's own
# seconds go to `$W/x86/<walk>.secs`.
x86_bg_walks() {
  local td rc t0 f key p dir kind
  t0=$SECONDS
  # The self-build, into a scratch target dir inside the package (the manifest refuses one outside it).
  td="target/ir_census_x86.$$"
  timeout 2400 "$AL" build --target-dir "$td" package.al > "$W/x86/self.out" 2>&1 96>"$W/x86/self.rows" < /dev/null
  rc=$?
  rm -rf "${ROOT:?}/$td"
  echo "$rc" > "$W/x86/self.rc"
  echo $((SECONDS - t0)) > "$W/x86/self.secs"
  t0=$SECONDS
  # The test bodies: `alatyr test` over each tracked source declaring a `@test`, in its package when it
  # has one (the nearest `package.al` below test/). The runner's own verdict is not this census's
  # business — a fixture may fail its tests on purpose — but its channel must be whole.
  # The pilots' test bodies (#2013) are walked the same way, from a copy: `alatyr test` writes the
  # package's target/, and the tree under pilots/ is never written to (scripts/pilots.sh runs them).
  rm -rf "$W/x86/pilots"; cp -R "$ROOT/pilots" "$W/x86/pilots"
  git ls-files 'test/*.al' 'pilots/*.al' | xargs grep -lE '^[[:space:]]*@test' 2>/dev/null | sort -u |
    while read -r f; do
      dir="$(dirname "$f")"; p=""
      while [ "$dir" != "." ] && [ "$dir" != "test" ] && [ "$dir" != "pilots" ] && [ "$dir" != "/" ]; do
        [ -f "$dir/package.al" ] && { p="$dir"; break; }
        dir="$(dirname "$dir")"
      done
      if [ -n "$p" ]; then printf 'p\t%s\n' "$p"; else printf 'f\t%s\n' "$f"; fi
    done | sort -u > "$W/x86/tests.list"
  while IFS=$'\t' read -r kind f; do
    key=$(printf '%s' "$f" | tr '/' '_')
    if [ "$kind" = p ]; then
      # The redirects sit on the subshell, so a failed `cd` still leaves an (empty, so broken) channel.
      case "$f" in pilots/*) dir="$W/x86/$f" ;; *) dir="$ROOT/$f" ;; esac
      ( cd "$dir" && timeout 120 "$AL" test package.al ) > "$W/x86/t.$key.out" 2>&1 96>"$W/x86/t.$key.rows" < /dev/null
      printf '%s' "$f" > "$W/x86/t.$key.base"
    else
      timeout 120 "$AL" test "$f" > "$W/x86/t.$key.out" 2>&1 96>"$W/x86/t.$key.rows" < /dev/null
    fi
  done < "$W/x86/tests.list"
  echo $((SECONDS - t0)) > "$W/x86/tests.secs"
}
X86_BG=""
# The job writes its own exit to `bg.rc`, last, through a rename: `x86_bg_wait` reads that file, never
# `wait`'s status (#2087). bash keeps a finished job's status in a bounded table and drops it when a
# later child reuses the PID; the corpus passes fork thousands (omen's pid_max is 65535), and twice on
# 2026-12-11 `wait` answered 127, "not a child of this shell", for walks that had finished.
x86_bg_start() {
  mkdir -p "$W/x86"
  rm -f "$W/x86/bg.rc" "$W/x86/bg.rc.tmp"
  { x86_bg_walks; echo "$?" > "$W/x86/bg.rc.tmp" && mv "$W/x86/bg.rc.tmp" "$W/x86/bg.rc"; } > "$W/x86/bg.log" 2>&1 &
  X86_BG=$!
}
# x86_bg_wait <dir> <pid> — wait for the background job, then set X86_BG_RC from `<dir>/bg.rc`: its exit,
# or `none` when it ended without writing one (killed by a signal). `wait`'s own status is not read: it
# is 127 when bash has dropped the job's saved status, though the job ran to its end (#2087). `wait`
# returns only once the job has ended or was already reaped, so the file is complete when read. Not
# called in `$(…)`: a subshell has no children to wait for.
X86_BG_RC=""
x86_bg_wait() {
  wait "$2" 2>/dev/null
  if [ -f "$1/bg.rc" ]; then X86_BG_RC="$(cat "$1/bg.rc")"; else X86_BG_RC=none; fi
  case "$X86_BG_RC" in ''|*[!0-9]*) X86_BG_RC=none ;; esac
}
# x86_kill_tree <pid> — stop <pid> so it forks nothing more, then end its descendants and it: a package
# test walk's `timeout`/`alatyr` is a grandchild of the background job and must not outlive `$W`.
x86_kill_tree() {
  local c
  kill -STOP "$1" 2>/dev/null
  for c in $(pgrep -P "$1" 2>/dev/null); do x86_kill_tree "$c"; done
  kill -TERM "$1" 2>/dev/null; kill -CONT "$1" 2>/dev/null
}

# x86_tests_check <dir> <bg.rc> — the test walk is complete, or each gap is a broken walk by name
# in `<dir>/walks.bad` (#2013, review of #2019): the background job exited 0 and wrote its completion
# marker `tests.secs`, `tests.list` names at least one `@test` source, and each entry has its channel.
# `x86_collect` reads only the channels that exist, so a walk that never ran would otherwise vanish.
x86_tests_check() {
  local d="$1" wrc="$2" kind f key
  case "$wrc" in
    0) ;;
    none) echo "tests: the background walks wrote no bg.rc; they did not run to their end" >> "$d/walks.bad" ;;
    *) echo "tests: the background walks exited rc=$wrc" >> "$d/walks.bad" ;;
  esac
  [ -f "$d/tests.secs" ] || echo "tests: the test walk did not finish (no tests.secs)" >> "$d/walks.bad"
  if [ ! -s "$d/tests.list" ]; then
    echo "tests: no @test source listed (tests.list is empty or missing); the test walk ran nothing" >> "$d/walks.bad"
    return 0
  fi
  grep -q "$(printf '\t')pilots/" "$d/tests.list" ||
    echo "tests: no pilot @test source listed; the pilots' test bodies were not walked" >> "$d/walks.bad"
  while IFS=$'\t' read -r kind f; do
    key=$(printf '%s' "$f" | tr '/' '_')
    [ -f "$d/t.$key.rows" ] || echo "t.$key: no test walk recorded" >> "$d/walks.bad"
  done < "$d/tests.list"
}

# x86_corpus_walks <corpus-list> <dir> — the corpus walks, from the x86_64 pass of `targets` (each
# program's `s.x86_64.<key>.n`: selections and exit code, and its `.x86fn` rows). Exit 0 is a walk,
# copied as `<dir>/c.<key>.rows` and checked whole by `x86_collect`. A timeout (124) or a death by
# signal (128 and above) is a broken walk, by name, in `<dir>/walks.bad`: a slow runner must not lower
# the count. Any other exit is a refusal (a located diagnostic, or `panic`'s exit 1 after the first
# rows): its rows are not counted and the program goes to `<dir>/corpus.refused`, which the gate holds
# with a ceiling (#2013) — unless its fixture STATES that refusal (#2072): a program whose `## expect:`
# for x86_64 (its `expect(x86_64)` line, else its unscoped one; `expect_scan`, the one reader) is
# `reject` goes to `<dir>/corpus.refused-expected` instead, which is reported and holds no ceiling. A
# correct refusal of an ill-formed program is not a program that stopped emitting. Paths are read
# relative to <root> (default `$ROOT`); a missing or malformed directive is no statement, so the
# program stays under the ceiling.
x86_corpus_walks() {
  local CL="$1" d="$2" root="${3:-$ROOT}" f key n rc
  : > "$d/walks.bad"; : > "$d/corpus.refused.all"; : > "$d/corpus.refused"; : > "$d/corpus.refused-expected"
  while read -r f; do
    key=$(printf '%s' "$f" | tr '/' '_')
    if [ ! -f "$W/s.x86_64.$key.n" ]; then echo "c.$key: no x86_64 run recorded" >> "$d/walks.bad"; continue; fi
    read -r n rc < "$W/s.x86_64.$key.n"
    case "$rc" in
      0) if [ -f "$W/s.x86_64.$key.x86fn" ]; then cp "$W/s.x86_64.$key.x86fn" "$d/c.$key.rows"; else : > "$d/c.$key.rows"; fi ;;
      124) echo "c.$key: the x86_64 run timed out (rc=124); its rows are not counted" >> "$d/walks.bad" ;;
      ''|*[!0-9]*) echo "c.$key: no exit code recorded ('$rc')" >> "$d/walks.bad" ;;
      *) if [ "$rc" -ge 128 ]; then echo "c.$key: the x86_64 run died by a signal (rc=$rc); its rows are not counted" >> "$d/walks.bad"
         else echo "$f" >> "$d/corpus.refused.all"; fi ;;
    esac
  done < "$CL"
  x86_refusals_stated "$d/corpus.refused.all" "$root" > "$d/refused.stated"
  # FILENAME, not `NR == FNR`: with no stated refusal the first file is empty, and `NR == FNR` would
  # read every refused program as a statement and count none of them.
  awk 'FILENAME == S { st[$0] = 1; next } { print > ($0 in st ? E : U) }' S="$d/refused.stated" \
    E="$d/corpus.refused-expected" U="$d/corpus.refused" "$d/refused.stated" "$d/corpus.refused.all"
}

# x86_refusals_stated <list> <root> — the paths of <list> (relative to <root>) whose fixture states a
# refusal on x86_64: the `expect(x86_64)` directive when there is one, else the unscoped `expect`, read
# by `expect_scan` (scripts/fixture_oracle.sh) in one awk process. A missing file states nothing.
x86_refusals_stated() {
  local list="$1" root="$2" f
  local -a fs=()
  ( cd "$root" || exit 2
    while read -r f; do [ -f "$f" ] && fs+=("$f"); done < "$list"
    [ "${#fs[@]}" = 0 ] || expect_scan "${fs[@]}" ) |
    awk -F'\t' '$2 == "x86_64" { x[$1] = $3 } $2 == "*" { u[$1] = $3 }
      END { for (f in u) if (!(f in x)) x[f] = u[f]; for (f in x) if (x[f] == "reject") print f }'
}

# x86_walks <corpus-list> — gather the three walks into `$W/x86/` (after `targets`): the corpus walks,
# then wait for the background ones. Answers 1 when the self-build failed: without it src/ is unmeasured.
x86_walks() {
  local CL="$1" rc t0 wrc=0
  mkdir -p "$W/x86"
  x86_corpus_walks "$CL" "$W/x86"
  t0=$SECONDS
  [ -n "$X86_BG" ] || x86_bg_start
  x86_bg_wait "$W/x86" "$X86_BG"; wrc="$X86_BG_RC"
  X86_BG=""
  x86_tests_check "$W/x86" "$wrc"
  echo "x86 emission census walks: self-build $(cat "$W/x86/self.secs" 2>/dev/null || echo '?')s and test walk $(cat "$W/x86/tests.secs" 2>/dev/null || echo '?')s in the background; waited $((SECONDS - t0))s after the corpus passes"
  rc="$(cat "$W/x86/self.rc" 2>/dev/null || echo none)"
  [ "$rc" = 0 ] || { echo "x86 emission census: the self-build failed (rc=$rc); src/ is unmeasured:"; tail -5 "$W/x86/self.out" 2>/dev/null | sed 's/^/  /'; cat "$W/x86/bg.log" 2>/dev/null | sed 's/^/  /'; return 1; }
  return 0
}

# analyse <dir> — read a collected census from <dir> (corpus.list, c.<key>.out/.rc, lib.out/.rc,
# src.out/.rc), print it, and answer 0 when the census was taken (and, under --gate, when nothing
# failed), 1 otherwise. Every `<set>.fns` line is `<source>\t<report line>`.
analyse() {
  local W="$1" f key rc stem refused=0 failed=0 vruns=0 ncorpus set nf nb nn ng nv bad=0
  : > "$W/corpus.fns"; : > "$W/corpus.failed"
  ncorpus=$(wc -l < "$W/corpus.list" | tr -d ' ')
  while read -r f; do
    key=$(printf '%s' "$f" | tr '/' '_')
    rc=missing
    [ -f "$W/c.$key.rc" ] && read -r rc _ < "$W/c.$key.rc"
    if [ "$rc" = 0 ] || [ "$rc" = 70 ]; then
      stem=$(basename "$f" .al)
      # The program's own functions: module == its file stem, or a root package module named by path.
      grep -E "^fn (${stem}|[^ ]*${stem}\\.al)::" "$W/c.$key.out" | sed "s|^|$f	|" >> "$W/corpus.fns" || true
      if ! grep -q '^ir: functions=' "$W/c.$key.out"; then
        failed=$((failed + 1)); echo "$f rc=$rc (no summary line)" >> "$W/corpus.failed"
      elif [ "$rc" = 70 ]; then
        # The verb's internal-error exit: a verifier refusal, in the program's own functions or in a
        # library function it pulled in (that line is not the program's, but the run still fails).
        vruns=$((vruns + 1)); echo "$f rc=70 (a verifier refusal)" >> "$W/corpus.failed"
      fi
    elif [ "$rc" = 1 ] || [ "$rc" = 9 ]; then
      refused=$((refused + 1))
    else
      failed=$((failed + 1)); echo "$f rc=$rc" >> "$W/corpus.failed"
    fi
  done < "$W/corpus.list"
  local lib_rc src_rc
  read -r lib_rc _ < "$W/lib.rc"; read -r src_rc _ < "$W/src.rc"
  for set in lib src; do
    # A report line only (`fn <module>::<name> <verdict>`), never a built function's IR header
    # (`fn <name>(…) {`): matching that too counted every built function twice (#1028).
    grep -E '^fn [^ (]+ (Built$|NotYet\(|VerifyFailed\()' "$W/$set.out" | sed "s|^|$set/	|" > "$W/$set.fns" || true
  done

  echo "ir census: functions handed to the shared IR builder; every built one is verified (docs/ir.md §5)"
  printf '  %-8s %9s %8s %8s %10s %10s %14s\n' set functions built notyet "(outside" "sema-gap)" verify-failed
  for set in corpus lib src; do
    nf=$(wc -l < "$W/$set.fns" | tr -d ' ')
    nb=$(count_re "$W/$set.fns" '	fn [^ ]+ Built$')
    nn=$(count_re "$W/$set.fns" '	fn [^ ]+ NotYet\(')
    ng=$(count_re "$W/$set.fns" '	fn [^ ]+ NotYet\(sema-gap ')
    nv=$(count_re "$W/$set.fns" '	fn [^ ]+ VerifyFailed\(')
    bad=$((bad + nv))
    local lbl="$set/"; [ "$set" = corpus ] && lbl=corpus
    printf '  %-8s %9s %8s %8s %10s %10s %14s\n' "$lbl" "$nf" "$nb" "$nn" "$((nn - ng))" "$ng" "$nv"
  done
  echo "  corpus programs: $ncorpus (refused-by-check $refused, failed $failed); lib rc=$lib_rc src rc=$src_rc"
  echo "  (the builder is target-independent: \"built\" counts for every target. From slice 1c each twin"
  echo "   selects a built function from its IR unless its selector refuses an op; see docs/ir-slice-1.md §4)"
  if [ -s "$W/corpus.failed" ]; then
    echo "  failed corpus runs:"; sed 's/^/    /' "$W/corpus.failed"
  fi
  if grep -qE '	fn [^ ]+ VerifyFailed\(' "$W/corpus.fns" "$W/lib.fns" "$W/src.fns"; then
    echo "  VERIFIER REFUSALS (located internal errors, docs/ir.md §5):"
    grep -hE '	fn [^ ]+ VerifyFailed\(' "$W/corpus.fns" "$W/lib.fns" "$W/src.fns" | sed 's/^/    /'
  fi
  if [ "$QUIET" = 0 ]; then
    for set in corpus lib src; do
      echo "NotYet outside the subset, $set (ranked):"
      outside "$W/$set.fns" | ranked | sed 's/^/  /'
      echo "NotYet sema gaps, $set (ranked):"
      gaps "$W/$set.fns" | ranked | sed 's/^/  /'
    done
  fi
  local lib_ok=1 src_ok=1
  { [ "$lib_rc" = 0 ] || { [ "$lib_rc" = 70 ] && [ "$GATE" = 0 ]; }; } || lib_ok=0
  { [ "$src_rc" = 0 ] || { [ "$src_rc" = 70 ] && [ "$GATE" = 0 ]; }; } || src_ok=0
  grep -q '^ir: functions=' "$W/lib.out" || lib_ok=0
  grep -q '^ir: functions=' "$W/src.out" || src_ok=0
  if [ "$GATE" = 1 ]; then
    local nb_all
    nb_all=$(cat "$W/corpus.fns" "$W/lib.fns" "$W/src.fns" | grep -cE '	fn [^ ]+ Built$' || true)
    echo "ir census gate: programs=$ncorpus refused-by-check=$refused failed=$failed verify_runs=$vruns lib_rc=$lib_rc src_rc=$src_rc built=$nb_all verify_failed=$bad src=$(ratio "$(set_built src)" "$(set_fns src)") lib=$(ratio "$(set_built lib)" "$(set_fns lib)")"
    if [ "$failed" = 0 ] && [ "$vruns" = 0 ] && [ "$bad" = 0 ] && [ "$lib_ok" = 1 ] && [ "$src_ok" = 1 ]; then
      echo "*** ir census gate: the verifier accepted all $nb_all built functions, and every run reported ***"
      return 0
    fi
    echo "*** ir census gate: FAIL — a verifier refusal or a failed \`alatyr ir\` run (above) ***"
    return 1
  fi
  [ "$failed" = 0 ] && [ "$lib_ok" = 1 ] && [ "$src_ok" = 1 ] || return 1
  return 0
}

# ---- the self-test: planted report directories, no compiler ----
if [ "$SELFTEST" = 1 ]; then
  T="$(mktemp -d)"
  trap 'rm -rf "$T"' EXIT
  st_fail=0
  st_n=0
  # chk <rc-0-is-pass> <name> — one check, counted.
  chk() { st_n=$((st_n + 1)); if [ "$1" = 0 ]; then echo "ok   $2"; else echo "FAIL $2"; st_fail=$((st_fail + 1)); fi; }
  # plant <name> <corpus line> <corpus rc> <lib line> <lib rc>: a one-program, one-module census.
  plant() {
    local d="$T/$1"; mkdir -p "$d"
    echo "test/p.al" > "$d/corpus.list"
    { printf '%s\n' "$2"; echo "ir: functions=1 built=0 notyet=1 sema_gaps=0 verify_failed=0"; } > "$d/c.test_p.al.out"
    echo "$3 test/p.al" > "$d/c.test_p.al.rc"
    { printf '%s\n' "$4"; echo "ir: functions=1"; } > "$d/lib.out"; echo "$5" > "$d/lib.rc"
    { echo "fn src::s NotYet(expr Index, src/s.al:1:1)"; echo "ir: functions=1"; } > "$d/src.out"; echo 0 > "$d/src.rc"
  }
  # expect <name> <want rc> <needle the verdict must print>
  expect() {
    local out rc
    st_n=$((st_n + 1))
    out="$(GATE=1 QUIET=0 analyse "$T/$1" 2>&1)"; rc=$?
    if [ "$rc" = "$2" ] && printf '%s\n' "$out" | grep -qF -- "$3"; then echo "ok   ir_census self-test $1: rc=$rc"
    else echo "FAIL ir_census self-test $1: rc=$rc (want $2, needle '$3')"; printf '%s\n' "$out" | sed 's/^/     /'; st_fail=$((st_fail + 1)); fi
  }
  plant clean "fn p::f Built" 0 "fn base::g NotYet(sema-gap absent: expr Var, lib/g.al:1:1)" 0
  expect clean 0 "accepted all 1 built functions"
  plant verify_corpus "fn p::f VerifyFailed(V4 at inst 3)" 70 "fn base::g Built" 0
  expect verify_corpus 1 "fn p::f VerifyFailed(V4 at inst 3)"
  plant verify_lib "fn p::f Built" 0 "fn base::g VerifyFailed(V7 at inst 9)" 70
  expect verify_lib 1 "fn base::g VerifyFailed(V7 at inst 9)"
  plant verify_pulled "fn base::h VerifyFailed(V3 at inst 2)" 70 "fn base::g Built" 0
  expect verify_pulled 1 "test/p.al rc=70 (a verifier refusal)"
  plant crash "fn p::f Built" 139 "fn base::g Built" 0
  expect crash 1 "test/p.al rc=139"
  plant timeout "fn p::f Built" 124 "fn base::g Built" 0
  expect timeout 1 "test/p.al rc=124"
  plant nosummary "fn p::f Built" 0 "fn base::g Built" 0
  : > "$T/nosummary/c.test_p.al.out"
  expect nosummary 1 "(no summary line)"
  plant librc "fn p::f Built" 0 "fn base::g Built" 139
  expect librc 1 "lib_rc=139"
  ## #2073: the lib/ and src/ walks run in the background; one that left no exit reads `missing`. A
  ## PLANTED src/ walk with a whole report but no exit fails the gate, by name.
  plant srcmissing "fn p::f Built" 0 "fn base::g Built" 0
  echo missing > "$T/srcmissing/src.rc"
  expect srcmissing 1 "src_rc=missing"
  # The census counts what it reads: the clean plant's one Built line, its one sema gap.
  cl="$(GATE=0 QUIET=0 analyse "$T/clean" 2>&1)"
  if printf '%s\n' "$cl" | grep -qE '^  corpus +1 +1 +0 +0 +0 +0$' && printf '%s\n' "$cl" | grep -qE '^  lib/ +1 +0 +1 +0 +1 +0$' \
    && printf '%s\n' "$cl" | grep -qE '^ +1 sema-gap absent: expr Var$'; then c=0; printf '%s\n' "$cl" >/dev/null
  else c=1; printf '%s\n' "$cl" | sed 's/^/     /'; fi
  chk "$c" "ir_census self-test counts: built, outside and sema-gap columns"
  # A built lib/ or src/ function prints its IR after its report line; the IR's own `fn g(…) {` header
  # is not a second function (#1028: it was counted, so `functions` read real + built).
  plant irhead "fn p::f Built" 0 "$(printf 'fn base::g Built\nfn g(%%0 : i64 u) -> i64 u {\n  ret %%0\n}')" 0
  cl="$(GATE=0 QUIET=0 analyse "$T/irhead" 2>&1)"
  if printf '%s\n' "$cl" | grep -qE '^  lib/ +1 +1 +0 +0 +0 +0$'; then c=0
  else c=1; printf '%s\n' "$cl" | sed 's/^/     /'; fi
  chk "$c" "ir_census self-test counts: a built function's IR header is not a second function"
  # ---- per-backend coverage: the marker counting, with no compiler ----
  # Each backend's marker must be distinct where its comment syntax is distinct: riscv64 and x86_64
  # share `#` (different runs, so no collision), but wasm's `(; ;)` must not be counted by the twins'
  # prefix or vice versa, or one backend's coverage would silently read as another's.
  c=0
  [ "$(sel_marker aarch64)" = "// ir: selected from the shared IR" ] || c=1
  [ "$(sel_marker riscv64)" = "# ir: selected from the shared IR" ] || c=1
  [ "$(sel_marker wasm)" = "(; ir: selected from the shared IR ;)" ] || c=1
  [ "$(sel_marker wasm)" != "$(sel_marker riscv64)" ] || c=1
  [ "$(sel_verb wasm)" = "wat" ] || c=1
  [ "$(sel_verb x86_64)" = "x86-ir" ] || c=1
  chk "$c" "ir targets self-test markers: one prefix per comment syntax, wasm through the \`wat\` verb"
  # The counter counts selections, not prose that merely mentions them, and an empty file is zero.
  printf '# ir: selected from the shared IR\n  movq %%rax\n# ir: selected from the shared IR\n' > "$T/sel_a"
  printf ';; a comment that says ir: selected from the shared IR in prose\n' > "$T/sel_p"
  : > "$T/sel_e"
  c=0
  [ "$(count_selected '# ir: selected from the shared IR' "$T/sel_a")" = 2 ] || c=1
  [ "$(count_selected '# ir: selected from the shared IR' "$T/sel_p")" = 0 ] || c=1
  [ "$(count_selected '# ir: selected from the shared IR' "$T/sel_e")" = 0 ] || c=1
  [ "$(count_selected '(; ir: selected from the shared IR ;)' "$T/sel_a")" = 0 ] || c=1
  chk "$c" "ir targets self-test count: two markers counted, prose is not a selection, empty is zero"
  # A backend at ZERO fails the report: a selector that selects nothing is not lowering from the IR.
  W="$T"
  printf 'x86_64\t10\t5\t20\t0\naarch64\t10\t5\t18\t0\nriscv64\t10\t5\t18\t0\nwasm\t10\t0\t0\t3\n' > "$T/targets.txt"
  out="$(targets_report 2>&1)"; rc=$?
  c=0; [ "$rc" != 0 ] || c=1
  printf '%s\n' "$out" | grep -q '^  wasm' || c=1
  chk "$c" "ir targets self-test zero: a backend selecting nothing is printed and fails (rc=$rc)"
  # The ratchet holds at the line, ignores growth, FAILS when a backend shrinks (naming it), and
  # refuses a baseline that is malformed, incomplete or absent.
  printf 'x86_64=20\naarch64=18\nriscv64=18\nwasm=0\n' > "$T/base_ok"
  printf 'x86_64=20\naarch64=18\nriscv64=18\n' > "$T/base_missing"
  printf 'x86_64=x\n' > "$T/base_bad"
  printf 'x86_64\t10\t5\t20\t0\naarch64\t10\t5\t18\t0\nriscv64\t10\t5\t18\t0\nwasm\t10\t0\t0\t3\n' > "$T/targets.txt"
  targets_ratchet "$T/base_ok" >/dev/null 2>&1; chk $? "ir targets ratchet self-test: held at the line"
  printf 'x86_64\t10\t5\t21\t0\naarch64\t10\t5\t18\t0\nriscv64\t10\t5\t18\t0\nwasm\t10\t1\t1\t3\n' > "$T/targets.txt"
  targets_ratchet "$T/base_ok" >/dev/null 2>&1; chk $? "ir targets ratchet self-test: coverage growing is not a failure"
  printf 'x86_64\t10\t5\t19\t0\naarch64\t10\t5\t18\t0\nriscv64\t10\t5\t18\t0\nwasm\t10\t0\t0\t3\n' > "$T/targets.txt"
  out="$(targets_ratchet "$T/base_ok" 2>&1)"; rc=$?
  c=0; [ "$rc" = 1 ] || c=1
  printf '%s\n' "$out" | grep -q 'x86_64 selected FEWER' || c=1
  chk "$c" "ir targets ratchet self-test: FAIL when a backend loses coverage, and names it (rc=$rc)"
  printf '%s\n' "$out" | grep -q 'coverage-ok: #<issue>' || c=1
  chk "$c" "ir targets ratchet self-test: the refusal says HOW to record an honest correction (rc=$rc)"

  ## ── an acknowledged decrease: recorded, cited, and never silent. ──
  printf 'x86_64=20\n## x86_64-coverage-ok: #1084 — five functions were counted while the selector emitted a call for an @inline callee, which §3.5 forbids; the IR gains the representation in slice 9.\naarch64=18\nriscv64=18\nwasm=0\n' > "$T/base_ack"
  printf 'x86_64\t10\t5\t15\t0\naarch64\t10\t5\t18\t0\nriscv64\t10\t5\t18\t0\nwasm\t10\t1\t1\t3\n' > "$T/targets.txt"
  out="$(targets_ratchet "$T/base_ack" 2>&1)"; rc=$?
  c=0; [ "$rc" = 0 ] || c=1
  printf '%s\n' "$out" | grep -q 'x86_64 is 5 BELOW the baseline 20 -> 15, ACKNOWLEDGED' || c=1
  printf '%s\n' "$out" | grep -q '#1084' || c=1
  chk "$c" "ir targets ratchet self-test: a cited ack holds the line and prints the reason (rc=$rc)"
  ## An ack with no citation is not a reason.
  printf 'x86_64=20\n## x86_64-coverage-ok: it is fine.\naarch64=18\nriscv64=18\nwasm=0\n' > "$T/base_ack_nocite"
  targets_ratchet "$T/base_ack_nocite" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "ir targets ratchet self-test: an ack citing no issue is refused (rc=$rc)"
  ## An ack naming a backend that does not exist is refused, not ignored.
  printf 'x86_64=20\n## mips64-coverage-ok: #1 — nope.\naarch64=18\nriscv64=18\nwasm=0\n' > "$T/base_ack_be"
  targets_ratchet "$T/base_ack_be" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "ir targets ratchet self-test: an ack naming an unknown backend is refused (rc=$rc)"
  ## Non-vacuity: the same file WITHOUT the ack must fail. If it did not, the ack test above proves
  ## nothing and the ack is decoration.
  printf 'x86_64=20\naarch64=18\nriscv64=18\nwasm=0\n' > "$T/base_noack"
  targets_ratchet "$T/base_noack" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 1 ] && echo 0 || echo 1)" "ir targets ratchet self-test: WITHOUT the ack the same shortfall FAILS (non-vacuity, rc=$rc)"
  ## A stale ack — coverage came back and nobody removed the excuse — is noticed.
  printf 'x86_64\t10\t5\t20\t0\naarch64\t10\t5\t18\t0\nriscv64\t10\t5\t18\t0\nwasm\t10\t1\t1\t3\n' > "$T/targets.txt"
  out="$(targets_ratchet "$T/base_ack" 2>&1)"; rc=$?
  c=0; [ "$rc" = 0 ] || c=1
  printf '%s\n' "$out" | grep -q 'stale line' || c=1
  chk "$c" "ir targets ratchet self-test: an ack no longer excusing anything is flagged stale (rc=$rc)"
  printf 'x86_64\t10\t5\t20\t0\naarch64\t10\t5\t18\t0\nriscv64\t10\t5\t18\t0\n' > "$T/targets.txt"
  targets_ratchet "$T/base_ok" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "ir targets ratchet self-test: a backend missing from the measurement is not a pass (rc=$rc)"
  targets_ratchet "$T/base_missing" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "ir targets ratchet self-test: a baseline naming no wasm is unusable (rc=$rc)"
  targets_ratchet "$T/base_bad" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "ir targets ratchet self-test: a malformed baseline is not a pass (rc=$rc)"
  targets_ratchet "$T/nope" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "ir targets ratchet self-test: no baseline is not a pass (rc=$rc)"

  ## ── #2073 step 3: the census in slices (`--part`). ──
  ## The slices partition the work: verify measures no backend and is the only slice that verifies;
  ## targets measures all four; together they are `all`. An unknown slice is refused.
  c=0
  [ -z "$(census_part_bes verify)" ] || c=1
  [ "$(census_part_bes targets)" = "$(census_part_bes all)" ] || c=1
  [ "$(census_part_bes all)" = "x86_64 aarch64 riscv64 wasm" ] || c=1
  ( PART=verify; census_verifies ) || c=1; ( PART=all; census_verifies ) || c=1
  ( PART=targets; census_verifies ) && c=1
  census_part_bes x86 > /dev/null && c=1
  chk "$c" "ir census slices: verify verifies and measures no backend, targets measures all four and does not verify, together all"

  ## ── the builder's src/ and lib/ coverage: a floor per set, never silently lower. ──
  ## A planted census whose src/ builds 2 of 3 and lib/ 1 of 1.
  plant srccov "fn p::f Built" 0 "fn base::g Built" 0
  { echo "fn src::a Built"; echo "fn src::b Built"; echo "fn src::c NotYet(expr Index, src/s.al:1:1)"; echo "ir: functions=3"; } > "$T/srccov/src.out"
  out="$(GATE=1 QUIET=1 analyse "$T/srccov" 2>&1)"; rc=$?
  c=0; [ "$rc" = 0 ] || c=1
  printf '%s\n' "$out" | grep -qE '^ir census gate: .* src=2/3=66\.7% lib=1/1=100\.0%$' || c=1
  [ "$c" = 0 ] || printf '%s\n' "$out" | sed 's/^/     /'
  chk "$c" "ir src ratchet self-test: the gate line prints src= and lib= built/functions=P% (rc=$rc)"
  W="$T/srccov"
  printf 'src=2\nlib=1\n' > "$T/sbase_at"
  out="$(src_ratchet "$T/sbase_at" 2>&1)"; rc=$?
  c=0; [ "$rc" = 0 ] || c=1; ! printf '%s\n' "$out" | grep -q 'NOTE' || c=1
  chk "$c" "ir src ratchet self-test: held at the floor, silently (rc=$rc)"
  printf 'src=3\nlib=1\n' > "$T/sbase_below"
  out="$(src_ratchet "$T/sbase_below" 2>&1)"; rc=$?
  c=0; [ "$rc" = 1 ] || c=1
  printf '%s\n' "$out" | grep -q 'FEWER src/ functions than the baseline: 3 -> 2' || c=1
  printf '%s\n' "$out" | grep -q 'src-coverage-ok: #<issue>' || c=1
  chk "$c" "ir src ratchet self-test: FAIL below the floor, naming the set and how to record a correction (rc=$rc)"
  printf 'src=2\nlib=2\n' > "$T/sbase_below_lib"
  out="$(src_ratchet "$T/sbase_below_lib" 2>&1)"; rc=$?
  c=0; [ "$rc" = 1 ] || c=1; printf '%s\n' "$out" | grep -q 'FEWER lib/ functions' || c=1
  chk "$c" "ir src ratchet self-test: lib/ below its floor fails too (rc=$rc)"
  printf 'src=1\nlib=0\n' > "$T/sbase_above"
  out="$(src_ratchet "$T/sbase_above" 2>&1)"; rc=$?
  c=0; [ "$rc" = 0 ] || c=1
  printf '%s\n' "$out" | grep -q 'NOTE — src/ GREW its builder coverage 1 -> 2; raise the floor' || c=1
  chk "$c" "ir src ratchet self-test: growth passes with a note to raise the floor (rc=$rc)"
  printf 'src=3\n## src-coverage-ok: #1084 — planted: two functions were built wrongly; slice N restores them.\nlib=1\n' > "$T/sbase_ack"
  out="$(src_ratchet "$T/sbase_ack" 2>&1)"; rc=$?
  c=0; [ "$rc" = 0 ] || c=1
  printf '%s\n' "$out" | grep -q 'src/ is 1 BELOW the baseline 3 -> 2, ACKNOWLEDGED' || c=1
  printf '%s\n' "$out" | grep -q '#1084' || c=1
  chk "$c" "ir src ratchet self-test: a cited ack holds the shortfall and prints the reason (rc=$rc)"
  printf 'src=2\n## src-coverage-ok: #1084 — planted.\nlib=1\n' > "$T/sbase_stale"
  out="$(src_ratchet "$T/sbase_stale" 2>&1)"; rc=$?
  c=0; [ "$rc" = 0 ] || c=1; printf '%s\n' "$out" | grep -q 'stale line' || c=1
  chk "$c" "ir src ratchet self-test: an ack excusing nothing is flagged stale (rc=$rc)"
  printf 'src=3\n## src-coverage-ok: it is fine.\nlib=1\n' > "$T/sbase_nocite"
  src_ratchet "$T/sbase_nocite" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "ir src ratchet self-test: an ack citing no issue is refused (rc=$rc)"
  printf 'src=3\n## corpus-coverage-ok: #1 — nope.\nlib=1\n' > "$T/sbase_ackset"
  src_ratchet "$T/sbase_ackset" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "ir src ratchet self-test: an ack naming an unknown set is refused (rc=$rc)"
  printf 'src=x\nlib=1\n' > "$T/sbase_bad"
  src_ratchet "$T/sbase_bad" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "ir src ratchet self-test: a malformed baseline is not a pass (rc=$rc)"
  printf 'src=2\n' > "$T/sbase_nolib"
  src_ratchet "$T/sbase_nolib" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "ir src ratchet self-test: a baseline naming no lib is unusable (rc=$rc)"
  printf 'src=2\nlib=1\nx86_64=5\n' > "$T/sbase_key"
  src_ratchet "$T/sbase_key" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "ir src ratchet self-test: an unknown key is refused, not ignored (rc=$rc)"
  src_ratchet "$T/nope" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "ir src ratchet self-test: no baseline is not a pass (rc=$rc)"
  ## The committed baseline itself parses: a broken one would only show up on the gate machine.
  out="$(src_ratchet "$SRC_BASELINE" 2>&1)"; rc=$?
  chk "$([ "$rc" != 2 ] && echo 0 || echo 1)" "ir src ratchet self-test: the committed scripts/ir_census.src.baseline parses (rc=$rc)"
  # The four selectors must each write their marker exactly once in the tree as committed — the check
  # the gate runs before it believes any count. A renamed marker would read as "selects nothing".
  m_bad=0
  [ "$(grep -cF -- "$(sel_marker x86_64)" "$ROOT/src/lower/isel.al" 2>/dev/null || echo 0)" = 1 ] || m_bad=1
  [ "$(grep -cF -- "$(sel_marker aarch64)" "$ROOT/src/aarch64/isel.al" 2>/dev/null || echo 0)" = 1 ] || m_bad=1
  [ "$(grep -cF -- "$(sel_marker riscv64)" "$ROOT/src/riscv64/isel.al" 2>/dev/null || echo 0)" = 1 ] || m_bad=1
  [ "$(grep -cF -- "$(sel_marker wasm)" "$ROOT/src/wat/isel.al" 2>/dev/null || echo 0)" = 1 ] || m_bad=1
  chk "$m_bad" "ir targets self-test sources: all four selectors write their marker exactly once"

  ## ── #1993: the x86 emission census — planted walks, then the legacy ceiling. ──
  ## A clean plant: a corpus program (its own fn on the IR, an instance and a library fn on legacy),
  ## the self-build (src/ on both paths, the same library fn again, now IR-selected — still legacy, one
  ## function counted once), and a package test walk whose relative rows are attributed to its package.
  x86plant() {
    local d="$T/$1"; rm -rf "$d"; mkdir -p "$d"
    printf '%s\n' '#x86fn ir plain test/p.al:1:1 p::main' '#x86fn legacy instance test/p.al:2:1 p::id[u64]' \
      '#x86fn legacy instance test/p.al:2:1 p::id[u8]' "#x86fn legacy unbuilt $ROOT/target/debug/../../lib/base/v.al:3:5 base__v::grow" \
      '#x86fn-end rows=4 lost=0 legacy=3 unpaired=0' > "$d/c.test_p.al.rows"
    printf '%s\n' '#x86fn ir plain src/main.al:1:1 main::main' '#x86fn legacy selector src/lower.al:9:1 lower::f' \
      "#x86fn ir plain $ROOT/target/x/../../lib/base/v.al:3:5 base__v::grow" '#x86fn legacy entry package.al:22:1 _start' \
      '#x86fn-end rows=4 lost=0 legacy=2 unpaired=0' > "$d/self.rows"
    printf '%s\n' '#x86fn legacy test src/main.al:5:1 main::a test title' '#x86fn-end rows=1 lost=0 legacy=1 unpaired=0' > "$d/t.test_package_q.rows"
    ## Names with spaces and nested brackets, and synthesised functions with no source (a corpus one,
    ## and a library one, placed by its module's name).
    printf '%s\n' '#x86fn legacy instance test/r.al:5:1 r::read[[u8; 16]]' '#x86fn legacy instance test/r.al:5:1 r::read[(u64, u64)]' \
      '#x86fn legacy unbuilt <no source> r::__hoflam7' '#x86fn legacy instance <no source> alloc__vec::__hoflam9[u64;u64]' \
      '#x86fn-end rows=4 lost=0 legacy=4 unpaired=0' > "$d/c.test_r.al.rows"
    printf 'test/package/q' > "$d/t.test_package_q.base"
    ## A pilot's walk (#2013): its own rows, and a lib/ function no other walk reaches, are `pilots`.
    printf '%s\n' '#x86fn legacy test src/tests.al:3:1 tests::parses' '#x86fn ir plain src/main.al:1:1 main::f' \
      "#x86fn legacy instance $ROOT/target/debug/../../lib/base/v.al:9:1 base__v::push[J]" \
      '#x86fn-end rows=3 lost=0 legacy=2 unpaired=0' > "$d/t.pilots_j.rows"
    printf 'pilots/j' > "$d/t.pilots_j.base"
  }
  x86plant x86clean
  x86_collect "$T/x86clean"; out="$(x86_report "$T/x86clean" 2>&1)"
  c=0
  [ ! -s "$T/x86clean/x86fn.bad" ] || c=1
  printf '%s\n' "$out" | grep -qE '^  src/ +3 +1 +2  entry=1 selector=1$' || c=1
  printf '%s\n' "$out" | grep -qE '^  lib/ +2 +0 +2  instance=1 unbuilt=1$' || c=1
  printf '%s\n' "$out" | grep -qE '^  corpus +7 +1 +6  instance=4 test=1 unbuilt=1$' || c=1
  printf '%s\n' "$out" | grep -qE '^  pilots +3 +1 +2  instance=1 test=1$' || c=1
  printf '%s\n' "$out" | grep -qF 'generic instances: 6 emitted, 0 IR-selected; templates: 4, covered (every instance IR-selected) 0' || c=1
  [ "$(tr '\n' ' ' < "$T/x86clean/x86legacy.txt")" = "src=2 lib=2 corpus=6 pilots=2 refused=0 refused-expected=0 " ] || c=1
  [ "$c" = 0 ] || { printf '%s\n' "$out" | sed 's/^/     /'; cat "$T/x86clean/x86fn.bad" 2>/dev/null | sed 's/^/     bad: /'; }
  chk "$c" "x86 census self-test: per set and cause, a function once per set, legacy wins, lib/ resolved, package rows attributed, spaced names and <no source> placed"
  ## A broken channel is refused by name, never counted as fewer functions.
  x86plant x86lost; sed -i.bak 's/^#x86fn-end rows=4 lost=0 legacy=2 unpaired=0$/#x86fn-end rows=4 lost=1 legacy=2 unpaired=0/' "$T/x86lost/self.rows"
  x86_collect "$T/x86lost"; c=0; grep -q '^self: the channel lost 1 rows$' "$T/x86lost/x86fn.bad" || c=1
  chk "$c" "x86 census self-test: a walk that lost a row is broken, by name"
  x86plant x86trail; sed -i.bak '/^#x86fn-end/d' "$T/x86trail/c.test_p.al.rows"
  x86_collect "$T/x86trail"; c=0; grep -q '^c.test_p.al: no #x86fn-end trailer after 4 rows$' "$T/x86trail/x86fn.bad" || c=1
  chk "$c" "x86 census self-test: a walk with no trailer (it died mid-emission) is broken, by name"
  x86plant x86count; sed -i.bak '2d' "$T/x86count/self.rows"
  x86_collect "$T/x86count"; c=0; grep -q '^self: the trailer counts 4 rows, the channel holds 3$' "$T/x86count/x86fn.bad" || c=1
  chk "$c" "x86 census self-test: a trailer disagreeing with its rows is broken, by name"
  x86plant x86noset; printf '%s\n' '#x86fn legacy unbuilt /elsewhere/x.al:1:1 x::f' '#x86fn-end rows=1 lost=0 legacy=1 unpaired=0' > "$T/x86noset/c.test_z.al.rows"
  sed -i.bak 's/^#x86fn-end rows=4 lost=0 legacy=2 unpaired=0$/#x86fn-end rows=4 lost=2 legacy=2 unpaired=0/' "$T/x86noset/self.rows"
  x86_collect "$T/x86noset"; c=0; grep -q '^a row whose file is in no set: ' "$T/x86noset/x86fn.bad" || c=1
  grep -q '^self: the channel lost 2 rows$' "$T/x86noset/x86fn.bad" || c=1
  chk "$c" "x86 census self-test: a row in no set is reported, not dropped, beside a broken walk"
  ## The ceiling: held at the line; a PLANTED extra legacy emission turns it red; a fall is a note.
  x86plant x86plus
  printf '%s\n' '#x86fn ir plain src/main.al:1:1 main::main' '#x86fn legacy selector src/lower.al:9:1 lower::f' \
    "#x86fn ir plain $ROOT/target/x/../../lib/base/v.al:3:5 base__v::grow" '#x86fn legacy entry package.al:22:1 _start' \
    '#x86fn legacy unbuilt src/lower.al:40:1 lower::g' '#x86fn-end rows=5 lost=0 legacy=3 unpaired=0' > "$T/x86plus/self.rows"
  x86_collect "$T/x86plus"; x86_report "$T/x86plus" >/dev/null 2>&1
  printf 'src=2\nlib=2\ncorpus=6\npilots=2\nrefused=0\n' > "$T/xbase"
  W="$T/x86clean"; out="$(x86legacy_ratchet "$T/xbase" 2>&1)"; rc=$?
  chk "$([ "$rc" = 0 ] && [ -z "$out" ] && echo 0 || echo 1)" "x86 legacy ratchet self-test: held at the ceiling, silently (rc=$rc)"
  W="$T/x86plus"; out="$(x86legacy_ratchet "$T/xbase" 2>&1)"; rc=$?
  c=0; [ "$rc" = 1 ] || c=1
  printf '%s\n' "$out" | grep -q 'MORE src functions through the legacy emitter than the ceiling: 2 -> 3' || c=1
  printf '%s\n' "$out" | grep -q 'src-legacy-ok: #<issue>' || c=1
  ## The pilots' ceiling holds on its own: one legacy function above it is red, and names the set.
  W="$T/x86clean"; printf 'src=2\nlib=2\ncorpus=6\npilots=1\nrefused=0\n' > "$T/xbase_pilots"
  out2="$(x86legacy_ratchet "$T/xbase_pilots" 2>&1)" && c=1
  printf '%s\n' "$out2" | grep -q 'MORE pilots functions through the legacy emitter than the ceiling: 1 -> 2' || c=1
  W="$T/x86plus"
  chk "$c" "x86 legacy ratchet self-test: a PLANTED extra legacy emission turns it red, naming the set (rc=$rc)"
  printf 'src=2\n## src-legacy-ok: #1084 — planted: lower::g was miscompiled by the selector and is refused now.\nlib=2\ncorpus=6\npilots=2\nrefused=0\n' > "$T/xbase_ack"
  out="$(x86legacy_ratchet "$T/xbase_ack" 2>&1)"; rc=$?
  c=0; [ "$rc" = 0 ] || c=1; printf '%s\n' "$out" | grep -q 'src is 1 ABOVE the ceiling 2 -> 3, ACKNOWLEDGED' || c=1
  chk "$c" "x86 legacy ratchet self-test: a cited ack holds the excess and prints it (rc=$rc)"
  printf 'src=2\n## src-legacy-ok: it is fine.\nlib=2\ncorpus=6\npilots=2\nrefused=0\n' > "$T/xbase_nocite"
  x86legacy_ratchet "$T/xbase_nocite" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "x86 legacy ratchet self-test: an ack citing no issue is refused (rc=$rc)"
  printf 'src=4\nlib=2\ncorpus=6\npilots=2\nrefused=0\n' > "$T/xbase_fell"
  out="$(x86legacy_ratchet "$T/xbase_fell" 2>&1)"; rc=$?
  c=0; [ "$rc" = 0 ] || c=1; printf '%s\n' "$out" | grep -q 'NOTE — src FELL 4 -> 3; lower the ceiling' || c=1
  chk "$c" "x86 legacy ratchet self-test: a fall passes with a note to lower the ceiling (rc=$rc)"
  printf 'src=2\nlib=1\n' > "$T/xbase_nocorpus"
  x86legacy_ratchet "$T/xbase_nocorpus" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "x86 legacy ratchet self-test: a baseline naming no corpus is unusable (rc=$rc)"
  printf 'src=2\nlib=x\ncorpus=6\npilots=2\nrefused=0\n' > "$T/xbase_bad"
  x86legacy_ratchet "$T/xbase_bad" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "x86 legacy ratchet self-test: a malformed baseline is not a pass (rc=$rc)"
  x86legacy_ratchet "$T/nope" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "x86 legacy ratchet self-test: no baseline is not a pass (rc=$rc)"
  W="$T/x86clean"; out="$(x86legacy_ratchet "$X86_BASELINE" 2>&1)"; rc=$?
  chk "$([ "$rc" != 2 ] && echo 0 || echo 1)" "x86 legacy ratchet self-test: the committed scripts/ir_census.x86legacy.baseline parses (rc=$rc)"
  printf 'src=2\nlib=2\ncorpus=6\npilots=2\n' > "$T/xbase_norefused"
  x86legacy_ratchet "$T/xbase_norefused" >/dev/null 2>&1; rc=$?
  chk "$([ "$rc" = 2 ] && echo 0 || echo 1)" "x86 legacy ratchet self-test: a baseline naming no refused count is unusable (rc=$rc)"
  ## #2013: `emit_fn` counts its own entries. A PLANTED aliased caller (`ef := emit_fn; ef(…)`) enters it
  ## and writes no row: the trailer then counts one legacy entry more than the channel holds.
  x86plant x86alias; sed -i.bak 's/^#x86fn-end rows=4 lost=0 legacy=2 unpaired=0$/#x86fn-end rows=4 lost=0 legacy=3 unpaired=1/' "$T/x86alias/self.rows"
  x86_collect "$T/x86alias"; c=0
  grep -q '^self: emit_fn was entered 3 times, the channel holds 2 legacy rows (a caller that writes no row)$' "$T/x86alias/x86fn.bad" || c=1
  [ "$(wc -l < "$T/x86alias/x86fn.bad" | tr -d ' ')" = 1 ] || c=1
  chk "$c" "x86 census self-test: a PLANTED aliased emit_fn caller (an entry with no row) breaks its walk, by name"
  x86plant x86oldtrail; sed -i.bak 's/^#x86fn-end rows=4 lost=0 legacy=2 unpaired=0$/#x86fn-end rows=4 lost=0 legacy=2/' "$T/x86oldtrail/self.rows"
  x86_collect "$T/x86oldtrail"; c=0; grep -q "^self: malformed trailer '#x86fn-end rows=4 lost=0 legacy=2'$" "$T/x86oldtrail/x86fn.bad" || c=1
  chk "$c" "x86 census self-test: a trailer without the unpaired count is malformed, not trusted"
  ## A walk that failed before emission (an empty channel) is broken, never a walk that emitted nothing.
  x86plant x86empty; : > "$T/x86empty/t.test_package_q.rows"
  x86_collect "$T/x86empty"; c=0
  grep -q '^t.test_package_q: the channel is empty: the walk ended before its emission did$' "$T/x86empty/x86fn.bad" || c=1
  chk "$c" "x86 census self-test: a PLANTED test walk that failed before emission is broken, by name"
  ## Review of #2019: a legacy row with no `emit_fn` call and a call with no row cancel out in the
  ## totals (legacy=2, 2 rows); the pairing count still breaks the walk, by name.
  x86plant x86pair; sed -i.bak 's/^#x86fn-end rows=4 lost=0 legacy=2 unpaired=0$/#x86fn-end rows=4 lost=0 legacy=2 unpaired=2/' "$T/x86pair/self.rows"
  x86_collect "$T/x86pair"; c=0
  grep -q '^self: 2 legacy rows and emit_fn entries are unpaired ' "$T/x86pair/x86fn.bad" || c=1
  [ "$(wc -l < "$T/x86pair/x86fn.bad" | tr -d ' ')" = 1 ] || c=1
  chk "$c" "x86 census self-test: a PLANTED rowless call cancelling an entryless row is unpaired, by name"
  ## Review of #2019: the background test walk must finish and leave a channel per listed source. A
  ## PLANTED test walk that died after the self-build (rc 137, no tests.secs) with one listed source
  ## never walked is broken by name; an empty `tests.list` is broken too.
  x86plant x86tests; printf 'p\tpilots/j\np\ttest/package/q\nf\ttest/m.al\n' > "$T/x86tests/tests.list"
  : > "$T/x86tests/walks.bad"; x86_tests_check "$T/x86tests" 137; x86_collect "$T/x86tests"; c=0
  grep -qx 'tests: the background walks exited rc=137' "$T/x86tests/x86fn.bad" || c=1
  grep -qx 'tests: the test walk did not finish (no tests.secs)' "$T/x86tests/x86fn.bad" || c=1
  grep -qx 't.test_m.al: no test walk recorded' "$T/x86tests/x86fn.bad" || c=1
  [ "$(wc -l < "$T/x86tests/x86fn.bad" | tr -d ' ')" = 3 ] || c=1
  x86plant x86tdone; printf 'p\tpilots/j\np\ttest/package/q\n' > "$T/x86tdone/tests.list"; echo 2 > "$T/x86tdone/tests.secs"
  : > "$T/x86tdone/walks.bad"; x86_tests_check "$T/x86tdone" 0; x86_collect "$T/x86tdone"
  [ ! -s "$T/x86tdone/x86fn.bad" ] || c=1
  x86plant x86tnop; printf 'p\ttest/package/q\n' > "$T/x86tnop/tests.list"; echo 2 > "$T/x86tnop/tests.secs"
  : > "$T/x86tnop/walks.bad"; x86_tests_check "$T/x86tnop" 0; x86_collect "$T/x86tnop"
  grep -q '^tests: no pilot @test source listed' "$T/x86tnop/x86fn.bad" || c=1
  x86plant x86tnone; : > "$T/x86tnone/tests.list"; echo 0 > "$T/x86tnone/tests.secs"
  : > "$T/x86tnone/walks.bad"; x86_tests_check "$T/x86tnone" 0; x86_collect "$T/x86tnone"
  grep -q '^tests: no @test source listed ' "$T/x86tnone/x86fn.bad" || c=1
  [ "$c" = 0 ] || cat "$T"/x86t*/x86fn.bad | sed 's/^/     bad: /'
  chk "$c" "x86 census self-test: a PLANTED missing test walk (job died, no completion marker, a listed source with no channel), a list naming no pilot and an empty test list are broken, by name; a finished one is clean"
  ## #2087: the background job's exit comes from its `bg.rc`, never from `wait`. Each PLANTED job's
  ## status is LOST: an inner subshell starts it and reaps it, so to the shell that reads it `wait`
  ## answers 127, "not a child of this shell", for a job that ran to its end — as when bash drops a
  ## reaped job's saved status. The census still reads its real exit: 0, 3, and `none` (killed by a
  ## signal before it could write one, which x86_tests_check names). The stub replaces x86_bg_walks in
  ## the subshell only.
  bgw="$T/x86bgwait"; rm -rf "$bgw"; mkdir -p "$bgw"
  for plant in ok:0 three:3 killed:none; do
    ( W="$bgw/${plant%%:*}"
      case "${plant%%:*}" in
        ok) x86_bg_walks() { :; } ;;
        three) x86_bg_walks() { return 3; } ;;
        killed) x86_bg_walks() { kill -KILL "$BASHPID"; } ;;
      esac
      ( x86_bg_start; wait "$X86_BG" 2>/dev/null; echo "$X86_BG" > "$W/pid" ) 2>/dev/null
      pid="$(cat "$W/pid")"
      wait "$pid" 2>/dev/null; echo "$?" > "$W/second.wait"
      x86_bg_wait "$W/x86" "$pid"; echo "$X86_BG_RC" > "$W/read.rc"
      : > "$W/x86/walks.bad"; x86_tests_check "$W/x86" "$X86_BG_RC" )
  done
  c=0
  for plant in ok:0 three:3 killed:none; do
    d="$bgw/${plant%%:*}"
    [ "$(cat "$d/second.wait" 2>/dev/null)" = 127 ] || c=1
    [ "$(cat "$d/read.rc" 2>/dev/null)" = "${plant#*:}" ] || c=1
  done
  ! grep -q '^tests: the background walks' "$bgw/ok/x86/walks.bad" || c=1
  grep -qx 'tests: the background walks exited rc=3' "$bgw/three/x86/walks.bad" || c=1
  grep -qx 'tests: the background walks wrote no bg.rc; they did not run to their end' "$bgw/killed/x86/walks.bad" || c=1
  [ "$c" = 0 ] || for d in "$bgw"/*; do echo "     bad: $(basename "$d") second wait $(cat "$d/second.wait" 2>/dev/null), read $(cat "$d/read.rc" 2>/dev/null)"; done
  chk "$c" "x86 census self-test: a PLANTED lost wait status (wait answers 127) still reads the job's own bg.rc — 0 clean, 3 broken, none (killed) broken by name (#2087)"
  ## The corpus walks by exit code: 0 a walk (an absent channel is broken by x86_collect), 124 and a
  ## signal broken by name, any other exit a refusal held by the `refused` ceiling; a missing run broken.
  cw="$T/x86corpus"; rm -rf "$cw"; mkdir -p "$cw/x86"
  printf '%s\n' test/a.al test/b.al test/c.al test/d.al test/e.al test/f.al test/g.al test/h.al test/i.al test/j.al test/k.al > "$cw/list"
  ## #2072: what each refused program's fixture states, under a planted root. b states nothing; c states
  ## `reject` (expected); h states `reject` unscoped but `run` for x86_64 (the scoped line wins: not
  ## expected); i states `run 0` (a program that should run and is refused: held); j states `reject`
  ## for x86_64 only (expected). A refused program whose file is absent states nothing.
  mkdir -p "$cw/root/test"; m='main := fn() -> u64 { return 0 }'
  printf '%s\n' "$m" > "$cw/root/test/b.al"
  printf '%s\n' "$m" '## expect: reject "planted"' > "$cw/root/test/c.al"
  printf '%s\n' "$m" '## expect: reject' '## expect(x86_64): run 0' > "$cw/root/test/h.al"
  printf '%s\n' "$m" '## expect: run 0' > "$cw/root/test/i.al"
  printf '%s\n' "$m" '## expect(x86_64): reject' > "$cw/root/test/j.al"
  printf '1 2\n' > "$cw/s.x86_64.test_h.al.n"; printf '0 1\n' > "$cw/s.x86_64.test_i.al.n"; printf '0 1\n' > "$cw/s.x86_64.test_j.al.n"
  printf '0 1\n' > "$cw/s.x86_64.test_k.al.n"
  printf '1 0\n' > "$cw/s.x86_64.test_a.al.n"; printf '%s\n' '#x86fn ir plain test/a.al:1:1 a::main' '#x86fn-end rows=1 lost=0 legacy=0 unpaired=0' > "$cw/s.x86_64.test_a.al.x86fn"
  printf '0 1\n' > "$cw/s.x86_64.test_b.al.n"; printf '%s\n' '#x86fn legacy unbuilt test/b.al:1:1 b::f' > "$cw/s.x86_64.test_b.al.x86fn"
  printf '0 40\n' > "$cw/s.x86_64.test_c.al.n"
  printf '0 124\n' > "$cw/s.x86_64.test_d.al.n"
  printf '0 139\n' > "$cw/s.x86_64.test_e.al.n"
  printf '0 0\n' > "$cw/s.x86_64.test_f.al.n"
  ( W="$cw"; x86_corpus_walks "$cw/list" "$cw/x86" "$cw/root" ); x86_collect "$cw/x86"; out="$(x86_report "$cw/x86" 2>&1)"
  c=0
  [ "$(tr '\n' ' ' < "$cw/x86/corpus.refused")" = "test/b.al test/h.al test/i.al test/k.al " ] || c=1
  [ "$(tr '\n' ' ' < "$cw/x86/corpus.refused-expected")" = "test/c.al test/j.al " ] || c=1
  printf '%s\n' "$out" | grep -qE '^  refused +4 programs x86_64 refused with no stated refusal' || c=1
  printf '%s\n' "$out" | grep -qE '^  refused +2 programs x86_64 refused as their `## expect:` states \(refused-expected; reported only\)' || c=1
  grep -q '^c.test_d.al: the x86_64 run timed out (rc=124); its rows are not counted$' "$cw/x86/x86fn.bad" || c=1
  grep -q '^c.test_e.al: the x86_64 run died by a signal (rc=139); its rows are not counted$' "$cw/x86/x86fn.bad" || c=1
  grep -q '^c.test_g.al: no x86_64 run recorded$' "$cw/x86/x86fn.bad" || c=1
  grep -q '^c.test_f.al: the channel is empty: ' "$cw/x86/x86fn.bad" || c=1
  [ "$(wc -l < "$cw/x86/x86fn.bad" | tr -d ' ')" = 4 ] || c=1
  grep -qx 'refused=4' "$cw/x86/x86legacy.txt" || c=1; grep -qx 'refused-expected=2' "$cw/x86/x86legacy.txt" || c=1
  [ "$c" = 0 ] || sed 's/^/     bad: /' "$cw/x86/x86fn.bad"
  chk "$c" "x86 census self-test: corpus walks by exit code — refusals counted, a timeout, a signal, a missing run and an empty channel broken by name; a refusal its fixture states counted apart (#2072)"
  ## A program that stops emitting raises `refused`, which the ceiling holds.
  W="$cw/x86"; printf 'src=0\nlib=0\ncorpus=0\npilots=0\nrefused=3\n' > "$T/xbase_ref"; out="$(x86legacy_ratchet "$T/xbase_ref" 2>&1)"; rc=$?
  c=0; [ "$rc" = 1 ] || c=1; printf '%s\n' "$out" | grep -q 'refuses MORE corpus programs than the ceiling: 3 -> 4' || c=1
  chk "$c" "x86 legacy ratchet self-test: a PLANTED newly refused corpus program turns it red (rc=$rc)"
  ## #2072, both ways. The two PLANTED refusals their fixtures state (c, j) do not move `refused`: a
  ## ceiling at the four unstated ones holds, silently. A PLANTED program that should run (`expect: run`)
  ## and is refused does move it: without i the ceiling is 3, and the plant turns it red (above).
  printf 'src=0\nlib=0\ncorpus=0\npilots=0\nrefused=4\n' > "$T/xbase_refexp"; out="$(x86legacy_ratchet "$T/xbase_refexp" 2>&1)"; rc=$?
  chk "$([ "$rc" = 0 ] && [ -z "$out" ] && echo 0 || echo 1)" "x86 legacy ratchet self-test: PLANTED refusals that their fixtures state leave the refused ceiling held (rc=$rc)"
  cw2="$T/x86corpus_run"; rm -rf "$cw2"; mkdir -p "$cw2/x86"; cp -R "$cw/root" "$cw2/root"; cp "$cw"/s.x86_64.* "$cw2/"
  printf '%s\n' test/a.al test/b.al test/c.al test/h.al test/j.al test/k.al > "$cw2/list"
  ( W="$cw2"; x86_corpus_walks "$cw2/list" "$cw2/x86" "$cw2/root" ); ( x86_report "$cw2/x86" >/dev/null 2>&1 )
  W="$cw2/x86"; out="$(x86legacy_ratchet "$T/xbase_ref" 2>&1)"; rc0=$?
  W="$cw/x86"; out="$(x86legacy_ratchet "$T/xbase_ref" 2>&1)"; rc=$?
  c=0; [ "$rc0" = 0 ] || c=1; [ "$rc" = 1 ] || c=1; printf '%s\n' "$out" | grep -q 'ceiling: 3 -> 4' || c=1
  chk "$c" "x86 legacy ratchet self-test: a PLANTED refused program whose fixture expects a run raises refused (without it rc=$rc0, with it rc=$rc)"
  ## No refused program states a refusal: every one stays counted (an empty statement list is not
  ## "all of them stated").
  cw3="$T/x86corpus_none"; rm -rf "$cw3"; mkdir -p "$cw3/x86"; cp -R "$cw/root" "$cw3/root"; cp "$cw"/s.x86_64.* "$cw3/"
  printf '%s\n' test/a.al test/b.al test/i.al test/k.al > "$cw3/list"
  ( W="$cw3"; x86_corpus_walks "$cw3/list" "$cw3/x86" "$cw3/root" ); ( x86_report "$cw3/x86" >/dev/null 2>&1 )
  c=0; [ "$(tr '\n' ' ' < "$cw3/x86/corpus.refused")" = "test/b.al test/i.al test/k.al " ] || c=1
  [ ! -s "$cw3/x86/corpus.refused-expected" ] || c=1
  grep -qx 'refused=3' "$cw3/x86/x86legacy.txt" || c=1; grep -qx 'refused-expected=0' "$cw3/x86/x86legacy.txt" || c=1
  chk "$c" "x86 census self-test: with NO stated refusal among the refused programs, every one is held by refused"
  printf 'src=0\nlib=0\ncorpus=0\npilots=0\nrefused=4\nrefused-expected=2\n' > "$T/xbase_refexp_held"
  out="$(x86legacy_ratchet "$T/xbase_refexp_held" 2>&1)"; rc=$?
  c=0; [ "$rc" = 2 ] || c=1; printf '%s\n' "$out" | grep -q 'refused-expected is reported only' || c=1
  chk "$c" "x86 legacy ratchet self-test: a baseline holding refused-expected is refused, by name — it holds no ceiling (rc=$rc)"
  ## A `#` line is prose, not a held number: it names the programs a ceiling accepts and says why each
  ## refusal is right. It must pass at the ceiling, and must not hide a rise (#2019).
  { printf '# planted prose: two refusals, both right.\n'; grep -v '^refused-expected=' "$cw/x86/x86legacy.txt"; } > "$T/xbase_prose"
  out="$(x86legacy_ratchet "$T/xbase_prose" 2>&1)"; rc=$?
  chk "$([ "$rc" = 0 ] && [ -z "$out" ] && echo 0 || echo 1)" "x86 legacy ratchet self-test: a # comment is prose, read and not counted (rc=$rc)"
  { printf '# planted prose beside a ceiling one below the measurement.\n'; printf 'src=0\nlib=0\ncorpus=0\npilots=0\nrefused=3\n'; } > "$T/xbase_prose_rise"
  out="$(x86legacy_ratchet "$T/xbase_prose_rise" 2>&1)"; rc=$?
  c=0; [ "$rc" = 1 ] || c=1; printf '%s\n' "$out" | grep -q 'refuses MORE corpus programs than the ceiling: 3 -> 4' || c=1
  chk "$c" "x86 legacy ratchet self-test: a # comment does not hide a rise (rc=$rc)"
  ## `emit_fn` counts its entry as its first statement, and that is its only census call.
  c=0
  awk '/^pub emit_fn := fn\(/ { getline; while ($0 ~ /^ *##/) getline; if ($0 ~ /^  x86fn_legacy_entry\(\)$/) ok = 1 } END { exit !ok }' "$ROOT/src/lower.al" || c=1
  [ "$(grep -c 'x86fn_legacy_entry()' "$ROOT/src/lower.al")" = 1 ] || c=1
  chk "$c" "x86 census self-test sources: emit_fn's first statement counts its entry, once"
  echo "ir_census self-test: $st_n checks, $st_fail failed"
  [ "$st_fail" = 0 ] || exit 1
  exit 0
fi

[ -x "$AL" ] || { echo "ir_census: no compiler at $AL (build it first)" >&2; exit 2; }
# Absolute: the test walk runs a package's tests from inside its directory.
case "$AL" in /*) ;; *) AL="$(cd "$(dirname "$AL")" && pwd)/$(basename "$AL")" ;; esac
W="$(mktemp -d)"
# The background walks (`x86_bg_start`) die with the census, with every descendant (`x86_kill_tree`).
# So do the lib/ and src/ walks (`MODULE_WALKS`, #2073).
MODULE_WALKS=""
trap '[ -z "$X86_BG" ] || { x86_kill_tree "$X86_BG"; wait "$X86_BG" 2>/dev/null; }; for p in $MODULE_WALKS; do x86_kill_tree "$p"; wait "$p" 2>/dev/null; done; rm -rf "$W"' EXIT

# The verb must exist and prove itself before its numbers mean anything: a compiler without the
# builder, or one whose verifier refuses nothing, would print a census of nothing.
"$AL" ir --self-test > "$W/selftest" 2>&1
st_rc=$?
if [ "$st_rc" != 0 ] || ! grep -q '^ir self-test: [0-9]* passed, 0 failed$' "$W/selftest"; then
  echo "ir_census: \`alatyr ir --self-test\` failed (rc=$st_rc) — no census taken" >&2
  cat "$W/selftest" >&2
  exit 1
fi
grep '^ir self-test: ' "$W/selftest"
# #2013: the self-build and the test walk of the x86 emission census start now, beside the corpus passes.
[ "$TARGETS" = 1 ] && census_measures x86_64 && x86_bg_start
# Each phase's wall seconds, printed last as `ir census phases:` (#2073: what a part's time is made of).
PHASES=""; ph_t0=$SECONDS
phase() { PHASES="$PHASES $1=$((SECONDS - ph_t0))s"; ph_t0=$SECONDS; }

git ls-files 'test/*.al' | sort -u > "$W/corpus.list"
ncorpus=$(wc -l < "$W/corpus.list" | tr -d ' ')
[ "$ncorpus" -gt 0 ] || { echo "ir_census: no corpus sources" >&2; exit 2; }
export AL W
analyse_rc=0
if census_verifies; then
# ---- lib/ and src/: one raw-module walk each, in the background beside the corpus pass (#2073) ----
# Each walk is ONE process over its whole set, so it uses one core. Run after the corpus pass, the src/
# walk alone kept three of a gate runner's four cores idle for most of the slice. Each writes its own
# exit to `<set>.rc` (through a rename, last) and its seconds to `<set>.secs`; `wait`'s status is not
# read (#2087), and a walk that left no `<set>.rc` reads `missing`, which analyse fails.
module_walk() {
  local set="$1" t0=$SECONDS
  xargs "$AL" ir --modules < "$W/$set.list" > "$W/$set.out" 2> "$W/$set.err"
  echo "$?" > "$W/$set.rc.tmp" && mv "$W/$set.rc.tmp" "$W/$set.rc"
  echo $((SECONDS - t0)) > "$W/$set.secs"
}
git ls-files 'lib/*.al' 'lib/**/*.al' | sort -u > "$W/lib.list"
git ls-files 'src/*.al' 'src/**/*.al' | sort -u > "$W/src.list"
module_walk src & MODULE_WALKS="$!"
module_walk lib & MODULE_WALKS="$MODULE_WALKS $!"

# ---- corpus: one `alatyr ir <file>` per tracked program ----
one() {
  f="$1"
  key=$(printf '%s' "$f" | tr '/' '_')
  timeout 60 "$AL" ir "$f" > "$W/c.$key.out" 2>"$W/c.$key.err"
  echo "$? $f" > "$W/c.$key.rc"
}
export -f one
xargs -P "$JOBS" -I{} bash -c 'one "$@"' _ {} < "$W/corpus.list"
phase corpus-ir
for p in $MODULE_WALKS; do wait "$p" 2>/dev/null; done
MODULE_WALKS=""
for set in lib src; do [ -f "$W/$set.rc" ] || echo missing > "$W/$set.rc"; done
phase lib-src-wait
PHASES="$PHASES (lib-walk=$(cat "$W/lib.secs" 2>/dev/null || echo '?')s src-walk=$(cat "$W/src.secs" 2>/dev/null || echo '?')s)"

analyse "$W" || analyse_rc=$?

# ---- the builder's coverage of src/ and lib/, held (`--gate`) or written (`--ratchet-write`) ----
if [ "$RATCHET_WRITE" = 1 ]; then
  printf 'src=%s\nlib=%s\n' "$(set_built src)" "$(set_built lib)" > "$SRC_BASELINE" || exit 2
  echo "ir src ratchet: WROTE $SRC_BASELINE ($(tr '\n' ' ' < "$SRC_BASELINE"))"
elif [ "$GATE" = 1 ]; then
  if src_ratchet "$SRC_BASELINE"; then
    echo "ir src ratchet: src/ and lib/ builder coverage at or above the baseline ($(grep -v '^##' "$SRC_BASELINE" | tr '\n' ' ' | sed 's/ *$//'))"
  else
    echo "*** ir src ratchet: FAIL — the builder's coverage of src/ or lib/ (above) ***"; analyse_rc=1
  fi
fi
fi

# ---- per-backend coverage (`--targets`): every backend of this part (`--part verify` has none) ----
if [ "$TARGETS" = 1 ] && [ -n "$CENSUS_BES" ]; then
  # Before any count means anything: each selector must exist and write its marker, exactly once. A
  # renamed marker would silently read as "this backend selects nothing", and a marker written twice per
  # function would double the count. Both are checked here, in the source, not inferred from output.
  sel_ok=1
  for be in $CENSUS_BES; do
    case "$be" in
      x86_64) sf="src/lower/isel.al" ;;
      wasm)   sf="src/wat/isel.al" ;;
      *)      sf="src/$be/isel.al" ;;
    esac
    [ -f "$sf" ] || { echo "ir targets: no selector at $sf" >&2; sel_ok=0; continue; }
    n=$(grep -cF -- "$(sel_marker "$be")" "$sf" || true)
    [ "$n" = 1 ] || { echo "ir targets: $sf writes its selection marker $n times, want exactly 1" >&2; sel_ok=0; }
  done
  if [ "$sel_ok" = 1 ]; then
    targets "$W/corpus.list"
    trc=0; targets_report || trc=$?
    # #1993: what x86_64 still emits through `emit_fn`, from the x86_64 pass above plus the self-build
    # and the test walk.
    x86rc=0
    if census_measures x86_64; then
      x86_walks "$W/corpus.list" || x86rc=1
      phase x86-walks-wait
      x86_collect "$W/x86"
      x86_report "$W/x86"
      cp "$W/x86/x86legacy.txt" "$W/x86legacy.txt"
      [ -s "$W/x86/x86fn.bad" ] && x86rc=1
    fi
    if [ "$RATCHET_WRITE" = 1 ]; then
      awk -F'\t' '{print $1"="$4}' "$W/targets.txt" > "$BASELINE" || exit 2
      echo "ir targets ratchet: WROTE $BASELINE ($(tr '\n' ' ' < "$BASELINE"))"
      [ "$x86rc" = 0 ] || { echo "x86 legacy ratchet: NOT written — the measurement is broken (above)" >&2; exit 2; }
      grep -v '^refused-expected=' "$W/x86legacy.txt" > "$X86_BASELINE" || exit 2
      echo "x86 legacy ratchet: WROTE $X86_BASELINE ($(tr '\n' ' ' < "$X86_BASELINE"))"
      exit 0
    fi
    if [ "$GATE" = 1 ] && census_measures x86_64; then
      echo "x86 legacy gate: $(tr '\n' ' ' < "$W/x86legacy.txt")total=$(awk -F= '$1 != "refused" && $1 != "refused-expected" {s += $2} END {print s + 0}' "$W/x86legacy.txt")"
      if [ "$x86rc" != 0 ]; then
        echo "*** x86 legacy gate: FAIL — the emission census is incomplete (a broken walk, or the self-build, above) ***"
        analyse_rc=1
      elif ! x86legacy_ratchet "$X86_BASELINE"; then
        echo "*** x86 legacy gate: FAIL — x86_64 emits more functions through the legacy emitter (above) ***"; analyse_rc=1
      else
        echo "x86 legacy gate: every set at or below its legacy ceiling ($(grep -E '^(src|lib|corpus|pilots|refused)=' "$X86_BASELINE" | tr '\n' ' ' | sed 's/ *$//'))"
      fi
    fi
    if [ "$GATE" = 1 ]; then
      if [ "$trc" != 0 ]; then
        echo "*** ir targets gate: FAIL — a backend takes NOTHING from the shared IR (docs/ir.md §6) ***"
        analyse_rc=1
      elif ! targets_ratchet "$BASELINE"; then
        echo "*** ir targets gate: FAIL — a backend lost IR coverage (above) ***"; analyse_rc=1
      else
        echo "ir targets gate: all four backends lower from the shared IR, at or above the baseline"
      fi
    fi
  else
    echo "*** ir targets: FAIL — a selector or its marker is missing, so no coverage number means anything ***"
    [ "$GATE" = 1 ] && analyse_rc=1
  fi
fi

echo "ir census phases (part $PART, --jobs $JOBS):$PHASES$( [ -f "$W/x86/self.secs" ] && printf ' x86-self-build=%ss (background)' "$(cat "$W/x86/self.secs")")"
exit $analyse_rc

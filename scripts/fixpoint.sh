#!/usr/bin/env bash
# scripts/fixpoint.sh — the TOOL-1 reproducible-build check for the self-hosted Alatyr compiler.
#
#   seed     = seed/alatyr  (a FROZEN, static self-host binary — the bootstrap)
#   Stage1   = target/debug/alatyr (the seed builds the tree under the debug profile)
#   Stage2   = Stage1 builds the tree again
#   FIXPOINT <=>  seed, Stage1, Stage2 all emit BYTE-IDENTICAL GAS for the tree
#
# It also asserts the committed seed is CURRENT (its emission == Stage1's — i.e. seed/ matches src/)
# and that a self-built compiler builds + links + runs an arbitrary program standalone (no seed at
# runtime). Run inside the dev shell (`nix develop`) so `as`/`ld` are on PATH.  Exit 0 = fixpoint.
#
# And it checks, BEFORE building anything, that `seed/VERSION`'s CURRENT SEED block actually describes
# the committed seed. That correspondence used to be maintained entirely by hand, on the one file the
# whole trust chain rests on: a promotion that forgot to update the block left the journal quietly
# describing a different compiler, and the mistake surfaced only when somebody tried to explain a
# reproducibility failure months later. It costs one sha256sum and no build, so it runs first.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1
SEED="$ROOT/seed/alatyr"
M="$ROOT/package.al"
[ -x "$SEED" ] || { echo "FAIL: no seed at $SEED"; exit 1; }
step() { printf '=== %s ===\n' "$1"; }

# ---------------------------------------------------------------------------------------------
# THE SEED-IDENTITY DECIDER, and its gate of the gate (issue #600).
#
# Everything below is one function so that a self-test can drive the REAL decision. It was this
# file's uncovered decider: `scripts/fixpoint.sh` had no self-test of any kind, and the
# `package.al` <-> `seed/VERSION` cross-check AGENTS.md leans on was asserted in prose only.
# Measured on the parent, with `package.al` moved to a version the committed seed does not carry:
# turning the version refusal into a note left the stage printing
# `seed identity ok: sha256 8bebf32a… version 9.9.9 (seed/VERSION agrees)` — a false claim in its
# own line — and walking straight on into the build. Nothing anywhere would have said otherwise:
# the version is a compile-time constant that moves the seed's and Stage1's emission IDENTICALLY,
# which is exactly why the fixpoint below cannot catch it and why this check exists at all.
#
# Returns 0 when `seed/VERSION`'s CURRENT SEED block describes the committed seed and agrees with
# `package.al`; 6 otherwise, having said which of the five ways it broke.
# version_older A B — true when A sorts strictly before B as a version (0.2.9 < 0.2.10).
version_older() {
  [ -n "$1" ] && [ -n "$2" ] && [ "$1" != "$2" ] || return 1
  [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" = "$1" ]
}
seed_identity_check() { # version-file package-file seed-binary
  local VF="$1" M="$2" SEED="$3" f n want_sha want_ver have_sha have_ver MID_PROMOTION=0
  FP_MID_PROMOTION=0  # global: the caller reads it to keep a flagged run from ever passing as the proof
  [ -f "$VF" ] || { echo "FAIL: no seed/VERSION at $VF"; return 6; }
  field() { # <name> -> the single value, or empty when the line is absent
    grep -oE "^${1}:[[:space:]]*[^[:space:]]+" "$VF" 2>/dev/null | head -1 | sed -E "s/^${1}:[[:space:]]*//"
  }
  field_count() { grep -cE "^${1}:" "$VF" 2>/dev/null; true; }
  # Two lines naming the same field is an ambiguity, not a value. A promotion that APPENDS a new
  # current-seed line instead of replacing the old one would otherwise be measured against whichever
  # came first, which is the stale one — and silently, since head -1 always yields something.
  for f in current-seed-sha256 current-seed-version; do
    n="$(field_count "$f")"
    if [ "$n" -gt 1 ]; then
      echo "FAIL: seed/VERSION declares '$f' $n times; the CURRENT SEED block must declare it once."
      echo "      A promotion REPLACES those two lines. Appending a second one leaves the stale value"
      echo "      first, which is the one that would be checked."
      return 6
    fi
  done
  want_sha="$(field current-seed-sha256)"
  want_ver="$(field current-seed-version)"
  if [ -z "$want_sha" ] || [ -z "$want_ver" ]; then
    echo "FAIL: seed/VERSION has no CURRENT SEED block (need both 'current-seed-sha256:' and"
    echo "      'current-seed-version:' lines). That block is the only place the file states which"
    echo "      compiler seed/alatyr IS — the entries themselves read in two directions, so the topmost"
    echo "      one is not the newest. See seed/HISTORY.md's reading note."
    return 6
  fi
  have_sha="$(sha256sum "$SEED" | cut -d' ' -f1)"
  # Compare hex case-insensitively. Case carries no meaning in a digest, and rejecting an upper-case
  # copy of the CORRECT hash would fail with "describes a different seed" — a true verdict about a false
  # thing, which is the class of measurement error AGENTS.md warns about by name.
  if [ "$(printf '%s' "$have_sha" | tr 'A-F' 'a-f')" != "$(printf '%s' "$want_sha" | tr 'A-F' 'a-f')" ]; then
    echo "FAIL: seed/VERSION describes a different seed than the one committed."
    echo "      seed/VERSION current-seed-sha256: $want_sha"
    echo "      sha256sum seed/alatyr:            $have_sha"
    echo "      A promotion updates the CURRENT SEED block in the same commit that replaces the seed."
    echo "      If the seed is right and the block is stale, fix the block — never the other way round:"
    echo "      the block is a claim about the artifact, not a place to record a wish."
    return 6
  fi
  have_ver="$(grep -oE '^[[:space:]]*version[[:space:]]*=[[:space:]]*"[^"]*"' "$M" 2>/dev/null | head -1 | sed -E 's/.*"([^"]*)".*/\1/')"
  if [ -z "$have_ver" ]; then
    echo "FAIL: package.al has no version field to compare against seed/VERSION"; return 6
  fi
  if [ "$have_ver" != "$want_ver" ]; then
    echo "FAIL: package.al's version and the promoted seed's version disagree."
    echo "      package.al version:                $have_ver"
    echo "      seed/VERSION current-seed-version: $want_ver"
    echo "      CHANGELOG.md's versioning order moves the version ON a seed promotion and only on one, so"
    echo "      these two must always agree. This fires on both ways of breaking it: a promotion that"
    echo "      forgot the bump, and a bump made without a promotion. Note the version IS part of the"
    echo "      emission — it is a compile-time constant (src/cli.al, TOOL-21) — but changing it moves"
    echo "      the seed's and Stage1's output identically, so the fixpoint below would NOT catch this."
    echo "      They agree even mid-promotion: seed/VERSION's order bumps BOTH before the build (#1104)."
    return 6
  fi
  # THE THIRD AXIS — ASK THE ARTIFACT (#586). The two comparisons above are claims checked against
  # claims: the block's version against package.al's. Both can agree while the binary they describe
  # answers a THIRD thing, and that is exactly the state #586 recorded — `seed/VERSION` said 0.2.0
  # and `./seed/alatyr --version` answered `alatyr 0.1.0`, each true under its own definition, and
  # nothing anywhere noticing. The seed answers now (TOOL-21 was promoted into it), so the claim is
  # checkable, and a green run must not keep saying it cannot be.
  #
  # On a host that cannot execute the seed — it is a static x86_64 ELF, so an arm64 macOS cannot —
  # this half SKIPS and SAYS SO in the verdict line. A skipped check is not a passed check; that is
  # the rule sweeps.sh already follows for a skipped sweep, and the ok line must not claim an asking
  # that did not happen. rc 126/127 is the shell's "cannot execute"; any other status is a real
  # answer from the seed and is judged.
  local ans rc_ask asked=""
  ans="$("$SEED" --version 2>/dev/null)"; rc_ask=$?
  if [ "$rc_ask" = 126 ] || [ "$rc_ask" = 127 ]; then
    echo "note: the seed was NOT asked — this host cannot execute $SEED (rc $rc_ask)."
    echo "      The version cross-check below is therefore UNVERIFIED here; it runs on x86_64 Linux"
    echo "      (the gate box, or the gate.yml runner)."
  elif [ "$rc_ask" != 0 ]; then
    echo "FAIL: asking the seed its version failed (rc $rc_ask); it must answer and exit 0."
    echo "      output: ${ans:-<empty>}"
    return 6
  else
    # The CLI cites the spec revision it conforms to after a comma — `alatyr 0.2.17, spec 1.1.0`
    # (TOOL-21; scripts/package_cli_test.sh pins that exact line). The seed's VERSION block records
    # the compiler's own version on its own axis, so the comparison is on the part BEFORE the comma.
    # A seed that answers only a spec suffix, or nothing before it, still fails: the version must be
    # there and must match.
    asked="${ans#alatyr }"
    asked="${asked%%,*}"
    asked="$(printf '%s' "$asked" | tr -d '[:space:]')"
    if [ "$asked" != "$want_ver" ] && [ "${ALATYR_RESEED:-0}" = "1" ] && version_older "$asked" "$want_ver"; then
      # ALATYR_RESEED=1 — MID-PROMOTION, the one state where the artifact may lag the block (#1104).
      # seed/VERSION's promote order (and alatyr-integrate's reseed section) is "bump FIRST, then
      # build": package.al AND current-seed-version move to the new number before Stage1 is built,
      # because a compiler bakes the version of the tree it was compiled from (#586). Until Stage2 is
      # copied over seed/alatyr, the committed seed therefore answers the PREVIOUS number while the
      # block already names the new one — and without this opt-in fixpoint.sh refused that tree here,
      # before it built anything, so the order the prose requires could not be run.
      # What the opt-in does NOT relax: the digest still has to match (current-seed-sha256 moves only
      # after the build), package.al and the block still have to agree, and the artifact still has to
      # answer, with a version strictly OLDER than the block's. A seed answering a newer or the same-
      # but-garbled number is still #586 and still rc 6. And a flagged run never reports the fixpoint
      # as reached (see the end of this script): the proof is the unflagged run on the promoted tree.
      echo "NOTE: mid-promotion (ALATYR_RESEED=1): the version is bumped ahead of the committed seed."
      echo "      package.al, seed/VERSION current-seed-version: $want_ver  <- the tree about to be built"
      echo "      ./seed/alatyr --version:                       $ans  <- the seed being replaced"
      MID_PROMOTION=1; FP_MID_PROMOTION=1
    elif [ "$asked" != "$want_ver" ]; then
      echo "FAIL: the seed answers a different version than seed/VERSION records."
      echo "      ./seed/alatyr --version:         $ans"
      echo "      seed/VERSION current-seed-version: $want_ver"
      echo "      The block is a claim ABOUT THE ARTIFACT, so the artifact governs: either the block is"
      echo "      stale, or the promoted binary is not the one the block describes. AGENTS.md's"
      echo "      bump-precedes-the-build order makes the promoted Stage2 answer the version it is"
      echo "      released under; a disagreement here means that order was not followed, which is #586."
      if version_older "$asked" "$want_ver"; then
        echo "      If this is a promotion in progress — bumped first, Stage2 not yet copied over the seed —"
        echo "      build the stages with ALATYR_RESEED=1 (#1104); the proof is the unflagged run afterwards."
      fi
      return 6
    fi
  fi
  # The verdict names the version that was VERIFIED, never one merely declared. Mid-promotion that
  # is the seed's own answer, the previous release: printing package.al's number there produced
  # `version 0.2.18 (seed/VERSION agrees; the seed … answered 0.2.17)` on the #1072 reseed run — a
  # verdict line asserting agreement on a number the artifact does not carry, which is the exact
  # defect this file's own header warns about. (Mid-promotion is only ever entered by asking.)
  if [ "${MID_PROMOTION:-0}" = "1" ]; then
    echo "seed identity ok: sha256 ${have_sha:0:16}… version $asked (mid-promotion: the seed was asked and answered $asked; package.al and seed/VERSION are bumped AHEAD to $want_ver, the version of the tree about to be built)"
  elif [ -n "$asked" ]; then
    echo "seed identity ok: sha256 ${have_sha:0:16}… version $want_ver (seed/VERSION agrees; the seed was asked and answered $asked)"
  else
    echo "seed identity ok: sha256 ${have_sha:0:16}… version $want_ver (seed/VERSION agrees; the seed was NOT asked on this host)"
  fi
  return 0
}

## The gate of the gate. Costs one `sha256sum` of a 12-byte file and no build, so it runs on every
## invocation, BEFORE the decision it is about — and in a SUBSHELL, because a `set -u` unbound
## variable or an arithmetic error inside a driven function unwinds to top level and ENDS THE
## SCRIPT, printing nothing at all; the completion marker below is what notices instead.
FIXPOINT_SELFTEST_EXPECTED=88  # +18 for #2100: the emission jobs' artifacts (a good one taken fresh; missing, foreign object, none named, other kind, foreign compiler, failed, no status, empty, truncated, refused take; the emitter's exit; the wait both ways; the run's calls; the fetch self-test); +15 for #2096: the background emissions' status files (a clean one, non-zero, missing, started early, a lost wait status, serial, the run's calls) and a TERMed job ending its command; +5 for #2043: RESEED OWED, DIVERGED (rc and line), an empty Stage1, a flagged run; +12 for the #1104 opt-in: 4 bump-first tree, 2 verdict line, 1 version order, 5 limits; +5 the end-of-run verdict, +3 the flag reaching it (PR #1105 reviews)
# The verdict at the end of a run, a function so the self-test drives the REAL decision (review of
# PR #1105): a mid-promotion run (ALATYR_RESEED=1) must end at rc 4 and never print the fixpoint
# line, even when seed == Stage1 == Stage2.
fixpoint_verdict() { # mid-promotion(0|1) gas-seed gas1 gas2
  if [ "$1" = 1 ]; then
    echo "mid-promotion: seed=$(wc -l<"$2") gas1=$(wc -l<"$3") gas2=$(wc -l<"$4") lines"
    if [ -s "$3" ] && diff -q "$3" "$4" >/dev/null 2>&1; then
      echo "  Stage1 == Stage2 in the emitted GAS. Build Stage3, promote Stage2, then re-run this script"
      echo "  WITHOUT ALATYR_RESEED: that run, on the promoted tree, is the proof. Not a fixpoint verdict."
    else
      echo "  FAIL: Stage1 != Stage2 in the emitted GAS — nothing here can be promoted."
    fi
    return 4
  fi
  if [ -s "$3" ] && diff -q "$3" "$4" >/dev/null 2>&1 && diff -q "$2" "$3" >/dev/null 2>&1; then
    echo "*** TOOL-1 FIXPOINT: seed == Stage1 == Stage2 ($(wc -l < "$3") lines); self-built compiler builds standalone ***"
    return 0
  fi
  echo "DIFFER: seed=$(wc -l<"$2") gas1=$(wc -l<"$3") gas2=$(wc -l<"$4")"
  # Which disagreement (#2043): Stage1 == Stage2 with the seed apart is the stale seed a promotion
  # answers; anything else is not promotable. `scripts/full.sh` reads this line, and re-decides it
  # from the same files, to print `*** FULL GATE: RESEED OWED` instead of FAILURES.
  if [ -s "$3" ] && diff -q "$3" "$4" >/dev/null 2>&1; then
    echo "fixpoint: RESEED OWED — seed != Stage1, Stage1 == Stage2 ($(wc -l < "$3" | tr -d " ") lines)"
  else
    echo "fixpoint: DIVERGED — Stage1 != Stage2 (or Stage1 emitted nothing); no promotion answers this"
  fi
  echo "  (seed != Stage1 means the committed seed/alatyr is STALE vs src/. The recovery is a SELF-PROMOTE,"
  echo "   not a rebuild from the frozen Rust ancestor — that ancestor can no longer parse the current src/."
  echo "   Build Stage1, let it build Stage2 and Stage3. Require Stage1 == Stage2 == Stage3 in the emitted GAS,"
  echo "   normalizing .L<N>, .Lra<N>_<k>, .Lxir<N>_<k> and .Lxir<N>_s<k> first. In the BINARY require only Stage2 == Stage3: Stage1 was"
  echo "   assembled by the stale seed, so its binary differs by construction. Read that normalized"
  echo "   seed->Stage1 delta line by line, copy STAGE2 — not Stage1 — over seed/alatyr, append the evidence"
  echo "   to seed/HISTORY.md, and re-run this script on the promoted tree. Why Stage2, and what a readable"
  echo "   delta looks like: docs/rationale/reproducibility.md and alatyr-integrate SKILL.md section 3.)"
  return 4
}

## BACKGROUND EMISSIONS (#2085, #2096). Two GAS emissions run beside the builds (OVERLAP, below). Each job
## writes its own exit to `$FP_BG_DIR/<name>.rc` as its LAST step, through a rename, and the stage reads
## that file, never `wait`'s status: bash drops a reaped job's saved status when a later child reuses its
## PID, and `wait` then answers 127 for a job that ran to its end (#2087, ir_census.sh's bg.rc). Stderr
## goes to `<name>.err`, printed under a failure. A non-zero status, or none (the job was killed before it
## could write one), is a FAIL line and the exit code of the compiler that emitted it, as a failed build
## of that compiler gives (seed 2, Stage1 3), so it never reaches fixpoint_verdict: a truncated seed
## emission under Stage1 == Stage2 would otherwise read as RESEED OWED. Under ALATYR_FIXPOINT_SERIAL=1 the
## same job runs in the foreground and writes the same file.
FP_BG_DIR="$ROOT/target/fixpoint-bg"
## The compiler runs as the job's own child, so a TERM to the job (the EXIT trap's `kill $(jobs -p)`
## reaches the job's subshell, not the compiler under it) is passed on to the compiler and waited for:
## an early exit must not leave a ~480 MB compile running for minutes into the next stage (#2098 review).
## The trap is cleared again, since serially this runs in the script's own shell.
fp_bg_job() { # name out-file cmd... -> cmd > out-file, then its exit to <name>.rc, last, through a rename
  local name="$1" out="$2" rc c; shift 2
  FP_BG_SELF="$BASHPID"
  "$@" > "$out" 2> "$FP_BG_DIR/$name.err" & c=$!
  trap 'kill "$c" 2>/dev/null; wait "$c" 2>/dev/null; exit 143' TERM
  wait "$c"; rc=$?
  trap - TERM
  echo "$rc" > "$FP_BG_DIR/$name.rc.tmp" && mv "$FP_BG_DIR/$name.rc.tmp" "$FP_BG_DIR/$name.rc"
}
fp_bg() { # name out-file cmd... -> fp_bg_job in the background, pid in FP_BG ("" when run serially)
  mkdir -p "$FP_BG_DIR"
  rm -f "$FP_BG_DIR/$1.rc" "$FP_BG_DIR/$1.rc.tmp" "$FP_BG_DIR/$1.err"
  if [ "${ALATYR_FIXPOINT_SERIAL:-}" = 1 ]; then fp_bg_job "$@"; FP_BG=""
  else fp_bg_job "$@" & FP_BG=$!; fi
}
# fp_bg_check name what pid -> 0 when the job's status file says 0; else the FAIL line, the tail of its
# stderr, and 1. `wait` only blocks until the job has ended or was already reaped, so the file is complete
# when read; its own status is discarded. Not called in `$(…)`: a subshell has no children to wait for.
fp_bg_check() {
  local name="$1" what="$2" st
  [ -z "${3:-}" ] || wait "$3" 2>/dev/null
  if [ ! -f "$FP_BG_DIR/$name.rc" ]; then
    echo "FAIL: $what wrote no status ($FP_BG_DIR/$name.rc); it did not run to its end"
  else
    st="$(cat "$FP_BG_DIR/$name.rc")"
    case "$st" in
      0) return 0 ;;
      ''|*[!0-9]*) echo "FAIL: $what wrote an unreadable status '$st'" ;;
      *) echo "FAIL: $what (rc=$st)" ;;
    esac
  fi
  [ ! -s "$FP_BG_DIR/$name.err" ] || tail -5 "$FP_BG_DIR/$name.err" | sed 's/^/      /'
  return 1
}

## SEPARATE JOBS (#2100). On a hosted 4-core runner the two overlapped emissions above did not reliably
## beat the serial order (fixpoint part 35-66 minutes over ten runs, 12-11..12-12). So gate.yml runs each
## of the two emissions on a runner of its own, and the fixpoint part takes them as artifacts:
##   `fixpoint.sh --emit-gas seed DIR`          the seed's GAS (job `fixpoint gas (seed)`, needs nothing)
##   `fixpoint.sh --emit-gas stage1 DIR STAGE1` Stage1's GAS, from the build job's Stage1 (needs `build`)
## Each leaves in DIR: kind, object (the commit), compiler.sha256 (the binary that emitted), gas.s,
## gas.sha256, rc and err. The fixpoint part runs this script with ALATYR_FIXPOINT_STAGE1 (the build job's
## Stage1, which scripts/full.sh checked: this object, self-test passed, the recorded sha256) and
## ALATYR_FIXPOINT_GAS_DIR (where seed/ and stage1/ arrive; seed.done and stage1.done say a fetch ended).
## It builds Stage2 from that Stage1 and emits Stage2's GAS, then waits for both artifacts, takes each only
## when fp_given_gas_bad finds nothing wrong, and copies them to target/gas_seed.s and target/gas1.s: the
## same fixpoint_verdict then reads the same three files. Without the two variables nothing here runs.
fp_sha256() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
fp_emit_gas() { # kind dir compiler -> the artifact in dir; returns the emission's exit
  local kind="$1" d="$2" cc="$3" rc
  rm -rf "$d"; mkdir -p "$d" || return 1
  echo "$kind" > "$d/kind"; git -C "$ROOT" rev-parse HEAD > "$d/object"; fp_sha256 "$cc" > "$d/compiler.sha256"
  "$cc" "$M" > "$d/gas.s" 2> "$d/err"; rc=$?
  fp_sha256 "$d/gas.s" > "$d/gas.sha256"; echo "$rc" > "$d/rc"
  echo "fixpoint gas: kind=$kind object=$(cat "$d/object") compiler=$(cat "$d/compiler.sha256") rc=$rc lines=$(wc -l < "$d/gas.s" | tr -d ' ')"
  [ "$rc" = 0 ] || tail -5 "$d/err" | sed 's/^/      /'
  return "$rc"
}
## fp_given_gas_bad DIR KIND OBJECT COMPILER-SHA256 -> stdout: why DIR is not KIND's GAS of OBJECT emitted
## by that compiler, one reason; nothing when it is. A missing, foreign or empty artifact is never taken.
fp_given_gas_bad() {
  local d="$1" kind="$2" obj="$3" csha="$4" got
  [ -d "$d" ] || { echo "no $kind GAS artifact ($d): its job did not run, failed early, or uploaded nothing"; return 0; }
  got="$(cat "$d/kind" 2>/dev/null)"
  [ "$got" = "$kind" ] || { echo "the $kind GAS artifact says kind '$got'"; return 0; }
  got="$(cat "$d/object" 2>/dev/null)"
  [ -n "$obj" ] && [ "$got" = "$obj" ] || { echo "the $kind GAS artifact is of object '$got', this run gates '$obj'"; return 0; }
  got="$(cat "$d/compiler.sha256" 2>/dev/null)"
  [ -n "$csha" ] && [ "$got" = "$csha" ] || { echo "the $kind GAS was emitted by the binary '$got', the $kind here is '$csha'"; return 0; }
  got="$(cat "$d/rc" 2>/dev/null)"
  [ "$got" = 0 ] || { echo "the $kind GAS emission exited rc='$got'"; return 0; }
  [ -s "$d/gas.s" ] || { echo "the $kind GAS artifact holds no GAS (gas.s missing or empty)"; return 0; }
  got="$(fp_sha256 "$d/gas.s")"
  [ "$got" = "$(cat "$d/gas.sha256" 2>/dev/null)" ] || echo "the $kind gas.s hashes to '$got', its job recorded '$(cat "$d/gas.sha256" 2>/dev/null)'"
  return 0
}
## fp_given_wait DIR SECONDS -> 0 once DIR/seed.done and DIR/stage1.done exist; 1 after SECONDS without both
fp_given_wait() {
  local t=0
  while [ ! -f "$1/seed.done" ] || [ ! -f "$1/stage1.done" ]; do
    [ "$t" -lt "$2" ] || return 1
    sleep 5; t=$((t + 5))
  done
}
## fp_given_take DIR KIND OBJECT COMPILER-SHA256 OUT -> 0 with the artifact's gas.s copied to OUT (a fresh
## file: full.sh reads RESEED OWED only from GAS written during its run); else the FAIL line and 1
fp_given_take() {
  local why
  rm -f "$5"
  why="$(fp_given_gas_bad "$1/$2" "$2" "$3" "$4")"
  if [ -n "$why" ]; then
    echo "FAIL: $why"
    cat "$1/$2.done" 2>/dev/null | head -3 | sed 's/^/      fetch: /'
    tail -5 "$1/$2/err" 2>/dev/null | sed 's/^/      /'
    return 1
  fi
  cp "$1/$2/gas.s" "$5"
}

fixpoint_seed_identity_selftest() { # work-dir
  local st="$1" bad="" k=0 out rc
  # The self-test drives the REAL decision, so it owns the variable some of its checks are about:
  # a run launched WITH ALATYR_RESEED=1 must not leak the flag into the negative controls, or
  # 'a bump made without a promotion' answers rc=0 and the self-test that is supposed to catch
  # exactly that goes silent — measured, it failed rc=1 with two such labels when the whole
  # fixpoint run carried the flag. Checks that exercise the opt-in set it explicitly per call.
  local ALATYR_RESEED=0
  rm -rf "$st"; mkdir -p "$st" || return 1
  _ck() { k=$((k+1)); [ "$1" = 0 ] || bad="$bad $2"; }
  printf 'a frozen seed\n' > "$st/seed"
  local sha; sha="$(sha256sum "$st/seed" | cut -d' ' -f1)"
  _vf() { # sha-line-value version-line-value [extra lines…]
    { printf 'current-seed-sha256: %s\n' "$1"; printf 'current-seed-version: %s\n' "$2"
      shift 2; for l in "$@"; do printf '%s\n' "$l"; done; } > "$st/VERSION"
  }
  _pkg() { printf 'app := Package(\n  version = "%s",\n)\n' "$1" > "$st/package.al"; }

  # 1 · the agreeing tree is accepted, and says what it agreed on.
  _vf "$sha" 0.4.2; _pkg 0.4.2
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 0 ]; _ck $? "identity-refused-an-agreeing-tree(rc=$rc: $out)"
  case "$out" in *'version 0.4.2'*) _ck 0 x ;; *) _ck 1 "identity-ok-line-does-not-name-the-version($out)" ;; esac
  case "$out" in "${sha:0:16}"*|*"${sha:0:16}"*) _ck 0 x ;; *) _ck 1 identity-ok-line-does-not-name-the-digest ;; esac

  # 2 · THE VERSION CROSS-CHECK, IN BOTH DIRECTIONS. AGENTS.md states it fires on a promotion that
  #     forgot the bump AND on a bump made without a promotion, and only driving both proves the
  #     comparison is a comparison rather than a one-sided floor.
  _vf "$sha" 0.4.2; _pkg 0.4.3          # package.al ahead — a bump without a promotion
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 6 ]; _ck $? "identity-accepted-a-package-ahead-of-the-seed(rc=$rc)"
  case "$out" in *"package.al's version and the promoted seed's version disagree"*) _ck 0 x ;;
                 *) _ck 1 "identity-did-not-name-the-version-disagreement($out)" ;; esac
  case "$out" in *0.4.3*0.4.2*) _ck 0 x ;; *) _ck 1 identity-did-not-print-both-versions ;; esac
  _vf "$sha" 0.4.3; _pkg 0.4.2          # seed/VERSION ahead — a promotion that forgot the bump
  seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" >/dev/null 2>&1
  [ $? = 6 ]; _ck $? identity-accepted-a-seed-VERSION-ahead-of-package.al

  # 3 · the digest half, and the deliberate case-insensitivity beside it. Rejecting an UPPER-CASE
  #     copy of the CORRECT hash would be a true verdict about a false thing.
  _vf "${sha//[0-9a-f]/0}" 0.4.2; _pkg 0.4.2
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 6 ]; _ck $? "identity-accepted-a-block-describing-another-seed(rc=$rc)"
  case "$out" in *'describes a different seed'*) _ck 0 x ;; *) _ck 1 identity-did-not-name-the-digest-disagreement ;; esac
  _vf "$(printf '%s' "$sha" | tr 'a-f' 'A-F')" 0.4.2; _pkg 0.4.2
  seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" >/dev/null 2>&1
  [ $? = 0 ]; _ck $? identity-rejected-an-upper-case-copy-of-the-correct-digest

  # 4 · the ambiguity guards: a second line for either field, and a missing block.
  _vf "$sha" 0.4.2 "current-seed-sha256: $sha"; _pkg 0.4.2
  seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" >/dev/null 2>&1
  [ $? = 6 ]; _ck $? identity-accepted-two-current-seed-sha256-lines
  _vf "$sha" 0.4.2 'current-seed-version: 0.4.2'; _pkg 0.4.2
  seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" >/dev/null 2>&1
  [ $? = 6 ]; _ck $? identity-accepted-two-current-seed-version-lines
  printf 'no block here\n' > "$st/VERSION"; _pkg 0.4.2
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 6 ]; _ck $? identity-accepted-a-VERSION-with-no-CURRENT-SEED-block
  case "$out" in *'no CURRENT SEED block'*) _ck 0 x ;; *) _ck 1 identity-did-not-name-the-missing-block ;; esac
  seed_identity_check "$st/nosuchfile" "$st/package.al" "$st/seed" >/dev/null 2>&1
  [ $? = 6 ]; _ck $? identity-accepted-a-missing-VERSION-file

  # 5 · a manifest with no version at all is a refusal, not an empty-string match against an
  #     empty block field: the two are different facts and only one of them is recoverable.
  _vf "$sha" 0.4.2; printf 'app := Package(\n)\n' > "$st/package.al"
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 6 ]; _ck $? identity-accepted-a-package.al-with-no-version
  case "$out" in *'no version field'*) _ck 0 x ;; *) _ck 1 identity-did-not-name-the-missing-version-field ;; esac

  # 6 · THE THIRD AXIS (#586): the seed is ASKED. A block and a manifest can agree with each other
  #     while the binary they describe answers a third thing — the exact state #586 recorded
  #     (block 0.2.0, `seed/alatyr --version` → 0.1.0). A fake seed answers, so the comparison is
  #     driven rather than assumed, and the skip path is driven too: a host that cannot execute the
  #     seed must say it skipped, not claim an asking that never happened.
  _ans() { # version -> an executable answering `alatyr <version>`; re-record the digest it carries
    printf '#!/bin/sh\nprintf "alatyr %s\\n" "%s"\n' "$1" "$1" > "$st/seed"; chmod +x "$st/seed"
    sha="$(sha256sum "$st/seed" | cut -d' ' -f1)"; _vf "$sha" 0.4.2
  }
  _pkg 0.4.2; _ans 0.4.2
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 0 ]; _ck $? "identity-refused-a-seed-answering-the-recorded-version(rc=$rc)"
  case "$out" in *'was asked and answered 0.4.2'*) _ck 0 x ;;
                 *) _ck 1 "identity-ok-line-did-not-report-the-asking($out)" ;; esac
  _ans 0.1.0
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 6 ]; _ck $? "identity-accepted-a-seed-answering-another-version(rc=$rc)"
  case "$out" in *0.1.0*0.4.2*) _ck 0 x ;;
                 *) _ck 1 "identity-did-not-name-both-the-asked-and-the-recorded($out)" ;; esac
  # THE SPEC SUFFIX (the 0.2.17 promotion met this): the CLI answers `alatyr <ver>, spec <pin>`, so a
  # check that compares the whole answer against the recorded version refuses its own compiler. Both
  # directions are driven here — a suffixed answer that carries the recorded version must pass, and one
  # that carries another must still fail, or the parse would be a rubber stamp.
  _ans_suffix() { # answer -> an executable answering exactly that line; re-record the digest it carries
    printf "#!/bin/sh\nprintf '%s\\\\n'\n" "$1" > "$st/seed"; chmod +x "$st/seed"
    sha="$(sha256sum "$st/seed" | cut -d' ' -f1)"; _vf "$sha" 0.4.2
  }
  _ans_suffix 'alatyr 0.4.2, spec 1.1.0'
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 0 ]; _ck $? "identity-refused-a-seed-answering-the-recorded-version-with-a-spec-suffix(rc=$rc)"
  case "$out" in *'was asked and answered 0.4.2'*) _ck 0 x ;;
                 *) _ck 1 "identity-ok-line-did-not-report-the-suffixed-asking($out)" ;; esac
  _ans_suffix 'alatyr 0.1.0, spec 1.1.0'
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 6 ]; _ck $? "identity-accepted-a-suffixed-answer-naming-another-version(rc=$rc)"
  case "$out" in *0.1.0*0.4.2*) _ck 0 x ;;
                 *) _ck 1 "identity-did-not-name-both-sides-of-a-suffixed-disagreement($out)" ;; esac
  _ans_suffix 'alatyr , spec 1.1.0'
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 6 ]; _ck $? "identity-accepted-an-answer-with-no-version-before-the-comma(rc=$rc)"

  printf '#!/bin/sh\nprintf "alatyr 0.4.2\\n"\nexit 3\n' > "$st/seed"; chmod +x "$st/seed"
  sha="$(sha256sum "$st/seed" | cut -d' ' -f1)"; _vf "$sha" 0.4.2
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 6 ]; _ck $? "identity-accepted-a-seed-that-failed-to-answer(rc=$rc)"
  case "$out" in *'asking the seed its version failed'*) _ck 0 x ;;
                 *) _ck 1 "identity-did-not-name-the-failed-asking($out)" ;; esac
  _ans 0.4.2; chmod -x "$st/seed"
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 0 ]; _ck $? "identity-failed-on-a-host-that-cannot-execute-the-seed(rc=$rc)"
  case "$out" in *'NOT asked'*) _ck 0 x ;;
                 *) _ck 1 "identity-claimed-an-asking-it-could-not-do($out)" ;; esac

  # 1104 · the mid-promotion opt-in. seed/VERSION's order is "bump FIRST, then build": package.al and
  #        current-seed-version both move to the new number, the digest and the binary do not yet. So
  #        the seed answers the PREVIOUS number while block and manifest agree on the next one, and
  #        fixpoint.sh refused that tree before any stage built. These drive the opt-in and, more
  #        importantly, its LIMITS: the artifact still governs, so an opt-in cannot mask #586.
  _bumped() { # seed-answer block-and-package-version -> a bump-first tree over a seed answering $1
    _ans "$1"; _vf "$sha" "$2"; _pkg "$2"
  }
  _bumped 0.4.2 0.4.3
  out="$(seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 6 ]; _ck $? "identity-accepted-a-bump-first-tree-without-the-flag(rc=$rc)"
  case "$out" in *'ALATYR_RESEED=1'*) _ck 0 x ;;
                 *) _ck 1 "identity-refusal-did-not-name-the-opt-in($out)" ;; esac
  out="$(ALATYR_RESEED=1 seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 0 ]; _ck $? "identity-refused-a-bump-first-tree-with-the-flag(rc=$rc: $out)"
  case "$out" in *'mid-promotion'*) _ck 0 x ;;
                 *) _ck 1 "opt-in-did-not-say-it-was-mid-promotion($out)" ;; esac
  # The VERDICT LINE names the version that was verified, the seed's answer, and marks the bump as
  # ahead of it: on the #1072 run it claimed `version 0.2.18 (seed/VERSION agrees …)` for a seed
  # answering 0.2.17.
  case "$out" in *'version 0.4.2 (mid-promotion'*) _ck 0 x ;;
                 *) _ck 1 "verdict-line-named-the-declared-not-the-verified-version($out)" ;; esac
  case "$out" in *'bumped AHEAD to 0.4.3'*) _ck 0 x ;;
                 *) _ck 1 "verdict-line-did-not-mark-the-bump-ahead($out)" ;; esac
  # Version order, not string order: 0.4.9 -> 0.4.10 is a bump.
  _bumped 0.4.9 0.4.10
  ALATYR_RESEED=1 seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" >/dev/null 2>&1
  [ $? = 0 ]; _ck $? opt-in-compared-versions-as-strings
  # LIMIT 1: the seed answers a NEWER number than the block. No promotion order produces that; it
  #          is #586 the other way round and stays rc 6 with the flag.
  _bumped 0.4.4 0.4.3
  out="$(ALATYR_RESEED=1 seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 6 ]; _ck $? "opt-in-masked-a-seed-answering-a-newer-version(rc=$rc)"
  case "$out" in *'different version than seed/VERSION records'*) _ck 0 x ;;
                 *) _ck 1 "opt-in-did-not-still-ask-the-artifact($out)" ;; esac
  # LIMIT 2: half a bump — package.al ahead, the block left behind. The documented order moves both,
  #          so the flag does not make this one runnable: it stays the 'bump without a promotion'.
  _ans 0.4.2; _pkg 0.4.3
  out="$(ALATYR_RESEED=1 seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" 2>&1)"; rc=$?
  [ "$rc" = 6 ]; _ck $? "opt-in-accepted-a-half-bump(rc=$rc)"
  case "$out" in *"package.al's version and the promoted seed's version disagree"*) _ck 0 x ;;
                 *) _ck 1 "half-bump-refusal-did-not-name-the-disagreement($out)" ;; esac
  # LIMIT 3: the digest. current-seed-sha256 moves only after the build, so mid-promotion it still
  #          describes the committed seed; a block describing another binary stays rc 6.
  _bumped 0.4.2 0.4.3; _vf "${sha//[0-9a-f]/0}" 0.4.3
  ALATYR_RESEED=1 seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" >/dev/null 2>&1
  [ $? = 6 ]; _ck $? opt-in-masked-a-digest-disagreement

  # 1105 review · the end-of-run verdict. A flagged run must stop at rc 4 without the fixpoint line,
  #        even when all three emissions agree; an unflagged agreeing run reports it at rc 0.
  printf 'a\n' > "$st/g0"; printf 'a\n' > "$st/g1"; printf 'a\n' > "$st/g2"; printf 'b\n' > "$st/gx"
  out="$(fixpoint_verdict 1 "$st/g0" "$st/g1" "$st/g2" 2>&1)"; rc=$?
  [ "$rc" = 4 ]; _ck $? "flagged-run-did-not-end-at-rc-4(rc=$rc)"
  case "$out" in *'TOOL-1 FIXPOINT'*) _ck 1 "flagged-run-printed-the-fixpoint-verdict" ;; *) _ck 0 x ;; esac
  out="$(fixpoint_verdict 0 "$st/g0" "$st/g1" "$st/g2" 2>&1)"; rc=$?
  [ "$rc" = 0 ]; _ck $? "unflagged-agreeing-run-not-rc-0(rc=$rc)"
  case "$out" in *'TOOL-1 FIXPOINT'*) _ck 0 x ;; *) _ck 1 "unflagged-agreeing-run-without-the-verdict" ;; esac
  out="$(fixpoint_verdict 0 "$st/gx" "$st/g1" "$st/g2" 2>&1)"; rc=$?
  [ "$rc" = 4 ]; _ck $? "a-stale-seed-reported-a-fixpoint(rc=$rc)"
  # #2043 · which disagreement. A stale seed under Stage1 == Stage2 is RESEED OWED; Stage1 != Stage2,
  #        or an empty Stage1, is DIVERGED and never RESEED OWED; a flagged run prints neither.
  case "$out" in *'fixpoint: RESEED OWED — seed != Stage1, Stage1 == Stage2 (1 lines)'*) _ck 0 x ;;
    *) _ck 1 "a-stale-seed-under-Stage1==Stage2-was-not-RESEED-OWED" ;; esac
  out="$(fixpoint_verdict 0 "$st/g0" "$st/g1" "$st/gx" 2>&1)"; rc=$?
  [ "$rc" = 4 ]; _ck $? "Stage1!=Stage2-not-rc-4(rc=$rc)"
  case "$out" in *'RESEED OWED'*) _ck 1 "Stage1!=Stage2-read-as-RESEED-OWED" ;;
    *'fixpoint: DIVERGED'*) _ck 0 x ;; *) _ck 1 "Stage1!=Stage2-not-DIVERGED" ;; esac
  : > "$st/ge"; out="$(fixpoint_verdict 0 "$st/g0" "$st/ge" "$st/ge" 2>&1)"
  case "$out" in *'RESEED OWED'*) _ck 1 "an-empty-Stage1-read-as-RESEED-OWED" ;; *) _ck 0 x ;; esac
  out="$(fixpoint_verdict 1 "$st/gx" "$st/g1" "$st/g2" 2>&1)"
  case "$out" in *'RESEED OWED'*) _ck 1 "a-flagged-run-read-as-RESEED-OWED" ;; *) _ck 0 x ;; esac

  # 1105 review (2nd) · the flag reaches the verdict. The rc-4 checks above drive fixpoint_verdict with
  #        a literal 1; these prove the two links that feed it: seed_identity_check sets the global on a
  #        bump-first tree under the flag (and only there), and the run's one call passes that global.
  _bumped 0.4.2 0.4.3; FP_MID_PROMOTION=x
  ALATYR_RESEED=1 seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" > "$st/o" 2>&1
  [ "$FP_MID_PROMOTION" = 1 ]; _ck $? "flagged-bump-first-tree-did-not-set-FP_MID_PROMOTION($FP_MID_PROMOTION)"
  _bumped 0.4.3 0.4.3; FP_MID_PROMOTION=x
  ALATYR_RESEED=1 seed_identity_check "$st/VERSION" "$st/package.al" "$st/seed" > "$st/o" 2>&1; rc=$?
  [ "$rc" = 0 ] && [ "$FP_MID_PROMOTION" = 0 ]
  _ck $? "a-promoted-tree-under-the-flag-was-refused-or-set-FP_MID_PROMOTION(rc=$rc,$FP_MID_PROMOTION)"
  grep -qx 'fixpoint_verdict "${FP_MID_PROMOTION:-0}" target/gas_seed.s target/gas1.s target/gas2.s' "$ROOT/scripts/fixpoint.sh"
  _ck $? "the-run-does-not-pass-FP_MID_PROMOTION-to-fixpoint_verdict"

  # 2096 · the background emissions' result is their status file, never `wait`. Driven through the REAL
  #        fp_bg / fp_bg_check over a scratch FP_BG_DIR; each PLANTED defect must turn the stage red.
  local FP_BG_DIR="$st/bg" ALATYR_FIXPOINT_SERIAL="" pid
  _fpdie() { kill -KILL "$FP_BG_SELF"; }   # ends the job's own subshell before it can write a status
  # control: a clean emission is read as 0, says nothing, and its output is the command's.
  fp_bg ok "$st/ok.s" printf 'x\n'
  fp_bg_check ok "a planted emission" "$FP_BG" > "$st/o" 2>&1; rc=$?
  [ "$rc" = 0 ] && [ ! -s "$st/o" ]; _ck $? "a-clean-emission-was-not-read-as-0(rc=$rc: $(cat "$st/o"))"
  [ "$(cat "$st/ok.s")" = x ]; _ck $? "a-clean-emission-did-not-write-its-output"
  # PLANTED 1: the status file says non-zero; the FAIL line names it, with the job's stderr under it.
  fp_bg three "$st/three.s" sh -c 'echo planted-stderr >&2; exit 3'
  fp_bg_check three "a planted emission" "$FP_BG" > "$st/o" 2>&1; rc=$?
  [ "$rc" = 1 ]; _ck $? "a-non-zero-status-did-not-fail-the-stage(rc=$rc)"
  grep -qx 'FAIL: a planted emission (rc=3)' "$st/o"; _ck $? "a-non-zero-status-was-not-named($(cat "$st/o"))"
  grep -q 'planted-stderr' "$st/o"; _ck $? "a-failed-emission's-stderr-was-not-shown"
  # PLANTED 2: no status file — the job was killed before its last step. A stale status from an earlier
  #            run in the same directory must not stand in for it, so a 0 is planted first.
  mkdir -p "$FP_BG_DIR"; echo 0 > "$FP_BG_DIR/gone.rc"
  fp_bg gone "$st/gone.s" _fpdie
  fp_bg_check gone "a planted emission" "$FP_BG" > "$st/o" 2>&1; rc=$?
  [ "$rc" = 1 ]; _ck $? "a-missing-status-did-not-fail-the-stage(rc=$rc)"
  grep -q '^FAIL: a planted emission wrote no status ' "$st/o"; _ck $? "a-missing-status-was-not-named($(cat "$st/o"))"
  # PLANTED 3: Stage1's emission started before Stage1 exists. The run removes last run's copies first,
  #            so the command is not there and its status is 127; and in the script the emission's start
  #            follows the copy that creates target/stage1, which follows the removal.
  fp_bg early "$st/early.s" "$st/not-yet/stage1" "$st/package.al"
  fp_bg_check early "Stage1's GAS emission" "$FP_BG" > "$st/o" 2>&1; rc=$?
  [ "$rc" = 1 ]; _ck $? "an-emission-started-before-its-compiler-exists-did-not-fail(rc=$rc)"
  grep -qx "FAIL: Stage1's GAS emission (rc=127)" "$st/o"; _ck $? "an-early-emission-was-not-named($(cat "$st/o"))"
  local l_rm l_cp l_bg
  l_rm="$(grep -n '^rm -f target/gas_seed.s .*"$ROOT/target/stage1"' "$ROOT/scripts/fixpoint.sh" | head -1 | cut -d: -f1)"
  l_cp="$(grep -n '^cp "$STAGE1" "$ROOT/target/stage1"$' "$ROOT/scripts/fixpoint.sh" | head -1 | cut -d: -f1)"
  l_bg="$(grep -n '^fp_bg stage1-gas ' "$ROOT/scripts/fixpoint.sh" | head -1 | cut -d: -f1)"
  [ -n "$l_rm" ] && [ -n "$l_cp" ] && [ -n "$l_bg" ] && [ "$l_rm" -lt "$l_cp" ] && [ "$l_cp" -lt "$l_bg" ]
  _ck $? "the-run-starts-Stage1's-emission-before-copying-Stage1(rm=$l_rm,cp=$l_cp,bg=$l_bg)"
  # #2087's case: the job's status is LOST to the reading shell (an inner subshell starts and reaps it,
  # so `wait` answers 127). The status file still answers: 0 is clean, 3 is red.
  for plant in lost0:0 lost3:3; do
    ( fp_bg "${plant%%:*}" "$st/lost.s" sh -c "exit ${plant#*:}"; wait "$FP_BG" 2>/dev/null; echo "$FP_BG" > "$st/pid" )
    pid="$(cat "$st/pid")"; wait "$pid" 2>/dev/null; echo "$?" > "$st/w"
    fp_bg_check "${plant%%:*}" "a planted emission" "$pid" > "$st/o" 2>&1; rc=$?
    [ "$(cat "$st/w")" = 127 ] && { { [ "${plant#*:}" = 0 ] && [ "$rc" = 0 ]; } || { [ "${plant#*:}" != 0 ] && [ "$rc" = 1 ]; }; }
    _ck $? "a-lost-wait-status-was-not-read-from-the-file(${plant}:wait=$(cat "$st/w"),rc=$rc)"
  done
  # serially (ALATYR_FIXPOINT_SERIAL=1) the same job runs in the foreground and is judged the same way.
  ALATYR_FIXPOINT_SERIAL=1 fp_bg serial "$st/serial.s" sh -c 'exit 5'
  fp_bg_check serial "a planted emission" "$FP_BG" > "$st/o" 2>&1; rc=$?
  [ "$rc" = 1 ] && [ -z "$FP_BG" ] && grep -qx 'FAIL: a planted emission (rc=5)' "$st/o"
  _ck $? "a-serial-non-zero-status-did-not-fail-the-stage(rc=$rc,pid=$FP_BG)"
  # PLANTED 4: an early exit TERMs the job (the EXIT trap's `kill $(jobs -p)` names the job's subshell);
  #            the command under it must end too, not run on into the next stage.
  fp_bg leak "$st/leak.s" sh -c 'echo $$ > "$0"; exec sleep 30' "$st/leak.pid"
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$st/leak.pid" ] && break; sleep 0.2; done
  kill -TERM "$FP_BG" 2>/dev/null; wait "$FP_BG" 2>/dev/null
  pid="$(cat "$st/leak.pid" 2>/dev/null)"
  for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 0.2; done
  ! { [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; }
  _ck $? "a-TERMed-job-left-its-command-running(pid=${pid:-none})"
  [ -z "$pid" ] || kill -KILL "$pid" 2>/dev/null
  # the run calls the checker for both emissions, each with its compiler's exit code.
  grep -qx 'fp_bg_check seed-gas "the seed'"'"'s GAS emission" "$FP_SEED_GAS" || exit 2' "$ROOT/scripts/fixpoint.sh" &&
    grep -qx 'fp_bg_check stage1-gas "Stage1'"'"'s GAS emission" "$FP_S1_GAS" || exit 3' "$ROOT/scripts/fixpoint.sh"
  _ck $? "the-run-does-not-check-both-emissions'-status"

  # 2100 · the emissions of gate.yml's own jobs. Driven through the REAL fp_emit_gas / fp_given_gas_bad /
  #        fp_given_take / fp_given_wait over a scratch directory; each PLANTED defect must be refused,
  #        by its reason, and the control taken byte for byte as a file fresher than the run's start.
  local G="$st/given" O CS t0 M="$st/pkg.al"
  O="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)"
  printf 'pkg\n' > "$M"
  printf '#!/bin/sh\nprintf "gas of %%s\\n" "$1"\n' > "$st/cc"; chmod +x "$st/cc"; CS="$(fp_sha256 "$st/cc")"
  _gv() { # kind -> a good artifact of kind in $G/kind, emitted by the real fp_emit_gas
    fp_emit_gas "$1" "$G/$1" "$st/cc" > /dev/null 2>&1
  }
  _why() { fp_given_gas_bad "$G/seed" seed "${1-$O}" "${2-$CS}"; }
  _gv seed; out="$(_why)"
  [ -z "$out" ] && [ -n "$O" ]; _ck $? "a-good-seed-GAS-artifact-was-refused($out)"
  _gv seed; rm -rf "$G/seed"
  case "$(_why)" in *'no seed GAS artifact'*) _ck 0 x ;; *) _ck 1 "a-missing-artifact-was-taken" ;; esac
  _gv seed; echo 0123abcd > "$G/seed/object"
  case "$(_why)" in *"of object '0123abcd'"*) _ck 0 x ;; *) _ck 1 "an-artifact-of-another-object-was-taken" ;; esac
  _gv seed; case "$(_why '')" in *'this run gates'*) _ck 0 x ;; *) _ck 1 "an-artifact-was-taken-with-no-object-named" ;; esac
  _gv seed; echo stage1 > "$G/seed/kind"
  case "$(_why)" in *"says kind 'stage1'"*) _ck 0 x ;; *) _ck 1 "Stage1's-GAS-was-taken-as-the-seed's" ;; esac
  _gv seed; case "$(_why "$O" 0000)" in *'emitted by the binary'*) _ck 0 x ;; *) _ck 1 "GAS-from-a-foreign-compiler-was-taken" ;; esac
  _gv seed; echo 3 > "$G/seed/rc"
  case "$(_why)" in *"exited rc='3'"*) _ck 0 x ;; *) _ck 1 "a-failed-emission-was-taken" ;; esac
  _gv seed; rm "$G/seed/rc"
  case "$(_why)" in *"exited rc=''"*) _ck 0 x ;; *) _ck 1 "an-emission-with-no-status-was-taken" ;; esac
  _gv seed; : > "$G/seed/gas.s"; fp_sha256 "$G/seed/gas.s" > "$G/seed/gas.sha256"
  case "$(_why)" in *'holds no GAS'*) _ck 0 x ;; *) _ck 1 "an-empty-GAS-artifact-was-taken" ;; esac
  _gv seed; printf 'gas of' > "$G/seed/gas.s"
  case "$(_why)" in *'gas.s hashes to'*) _ck 0 x ;; *) _ck 1 "a-truncated-GAS-artifact-was-taken" ;; esac
  # fp_emit_gas itself: a compiler that fails leaves rc != 0 in the artifact, so it is refused downstream.
  printf '#!/bin/sh\necho planted >&2\nexit 7\n' > "$st/ccbad"; chmod +x "$st/ccbad"
  fp_emit_gas seed "$G/seed" "$st/ccbad" > /dev/null 2>&1; rc=$?
  [ "$rc" = 7 ] && [ "$(cat "$G/seed/rc")" = 7 ]; _ck $? "fp_emit_gas-lost-the-emission's-exit(rc=$rc)"
  # take: the control is copied byte for byte and fresh (full.sh's RESEED OWED reading needs mtime >= the
  # run's start, so a copy keeping the artifact's old time would turn RESEED OWED into FAILURES).
  _gv seed; touch -t 200001010000 "$G/seed/gas.s"; t0="$(date +%s)"
  fp_given_take "$G" seed "$O" "$CS" "$st/taken.s" > "$st/o" 2>&1; rc=$?
  [ "$rc" = 0 ] && cmp -s "$G/seed/gas.s" "$st/taken.s" && [ "$(stat -c %Y "$st/taken.s" 2>/dev/null || stat -f %m "$st/taken.s")" -ge "$t0" ]
  _ck $? "a-good-artifact-was-not-taken-byte-for-byte-as-a-fresh-file(rc=$rc)"
  echo 5 > "$G/seed/rc"; printf 'stale\n' > "$st/taken.s"
  fp_given_take "$G" seed "$O" "$CS" "$st/taken.s" > "$st/o" 2>&1; rc=$?
  [ "$rc" = 1 ] && [ ! -e "$st/taken.s" ] && grep -q "^FAIL: the seed GAS emission exited rc='5'" "$st/o"
  _ck $? "a-refused-artifact-left-a-GAS-file-or-no-FAIL-line(rc=$rc)"
  # wait: both markers end it; one missing is a timeout, not a pass.
  rm -f "$G/seed.done" "$G/stage1.done"; : > "$G/seed.done"; : > "$G/stage1.done"
  fp_given_wait "$G" 0; _ck $? "fp_given_wait-did-not-end-on-both-markers"
  rm -f "$G/stage1.done"
  ! fp_given_wait "$G" 0; _ck $? "fp_given_wait-ended-without-Stage1's-marker"
  : > "$G/stage1.done"; rm -f "$G/seed.done"
  ! fp_given_wait "$G" 0; _ck $? "fp_given_wait-ended-without-the-seed's-marker"
  # the run takes both artifacts, each with its compiler's exit code, and judges them with the one verdict.
  grep -qx '  fp_given_take "$FP_GIVEN" seed "$FP_OBJ" "$(fp_sha256 "$SEED")" target/gas_seed.s || exit 2' "$ROOT/scripts/fixpoint.sh" &&
    grep -qx '  fp_given_take "$FP_GIVEN" stage1 "$FP_OBJ" "$(fp_sha256 "$ROOT/target/stage1")" target/gas1.s || exit 3' "$ROOT/scripts/fixpoint.sh" &&
    [ "$(grep -cx 'fixpoint_verdict "${FP_MID_PROMOTION:-0}" target/gas_seed.s target/gas1.s target/gas2.s' "$ROOT/scripts/fixpoint.sh")" = 1 ]
  _ck $? "the-run-does-not-take-both-artifacts-or-judges-them-apart"
  # the fetch gate.yml's fixpoint part runs for each artifact: found, missing, unpacking failed, timed out
  # and stale files each end in the marker fp_given_wait reads, saying which (its own planted rows).
  bash "$ROOT/scripts/gate_fetch_artifact.sh" --self-test > "$st/o" 2>&1
  _ck $? "the-artifact-fetch-self-test-failed($(grep -m3 FAIL "$st/o" | tr '\n' ' '))"

  printf '%s' "$bad" > "$st/bad"; printf '%s' "$k" > "$st/checks"; : > "$st/complete"
  if [ -n "$bad" ]; then echo "*** fixpoint seed-identity selftest: FAILED —$bad ***"; return 1; fi
  if [ "$k" -lt "$FIXPOINT_SELFTEST_EXPECTED" ]; then
    echo "*** fixpoint seed-identity selftest: ran $k checks, expected at least"
    echo "    $FIXPOINT_SELFTEST_EXPECTED — a self-test that reports fewer checks than it owes is a"
    echo "    failure, not a shortcut to green ***"
    return 1
  fi
  echo "fixpoint seed-identity selftest: $k checks — the version cross-check in BOTH directions, the"
  echo "  digest comparison and its case-insensitivity, the two duplicate-line guards, a missing"
  echo "  block, a missing file, a manifest with no version, and the seed ASKED in all four states:"
  echo "  answers right, answers wrong, fails to answer, and cannot be executed (the skip says so);"
  echo '  and the spec suffix the CLI cites (`alatyr <ver>, spec <pin>`), in both directions and with'
  echo "  no version before the comma, so the parse cannot become a rubber stamp; and the #1104"
  echo "  mid-promotion opt-in with its limits: a newer answer, a half bump and a foreign digest stay refused;"
  echo "  and the background emissions read from their status files (#2096): non-zero, missing, started"
  echo "  before Stage1 exists and a lost wait status are red or read right, serially too; and the"
  echo "  emission jobs' artifacts (#2100): missing, of another object or kind, from a foreign compiler,"
  echo "  failed, empty or truncated are refused, and a good one is taken byte for byte as a fresh file"
  return 0
}

## gate.yml's two emission jobs (SEPARATE JOBS above): one GAS emission, recorded as an artifact. The
## judging is the fixpoint part's, so neither the self-test nor the seed identity runs here.
if [ "${1:-}" = "--emit-gas" ]; then
  FP_EMIT_DIR="${3:?usage: fixpoint.sh --emit-gas seed DIR | --emit-gas stage1 DIR STAGE1}"
  case "${2:-}" in
    seed) [ -z "${4:-}" ] || { echo "FAIL: --emit-gas seed takes no compiler: it is seed/alatyr" >&2; exit 2; }
      fp_emit_gas seed "$FP_EMIT_DIR" "$SEED"; exit $? ;;
    stage1) [ -s "${4:-}" ] || { echo "FAIL: --emit-gas stage1 wants the build job's Stage1, got '${4:-}'" >&2; exit 2; }
      ## Run from target/stage1, the path the serial order runs it from: it finds lib/ relative to itself.
      mkdir -p "$ROOT/target"; rm -f "$ROOT/target/stage1"
      cp "$4" "$ROOT/target/stage1" && chmod 755 "$ROOT/target/stage1" || { echo "FAIL: could not install '$4' as target/stage1"; exit 2; }
      fp_emit_gas stage1 "$FP_EMIT_DIR" "$ROOT/target/stage1"; exit $? ;;
    *) echo "FAIL: --emit-gas seed|stage1, got '${2:-}'" >&2; exit 2 ;;
  esac
fi

## The fixpoint part of gate.yml (SEPARATE JOBS above): both variables, or neither.
FP_GIVEN=""
if [ -n "${ALATYR_FIXPOINT_STAGE1:-}" ] || [ -n "${ALATYR_FIXPOINT_GAS_DIR:-}" ]; then
  if [ -z "${ALATYR_FIXPOINT_STAGE1:-}" ] || [ -z "${ALATYR_FIXPOINT_GAS_DIR:-}" ]; then
    echo "FAIL: ALATYR_FIXPOINT_STAGE1 and ALATYR_FIXPOINT_GAS_DIR are given together or not at all (#2100)"; exit 2
  fi
  FP_GIVEN="$ALATYR_FIXPOINT_GAS_DIR"; FP_OBJ="$(git rev-parse HEAD)"
fi

step "seed identity — seed/VERSION's CURRENT SEED block vs the committed tree"
FP_ST="$ROOT/target/fixpoint-selftest"
mkdir -p "$ROOT/target"
( fixpoint_seed_identity_selftest "$FP_ST" ); FP_SELFTEST_RC=$?
if [ ! -f "$FP_ST/complete" ]; then
  echo "FAIL: the seed-identity self-test did NOT run to completion (rc=$FP_SELFTEST_RC) — it recorded"
  echo "      no verdict, so this run proves nothing about the seed-identity decision below."
  exit 6
fi
if [ -s "$FP_ST/bad" ]; then
  echo "FAIL: the seed-identity self-test recorded failures — $(cat "$FP_ST/bad")"; exit 6
fi
if [ "$(cat "$FP_ST/checks")" -lt "$FIXPOINT_SELFTEST_EXPECTED" ]; then
  echo "FAIL: the seed-identity self-test recorded $(cat "$FP_ST/checks") checks, expected at least $FIXPOINT_SELFTEST_EXPECTED"; exit 6
fi
[ "$FP_SELFTEST_RC" = 0 ] || exit 6
rm -rf "$FP_ST"

seed_identity_check "$ROOT/seed/VERSION" "$M" "$SEED" || exit 6

mkdir -p target
## Do not let a compiler from a previous self-build satisfy the seed-stage assertion after the
## layout transition. The frozen seed must itself create the profile path; remove only that exact
## compiler-under-test artifact, never package fixture or gate scratch trees.
rm -f "$ROOT/target/alatyr" "$ROOT/target/alatyr.s" "$ROOT/target/alatyr.o"
rm -f "$ROOT/target/debug/alatyr" "$ROOT/target/debug/alatyr.s" "$ROOT/target/debug/alatyr.o"

## OVERLAP (#2073). The five compilations below were run one after another: 51 of the fixpoint part's 54
## minutes on a hosted runner (run 48754808561). Two of them depend on nothing the chain before them
## produces, so each runs beside the chain: the seed's GAS beside the seed's build of Stage1, and
## Stage1's GAS beside Stage1's build of Stage2. Every process, input, output file and comparison is
## the one it was; only when they run changed, and each is waited for before its file is read. An
## emission writes only its own stdout file, and the builds write target/debug/, which no emission
## reads (each runs from its own copy, target/stage1). The serial order is ALATYR_FIXPOINT_SERIAL=1.
## Each job's result is its status file (fp_bg, fp_bg_check above), never `wait`'s answer (#2096).
## An early exit (a failed build) must not leave an emission running into the next stage's files.
trap 'kill $(jobs -p) 2>/dev/null' EXIT

## Stage2 from target/stage1 is in target/debug/alatyr: keep a copy and emit its GAS (both orders).
fp_stage2_gas() {
  STAGE2="$ROOT/target/debug/alatyr"
  [ -x "$STAGE2" ] || { echo "FAIL: Stage1 did not build target/debug/alatyr"; exit 3; }
  cp "$STAGE2" "$ROOT/target/stage2"
  "$ROOT/target/stage2" "$M" > target/gas2.s 2>/dev/null
  echo "stage2=$(wc -l < target/gas2.s) lines"
}

if [ -n "$FP_GIVEN" ]; then
  ## SEPARATE JOBS (#2100): the build job's Stage1, the two emissions from their own jobs.
  step "Stage1 — the committed seed built it in gate.yml's build job (scripts/full.sh --shared-build)"
  rm -f target/gas_seed.s target/gas1.s target/gas2.s "$ROOT/target/stage1" "$ROOT/target/stage2"
  [ -s "$ALATYR_FIXPOINT_STAGE1" ] || { echo "FAIL: no Stage1 at ALATYR_FIXPOINT_STAGE1='$ALATYR_FIXPOINT_STAGE1'"; exit 2; }
  cp "$ALATYR_FIXPOINT_STAGE1" "$ROOT/target/stage1" && chmod 755 "$ROOT/target/stage1" || { echo "FAIL: could not install Stage1 as target/stage1"; exit 2; }
  echo "stage1: sha256 $(fp_sha256 "$ROOT/target/stage1") (object $FP_OBJ)"
  step "Stage2 — Stage1 builds the tree -> target/debug/alatyr (then emits GAS)"
  "$ROOT/target/stage1" build "$M" >/dev/null 2>&1
  fp_stage2_gas
  step "gas — the seed's and Stage1's, emitted by gate.yml's fixpoint gas jobs"
  fp_given_wait "$FP_GIVEN" "${ALATYR_FIXPOINT_GAS_WAIT:-7200}" || {
    echo "FAIL: the seed's and Stage1's GAS artifacts did not both arrive in ${ALATYR_FIXPOINT_GAS_WAIT:-7200}s ($FP_GIVEN/{seed,stage1}.done)"; exit 2; }
  fp_given_take "$FP_GIVEN" seed "$FP_OBJ" "$(fp_sha256 "$SEED")" target/gas_seed.s || exit 2
  fp_given_take "$FP_GIVEN" stage1 "$FP_OBJ" "$(fp_sha256 "$ROOT/target/stage1")" target/gas1.s || exit 3
  echo "seed=$(wc -l < target/gas_seed.s) stage1=$(wc -l < target/gas1.s) lines"
else
step "Stage1 — the committed seed builds the tree (alatyr build) -> target/debug/alatyr or legacy target/alatyr"
SEED_LOG="$ROOT/target/fixpoint_seedbuild.log"
## The seed's GAS (the `gas` step below) is emitted while the seed builds Stage1. The copies a previous
## run left go first: Stage1's emission started before this run's `cp` below then finds no compiler and
## fails by its status (rc 127), instead of emitting with last run's Stage1 (#2096).
rm -f target/gas_seed.s target/gas1.s target/gas2.s "$ROOT/target/stage1" "$ROOT/target/stage2"
rm -rf "$FP_BG_DIR"
fp_bg seed-gas target/gas_seed.s "$SEED" "$M"; FP_SEED_GAS="$FP_BG"
"$SEED" build "$M" >"$SEED_LOG" 2>&1
seed_rc=$?
tail -1 "$SEED_LOG"
[ "$seed_rc" = 0 ] || { echo "FAIL: seed build (rc=$seed_rc)"; exit 2; }
if [ -x "$ROOT/target/debug/alatyr" ]; then
  STAGE1="$ROOT/target/debug/alatyr"
else
  STAGE1="$ROOT/target/alatyr"
  [ -x "$STAGE1" ] || { echo "FAIL: seed did not create target/debug/alatyr or legacy target/alatyr"; exit 2; }
  echo "bootstrap transition: frozen seed used legacy target/alatyr; fixpoint comparison remains authoritative"
fi
cp "$STAGE1" "$ROOT/target/stage1"

step "gas — the seed and Stage1 emit the tree's GAS"
## The seed's was emitted beside its build above; Stage1's is emitted beside its build of Stage2 below.
fp_bg stage1-gas target/gas1.s "$ROOT/target/stage1" "$M"; FP_S1_GAS="$FP_BG"

step "Stage2 — Stage1 builds the tree -> target/debug/alatyr (then emits GAS)"
"$ROOT/target/stage1" build "$M" >/dev/null 2>&1
fp_bg_check seed-gas "the seed's GAS emission" "$FP_SEED_GAS" || exit 2
fp_bg_check stage1-gas "Stage1's GAS emission" "$FP_S1_GAS" || exit 3
echo "seed=$(wc -l < target/gas_seed.s) stage1=$(wc -l < target/gas1.s) lines"
fp_stage2_gas
fi

step "self-sufficiency — Stage1 builds+links+runs an arbitrary program (no seed at runtime)"
printf 'main := fn() -> u64 { return 7 + 35 }\n' > target/smoke.al
"$ROOT/target/stage1" -o target/smoke.out "$ROOT/target/smoke.al" 2>/dev/null
"$ROOT/target/smoke.out" 2>/dev/null; sc=$?
[ "$sc" = 42 ] || { echo "FAIL: self-built compiler standalone (smoke exit=$sc, want 42)"; exit 5; }
echo "smoke = $sc (self-built compiler builds standalone)"

step "fixpoint"
# A mid-promotion run (ALATYR_RESEED=1, #1104) builds the stages, and a bump with no src/ change can
# leave seed == Stage1 == Stage2 (the version moves both emissions at once). That is still a tree whose
# committed seed answers the previous release, so a flagged run never reports the fixpoint reached:
# the proof is the unflagged run on the promoted tree.
fixpoint_verdict "${FP_MID_PROMOTION:-0}" target/gas_seed.s target/gas1.s target/gas2.s
exit $?

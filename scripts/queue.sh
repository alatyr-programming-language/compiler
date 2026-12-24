#!/usr/bin/env bash
# scripts/queue.sh — the merge queue: gates batches of reviewed PRs on omen and lands them with no
# agent session attached (#1127).
#
# ## Why
#
# Landing used to live inside one agent session. When that session hit a usage limit, `main` stopped
# (2026-10-15 → 10-22: zero landings). The mechanical part — merge, full gate, push exactly the gated
# object with a lease, acceptance, cleanup — needs no judgement, so it runs here, from a systemd timer.
# The judgement stays with the reviewing integrator, whose one act is `--enqueue`.
#
# ## The protocol
#
# - Entry is the label `queue` plus a marker comment `queue-head: <sha>`, both written by `--enqueue N=SHA`
#   after the alatyr-integrate §2 review. Only the integrator enqueues (alatyr-integrate, alatyr-lane);
#   every panel posts as the same GitHub account, so the marker records WHICH object was reviewed, not
#   who reviewed it. A PR whose head moved past its marker is dropped with a comment, never gated.
#   One whose head moves while its gate or promotion runs is dropped the same way right before the push
#   (#2172): nothing is pushed, and the members gated with it stay queued.
# - A pass (`--once`) takes up to ALATYR_QUEUE_MAX (4) queued PRs in PR-number order. Each must target
#   `main`, be ready (not draft, no `hold`), carry exactly one line-initial relation marker, and pass
#   `land.sh N --screen` (preconditions, provenance, PR shape; forks refused) on its reviewed head.
# - A PR that carries an oracle file or a predicted delta is gated alone by `land.sh N` (its PHASE 6a
#   owns that path, and its PHASE 6c the baseline commit on it), as alatyr-integrate §3 requires
#   (with ALATYR_QUEUE_RUNNER=github, alone on the runner: see the stacks below, #2149).
#   A delta made stale by another landing is rebased by land.sh itself (#1264), at the screen and
#   again in the solo landing, whose gate runs on the merge that carries the rebased copy. That solo
#   landing walks the corpus alone first (land.sh PHASE 3b), and a rebased delta the walk does not realise is `red` without a full gate; the queue needs nothing
#   else of its own for it. So is a PR that conflicts with main only in CHANGELOG.md (and the delta):
#   the screen says solo=yes, and land.sh PHASE 3 settles that file (#1312). So, too, is a PR whose
#   clean merge would file a CHANGELOG.md line under a release heading: PHASE 3 moves it (#1319). The
#   others are composed
#   onto origin/main one merge at a time and never resolved by the queue itself: a PR that conflicts
#   with main is sent back; one that conflicts only with an earlier member waits for the next pass.
#   The one thing the composer does settle (#1390) is a conflict confined to files `land.sh
#   --settle-append-only` covers — scripts/e2e.sh, whose `run` rows every fixture PR appends at the
#   end of one list — where BOTH sides only ADDED lines at the same anchor: it keeps both runs, ours
#   first, and says so in the merge message. That is land.sh's resolver called, not a second one
#   written here. CHANGELOG.md is not on the list: a new entry is a changelog.d fragment (#1566),
#   which never conflicts, and the solo route above stays only for PRs opened before it. A counted
#   registry (scripts/known-deviations.tsv, scripts/seed_forms.tsv) is not on the list: keeping both
#   sides of one means re-sorting it and rewriting its `# live-rows:` count, which is a decision.
# - The composed object is gated once by `full.sh`. Green: it is pushed exactly, with
#   `--force-with-lease` on the base it was built on, and every member gets an acceptance comment.
#   When the gate's `xbackend diff:` line reports `new-paths=N new-rows=M` or `x86fix-paths=P
#   x86fix-rows=R` above zero (#1526: an x86_64 fix whose twins stay at a listed trap), the pushed object
#   is the gated one plus ONE commit moving scripts/xbackend_diff.baseline by exactly N+P and M+R, made
#   by the base's `land.sh --xbackend-follow` (its PHASE 6c, #1383), naming every member and each x86fix
#   row with its issue, and checked again here against the gate's own line;
#   without it every next gate on main would be red on the ratchet alone. The same commit sets each IR
#   coverage floor the gate's IR stage reports as GREW (scripts/ir_census.{src,targets}.baseline, #1957)
#   to the gate's figure, every other line and ack kept, and is checked here against those lines too.
#   Nothing to follow, no commit.
#   A follow publishes no commit (#2074, #2079): the gated object is pushed alone, the gate's lines
#   are recorded as the PENDING follow (target/queue/pending-follow/), and the next merge the queue
#   composes onto that object carries them inside the merge commit — `land.sh --follow-into-merge`, a
#   `Baselines-follow: <gated sha>` section quoting the lines, checked by land.sh's follow_merge_ok and
#   the queue's own queue_follow_merge_ok — before that merge is gated. A member that moves the same
#   baseline line rides too: the two moves compose, `member - base + follow`, and the merge's
#   `Baselines-composed:` lines say so (#2164). The xbackend move is deferred
#   too (#2079). Nothing is published for the gates to read: a gate reads its line only from the tree
#   under test or origin/main's history (scripts/pending_follow.sh) — the queue's gate from the merge
#   that carries the follow, a gate on an older base from that merge once it landed, and a gate in the
#   window before it says a red that is only the lag is class `baseline`. A follow is never dropped
#   and never zeroed. The next merge carries it on a main that moved past the gated object too (the
#   lines still applying there), a solo landing carries it in land.sh's own merge and defers its own
#   follow the same way (ALATYR_LAND_CARRY_FOLLOW, ALATYR_LAND_DEFER_FOLLOW), and a record main already
#   carries is cleared. Only a fault — land.sh or the queue's check refuses the carrying merge, or
#   land.sh could not run — publishes the old follow commit at once and composes again on it; one that
#   cannot be published stays recorded and ends the pass. After ALATYR_QUEUE_FOLLOW_IDLE (24 h) with
#   nothing queued, a follow that moves the xbackend line is published as the old commit too; one of
#   the floors and ceilings alone waits for the next merge.
#   A refused baseline commit pushes nothing and labels every member `queue-failed` (#1386).
#   RESEED OWED (#2043: green but for FIXPOINT's stale seed) is not red and is not bisected (#2074): the
#   queue runs the base's `scripts/promote.sh prepare` (a PATCH version) on the gated object, fills the
#   PROMOTE-OWED markers it can, commits, and gates merge + promotion as one object. Green, it is HELD
#   (members labelled `reseed-owed`, a `promotion-held: <sha>` comment with the delta summary) until the
#   integrator reads the normalized seed delta and states it in one sentence with `--accept-promotion`;
#   the next pass pushes it. The sentence can be stated at review time instead (#2103): with
#   `--enqueue N=SHA --promotion "<sentence>."`, a green promotion whose members all carry one is
#   accepted by the pass that sees it green, with no hold. While a promotion is held nothing else lands,
#   for at most ALATYR_QUEUE_PROMOTION_HOLD (2 h): then its members leave the queue labelled
#   `reseed-owed`, told how to re-enqueue with `--promotion`, and the others go on. It is dropped at once
#   when main moves past its base or a member leaves the queue. What the queue cannot finish (a refused
#   prepare or commit, a promotion gate not green, a solo PR) goes to the integrator: `queue` off,
#   `reseed-owed` on.
#   A promotion is not started while another queued PR can land without it (#2167): a prepare and its
#   gate take hours, and nothing can land in parallel, because the promotion is valid only on the exact
#   base it was prepared on. When a RESEED OWED verdict arrives and another PR is queued (a later member
#   of the round, or any PR GitHub lists with `queue`, enqueued during the gate too) that is not itself
#   waiting on a promotion, the RESEED OWED members WAIT: the object, its base and its gate are recorded
#   (target/queue/reseed-wait/), they stay queued, and the others go first, in the same pass and later
#   ones (waiting members are screened last). Once nothing else landable is queued, the promotion
#   starts: on the recorded object when main is still its base (that gate still holds), else they are
#   composed onto the new main and gated again first. A wait lasts at most ALATYR_QUEUE_RESEED_WAIT
#   (2 h) from the member's first wait at its head; past it, the promotion starts whatever is queued.
#   A PR that owes the same promotion is never such an other (#2178): one whose head contains an owed
#   or waiting member's head, decided by ancestry, never by its stack's verdict. RESEED OWED members
#   stacked so in one round promote (or wait) together, once, on the top stack, with no gate again.
#   A queued PR outside the ALATYR_QUEUE_MAX screen that is stacked on the owed head still defers the
#   promotion: its head is unknown this pass, so it counts as an other.
#   Red: the set is bisected — its first half is gated alone, recursively — so a red PR is isolated
#   and marked `queue-failed` with its log tail, while the PRs that are green land. Every refusal and
#   `queue-failed` relabel also writes one `#N refused at <stage> on <sha8>: <reason>` line to queue.log
#   (#1368).
# - With ALATYR_QUEUE_RUNNER=github (#1571) the batch is gated as speculative stacks instead: S1 =
#   main+A, S2 = S1+B, … up to ALATYR_QUEUE_DEPTH (3), each pushed to its own gate/queue-<sha> run of
#   .github/workflows/gate.yml at once. A stack's verdict is its run's conclusion AND the one verdict
#   line of its `gate-<sha>` artifact, for exactly that object, and it counts only while main is
#   still the base the stacks were composed on (each Sk's parents are checked to chain back to it).
#   The deepest green stack no red one precedes lands in ONE push of exactly that object (#2093),
#   with its xbackend baseline commit made from that stack's own gate.log. A red Sk over a green
#   S(k-1) has isolated its member, which is marked `queue-failed`; the members after it are
#   recomposed on the new main. A cancelled, timed-out or verdict-less run blames no one: the pass
#   ends, and the second time for the same head is charged to its member, as on omen. A red Sk whose
#   `*** FULL GATE CLASS:` is infra (#2151, read by `full_parts.sh --classify`) is not the member's
#   either: it keeps `queue`, is never isolated, and heads a new round, once per head
#   (QUEUE_INFRA_REGATES); a second infra red in a row at that head takes `queue` off with a comment
#   naming the class, never `queue-failed`, and ends the pass. A solo PR goes to the runner too
#   (#2149): the base's `land.sh N --compose` makes its merge M on main (the delta rebase, the
#   CHANGELOG settle, the pending follow carried) and gates nothing; M is gated alone as a one-stack
#   round, with every verdict a stack has; green, the base's `land.sh --oracle-follow` makes the oracle
#   commit of its predicted delta on M from the run's own `corpus.manifest` — one GREEN verdict for M
#   alone, the declared-delta match, the delta re-decided from the files, by the same function as
#   PHASE 6a — the queue checks that commit again, and it lands with its baselines follow in one push,
#   leased on the base. ALATYR_QUEUE_SOLO=omen keeps the serial `land.sh N` on omen. An object is never
#   gated on both. The acceptance comment names the machine that gated it.
# - A member whose own change (its diff from the merge base with main) touches .github/workflows/**
#   cannot be pushed by the queue at all: it pushes over HTTPS with a token that lacks the `workflow`
#   scope, and GitHub refuses such a gate/** branch or main (#2115). The pass drops it after its screen,
#   before anything is composed: `queue` off, `needs-hand-land` on, a comment naming the paths, and the
#   integrator lands it by hand over SSH. It leaves the queue as a `hold` does; it is never
#   `queue-failed`, since nothing about it is red. As a backstop, a gate/queue-<sha> push GitHub still
#   refuses as a workflow change drops the member that stack adds the same way, and the rest is composed
#   again without it, instead of ending the pass and jamming every member stacked under it.
# - A failure that is not the PR's (provenance of main, a fetch, the tree moving, a busy box) ends the
#   pass and changes no label: the PRs stay queued for the next one.
#
# ## Trust
#
# The boundary is the §2 review that precedes `--enqueue`: the gate compiles and runs the PR's code as
# the queue's own user, which can read that user's files (~/.ssh, ~/.config/gh) and write the
# checkout's .git. What the script adds is defence in depth only: the timer runs main's copy of this
# script and main's land.sh, never a batch's; the batch gate runs without GH_TOKEN/GITHUB_TOKEN, global
# git config or gh config; every push is the queue's own `--no-verify` step after the gate exited.
#
# ## Usage
#
#   scripts/queue.sh --enqueue N=SHA ...  (the integrator, after reviewing head SHA) label + marker;
#                                         refused when the PR's head is no longer SHA
#   scripts/queue.sh --enqueue N=SHA --promotion "<one sentence>."
#                                         as above, with the reading of the seed delta pre-stated: a
#                                         green promotion of it lands with no hold (#2103)
#   scripts/queue.sh --status             the queue, and whether each PR's last verdict names its head
#   scripts/queue.sh --accept-promotion N=SHA "<one sentence>."
#                                         (the integrator, after reading the held promotion's normalized
#                                         seed delta) records the reading; the next pass pushes SHA (#2074)
#   scripts/queue.sh --once               one pass (what the timer runs on omen)
#   scripts/queue.sh --install            from the dedicated checkout .worktrees/queue on omen: write
#                                         and start the systemd user timer
#   scripts/queue.sh --self-test          the deciders: marker, entry rules, gate verdict, push
#                                         arguments, busy box, bisection plan, and the append-only batch
#                                         settle against a planted repository (#1390), and the
#                                         speculative stacks against a fake runner (#1571), and the
#                                         member the queue cannot push, handed over (#2115), and a solo
#                                         PR on the runner: its compose and its oracle commit (#2149)
#
#   ALATYR_QUEUE_DRY=1       --once screens, composes and gates but neither pushes, labels nor comments
#   ALATYR_QUEUE_DRY=screen  as 1, and no gate runs (each counted green): a check of the plumbing
#   ALATYR_QUEUE_RUNNER=github  gate a batch as speculative stacks S1=main+A, S2=S1+B, … on parallel
#                            gate/** runs and land the deepest green prefix in one push (#1571); with
#                            DRY=1 it still pushes the gate/queue-<sha> branches, never main
#   ALATYR_QUEUE_DEPTH=3     the deepest stack one round gates (#1571)
#   ALATYR_QUEUE_SOLO=runner with RUNNER=github, a solo PR is composed by `land.sh N --compose`, gated
#                            alone on the runner, and its oracle commit made from that run's artifact
#                            (#2149); `omen` keeps the serial `land.sh N` on omen
#   ALATYR_QUEUE_FOLLOW_IDLE=86400  seconds a pending follow waits with nothing queued before the queue
#                            publishes it as a follow commit (#2074)
#   ALATYR_QUEUE_PROMOTION_HOLD=7200  seconds an unaccepted promotion is held before it is dropped and
#                            its members leave the queue labelled reseed-owed (#2103)
#   ALATYR_QUEUE_RESEED_WAIT=7200  seconds a RESEED OWED member waits for other landable PRs before
#                            its promotion starts whatever is queued (#2167)
set -u

SELF="$0"
## The timer runs a copy under target/queue/ (so a `git switch` cannot rewrite the running file, the
## #1093 hazard), so the root is the enclosing checkout, not the script's parent directory.
ROOT="$(git -C "$(dirname "$SELF")" rev-parse --show-toplevel 2>/dev/null || (cd "$(dirname "$SELF")/.." && pwd))"
REPO="${ALATYR_REPO:-alatyr-programming-language/compiler}"
QUEUE_MAX="${ALATYR_QUEUE_MAX:-4}"
DRY="${ALATYR_QUEUE_DRY:-0}"
RUNNER="${ALATYR_QUEUE_RUNNER:-omen}"   # omen, or github: speculative stacks on gate/** runs (#1571)
GATE_MACHINE=omen; GATE_RUN_URL=""; STACK_NOTE=""
QDIR="$ROOT/target/queue"

say() { printf '%s queue: %s\n' "$(date -u +%FT%TZ)" "$*"; }
## Every refusal and every queue-failed relabel also leaves a queue.log line (#1368), so the log alone
## gives each PR's verdict on its head; the PR comment carries the detail.
refused() { say "#$1 refused at $2 on ${3:0:8}: $4"; } # pr stage head reason
die() { printf 'queue: %s\n' "$*" >&2; exit 2; }
prs_h() { printf '#%s ' "$@" | sed 's/ $//'; }

# ---- deciders (pure; held by --self-test) ---------------------------------------------------------

## The reviewed head. Input: one line per comment line, `<authorAssociation><TAB><line>`, oldest
## first. The answer is the LAST `queue-head: <40-hex>` line whose author is OWNER, MEMBER or
## COLLABORATOR; nothing when there is none.
queue_marker_head() { # assoc-lines -> sha or nothing
  printf '%s\n' "$1" | awk -F'\t' '
    ($1 == "OWNER" || $1 == "MEMBER" || $1 == "COLLABORATOR") &&
    $2 ~ /^queue-head: [0-9a-f]+[[:space:]]*$/ {
      s = $2; sub(/^queue-head: /, "", s); sub(/[[:space:]]+$/, "", s)
      if (length(s) == 40) h = s
    }
    END { if (h != "") print h }'
}

## May this PR enter a batch at all? Prints the reason it may not, or nothing.
queue_entry_refusal() { # base-ref is-draft labels(comma) body
  [ "$1" = main ] || { echo "it targets '$1', not main"; return; }
  [ "$2" = false ] || { echo "it is a draft"; return; }
  case ",$3," in *,hold,*) echo "it carries the hold label"; return ;; esac
  local n
  n="$(printf '%s\n' "$4" | grep -c -E '^(Closes|Fixes|Resolves|Refs) #[0-9]+' || true)"
  [ "$n" = 1 ] || echo "its body has $n line-initial relation markers; exactly one is required"
}

## The issue link the merge commit will carry: the ONE line-initial relation marker, normalised. The
## queue refuses a PR whose land.sh link (first match anywhere, any case) differs from this one.
queue_relation_link() { # body -> "Closes #N" etc., or nothing
  printf '%s\n' "$1" | sed -n -E 's/^(Closes|Fixes|Resolves|Refs) #([0-9]+).*$/\1 #\2/p' | head -n 1
}

## Is the fetched object the reviewed one?
queue_head_ok() { [ -n "$1" ] && [ "$1" = "$2" ]; } # expected fetched

## Green means exit 0 AND the gate's own green verdict line; either alone is not enough.
queue_gate_green() { # rc log
  [ "$1" = 0 ] && grep -q '^\*\*\* FULL GATE: GREEN (sweeps RAN) \*\*\*' "$2" 2>/dev/null
}
## 0 green; 1 red — a non-zero exit WITH the gate's own failure verdict, so the PRs are to blame;
## 2 anything else (nix develop failed, the disk filled, a refusal before any stage): not the PRs';
## 3 RESEED OWED (#2043, full.sh rc 3): every stage is green but FIXPOINT, whose seed is stale against
## Stage1 == Stage2. That is not red and is never bisected (#2074): the queue promotes the seed on the
## gated object and holds the promotion for the integrator (queue_promote).
QUEUE_RESEED_OWED_RE='^\*\*\* FULL GATE: RESEED OWED'
queue_gate_verdict() { # rc log
  queue_gate_green "$1" "$2" && return 0
  [ "$1" != 0 ] && grep -q '^\*\*\* FULL GATE: FAILURES \*\*\*' "$2" 2>/dev/null && return 1
  [ "$1" = 3 ] && grep -q "$QUEUE_RESEED_OWED_RE" "$2" 2>/dev/null && return 3
  return 2
}

## What a solo `land.sh N` run (no --push) decided, from its log. Prints one of:
##   green <sha>  exactly one GATE GREEN line naming a full object id
##   red          the gate or the PR's predicted oracle failed: the PR's fault
##   reseed       the gate said RESEED OWED (#2043): not red; the integrator promotes (#2074)
##   refused      PR shape, a conflict with main, or the screen (fork)
##   moved        the head moved past the reviewed one
##   follow       land.sh could not make its merge carry the queue's pending follow (#2074)
##   infra        anything else (provenance, a tree that moved, a nondeterministic walk, …)
queue_solo_outcome() { # log
  local g
  g="$(sed -n 's/^\*\*\* GATE GREEN on the merged tree — \([0-9a-f]\{40\}\) is landable \*\*\*$/\1/p' "$1" 2>/dev/null)"
  if [ -n "$g" ] && [ "$(printf '%s\n' "$g" | wc -l | tr -d ' ')" = 1 ]; then echo "green $g"; return; fi
  if grep -q -E '^\*\*\* NOT LANDABLE — gate rc [1-9][0-9]*, post-gate assertions ok \*\*\*$' "$1" &&
     grep -q '^\*\*\* FULL GATE: FAILURES \*\*\*' "$1"; then echo red; return; fi
  if grep -q -E '^\*\*\* NOT LANDABLE — gate rc 3, post-gate assertions ok \*\*\*$' "$1" &&
     grep -q "$QUEUE_RESEED_OWED_RE" "$1"; then echo reseed; return; fi # #2043: a promotion is owed
  if grep -q -e '^\*\*\* NOT LANDABLE — the fresh manifest does not realise' \
             -e '^\*\*\* NOT LANDABLE — the predicted oracle failed its checks' \
             -e '^\*\*\* NOT LANDABLE — the corpus pre-walk does not realise' "$1"; then echo red; return; fi
  if grep -q -e '^\*\*\* LAND REFUSED (PR shape)' -e '^\*\*\* LAND REFUSED (the merge conflicts)' \
             -e '^\*\*\* LAND REFUSED (screen)' "$1"; then echo refused; return; fi
  if grep -q '^\*\*\* LAND REFUSED (head moved)' "$1"; then echo moved; return; fi
  if grep -q '^\*\*\* LAND REFUSED (pending follow)' "$1"; then echo follow; return; fi   # #2074: not the PR's
  echo infra
}

## The push of a gated object: that object, onto main, leased on the base it was composed on, hooks off.
queue_push_args() { # object base
  printf '%s\n' "--no-verify origin $1:refs/heads/main --force-with-lease=refs/heads/main:$2"
}

## What `land.sh --xbackend-follow` (#1383) said the batch must publish. Prints the object: the gated
## one when nothing follows (`xbackend-follow: none`), the baselines commit when the gate added
## xbackend coverage or grew an IR floor (`… floors+K`, #1957); fails on anything else — a refusal, no
## verdict line, two, or an abbreviated sha. The queue then re-checks that commit's parent, file set
## and numbers itself before pushing it.
queue_follow_object() { # land-output gated-object -> object; 1 none decidable
  local last c
  last="$(printf '%s\n' "$1" | grep '^xbackend-follow: ')"
  [ "$(printf '%s\n' "$last" | grep -c .)" = 1 ] || return 1
  [ "$last" = 'xbackend-follow: none' ] && { echo "$2"; return 0; }
  c="$(printf '%s\n' "$last" | sed -n -e 's/^xbackend-follow: commit \([0-9a-f]\{40\}\) paths+[0-9][0-9]* rows+[0-9][0-9]*$/\1/p' \
         -e 's/^xbackend-follow: commit \([0-9a-f]\{40\}\) paths+[0-9][0-9]* rows+[0-9][0-9]* floors+[1-9][0-9]*$/\1/p')"
  [ -n "$c" ] && [ "$c" != "$2" ] || return 1
  echo "$c"
}

## Is a full gate running on this box? Input: `ps -eo args=`. Only a bash running scripts/full.sh
## counts — not an editor, a pager or an ssh command line that mentions the file.
queue_gate_running() { # ps-args-text -> 0 running, 1 not
  printf '%s\n' "$1" | awk '$1 ~ /(^|\/)bash$/ && $2 ~ /(^|\/)scripts\/full\.sh$/ { f = 1 } END { exit !f }'
}

## Strikes: a failure that is not visibly the PR's can still be caused by it (a PR that breaks
## `nix develop`, or makes the corpus walk nondeterministic). The first one ends the pass quietly; the
## SECOND in a row for the same PRs at the same heads is charged to them, so no PR blocks the queue by
## failing the same way every pass. Keyed by the PR=head list; a verdict clears it.
queue_strike() { # dir key -> prints the count after this strike
  local f="$1/strike-$(printf '%s' "$2" | cksum | cut -d' ' -f1)" n=0
  [ -f "$f" ] && n="$(cat "$f")"
  n=$((n + 1)); printf '%s\n' "$n" > "$f"; echo "$n"
}
queue_strike_clear() { rm -f "$1/strike-$(printf '%s' "$2" | cksum | cut -d' ' -f1)"; } # dir key

## ---- the promotion a RESEED OWED gate owes (#2074): its deciders ----
## The version a queue promotion takes: the PATCH after OLD (CHANGELOG.md "Versioning policy": the seed
## carries an emission the gate already judged, no surface of its own). 1 when OLD is not M.m.p.
queue_promotion_version() { # old -> new
  printf '%s\n' "$1" | grep -qxE '(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)' || return 1
  printf '%s.%s\n' "${1%.*}" "$(( ${1##*.} + 1 ))"
}
## The integrator's reading of the normalized seed delta (AGENTS.md "Reproducibility"): ONE sentence —
## one line, at most 300 characters, ending with a period, with no second sentence (`. X`) inside it and
## no PROMOTE-OWED marker left in it.
queue_delta_sentence_ok() { # sentence -> 0 ok, 1 not
  local s="$1"
  case "$s" in *$'\n'*|*PROMOTE-OWED*) return 1 ;; esac
  [ "${#s}" -le 300 ] && printf '%s\n' "$s" | grep -qE '^[^[:space:]].*[^[:space:]]\.$' &&
    ! printf '%s\n' "$s" | grep -qE '[.!?][[:space:]]+[A-Z]'
}
## The last `<key>: <40-hex>` line a trusted author (OWNER, MEMBER, COLLABORATOR) wrote, from the
## `<assoc><TAB><line>` comment lines pr_comment_lines prints; nothing when there is none.
queue_trusted_marker() { # key assoc-lines -> sha or nothing
  printf '%s\n' "$2" | awk -F'\t' -v k="$1: " '
    ($1 == "OWNER" || $1 == "MEMBER" || $1 == "COLLABORATOR") && index($2, k) == 1 {
      s = substr($2, length(k) + 1); sub(/[[:space:]]+$/, "", s)
      if (s ~ /^[0-9a-f]+$/ && length(s) == 40) h = s
    }
    END { if (h != "") print h }'
}
## The integrator's acceptance of the held promotion OBJ: a trusted `promotion-accepted: <OBJ>` line
## followed at once, in the same comment, by a trusted `promotion-delta: <sentence>` line whose sentence
## passes queue_delta_sentence_ok. Prints the sentence of the last such pair; 1 when there is none.
queue_promotion_accepted() { # assoc-lines obj -> sentence; 1 none
  local s
  s="$(printf '%s\n' "$1" | awk -F'\t' -v o="promotion-accepted: $2" '
    function trusted() { return $1 == "OWNER" || $1 == "MEMBER" || $1 == "COLLABORATOR" }
    trusted() && prev && index($2, "promotion-delta: ") == 1 { s = substr($2, 18); sub(/[[:space:]]+$/, "", s) }
    { t = $2; sub(/[[:space:]]+$/, "", t); prev = trusted() && t == o }
    END { if (s != "") print s }')"
  [ -n "$s" ] && queue_delta_sentence_ok "$s" && printf '%s\n' "$s"
}
## The reading the integrator pre-stated at review time (#2103): `--enqueue N=SHA --promotion "<s>."`
## writes a trusted `promotion-prestated: <s>` line at once after its `queue-head: <SHA>` line, and a
## `promotion-stated-by: <who>, <when>` line after that. Only the LAST trusted queue-head marker counts,
## and only for HEAD: a re-enqueue, at a new head or without --promotion, drops the sentence. Prints the
## sentence (it must pass queue_delta_sentence_ok), then who stated it and when; 1 when there is none.
queue_promotion_prestated() { # assoc-lines head -> sentence NL who-when; 1 none
  local out s
  out="$(printf '%s\n' "$1" | awk -F'\t' -v want="$2" '
    function trusted() { return $1 == "OWNER" || $1 == "MEMBER" || $1 == "COLLABORATOR" }
    { t = $2; sub(/[[:space:]]+$/, "", t); p = prev; q = sprev; prev = ""; sprev = 0 }
    trusted() && p != "" && index(t, "promotion-prestated: ") == 1 { s = substr(t, 22); w = ""; sprev = 1 }
    trusted() && q && index(t, "promotion-stated-by: ") == 1 { w = substr(t, 22) }
    trusted() && t ~ /^queue-head: [0-9a-f]+$/ && length(t) == 52 { h = substr(t, 13); s = ""; w = ""; prev = h }
    END { if (h == want && s != "") { print s; print w } }')"
  s="$(printf '%s\n' "$out" | head -n 1)"
  [ -n "$s" ] && queue_delta_sentence_ok "$s" && printf '%s\n' "$out"
}
## Is OBJ the promotion of the gated merge GATED? One commit whose one parent is GATED, changing
## seed/alatyr and nothing outside the atomic set (AGENTS.md "Reproducibility"; land.sh's
## LAND_TAIL_RESEED_RE), so the provenance walk reads it as the reseed tail it is.
queue_promotion_shape_ok() { # gated obj -> 0 ok, 1 not
  local files
  [ "$(git rev-list --parents -n 1 "$2" 2>/dev/null)" = "$(git rev-parse "$2" 2>/dev/null) $1" ] || return 1
  files="$(git diff --name-only "$1" "$2" 2>/dev/null)" && printf '%s\n' "$files" | grep -qx seed/alatyr || return 1
  ! printf '%s\n' "$files" | grep -Evq '^(package\.al|seed/alatyr|seed/VERSION|seed/HISTORY\.md|scripts/package_cli_test\.sh|CHANGELOG\.md|changelog\.d/[1-9][0-9]*-[a-z0-9-]+\.md)$'
}
## Fill what the queue can of the PROMOTE-OWED markers `scripts/promote.sh prepare` left in DIR: the WHY
## (the members and their issues), the version class (PATCH), the subject, an empty release's CHANGELOG
## line, and in place of the delta sentence the pointer to where the integrator states it on
## acceptance (`promotion-delta:`, queue_promotion_accepted). Each marker line is matched exactly as
## promote.sh writes it; a line it does not know keeps its marker, and `promote.sh commit` refuses.
queue_promotion_fill() { # dir old new gated members-text prs-text
  local d="$1" o="$2" n="$3" g="$4" m="$5" p="$6" f
  _qpf() { # file from to: the first occurrence of FROM on each line, replaced
    [ -f "$1" ] || return 0
    awk -v a="$2" -v b="$3" '{ i = index($0, a); if (i) $0 = substr($0, 1, i - 1) b substr($0, i + length(a)); print }' "$1" > "$1.qpf" &&
      mv "$1.qpf" "$1"
  }
  f="$d/seed/HISTORY.md"
  _qpf "$f" "# WHY: PROMOTE-OWED — the change whose emission the seed must carry, with its issue." \
    "# WHY: the emission of $m, which the merge queue gated as ${g:0:12} and found RESEED OWED (#2046)."
  _qpf "$f" "# PROMOTE-OWED — read target/promote/delta.txt and delta.diff; a delta that resists one sentence is the" \
    "# The integrator's, on acceptance: the \`promotion-delta:\` line on $p (#2074). A delta that resists one sentence is the"
  _qpf "$f" "# VERSION $o -> $n, PROMOTE-OWED: PATCH, MINOR or MAJOR by CHANGELOG.md \"Versioning policy\", and why." \
    "# VERSION $o -> $n, PATCH: the merge queue's promotion of a gated change, with no surface of its own (#2074)."
  _qpf "$d/CHANGELOG.md" "- PROMOTE-OWED — what this generation carries, and its version class." \
    "- The seed is promoted to carry the emission of $m (PATCH; the merge queue, #2074)."
  f="$d/target/promote/COMMIT_MSG"
  _qpf "$f" "chore(seed): promote $o -> $n — PROMOTE-OWED one line on what the seed now carries" \
    "chore(seed): promote $o -> $n — the emission of $p"
  _qpf "$f" "PROMOTE-OWED: why (the issue whose emission the seed must carry)." \
    "Why: the emission of $m, which the merge queue gated as $g and found RESEED OWED (#2046); version class PATCH."
  _qpf "$f" " PROMOTE-OWED: the one sentence." \
    " The one-sentence reading is the integrator's, stated on acceptance as the \`promotion-delta:\` line on $p (#2074)."
  unset -f _qpf
}

## The bisection driver. It calls three functions the caller defines:
##   queue_try PR...   0 green, 1 red, 2 not the PRs' fault (ends the pass, everything stays queued),
##                     3 RESEED OWED
##   queue_land PR...  publish the object queue_try last built for exactly these PRs
##   queue_fail PR     mark one PR red
##   queue_promote PR... promote the seed on the object queue_try last built, and hold it (#2074)
## A red set of n>1 is narrowed to its first floor(n/2); the rest wait behind it in the same pass, so
## a red PR in [a r c] costs five gates: [a r c] red, [a] green and lands, [r c] red, [r] red and
## fails, [c] green and lands. A RESEED OWED set is not narrowed: it is green but for the seed, so the
## whole set is promoted and held, and the pass ends (the hold is first in line, queue_promotion_tend)
## — unless queue_reseed_waits finds another landable PR queued (#2167): then queue_reseed_defer records
## the set as waiting and the rest is gated in its place.
queue_drive() { # PR...
  local set=("$@") rest=() h
  while [ "${#set[@]}" -gt 0 ]; do
    queue_try "${set[@]}"
    case $? in
      0) queue_land "${set[@]}" || return 0
         set=(${rest[@]+"${rest[@]}"}); rest=() ;;
      ## #2167: while another landable PR is queued, the set waits and the others go on first.
      3) if queue_reseed_waits ${rest[@]+"${rest[@]}"} -- "${set[@]}"; then
           queue_reseed_defer "$BUILT_BASE" "${set[@]}"
           set=(${rest[@]+"${rest[@]}"}); rest=()
         else
           queue_promote "${set[@]}"; return 0
         fi ;;
      1) if [ "${#set[@]}" = 1 ]; then
           queue_fail "${set[0]}"
           set=(${rest[@]+"${rest[@]}"}); rest=()
         else
           h=$(( ${#set[@]} / 2 ))
           rest=("${set[@]:h}" ${rest[@]+"${rest[@]}"})
           set=("${set[@]:0:h}")
         fi ;;
      *) return 0 ;;
    esac
  done
}

## ---- speculative stacks on the GitHub runner (#1571) ----
## With ALATYR_QUEUE_RUNNER=github a batch is not gated as one object on omen. The queue composes S1 =
## base+A, S2 = S1+B, … up to ALATYR_QUEUE_DEPTH, gates every Sk at once as its own gate/** run, and
## lands the deepest green stack that no red one precedes (#2093) in ONE push of exactly that object,
## without waiting for the shallower stacks it contains. Each stack adds one member, so a red Sk over a
## green S(k-1) has already isolated its member: that is the bisection's answer, reached in one round
## instead of log2(n) gates in a row. A batch that bisection would have split further is still split:
## the members after the red one are recomposed on the new main.

## What one round of stacks decided. Input: the base the stacks were composed on, what main is now,
## and one verdict per stack in order — g green, r red (the run's own FAILURES verdict), p RESEED OWED
## (#2074), i red whose class is infra (#2151: the runner broke; like n it blames no one and holds no
## deeper green back), n anything else (cancelled, timed out, no verdict, a verdict for another object).
## Prints `land K`, then the reason the round went no deeper: `fail J` (stack J red over a green prefix:
## member J is red), `promote J` (stack J owes a promotion over a green prefix), `infra J` (stack J is
## an infra red: member J is gated again, bounded), `stop J` (stack J has no
## verdict that blames anyone) or `moved` (main is no longer the base: no verdict counts, nothing
## lands, everything is recomposed next pass).
## #2093: K is the DEEPEST green stack that no red (r) or promotion (p) stack precedes, not the end of
## the first run of greens. Sk is S(k-1) plus one member, gated whole, so a green Sk is a verdict on every
## member below it, and a shallower stack still running (or lost: n) holds nothing back. A red or a
## promotion below it still stops there: that verdict blames or holds a member, whatever comes after.
queue_stack_plan() { # base main-now verdict...
  local base="$1" now="$2" k=0 i=0 v; shift 2
  [ -n "$base" ] && [ "$base" = "$now" ] || { echo "land 0 moved"; return; }
  local vs=("$@")
  for v in "$@"; do
    i=$((i + 1))
    case "$v" in
      g) k=$i ;;
      r|p) break ;;
    esac
  done
  [ "$k" -lt "$#" ] || { echo "land $k"; return; }
  case "${vs[$k]}" in
    r) echo "land $k fail $((k + 1))" ;;
    p) echo "land $k promote $((k + 1))" ;;
    i) echo "land $k infra $((k + 1))" ;;
    *) echo "land $k stop $((k + 1))" ;;
  esac
}

## The verdict of one stack's run. Input: the stack's object, the run as `headSha<TAB>status<TAB>
## conclusion` from `gh run list`, and the gate.log of its `gate-<sha>` artifact. 0 green: the run
## gated exactly this object, completed with success, and its log holds ONE verdict line and it is
## GREEN. 1 red: the same object, completed with failure, the one verdict line is FAILURES, AND some
## part ran its stages and gave its own `--- full part <p>: FAILURES` verdict — a stage failed. The
## aggregate also says FAILURES when a part has no log or stopped before its verdict (a lost runner,
## a nix install that failed): that is omen's "no verdict", not the member's red.
## 2 otherwise — another object's run, still running, cancelled or timed out (an operator act or the
## runner's, not the member's), or a log without exactly one verdict line: never green, never blamed.
## 3 RESEED OWED, as queue_gate_verdict's 3.
queue_runner_verdict() { # object run-line gate-log
  local sha st co n
  IFS=$'\t' read -r sha st co _ <<< "$2"
  [ -n "$1" ] && [ "$sha" = "$1" ] && [ "$st" = completed ] || return 2
  ## the verdict lines; `*** FULL GATE CLASS:` (#2071) follows a red one and is not a second verdict
  n="$(grep -c '^\*\*\* FULL GATE:' "$3" 2>/dev/null)"
  [ "$n" = 1 ] || return 2
  [ "$co" = success ] && grep -q '^\*\*\* FULL GATE: GREEN (sweeps RAN) \*\*\*$' "$3" && return 0
  [ "$co" = failure ] && grep -q '^\*\*\* FULL GATE: FAILURES \*\*\*$' "$3" &&
    grep -qE '^--- full part [a-z0-9-]+: FAILURES' "$3" && return 1
  ## #2043: RESEED OWED concludes `success` (gate.yml). Every part ran, and the fixpoint part gave its
  ## own RESEED OWED verdict, so this stack owes a promotion: 3, never red (#2074).
  [ "$co" = success ] && grep -q "$QUEUE_RESEED_OWED_RE" "$3" &&
    grep -qx -- '--- full part fixpoint: RESEED OWED ---' "$3" && return 3
  return 2
}
## #2151: is a red stack's class infra — the runner broke (a 503 at checkout, a lost part), not the
## member? Read with the classifier the gate's own `*** FULL GATE CLASS:` line comes from, never a second
## reading of the log here: one source of truth.
queue_red_is_infra() { # gate-log -> 0 infra, 1 any other class
  [ "$(bash "$ROOT/scripts/full_parts.sh" --classify "$1" 2>/dev/null)" = infra ]
}
## How many times an infra-class red stack is gated again for the same member at the same head before
## the member leaves the queue with an infra comment. One: a transient runner fault (GitHub 503, a lost
## runner) clears within the minutes before the re-gate, while each runner gate holds the pool for up to
## ~2.5 h, and a second infra red in a row at one head is the pattern the no-verdict strike already
## treats as "not transient" — a persistent outage, or a PR that breaks the runner in a way the
## classifier reads as infra — which a person must look at.
QUEUE_INFRA_REGATES=1

## Are these the stacks of these members on this base? S1's first parent is the base and its second
## the member's reviewed head, Sk's first parent is S(k-1): so a green verdict counts only for the base
## it was composed on — an object composed on an older main is a different object and fails here.
queue_stack_chain_ok() { # base object=head...
  local prev="$1" pair obj head; shift
  [ "$#" -gt 0 ] || return 1
  for pair in "$@"; do
    obj="${pair%%=*}"; head="${pair#*=}"
    [ "$(git rev-list --parents -n 1 "$obj" 2>/dev/null | wc -w | tr -d ' ')" = 3 ] &&
      [ "$(git rev-parse "$obj^1" 2>/dev/null)" = "$prev" ] &&
      [ "$(git rev-parse "$obj^2" 2>/dev/null)" = "$head" ] || return 1
    prev="$obj"
  done
}

## ---- a member the queue cannot push (#2115) ----
## The queue pushes over HTTPS with a token that lacks the `workflow` scope, so GitHub refuses any push
## — a gate/queue-<sha> branch or main — whose new commits change .github/workflows/**. Such a member
## cannot be gated or published by the queue at all, and every stack above it carries its commits, so
## one such member used to end every pass and jam the members stacked under it. It is dropped instead.

## Does the member's own change touch .github/workflows/**? Its diff from its merge base with BASE —
## what it adds, not what main moved under it — with renames split, so a file moved or deleted out of
## the directory counts. 0 it does (the paths printed), 1 it does not, 2 git could not tell.
queue_touches_workflows() { # base head -> paths; 0 touches, 1 not, 2 unknown
  local mb out
  mb="$(git merge-base "$1" "$2" 2>/dev/null)" || return 2
  out="$(git diff --no-renames --name-only "$mb" "$2" -- .github/workflows 2>/dev/null)" || return 2
  [ -n "$out" ] || return 1
  printf '%s\n' "$out"
}
## Is this push's stderr GitHub's refusal of a workflow change? The backstop for what the diff above
## does not see (a commit that changes a workflow and a later one that reverts it).
queue_push_workflow_refused() { # push-stderr -> 0 yes, 1 no
  printf '%s\n' "$1" | grep -qE 'refusing to allow .* to create or update workflow'
}

## The stacks driver. It calls the functions the caller defines:
##   queue_stack_build PR...  compose STACK=(S1 … Sn) on origin/main, base STACK_BASE; non-zero ends the pass
##   queue_stack_gate         gate every stack at once; SV=(one g, r, p or n per stack, in order); 4 when
##                            GitHub refused the push of stack STACK_DROP as a workflow change (#2115)
##   queue_stack_handland J PR  that refusal: PR leaves the queue for a hand landing; the rest is recomposed
##   queue_main_now           print what main is now
##   queue_stack_land K PR... publish stack K, which holds exactly these PRs
##   queue_stack_fail J PR    stack J is red over a green prefix: mark its member PR red
##   queue_stack_stop J PR    stack J, which PR completes, has no verdict: a strike, the pass ends
##   queue_stack_infra J PR   stack J is an infra-class red (#2151): 0 gate PR again, 1 the bound is
##                            spent (PR has left the queue with an infra comment), the pass ends
##   queue_stack_promote J PR... stack J owes a promotion for its top members PR...: promote and hold
##                            it, the pass ends (#2074); several when RESEED OWED stacks sit on each
##                            other (#2178)
##   queue_stack_defer J PR...   stack J owes a promotion while other landable PRs are queued
##                            (queue_reseed_waits): PR... wait, the members after them go on (#2167)
QUEUE_DEPTH="${ALATYR_QUEUE_DEPTH:-3}"
queue_stack_drive() { # PR...
  local rest=("$@") n plan k what j now vs i before t owed oh after
  case "$QUEUE_DEPTH" in ''|0*|*[!0-9]*) say "ALATYR_QUEUE_DEPTH must be a positive number, not '$QUEUE_DEPTH'"; return 0 ;; esac
  while [ "${#rest[@]}" -gt 0 ]; do
    n="${#rest[@]}"; [ "$n" -gt "$QUEUE_DEPTH" ] && n="$QUEUE_DEPTH"
    before="${#rest[@]}"
    queue_stack_build "${rest[@]:0:n}" || return 0
    STACK_DROP=""; queue_stack_gate; i=$?
    if [ "$i" = 4 ] && [ "${STACK_DROP:-0}" -ge 1 ] 2>/dev/null && [ "$STACK_DROP" -le "$n" ]; then
      j="$STACK_DROP"   # #2115: that member leaves the queue; the others are composed again without it
      queue_stack_handland "$j" "${rest[$((j - 1))]}"
      rest=("${rest[@]:0:j-1}" "${rest[@]:j}")
      continue
    fi
    [ "$i" = 0 ] || return 0
    now="$(queue_main_now)" || return 0
    vs=(); for ((i = 0; i < n; i++)); do vs+=("${SV[i]:-n}"); done   # a stack with no verdict is n
    plan="$(queue_stack_plan "$STACK_BASE" "$now" "${vs[@]}")"
    read -r _ k what j <<< "$plan"
    if [ "$k" -gt 0 ]; then queue_stack_land "$k" "${rest[@]:0:k}" || return 0; fi
    case "$what" in
      fail) queue_stack_fail "$j" "${rest[$((j - 1))]}"; rest=("${rest[@]:j}") ;;
      stop) queue_stack_stop "$j" "${rest[$((j - 1))]}"; return 0 ;;
      ## #2167: while another landable PR is queued, member J waits and the others go on first.
      ## Never a solo stack on the runner (#2149): its RESEED OWED is the integrator's, handed over by
      ## queue_stack_promote, since its predicted oracle never reaches a promotion's object.
      ## #2178: a RESEED OWED member right above J whose head contains an owed member's head carries
      ## member J's change, so it owes the same promotion: it promotes (or waits) WITH member J, as
      ## stack T. Decided by ancestry, never by the verdict: on the runner every stack above S_J says
      ## RESEED OWED, whether or not its own member depends on J. Every other later member is AFTER.
      promote) t="$j"; owed=("${rest[j-1]}"); oh=("${HEAD[${rest[j-1]}]:-}")
               while [ "$t" -lt "$n" ] && [ "${vs[t]}" = p ] && queue_reseed_contains "${HEAD[${rest[t]}]:-}" "${oh[@]}"; do
                 owed+=("${rest[t]}"); oh+=("${HEAD[${rest[t]}]:-}"); t=$((t + 1)); done
               after=("${rest[@]:t}")
               if [ "$QUEUE_STACK_SOLO" != 1 ] && queue_reseed_waits ${after[@]+"${after[@]}"} -- "${owed[@]}"; then
                 queue_stack_defer "$t" "${owed[@]}"; rest=("${rest[@]:t}")
               else
                 queue_stack_promote "$t" "${owed[@]}"; return 0
               fi ;;
      ## #2151: never isolated, never relabelled: member J heads the next round, at most
      ## QUEUE_INFRA_REGATES times per head (queue_stack_infra counts); spent, the pass ends.
      infra) queue_stack_infra "$j" "${rest[$((j - 1))]}" || return 0
             rest=("${rest[@]:k}"); continue ;;
      moved) return 0 ;;
      '') rest=("${rest[@]:k}") ;;
      *) say "internal: the stack plan '$plan' is not one the driver knows; this pass ends"; return 0 ;;
    esac
    [ "${#rest[@]}" -lt "$before" ] ||
      { say "internal: a round of stacks settled no member; this pass ends"; return 0; }
  done
}

## ---- a RESEED OWED member waits for the landable ones (#2167): its deciders ----
## A promotion takes hours (`promote.sh prepare`, then a gate) and cannot outlive a main that moved, so
## while it runs nothing else can land. So it is not started while another queued PR can land without
## it: the RESEED OWED member WAITS (queue_reseed_defer records it), the others land first, and its
## promotion starts once nothing else landable is queued — on the exact base it was gated on when main
## has not moved since (the recorded gate still holds: a promotion is prepared on that object, whose
## parent is that base), else composed and gated again on the tip they left. A wait is bounded by
## QUEUE_RESEED_WAIT, so a steady stream of other PRs never starves it.

## Wait, or promote now? AGE is the seconds since the member first waited at its head (nothing: it has
## not waited yet; anything not a number: a time the queue cannot trust), OTHERS the number of other
## landable PRs queued. 0 wait, 1 promote now: nothing else is queued, the bound is spent, or the time
## is garbled — which never holds a promotion back.
queue_reseed_defers() { # age limit others -> 0 wait, 1 promote now
  case "$3" in ''|*[!0-9]*) return 1 ;; esac
  [ "$3" -gt 0 ] || return 1
  [ -n "$1" ] || return 0
  case "$1" in *[!0-9]*) return 1 ;; esac
  case "$2" in ''|*[!0-9]*) return 1 ;; esac
  [ $((10#$1)) -lt $((10#$2)) ]
}
## The other landable PRs: each candidate (a later member of this round, or a PR labelled `queue`) that
## is neither one the RESEED OWED object holds nor one already waiting on a promotion, once each.
queue_reseed_others() { # "owed PR..." "waiting PR..." candidate... -> one PR per line
  local skip=" $1 $2 " p; shift 2
  for p in "$@"; do
    case "$skip" in *" $p "*) continue ;; esac
    skip="$skip$p "; echo "$p"
  done
}
## The order a pass screens the queued PRs in: a member whose wait is spent first (it is promoted now),
## then every PR that is not waiting, then the waiting ones — so ALATYR_QUEUE_MAX never fills with
## waiting members while a landable PR stands behind them.
queue_reseed_order() { # "waiting PR..." "overdue PR..." PR... -> one PR per line
  local w=" $1 " o=" $2 " p; shift 2
  for p in "$@"; do case "$o" in *" $p "*) echo "$p" ;; esac; done
  for p in "$@"; do case "$w$o" in *" $p "*) ;; *) echo "$p" ;; esac; done
  for p in "$@"; do case "$o" in *" $p "*) ;; *) case "$w" in *" $p "*) echo "$p" ;; esac ;; esac; done
}
## May a waiting set be promoted on its recorded gate, with no gate again? Only when main is still the
## base its object was composed on, and every member of that object is still queued at its recorded head
## (SCREENED: `PR=HEAD` of this pass's screen). 0 yes, 1 compose and gate again on main.
queue_reseed_reuse_ok() { # main-now under "PR=HEAD..." "PR=HEAD..." -> 0 reuse, 1 not
  local m
  [ -n "$1" ] && [ "$1" = "$2" ] && [ -n "$3" ] || return 1
  for m in $3; do case " $4 " in *" $m "*) ;; *) return 1 ;; esac; done
}

## The exact number of checks queue_self_test runs, compared with -ne like land.sh's.
QUEUE_SELFTEST_EXPECTED=312  # 49, +6 #1383, +7 #1386, +9 #1423, +2 #1526, +9 #1390, +38 #1571, +12 #1957, +4 #2044, +7 #2043, +20 #2074, +41 #2074 reseed, +5 #2093, +1 #2071, +5 #2079, +12 #2103, +10 #2115, +9 #2074 carry, +2 #2131, +2 #2143, +5 #2151, +3 #2164, +13 #2167, +26 #2149, +5 #2178, +1 #2102, +1 #1510, +5 #2172, +3 #1438
queue_self_test() {
  local k=0 bad="" log t qland_def qprom_def qsprom_def qsgate_def
  qland_def="$(declare -f queue_land)"   # the driver rows below replace it with a fake; #2074's rows need it
  qprom_def="$(declare -f queue_promote)"   # likewise
  qsprom_def="$(declare -f queue_stack_promote)"
  qsgate_def="$(declare -f queue_stack_gate)"   # the driver rows replace it with a fake; #2115's rows need it
  local qsland_def; qsland_def="$(declare -f queue_stack_land)"   # likewise, for #2149's rows
  local qfail_def qsfail_def   # likewise, for #2151's driver rows
  qfail_def="$(declare -f queue_fail)"; qsfail_def="$(declare -f queue_stack_fail)"
  local qqp_def qrd_def qsd_def   # likewise, for #2167's driver rows
  qqp_def="$(declare -f queue_queued_prs)"; qrd_def="$(declare -f queue_reseed_defer)"; qsd_def="$(declare -f queue_stack_defer)"
  _ck() { k=$((k+1)); [ "$1" = 0 ] || bad="$bad $2"; }
  local qhn_def; qhn_def="$(declare -f queue_heads_now)"   # every head stands still but in #2172's rows
  queue_heads_now() { local p; for p in "$@"; do printf '%s\trefs/pull/%s/head\n' "${HEAD[$p]:-}" "$p"; done; }
  local a=1111111111111111111111111111111111111111 b=2222222222222222222222222222222222222222
  t="$(printf 'OWNER\treview ok\nOWNER\tqueue-head: %s\nMEMBER\tqueue-head: %s\nCONTRIBUTOR\tqueue-head: %s' "$a" "$b" "$a")"
  [ "$(queue_marker_head "$t")" = "$b" ]; _ck $? marker-did-not-take-the-last-trusted-head
  [ "$(queue_marker_head "$(printf 'NONE\tqueue-head: %s' "$a")")" = "" ]; _ck $? marker-trusted-an-outside-author
  [ -z "$(queue_marker_head "$(printf 'OWNER\tqueue-head: %s' "${a:0:12}")")" ]; _ck $? marker-took-an-abbreviated-sha
  [ -z "$(queue_marker_head "$(printf 'OWNER\tsee queue-head: %s' "$a")")" ]; _ck $? marker-took-a-mid-line-mention
  [ -z "$(queue_marker_head "")" ]; _ck $? marker-invented-a-head
  # Entry rules, each refusal and the one acceptance.
  [ -z "$(queue_entry_refusal main false "" "x

Closes #1")" ]; _ck $? entry-refused-a-ready-PR
  [ -n "$(queue_entry_refusal release false "" "Closes #1")" ]; _ck $? entry-took-a-PR-into-another-branch
  [ -n "$(queue_entry_refusal main true "" "Closes #1")" ]; _ck $? entry-took-a-draft
  [ -n "$(queue_entry_refusal main false "pilot,hold" "Closes #1")" ]; _ck $? entry-took-a-held-PR
  [ -n "$(queue_entry_refusal main false "" "fixes the bug")" ]; _ck $? entry-took-a-PR-with-no-marker
  [ -n "$(queue_entry_refusal main false "" "Closes #1
Refs #2")" ]; _ck $? entry-took-a-PR-with-two-markers
  [ -n "$(queue_entry_refusal main false "" "this Closes #1 mid-line")" ]; _ck $? entry-took-a-mid-line-marker
  [ "$(queue_relation_link "$(printf 'Partly Fixes #5 too, and Closes #9 mid-line.\n\nRefs #1127')")" = "Refs #1127" ]; _ck $? link-not-the-line-initial-marker
  [ "$(queue_relation_link "$(printf 'x\nCloses #7 (all of it)')")" = "Closes #7" ]; _ck $? link-not-normalised
  queue_head_ok "$a" "$a"; _ck $? head-check-refused-the-reviewed-head
  queue_head_ok "$a" "$b"; [ $? = 1 ]; _ck $? head-check-took-a-moved-head
  queue_head_ok "" ""; [ $? = 1 ]; _ck $? head-check-took-no-head
  # The gate verdict needs both the exit code and the line.
  mkdir -p "$ROOT/target" && t="$(mktemp -d "$ROOT/target/queue-selftest.XXXXXX")" || return 1
  printf 'stuff\n*** FULL GATE: GREEN (sweeps RAN) ***\n' > "$t/green"
  printf 'stuff\n*** FULL GATE: FAILURES ***\n' > "$t/red"
  queue_gate_green 0 "$t/green"; _ck $? gate-verdict-refused-a-green-gate
  queue_gate_green 0 "$t/red"; [ $? = 1 ]; _ck $? gate-verdict-took-rc0-without-the-green-line
  queue_gate_green 1 "$t/green"; [ $? = 1 ]; _ck $? gate-verdict-took-a-green-line-with-rc1
  ! queue_gate_green 0 "$t/none"; _ck $? gate-verdict-took-a-missing-log
  queue_gate_verdict 1 "$t/red"; [ $? = 1 ]; _ck $? gate-verdict-did-not-blame-a-red-gate
  printf 'error: nix develop failed\n' > "$t/died"
  queue_gate_verdict 1 "$t/died"; [ $? = 2 ]; _ck $? gate-verdict-blamed-the-PRs-for-a-gate-that-never-ran
  # #2043: RESEED OWED is never green; #2074: nor red — its own verdict, 3, which a promotion answers.
  printf 'stuff\n*** FULL GATE: RESEED OWED (sweeps RAN) ***\n' > "$t/owed"
  queue_gate_green 3 "$t/owed"; [ $? = 1 ]; _ck $? gate-verdict-took-RESEED-OWED-as-green
  queue_gate_green 0 "$t/owed"; [ $? = 1 ]; _ck $? gate-verdict-took-RESEED-OWED-with-rc0-as-green
  queue_gate_verdict 3 "$t/owed"; [ $? = 3 ]; _ck $? gate-verdict-did-not-give-RESEED-OWED-its-own-verdict
  queue_gate_verdict 1 "$t/owed"; [ $? = 2 ]; _ck $? gate-verdict-took-RESEED-OWED-from-a-gate-that-did-not-exit-3
  printf '*** FULL GATE: RESEED OWED (sweeps RAN) ***\n\n*** NOT LANDABLE — gate rc 3, post-gate assertions ok ***\n' > "$t/s-owed"
  [ "$(queue_solo_outcome "$t/s-owed")" = reseed ]; _ck $? solo-did-not-tell-RESEED-OWED-from-red
  # The solo outcomes, one log each.
  printf '*** FULL GATE: GREEN (sweeps RAN) ***\n\n*** GATE GREEN on the merged tree — %s is landable ***\n' "$a" > "$t/s-green"
  [ "$(queue_solo_outcome "$t/s-green")" = "green $a" ]; _ck $? solo-missed-green
  printf '*** GATE GREEN on the merged tree — %s is landable ***\n*** GATE GREEN on the merged tree — %s is landable ***\n' "$a" "$b" > "$t/s-two"
  [ "$(queue_solo_outcome "$t/s-two")" = infra ]; _ck $? solo-took-two-green-objects
  printf '*** FULL GATE: FAILURES ***\n\n*** NOT LANDABLE — gate rc 1, post-gate assertions ok ***\n' > "$t/s-red"
  [ "$(queue_solo_outcome "$t/s-red")" = red ]; _ck $? solo-missed-red
  printf '  pre-walk MISMATCH |   MISPREDICTED x\n\n*** NOT LANDABLE — the corpus pre-walk does not realise the rebased scripts/corpus.expected-delta; the full gate was not run ***\n' > "$t/s-prewalk"
  [ "$(queue_solo_outcome "$t/s-prewalk")" = red ]; _ck $? solo-missed-a-pre-walk-refusal-of-a-rebased-delta
  printf '*** FULL GATE: GREEN (sweeps RAN) ***\n\n*** NOT LANDABLE — gate rc 0, post-gate assertions FAILED ***\n' > "$t/s-moved-tree"
  [ "$(queue_solo_outcome "$t/s-moved-tree")" = infra ]; _ck $? solo-blamed-the-PR-for-a-tree-that-moved
  printf '*** NOT LANDABLE — a second walk of the same tree did not reproduce the oracle (rc 1) ***\n' > "$t/s-walk"
  [ "$(queue_solo_outcome "$t/s-walk")" = infra ]; _ck $? solo-blamed-the-PR-for-a-nondeterministic-walk
  printf '*** FULL GATE: FAILURES ***\n\n*** NOT LANDABLE — gate rc 1, post-gate assertions FAILED ***\n' > "$t/s-red-moved"
  [ "$(queue_solo_outcome "$t/s-red-moved")" = infra ]; _ck $? solo-blamed-the-PR-for-a-red-gate-on-a-moved-tree
  printf 'error: nix develop failed\n\n*** NOT LANDABLE — gate rc 1, post-gate assertions ok ***\n' > "$t/s-died"
  [ "$(queue_solo_outcome "$t/s-died")" = infra ]; _ck $? solo-blamed-the-PR-for-a-gate-that-never-ran
  printf '\n*** LAND REFUSED (pending follow) — the merge cannot carry it ***\n' > "$t/s-follow"
  [ "$(queue_solo_outcome "$t/s-follow")" = follow ]; _ck $? solo-blamed-the-PR-for-a-follow-its-merge-could-not-carry
  printf '\n*** LAND REFUSED (PR shape) — nothing was merged ***\n' > "$t/s-shape"
  [ "$(queue_solo_outcome "$t/s-shape")" = refused ]; _ck $? solo-missed-a-shape-refusal
  printf '\n*** LAND REFUSED (head moved) — x ***\n' > "$t/s-head"
  [ "$(queue_solo_outcome "$t/s-head")" = moved ]; _ck $? solo-missed-a-moved-head
  printf '\n*** LAND REFUSED (provenance of main) — nothing was merged ***\n' > "$t/s-prov"
  [ "$(queue_solo_outcome "$t/s-prov")" = infra ]; _ck $? solo-blamed-the-PR-for-provenance
  [ "$(queue_strike "$t" "1=$a")" = 1 ] && [ "$(queue_strike "$t" "1=$a")" = 2 ] && [ "$(queue_strike "$t" "1=$b")" = 1 ]
  _ck $? strikes-not-counted-per-PR-and-head
  queue_strike_clear "$t" "1=$a"; [ "$(queue_strike "$t" "1=$a")" = 1 ]; _ck $? strikes-not-cleared-by-a-verdict
  rm -rf "$t"
  [ "$(queue_push_args "$a" "$b")" = "--no-verify origin $a:refs/heads/main --force-with-lease=refs/heads/main:$b" ]
  _ck $? push-arguments-are-not-the-leased-exact-object
  # The batch's xbackend baseline commit (#1383): coverage publishes the commit, none the gated object.
  [ "$(queue_follow_object "$(printf '  the gate: x\nxbackend-follow: none')" "$a")" = "$a" ]; _ck $? follow-zero-coverage-did-not-publish-the-gated-object
  [ "$(queue_follow_object "xbackend-follow: commit $b paths+2 rows+6" "$a")" = "$b" ]; _ck $? follow-coverage-did-not-publish-the-baseline-commit
  ! queue_follow_object "$(printf '  REFUSE: the baseline commit changes {a b}\n')" "$a" >/dev/null; _ck $? follow-took-a-refusal-as-a-verdict
  ! queue_follow_object "$(printf 'xbackend-follow: none\nxbackend-follow: commit %s paths+1 rows+1' "$b")" "$a" >/dev/null; _ck $? follow-took-two-verdicts
  ! queue_follow_object "xbackend-follow: commit ${b:0:12} paths+1 rows+1" "$a" >/dev/null; _ck $? follow-took-an-abbreviated-commit
  ! queue_follow_object "xbackend-follow: commit $a paths+1 rows+1" "$a" >/dev/null; _ck $? follow-took-the-gated-object-as-its-own-baseline-commit
  # queue_follow's own recheck, driven with land.sh's report stubbed (#1386). Each wrong commit has the
  # right numbers and fails exactly ONE clause: an empty commit between it and the gated object (parent),
  # a second parent (count), a second file (path set). DRY=screen gated nothing and must not run land.sh.
  local here="$PWD" xg xp xe xok xpar xtwo xfile qd="$DRY" qb="$BUILT" qbb="$BUILT_BASE" qbf="$BUILT_FOR" qgl="$GATE_LOG" lt
  t="$(mktemp -d "$ROOT/target/queue-selftest.XXXXXX")" && cd "$t" && git init -q . || { cd "$here"; return 1; }
  export GIT_AUTHOR_NAME=st GIT_AUTHOR_EMAIL=st@example.invalid GIT_COMMITTER_NAME=st GIT_COMMITTER_EMAIL=st@example.invalid
  mkdir scripts && printf 'paths=1\nrows=1\n' > scripts/xbackend_diff.baseline && printf 'x\n' > other &&
    printf 'src=4022\n## lib-coverage-ok: #1084 — planted: an ack the follow keeps.\nlib=218\n' > scripts/ir_census.src.baseline &&
    printf 'x86_64=4644\naarch64=2663\nriscv64=2663\nwasm=2094\n' > scripts/ir_census.targets.baseline &&
    printf '# planted prose\nsrc=1772\nlib=962\ncorpus=2278\nrefused=921\n' > scripts/ir_census.x86legacy.baseline &&
    git add -A && xg="$(git commit-tree "$(git write-tree)" -m g)" &&
    xe="$(git commit-tree "$xg^{tree}" -p "$xg" -m e)" &&
    printf 'paths=3\nrows=7\n' > scripts/xbackend_diff.baseline && git add -A && xp="$(git write-tree)" &&
    xok="$(git commit-tree "$xp" -p "$xg" -m ok)" && xpar="$(git commit-tree "$xp" -p "$xe" -m par)" &&
    xtwo="$(git commit-tree "$xp" -p "$xg" -p "$xe" -m two)" &&
    printf 'y\n' > other && git add -A && xfile="$(git commit-tree "$(git write-tree)" -p "$xg" -m file)" ||
    { cd "$here"; return 1; }
  xgl() { printf 'xbackend diff: paths=1 rows=1 sources=9 hw-defined=0 raw-escape=0 target-na=0 quiet=0 attributed=0 unexplained=0 %s\n' "$1" > "$t/gate.log"; }
  xgl 'new-paths=2 new-rows=6'
  queue_follow_run() { echo run >> "$t/ran"; printf 'xbackend-follow: commit %s paths+2 rows+6\n' "${QF_C:-}"; }
  qf() { QF_C="$1" DRY=0 BUILT="$xg" GATE_LOG="$t/gate.log"; queue_follow 1309 2>/dev/null; } # commit -> what the queue would publish
  [ "$(qf "$xok")" = "$xok" ]; _ck $? follow-refused-the-one-child-moving-the-baseline-alone
  [ "$(qf "$xpar")" = "" ] && [ "$(qf "$xpar" >/dev/null; echo $?)" = 1 ]; _ck $? follow-took-a-commit-on-another-parent
  [ "$(qf "$xtwo")" = "" ] && [ "$(qf "$xtwo" >/dev/null; echo $?)" = 1 ]; _ck $? follow-took-a-two-parent-commit
  [ "$(qf "$xfile")" = "" ] && [ "$(qf "$xfile" >/dev/null; echo $?)" = 1 ]; _ck $? follow-took-a-commit-changing-a-second-file
  # #1526: the move is the gate's new + x86fix figures, read from the gate's own line, never land.sh's word.
  xgl 'new-paths=1 new-rows=2 x86fix-paths=1 x86fix-rows=4'
  [ "$(qf "$xok")" = "$xok" ]; _ck $? follow-refused-a-move-by-new-plus-x86fix
  xgl 'new-paths=2 new-rows=5 x86fix-paths=0 x86fix-rows=0'
  [ "$(qf "$xok")" = "" ] && [ "$(qf "$xok" >/dev/null; echo $?)" = 1 ]; _ck $? follow-took-a-move-the-gate-line-does-not-hold
  xgl 'new-paths=2 new-rows=6'
  rm -f "$t/ran"; [ "$(DRY=screen; BUILT="$xg"; queue_follow 1309 2>/dev/null)" = "$xg" ] && [ ! -e "$t/ran" ]
  _ck $? follow-under-dry-screen-ran-land-or-published-another-object
  # #1957: the same commit carries the IR floors the gate grew. The queue reads the GREW lines itself and
  # wants each grown `<key>=A` set to B, every other line (the ack too) byte for byte, nothing else.
  [ "$(queue_follow_object "xbackend-follow: commit $b paths+0 rows+0 floors+2" "$a")" = "$b" ]; _ck $? follow-floors-verdict-did-not-publish-the-commit
  ! queue_follow_object "xbackend-follow: commit $b paths+0 rows+0 floors+0" "$a" >/dev/null; _ck $? follow-took-a-floors-count-of-zero
  local gs gx fsrc ftg fboth fw fd fdrop
  gs='ir src ratchet: NOTE — src/ GREW its builder coverage 4022 -> 4030; raise the floor when landing.'
  gx='ir targets ratchet: x86_64 GREW its IR coverage 4644 -> 4650; raise the floor when landing.'
  xfl() { # xbackend-pair GREW-line... -> gate.log
    local p="$1"; shift; xgl "$p"; [ "$#" = 0 ] || printf '%s\n' "$@" >> "$t/gate.log"; }
  xfc() { # sed-on-src sed-on-targets [xbackend-text [sed-on-x86]] -> a commit on xg
    git show "$xg:scripts/ir_census.x86legacy.baseline" | sed "${4:-}" > scripts/ir_census.x86legacy.baseline &&
    git show "$xg:scripts/ir_census.src.baseline" | sed "$1" > scripts/ir_census.src.baseline &&
      git show "$xg:scripts/ir_census.targets.baseline" | sed "$2" > scripts/ir_census.targets.baseline &&
      git show "$xg:scripts/xbackend_diff.baseline" > scripts/xbackend_diff.baseline &&
      { [ -z "${3:-}" ] || printf '%s' "$3" > scripts/xbackend_diff.baseline; } && printf 'x\n' > other &&
      git add scripts other && git commit-tree "$(git write-tree)" -p "$xg" -m f; } # not -A: gate.log lives here
  fsrc="$(xfc 's/^src=4022$/src=4030/' '')" && ftg="$(xfc '' 's/^x86_64=4644$/x86_64=4650/')" &&
    fboth="$(xfc 's/^src=4022$/src=4030/' 's/^x86_64=4644$/x86_64=4650/' "$(printf 'paths=3\nrows=7\n')")" &&
    fw="$(xfc 's/^src=4022$/src=4031/' '')" && fdrop="$(xfc 's/^src=4022$/src=4030/; /^## /d' '')"
  _ck $? follow-could-not-build-the-floors-commits
  xfl 'new-paths=0 new-rows=0' "$gs"
  [ "$(qf "$fsrc")" = "$fsrc" ]; _ck $? follow-refused-a-src-only-floors-commit-keeping-the-ack
  [ "$(qf "$fw")" = "" ]; _ck $? follow-took-a-floor-number-the-gate-line-does-not-hold
  [ "$(qf "$fdrop")" = "" ]; _ck $? follow-took-a-floors-commit-that-drops-an-ack
  xfl 'new-paths=0 new-rows=0' "$gx"
  [ "$(qf "$ftg")" = "$ftg" ]; _ck $? follow-refused-a-targets-only-floors-commit
  xfl 'new-paths=2 new-rows=6' "$gs" "$gx"
  [ "$(qf "$fboth")" = "$fboth" ]; _ck $? follow-refused-one-commit-moving-xbackend-and-both-floors
  [ "$(qf "$fsrc")" = "" ]; _ck $? follow-took-a-commit-missing-a-moved-file
  xfl 'new-paths=0 new-rows=0'
  [ "$(qf "$fsrc")" = "" ]; _ck $? follow-took-a-floors-commit-the-gate-did-not-grow
  xfl 'new-paths=0 new-rows=0' "${gs/4022 -> /4000 -> }"
  [ "$(qf "$fsrc")" = "" ]; _ck $? follow-took-a-floor-the-gate-measured-against-another-base
  # #2044: an x86 legacy ceiling that FELL is lowered in the same commit, only that key; `refused` and the
  # prose stay, and a FELL that does not fall, or one of `refused`, moves nothing.
  local cs fx fxr
  cs='x86 legacy ratchet: NOTE — src FELL 1772 -> 1700; lower the ceiling when landing.'
  fx="$(xfc '' '' '' 's/^src=1772$/src=1700/')" && fxr="$(xfc '' '' '' 's/^src=1772$/src=1700/; s/^refused=921$/refused=900/')"
  _ck $? follow-could-not-build-the-ceilings-commits
  xfl 'new-paths=0 new-rows=0' "$cs"
  [ "$(qf "$fx")" = "$fx" ] && [ "$(qf "$fxr")" = "" ]; _ck $? follow-refused-a-lowered-ceiling-or-took-a-moved-refused
  xfl 'new-paths=0 new-rows=0' "${cs/-> 1700/-> 1772}"
  [ "$(qf "$fx")" = "" ]; _ck $? follow-took-a-ceiling-that-did-not-fall
  xfl 'new-paths=0 new-rows=0' "${cs/src FELL 1772 -> 1700/refused FELL 921 -> 900}"
  [ "$(qf "$fxr")" = "" ]; _ck $? follow-moved-refused-on-a-refused-fell-line
  # Neither: land.sh says none, and the gated object is what the queue publishes.
  fd="$(declare -f queue_follow_run)"; queue_follow_run() { printf 'xbackend-follow: none\n'; }
  [ "$(qf "")" = "$xg" ]; _ck $? follow-nothing-to-follow-did-not-publish-the-gated-object
  eval "$fd"
  xgl 'new-paths=2 new-rows=6'
  # A refused baseline commit after a green batch labels every member once; it cannot start, nothing.
  comment() { echo "comment:$1" >> "$t/ql"; }; relabel() { echo "relabel:$1 +$2 -$3" >> "$t/ql"; }
  queue_publish() { echo "publish:$1" >> "$t/ql"; }; queue_accept() { echo accept >> "$t/ql"; }
  queue_follow_run() { echo '  REFUSE: the parent baseline is malformed'; }
  DRY=0 BUILT="$xg" BUILT_FOR="1 3" GATE_LOG="$t/gate.log"; HEAD[1]="$a"; HEAD[3]="$b"; : > "$t/ql"
  queue_land 1 3 > "$t/qland.out" 2>/dev/null; lt=$?
  [ "$lt" = 1 ] && [ "$(tr '\n' ';' < "$t/ql")" = 'comment:1;relabel:1 +queue-failed -queue;comment:3;relabel:3 +queue-failed -queue;' ] &&
    [ "$(grep -c ' queue: #[13] refused at follow on ' "$t/qland.out")" = 2 ]
  _ck $? "follow-refusal-did-not-label-each-member-once($(tr '\n' ';' < "$t/ql"))"
  queue_follow_run() { return 2; }; : > "$t/ql"
  queue_land 1 3 > "$t/qland.out" 2>/dev/null; lt=$?
  [ "$lt" = 1 ] && [ ! -s "$t/ql" ]; _ck $? "follow-that-could-not-start-labelled-or-published($(tr '\n' ';' < "$t/ql"))"
  unset -f qf xgl xfl xfc comment relabel queue_publish queue_accept queue_follow_run; unset 'HEAD[1]' 'HEAD[3]' QF_C
  DRY="$qd" BUILT="$qb" BUILT_BASE="$qbb" BUILT_FOR="$qbf" GATE_LOG="$qgl"
  unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
  cd "$here"; rm -rf "$t"
  queue_gate_running "bash scripts/full.sh --force-sweeps"; _ck $? busy-box-missed-a-relative-gate
  queue_gate_running "$(printf 'vim x\n/run/current-system/sw/bin/bash /h/c/scripts/full.sh')"; _ck $? busy-box-missed-an-absolute-gate
  queue_gate_running "$(printf "ssh omen-wan cd c && bash scripts/full.sh\nvim scripts/full.sh\nbash -c tail scripts/full.sh")"
  [ $? = 1 ]; _ck $? busy-box-counted-a-mention-as-a-gate
  # The driver, against a fake gate in which only PR 2 is red.
  log=""
  queue_try()  { log="$log try:$*;"; case " $* " in *' 2 '*) return 1 ;; esac; return 0; }
  queue_land() { log="$log land:$*;"; }
  queue_fail() { log="$log fail:$*;"; }
  queue_drive 1 2 3
  [ "$log" = " try:1 2 3; try:1; land:1; try:2 3; try:2; fail:2; try:3; land:3;" ]
  _ck $? "bisection-plan-for-a-red-middle-PR($log)"
  log=""; queue_drive 1 3 4; [ "$log" = " try:1 3 4; land:1 3 4;" ]; _ck $? "green-batch-not-landed-whole($log)"
  log=""; queue_drive 2; [ "$log" = " try:2; fail:2;" ]; _ck $? "lone-red-PR-not-failed($log)"
  log=""; queue_drive 1 2; [ "$log" = " try:1 2; try:1; land:1; try:2; fail:2;" ]; _ck $? "pair-bisection($log)"
  # Four PRs, the first red: the deferred halves nest, and the older one must survive.
  queue_try()  { log="$log try:$*;"; case " $* " in *' 1 '*) return 1 ;; esac; return 0; }
  log=""; queue_drive 1 2 3 4
  [ "$log" = " try:1 2 3 4; try:1 2; try:1; fail:1; try:2 3 4; land:2 3 4;" ]; _ck $? "nested-deferral($log)"
  # An infrastructure failure or a failed publish AFTER a split still ends the pass.
  queue_try()  { log="$log try:$*;"; case "$*" in '1 2 3') return 1 ;; esac; return 2; }
  log=""; queue_drive 1 2 3; [ "$log" = " try:1 2 3; try:1;" ]; _ck $? "infrastructure-failure-after-a-split-did-not-end-the-pass($log)"
  queue_try()  { log="$log try:$*;"; case "$*" in '1 2 3') return 1 ;; esac; return 0; }
  queue_land() { log="$log land:$*;"; return 1; }
  log=""; queue_drive 1 2 3; [ "$log" = " try:1 2 3; try:1; land:1;" ]; _ck $? "failed-publish-after-a-split-did-not-end-the-pass($log)"
  queue_land() { log="$log land:$*;"; }
  queue_try() { log="$log try:$*;"; return 2; }
  log=""; queue_drive 1 3; [ "$log" = " try:1 3;" ]; _ck $? "infrastructure-failure-did-not-end-the-pass($log)"
  queue_try() { log="$log try:$*;"; return 0; }
  queue_land() { log="$log land:$*;"; return 1; }
  log=""; queue_drive 1 3; [ "$log" = " try:1 3; land:1 3;" ]; _ck $? "failed-publish-did-not-end-the-pass($log)"
  # #2074: a RESEED OWED set is neither bisected nor failed: the whole set is promoted, and the pass ends.
  # #2167: ... once no other landable PR is queued (QQ: what GitHub lists as queued); until then it
  # waits (defer) and the others go first. No wait record exists here (an empty RW_DIR).
  local QQ rwd="$RW_DIR"; RW_DIR="$(mktemp -d)"; QQ=""
  queue_queued_prs() { printf '%s\n' $QQ; }; queue_reseed_defer() { shift; log="$log defer:$*;"; }
  queue_land() { log="$log land:$*;"; }; queue_promote() { log="$log promote:$*;"; }
  queue_try() { log="$log try:$*;"; case " $* " in *' 2 '*) return 3 ;; esac; return 0; }
  log=""; queue_drive 1 2 3; [ "$log" = " try:1 2 3; promote:1 2 3;" ]; _ck $? "RESEED-OWED-set-was-bisected-or-failed($log)"
  queue_try() { log="$log try:$*;"; case "$*" in '1 2 3') return 1 ;; esac; return 3; }
  log=""; queue_drive 1 2 3; [ "$log" = " try:1 2 3; try:1; defer:1; try:2 3; promote:2 3;" ]; _ck $? "RESEED-OWED-half-did-not-wait-for-the-rest($log)"
  # The 2026-12-19 case on omen: #1 alone in its batch, #5 enqueued during its gate: #1 waits.
  queue_try() { log="$log try:$*;"; case "$*" in 1) return 3 ;; esac; return 0; }
  QQ="1 5"; log=""; queue_drive 1 2>/dev/null; [ "$log" = " try:1; defer:1;" ]; _ck $? "RESEED-OWED-promoted-over-a-PR-enqueued-during-its-gate($log)"
  QQ=""
  unset -f queue_try queue_land queue_fail queue_promote
  # ---- speculative stacks (#1571): the round's plan, the runner's verdict, the chain, the driver ----
  [ "$(queue_stack_plan B B g g g)" = "land 3" ]; _ck $? stack-plan-did-not-land-three-greens-at-once
  [ "$(queue_stack_plan B B g r g)" = "land 1 fail 2" ]; _ck $? stack-plan-did-not-strike-the-member-of-a-red-S2
  [ "$(queue_stack_plan B B r g g)" = "land 0 fail 1" ]; _ck $? stack-plan-landed-over-a-red-S1
  ## #2093: the deepest green stack lands though a shallower one has no verdict yet; a red or a
  ## promotion below it still stops there.
  [ "$(queue_stack_plan B B n g)" = "land 2" ]; _ck $? stack-plan-waited-on-a-shallower-stack-a-deeper-green-contains
  [ "$(queue_stack_plan B B g n g)" = "land 3" ] && [ "$(queue_stack_plan B B n g r)" = "land 2 fail 3" ]
  _ck $? stack-plan-missed-the-deepest-green-or-its-red-successor
  [ "$(queue_stack_plan B B r n g)" = "land 0 fail 1" ] && [ "$(queue_stack_plan B B n p g)" = "land 0 stop 1" ] &&
    [ "$(queue_stack_plan B B n n)" = "land 0 stop 1" ]
  _ck $? stack-plan-landed-over-a-red-or-a-promotion-below
  ( STACK=(a b c); SV=("" "" g); queue_stack_decided ) && ! ( STACK=(a b c); SV=("" r g); queue_stack_decided ) &&
    ! ( STACK=(a b c); SV=("" g ""); queue_stack_decided )
  _ck $? stack-decided-waited-past-a-green-deepest-or-not-for-a-deeper-one
  ( STACK=(a b c); SV=("" "" g); queue_stack_keeps 0 && queue_stack_keeps 1 && ! queue_stack_keeps 2 ) &&
    ! ( STACK=(a b c); SV=("" r ""); queue_stack_keeps 0 ) && ! ( STACK=(a b c); SV=(r "" g); queue_stack_keeps 1 ) &&
    ! ( STACK=(a b c); SV=("" p g); queue_stack_keeps 0 )
  _ck $? stack-cleanup-cancelled-a-run-a-green-deepest-contains-or-kept-one-it-does-not
  [ "$(queue_stack_plan B M g g g)" = "land 0 moved" ]; _ck $? stack-plan-landed-on-a-main-that-moved
  [ "$(queue_stack_plan "" "" g)" = "land 0 moved" ]; _ck $? stack-plan-landed-with-no-base
  [ "$(queue_stack_plan B B g n r)" = "land 1 stop 2" ]; _ck $? stack-plan-blamed-a-stack-with-no-verdict
  [ "$(queue_stack_plan B B g p g)" = "land 1 promote 2" ] && [ "$(queue_stack_plan B B p g)" = "land 0 promote 1" ]
  _ck $? stack-plan-did-not-promote-a-RESEED-OWED-stack-over-its-green-prefix
  [ "$(queue_stack_plan B M p)" = "land 0 moved" ]; _ck $? stack-plan-promoted-on-a-main-that-moved
  [ "$(queue_stack_plan B B g i r)" = "land 1 infra 2" ] && [ "$(queue_stack_plan B B i g)" = "land 2" ]
  _ck $? stack-plan-blamed-an-infra-red-or-held-a-deeper-green-behind-it   # #2151
  mkdir -p "$ROOT/target" && t="$(mktemp -d "$ROOT/target/queue-selftest.XXXXXX")" || return 1
  printf 'x\n*** FULL GATE: GREEN (sweeps RAN) ***\n' > "$t/green"
  printf 'x\n*** FULL GATE: FAILURES ***\n' > "$t/red"
  printf '*** FULL GATE: GREEN (sweeps RAN) ***\n*** FULL GATE: GREEN (sweeps RAN) ***\n' > "$t/two"
  printf '*** FULL GATE: GREEN — but the SWEEPS DID NOT RUN (sweeps STATUS=SKIP): x\n' > "$t/nosweeps"
  rl() { printf '%s\t%s\t%s\t%s\t%s' "$1" "$2" "$3" 42 https://example/run/42; } # sha status conclusion
  queue_runner_verdict "$a" "$(rl "$a" completed success)" "$t/green"; _ck $? runner-refused-its-green
  queue_runner_verdict "$a" "$(rl "$b" completed success)" "$t/green"; [ $? = 2 ]; _ck $? runner-took-a-verdict-on-another-object
  queue_runner_verdict "$a" "$(rl "$a" completed cancelled)" "$t/red"; [ $? = 2 ]; _ck $? runner-took-a-cancelled-run-as-a-verdict
  queue_runner_verdict "$a" "$(rl "$a" in_progress success)" "$t/green"; [ $? = 2 ]; _ck $? runner-took-an-unfinished-run
  printf '%s\n' '--- full part ir: FAILURES ---' >> "$t/red"
  queue_runner_verdict "$a" "$(rl "$a" completed failure)" "$t/red"; [ $? = 1 ]; _ck $? runner-did-not-blame-a-part-that-failed-a-stage
  printf 'x\n*** FULL GATE: FAILURES ***\n*** FULL GATE CLASS: pr ***\n--- full part ir: FAILURES ---\n' > "$t/red-class"
  queue_runner_verdict "$a" "$(rl "$a" completed failure)" "$t/red-class"; [ $? = 1 ]; _ck $? runner-read-the-class-line-as-a-second-verdict
  printf 'x\n*** FULL GATE: FAILURES ***\n    part ir: no log (the job did not run, was cancelled, or uploaded nothing)\n' > "$t/lost"
  queue_runner_verdict "$a" "$(rl "$a" completed failure)" "$t/lost"; [ $? = 2 ]; _ck $? runner-blamed-a-member-for-a-lost-part
  queue_runner_verdict "$a" "$(rl "$a" completed success)" "$t/red"; [ $? = 2 ]; _ck $? runner-took-success-over-a-FAILURES-line
  queue_runner_verdict "$a" "$(rl "$a" completed success)" "$t/two"; [ $? = 2 ]; _ck $? runner-took-a-log-with-two-verdicts
  queue_runner_verdict "$a" "$(rl "$a" completed success)" "$t/none"; [ $? = 2 ]; _ck $? runner-took-a-run-with-no-log
  queue_runner_verdict "$a" "$(rl "$a" completed success)" "$t/nosweeps"; [ $? = 2 ]; _ck $? runner-took-a-green-whose-sweeps-did-not-run
  # #2043: gate.yml concludes `success` on RESEED OWED; the stack is never green, and (#2074) not red.
  printf -- '--- full part fixpoint: RESEED OWED ---\nx\n*** FULL GATE: RESEED OWED (sweeps RAN) ***\n' > "$t/owed"
  queue_runner_verdict "$a" "$(rl "$a" completed success)" "$t/owed"; [ $? = 3 ]; _ck $? runner-did-not-give-a-RESEED-OWED-stack-its-own-verdict
  printf 'x\n*** FULL GATE: RESEED OWED (sweeps RAN) ***\n' > "$t/owed-nopart"
  queue_runner_verdict "$a" "$(rl "$a" completed success)" "$t/owed-nopart"; [ $? = 2 ]; _ck $? runner-blamed-RESEED-OWED-with-no-fixpoint-part-verdict
  # The chain, in a planted repository: a stale green from an older base is another object.
  ( cd "$t" && git init -q -b main c && cd c && git config user.email q@x && git config user.name q &&
    git commit -q --allow-empty -m old && git tag old && git commit -q --allow-empty -m base && git tag base &&
    for m in A B; do git switch -q -c "m$m" old && git commit -q --allow-empty -m "$m" && git tag "$m"; done &&
    git switch -q --detach base && git merge -q --no-ff -m s1 A && git tag s1 && git merge -q --no-ff -m s2 B && git tag s2 &&
    git switch -q --detach old && git merge -q --no-ff -m o1 A && git tag o1 ) >/dev/null 2>&1
  cs() { git -C "$t/c" rev-parse "$1"; }
  ( cd "$t/c" && queue_stack_chain_ok "$(cs base)" "$(cs s1)=$(cs A)" "$(cs s2)=$(cs B)" ); _ck $? chain-refused-its-stacks
  ( cd "$t/c" && queue_stack_chain_ok "$(cs base)" "$(cs o1)=$(cs A)" ); [ $? = 1 ]; _ck $? chain-took-a-stack-composed-on-an-older-base
  ( cd "$t/c" && queue_stack_chain_ok "$(cs base)" "$(cs s1)=$(cs B)" "$(cs s2)=$(cs A)" ); [ $? = 1 ]; _ck $? chain-took-swapped-members
  ( cd "$t/c" && queue_stack_chain_ok "$(cs base)" "$(cs s2)=$(cs B)" ); [ $? = 1 ]; _ck $? chain-took-a-stack-that-skips-one
  ( cd "$t/c" && queue_stack_chain_ok "$(cs old)" "$(cs A)=$(cs A)" ); [ $? = 1 ]; _ck $? chain-took-a-one-parent-commit
  # The round is decided once every stack up to the first non-green one has a verdict.
  STACK=(x y z)
  SV=(g "" ""); ! queue_stack_decided; _ck $? decided-before-S2-had-a-verdict
  SV=(r "" ""); queue_stack_decided; _ck $? undecided-after-a-red-S1
  SV=(g g g); queue_stack_decided; _ck $? undecided-with-every-verdict-in
  SV=(g g); ! queue_stack_decided; _ck $? decided-with-a-stack-missing
  # Stack K selects its own object, log and run.
  STACK_BASE=B STACK=(s1 s2 s3) STACK_LOGS=(l1 l2 l3) STACK_RUNS=(u1 u2 u3) STACK_FOR=(7 8 9)
  queue_stack_select 2
  [ "$BUILT $BUILT_BASE $GATE_LOG $GATE_RUN_URL" = "s2 B l2 u2" ]; _ck $? "select-took-another-stack($BUILT $GATE_LOG)"
  # No verdict: the first time a strike and the pass ends, the second time at the same head it is red.
  (
    QDIR="$t" HEAD[8]="$a"; f=""; queue_fail() { f="$f fail:$1"; }; say() { :; }
    queue_stack_stop 2 8; queue_stack_stop 2 8; [ "$f" = " fail:8" ] && [ ! -e "$t/strike-$(printf '%s' "8=$a stack" | cksum | cut -d' ' -f1)" ]
  ); _ck $? stack-stop-charged-on-the-first-no-verdict-or-kept-the-strike
  # Cleanup cancels only a run no verdict was read from, and deletes every gate branch.
  (
    QDIR="$t" STACK=(s1 s2) SV=(g "") STACK_IDS=(11 22); c=""
    gh_cmd() { c="$c gh:$*"; }; git() { c="$c git:${*: -1}"; }
    queue_stack_cleanup; [ "$c" = " git:gate/queue-s1 gh:run cancel 22 -R $REPO git:gate/queue-s2" ]
  ); _ck $? cleanup-cancelled-a-decided-run-or-kept-a-branch
  (
    QDIR="$t" STACK=(s1) SV=("") STACK_IDS=(""); c=""
    gh_cmd() { case "$2" in list) echo 33 ;; *) c="$c gh:$*" ;; esac; }; git() { :; }
    queue_stack_cleanup; [ "$c" = " gh:run cancel 33 -R $REPO" ]
  ); _ck $? cleanup-did-not-cancel-a-run-it-had-not-seen
  # One round against a stubbed runner: S1 green, S2 red, S3 RESEED OWED (#2074: p, gate.yml says
  # success); each verdict clears its member's strike.
  (
    c="$(printf 'c%.0s' {1..40})"
    QDIR="$t" DRY=0 QUEUE_RUNNER_WAIT=1 STACK=("$a" "$b" "$c") STACK_FOR=(7 8 9) HEAD[7]="$a" HEAD[8]="$b" HEAD[9]="$c"
    say() { :; }; sleep() { :; }; git() { :; }
    gh_cmd() { case "$2" in
        list) printf '%s\tcompleted\t%s\t%s\turl\n' "${8#gate/queue-}" "$([ "${8#gate/queue-}" = "$b" ] && echo failure || echo success)" 5 ;;
        download) mkdir -p "$9"; case "$7" in
                    "gate-$a") printf '*** FULL GATE: GREEN (sweeps RAN) ***\n' ;;
                    "gate-$c") printf -- '--- full part fixpoint: RESEED OWED ---\n*** FULL GATE: RESEED OWED (sweeps RAN) ***\n' ;;
                    *) printf -- '--- full part ir: FAILURES ---\n*** FULL GATE: FAILURES ***\n*** FULL GATE CLASS: pr ***\n' ;;
                  esac > "$9/gate.log" ;;
      esac; }
    queue_strike "$t" "7=$a stack" >/dev/null; queue_strike "$t" "8=$b stack" >/dev/null; queue_strike "$t" "9=$c stack" >/dev/null
    queue_stack_gate; [ "${SV[*]}" = "g r p" ] && ! ls "$t"/strike-* >/dev/null 2>&1
  ); _ck $? stack-gate-misread-a-round-or-kept-a-strike-past-its-verdict
  # #2151: a red whose class (full_parts.sh --classify) is infra is i, not r; a pr-class red stays r.
  # An infra verdict keeps its member's infra count, any other verdict clears it.
  (
    QDIR="$t" DRY=0 QUEUE_RUNNER_WAIT=1 STACK=("$a" "$b") STACK_FOR=(7 8) HEAD[7]="$a" HEAD[8]="$b"
    say() { :; }; sleep() { :; }; git() { :; }
    gh_cmd() { case "$2" in
        list) printf '%s\tcompleted\tfailure\t5\turl\n' "${8#gate/queue-}" ;;
        download) mkdir -p "$9"; printf -- '--- full part e2e-1: FAILURES ---\n*** FULL GATE: FAILURES ***\n*** FULL GATE CLASS: %s ***\n' \
                    "$([ "$7" = "gate-$a" ] && echo infra || echo pr)" > "$9/gate.log" ;;
      esac; }
    sk() { printf '%s/strike-%s' "$t" "$(printf '%s' "$1" | cksum | cut -d' ' -f1)"; }
    queue_strike "$t" "7=$a infra" >/dev/null; queue_strike "$t" "8=$b infra" >/dev/null
    queue_stack_gate; [ "${SV[*]}" = "i r" ] && [ -e "$(sk "7=$a infra")" ] && [ ! -e "$(sk "8=$b infra")" ]
  ); _ck $? stack-gate-blamed-an-infra-red-or-misread-its-count
  rm -f "$t"/strike-*
  # #2131: a completed run whose gate-<obj> artifact is not yet downloadable leaves SV unset this
  # iteration (download tries 1,2 miss), so the deadline loop retries and reads the verdict once the
  # artifact lands (try 3) — rather than reading a missing log as `n` and forcing a wasted re-gate.
  (
    QDIR="$t" DRY=0 QUEUE_RUNNER_WAIT=1 STACK=("$a") STACK_FOR=(7) HEAD[7]="$a"
    say() { :; }; sleep() { :; }; git() { :; }; dl=0
    gh_cmd() { case "$2" in
        list) printf '%s\tcompleted\tsuccess\t5\turl\n' "${8#gate/queue-}" ;;
        download) dl=$((dl + 1)); mkdir -p "$9"
                  [ "$dl" -ge 3 ] && { printf '*** FULL GATE: GREEN (sweeps RAN) ***\n' > "$9/gate.log"; } || return 1 ;;
      esac; }
    queue_stack_gate; [ "${SV[*]}" = "g" ] && [ "$dl" -ge 3 ]
  ); _ck $? stack-gate-did-not-retry-a-lagging-gate-artifact
  # #2131: a run whose artifact never downloads is bounded — after QUEUE_ARTIFACT_RETRIES iterations
  # the stack falls through to the `n` it would have given (and re-gates), rather than holding the
  # queue to the whole QUEUE_RUNNER_WAIT deadline. Here the bound is 3: it retries, then counts n.
  (
    QDIR="$t" DRY=0 QUEUE_RUNNER_WAIT=1 QUEUE_ARTIFACT_RETRIES=3 STACK=("$a") STACK_FOR=(7) HEAD[7]="$a"
    say() { :; }; sleep() { :; }; git() { :; }; dl=0
    gh_cmd() { case "$2" in
        list) printf '%s\tcompleted\tsuccess\t5\turl\n' "${8#gate/queue-}" ;;
        download) dl=$((dl + 1)); mkdir -p "$9"; return 1 ;;
      esac; }
    queue_stack_gate; [ "${SV[*]}" = "n" ] && [ "$dl" -ge 6 ]
  ); _ck $? stack-gate-did-not-bound-a-lost-gate-artifact
  STACK=(); SV=(); STACK_LOGS=(); STACK_RUNS=(); STACK_FOR=(); STACK_BASE=""
  rm -rf "$t"; unset -f rl cs
  # The driver against a fake runner: a stack is red when it holds a PR in FR, has no verdict when it
  # holds one in FN, and is green otherwise; FM is what main is when the round ends.
  local FR FN FM FP qdp="$QUEUE_DEPTH"
  queue_stack_build() { log="$log build:$*;"; STACK_BASE=B; STACK=(); local p s=""; for p in "$@"; do s="$s$p"; STACK+=("$s"); done; }
  queue_stack_gate() { local i x; SV=(); for i in "${!STACK[@]}"; do x=g
      case "${STACK[i]}" in *[$FN]*) x=n ;; esac; case "${STACK[i]}" in *[$FP]*) x=p ;; esac
      case "${STACK[i]}" in *[$FR]*) x=r ;; esac; SV+=("$x"); done; }
  queue_main_now() { echo "$FM"; }
  queue_stack_land() { log="$log land:$*;"; }
  queue_stack_fail() { log="$log fail:$*;"; }
  queue_stack_stop() { log="$log stop:$*;"; }
  queue_stack_promote() { log="$log promote:$*;"; }
  QUEUE_DEPTH=3 FR=_ FN=_ FM=B FP=_
  queue_stack_defer() { log="$log defer:$*;"; }
  # #2178 decides who owes a promotion by ancestry, so the rows below give the members real heads, made
  # in a small repo: h1, h2 on h1 (stacked), and i2, i3 on the root (independent of h1 and of each other).
  # _sd "HEADS" PR... drives with HEAD[k] the k-th of HEADS, inside that repo, and prints the log.
  local cr h1 h2 i2 i3 et; cr="$(mktemp -d)"
  ( cd "$cr" && git init -q && et="$(git mktree < /dev/null)" && export GIT_AUTHOR_NAME=q GIT_AUTHOR_EMAIL=q@q \
      GIT_COMMITTER_NAME=q GIT_COMMITTER_EMAIL=q@q && r="$(git commit-tree "$et" -m r)" &&
    a1="$(git commit-tree "$et" -p "$r" -m h1)" && git commit-tree "$et" -p "$a1" -m h2 > "$cr/h2" &&
    echo "$a1" > "$cr/h1" && git commit-tree "$et" -p "$r" -m i2 > "$cr/i2" && git commit-tree "$et" -p "$r" -m i3 > "$cr/i3" ) 2>/dev/null
  for et in h1 h2 i2 i3; do read -r "${et?}" < "$cr/$et" 2>/dev/null; done
  _sd() { local hs="$1"; shift; ( cd "$cr" && hk=1 && for h in $hs; do HEAD[hk]="$h"; hk=$((hk + 1)); done &&
      log="" && queue_stack_drive "$@" && printf '%s' "$log" ); }
  # #2167: S2 owes a promotion and #3 can land without it: #2 waits, #3 is composed again and lands.
  # #2178: S3 says RESEED OWED too (it holds #2's change), but #3's head does not contain #2's: an other.
  FP=2; log="$(_sd "$h1 $i2 $i3" 1 2 3)"; [ "$log" = " build:1 2 3; land:1 1; defer:2 2; build:3; land:1 3;" ]; _ck $? "stacks-RESEED-OWED-S2-did-not-wait-for-S3($log)"
  # The planted case: a RESEED OWED stack (#1) and a queued green PR (#2). The green one lands, and no
  # prepare starts in this pass. _first A B LOG holds when A occurs in LOG and no B occurs before it;
  # it is shown to refuse the reverse order, so the row below can fail.
  _first() { case "$3" in *"$1"*) case "${3%%"$1"*}" in *"$2"*) return 1 ;; esac; return 0 ;; esac; return 1; }
  ! _first 'land:1 2;' 'promote:' ' build:1 2; promote:1 1; land:1 2;' && _first 'land:1 2;' 'promote:' ' build:2; land:1 2; promote:1 1;'
  _ck $? reseed-order-check-took-a-promotion-before-the-green-landing
  FP=1; log="$(_sd "$h1 $i2" 1 2)"
  [ "$log" = " build:1 2; defer:1 1; build:2; land:1 2;" ] && _first 'land:1 2;' 'promote:' "$log"; _ck $? "stacks-RESEED-OWED-S1-promoted-before-a-green-PR-landed($log)"
  # #2178, the 2026-12-20 case (#2165, #2175): #2 stacked on #1, S1 and S2 both RESEED OWED, so #2 owes
  # #1's promotion: one promotion of S2 for both members, no wait and no gate again, though GitHub lists both.
  QQ="1 2"; log="$(_sd "$h1 $h2" 1 2)"; [ "$log" = " build:1 2; promote:2 1 2;" ]; _ck $? "stacks-RESEED-OWED-S2-on-S1-was-not-one-promotion($log)"
  # #2178, both kinds in one round: #2 on #1 joins the promotion, the independent #3 lands first.
  QQ=""; log="$(_sd "$h1 $h2 $i3" 1 2 3)"; [ "$log" = " build:1 2 3; defer:2 1 2; build:3; land:1 3;" ]; _ck $? "stacks-RESEED-OWED-mixed-a-stacked-and-an-independent-PR($log)"
  ( cd "$cr" && queue_reseed_contains "$h2" not-a-head "$h1" && ! queue_reseed_contains "$h1" "$h2" &&
    ! queue_reseed_contains "$i2" "$h1" && ! queue_reseed_contains "" "$h1" )
  _ck $? reseed-contains-misread-a-descendant-an-ancestor-a-sibling-or-an-unknown-head
  # #2178: #2 is not in #1's round (depth 1), but its head contains #1's: it is no other, so #1 promotes.
  log="$( QUEUE_DEPTH=1 QQ="1 2" && say() { :; } && _sd "$h1 $h2" 1 2 )"
  [ "$log" = " build:1; promote:1 1;" ]; _ck $? "stacks-RESEED-OWED-waited-on-a-PR-stacked-on-it($log)"
  rm -rf "$cr"; unset -f _sd; FP=1
  # The 2026-12-19 case: #1 alone in its round, #5 enqueued during its gate (GitHub lists it): #1 waits.
  QQ="1 5"; log=""; queue_stack_drive 1; [ "$log" = " build:1; defer:1 1;" ]; _ck $? "stacks-RESEED-OWED-promoted-over-a-PR-enqueued-during-its-gate($log)"
  # Nothing else queued (only itself): the promotion starts at once, as before.
  QQ="1"; log=""; queue_stack_drive 1; [ "$log" = " build:1; promote:1 1;" ]; _ck $? "stacks-RESEED-OWED-alone-did-not-promote($log)"
  # The only other queued PR is itself waiting on a promotion: it is not landable without one, so no wait.
  mkdir -p "$RW_DIR/w5"; printf '5\t%s\n' "$a" > "$RW_DIR/w5/members"; printf '%s\n' "$(date +%s)" > "$RW_DIR/w5/at"
  QQ="1 5"; log=""; queue_stack_drive 1; [ "$log" = " build:1; promote:1 1;" ]; _ck $? "stacks-RESEED-OWED-waited-on-another-waiting-PR($log)"
  rm -rf "$RW_DIR/w5"
  # The bound: #1 first waited at this head past ALATYR_QUEUE_RESEED_WAIT ago: promoted though #5 is queued.
  mkdir -p "$RW_DIR/w1"; printf '1\t%s\n' "$a" > "$RW_DIR/w1/members"; HEAD[1]="$a"
  printf '%s\n' "$(( $(date +%s) - QUEUE_RESEED_WAIT - 1 ))" > "$RW_DIR/w1/at"
  QQ="1 5"; log=""; queue_stack_drive 1 >/dev/null; [ "$log" = " build:1; promote:1 1;" ]; _ck $? "stacks-RESEED-OWED-starved-past-its-wait-bound($log)"
  printf '%s\n' "$(( $(date +%s) - 60 ))" > "$RW_DIR/w1/at"
  QQ="1 5"; log=""; queue_stack_drive 1; [ "$log" = " build:1; defer:1 1;" ]; _ck $? "stacks-RESEED-OWED-within-its-bound-did-not-wait($log)"
  rm -rf "$RW_DIR/w1"; unset 'HEAD[1]'; QQ=""; unset -f _first
  FP=_
  log=""; queue_stack_drive 1 2 3; [ "$log" = " build:1 2 3; land:3 1 2 3;" ]; _ck $? "stacks-three-greens-not-one-push($log)"
  FR=2; log=""; queue_stack_drive 1 2 3; [ "$log" = " build:1 2 3; land:1 1; fail:2 2; build:3; land:1 3;" ]; _ck $? "stacks-red-S2($log)"
  FR=1; log=""; queue_stack_drive 1 2 3; [ "$log" = " build:1 2 3; fail:1 1; build:2 3; land:2 2 3;" ]; _ck $? "stacks-red-S1($log)"
  FR=_ FM=M; log=""; queue_stack_drive 1 2 3; [ "$log" = " build:1 2 3;" ]; _ck $? "stacks-landed-on-a-main-that-moved($log)"
  FM=B FN=2; log=""; queue_stack_drive 1 2 3; [ "$log" = " build:1 2 3; land:1 1; stop:2 2;" ]; _ck $? "stacks-cancelled-S2($log)"
  FN=_; log=""; queue_stack_drive 1 2 3 4; [ "$log" = " build:1 2 3; land:3 1 2 3; build:4; land:1 4;" ]; _ck $? "stacks-deeper-than-the-depth($log)"
  queue_stack_gate() { SV=(g); }
  log=""; queue_stack_drive 1 2; [ "$log" = " build:1 2; land:1 1; stop:2 2;" ]; _ck $? "stacks-a-missing-verdict-was-not-n($log)"
  QUEUE_DEPTH=0; log=""; queue_stack_drive 1 2 >/dev/null; [ "$log" = "" ]; _ck $? "stacks-built-at-depth-0($log)"
  QUEUE_DEPTH="$qdp"
  # #2151: a stack holding a PR in FI is an infra-class red (i) every round, one in FI1 only on the
  # first. With the real queue_stack_infra and queue_stack_fail: an infra red is gated again with no
  # relabel; a second in a row at the head takes `queue` off with the infra comment, never
  # queue-failed, and ends the pass; a pr-class red (FR) still isolates and relabels.
  local FI FI1 iq; iq="$(mktemp -d)"
  queue_stack_gate() { local i x; ir=$((ir + 1)); SV=(); for i in "${!STACK[@]}"; do x=g
      case "${STACK[i]}" in *[$FI]*) x=i ;; esac; case "${STACK[i]}" in *[$FR]*) x=r ;; esac
      case "${STACK[i]}" in *[$FI1]*) [ "$ir" -gt 1 ] || x=i ;; esac; SV+=("$x"); done; }
  _ih() { # PR... -> log and $iq/qc
    : > "$iq/qc"; rm -f "$iq"/strike-*; log=""
    ( QDIR="$iq"; HEAD[1]="$a"; HEAD[2]="$b"; HEAD[3]="$a"; ir=0; STACK_LOGS=(l l l); STACK_RUNS=(u u u)
      comment() { printf 'comment:%s:%s\n' "$1" "$2" >> "$iq/qc"; }; relabel() { printf 'relabel:%s:+%s:-%s\n' "$@" >> "$iq/qc"; }
      say() { :; }; eval "$qfail_def"; eval "$qsfail_def"; queue_stack_drive "$@"; printf '%s' "$log" > "$iq/log" ); log="$(cat "$iq/log")"
  }
  FR=_ FI=_ FI1=2; _ih 1 2 3; [ "$log" = " build:1 2 3; land:1 1; build:2 3; land:2 2 3;" ] && [ ! -s "$iq/qc" ]
  _ck $? "stacks-infra-S2-was-not-re-gated-or-was-relabelled($log $(tr '\n' ' ' < "$iq/qc"))"
  FR=2 FI=_ FI1=_; _ih 1 2 3; [ "$log" = " build:1 2 3; land:1 1; build:3; land:1 3;" ] &&
    grep -qx 'relabel:2:+queue-failed:-queue' "$iq/qc" && grep -q '^comment:2:\*\*Merge queue: red\*\*' "$iq/qc"
  _ck $? "stacks-pr-class-red-S2-was-not-isolated-and-relabelled($log $(tr '\n' ' ' < "$iq/qc"))"
  FR=_ FI=2 FI1=_; _ih 1 2 3; [ "$log" = " build:1 2 3; land:1 1; build:2 3;" ] &&
    [ "$(grep '^relabel:' "$iq/qc")" = "relabel:2:+:-queue" ] && grep -q '^comment:2:\*\*Merge queue: infra\*\*' "$iq/qc" &&
    ! grep -q -e '^relabel:.*queue-failed' -e 'Merge queue: red' "$iq/qc"
  _ck $? "stacks-infra-twice-did-not-end-with-the-infra-comment($log $(tr '\n' ' ' < "$iq/qc"))"
  rm -rf "$iq"; unset -f _ih; FR=_
  # #2115: GitHub refuses the push of a stack holding a PR in FW as a workflow change. That member leaves
  # the queue labelled needs-hand-land (never queue-failed), and the rest is composed again and lands.
  local wq; wq="$(mktemp -d)"
  queue_stack_gate() { local i; SV=(); for i in "${!STACK[@]}"; do
      case "${STACK[i]}" in *[$FW]*) STACK_DROP=$((i + 1)); return 4 ;; esac; SV+=(g); done; }
  _hl() { # PR... -> log and $wq/qc, with the real queue_stack_handland and queue_hand_land
    : > "$wq/qc"; log=""
    ( comment() { printf 'comment:%s:%s\n' "$1" "$2" >> "$wq/qc"; }; relabel() { printf 'relabel:%s:+%s:-%s\n' "$@" >> "$wq/qc"; }
      say() { :; }; queue_stack_drive "$@"; printf '%s' "$log" > "$wq/log" ); log="$(cat "$wq/log")"
  }
  FW=2; _hl 1 2
  [ "$log" = " build:1 2; build:1; land:1 1;" ] && [ "$(grep '^relabel:' "$wq/qc")" = "relabel:2:+needs-hand-land:-queue" ] &&
    grep -q '^comment:2:\*\*Merge queue: needs a hand landing\*\*' "$wq/qc"
  _ck $? "workflow-S2-jammed-S1-or-was-not-handed-over($log $(tr '\n' ' ' < "$wq/qc"))"
  FW=2; _hl 1 2 3; [ "$log" = " build:1 2 3; build:1 3; land:2 1 3;" ] && ! grep -q queue-failed "$wq/qc"
  _ck $? "workflow-S2-of-three-did-not-recompose-the-rest($log)"
  FW=1; _hl 1 2; [ "$log" = " build:1 2; build:2; land:1 2;" ] && grep -qx 'relabel:1:+needs-hand-land:-queue' "$wq/qc"
  _ck $? "workflow-S1-did-not-leave-the-queue($log)"
  FW=12; _hl 1 2; [ "$log" = " build:1 2; build:2;" ] && [ "$(grep -c '^relabel:.*needs-hand-land' "$wq/qc")" = 2 ]
  _ck $? "two-workflow-members-were-not-both-handed-over($log)"
  unset -f queue_stack_build queue_stack_gate queue_main_now queue_stack_land queue_stack_fail queue_stack_stop queue_stack_promote _hl
  eval "$qqp_def"; eval "$qrd_def"; eval "$qsd_def"; rm -rf "$RW_DIR"; RW_DIR="$rwd"
  # ---- #2167: the wait's deciders ----
  queue_reseed_defers "" 7200 1 && queue_reseed_defers 7199 7200 2 && ! queue_reseed_defers "" 7200 0 &&
    ! queue_reseed_defers 7200 7200 1 && ! queue_reseed_defers x 7200 1 && ! queue_reseed_defers 12x 7200 1 &&
    ! queue_reseed_defers 5 7200 ""; _ck $? reseed-wait-decided-wrong-on-others-bound-or-a-garbled-time
  [ "$(queue_reseed_others "1" "5" 2 1 5 2 3 | tr '\n' ' ')" = "2 3 " ]; _ck $? reseed-others-counted-the-owed-a-waiting-or-a-duplicate
  # #2178: the object under the top members owing S_J's promotion is the stack below the first of them.
  ( STACK_BASE=B STACK=(s1 s2 s3); [ "$(queue_stack_under 1 1)" = B ] && [ "$(queue_stack_under 3 1)" = s2 ] &&
    [ "$(queue_stack_under 3 2)" = s1 ] && [ "$(queue_stack_under 2 2)" = B ] ); _ck $? stack-under-was-not-the-stack-below-the-owed-members
  [ "$(queue_reseed_order "4 6" "6" 2 4 6 8 | tr '\n' ' ')" = "6 2 8 4 " ]; _ck $? reseed-order-not-spent-then-landable-then-waiting
  queue_reseed_reuse_ok B B " 1=h" " 1=h 2=k" && ! queue_reseed_reuse_ok M B " 1=h" " 1=h" &&
    ! queue_reseed_reuse_ok B B " 1=h" " 1=x" && ! queue_reseed_reuse_ok "" "" " 1=h" " 1=h" && ! queue_reseed_reuse_ok B B "" " 1=h"
  _ck $? reseed-reuse-took-a-moved-main-or-a-moved-head
  eval "$qsgate_def"   # the real push loop, for the rows below
  # The real push loop: a workflow refusal names its stack and returns 4 after cleaning up; any other
  # refused push still ends the pass (2) and drops no one.
  _pg() { # refusal-text -> rc; pushes and deletions in $wq/push
    : > "$wq/push"
    ( QDIR="$wq" DRY=0 STACK=(s1 s2 s3) STACK_FOR=(7 8 9) STACK_DROP=""
      say() { :; }; sleep() { :; }; gh_cmd() { :; }
      git() { case "${*: -1}" in
          s2:*) printf '%s\n' "$QPT" >&2; return 1 ;;
          s*:*) echo "push:${*: -1}" >> "$wq/push" ;;
          *) echo "delete:${*: -1}" >> "$wq/push" ;;
        esac; }
      queue_stack_gate >/dev/null 2>&1; rc=$?; echo "$rc ${STACK_DROP:-none}" )
  }
  QPT=' ! [remote rejected] s2 -> gate/queue-s2 (refusing to allow an OAuth App to create or update workflow `.github/workflows/gate.yml` without `workflow` scope)'
  [ "$(_pg)" = "4 2" ] && [ "$(tr '\n' ' ' < "$wq/push")" = "push:s1:refs/heads/gate/queue-s1 delete:gate/queue-s1 delete:gate/queue-s2 delete:gate/queue-s3 " ]
  _ck $? "push-loop-did-not-name-the-workflow-stack($(tr '\n' ' ' < "$wq/push"))"
  QPT=' ! [rejected]        s2 -> gate/queue-s2 (fetch first)'
  [ "$(_pg)" = "2 none" ]; _ck $? push-loop-dropped-a-member-for-a-refusal-that-is-not-a-workflow-change
  unset -f _pg; unset QPT
  queue_push_workflow_refused 'remote: refusing to allow a GitHub App to create or update workflow `.github/workflows/x.yml` without `workflows` permission' &&
    ! queue_push_workflow_refused 'error: failed to push some refs to origin'
  _ck $? push-refusal-misread
  # The up-front check, in a planted repository: W changes gate.yml, M only scripts/metrics.sh, X merges a
  # main whose gate.yml moved (its own change is metrics only), D deletes a workflow.
  ( cd "$wq" && git init -q -b main r && cd r && git config user.email q@x && git config user.name q &&
    mkdir -p .github/workflows scripts && echo a > .github/workflows/gate.yml && echo b > .github/workflows/old.yml &&
    echo m > scripts/metrics.sh && git add -A && git commit -q -m base && git tag base &&
    git switch -q -c bw && echo a2 > .github/workflows/gate.yml && git commit -q -am w && git tag W &&
    git switch -q -c bm base && echo m2 > scripts/metrics.sh && git commit -q -am m && git tag M &&
    git switch -q -c bd base && git rm -q .github/workflows/old.yml && git commit -q -m d && git tag D &&
    git switch -q main && echo a3 > .github/workflows/gate.yml && git commit -q -am main2 && git tag main2 &&
    git switch -q -c bx M && git merge -q --no-ff -m x main2 && git tag X ) >/dev/null 2>&1
  ( cd "$wq/r" && [ "$(queue_touches_workflows base W)" = .github/workflows/gate.yml ] &&
    ! queue_touches_workflows base M >/dev/null && ! queue_touches_workflows main2 X >/dev/null &&
    queue_touches_workflows base D >/dev/null ); _ck $? workflow-diff-misread-a-member
  ( cd "$wq/r" && queue_touches_workflows base "$(printf 'f%.0s' {1..40})" >/dev/null; [ $? = 2 ] ); _ck $? workflow-diff-guessed-on-a-missing-head
  : > "$wq/qc"
  ( cd "$wq/r" && HEAD[7]="$(git rev-parse M)" HEAD[8]="$(git rev-parse W)"
    comment() { printf 'comment:%s:%s\n' "$1" "$2" >> "$wq/qc"; }; relabel() { printf 'relabel:%s:+%s:-%s\n' "$@" >> "$wq/qc"; }; say() { :; }
    queue_workflow_screen 7 base && { queue_workflow_screen 8 base; [ $? = 1 ]; } ) &&
    [ "$(grep '^relabel:' "$wq/qc")" = "relabel:8:+needs-hand-land:-queue" ] && grep -q '^comment:8:.*it changes `.github/workflows/gate.yml`' "$wq/qc"
  _ck $? "upfront-workflow-member-not-handed-over-or-another-dropped($(tr '\n' ' ' < "$wq/qc"))"
  rm -rf "$wq"
  # The bootstrap recovers the queue checkout from a merge left in flight (#1423), and still cleans dirt.
  ## The scratch clone names its branch `main` EXPLICITLY, three times over: `git init -b`, the bare
  ## repo's HEAD, and every clone's `-b`. A row that inherits the machine's `init.defaultBranch` passes
  ## on a laptop set to `main` and dies on a runner whose default is `master` — which is exactly what
  ## happened to the first version of these rows (run 41602783694: three rows red on the runner, green
  ## here). A check whose verdict depends on a git config the test never sets is not a check.
  local s; s="$(mktemp -d "$ROOT/target/queue-bootstrap.XXXXXX")" || return 1
  git init -q --bare "$s/up" && git -C "$s/up" symbolic-ref HEAD refs/heads/main &&
    git clone -q -b main "$s/up" "$s/wt" 2>/dev/null || git clone -q "$s/up" "$s/wt"
  git -C "$s/wt" symbolic-ref HEAD refs/heads/main
  git -C "$s/wt" config user.email q@q && git -C "$s/wt" config user.name q &&
    printf 'base\n' > "$s/wt/f.txt" && git -C "$s/wt" add f.txt && git -C "$s/wt" commit -q -m base &&
    git -C "$s/wt" push -q origin HEAD:refs/heads/main && git -C "$s/wt" fetch -q origin
  [ "$(git -C "$s/wt" rev-parse --abbrev-ref HEAD)" = main ] &&
    [ "$(git -C "$s/wt" rev-parse --verify refs/remotes/origin/main)" = "$(git -C "$s/wt" rev-parse HEAD)" ]
  _ck $? bootstrap-case-had-no-main-to-recover-to
  queue_bootstrap_recover "$s/wt" >/dev/null 2>&1; _ck $? bootstrap-refused-a-clean-checkout
  # A compose that conflicts mid-merge: MERGE_HEAD stays, and `git switch` refuses to move.
  git -C "$s/wt" checkout -q -b side && printf 'side\n' > "$s/wt/f.txt" && git -C "$s/wt" commit -q -am side
  git -C "$s/up" symbolic-ref HEAD refs/heads/main
  git clone -q "$s/up" "$s/other" && git -C "$s/other" symbolic-ref HEAD refs/heads/main &&
    git -C "$s/other" config user.email o@o && git -C "$s/other" config user.name o &&
    printf 'main moved\n' > "$s/other/f.txt" && git -C "$s/other" commit -q -am moved &&
    git -C "$s/other" push -q origin HEAD:refs/heads/main
  git -C "$s/wt" checkout -q -B main "$(git -C "$s/other" rev-parse HEAD~1)" 2>/dev/null ||
    git -C "$s/wt" checkout -q main
  git -C "$s/wt" fetch -q origin
  git -C "$s/wt" merge --no-ff --no-commit refs/remotes/origin/main >/dev/null 2>&1
  [ -e "$(git -C "$s/wt" rev-parse --absolute-git-dir)/MERGE_HEAD" ]; _ck $? bootstrap-case-left-no-merge-state-to-recover
  ! git -C "$s/wt" switch -q --detach refs/remotes/origin/main 2>/dev/null; _ck $? bootstrap-case-switched-while-a-merge-was-in-flight
  queue_bootstrap_recover "$s/wt" >/dev/null 2>&1; _ck $? bootstrap-did-not-recover-a-conflicted-merge
  [ "$(git -C "$s/wt" rev-parse HEAD)" = "$(git -C "$s/wt" rev-parse refs/remotes/origin/main)" ]
  _ck $? bootstrap-recovered-to-the-wrong-object
  [ ! -e "$(git -C "$s/wt" rev-parse --absolute-git-dir)/MERGE_HEAD" ]; _ck $? bootstrap-left-MERGE_HEAD-behind
  # Tracked dirt is reset, and said out loud while it goes.
  printf 'dirt\n' > "$s/wt/f.txt"
  queue_bootstrap_recover "$s/wt" >/dev/null 2>&1; _ck $? bootstrap-refused-dirt-it-can-clean
  [ "$(cat "$s/wt/f.txt")" = "main moved" ]; _ck $? bootstrap-kept-dirty-tracked-content
  # A pushed tag named origin/main outranks the remote-tracking ref as a short name (#2102): it is never read.
  git -C "$s/wt" tag origin/main refs/remotes/origin/main~1
  queue_bootstrap_recover "$s/wt" >/dev/null 2>&1
  [ "$(git -C "$s/wt" rev-parse HEAD)" = "$(git -C "$s/wt" rev-parse refs/remotes/origin/main)" ]
  _ck $? a-tag-named-origin/main-was-read-instead-of-the-remote-tracking-ref
  # The unprovable main (#1510): its first refusal only recorded, the second commented once, alerted at every pass, gone when main moves.
  ( cd "$s/wt" && QDIR="$s/q" && mkdir -p "$QDIR"; m="$(git rev-parse refs/remotes/origin/main)"
    comment() { echo "comment #$1 $2" >> "$s/c"; }
    o="$(printf '  REFUSE: main'"'"'s merge x merges no PR head\n*** LAND REFUSED (provenance of main) — nothing was merged ***')"
    [ -z "$(queue_base_alert)" ] || exit 1
    queue_base_alert_set 6 "$o" > "$s/a0"; [ ! -e "$s/c" ] && [ -z "$(queue_base_alert)" ] || exit 5
    queue_base_alert_set 7 "$o" > "$s/a1"; queue_base_alert_set 8 "$o" > "$s/a2"
    [ "$(grep -c "NOTHING CAN LAND — main's tip $m" "$s/a1")" = 1 ] && [ ! -s "$s/a2" ] &&
      [ "$(grep -c '^comment #7 ' "$s/c")" = 1 ] && ! grep -q '^comment #8 ' "$s/c" || exit 2
    queue_base_alert | grep -q 'REFUSE: main.s merge x merges no PR head' || exit 3
    git update-ref refs/remotes/origin/main "$m~1"; [ -z "$(queue_base_alert)" ] && [ ! -e "$QDIR/base-refused" ] || exit 4
    queue_base_alert_set 9 "$o" > /dev/null; queue_base_alert_clear; queue_base_alert_set 9 "$o" > /dev/null
    [ -z "$(queue_base_alert)" ] && ! grep -q '^comment #9 ' "$s/c" || exit 6 )
  _ck $? "unprovable-main-was-not-alerted-on-its-second-refusal-once-per-tip-and-every-pass(step $?)"
  rm -rf "$s"
  # ---- the batch composer's append-only settle (#1390) ------------------------------------------
  # Two members that both append at one anchor of scripts/e2e.sh settle through land.sh's
  # pure-addition resolver, reached by `--settle-append-only`, which accepts a hunk only when its diff3
  # base section is empty. A rewritten line, a deleted line, a file off the list (CHANGELOG.md among
  # them: an entry is a changelog.d fragment since #1566) and a counted registry stay refusals,
  # with the merge aborted, HEAD where it was and the tree clean. The settled tree must still hold
  # both counted registries whole: rows in LC_ALL=C order, and a `# live-rows:` that equals what
  # parses. The fixture's land.sh is this tree's, the one the composer will call in production.
  local here="$PWD" qa qhead qrc qb pb qh qn
  qa="$(mktemp -d "$ROOT/target/queue-selftest.XXXXXX")" || return 1
  qhead="$(git -C "$ROOT" rev-parse HEAD)" || { cd "$here"; rm -rf "$qa"; return 1; }
  ( set -e; cd "$qa"; git init -q -b main qa; cd qa
    git config user.name t; git config user.email t@t; git config commit.gpgsign false
    git config core.hooksPath /dev/null
    mkdir -p scripts src
    printf '# C\n\n## Unreleased\n\n## 0.1.0 — d\n\n- old\n' > CHANGELOG.md
    printf 'run base\nrun old\n' > scripts/e2e.sh
    printf '# live-rows: 1\nform_a\ttree\t42\t#1\ts.al:k\n' > scripts/seed_forms.tsv
    printf '# rows\nbase\tf.al\tsema/1\t#1\n' > scripts/known-deviations.tsv
    printf '# union\nscripts/known-deviations.tsv merge=union\n' > .gitattributes
    printf 'x\n' > src/x.al
    git add -A; git commit -q -m base
    git switch -q -c ours                                     # the batch so far, on main
    printf '# C\n\n## Unreleased\n\n- main bullet\n\n## 0.1.0 — d\n\n- old\n' > CHANGELOG.md
    printf 'run base\nrun old\nrun main\n' > scripts/e2e.sh
    printf '# live-rows: 2\nform_a\ttree\t42\t#1\ts.al:k\nform_b\ttree\t7\t#2\ts.al:m\n' > scripts/seed_forms.tsv
    printf 'ours-x\n' > src/x.al
    git add -A; git commit -q -m ours
    git switch -q -c p1 main                                # e2e.sh: additions at the same anchor
    printf 'run base\nrun old\nrun pr\n  cont\n' > scripts/e2e.sh
    git add -A; git commit -q -m p1
    git switch -q -c p2 main                              # rewrites an existing e2e row
    printf 'run base\nrun old REWRITTEN\n' > scripts/e2e.sh
    git add -A; git commit -q -m p2
    git switch -q -c p3 main                              # deletes an existing e2e row
    printf 'run base\n' > scripts/e2e.sh
    git add -A; git commit -q -m p3
    git switch -q -c p4 main                              # a settleable e2e row beside a source conflict
    printf 'run base\nrun old\nrun pr\n' > scripts/e2e.sh
    printf 'pr-x\n' > src/x.al
    git add -A; git commit -q -m p4
    git switch -q -c p5 main                              # a counted registry alone
    printf '# live-rows: 2\nform_a\ttree\t42\t#1\ts.al:k\nform_c\ttree\t9\t#4\ts.al:n\n' > scripts/seed_forms.tsv
    git add -A; git commit -q -m p5
    git switch -q -c p6 main                              # an Unreleased bullet: off the list since #1566
    printf '# C\n\n## Unreleased\n\n- pr bullet\n\n## 0.1.0 — d\n\n- old\n' > CHANGELOG.md
    git add -A; git commit -q -m p6
    kd() { echo '# rows'; for x in "$@"; do printf 'base\t%s.al\tsema/%s\t#1\n' "${x%%=*}" "${x#*=}"; done; }   # #1438
    git switch -q -c k0 main; kd f=1 g=1 h=1 i=1 > scripts/known-deviations.tsv; git commit -q -am k0
    git switch -q -c k1 k0; kd f=1 h=1 i=1 > scripts/known-deviations.tsv; git commit -q -am k1
    git switch -q -c k2 k0; kd f=1 g=1 i=1 > scripts/known-deviations.tsv; git commit -q -am k2
    git switch -q -c k3 k0; kd f=1 g=2 h=1 i=1 > scripts/known-deviations.tsv; git commit -q -am k3
    git switch -q -c k4 k0; kd f=1 g=3 h=1 i=1 > scripts/known-deviations.tsv; git commit -q -am k4 ) >/dev/null 2>&1
  _ck $? selftest-could-not-build-the-append-only-fixture
  QUEUE_LAND_REF="$qhead"
  cd "$qa/qa" || return 1
  git switch -q --detach ours
  queue_merge_member p1 'merge #21: p1'; qrc=$?
  [ "$qrc" = 0 ] &&
    [ "$(git show HEAD:scripts/e2e.sh | tr '\n' '|')" = 'run base|run old|run main|run pr|  cont|' ]
  _ck $? "composer-refused-a-pure-addition-conflict-in-e2e.sh(rc $qrc)"
  git merge --abort 2>/dev/null
  git log -1 --format=%B | grep -q 'scripts/e2e.sh: 1 conflict hunk(s) settled by scripts/land.sh (#1390)'
  _ck $? settled-merge-message-did-not-name-the-settle
  grep -v '^#' scripts/known-deviations.tsv | LC_ALL=C sort -c &&
    [ "$(grep -cv -e '^#' -e '^[[:space:]]*$' scripts/seed_forms.tsv)" = "$(sed -n 's/^# live-rows: *\([0-9][0-9]*\) *$/\1/p' scripts/seed_forms.tsv | head -n 1)" ]
  _ck $? settled-tree-broke-a-counted-registry
  for pb in 'p2 rewrote an existing line' 'p3 deleted an existing line' \
            'p4 a settleable e2e row beside a source conflict' \
            'p5 a counted registry alone' 'p6 an Unreleased bullet in CHANGELOG.md'; do
    read -r qh qn <<< "$pb"; pb="${qn// /-}"
    git switch -q --detach ours; qb="$(git rev-parse HEAD)"
    queue_merge_member "$qh" "merge: $qh"; qrc=$?
    git merge --abort 2>/dev/null      # a refusal leaves the merge in progress; the composer aborts it
    [ "$qrc" = 1 ] && [ "$(git rev-parse HEAD)" = "$qb" ] && ! git rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 &&
      [ -z "$(git status --porcelain --untracked-files=no)" ]
    _ck $? "composer-settled-a-conflict-that-$pb"
  done
  # #1438: two members deleting neighbouring rows merge clean and union brings both rows back.
  git switch -q --detach k1; qb="$(git rev-parse HEAD)"
  queue_merge_member k2 'merge #22: k2'; qrc=$?
  [ "$qrc" = 0 ] && [ "$(git show HEAD:scripts/known-deviations.tsv | cut -f2 | tr '\n' ' ')" = '# rows f.al i.al ' ] &&
    [ "$(git rev-parse HEAD^1)" = "$qb" ] && [ "$(git rev-parse HEAD^2)" = "$(git rev-parse k2)" ] &&
    git log -1 --format=%B | grep -q '^scripts/known-deviations.tsv: rows normalized by scripts/land.sh (#1438)'
  _ck $? "composer-kept-a-registry-row-a-member-deleted(rc $qrc)"
  git switch -q --detach k3; qb="$(git rev-parse HEAD)"
  queue_merge_member k4 'merge #23: k4'; qrc=$?
  [ "$qrc" = 1 ] && [ "$(git rev-parse HEAD)" = "$qb" ] && [ -z "$(git status --porcelain --untracked-files=no)" ] &&
    printf '%s\n' "$QUEUE_MERGE_NOTE" | grep -q 'two rows for base g.al'
  _ck $? "composer-chose-between-two-rows-of-one-key(rc $qrc)"
  # "Already up to date": HEAD is an earlier merge, here one still as union left it, and it stays.
  git switch -q --detach k1; git merge -q --no-ff -m 'an earlier merge' k2 >/dev/null 2>&1; qb="$(git rev-parse HEAD)"
  queue_merge_member k2 'merge #24: k2'; qrc=$?
  [ "$qrc" = 0 ] && [ "$(git rev-parse HEAD)" = "$qb" ] && [ -z "$QUEUE_MERGE_NOTE" ] &&
    [ "$(git show HEAD:scripts/known-deviations.tsv | grep -c '^base')" -gt 2 ]
  _ck $? "composer-amended-an-earlier-merge-for-a-member-already-in-it(rc $qrc)"
  QUEUE_LAND_REF="${ALATYR_QUEUE_LAND_REF:-refs/remotes/origin/main}"
  cd "$here" || return 1
  rm -rf "$qa"
  # ---- the pending follow (#2074) ------------------------------------------------------------------
  # `gated` is the landed object, `merged` the next member composed onto it, `stale` the same member
  # composed onto a main that moved. land.sh is this tree's committed copy, as in production.
  [ "$(queue_follow_defer "xbackend-follow: commit $b paths+0 rows+0 floors+2")" = "" ] &&
    queue_follow_defer "xbackend-follow: commit $b paths+0 rows+0 floors+2"; _ck $? defer-refused-a-floors-only-follow
  queue_follow_defer "xbackend-follow: commit $b paths+1 rows+3 floors+2" &&
    queue_follow_defer "xbackend-follow: commit $b paths+1 rows+3"; _ck $? defer-refused-an-xbackend-move
  ! queue_follow_defer "xbackend-follow: commit $b paths+0 rows+0" &&
    ! queue_follow_defer "$(printf 'xbackend-follow: commit %s paths+1 rows+3\nxbackend-follow: commit %s paths+1 rows+3' "$b" "$b")"
  _ck $? defer-deferred-a-follow-of-nothing-or-two-verdicts
  ! queue_follow_defer "$(printf '  the gate: x\nxbackend-follow: none')"; _ck $? defer-deferred-nothing-to-follow
  queue_pending_due 1000 87400 86400 && ! queue_pending_due 1000 87399 86400 && ! queue_pending_due "" 5 1
  _ck $? idle-fallback-due-at-the-wrong-age
  local pt pfd="$PF_DIR" pdry="$DRY" pbu="$BUILT" pbb="$BUILT_BASE" pbf="$BUILT_FOR" pgl="$GATE_LOG" pg pc pm pfc pfx pi po rc
  pt="$(mktemp -d "$ROOT/target/queue-selftest.XXXXXX")" || return 1
  ( set -e; cd "$pt"; git init -q -b main r; cd r
    git config user.name t; git config user.email t@t; git config commit.gpgsign false; git config core.hooksPath /dev/null
    mkdir scripts
    printf 'paths=1\nrows=1\n' > scripts/xbackend_diff.baseline
    printf 'src=4022\n## lib-coverage-ok: #1084 — planted: an ack the follow keeps.\nlib=218\n' > scripts/ir_census.src.baseline
    printf 'x86_64=4644\naarch64=2663\nriscv64=2663\nwasm=2094\n' > scripts/ir_census.targets.baseline
    printf '# planted prose\nsrc=1772\nlib=962\ncorpus=2278\nrefused=921\n' > scripts/ir_census.x86legacy.baseline
    printf 'x\n' > other; git add -A; git commit -q -m 'chore: gated' -m body; git tag gated
    git switch -q -c m; printf 'y\n' > other; git commit -q -am 'feat: member' -m body; git tag member
    git switch -q --detach gated; git merge -q --no-ff -m 'merge #7: member' member; git tag merged
    git switch -q --detach gated; git commit -q --allow-empty -m 'chore: moved' -m body; git tag moved
    git merge -q --no-ff -m 'merge #7: member' member; git tag stale
    git switch -q --detach gated
    sed 's/^src=4022$/src=4025/' scripts/ir_census.src.baseline > f && mv f scripts/ir_census.src.baseline
    git commit -q -am 'chore(gates): a later follow' -m body; git tag moved2
    git merge -q --no-ff -m 'merge #7: member' member; git tag stale2
    git switch -q -c bm gated; sed 's/^src=4022$/src=4022 + 0/' scripts/ir_census.src.baseline > f && mv f scripts/ir_census.src.baseline
    git commit -q -am 'feat: a member whose floor line is no plain number' -m body; git tag bmember
    git switch -q --detach gated; git merge -q --no-ff -m 'merge #7: member' bmember; git tag bmerged
    git switch -q -c cm gated; sed 's/^src=4022$/src=4025/' scripts/ir_census.src.baseline > f && mv f scripts/ir_census.src.baseline
    sed 's/^src=1772$/src=1760/' scripts/ir_census.x86legacy.baseline > f && mv f scripts/ir_census.x86legacy.baseline
    git commit -q -am 'feat: a member that moves the lines the follow moves' -m body; git tag cmember
    git switch -q --detach gated; git merge -q --no-ff -m 'merge #7: member' cmember; git tag cmerged
    git switch -q -c xm gated; sed 's/^wasm=2094$/wasm=2095/' scripts/ir_census.targets.baseline > f && mv f scripts/ir_census.targets.baseline
    git commit -q -am 'feat: a member that moves a baseline the follow does not' -m body; git tag xmember
    git switch -q --detach gated; git merge -q --no-ff -m 'merge #7: member' xmember; git tag xmerged
    git switch -q --detach gated
    sed 's/^src=4022$/src=4030/' scripts/ir_census.src.baseline > f && mv f scripts/ir_census.src.baseline
    sed 's/^src=1772$/src=1700/' scripts/ir_census.x86legacy.baseline > f && mv f scripts/ir_census.x86legacy.baseline
    git commit -q -am 'chore(gates): planted follow' -m body; git tag fc
    printf 'paths=3\nrows=7\n' > scripts/xbackend_diff.baseline; git commit -q --amend -am 'chore(gates): planted follow' -m body; git tag fcx
    git switch -q --detach gated; git remote add origin "$pt/r"; git fetch -q origin main
    git -C "$ROOT" show "$qhead:scripts/attribution.sh" > scripts/attribution.sh ) >/dev/null 2>&1
  _ck $? selftest-could-not-build-the-pending-follow-fixture
  cd "$pt/r" || return 1
  pg="$(git rev-parse gated)"; QUEUE_LAND_REF="$qhead"; PF_DIR="$pt/pf"; DRY=0
  printf '%s\n' 'ir src ratchet: src/ and lib/ builder coverage at or above the baseline (src=4030 lib=218)' \
    'ir targets gate: all four backends lower from the shared IR, at or above the baseline' \
    'x86 legacy gate: every set at or below its legacy ceiling (src=1700 lib=962 corpus=2278 refused=921)' \
    'ir src ratchet: NOTE — src/ GREW its builder coverage 4022 -> 4030; raise the floor when landing.' \
    'x86 legacy ratchet: NOTE — src FELL 1772 -> 1700; lower the ceiling when landing.' 'stuff the follow does not read' \
    'xbackend diff: paths=1 rows=1 sources=9 hw-defined=0 raw-escape=0 target-na=0 quiet=0 attributed=0 unexplained=0 new-paths=0 new-rows=0' > "$pt/gate.log"
  sed 's/new-paths=0 new-rows=0$/new-paths=2 new-rows=6/' "$pt/gate.log" > "$pt/gate-x.log"
  # A recorded follow is carried by the next merge: same parents, the floor and the ceiling set, the
  # member's change kept, and the record kept until a push consumes it.
  queue_pending_record "$pg" "$pt/gate.log" 7 && git switch -q --detach merged
  queue_apply_pending >/dev/null 2>&1; pc="$(git rev-parse HEAD)"
  [ "$QUEUE_FOLLOW_CARRIED" = "$pg" ] && [ "$pc" != "$(git rev-parse merged)" ] &&
    [ "$(git rev-parse "$pc^1") $(git rev-parse "$pc^2")" = "$pg $(git rev-parse member)" ] &&
    git show "$pc:scripts/ir_census.src.baseline" | grep -qx 'src=4030' &&
    git show "$pc:scripts/ir_census.x86legacy.baseline" | grep -qx 'src=1700' &&
    git show "$pc:other" | grep -qx y && queue_pending_get && ! grep -q 'stuff' "$PF_DIR/lines"
  _ck $? "pending-follow-not-carried-by-the-next-merge($pc)"
  queue_follow_merge_ok "$(git rev-parse merged)" "$pc" "$PF_DIR/lines" "$pg"; _ck $? follow-merge-queue-check-refused-the-carrying-merge
  pi="$pt/idx"
  pm="$(GIT_INDEX_FILE="$pi" git read-tree "$pc" && GIT_INDEX_FILE="$pi" git update-index --cacheinfo \
      "100644,$(git show "$pc:scripts/ir_census.src.baseline" | sed 's/^src=4030$/src=4031/' | git hash-object -w --stdin),scripts/ir_census.src.baseline" &&
      git log -1 --format=%B "$pc" | git commit-tree "$(GIT_INDEX_FILE="$pi" git write-tree)" -p "$pg" -p "$(git rev-parse member)")"; rm -f "$pi"
  ! queue_follow_merge_ok "$(git rev-parse merged)" "$pm" "$PF_DIR/lines" "$pg"; _ck $? follow-merge-queue-check-took-a-floor-one-unit-off
  # #2079: a deferred xbackend move is carried by the next merge like the floors — paths 1+2, rows 1+6.
  queue_pending_record "$pg" "$pt/gate-x.log" 7 && git switch -q --detach merged
  queue_apply_pending >/dev/null 2>&1; pc="$(git rev-parse HEAD)"
  [ "$QUEUE_FOLLOW_CARRIED" = "$pg" ] && [ "$(git rev-parse "$pc^1") $(git rev-parse "$pc^2")" = "$pg $(git rev-parse member)" ] &&
    [ "$(git show "$pc:scripts/xbackend_diff.baseline" | tr '\n' ' ')" = 'paths=3 rows=7 ' ] &&
    git show "$pc:scripts/ir_census.src.baseline" | grep -qx 'src=4030' && git show "$pc:other" | grep -qx y &&
    queue_follow_merge_ok "$(git rev-parse merged)" "$pc" "$PF_DIR/lines" "$pg"
  _ck $? "deferred-xbackend-follow-not-carried-by-the-next-merge($pc)"
  pm="$(GIT_INDEX_FILE="$pi" git read-tree "$pc" && GIT_INDEX_FILE="$pi" git update-index --cacheinfo \
      "100644,$(printf 'paths=3\nrows=8\n' | git hash-object -w --stdin),scripts/xbackend_diff.baseline" &&
      git log -1 --format=%B "$pc" | git commit-tree "$(GIT_INDEX_FILE="$pi" git write-tree)" -p "$pg" -p "$(git rev-parse member)")"; rm -f "$pi"
  ! queue_follow_merge_ok "$(git rev-parse merged)" "$pm" "$PF_DIR/lines" "$pg"; _ck $? follow-merge-queue-check-took-an-xbackend-row-one-off
  # A carrying merge that drops the xbackend move (floors only) is refused too.
  pm="$(GIT_INDEX_FILE="$pi" git read-tree "$pc" && GIT_INDEX_FILE="$pi" git update-index --cacheinfo \
      "100644,$(git rev-parse "$pg:scripts/xbackend_diff.baseline"),scripts/xbackend_diff.baseline" &&
      git log -1 --format=%B "$pc" | git commit-tree "$(GIT_INDEX_FILE="$pi" git write-tree)" -p "$pg" -p "$(git rev-parse member)")"; rm -f "$pi"
  ! queue_follow_merge_ok "$(git rev-parse merged)" "$pm" "$PF_DIR/lines" "$pg"; _ck $? follow-merge-queue-check-took-a-merge-without-the-xbackend-move
  # On a main that moved past the gated object and changed the xbackend baseline, the relative move is
  # neither zeroed nor applied (#2099 review, finding 4): HAND OVER, the record kept, nothing published.
  # A main that moved without changing that line still takes the move.
  ( git switch -q --detach gated
    printf 'paths=5\nrows=5\n' > scripts/xbackend_diff.baseline; git commit -q -am 'chore: an xbackend change' -m body
    queue_pending_lines_on "$pg" HEAD "$PF_DIR/lines" > "$pt/xon"; [ $? = 2 ] || exit 1
    queue_follow() { echo "follow" >> "$pt/xq"; }; queue_publish() { echo "publish:$1" >> "$pt/xq"; }; : > "$pt/xq"
    queue_pending_publish "$(git rev-parse HEAD)" "planted" > "$pt/xsay" 2>&1; [ $? = 1 ] || exit 1
    [ ! -s "$pt/xq" ] && queue_pending_get && [ "$PF_GATED" = "$pg" ] && grep -q 'HAND OVER' "$pt/xsay" || exit 1
    git show "$pg:scripts/xbackend_diff.baseline" | grep -qx paths=1 && queue_pending_lines_on "$pg" moved "$PF_DIR/lines" | grep -q 'new-paths=2 new-rows=6$' ) >/dev/null 2>&1
  _ck $? xbackend-move-zeroed-or-applied-on-a-main-that-changed-the-xbackend-baseline
  git switch -q --detach gated
  # A follow is never dropped (#2074 review). Every case the next merge cannot carry publishes the old
  # follow commit at once, made by this tree's land.sh --baselines-follow; the push is recorded in ql.
  queue_publish() { echo "publish:$1" >> "$pt/ql"; }; queue_accept() { :; }
  queue_follow_run() { queue_base_land --baselines-follow "$BUILT" "$GATE_LOG" "$@" 2>&1; return 0; }
  _pub() { # ql-line expected-parent -> 0 when ql is exactly one publish of a commit on that parent
    local o; o="$(sed -n 's/^publish://p' "$pt/ql")"
    [ "$(wc -l < "$pt/ql" | tr -d ' ')" = 1 ] && [ -n "$o" ] && [ "$(git rev-parse "$o^" 2>/dev/null)" = "$(git rev-parse "$1")" ] &&
      [ "$(git rev-list --parents -n 1 "$o" | wc -w | tr -d ' ')" = 2 ] && echo "$o"
  }
  # _nofollow: no commit on BASE..TIP's first-parent chain is a standalone follow (crit 3a, #2074).
  _nofollow() { ! git log --first-parent --format=%s "$1..$2" | grep -q '^chore(gates): baselines follow'; }
  # #2074: main moved past the gated object: the merge composed on it carries the follow all the same,
  # nothing is published, and first-parent gains no follow commit of its own.
  local ps ps2
  queue_pending_record "$pg" "$pt/gate.log" 7; : > "$pt/ql"; git switch -q --detach stale
  queue_apply_pending >/dev/null 2>&1; rc=$?; ps="$(git rev-parse HEAD)"
  [ "$rc" = 0 ] && [ ! -s "$pt/ql" ] && [ "$QUEUE_FOLLOW_CARRIED" = "$pg" ] && [ "$QUEUE_FOLLOW_CARRIED_IN" = "$ps" ] &&
    [ "$(git rev-parse "$ps^1") $(git rev-parse "$ps^2")" = "$(git rev-parse moved) $(git rev-parse member)" ] &&
    git show "$ps:scripts/ir_census.src.baseline" | grep -qx 'src=4030' &&
    git show "$ps:scripts/ir_census.x86legacy.baseline" | grep -qx 'src=1700' && git show "$ps:other" | grep -qx y &&
    queue_follow_merge_ok "$(git rev-parse stale)" "$ps" "$PF_DIR/lines" "$pg" && _nofollow "$pg" "$ps" && queue_pending_get
  _ck $? "pending-follow-not-carried-by-a-merge-on-a-moved-main(rc=$rc $(cat "$pt/ql"))"
  # A planted carrier on the moved main one unit off the quoted ceiling is refused by the queue's check.
  pm="$(GIT_INDEX_FILE="$pi" git read-tree "$ps" && GIT_INDEX_FILE="$pi" git update-index --cacheinfo \
      "100644,$(git show "$ps:scripts/ir_census.x86legacy.baseline" | sed 's/^src=1700$/src=1701/' | git hash-object -w --stdin),scripts/ir_census.x86legacy.baseline" &&
      git log -1 --format=%B "$ps" | git commit-tree "$(GIT_INDEX_FILE="$pi" git write-tree)" -p "$(git rev-parse moved)" -p "$(git rev-parse member)")"; rm -f "$pi"
  ! queue_follow_merge_ok "$(git rev-parse stale)" "$pm" "$PF_DIR/lines" "$pg"; _ck $? follow-merge-queue-check-took-a-ceiling-one-unit-off-on-a-moved-main
  # A later commit set the src floor (src=4025): that key is its; only the ceiling still at 1772 rides.
  queue_pending_record "$pg" "$pt/gate.log" 7; : > "$pt/ql"; git switch -q --detach stale2
  queue_apply_pending >/dev/null 2>&1; rc=$?; ps2="$(git rev-parse HEAD)"
  [ "$rc" = 0 ] && [ ! -s "$pt/ql" ] && [ "$QUEUE_FOLLOW_CARRIED" = "$pg" ] && [ "$(git rev-parse "$ps2^1")" = "$(git rev-parse moved2)" ] &&
    [ "$(git rev-parse "$ps2:scripts/ir_census.src.baseline")" = "$(git rev-parse moved2:scripts/ir_census.src.baseline)" ] &&
    git show "$ps2:scripts/ir_census.x86legacy.baseline" | grep -qx 'src=1700' &&
    ! git log -1 --format=%B "$ps2" | grep -q 'GREW its builder coverage' &&
    queue_follow_merge_ok "$(git rev-parse stale2)" "$ps2" "$PF_DIR/lines" "$pg" && _nofollow "$pg" "$ps2"
  _ck $? "follow-on-a-moved-floor-not-carried-key-by-key(rc=$rc $(cat "$pt/ql"))"
  # Main already carries it (a solo or hand landing's merge): the record is cleared, nothing carried twice.
  pm="$(git commit-tree "$ps^{tree}" -p "$ps" -p "$(git rev-parse member)" -m 'merge #8: next' -m body)"
  queue_pending_record "$pg" "$pt/gate.log" 7; : > "$pt/ql"; git switch -q --detach "$pm"
  queue_apply_pending >/dev/null 2>&1; rc=$?
  [ "$rc" = 0 ] && [ ! -s "$pt/ql" ] && [ -z "$QUEUE_FOLLOW_CARRIED" ] && [ "$(git rev-parse HEAD)" = "$pm" ] && ! queue_pending_get
  _ck $? "pending-follow-carried-again-past-the-merge-that-carries-it(rc=$rc $(cat "$pt/ql"))"
  # land.sh refuses the carrying merge (its member's src floor is no plain number, so the two moves do
  # not compose, #2164): published on the gated object.
  queue_pending_record "$pg" "$pt/gate.log" 7; : > "$pt/ql"; git switch -q --detach bmerged
  queue_apply_pending >/dev/null 2>&1; rc=$?; po="$(_pub gated)"
  [ "$rc" = 3 ] && [ -n "$po" ] && [ -z "$QUEUE_FOLLOW_CARRIED" ] && ! queue_pending_get &&
    git show "$po:scripts/ir_census.src.baseline" | grep -qx 'src=4030'
  _ck $? "refused-pending-follow-was-not-published(rc=$rc $(cat "$pt/ql"))"
  # #2164: a member moving the SAME lines (src floor 4022 -> 4025, src ceiling 1772 -> 1760) carries
  # the follow (4022 -> 4030, 1772 -> 1700) composed: src=4033 and src=1688, one merge, nothing
  # published, no follow commit; the queue's check refuses a wrong composition or an unsaid one.
  queue_pending_record "$pg" "$pt/gate.log" 7; : > "$pt/ql"; git switch -q --detach cmerged
  queue_apply_pending >/dev/null 2>&1; rc=$?; pc="$(git rev-parse HEAD)"
  [ "$rc" = 0 ] && [ ! -s "$pt/ql" ] && [ "$QUEUE_FOLLOW_CARRIED" = "$pg" ] &&
    [ "$(git rev-parse "$pc^1") $(git rev-parse "$pc^2")" = "$pg $(git rev-parse cmember)" ] &&
    git show "$pc:scripts/ir_census.src.baseline" | grep -qx 'src=4033' &&
    git show "$pc:scripts/ir_census.x86legacy.baseline" | grep -qx 'src=1688' &&
    [ "$(git log -1 --format=%B "$pc" | grep -c '^Baselines-composed: ')" = 2 ] &&
    queue_follow_merge_ok "$(git rev-parse cmerged)" "$pc" "$PF_DIR/lines" "$pg" && _nofollow "$pg" "$pc"
  _ck $? "follow-not-carried-composed-on-a-member-moving-the-same-lines(rc=$rc $(cat "$pt/ql"))"
  pm="$(GIT_INDEX_FILE="$pi" git read-tree "$pc" && GIT_INDEX_FILE="$pi" git update-index --cacheinfo \
      "100644,$(git show "$pc:scripts/ir_census.src.baseline" | sed 's/^src=4033$/src=4030/' | git hash-object -w --stdin),scripts/ir_census.src.baseline" &&
      git log -1 --format=%B "$pc" | git commit-tree "$(GIT_INDEX_FILE="$pi" git write-tree)" -p "$pg" -p "$(git rev-parse cmember)")"; rm -f "$pi"
  ! queue_follow_merge_ok "$(git rev-parse cmerged)" "$pm" "$PF_DIR/lines" "$pg"; _ck $? follow-merge-queue-check-took-a-composition-that-dropped-the-member-move
  pm="$(git log -1 --format=%B "$pc" | grep -v 'scripts/ir_census.x86legacy.baseline src: the member moves' |
        git commit-tree "$pc^{tree}" -p "$pg" -p "$(git rev-parse cmember)")"
  ! queue_follow_merge_ok "$(git rev-parse cmerged)" "$pm" "$PF_DIR/lines" "$pg"; _ck $? follow-merge-queue-check-took-a-composed-line-the-message-does-not-say
  queue_pending_clear
  # #2143: a member moving a DISJOINT baseline (targets) carries the follow (src floor, x86 ceiling)
  # beside its own move: nothing published, the merge holds both; the solo check agrees, and refuses a
  # carrier that dropped the member's move.
  queue_pending_record "$pg" "$pt/gate.log" 7; : > "$pt/ql"; git switch -q --detach xmerged
  queue_apply_pending >/dev/null 2>&1; rc=$?; pc="$(git rev-parse HEAD)"
  [ "$rc" = 0 ] && [ ! -s "$pt/ql" ] && [ "$QUEUE_FOLLOW_CARRIED" = "$pg" ] &&
    [ "$(git rev-parse "$pc^1") $(git rev-parse "$pc^2")" = "$pg $(git rev-parse xmember)" ] &&
    git show "$pc:scripts/ir_census.src.baseline" | grep -qx 'src=4030' &&
    git show "$pc:scripts/ir_census.x86legacy.baseline" | grep -qx 'src=1700' &&
    git show "$pc:scripts/ir_census.targets.baseline" | grep -qx 'wasm=2095' &&
    queue_follow_merge_ok "$(git rev-parse xmerged)" "$pc" "$PF_DIR/lines" "$pg" && _nofollow "$pg" "$pc"
  _ck $? "follow-not-carried-beside-a-member-moving-a-disjoint-baseline(rc=$rc $(cat "$pt/ql"))"
  pm="$(GIT_INDEX_FILE="$pi" git read-tree "$pc" && GIT_INDEX_FILE="$pi" git update-index --cacheinfo \
      "100644,$(git rev-parse "$pg:scripts/ir_census.targets.baseline"),scripts/ir_census.targets.baseline" &&
      git log -1 --format=%B "$pc" | git commit-tree "$(GIT_INDEX_FILE="$pi" git write-tree)" -p "$pg" -p "$(git rev-parse xmember)")"; rm -f "$pi"
  local pqx="$QDIR"; QDIR="$pt/q"; mkdir -p "$QDIR"
  queue_solo_follow_ok "$PF_DIR" "" "$pg" "$pc" && ! queue_solo_follow_ok "$PF_DIR" "" "$pg" "$pm"
  _ck $? solo-follow-check-refused-a-disjoint-member-move-or-took-a-carrier-that-dropped-it
  QDIR="$pqx"; queue_pending_clear
  # land.sh --follow-into-merge cannot run: published on the gated object all the same.
  eval "$(declare -f queue_base_land | sed '1s/^queue_base_land/qst_base_land/')"
  queue_base_land() { [ "$1" = --follow-into-merge ] && return 2; qst_base_land "$@"; }
  queue_pending_record "$pg" "$pt/gate.log" 7; : > "$pt/ql"; git switch -q --detach merged
  queue_apply_pending >/dev/null 2>&1; rc=$?; po="$(_pub gated)"
  [ "$rc" = 3 ] && [ -n "$po" ] && ! queue_pending_get
  _ck $? "pending-follow-land-could-not-run-was-not-published(rc=$rc $(cat "$pt/ql"))"
  # Nothing can run, not even the follow commit: the record is KEPT and the pass ends (rc 2).
  queue_follow_run() { return 2; }
  queue_pending_record "$pg" "$pt/gate.log" 7; : > "$pt/ql"; git switch -q --detach merged
  queue_apply_pending >/dev/null 2>&1; rc=$?
  [ "$rc" = 2 ] && [ ! -s "$pt/ql" ] && queue_pending_get && [ "$PF_GATED" = "$pg" ]
  _ck $? "unpublishable-pending-follow-was-dropped(rc=$rc $(cat "$pt/ql"))"
  eval "$(declare -f qst_base_land | sed '1s/^qst_base_land/queue_base_land/')"; unset -f qst_base_land
  queue_follow_run() { queue_base_land --baselines-follow "$BUILT" "$GATE_LOG" "$@" 2>&1; return 0; }
  # #2074: a solo landing publishes no follow first: land.sh's merge carries the pending one
  # (ALATYR_LAND_CARRY_FOLLOW) and its own is recorded for the next merge (ALATYR_LAND_DEFER_FOLLOW).
  local pqd="$QDIR" pcm; QDIR="$pt/q"; mkdir -p "$QDIR"
  wait_for_box() { :; }; comment() { :; }; relabel() { :; }; refused() { :; }; HEAD[7]="$a"
  printf '#!/bin/sh\necho "land:$ALATYR_LAND_CARRY_FOLLOW" >> "%s/ql"\necho "*** LAND REFUSED (screen) — planted"\nexit 1\n' "$pt" > scripts/land.sh
  queue_pending_record "$pg" "$pt/gate.log" 7; : > "$pt/ql"; git switch -q --detach gated
  queue_solo 7 >/dev/null 2>&1
  [ "$(cat "$pt/ql")" = "land:$PF_DIR" ] && queue_pending_get && [ "$PF_GATED" = "$pg" ]
  _ck $? "solo-landing-published-the-pending-follow-or-did-not-hand-it-to-land.sh($(cat "$pt/ql" | tr '\n' ' '))"
  # A green solo object: OBJ (planted: land.sh's report) must carry the pending follow, and the record
  # land.sh deferred must name OBJ; then OBJ alone is pushed and that record becomes the pending one.
  _solo_stub() { # obj -> a land.sh that reports OBJ green on gated and defers a record for it
    printf '#!/bin/sh\necho "land:$ALATYR_LAND_CARRY_FOLLOW" >> "%s/ql"\nmkdir -p "$ALATYR_LAND_DEFER_FOLLOW"\ncp "%s/gate.log" "$ALATYR_LAND_DEFER_FOLLOW/lines"\necho 7 > "$ALATYR_LAND_DEFER_FOLLOW/prs"\necho 1 > "$ALATYR_LAND_DEFER_FOLLOW/at"\necho %s > "$ALATYR_LAND_DEFER_FOLLOW/gated"\necho "  base=%s"\necho "  merged as %s"\necho "*** GATE GREEN on the merged tree — %s is landable ***"\n' \
      "$pt" "$pt" "$1" "$pg" "$1" "$1" > scripts/land.sh
  }
  queue_pending_record "$pg" "$pt/gate.log" 7; git switch -q --detach merged; queue_apply_pending >/dev/null 2>&1; pcm="$(git rev-parse HEAD)"
  HEAD[7]="$(git rev-parse member)"; QUEUE_FOLLOW_DEFERRED=""
  _solo_stub "$pcm"; : > "$pt/ql"; git switch -q --detach gated
  queue_solo 7 >/dev/null 2>&1; rc=$?
  [ "$rc" = 0 ] && [ "$(tr '\n' ' ' < "$pt/ql")" = "land:$PF_DIR publish:$pcm " ] && [ "$QUEUE_FOLLOW_DEFERRED" = 1 ] &&
    queue_pending_get && [ "$PF_GATED" = "$pcm" ] && [ ! -e "$QDIR/solo-follow" ] && _nofollow "$pg" "$pcm"
  _ck $? "solo-landing-did-not-carry-and-defer-its-follow(rc=$rc $(tr '\n' ' ' < "$pt/ql"))"
  # The same report on an object that does NOT carry the pending follow: nothing pushed, the record kept.
  _solo_stub "$(git rev-parse merged)"; queue_pending_record "$pg" "$pt/gate.log" 7; : > "$pt/ql"; git switch -q --detach gated
  queue_solo 7 >/dev/null 2>&1; rc=$?
  [ "$rc" = 2 ] && [ "$(cat "$pt/ql")" = "land:$PF_DIR" ] && queue_pending_get && [ "$PF_GATED" = "$pg" ]
  _ck $? "solo-landing-pushed-an-object-without-the-pending-follow(rc=$rc $(tr '\n' ' ' < "$pt/ql"))"
  # A carrier whose ceiling is one unit off the quoted line: refused by the queue's own check.
  pm="$(GIT_INDEX_FILE="$pi" git read-tree "$pcm" && GIT_INDEX_FILE="$pi" git update-index --cacheinfo \
      "100644,$(git show "$pcm:scripts/ir_census.x86legacy.baseline" | sed 's/^src=1700$/src=1701/' | git hash-object -w --stdin),scripts/ir_census.x86legacy.baseline" &&
      git log -1 --format=%B "$pcm" | git commit-tree "$(GIT_INDEX_FILE="$pi" git write-tree)" -p "$pg" -p "$(git rev-parse member)")"; rm -f "$pi"
  ! queue_solo_follow_ok "$PF_DIR" "" "$pg" "$pm" && queue_solo_follow_ok "$PF_DIR" "" "$pg" "$pcm"
  _ck $? solo-follow-check-took-a-carrier-one-unit-off
  # A deferred record that names another object than the one pushed is refused.
  mkdir -p "$pt/sd"; cp "$pt/gate.log" "$pt/sd/lines"; echo 7 > "$pt/sd/prs"; echo "$pg" > "$pt/sd/gated"
  ! queue_solo_follow_ok "" "$pt/sd" "$pg" "$pcm" && { echo "$pcm" > "$pt/sd/gated"; queue_solo_follow_ok "" "$pt/sd" "$pg" "$pcm"; }
  _ck $? solo-follow-check-took-a-deferred-record-of-another-object
  rm -rf "$pt/sd"; HEAD[7]="$a"; unset -f _solo_stub refused
  # #2074: a solo RESEED OWED is not red: it goes to the integrator, `queue` off and `reseed-owed` on.
  printf '#!/bin/sh\necho "  base=%s"\necho "  merged as %s"\necho "*** FULL GATE: RESEED OWED (sweeps RAN) ***"\necho "*** NOT LANDABLE — gate rc 3, post-gate assertions ok ***"\nexit 1\n' "$pg" "$pg" > scripts/land.sh
  queue_pending_clear; : > "$pt/ql"; git switch -q --detach gated
  ( relabel() { echo "relabel:$1:+$2:-$3" >> "$pt/ql"; }; queue_fail() { echo "fail:$1" >> "$pt/ql"; }
    queue_solo 7 >/dev/null 2>&1; [ "$(cat "$pt/ql")" = "relabel:7:+reseed-owed:-queue" ] )
  _ck $? "solo-RESEED-OWED-was-failed-or-left-queued($(tr '\n' ' ' < "$pt/ql"))"
  rm -f scripts/land.sh; QDIR="$pqd"; unset -f wait_for_box comment relabel
  # queue_land: a floors-only follow publishes the gated object and records it; an xbackend move
  # publishes the follow commit and records nothing.
  eval "$qland_def"
  queue_follow_run() { printf 'xbackend-follow: commit %s paths+%s rows+%s floors+2\n' "$PF_C" "$PF_P" "$PF_R"; }
  BUILT="$pg" BUILT_BASE="$pg" BUILT_FOR=7 GATE_LOG="$pt/gate.log"; HEAD[7]="$a"; : > "$pt/ql"
  PF_C="$(git rev-parse fc)" PF_P=0 PF_R=0 queue_land 7 >/dev/null 2>&1
  [ "$(cat "$pt/ql")" = "publish:$pg" ] && queue_pending_get && [ "$PF_GATED" = "$pg" ] && [ "$PF_PRS" = 7 ]
  _ck $? "floors-only-follow-was-not-deferred($(cat "$pt/ql"))"
  # A landing whose object does not carry the pending follow keeps it, and does not defer its own.
  queue_pending_record "$pg" "$pt/gate.log" 9; QUEUE_FOLLOW_CARRIED_IN=""; : > "$pt/ql"
  PF_C="$(git rev-parse fc)" PF_P=0 PF_R=0 queue_land 7 >/dev/null 2>&1
  [ "$(cat "$pt/ql")" = "publish:$(git rev-parse fc)" ] && queue_pending_get && [ "$PF_PRS" = 9 ]
  _ck $? "uncarried-pending-follow-was-cleared-or-overwritten($(cat "$pt/ql"))"
  # An object that carries ANOTHER follow (a promotion held across a landing that recorded this one) is
  # not this record's carrier, though the carrying merge is its ancestor.
  queue_pending_record "$pg" "$pt/gate.log" 9; QUEUE_FOLLOW_CARRIED="$b" QUEUE_FOLLOW_CARRIED_IN="$pg"; : > "$pt/ql"
  PF_C="$(git rev-parse fc)" PF_P=0 PF_R=0 queue_land 7 >/dev/null 2>&1
  [ "$(cat "$pt/ql")" = "publish:$(git rev-parse fc)" ] && queue_pending_get && [ "$PF_PRS" = 9 ]
  _ck $? "pending-follow-taken-as-carried-by-a-merge-carrying-another($(cat "$pt/ql"))"
  QUEUE_FOLLOW_CARRIED="" QUEUE_FOLLOW_CARRIED_IN=""
  queue_pending_clear; GATE_LOG="$pt/gate-x.log"; : > "$pt/ql"
  PF_C="$(git rev-parse fcx)" PF_P=2 PF_R=6 queue_land 7 >/dev/null 2>&1
  [ "$(cat "$pt/ql")" = "publish:$pg" ] && queue_pending_get && [ "$PF_GATED" = "$pg" ] &&
    grep -q '^xbackend diff: paths=1 .* new-paths=2 new-rows=6$' "$PF_DIR/lines" &&
    [ -z "$(git ls-remote origin 'refs/queue/*' 2>/dev/null)" ]
  _ck $? "xbackend-follow-was-not-deferred-or-something-but-main-was-published($(cat "$pt/ql"))"
  queue_publish() { echo "publish:$1" >> "$pt/ql"; }
  # #2172: the head is read again right before the push, here from a real remote's refs/pull/N/head.
  # Planted: a member that moved between its gate and the push, one at its reviewed head beside it, a
  # head that cannot be read, and the solo path.
  _hm() { # head-7 head-8 -> rc of queue_land 7 8 on the green gated object; $pt/ql holds what happened
    git update-ref refs/pull/7/head "$1"; git update-ref -d refs/pull/8/head
    [ -z "$2" ] || git update-ref refs/pull/8/head "$2"
    queue_pending_clear; : > "$pt/ql"
    ( eval "$qhn_def"; HEAD[7]="$pg"; HEAD[8]="$pg"; BUILT="$pg"; BUILT_BASE="$pg"; BUILT_FOR="7 8"; GATE_LOG="$pt/gate.log"
      queue_follow_run() { echo 'xbackend-follow: none'; }; refused() { :; }; say() { :; }
      comment() { echo "comment:$1" >> "$pt/ql"; }; relabel() { echo "relabel:$1:+$2:-$3" >> "$pt/ql"; }
      ${3:-queue_land 7 8} ) >/dev/null 2>&1
  }
  _hm "$pg" "$pg"; rc=$?; [ "$rc" = 0 ] && [ "$(cat "$pt/ql")" = "publish:$pg" ]
  _ck $? "unmoved-heads-were-not-landed(rc=$rc $(tr '\n' ' ' < "$pt/ql"))"
  _hm "$(git rev-parse moved)" "$pg"; rc=$?; [ "$rc" = 1 ] && [ "$(tr '\n' ' ' < "$pt/ql")" = "comment:7 relabel:7:+:-queue " ]
  _ck $? "landed-over-a-head-that-moved-during-the-gate-or-dropped-its-neighbour(rc=$rc $(tr '\n' ' ' < "$pt/ql"))"
  _hm "$(git rev-parse moved)" ""; rc=$?; [ "$rc" = 1 ] && [ ! -s "$pt/ql" ]
  _ck $? "an-unreadable-head-was-landed-or-blamed(rc=$rc $(tr '\n' ' ' < "$pt/ql"))"
  # The old behaviour planted back, a queue that never reads the heads again, is red on the same rows.
  _blind() { queue_heads_held() { :; }; queue_land 7 8; }
  _hm "$(git rev-parse moved)" "$pg" _blind; grep -q '^publish:' "$pt/ql"
  _ck $? planted-blind-push-did-not-land-the-moved-head
  # The solo landing on omen: its one push is behind the same check.
  _solo_moved() {
    QDIR="$pt/q"; HEAD[7]="$(git rev-parse member)"; wait_for_box() { :; }; queue_solo_carry() { SOLO_CARRY=""; }
    printf '#!/bin/sh\necho "  base=%s"\necho "  merged as %s"\necho "*** GATE GREEN on the merged tree — %s is landable ***"\n' \
      "$pg" "$(git rev-parse merged)" "$(git rev-parse merged)" > scripts/land.sh
    queue_solo_follow_ok() { :; }; queue_solo 7
  }
  _hm "$(git rev-parse moved)" "$pg" _solo_moved; rc=$?; [ "$rc" = 2 ] && [ "$(tr '\n' ' ' < "$pt/ql")" = "comment:7 relabel:7:+:-queue " ]
  _ck $? "solo-landed-over-a-moved-head(rc=$rc $(tr '\n' ' ' < "$pt/ql"))"
  rm -f scripts/land.sh; git switch -q --detach gated; unset -f _hm _blind _solo_moved; queue_pending_clear
  # The idle fallback: past the idle time with main still at the gated object, a follow that moves the
  # xbackend line is published as the old follow commit; one of floors and ceilings alone waits (#2074).
  GATE_LOG="$pt/gate-x.log"; queue_pending_record "$pg" "$pt/gate-x.log" 7; : > "$pt/ql"
  PF_C="$(git rev-parse fcx)" PF_P=2 PF_R=6 queue_pending_idle >/dev/null 2>&1
  [ ! -s "$pt/ql" ] && queue_pending_get; _ck $? "young-pending-follow-was-published($(cat "$pt/ql"))"
  echo 1000 > "$PF_DIR/at"
  PF_C="$(git rev-parse fcx)" PF_P=2 PF_R=6 queue_pending_idle >/dev/null 2>&1
  [ "$(cat "$pt/ql")" = "publish:$(git rev-parse fcx)" ] && ! queue_pending_get
  _ck $? "idle-xbackend-follow-was-not-published-as-a-follow-commit($(cat "$pt/ql"))"
  GATE_LOG="$pt/gate.log"; queue_pending_record "$pg" "$pt/gate.log" 7; echo 1000 > "$PF_DIR/at"; : > "$pt/ql"
  PF_C="$(git rev-parse fc)" PF_P=0 PF_R=0 queue_pending_idle >/dev/null 2>&1
  [ ! -s "$pt/ql" ] && queue_pending_get && [ "$PF_GATED" = "$pg" ]
  _ck $? "idle-floors-only-follow-was-published-as-a-commit-of-its-own($(cat "$pt/ql"))"
  # The idle fallback on a main that moved past the gated object: published on that main.
  queue_follow_run() { queue_base_land --baselines-follow "$BUILT" "$GATE_LOG" "$@" 2>&1; return 0; }
  git update-ref refs/heads/main "$(git rev-parse moved)"
  queue_pending_record "$pg" "$pt/gate-x.log" 7; echo 1000 > "$PF_DIR/at"; : > "$pt/ql"
  queue_pending_idle >/dev/null 2>&1; po="$(_pub moved)"
  [ -n "$po" ] && ! queue_pending_get && git show "$po:scripts/xbackend_diff.baseline" | grep -qx paths=3
  _ck $? "idle-follow-on-a-moved-main-was-not-published-on-it($(cat "$pt/ql"))"
  # Main already carries it: the idle fallback clears the record and publishes nothing.
  git update-ref refs/heads/main "$ps"
  queue_pending_record "$pg" "$pt/gate-x.log" 7; echo 1000 > "$PF_DIR/at"; : > "$pt/ql"
  queue_pending_idle >/dev/null 2>&1
  [ ! -s "$pt/ql" ] && ! queue_pending_get; _ck $? "idle-follow-published-again-past-the-merge-that-carries-it($(cat "$pt/ql"))"
  git update-ref refs/heads/main "$pg"; unset -f _nofollow
  # ---- the promotion a RESEED OWED gate owes (#2074) ------------------------------------------------
  [ "$(queue_promotion_version 0.8.2) $(queue_promotion_version 0.9.9) $(queue_promotion_version 1.0.10)" = "0.8.3 0.9.10 1.0.11" ]
  _ck $? promotion-version-not-the-next-patch
  ! queue_promotion_version v0.8.2 && ! queue_promotion_version 0.8 && ! queue_promotion_version 0.08.1 &&
    ! queue_promotion_version ""; _ck $? promotion-version-took-a-malformed-version
  queue_delta_sentence_ok "The IR selector now emits cmov for two-arm value ifs in 14 functions."; _ck $? delta-sentence-refused-one-sentence
  ! queue_delta_sentence_ok "" && ! queue_delta_sentence_ok "$(printf 'One line.\nTwo lines.')" &&
    ! queue_delta_sentence_ok "no period at the end"; _ck $? delta-sentence-took-an-empty-two-line-or-unended-reading
  ! queue_delta_sentence_ok "PROMOTE-OWED the one sentence."; _ck $? delta-sentence-took-a-marker
  ! queue_delta_sentence_ok "$(printf 'a%.0s' {1..300})."; _ck $? delta-sentence-took-an-overlong-reading
  ! queue_delta_sentence_ok "Labels moved. Two functions changed."; _ck $? delta-sentence-took-two-sentences
  [ "$(queue_trusted_marker promotion-held "$(printf 'OWNER\tpromotion-held: %s\nMEMBER\tpromotion-held: %s\nCONTRIBUTOR\tpromotion-held: %s' "$a" "$b" "$a")")" = "$b" ]
  _ck $? held-marker-not-the-last-trusted-one
  _acc() { printf '%s\tpromotion-accepted: %s\n%s\tpromotion-delta: %s\n' "$1" "$2" "$1" "$3"; }
  [ "$(queue_promotion_accepted "$(_acc OWNER "$a" 'Labels renumber only.')" "$a")" = 'Labels renumber only.' ]; _ck $? acceptance-missed-a-trusted-one
  ! queue_promotion_accepted "$(_acc OWNER "$b" 'Labels renumber only.')" "$a" >/dev/null; _ck $? acceptance-took-another-objects
  ! queue_promotion_accepted "$(_acc CONTRIBUTOR "$a" 'Labels renumber only.')" "$a" >/dev/null; _ck $? acceptance-took-an-outside-author
  ! queue_promotion_accepted "$(printf 'OWNER\tpromotion-accepted: %s\nOWNER\tx\nOWNER\tpromotion-delta: Labels renumber only.' "$a")" "$a" >/dev/null
  _ck $? acceptance-took-a-delta-detached-from-its-acceptance
  ! queue_promotion_accepted "$(printf 'CONTRIBUTOR\tpromotion-accepted: %s\nOWNER\tpromotion-delta: Labels renumber only.' "$a")" "$a" >/dev/null
  _ck $? acceptance-took-an-outside-authors-acceptance-line
  ! queue_promotion_accepted "$(_acc OWNER "$a" 'Labels moved. Code too.')" "$a" >/dev/null; _ck $? acceptance-took-two-sentences
  # #2103: the reading pre-stated at enqueue counts for the last trusted queue-head only, at that head.
  _pre() { printf '%s\tqueue-head: %s\n%s\tpromotion-prestated: %s\n%s\tpromotion-stated-by: nvn, 2026-12-13T00:00:00Z\n' "$1" "$2" "$1" "$3" "$1"; }
  [ "$(queue_promotion_prestated "$(_pre OWNER "$a" 'Labels renumber only.')" "$a")" = 'Labels renumber only.'$'\n''nvn, 2026-12-13T00:00:00Z' ]
  _ck $? prestated-missed-a-trusted-sentence
  ! queue_promotion_prestated "$(_pre OWNER "$a" 'Labels renumber only.'; printf 'OWNER\tqueue-head: %s\n' "$b")" "$a" >/dev/null &&
    ! queue_promotion_prestated "$(_pre OWNER "$a" 'Labels renumber only.'; printf 'OWNER\tqueue-head: %s\n' "$b")" "$b" >/dev/null &&
    ! queue_promotion_prestated "$(_pre OWNER "$a" 'Labels renumber only.'; printf 'OWNER\tqueue-head: %s\n' "$a")" "$a" >/dev/null
  _ck $? prestated-survived-a-re-enqueue
  ! queue_promotion_prestated "$(_pre CONTRIBUTOR "$a" 'Labels renumber only.')" "$a" >/dev/null &&
    ! queue_promotion_prestated "$(printf 'OWNER\tqueue-head: %s\nCONTRIBUTOR\tpromotion-prestated: Labels renumber only.\n' "$a")" "$a" >/dev/null &&
    ! queue_promotion_prestated "$(printf 'OWNER\tqueue-head: %s\nOWNER\tx\nOWNER\tpromotion-prestated: Labels renumber only.\n' "$a")" "$a" >/dev/null &&
    ! queue_promotion_prestated "$(_pre OWNER "$a" 'Labels moved. Code too.')" "$a" >/dev/null
  _ck $? prestated-took-an-outsider-a-detached-line-or-two-sentences
  # The fill: every marker the queue knows, exactly as this tree's promote.sh writes it, and no other.
  local pps drift="" l qph qpm pd ppm="$PM_DIR" pp QP_PREP QP_V QP_HIST QP_MSG QP_STRAY=0 QM QS QS8 QA QA8 QT pp2 pnow pover pw
  local PRESTATED=""; local -a PRESTATED_S PRESTATED_BY
  pps="$(git -C "$ROOT" show "$qhead:scripts/promote.sh")"
  for l in '# WHY: $OWED — the change whose emission the seed must carry, with its issue.' \
    '# $OWED — read target/promote/delta.txt and delta.diff; a delta that resists one sentence is the' \
    '# VERSION $old -> $new, $OWED: PATCH, MINOR or MAJOR by CHANGELOG.md \"Versioning policy\", and why.' \
    '"- " o " — what this generation carries, and its version class."' \
    'chore(seed): promote $old -> $new — $OWED one line on what the seed now carries' \
    '$OWED: why (the issue whose emission the seed must carry).' ' $OWED: the one sentence."'; do
    printf '%s\n' "$pps" | grep -qF -- "$l" || drift="$drift [$l]"
  done
  [ -z "$drift" ]; _ck $? "promotion-fill-drifted-from-promote.sh:$drift"
  qph="$(printf '%s\n' '# 0.8.2 -> 0.8.3' '# WHY: PROMOTE-OWED — the change whose emission the seed must carry, with its issue.' '#' \
    '# PROMOTE-OWED — read target/promote/delta.txt and delta.diff; a delta that resists one sentence is the' '# signal to STOP.' \
    '# VERSION 0.8.2 -> 0.8.3, PROMOTE-OWED: PATCH, MINOR or MAJOR by CHANGELOG.md "Versioning policy", and why.')"
  qpm="$(printf '%s\n' 'chore(seed): promote 0.8.2 -> 0.8.3 — PROMOTE-OWED one line on what the seed now carries' '' \
    'PROMOTE-OWED: why (the issue whose emission the seed must carry).' '' \
    'Seed->Stage1 delta, normalized: 3 hunks, 4 added, 4 removed. PROMOTE-OWED: the one sentence.')"
  pd="$pt/fill"; mkdir -p "$pd/seed" "$pd/target/promote"
  printf '%s\n' "$qph" > "$pd/seed/HISTORY.md"; printf '%s\n' "$qpm" > "$pd/target/promote/COMMIT_MSG"
  printf '%s\n' '## 0.8.3 — 2026-12-11' '' '- PROMOTE-OWED — what this generation carries, and its version class.' > "$pd/CHANGELOG.md"
  queue_promotion_fill "$pd" 0.8.2 0.8.3 "$a" '#7 (#2000)' '#7'
  ! grep -rq PROMOTE-OWED "$pd" && grep -q '^# VERSION 0.8.2 -> 0.8.3, PATCH: ' "$pd/seed/HISTORY.md" &&
    grep -q '^# WHY: the emission of #7 (#2000), ' "$pd/seed/HISTORY.md" &&
    grep -qx 'chore(seed): promote 0.8.2 -> 0.8.3 — the emission of #7' "$pd/target/promote/COMMIT_MSG" &&
    grep -q 'promotion-delta:' "$pd/target/promote/COMMIT_MSG" && grep -q PATCH "$pd/CHANGELOG.md"
  _ck $? promotion-fill-left-a-known-marker-or-took-another-class
  printf '%s\n' '# PROMOTE-OWED — a judgement the queue does not know.' >> "$pd/seed/HISTORY.md"
  queue_promotion_fill "$pd" 0.8.2 0.8.3 "$a" '#7 (#2000)' '#7'
  grep -qx '# PROMOTE-OWED — a judgement the queue does not know.' "$pd/seed/HISTORY.md"; _ck $? promotion-fill-erased-a-marker-it-does-not-know
  # The promotion's shape: one commit on the gated object, seed/alatyr within the atomic set.
  ( set -e; git switch -q --detach gated; mkdir -p seed; printf 'current-seed-version: 0.8.2\n' > seed/VERSION
    printf 'seed0\n' > seed/alatyr; git add seed; git commit -q -m 'chore: the gated object' -m body; git tag pgated
    printf 'seed1\n' > seed/alatyr; printf 'current-seed-version: 0.8.3\n' > seed/VERSION; git commit -q -am promote -m body; git tag pgood
    printf 'x\n' > stray; git add stray; git commit -q --amend -m promote -m body; git tag pstray
    git switch -q --detach pgated; printf 'x\n' >> CHANGELOG.md; git add CHANGELOG.md; git commit -q -m promote -m body; git tag pnoseed
    git switch -q --detach pgood; printf 'seed2\n' > seed/alatyr; git commit -q -am promote -m body; git tag ptwo
    git switch -q --detach gated ) >/dev/null 2>&1
  queue_promotion_shape_ok "$(git rev-parse pgated)" "$(git rev-parse pgood)"; _ck $? promotion-shape-refused-a-promotion
  ! queue_promotion_shape_ok "$(git rev-parse pgated)" "$(git rev-parse pstray)"; _ck $? promotion-shape-took-a-path-outside-the-atomic-set
  ! queue_promotion_shape_ok "$(git rev-parse pgated)" "$(git rev-parse pnoseed)"; _ck $? promotion-shape-took-a-commit-without-the-seed
  ! queue_promotion_shape_ok "$(git rev-parse pgated)" "$(git rev-parse ptwo)"; _ck $? promotion-shape-took-a-commit-not-on-the-gated-object
  # queue_promote against a stubbed promote.sh and gate: green is HELD (labelled, commented, nothing
  # pushed); a red promotion gate, a failed prepare and a marker the queue cannot fill go to the
  # integrator (`queue` off, `reseed-owed` on), never red, and the last two are never gated.
  QP_PREP=0 QP_V=g QP_HIST="$qph" QP_MSG="$qpm"; eval "$qprom_def"; eval "$qsprom_def"
  queue_promotion_prepare_run() { # new worktree gated log
    echo prepare >> "$pt/qc"; [ "$QP_PREP" = 0 ] || { echo "promote: no convergence — planted" > "$4"; return 2; }
    git worktree add -q --detach "$2" "$3" && mkdir -p "$2/target/promote" && printf 'seed1\n' > "$2/seed/alatyr" &&
      printf 'current-seed-version: %s\n' "$1" > "$2/seed/VERSION" && printf '%s\n' "$QP_HIST" > "$2/seed/HISTORY.md" &&
      printf '%s\n' "$QP_MSG" > "$2/target/promote/COMMIT_MSG" && echo 'seed -> Stage1 delta: 3 hunks' > "$2/target/promote/delta.txt" &&
      : > "$2/target/promote/delta.diff" && echo "promote: PREPARED" > "$4"
  }
  queue_promotion_commit_run() { # worktree log — refuses, as promote.sh commit does, while a marker is left
    ! grep -q PROMOTE-OWED "$1/seed/HISTORY.md" "$1/target/promote/COMMIT_MSG" || { echo "promote: still PROMOTE-OWED" >> "$2"; return 2; }
    [ "$QP_STRAY" = 1 ] && echo x > "$1/stray"
    git -C "$1" add seed && { [ "$QP_STRAY" != 1 ] || git -C "$1" add stray; } && git -C "$1" commit -q -F "$1/target/promote/COMMIT_MSG"
  }
  queue_promotion_gate() { echo "gate:$1" >> "$pt/qc"; PM_V="$QP_V"; PM_LOG="$pt/pgate.log"; PM_MACHINE=omen; PM_URL=""; }
  comment() { echo "comment:$1" >> "$pt/qc"; printf '%s\n' "$2" > "$pt/qcb"; }
  relabel() { echo "relabel:$1:+$2:-$3" >> "$pt/qc"; }
  QA=""; QA8=""; QS8=""; pr_comment_lines() { case "$1" in 8) printf '%s\n' "$QA8" ;; *) printf '%s\n' "$QA" ;; esac; }
  pqd="$QDIR"; QDIR="$pt/q"; PM_DIR="$pt/pm"; mkdir -p "$QDIR"
  BUILT="$(git rev-parse pgated)" BUILT_BASE="$pg" BUILT_FOR=7 GATE_LOG="$pt/gate.log"
  HEAD[7]="$a"; LINK[7]="Closes #2000"; BRANCH[7]=lane/x; : > "$pt/qc"; : > "$pt/ql"
  queue_promote 7 >/dev/null 2>&1
  queue_promotion_get && [ "$(git rev-parse "$PM_OBJ^" 2>/dev/null)" = "$BUILT" ] &&
    [ "$(git rev-parse refs/queue/promotion 2>/dev/null)" = "$PM_OBJ" ] && grep -qx "promotion-held: $PM_OBJ" "$pt/qcb" &&
    grep -qx 'relabel:7:+reseed-owed:-' "$pt/qc" && ! grep -q -e ':-queue' -e queue-failed "$pt/qc" &&
    git log -1 --format=%s "$PM_OBJ" | grep -qx 'chore(seed): promote 0.8.2 -> 0.8.3 — the emission of #7' && [ ! -s "$pt/ql" ]
  _ck $? "green-promotion-was-not-held($(tr '\n' ' ' < "$pt/qc"))"
  pp="$PM_OBJ"; rm -rf "$pt/pm-held"; cp -R "$PM_DIR" "$pt/pm-held"
  QP_V=r; queue_promotion_clear; : > "$pt/qc"; queue_promote 7 >/dev/null 2>&1
  ! queue_promotion_get && grep -qx 'relabel:7:+reseed-owed:-queue' "$pt/qc" && ! grep -q queue-failed "$pt/qc" &&
    ! git rev-parse -q --verify refs/queue/promotion >/dev/null; _ck $? "red-promotion-gate-was-held-or-blamed($(tr '\n' ' ' < "$pt/qc"))"
  QP_V=g QP_PREP=1; : > "$pt/qc"; queue_promote 7 >/dev/null 2>&1
  ! queue_promotion_get && grep -qx 'relabel:7:+reseed-owed:-queue' "$pt/qc" && ! grep -q '^gate:' "$pt/qc" &&
    grep -q 'promote.sh prepare 0.8.3` failed' "$pt/qcb"; _ck $? "failed-prepare-was-gated-or-not-handed-over($(tr '\n' ' ' < "$pt/qc"))"
  QP_PREP=0 QP_HIST="$qph"$'\n''# PROMOTE-OWED — a judgement the queue does not know.'; : > "$pt/qc"; queue_promote 7 >/dev/null 2>&1
  ! queue_promotion_get && grep -qx 'relabel:7:+reseed-owed:-queue' "$pt/qc" && ! grep -q '^gate:' "$pt/qc" &&
    grep -q 'promote.sh commit` refused' "$pt/qcb"; _ck $? "unfillable-promotion-was-committed-or-gated($(tr '\n' ' ' < "$pt/qc"))"
  QP_HIST="$qph"; QP_STRAY=1; : > "$pt/qc"; queue_promote 7 >/dev/null 2>&1
  ! queue_promotion_get && grep -qx 'relabel:7:+reseed-owed:-queue' "$pt/qc" && ! grep -q '^gate:' "$pt/qc"
  _ck $? "promotion-outside-the-atomic-set-was-gated($(tr '\n' ' ' < "$pt/qc"))"
  QP_STRAY=0
  # A stack promotes only while main is the object under it; otherwise its member is composed again.
  ( STACK_BASE=B STACK=(s1 s2) STACK_LOGS=(l1 l2) STACK_RUNS=(u1 u2) STACK_FOR=(7 8); f=""
    queue_promote() { f="$f promote:$*@$BUILT/$BUILT_BASE"; }; queue_main_now() { echo "$QM"; }; say() { :; }
    QM=s1; queue_stack_promote 2 8; QM=B; queue_stack_promote 2 8; QM=B; queue_stack_promote 1 7
    [ "$f" = " promote:8@s2/s1 promote:7@s1/B" ] ); _ck $? stack-promotion-not-on-the-object-under-it
  # The hold, tended at the start of a pass: a moved main or a member out of the queue drops it; an
  # acceptance of exactly the held object pushes it through queue_land, with the sentence in the record.
  queue_main_now() { echo "$QM"; }; queue_promotion_pr_state() { case "$1" in 8) echo "$QS8" ;; *) echo "$QS" ;; esac; }
  queue_follow_run() { echo 'xbackend-follow: none'; }; queue_accept() { printf '%s\n' "${PROMOTION_SENTENCE:-}" > "$pt/qacc"; }
  _held() { queue_promotion_clear; cp -R "$pt/pm-held" "$PM_DIR"; git update-ref refs/queue/promotion "$pp"; : > "$pt/qc"; : > "$pt/ql"; }
  queue_pending_clear; QS="OPEN $a queue,reseed-owed" QA=""
  _held; QM="$b"; queue_promotion_tend >/dev/null 2>&1; rc=$?
  [ "$rc" = 1 ] && ! queue_promotion_get && [ ! -s "$pt/ql" ] && grep -qx 'relabel:7:+:-reseed-owed' "$pt/qc"
  _ck $? "held-promotion-survived-a-moved-main(rc=$rc)"
  _held; QM="$pg"; queue_promotion_tend >/dev/null 2>&1; rc=$?
  [ "$rc" = 0 ] && queue_promotion_get && [ ! -s "$pt/ql" ]; _ck $? "unaccepted-promotion-was-pushed-or-dropped(rc=$rc $(cat "$pt/ql"))"
  _held; QA="$(_acc OWNER "$pp" 'Labels renumber only.')"; queue_promotion_tend >/dev/null 2>&1; rc=$?
  [ "$rc" = 0 ] && [ "$(cat "$pt/ql")" = "publish:$pp" ] && ! queue_promotion_get && grep -qx 'relabel:7:+:-reseed-owed' "$pt/qc" &&
    [ "$(cat "$pt/qacc")" = 'Labels renumber only.' ]; _ck $? "accepted-promotion-not-pushed-with-its-reading(rc=$rc $(cat "$pt/ql"))"
  _held; QA=""; QS="OPEN $a reseed-owed"; queue_promotion_tend >/dev/null 2>&1; rc=$?
  [ "$rc" = 1 ] && ! queue_promotion_get && [ ! -s "$pt/ql" ]; _ck $? "held-promotion-survived-a-member-leaving-the-queue(rc=$rc)"
  _held; QS="OPEN $b queue,reseed-owed"; queue_promotion_tend >/dev/null 2>&1; rc=$?
  [ "$rc" = 1 ] && ! queue_promotion_get && [ ! -s "$pt/ql" ]; _ck $? "held-promotion-survived-a-moved-member-head(rc=$rc)"
  # The integrator's command writes what the tend reads, and only for the promotion held for that PR.
  rm -f "$pt/acc"
  ( pr_field() { echo "queue,reseed-owed"; }; pr_comment_lines() { printf 'OWNER\tpromotion-held: %s\n' "$pp"; }
    gh_cmd() { printf '%s\n' "${@: -1}" > "$pt/acc"; }; queue_accept_promotion "7=$pp" "Labels renumber only." ) >/dev/null 2>&1 &&
    [ "$(queue_promotion_accepted "$(awk '{ print "OWNER\t" $0 }' "$pt/acc")" "$pp")" = 'Labels renumber only.' ]
  _ck $? acceptance-command-wrote-what-the-queue-does-not-read
  rm -f "$pt/acc"
  ! ( pr_field() { echo "queue,reseed-owed"; }; pr_comment_lines() { printf 'OWNER\tpromotion-held: %s\n' "$pp"; }
      gh_cmd() { : > "$pt/acc"; }; queue_accept_promotion "7=$b" "Labels renumber only." ) >/dev/null 2>&1 &&
    ! ( pr_field() { echo "queue"; }; pr_comment_lines() { printf 'OWNER\tpromotion-held: %s\n' "$pp"; }
      gh_cmd() { : > "$pt/acc"; }; queue_accept_promotion "7=$pp" "Labels renumber only." ) >/dev/null 2>&1 &&
    ! ( pr_field() { echo "queue,reseed-owed"; }; pr_comment_lines() { printf 'OWNER\tpromotion-held: %s\n' "$pp"; }
      gh_cmd() { : > "$pt/acc"; }; queue_accept_promotion "7=$pp" "Labels moved. Code too." ) >/dev/null 2>&1 && [ ! -e "$pt/acc" ]
  _ck $? acceptance-command-accepted-another-object-or-an-unlabelled-PR
  # #2103: `--enqueue N=SHA --promotion` writes what the queue reads, and refuses a second sentence.
  rm -f "$pt/enq" "$pt/enq2"
  ( pr_field() { echo "$a"; }; gh_cmd() { case "$1 $2" in 'pr comment') printf '%s\n' "${@: -1}" > "$pt/enq" ;; 'api user') echo nvn ;; esac; }
    queue_enqueue "7=$a" --promotion "Labels renumber only." ) >/dev/null 2>&1 &&
    [ "$(queue_promotion_prestated "$(awk '{ print "OWNER\t" $0 }' "$pt/enq")" "$a" | head -n 1)" = 'Labels renumber only.' ] &&
    ! ( pr_field() { echo "$a"; }; gh_cmd() { : > "$pt/enq2"; }; queue_enqueue "7=$a" --promotion "Labels moved. Code too." ) >/dev/null 2>&1 &&
    [ ! -e "$pt/enq2" ]
  _ck $? enqueue-promotion-wrote-what-the-queue-does-not-read-or-took-two-sentences
  # A green promotion whose members all pre-stated the reading is accepted by the pass that gates it:
  # the acceptance --accept-promotion would write is posted, and it lands with no hold.
  queue_promotion_clear; QP_V=g; : > "$pt/qc"; : > "$pt/ql"; rm -f "$pt/qacc"
  BUILT="$(git rev-parse pgated)" BUILT_BASE="$pg" BUILT_FOR=7 GATE_LOG="$pt/gate.log"; HEAD[7]="$a"
  QA="$(_pre OWNER "$a" 'Labels renumber only.')"; queue_promote 7 >/dev/null 2>&1; po="$(sed -n 's/^publish://p' "$pt/ql")"
  [ -n "$po" ] && [ "$(git rev-parse "$po^" 2>/dev/null)" = "$(git rev-parse pgated)" ] && ! queue_promotion_get &&
    grep -qx "promotion-accepted: $po" "$pt/qcb" && grep -qx 'promotion-delta: Labels renumber only.' "$pt/qcb" &&
    [ "$(cat "$pt/qacc" 2>/dev/null)" = 'Labels renumber only.' ] && grep -qx 'relabel:7:+:-reseed-owed' "$pt/qc"
  _ck $? "prestated-green-promotion-was-held-or-landed-without-its-reading($(tr '\n' ' ' < "$pt/qc"))"
  # A stack with one member lacking a sentence is held.
  queue_promotion_clear; : > "$pt/qc"; : > "$pt/ql"
  BUILT="$(git rev-parse pgated)" BUILT_BASE="$pg" BUILT_FOR="7 8"; HEAD[8]="$b"; LINK[8]="Closes #2001"; BRANCH[8]=lane/y
  QA8="$(printf 'OWNER\tqueue-head: %s\n' "$b")"; queue_promote 7 8 >/dev/null 2>&1
  queue_promotion_get && [ "$PM_PRS" = "7 8" ] && [ ! -s "$pt/ql" ] && grep -qx "promotion-held: $PM_OBJ" "$pt/qcb"
  _ck $? "stack-with-a-member-lacking-a-sentence-was-not-held($(tr '\n' ' ' < "$pt/qc"))"
  pp2="$PM_OBJ"; rm -rf "$pt/pm-held2"; cp -R "$PM_DIR" "$pt/pm-held2"
  _held2() { queue_promotion_clear; cp -R "$pt/pm-held2" "$PM_DIR"; git update-ref refs/queue/promotion "$pp2"; : > "$pt/qc"; : > "$pt/ql"; rm -f "$pt/qacc"; }
  pnow="$(declare -f queue_now_s)"; pover="$(declare -f queue_promotion_overdue)"; queue_now_s() { echo "$QT"; }
  QM="$pg" QS="OPEN $a queue,reseed-owed" QS8="OPEN $b queue,reseed-owed"
  # Held, its last member re-enqueued at the same head with --promotion: the next tend lands it.
  _held2; QT="$(( $(cat "$PM_DIR/at") + 60 ))"; QA8="$(_pre OWNER "$b" 'Labels renumber only.')"
  queue_promotion_tend >/dev/null 2>&1; rc=$?
  [ "$rc" = 0 ] && [ "$(cat "$pt/ql")" = "publish:$pp2" ] && ! queue_promotion_get && [ "$(cat "$pt/qacc" 2>/dev/null)" = 'Labels renumber only.' ]
  _ck $? "held-promotion-not-landed-once-every-member-pre-stated(rc=$rc $(cat "$pt/ql"))"
  # Past ALATYR_QUEUE_PROMOTION_HOLD the hold is dropped: its members leave the queue labelled
  # reseed-owed, told how to re-enqueue with --promotion, one log line says so, and the pass goes on (1).
  _expired() { # -> 0 when the tend dropped the [7 8] hold at its limit
    [ "$rc" = 1 ] && ! queue_promotion_get && [ ! -s "$pt/ql" ] && grep -qx 'relabel:7:+reseed-owed:-queue' "$pt/qc" &&
      grep -qx 'relabel:8:+reseed-owed:-queue' "$pt/qc" && grep -qF -- "--enqueue 8=$b --promotion" "$pt/qcb" &&
      [ "$(grep -c 'is dropped: unaccepted for 120 min' "$pt/qlog")" = 1 ]
  }
  QA8="$(printf 'OWNER\tqueue-head: %s\n' "$b")"
  _held2; QT="$(( $(cat "$PM_DIR/at") + 7199 ))"; queue_promotion_tend > "$pt/qlog" 2>&1; rc=$?
  [ "$rc" = 0 ] && queue_promotion_get && [ ! -s "$pt/ql" ] && ! grep -q relabel "$pt/qc"; pw=$?
  _held2; QT="$(( $(cat "$PM_DIR/at") + 7200 ))"; queue_promotion_tend > "$pt/qlog" 2>&1; rc=$?
  [ "$pw" = 0 ] && _expired; _ck $? "held-promotion-outlived-its-limit-or-stopped-the-pass(rc=$rc $(tr '\n' ' ' < "$pt/qc"))"
  # The old behaviour planted back — a hold that never expires — is red on the same row.
  queue_promotion_overdue() { return 1; }
  _held2; QT="$(( $(cat "$PM_DIR/at") + 7200 ))"; queue_promotion_tend > "$pt/qlog" 2>&1; rc=$?
  ! _expired; _ck $? planted-hold-forever-passed-the-limit-row
  eval "$pover"
  # A hold time the queue cannot trust — a word, trailing junk, the future — drops the hold at once and
  # the pass goes on; it never aborts the pass (set -u, arithmetic) or holds until then (#2104 review).
  _bad_at() { # at-text -> 0 when the tend dropped the hold, said why, and returned 1
    _held2; QT="$(( $(cat "$PM_DIR/at") + 60 ))"; printf '%s\n' "$1" > "$PM_DIR/at"
    ( set -u; queue_promotion_tend > "$pt/qlog" 2>&1 ); rc=$?
    [ "$rc" = 1 ] && grep -qx 'relabel:7:+reseed-owed:-queue' "$pt/qc" && grep -qx 'relabel:8:+reseed-owed:-queue' "$pt/qc" &&
      grep -q "is not a time the queue can trust" "$pt/qlog"
  }
  _bad_at abc; _ck $? "a-word-for-the-hold-time-aborted-the-pass-or-kept-the-hold(rc=$rc)"
  _bad_at 12x; _ck $? "a-hold-time-with-trailing-junk-aborted-the-pass-or-kept-the-hold(rc=$rc)"
  _held2; _bad_at "$(( $(cat "$PM_DIR/at") + 3600 ))"; _ck $? "a-hold-time-in-the-future-kept-the-hold(rc=$rc)"
  eval "$pnow"; eval "$pover"
  # #2167: the wait record, and its resume. A wait records the object, its base and gate; a wait again at
  # the same head keeps its first time and comments once; the resume promotes the recorded object only
  # while main is that base and the member is at its recorded head, and otherwise asks for a gate again.
  rm -f "$pt/rws"
  ( RW_DIR="$pt/rw"; DRY=0; QUEUE_RESEED_WAIT=7200; _s() { echo "$1" > "$pt/rws"; exit 1; }
    comment() { echo "comment:$1" >> "$pt/rwc"; }; say() { :; }; rm -f "$pt/rwc" "$pt/rwp"
    BUILT="$(git rev-parse pgated)" GATE_LOG="$pt/gate.log" GATE_MACHINE="the GitHub runner" GATE_RUN_URL=u STACK_NOTE=n
    HEAD[7]="$a"; RESEED_OTHERS=9
    queue_reseed_defer "$pg" 7
    d="$(queue_reseed_dir_of 7 "$a")" && [ "$(cat "$d/under")" = "$pg" ] && [ "$(cat "$d/obj")" = "$BUILT" ] && [ -s "$d/gate.log" ] &&
      [ "$(git rev-parse "refs/queue/reseed-wait/$BUILT")" = "$BUILT" ] && [ "$(grep -c . "$pt/rwc")" = 1 ] &&
      [ "$(queue_reseed_age 7)" -lt 5 ] || _s record
    printf '%s\n' "$(( $(date +%s) - 3000 ))" > "$d/at"; queue_reseed_defer "$pg" 7
    w="$(queue_reseed_age 7)"; [ "$w" -ge 3000 ] && [ "$w" -lt 3010 ] && [ "$(grep -c . "$pt/rwc")" = 1 ] || _s again
    queue_promote() { echo "promote:$*@$BUILT/$BUILT_BASE" > "$pt/rwp"; }
    queue_main_now() { echo "$pg"; }; queue_reseed_resume 7 && [ "$(cat "$pt/rwp")" = "promote:7@$BUILT/$pg" ] || _s reuse
    rm -f "$pt/rwp"; queue_main_now() { echo "$b"; }; ! queue_reseed_resume 7 && [ ! -e "$pt/rwp" ] || _s moved-main
    HEAD[7]="$b"; queue_main_now() { echo "$pg"; }; ! queue_reseed_resume 7 && [ ! -e "$pt/rwp" ] || _s moved-head
    HEAD[7]="$a"; queue_reseed_clear 7; ! queue_reseed_dir_of 7 >/dev/null &&
      ! git rev-parse -q --verify "refs/queue/reseed-wait/$BUILT" >/dev/null || _s clear
  ); _ck $? "reseed-wait-record-or-resume-wrong-at-$(cat "$pt/rws" 2>/dev/null)"
  queue_promotion_clear; QDIR="$pqd"; PM_DIR="$ppm"
  unset -f queue_promotion_prepare_run queue_promotion_commit_run queue_promotion_gate comment relabel queue_main_now \
    queue_promotion_pr_state pr_comment_lines _held _held2 _expired _acc _pre _bad_at; unset 'LINK[7]' 'BRANCH[7]' 'HEAD[8]' 'LINK[8]' 'BRANCH[8]'
  unset -f queue_publish queue_accept queue_follow_run _pub; unset 'HEAD[7]' PF_C PF_P PF_R
  QUEUE_LAND_REF="${ALATYR_QUEUE_LAND_REF:-refs/remotes/origin/main}"; PF_DIR="$pfd"; DRY="$pdry"
  BUILT="$pbu" BUILT_BASE="$pbb" BUILT_FOR="$pbf" GATE_LOG="$pgl"
  cd "$here" || return 1
  rm -rf "$pt"
  # ---- #2149: a solo PR on the runner. Each planted defect is one the route must refuse. ----
  local s2 sB sF sM sO sx sl; s2="$(mktemp -d "$ROOT/target/queue-selftest-2149.XXXXXX")" || return 1
  printf 'land-compose: merged=%s base=%s\n\n*** COMPOSED — %s is the merge to gate; nothing was gated ***\n' "$a" "$b" "$a" > "$s2/c-ok"
  [ "$(queue_compose_outcome "$s2/c-ok")" = "composed $a $b" ]; _ck $? compose-outcome-missed-a-composed-merge
  { cat "$s2/c-ok"; printf 'land-compose: merged=%s base=%s\n' "$b" "$b"; } > "$s2/c-two"
  [ "$(queue_compose_outcome "$s2/c-two")" = infra ]; _ck $? compose-outcome-took-two-merges
  grep -v COMPOSED "$s2/c-ok" > "$s2/c-nov"
  [ "$(queue_compose_outcome "$s2/c-nov")" = infra ]; _ck $? compose-outcome-took-a-merge-without-its-verdict
  sed "s/merged=$a/merged=${a:0:12}/" "$s2/c-ok" > "$s2/c-short"
  [ "$(queue_compose_outcome "$s2/c-short")" = infra ]; _ck $? compose-outcome-took-an-abbreviated-merge
  printf '*** LAND REFUSED (PR shape) — planted ***\n' > "$s2/c-shape"
  [ "$(queue_compose_outcome "$s2/c-shape")" = refused ]; _ck $? compose-outcome-missed-a-shape-refusal
  printf '*** LAND REFUSED (head moved) — planted ***\n' > "$s2/c-moved"
  [ "$(queue_compose_outcome "$s2/c-moved")" = moved ]; _ck $? compose-outcome-missed-a-moved-head
  printf '*** LAND REFUSED (pending follow) — planted ***\n' > "$s2/c-follow"
  [ "$(queue_compose_outcome "$s2/c-follow")" = follow ]; _ck $? compose-outcome-blamed-the-PR-for-a-follow-it-could-not-carry
  # A planted repository: base B (manifest A), the PR's head F (a delta A -> B), M = B + F, and O the
  # one-file oracle commit of the artifact manifest on M.
  export GIT_AUTHOR_NAME=st GIT_AUTHOR_EMAIL=st@example.invalid GIT_COMMITTER_NAME=st GIT_COMMITTER_EMAIL=st@example.invalid
  printf 'row a 1\n' > "$s2/mA"; printf 'row a 2\n' > "$s2/mB"; printf 'row a 3\n' > "$s2/mC"
  _q2c() { # parent path file -> a commit on PARENT with PATH holding FILE
    local i="$s2/idx"; rm -f "$i"
    GIT_INDEX_FILE="$i" git read-tree "$1" && GIT_INDEX_FILE="$i" git update-index --add --cacheinfo "100644,$(git hash-object -w "$3"),$2" &&
      git commit-tree "$(GIT_INDEX_FILE="$i" git write-tree)" -p "$1" -m 'test: planted' -m body; rm -f "$i"
  }
  printf 'base_sha256=%s\nresult_sha256=%s\npairs=1\n' "$(queue_sha256 < "$s2/mA")" "$(queue_sha256 < "$s2/mB")" > "$s2/delta"
  mkdir -p "$s2/r" && cd "$s2/r" && git init -q . && mkdir scripts && cp "$s2/mA" scripts/corpus.manifest &&
    printf 'paths=906\nrows=2487\n' > scripts/xbackend_diff.baseline && git add -A &&
    git commit -q -m 'chore: base' -m body && sB="$(git rev-parse HEAD)" && sF="$(_q2c "$sB" scripts/corpus.expected-delta "$s2/delta")" &&
    sM="$(git commit-tree "$sF^{tree}" -p "$sB" -p "$sF" -m 'merge #7: planted' -m 'Closes #2149')" &&
    sO="$(_q2c "$sM" scripts/corpus.manifest "$s2/mB")" ||
    { cd "$here"; echo "queue self-test: cannot build the #2149 fixture repository" >&2; return 1; }
  queue_oracle_commit_ok "$sM" "$sO" "$s2/mB" "$sB" "$sF"; _ck $? oracle-commit-check-refused-the-oracle-of-the-artifact
  queue_oracle_commit_ok "$sM" "$(_q2c "$sB" scripts/corpus.manifest "$s2/mB")" "$s2/mB" "$sB" "$sF"; [ $? = 1 ]
  _ck $? oracle-commit-check-took-a-commit-on-another-parent
  queue_oracle_commit_ok "$sM" "$(_q2c "$sO" other "$s2/mB" | xargs -I{} git commit-tree '{}^{tree}' -p "$sM" -m x)" "$s2/mB" "$sB" "$sF"; [ $? = 1 ]
  _ck $? oracle-commit-check-took-a-commit-changing-a-second-file
  queue_oracle_commit_ok "$sM" "$sO" "$s2/mC" "$sB" "$sF"; [ $? = 1 ]; _ck $? oracle-commit-check-took-a-commit-other-than-the-artifact
  queue_oracle_commit_ok "$sM" "$(_q2c "$sM" scripts/corpus.manifest "$s2/mC")" "$s2/mC" "$sB" "$sF"; [ $? = 1 ]
  _ck $? oracle-commit-check-took-an-artifact-manifest-from-another-object
  queue_oracle_commit_ok "$sM" "$sO" "$s2/mB" "$sB" "$a"; [ $? = 1 ]; _ck $? oracle-commit-check-took-a-merge-of-another-head
  # The landing of the green solo stack, with land.sh --oracle-follow (FO, FRC) and queue_land faked.
  mkdir -p "$s2/stack"; cp "$s2/mB" "$s2/stack/corpus.manifest"
  printf 'gate object: %s  base: %s\ncorpus manifest: match by the declared delta — planted\n*** FULL GATE: GREEN (sweeps RAN) ***\n' "$sM" "$sB" > "$s2/stack/gate.log"
  _sl() { # FO FRC [log] -> rc; $s2/ql holds what happened
    : > "$s2/ql"
    ( FO="$1" FRC="$2"; HEAD[7]="$sF"; QUEUE_STACK_SOLO=1; STACK=("$sM"); STACK_FOR=(7); STACK_BASE="$sB"
      STACK_LOGS=("${3:-$s2/stack/gate.log}"); STACK_RUNS=(u); SV=(g)
      queue_base_land() { echo "base_land:$1:$2" >> "$s2/ql"; [ "$1" = --oracle-follow ] || return 2; echo "  planted"; [ -n "$FO" ] && echo "oracle-follow: commit $FO"; return "$FRC"; }
      queue_land() { echo "land:$*:$BUILT:$QUEUE_ORACLE" >> "$s2/ql"; }
      comment() { echo "comment:$1:$2" >> "$s2/ql"; }; relabel() { echo "relabel:$1:+$2:-$3" >> "$s2/ql"; }
      refused() { :; }; say() { :; }; eval "$qsland_def"
      queue_stack_land 1 7 ) >/dev/null 2>&1
  }
  _sl "$sO" 0; [ $? = 0 ] && [ "$(grep -c . "$s2/ql")" = 2 ] && grep -qx "land:7:$sO:$sO" "$s2/ql" && grep -q "^base_land:--oracle-follow:$sM$" "$s2/ql"
  _ck $? "solo-runner-did-not-land-the-oracle-commit($(tr '\n' ' ' < "$s2/ql"))"
  _sl "$(_q2c "$sB" scripts/corpus.manifest "$s2/mB")" 0; [ $? = 1 ] && ! grep -q '^land:' "$s2/ql" && grep -qx 'relabel:7:+queue-failed:-queue' "$s2/ql"
  _ck $? "solo-runner-landed-a-wrong-oracle-commit($(tr '\n' ' ' < "$s2/ql"))"
  _sl "" 1; [ $? = 1 ] && ! grep -q '^land:' "$s2/ql" && grep -qx 'relabel:7:+queue-failed:-queue' "$s2/ql" &&
    grep -q '^comment:7:\*\*Merge queue: refused after a green gate\*\*' "$s2/ql"
  _ck $? "solo-runner-landed-when-land.sh-refused-the-gate-or-its-manifest($(tr '\n' ' ' < "$s2/ql"))"
  _sl "" 2; [ $? = 1 ] && ! grep -q -e '^land:' -e '^relabel:' "$s2/ql"
  _ck $? "solo-runner-blamed-the-PR-when-land.sh-could-not-run($(tr '\n' ' ' < "$s2/ql"))"
  grep -v 'declared delta' "$s2/stack/gate.log" > "$s2/stack/plain.log"
  _sl "$sO" 0 "$s2/stack/plain.log"; [ $? = 0 ] && [ "$(cat "$s2/ql")" = "land:7:$sM:" ]
  _ck $? "solo-runner-made-an-oracle-for-a-gate-that-realised-no-delta($(tr '\n' ' ' < "$s2/ql"))"
  # The driver in solo mode: a red stack is isolated as any red stack is; RESEED OWED is handed over.
  _sd() { # verdict -> $s2/ql
    : > "$s2/ql"
    ( HEAD[7]="$sF"; QUEUE_STACK_SOLO=1; QDIR="$s2"
      queue_stack_build() { STACK=("$sM"); STACK_FOR=(7); STACK_BASE="$sB"; STACK_LOGS=("$s2/stack/gate.log"); STACK_RUNS=(u); }
      queue_stack_gate() { SV=("$SDV"); }; queue_main_now() { echo "$sB"; }
      queue_land() { echo land >> "$s2/ql"; }; queue_promote() { echo promote >> "$s2/ql"; }
      comment() { echo "comment:$1:$2" >> "$s2/ql"; }; relabel() { echo "relabel:$1:+$2:-$3" >> "$s2/ql"; }
      queue_queued_prs() { printf '%s\n' ${SDQ:-}; }; queue_reseed_waiting() { :; }   # never GitHub here
      queue_stack_defer() { echo "defer:$*" >> "$s2/ql"; }
      refused() { :; }; say() { :; }
      eval "$qfail_def"; eval "$qsfail_def"; eval "$qsprom_def"
      queue_stack_drive 7 ) >/dev/null 2>&1
  }
  SDV=r _sd; grep -qx 'relabel:7:+queue-failed:-queue' "$s2/ql" && grep -q 'alone on the runner (composed by land.sh --compose, #2149)' "$s2/ql" && ! grep -qx land "$s2/ql"
  _ck $? "solo-runner-red-stack-was-not-isolated($(tr '\n' ' ' < "$s2/ql"))"
  SDV=p _sd; [ "$(grep -c '^relabel:' "$s2/ql")" = 1 ] && grep -qx 'relabel:7:+reseed-owed:-queue' "$s2/ql" && ! grep -qx -e promote -e land "$s2/ql"
  _ck $? "solo-runner-RESEED-OWED-was-promoted-or-left-queued($(tr '\n' ' ' < "$s2/ql"))"
  # #2167's wait never applies to a solo stack: with another landable PR queued (8), RESEED OWED is
  # still handed over at once, never deferred (planted: the deferral applied to it).
  SDQ="7 8" SDV=p _sd; grep -qx 'relabel:7:+reseed-owed:-queue' "$s2/ql" && ! grep -q -e '^defer:' -e '^promote$' -e '^land$' "$s2/ql"
  _ck $? "solo-runner-RESEED-OWED-waited-for-other-queued-PRs($(tr '\n' ' ' < "$s2/ql"))"
  ( QUEUE_STACK_SOLO=0; DRY=0; queue_stack_drive() { echo "drive:$*:$QUEUE_STACK_SOLO" > "$s2/ql"; }
    queue_solo_runner 7; [ "$(cat "$s2/ql")" = "drive:7:1" ] && [ "$QUEUE_STACK_SOLO" = 0 ] )
  _ck $? solo-runner-did-not-drive-one-solo-stack-or-left-solo-mode-on
  # The compose: the base's land.sh (a stub here) reports M on origin/main; the checkout must stand at it.
  # S2CASE picks what the stub does: ok composes M and stands at it; stray names M but stays on main;
  # shape refuses the PR.
  cat > "$s2/land-stub" <<'STUB'
#!/bin/sh
case "$S2CASE" in
  ok) git switch -q --detach "$S2M" || exit 9; echo "land-compose: merged=$S2M base=$S2B"; echo '*** COMPOSED — planted ***' ;;
  stray) echo "land-compose: merged=$S2M base=$S2B"; echo '*** COMPOSED — planted ***' ;;
  *) echo '*** LAND REFUSED (PR shape) — planted ***'; exit 1 ;;
esac
STUB
  git init -q --bare "$s2/o.git" && git remote add origin "$s2/o.git" && cp "$s2/land-stub" scripts/land.sh &&
    git add scripts/land.sh && git commit -q -m 'chore: stub' -m body && git push -q origin HEAD:refs/heads/main && git fetch -q origin &&
    sB="$(git rev-parse refs/remotes/origin/main)" && sx="$(_q2c "$sB" scripts/corpus.expected-delta "$s2/delta")" &&
    sM="$(git commit-tree "$sx^{tree}" -p "$sB" -p "$sF" -m 'merge #7: planted')" ||
    { cd "$here"; echo "queue self-test: cannot build the #2149 origin" >&2; return 1; }
  _scs() { # case -> $s2/ql
    : > "$s2/ql"
    ( export S2CASE="$1" S2M="$sM" S2B="$sB"; HEAD[7]="$sF"; QDIR="$s2"; PF_DIR="${2:-$s2/no-pending}"; DRY=0
      comment() { echo "comment:$1:$2" >> "$s2/ql"; }; relabel() { echo "relabel:$1:+$2:-$3" >> "$s2/ql"; }; refused() { :; }; say() { :; }
      queue_solo_compose 7; rc=$?
      echo "rc:$rc base:$COMPOSE_BASE objs:${COMPOSE_OBJS[*]} ref:$QUEUE_LAND_REF" >> "$s2/ql" ) >/dev/null 2>&1
  }
  _scs ok; grep -qx "rc:0 base:$sB objs:$sM ref:$sB" "$s2/ql"
  _ck $? "solo-compose-did-not-take-the-merge-land.sh-composed($(tr '\n' ' ' < "$s2/ql"))"
  _scs stray; grep -qx "rc:2 base: objs: ref:${QUEUE_LAND_REF}" "$s2/ql" && ! grep -q '^relabel:' "$s2/ql"
  _ck $? "solo-compose-gated-a-merge-the-checkout-does-not-stand-at($(tr '\n' ' ' < "$s2/ql"))"
  # A pending follow to carry (the xbackend line +2/+6 of the planted gate on main's parent), and a merge
  # land.sh reports that does not carry it: nothing composed, the record kept.
  printf 'xbackend diff: paths=906 rows=2487 sources=1 hw-defined=8 raw-escape=0 target-na=6 quiet=0 attributed=0 unexplained=0 new-paths=2 new-rows=6\n' > "$s2/pf-gate.log"
  ( PF_DIR="$s2/pf"; DRY=0; queue_pending_record "$(git rev-parse "$sB^")" "$s2/pf-gate.log" 6 )
  _scs ok "$s2/pf"; grep -qx "rc:2 base: objs: ref:${QUEUE_LAND_REF}" "$s2/ql" && [ "$(cat "$s2/pf/gated")" = "$(git rev-parse "$sB^")" ]
  _ck $? "solo-compose-gated-a-merge-that-drops-the-pending-follow($(tr '\n' ' ' < "$s2/ql"))"
  _scs shape; grep -q '^rc:2 ' "$s2/ql" && grep -qx 'relabel:7:+queue-failed:-queue' "$s2/ql" && grep -q 'land.sh 7 --compose' "$s2/ql"
  _ck $? "solo-compose-did-not-send-a-refused-PR-back($(tr '\n' ' ' < "$s2/ql"))"
  cd "$here"; unset -f _q2c _sl _sd _scs; unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
  rm -rf "$s2"
  if [ -n "$bad" ]; then echo "*** queue self-test: FAILED —$bad ***"; return 1; fi
  if [ "$k" -ne "$QUEUE_SELFTEST_EXPECTED" ]; then
    echo "*** queue self-test: ran $k checks, expected exactly $QUEUE_SELFTEST_EXPECTED: a check was lost or added uncounted ***"
    return 1
  fi
  echo "ok   queue self-test: $k checks — reviewed-head marker, entry rules, head check, gate verdict,"
  echo "     push arguments, the xbackend baseline commit and its refusal, busy box, the bisection plan,"
  echo "     the bootstrap recovery (#1423), the append-only batch settle (#1390) and the speculative"
  echo "     stacks on the runner: plan, verdict, chain and driver (#1571), and the pending follow carried"
  echo "     by the next merge, on a moved main and in a solo landing too, published only on a fault (#2074), and the promotion a"
  echo "     RESEED OWED gate owes: made, gated, held for --accept-promotion, or handed over (#2074),"
  echo "     accepted with no hold by a reading pre-stated at enqueue, or dropped at the hold limit (#2103),"
  echo "     and a member that changes .github/workflows handed to a hand landing, never jamming the rest (#2115),"
  echo "     and a RESEED OWED member waiting, bounded, while other queued PRs land first (#2167),"
  echo "     and a solo PR on the runner: composed by land.sh, gated alone, its oracle committed from the artifact (#2149)"
}

# ---- GitHub ------------------------------------------------------------------------------------------
gh_cmd() { command -v gh >/dev/null 2>&1 || die "gh is required"; gh "$@"; }
comment() { # pr body
  if [ "$DRY" != 0 ]; then printf -- '--- (dry) comment on #%s:\n%s\n' "$1" "$2"; return 0; fi
  gh_cmd pr comment "$1" -R "$REPO" --body "$2" >/dev/null || say "could not comment on #$1"
}
relabel() { # pr add remove
  [ "$DRY" != 0 ] && return 0
  [ -n "$2" ] && { gh_cmd pr edit "$1" -R "$REPO" --add-label "$2" >/dev/null || say "could not add $2 to #$1"; }
  [ -n "$3" ] && { gh_cmd pr edit "$1" -R "$REPO" --remove-label "$3" >/dev/null 2>&1 || true; }
  return 0
}
pr_field() { gh_cmd pr view "$1" -R "$REPO" --json "$2" --jq "$3"; } # pr json-field jq
## Every comment line of a PR as `<authorAssociation><TAB><line>`, oldest first. Paginated: a marker
## posted after the 100th comment must still count.
pr_comment_lines() { # pr
  gh_cmd api --paginate "repos/$REPO/issues/$1/comments" \
    --jq '.[] | .author_association as $a | .body | split("\n")[] | "\($a)\t\(.)"'
}
pr_marker() { # pr -> reviewed head; non-zero when GitHub could not be read
  local c
  c="$(pr_comment_lines "$1")" || return 2
  queue_marker_head "$c"
}

# ---- one pass ----------------------------------------------------------------------------------------
## One gate per box: two at once share /tmp and the CPU, and each makes the other's scratch wrong.
wait_for_box() {
  local n=0
  while queue_gate_running "$(ps -eo args= 2>/dev/null)"; do
    [ "$n" = 0 ] && say "another full gate is running on this box; waiting"
    n=$((n+1)); [ "$n" -le 180 ] || { say "box still busy after 3 h; ending the pass"; return 1; }
    sleep 60
  done
}

BUILT_FOR=""; BUILT=""; BUILT_BASE=""; GATE_LOG=""
HEAD=(); LINK=(); BRANCH=()   # indexed by PR number

## The BASE's copy of land.sh, run for one thing only: `--settle-append-only <path>...` (#1390).
## The tree is mid-merge and therefore holds the batch's scripts, so the queue takes this script's
## own base revision out of git rather than running what is checked out (`never a batch's`, the Trust
## section above). It lands directly under target/ because land.sh resolves its ROOT to the copy's
## parent's parent, and it is named `land-run-*` so land.sh takes its private-copy path and does not
## re-exec. It removes the copy itself on exit; the rm here covers a run that never got that far.
## Prints land.sh's sentences for the merge message. 0 settled, 1 refused (the merge is untouched),
## 2 could not run.
QUEUE_LAND_REF="${ALATYR_QUEUE_LAND_REF:-refs/remotes/origin/main}"
queue_land_sh() { # path...
  queue_base_land --settle-append-only "$@"
}
## The base's land.sh, run in the tree at hand with these arguments (#1390; #2074's
## `--follow-into-merge`). 0 and 1 are land.sh's answers; anything else is 2, could not run.
queue_base_land() { # land-args...
  local top copy rc
  top="$(git rev-parse --show-toplevel 2>/dev/null)" || return 2
  mkdir -p "$top/target" || return 2
  copy="$top/target/land-run-queue-$$.sh"
  git -C "$ROOT" show "$QUEUE_LAND_REF:scripts/land.sh" > "$copy" 2>/dev/null ||
    { rm -f "$copy"; return 2; }
  env -u GH_TOKEN -u GITHUB_TOKEN bash "$copy" "$@"; rc=$?
  rm -f "$copy"
  case "$rc" in 0|1) return "$rc" ;; *) return 2 ;; esac
}

## Merge one member into the tree the batch is being composed in (#1390). A clean merge commits as it
## always did. A conflict goes to land.sh's append-only settle, and ONLY there: it accepts a path
## whose every hunk has an empty diff3 base section — both sides inserted at one anchor, neither
## deleted nor rewrote a line — and refuses everything else. The queue decides nothing of its own here;
## it asks, and a refusal aborts the merge exactly as before.
## A merge git made then has the registries `merge=union` merges normalized by land.sh (#1438): a union
## brings back a row one side deleted and keeps no order, which turned the batch's gate red for nobody's
## fault. One key with two rows is a conflict like any other: HEAD goes back, and it is refused.
##   0 merged (QUEUE_MERGE_NOTE carries land.sh's sentences when it settled or normalized anything)
##   1 a conflict the settle does not cover — back to the author, or wait for the next pass
##   2 git could not merge, or land.sh could not run — this pass ends
QUEUE_MERGE_NOTE=""
queue_merge_member() { # ref msg
  local ref="$1" msg="$2" un=() p note rc pre
  QUEUE_MERGE_NOTE=""; pre="$(git rev-parse HEAD)" || return 2
  git merge --quiet --no-ff --no-verify -m "$msg" "$ref" >/dev/null 2>&1 && { queue_merge_registries "$pre"; return; }
  while IFS= read -r p; do [ -n "$p" ] && un+=("$p"); done < <(git diff --name-only --diff-filter=U)
  { [ "${#un[@]}" -gt 0 ] && git rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; } || return 2
  note="$(queue_land_sh "${un[@]}" 2>&1)"; rc=$?   # land.sh names the hunk it refused on stderr
  QUEUE_MERGE_NOTE="$note"          # on a refusal, the hunk land.sh refused, for the caller to print
  [ "$rc" = 0 ] || return "$rc"     # 1 refused, 2 could not run: both leave the merge untouched
  git commit --quiet --no-verify -m "$msg

$note" >/dev/null 2>&1 || return 2
  QUEUE_MERGE_NOTE="$note"
  queue_merge_registries "$pre"
}
QUEUE_REGISTRIES='scripts/known-deviations.tsv scripts/container-matrix.deviations.tsv'
queue_merge_registries() { # head-before-the-merge -> 0 (the merge amended when rows moved), else as above, HEAD put back
  local note rc
  # "Already up to date" leaves HEAD at the previous merge, which is not this member's to amend.
  # shellcheck disable=SC2086
  { git rev-parse -q --verify 'HEAD^2' >/dev/null && [ "$(git rev-parse 'HEAD^1')" = "$1" ] && ! git diff --quiet 'HEAD^1...HEAD^2' -- $QUEUE_REGISTRIES; } || return 0
  note="$(queue_base_land --normalize-registries 2>&1)"; rc=$?
  if [ "$rc" = 0 ] && [ -n "$note" ]; then
    git commit --quiet --amend --no-verify -m "$(git log -1 --format=%B)

$note" >/dev/null 2>&1 || rc=2
  fi
  [ -z "$note" ] || QUEUE_MERGE_NOTE="${QUEUE_MERGE_NOTE:+$QUEUE_MERGE_NOTE
}$note"
  [ "$rc" = 0 ] || git reset --quiet --hard "$1"
  return "$rc"
}

## Compose the members onto origin/main one merge at a time, each its reviewed head. Leaves the tree at
## the last merge; COMPOSE_BASE is the base, COMPOSE_OBJS the object after each member, in order.
## 0 composed, 2 not (a fetch, a moved head, a conflict: this pass ends, nothing is labelled).
COMPOSE_BASE=""; COMPOSE_OBJS=()
queue_compose_onto_main() { # PR...
  local base pr msg rc
  COMPOSE_OBJS=()
  git fetch --quiet origin main || return 2
  base="$(git rev-parse refs/remotes/origin/main)"; COMPOSE_BASE="$base"
  git switch --quiet --detach "$base" || return 2
  QUEUE_LAND_REF="$base"     # the base's copy of land.sh settles, never a batch's (#1390)
  for pr in "$@"; do
    git fetch --quiet origin "+refs/pull/$pr/head:refs/remotes/pr/$pr" || return 2
    queue_head_ok "${HEAD[$pr]}" "$(git rev-parse "refs/remotes/pr/$pr")" ||
      { say "#$pr moved after its screen; this pass ends"; return 2; }
    msg="merge #$pr: ${BRANCH[$pr]}"
    [ -n "${LINK[$pr]}" ] && msg="$msg

${LINK[$pr]}"
    queue_merge_member "refs/remotes/pr/$pr" "$msg"; rc=$?
    if [ "$rc" != 0 ]; then
      git merge --abort 2>/dev/null
      say "#$pr no longer composes onto $base (rc $rc); this pass ends"
      [ "$rc" = 1 ] && printf '%s\n' "$QUEUE_MERGE_NOTE" | sed 's/^/  /'
      return 2
    fi
    [ -z "$QUEUE_MERGE_NOTE" ] || say "#$pr composed with a settle by land.sh (#1390, #1438)"
    ## #2074: the first merge, the one on origin/main, carries the previous landing's pending follow; one
    ## it cannot carry is published at once, and the members are composed again on the main that made.
    if [ "${#COMPOSE_OBJS[@]}" = 0 ]; then
      queue_apply_pending; rc=$?
      case "$rc" in
        0) ;;
        3) say "composing $(prs_h "$@") again, on the main the follow commit made"
           queue_compose_onto_main "$@"; return $? ;;
        *) return 2 ;;
      esac
    fi
    COMPOSE_OBJS+=("$(git rev-parse HEAD)")
  done
}

## full.sh on the checkout as it stands, into LOG; full.sh's exit code. No token, no global git or gh
## config: the gated tree's code runs as the queue's user, bounded by the §2 review (## Trust).
queue_full_gate() { # log
  local empty_gh rc; empty_gh="$(mktemp -d "$QDIR/gh-empty.XXXXXX")"
  ( ulimit -c 0
    env -u GH_TOKEN -u GITHUB_TOKEN GIT_CONFIG_GLOBAL=/dev/null GH_CONFIG_DIR="$empty_gh" \
      nix develop -c bash scripts/full.sh --force-sweeps ) > "$1" 2>&1 9>&-
  rc=$?
  rm -rf "$empty_gh"
  return "$rc"
}
queue_try() { # PR... — compose onto origin/main and gate
  [ "$DRY" = screen ] || wait_for_box || return 2   # before the base is read: a long wait would void the lease
  queue_compose_onto_main "$@" || return 2
  local base="$COMPOSE_BASE" pr
  GATE_MACHINE=omen; GATE_RUN_URL=""; STACK_NOTE=""
  BUILT="$(git rev-parse HEAD)"; BUILT_BASE="$base"; BUILT_FOR="$*"
  GATE_LOG="$QDIR/gate-$(date -u +%Y%m%dT%H%M%S)-$(git rev-parse --short HEAD).log"
  if [ "$DRY" = screen ]; then say "(dry=screen) composed $BUILT for $(prs_h "$@"); no gate"; return 0; fi
  say "gating $BUILT (base $base) for $(prs_h "$@"); log $GATE_LOG"
  local rc
  queue_full_gate "$GATE_LOG"; rc=$?
  git diff --exit-code --quiet && git diff --cached --exit-code --quiet &&
    [ "$(git rev-parse HEAD)" = "$BUILT" ] || { say "the tree moved during the gate; this pass ends"; return 2; }
  local key="" v; for pr in "$@"; do key="$key $pr=${HEAD[$pr]}"; done
  queue_gate_verdict "$rc" "$GATE_LOG"; v=$?
  case $v in
    0) queue_strike_clear "$QDIR" "$key"; say "GREEN on $BUILT"; return 0 ;;
    1) queue_strike_clear "$QDIR" "$key"; say "RED (full.sh rc $rc) on $BUILT"; return 1 ;;
    3) queue_strike_clear "$QDIR" "$key"; say "RESEED OWED on $BUILT: not red, a promotion is owed (#2074)"; return 3 ;;
  esac
  if [ "$(queue_strike "$QDIR" "$key")" -ge 2 ]; then
    queue_strike_clear "$QDIR" "$key"
    say "the gate on $BUILT ended with no verdict twice for the same heads; charged to them as red"; return 1
  fi
  say "the gate on $BUILT ended with no verdict (rc $rc); this pass ends, see $GATE_LOG"; return 2
}

gate_line() { grep -m1 '^\*\*\* FULL GATE' "$1" 2>/dev/null || echo '(no verdict line)'; }
## Where a reader finds a gate's log: under target/queue/ on omen, or the runner's run and artifact.
queue_log_where() { # log
  if [ "${GATE_MACHINE:-omen}" = omen ]; then echo "log \`$(basename "$1")\` under \`target/queue/\` on omen"
  else echo "run ${GATE_RUN_URL:-(unknown)}, artifact \`gate-${QUEUE_GATED:-$BUILT}\`"; fi
}

## After a push: one acceptance per PR, labels off, the PR's snapshot ref and branch removed.
queue_accept() { # how object base log PR...
  local how="$1" obj="$2" base="$3" log="$4" pr branch; shift 4
  git fetch --quiet origin main || say "fetch after the push failed; acceptance continues on the pushed object"
  for pr in "$@"; do
    comment "$pr" "**Landed by the merge queue** (\`scripts/queue.sh\`, #1127, $how), no agent session attached.

- reviewed head: \`${HEAD[$pr]}\` (the \`queue-head\` marker; the object gated)
- members: $(prs_h "$@"), composed onto \`$base\`; \`main\` is now \`$obj\`
- gate on ${GATE_MACHINE:-omen}, on that exact object: \`$(gate_line "$log")\` ($(queue_log_where "$log"))
$(git diff --quiet "$obj^" "$obj" -- scripts/xbackend_diff.baseline 2>/dev/null || echo "- xbackend baseline: \`$obj\` moves it by the gate's newly covered and x86_64-fixed paths and rows (#1526), alone, on the gated object (#1383)")
$([ "${QUEUE_FOLLOW_DEFERRED:-0}" = 1 ] && echo "- baselines follow: the IR floors and x86 legacy ceilings this gate moved are pending; the next merge the queue composes carries them, before its gate (#2074)")
$(git log --first-parent --format=%B "$base..$obj" 2>/dev/null | grep -m1 '^Baselines-follow: ' | sed 's/^Baselines-follow: \([0-9a-f]\{12\}\)[0-9a-f]*.*$/- baselines follow: this object carries the follow of `\1` in its first merge commit, gated with it (#2074)/')
$([ -n "${QUEUE_ORACLE:-}" ] && echo "- predicted oracle: \`$QUEUE_ORACLE\` commits the runner's own \`corpus.manifest\` (artifact \`gate-$QUEUE_GATED\`) on the gated merge, made by the base's \`land.sh --oracle-follow\` and checked again by the queue (#2149)")
$([ -n "${PROMOTION_SENTENCE:-}" ] && echo "- seed promotion (#2074): \`$PM_OBJ\` promotes the seed $PM_OLD -> $PM_NEW (PATCH) on the merge \`$PM_GATED\`, which said RESEED OWED; gated with it. The integrator's reading of the normalized seed delta: $PROMOTION_SENTENCE")
- check: \`git merge-base --is-ancestor $obj refs/remotes/origin/main\`
${LINK[$pr]:+- issue: ${LINK[$pr]}}"
    relabel "$pr" "" queue
    relabel "$pr" "" in-progress
    queue_reseed_clear "$pr"   # #2167: a waiting member that landed (green on a later gate) waits no more
    git update-ref -d "refs/remotes/pr/$pr" 2>/dev/null
    branch="${BRANCH[$pr]}"
    if [ "$DRY" = 0 ] && git merge-base --is-ancestor "${HEAD[$pr]}" "$obj" &&
       [ "$(git ls-remote origin "refs/heads/$branch" | cut -f1)" = "${HEAD[$pr]}" ]; then
      git push --quiet --no-verify origin --delete "$branch" || say "could not delete $branch (left in place)"
    fi
  done
}

## #2172: a gate and a promotion take from 20 minutes to hours, and the lease on main says nothing of a
## member's branch: a head pushed meanwhile was landed over at the older object, and the acceptance then
## named the PR landed. So each member's head is read again right before the push. One that moved: nothing
## is pushed, that member leaves the queue as it would at the marker check, and the others stay queued and
## are composed again without it. A head that cannot be read pushes nothing either and blames no one.
queue_heads_now() { # PR... -> `<sha><TAB>refs/pull/N/head` lines
  local pr refs=()
  for pr in "$@"; do refs+=("refs/pull/$pr/head"); done
  git ls-remote origin "${refs[@]}"
}
queue_heads_held() { # PR... -> 0 every head is the reviewed one, 1 not (nothing may be pushed)
  local now pr h moved=0
  now="$(queue_heads_now "$@")" || { say "could not read the heads of $(prs_h "$@") before the push; nothing pushed, this pass ends"; return 1; }
  for pr in "$@"; do
    h="$(printf '%s\n' "$now" | awk -v r="refs/pull/$pr/head" '$2 == r { print $1 }')"
    [ "${#h}" = 40 ] || { say "could not read the head of #$pr before the push; nothing pushed, this pass ends"; return 1; }
  done
  for pr in "$@"; do
    h="$(printf '%s\n' "$now" | awk -v r="refs/pull/$pr/head" '$2 == r { print $1 }')"
    queue_head_ok "${HEAD[$pr]:-}" "$h" && continue
    moved=1
    refused "$pr" push "$h" "dropped: the head moved past the reviewed ${HEAD[$pr]:-none} during the gate"
    comment "$pr" "**Merge queue: dropped before the push.** The head moved from the reviewed \`${HEAD[$pr]:-none}\` to \`$h\` while its gate or promotion ran, so the gated object does not hold this PR's current change and was not pushed (#2172). Review the current head and re-enqueue (\`scripts/queue.sh --enqueue $pr=<reviewed sha>\`)."
    relabel "$pr" "" queue
  done
  [ "$moved" = 0 ] || { say "a member of $(prs_h "$@") moved during the gate; nothing pushed, the others stay queued (#2172)"; return 1; }
}

queue_publish() { # object base -> 0 pushed, 1 not
  if [ "$DRY" != 0 ]; then say "(dry) would push $1 over $2"; return 0; fi
  # shellcheck disable=SC2046
  git push --quiet $(queue_push_args "$1" "$2") || { say "push rejected: main moved after $2; the PRs stay queued"; return 1; }
  say "LANDED $1"
}

## The batch's xbackend baseline commit (#1383): land.sh PHASE 6c, run from the BASE's copy of
## land.sh (the checkout moves to the base first; the batch's own scripts never run outside the gate),
## on the gated object, from the gate's own log. Prints land.sh's report; 2 when it could not start.
queue_follow_run() { # PR...
  git switch --quiet --detach "$BUILT_BASE" || return 2
  env -u GH_TOKEN -u GITHUB_TOKEN bash scripts/land.sh --xbackend-follow "$BUILT" "$GATE_LOG" "$@" 2>&1 9>&-
  return 0
}
## The queue's own check of the commit land.sh made, independent of land.sh's: its ONE parent is the
## gated object, the baseline is the only file it changes, and its paths=/rows= move by exactly what the
## gate's own `xbackend diff:` line holds outside the ratchet: new-paths+x86fix-paths and
## new-rows+x86fix-rows (#1526; a line from before #1526 has no x86fix pair and reads it as 0). Same
## refusals as land.sh's xb_follow_commit_check, so a base whose land.sh lost one still cannot publish
## a wrong object.
queue_follow_gate_move() { # gate-log -> "paths rows" the baseline must move by; 1 unreadable
  local line
  [ "$(grep -c '^xbackend diff: paths=' "$1" 2>/dev/null)" = 1 ] || return 1
  line="$(grep '^xbackend diff: paths=' "$1")"
  printf '%s\n' "$line" | sed -n \
    -e 's/^xbackend diff: paths=[0-9][0-9]* .* new-paths=\([0-9][0-9]*\) new-rows=\([0-9][0-9]*\) x86fix-paths=\([0-9][0-9]*\) x86fix-rows=\([0-9][0-9]*\)$/\1 \2 \3 \4/p' \
    -e 's/^xbackend diff: paths=[0-9][0-9]* .* new-paths=\([0-9][0-9]*\) new-rows=\([0-9][0-9]*\)$/\1 \2 0 0/p' |
    awk 'NR == 1 { print $1 + $3, $2 + $4; f = 1 } END { exit !f }'
}
## The IR floors the gate grew (#1957) and the x86 legacy ceilings that fell (#2044), read from the same
## log independently of land.sh's reader: `<file> <key> <A> <B>` per ir_census.sh GREW line and per
## src/lib/corpus FELL line (`refused` moves by hand, never here). 1 when such a line does not read,
## moves the wrong way, or one key is reported twice.
queue_follow_gate_floors() { # gate-log -> rows; 1 unreadable
  local raw rows
  raw="$(LC_ALL=C grep -E '^ir (src|targets) ratchet: .*GREW|^x86 legacy ratchet: NOTE — (src|lib|corpus) FELL' "$1" 2>/dev/null)"
  rows="$(printf '%s\n' "$raw" | LC_ALL=C awk '
    /^ir src ratchet: NOTE — (src|lib)\/ GREW its builder coverage [0-9]+ -> [0-9]+; raise the floor when landing\.$/ {
      k = $6; sub(/\/$/, "", k); b = $13; sub(/;$/, "", b); print "scripts/ir_census.src.baseline", k, $11, b; next }
    /^ir targets ratchet: (x86_64|aarch64|riscv64|wasm) GREW its IR coverage [0-9]+ -> [0-9]+; raise the floor when landing\.$/ {
      b = $11; sub(/;$/, "", b); print "scripts/ir_census.targets.baseline", $4, $9, b; next }
    /^x86 legacy ratchet: NOTE — (src|lib|corpus) FELL [0-9]+ -> [0-9]+; lower the ceiling when landing\.$/ {
      b = $10; sub(/;$/, "", b); print "scripts/ir_census.x86legacy.baseline", $6, $8, b }')"
  [ "$(printf '%s' "$raw" | grep -c .)" = "$(printf '%s' "$rows" | grep -c .)" ] || return 1
  # A floor only grows, a ceiling only falls (#2044); a row that does neither is not the gate's.
  [ -z "$(printf '%s\n' "$rows" | awk 'NF && ($1 == "scripts/ir_census.x86legacy.baseline" ? $4 + 0 >= $3 + 0 : $4 + 0 <= $3 + 0)')" ] || return 1
  [ -z "$(printf '%s\n' "$rows" | awk 'NF { print $1, $2 }' | sort | uniq -d)" ] || return 1
  [ -z "$rows" ] || printf '%s\n' "$rows"
}
## The queue's own check of land.sh's commit: its ONE parent is the gated object; it changes exactly the
## files the gate moves — the xbackend baseline when its move is not zero, each floor file with a grown
## key (#1957) — and nothing else; the xbackend baseline's paths=/rows= move by exactly the gate's
## figures; and each floor file is the parent's with exactly the grown `<key>=A` lines set to B, every
## other line (each `## …-coverage-ok` ack too) byte for byte.
queue_follow_commit_ok() { # gated commit gate-log -> 0 ok, 1 not
  local want got o fl paths f
  [ "$(git rev-list --parents -n 1 "$2" 2>/dev/null | wc -w | tr -d ' ')" = 2 ] &&
    [ "$(git rev-parse "$2^" 2>/dev/null)" = "$1" ] || return 1
  want="$(queue_follow_gate_move "$3")" || return 1
  fl="$(queue_follow_gate_floors "$3")" || return 1
  paths="$( { [ "$want" != '0 0' ] && echo scripts/xbackend_diff.baseline; printf '%s\n' "$fl" | awk 'NF { print $1 }'; } | sort -u)"
  [ -n "$paths" ] && [ "$(git diff --name-only "$1" "$2" 2>/dev/null | sort)" = "$paths" ] || return 1
  if [ "$want" != '0 0' ]; then
    got="$(for o in "$1" "$2"; do git show "$o:scripts/xbackend_diff.baseline" 2>/dev/null |
             awk -F= '$1 == "paths" { p = $2 } $1 == "rows" { r = $2 } END { print p + 0, r + 0 }'; done |
           awk 'NR == 1 { p = $1; r = $2 } NR == 2 { print $1 - p, $2 - r }')"
    [ -n "$got" ] && [ "$got" = "$want" ] || return 1
  fi
  for f in $(printf '%s\n' "$fl" | awk 'NF { print $1 }' | sort -u); do
    queue_floor_text_ok "$1" "$2" "$f" "$fl" || return 1
  done
}
## Is FILE in TO exactly FROM's FILE with each `<key>=A` row of ROWS (`file key A B`) set to B, every
## other line byte for byte, and every row's `<key>=A` found?
queue_floor_text_ok() { # from to file rows -> 0 ok, 1 not
  local got
  got="$(git show "$1:$3" 2>/dev/null | QF_ROWS="$(printf '%s\n' "$4" | awk -v f="$3" '$1 == f')" awk '
    BEGIN { n = split(ENVIRON["QF_ROWS"], r, "\n")
            for (i = 1; i <= n; i++) if (split(r[i], x, " ") == 4) { a[x[2] "=" x[3]] = x[2] "=" x[4]; want++ } }
    ($0 in a) { print a[$0]; hit++; next }
    { print }
    END { if (hit != want) exit 1 }')" || return 1
  [ "$(printf '%s\n' "$got" | git hash-object --stdin)" = "$(git rev-parse "$2:$3" 2>/dev/null)" ]
}
## Is the xbackend baseline in TO exactly FROM's with its one paths= and one rows= line raised by the
## MOVE `N M`, every other line byte for byte (#2079)?
queue_xb_text_ok() { # from to "N M" -> 0 ok, 1 not
  local got
  got="$(git show "$1:scripts/xbackend_diff.baseline" 2>/dev/null | QX_MOVE="$3" awk -F= '
    BEGIN { split(ENVIRON["QX_MOVE"], v, " "); if (v[1] !~ /^[0-9]+$/ || v[2] !~ /^[0-9]+$/) exit 1 }
    $1 == "paths" && NF == 2 && $2 ~ /^[0-9]+$/ { print "paths=" $2 + v[1]; p++; next }
    $1 == "rows" && NF == 2 && $2 ~ /^[0-9]+$/ { print "rows=" $2 + v[2]; r++; next }
    { print }
    END { if (p != 1 || r != 1) exit 1 }')" || return 1
  [ "$(printf '%s\n' "$got" | git hash-object --stdin)" = "$(git rev-parse "$2:scripts/xbackend_diff.baseline" 2>/dev/null)" ]
}

## ---- the pending follow (#2074, #2079) ----
## A landing publishes no follow commit: the queue pushes the gated object, records the gate's lines
## here, and the NEXT merge it composes onto that object carries the follow inside the merge commit,
## before that merge is gated (land.sh --follow-into-merge; land.sh follow_merge_ok is what the
## provenance walk asks of it). The queue's gate runs on that merge, so no landing uses the floors'
## slack. The xbackend move is deferred too (#2079): a gate whose base is the gated object reads the
## committed line until the carrying merge lands, and then reads it from that merge on origin/main
## (scripts/pending_follow.sh); in between, its red on the lag alone is class `baseline`. Nothing the
## queue publishes besides main is ever read by a gate.
## A follow is NEVER dropped (#2074 review): a ceiling left looser than main measures is a window in
## which a landing regresses by up to the slack and still passes, which #2070 criterion 5 forbids.
## Nor is it a first-parent commit of its own (#2070 criterion 3a): a main that moved past the gated
## object still takes it in the next merge (the lines that apply there, queue_pending_lines_on), and a
## solo landing carries it in land.sh's merge (queue_solo). Only a fault — land.sh refused the carrying
## merge, the queue's check refused it, or land.sh could not run — publishes the old follow commit at
## once (queue_pending_publish) and composes again on the main it made; when even that cannot be
## published, the record is KEPT and the pass ends, so no landing uses the slack. After
## ALATYR_QUEUE_FOLLOW_IDLE seconds (24 h) with nothing queued, a follow that moves the xbackend line
## is published as the old commit too (queue_pending_idle); floors and ceilings alone wait.
PF_DIR="$QDIR/pending-follow"
QUEUE_FOLLOW_IDLE="${ALATYR_QUEUE_FOLLOW_IDLE:-86400}"
PF_GATED=""; PF_PRS=""; PF_AT=""
## Does land.sh's report hold one follow commit that moves something? 0 defer, 1 not. Since #2079 an
## xbackend move is deferred like the floors (the carrying merge moves its line too).
queue_follow_defer() { # land-output
  local v
  v="$(printf '%s\n' "$1" | grep '^xbackend-follow: ')"
  [ "$(printf '%s\n' "$v" | grep -c .)" = 1 ] &&
    printf '%s\n' "$v" | grep -qx 'xbackend-follow: commit [0-9a-f]\{40\} paths+[0-9][0-9]* rows+[0-9][0-9]*\( floors+[1-9][0-9]*\)\{0,1\}' &&
    ! printf '%s\n' "$v" | grep -qx 'xbackend-follow: commit [0-9a-f]\{40\} paths+0 rows+0'
}
## Is a pending follow recorded at AT due for the idle fallback at NOW?
queue_pending_due() { # at now idle-seconds -> 0 due, 1 not
  local v
  for v in "$1" "$2" "$3"; do case "$v" in ''|*[!0-9]*) return 1 ;; esac; done
  [ $(($2 - $1)) -ge "$3" ]
}
queue_pending_lines() { # gate-log -> the lines a follow is computed from (land.sh fm_quote_lines' set)
  LC_ALL=C grep -E '^xbackend diff: paths=|^xbackend x86fix: |^ir src ratchet: |^ir targets (gate|ratchet): |^x86 legacy (gate|ratchet): ' "$1" 2>/dev/null
}
queue_pending_get() { # -> sets PF_GATED PF_PRS PF_AT; 1 none
  PF_GATED=""; PF_PRS=""; PF_AT=""
  [ -s "$PF_DIR/gated" ] && [ -s "$PF_DIR/lines" ] || return 1
  PF_GATED="$(cat "$PF_DIR/gated")"; PF_PRS="$(cat "$PF_DIR/prs" 2>/dev/null)"; PF_AT="$(cat "$PF_DIR/at" 2>/dev/null)"
  [ "${#PF_GATED}" = 40 ] && [ -n "$PF_PRS" ]
}
queue_pending_record() { # gated gate-log PR...
  local g="$1" log="$2"; shift 2
  [ "$DRY" = 0 ] || return 0
  rm -rf "$PF_DIR"; mkdir -p "$PF_DIR" || return 1
  queue_pending_lines "$log" > "$PF_DIR/lines" && printf '%s\n' "$*" > "$PF_DIR/prs" &&
    date +%s > "$PF_DIR/at" && printf '%s\n' "$g" > "$PF_DIR/gated"   # gated last: it marks a whole record
}
queue_pending_clear() { [ "$DRY" = 0 ] || return 0; rm -rf "$PF_DIR"; }
## The queue's own check of land.sh's follow-carrying merge C, made from the merge M it composed: the
## same two parents; it changes exactly the files the pending lines move, each M's file with exactly the
## grown or fallen keys set; the xbackend baseline (#2079), when the lines move it, M's with paths=/rows=
## moved by exactly the gate's new + x86fix figures and every other line byte for byte; and C's message
## is M's with the `Baselines-follow: <gated>` section.
queue_follow_merge_ok() { # composed-merge carrying-merge lines gated -> 0 ok, 1 not
  local m="$1" c="$2" fl f files want p1 mb lf rc xb=scripts/xbackend_diff.baseline
  [ "$(git rev-list --parents -n 1 "$c" 2>/dev/null | cut -d' ' -f2-)" = "$(git rev-list --parents -n 1 "$m" 2>/dev/null | cut -d' ' -f2-)" ] &&
    [ "$(git rev-list --parents -n 1 "$m" 2>/dev/null | wc -w | tr -d ' ')" = 3 ] || return 1
  ## #2074: M sits on the gated object, or on a main that moved past it; then the lines that still apply
  ## there (the queue's own reading, queue_pending_lines_on) are the follow, and no other.
  p1="$(git rev-parse "$m^1")"; lf="$PF_DIR/merge-ok-lines"; mkdir -p "$PF_DIR" || return 1
  queue_pending_lines_on "$4" "$p1" "$3" > "$lf"; rc=$?
  [ "$rc" = 0 ] || { rm -f "$lf"; return 1; }
  want="$(queue_follow_gate_move "$lf")" && fl="$(queue_follow_gate_floors "$lf")" || { rm -f "$lf"; return 1; }
  rm -f "$lf"
  files="$( { [ "$want" != '0 0' ] && echo "$xb"; printf '%s\n' "$fl" | awk 'NF { print $1 }'; } | sort -u)"
  [ -n "$files" ] && [ "$(git diff --name-only "$m" "$c" 2>/dev/null | sort)" = "$files" ] || return 1
  for f in $files; do
    if [ "$(git rev-parse "$m:$f" 2>/dev/null)" != "$(git rev-parse "$p1:$f" 2>/dev/null)" ]; then
      ## #2164: the member moved F too. It composes only when the first parent's F is the merge base's
      ## and M's is the member's; then each moved line is the member's moved by the follow's delta.
      mb="$(git merge-base "$p1" "$m^2" 2>/dev/null)" &&
        [ "$(git rev-parse "$mb:$f" 2>/dev/null)" = "$(git rev-parse "$p1:$f" 2>/dev/null)" ] &&
        [ "$(git rev-parse "$m:$f" 2>/dev/null)" = "$(git rev-parse "$m^2:$f" 2>/dev/null)" ] || return 1
      queue_compose_ok "$p1" "$m" "$c" "$f" "$fl" "$want" || return 1
    elif [ "$f" = "$xb" ]; then queue_xb_text_ok "$m" "$c" "$want" || return 1
    else queue_floor_text_ok "$m" "$c" "$f" "$fl" || return 1; fi
  done
  git log -1 --format=%B "$c" | grep -q "^Baselines-follow: $4 " &&
    [ "$(git log -1 --format=%s "$c")" = "$(git log -1 --format=%s "$m")" ]
}
## A follow composed on a member's move of the same file (#2164), the queue's own reading: in C, FILE is
## M's (the member's) with each moved number V set to V - A + B (the follow's `key A B`, A the first
## parent's; for the xbackend line, paths/rows plus the follow's MOVE), every other line byte for byte,
## and C's message holds one `Baselines-composed:` line for each number the member moved off A.
queue_compose_ok() { # p1 m c file rows "N M" -> 0 ok, 1 not
  local p1="$1" m="$2" c="$3" f="$4" rows k a b v d got msg
  msg="$(git log -1 --format=%B "$c")"
  if [ "$f" = scripts/xbackend_diff.baseline ]; then
    queue_xb_text_ok "$m" "$c" "$6" || return 1
    for k in paths rows; do
      a="$(git show "$p1:$f" | sed -n "s/^$k=//p")"; v="$(git show "$m:$f" | sed -n "s/^$k=//p")"
      [ "$a" = "$v" ] && continue
      if [ "$k" = paths ]; then d="${6% *}"; else d="${6#* }"; fi
      printf '%s\n' "$msg" | grep -qxF "Baselines-composed: $f $k: the member moves $a -> $v and the follow $a -> $((a + d)), so $((v + d)) (#2164)" || return 1
    done
    return 0
  fi
  rows="$(printf '%s\n' "$5" | awk -v f="$f" '$1 == f')"
  got="$(git show "$m:$f" 2>/dev/null)"
  while read -r _ k a b; do
    [ -n "$k" ] || continue
    [ "$(git show "$p1:$f" | grep -c "^$k=")" = 1 ] && git show "$p1:$f" | grep -qx "$k=$a" || return 1
    [ "$(printf '%s\n' "$got" | grep -c "^$k=")" = 1 ] || return 1
    v="$(printf '%s\n' "$got" | sed -n "s/^$k=//p")"
    case "$v" in ''|*[!0-9]*) return 1 ;; esac
    [ $((v - a + b)) -ge 0 ] || return 1
    got="$(printf '%s\n' "$got" | sed "s/^$k=$v\$/$k=$((v - a + b))/")"
    [ "$v" = "$a" ] || printf '%s\n' "$msg" |
      grep -qxF "Baselines-composed: $f $k: the member moves $a -> $v and the follow $a -> $b, so $((v - a + b)) (#2164)" || return 1
  done <<< "$rows"
  [ "$(printf '%s\n' "$got" | git hash-object --stdin)" = "$(git rev-parse "$c:$f" 2>/dev/null)" ]
}
## The pending lines a follow commit on ON applies: all of them when ON is the gated object. On a main
## that moved past it, a GREW/FELL line whose `<key>=A` is no longer in ON's file was set by a later
## commit (a later landing's own follow, measured on an object that contains the gated one, or a
## reviewed change), so it is that commit's and is left out; every other line stays, each key still at
## the gated object's A included. 1 when ON does not contain the gated object (main was rewritten: the
## follow has nothing to apply to). 2 HAND OVER (#2079 review, finding 4): the lines move the xbackend
## line, and a commit after the gated object changed it. That move is relative (paths+N rows+M, no
## `key=A` to find), and the change may be the move itself carried by hand, a re-measurement, or
## another landing's follow; the cases cannot be told apart, so the move is never zeroed nor applied
## twice by guess — the integrator decides.
queue_pending_lines_on() { # gated on lines-file
  local g="$1" on="$2" l row rf rk ra
  [ "$g" = "$on" ] && { cat "$3"; return; }
  git merge-base --is-ancestor "$g" "$on" 2>/dev/null || return 1
  if [ "$(queue_follow_gate_move "$3")" != '0 0' ] &&
     [ "$(git rev-parse "$g:scripts/xbackend_diff.baseline" 2>/dev/null)" != "$(git rev-parse "$on:scripts/xbackend_diff.baseline" 2>/dev/null)" ]; then
    return 2
  fi
  while IFS= read -r l; do
    row="$(printf '%s\n' "$l" > "$PF_DIR/one-line" && queue_follow_gate_floors "$PF_DIR/one-line")"
    if [ -n "$row" ]; then   # `file key A B`: kept only while ON's file still holds key=A
      read -r rf rk ra _ <<< "$row"
      git show "$on:$rf" 2>/dev/null | grep -qxF "$rk=$ra" || continue
    fi
    printf '%s\n' "$l"
  done < "$3"
  rm -f "$PF_DIR/one-line"
}
## Publish the pending follow NOW as the old follow commit (land.sh --baselines-follow, checked by
## queue_follow_commit_ok as any follow commit is) on ON, which is origin/main as the caller read it:
## the gated object, or a main that moved past it. 0 published, or nothing left to move (the record is
## cleared); 1 NOT published — refused, could not run, or the push was rejected: the record is KEPT,
## and the caller ends the pass, so no landing is gated against the looser file.
queue_pending_publish() { # on why
  local on="$1" why="$2" obj rc sb="$BUILT" sbb="$BUILT_BASE" sbf="$BUILT_FOR" sgl="$GATE_LOG"
  queue_pending_get || return 0
  if [ "$DRY" != 0 ]; then say "(dry) would publish the pending follow of $PF_GATED on $on: $why"; return 0; fi
  queue_pending_lines_on "$PF_GATED" "$on" "$PF_DIR/lines" > "$PF_DIR/publish-lines"
  case "$?" in
    0) ;;
    2) say "HAND OVER: the pending follow of $PF_GATED moves the xbackend line, and main $on changed that line after it; the move is relative, so it is neither zeroed nor applied again by guess. The record is KEPT ($PF_DIR) and this pass ends: the integrator publishes it by hand (land.sh --baselines-follow) or removes the record when $on already carries it (#2079)"
       return 1 ;;
    *) say "main $on does not contain the gated $PF_GATED: its follow has no object to apply to; cleared"
       queue_pending_clear; return 0 ;;
  esac
  say "publishing the pending follow of $PF_GATED ($(prs_h $PF_PRS)) as a follow commit on $on: $why (#2074)"
  BUILT="$on"; BUILT_BASE="$on"; BUILT_FOR="$PF_PRS"; GATE_LOG="$PF_DIR/publish-lines"
  obj="$(queue_follow $PF_PRS)"; rc=$?
  BUILT="$sb"; BUILT_BASE="$sbb"; BUILT_FOR="$sbf"; GATE_LOG="$sgl"
  case "$rc" in
    0) ;;
    1) say "the follow commit of $PF_GATED on $on was refused; the pending follow is KEPT and this pass ends — a human looks at $PF_DIR/publish-lines.follow"; return 1 ;;
    *) say "could not run land.sh --baselines-follow on $on; the pending follow is KEPT and this pass ends"; return 1 ;;
  esac
  if [ "$obj" = "$on" ]; then
    say "nothing of the follow of $PF_GATED is left to move on $on: later commits set every file it moves"
    queue_pending_clear; return 0
  fi
  queue_publish "$obj" "$on" || { say "the pending follow of $PF_GATED is KEPT"; return 1; }
  queue_pending_clear
}
## The commit on ON's first-parent chain after GATED that already carries GATED's follow (a merge with
## its `Baselines-follow: <gated>` section: a solo or hand landing carried it); nothing when none does.
queue_pending_carrier() { # gated on
  git log --first-parent --format='%H %P' "$1..$2" 2>/dev/null | while read -r c _; do
    git log -1 --format=%B "$c" | grep -q "^Baselines-follow: $1\\( \\|\$\\)" && { echo "$c"; break; }
  done
}
## Carry the pending follow in the merge just composed at HEAD (the first member's, on origin/main),
## whether that main is the gated object or moved past it (#2074: a hand landing, a promotion, an
## integrator's commit, a solo landing): on a moved main, only the lines that still apply there ride.
## The record is cleared, with nothing to carry, when main already carries it (queue_pending_carrier)
## or no longer contains the gated object. A move of the xbackend line onto a main that changed that
## line after the gated object is HANDED OVER: the record is kept and the pass ends (#2079 review). Only
## when land.sh refuses the carrying merge, the queue's own check refuses it, or land.sh cannot run, is
## the follow published as a commit of its own (queue_pending_publish) — a fault path, never the
## common one. 0 composed (HEAD carries it, or there was none); 3 published: compose again on the new
## main; 2 the pass ends (git failed, a hand over, or the follow could not be published and is kept).
QUEUE_FOLLOW_CARRIED=""; QUEUE_FOLLOW_CARRIED_IN=""
queue_apply_pending() {
  local m p1 out rc c why="" carrier
  QUEUE_FOLLOW_CARRIED=""; QUEUE_FOLLOW_CARRIED_IN=""
  queue_pending_get || return 0
  m="$(git rev-parse HEAD)"; p1="$(git rev-parse "$m^1" 2>/dev/null)"
  if [ "$p1" != "$PF_GATED" ]; then
    if ! git merge-base --is-ancestor "$PF_GATED" "$p1" 2>/dev/null; then
      say "main $p1 does not contain the gated $PF_GATED: its follow has no object to apply to; cleared"
      queue_pending_clear; return 0
    fi
    carrier="$(queue_pending_carrier "$PF_GATED" "$p1")"
    if [ -n "$carrier" ]; then
      say "main already carries the follow of $PF_GATED, in $carrier; the record is cleared"
      queue_pending_clear; return 0
    fi
    queue_pending_lines_on "$PF_GATED" "$p1" "$PF_DIR/lines" > /dev/null
    if [ $? = 2 ]; then
      say "HAND OVER: the pending follow of $PF_GATED moves the xbackend line, and main $p1 changed that line after it; the move is relative, so it is neither zeroed nor applied again by guess. The record is KEPT ($PF_DIR) and this pass ends: the integrator carries it by hand or removes the record when $p1 already carries it (#2079)"
      return 2
    fi
    say "main moved past the gated object to ${p1:0:12}; the merge carries the follow lines that still apply there (#2074)"
  fi
  out="$(queue_base_land --follow-into-merge "$m" "$PF_DIR/lines" "$PF_GATED" $PF_PRS 2>&1)"; rc=$?
  if [ "$rc" = 0 ] && printf '%s\n' "$out" | grep -qx 'follow-merge: none'; then queue_pending_clear; return 0; fi
  # land.sh since #2079 reports the xbackend move too; a base's land.sh from before it, floors only.
  c="$(printf '%s\n' "$out" | sed -n -e 's/^follow-merge: commit \([0-9a-f]\{40\}\) paths+[0-9][0-9]* rows+[0-9][0-9]* floors+[0-9][0-9]*$/\1/p' \
         -e 's/^follow-merge: commit \([0-9a-f]\{40\}\) floors+[1-9][0-9]*$/\1/p')"
  [ "$(printf '%s\n' "$c" | grep -c .)" -le 1 ] || c=""
  if [ "$rc" = 2 ]; then why="land.sh --follow-into-merge could not run on $m"
  elif [ "$rc" != 0 ] || [ -z "$c" ] || ! queue_follow_merge_ok "$m" "$c" "$PF_DIR/lines" "$PF_GATED"; then
    why="the merge $m cannot carry it"
    printf '%s\n' "$out" | grep -E 'REFUSE|follow-merge' | head -n 5 | sed 's/^/  /'
  fi
  if [ -n "$why" ]; then
    queue_pending_publish "$p1" "$why" || return 2
    [ "$DRY" = 0 ] && return 3 || return 0
  fi
  git switch --quiet --detach "$c" || return 2
  QUEUE_FOLLOW_CARRIED="$PF_GATED"; QUEUE_FOLLOW_CARRIED_IN="$c"
  say "the merge $c carries the pending follow of $PF_GATED ($(prs_h $PF_PRS)), before its gate"
}
## The idle fallback: a follow that moves the xbackend line, pending longer than QUEUE_FOLLOW_IDLE with
## nothing queued, is published as the old follow commit on main as it stands (the gated object, or a
## main that moved past it): until a merge carries it, a gate on main reads that line short and is red
## on the lag alone (class `baseline`, scripts/pending_follow.sh). A follow of the floors and ceilings
## alone waits for the next merge however long (#2074): lagging, they are only looser, every queue gate
## applies them first, and a hand landing carries or refuses them (land_pending_follow_check) — so the
## old commit would buy nothing but a first-parent commit of its own.
queue_pending_idle() {
  local carrier
  queue_pending_get || return 0
  queue_pending_due "$PF_AT" "$(date +%s)" "$QUEUE_FOLLOW_IDLE" || return 0
  [ "$(queue_follow_gate_move "$PF_DIR/lines")" != '0 0' ] || return 0
  git fetch --quiet origin main || return 0
  carrier="$(queue_pending_carrier "$PF_GATED" "$(git rev-parse refs/remotes/origin/main)")"
  if [ -n "$carrier" ]; then
    say "main already carries the follow of $PF_GATED, in $carrier; the record is cleared"
    queue_pending_clear; return 0
  fi
  queue_pending_publish "$(git rev-parse refs/remotes/origin/main)" "its xbackend move waited over $((QUEUE_FOLLOW_IDLE / 3600)) h with nothing queued"
  return 0
}
## Prints the object to publish: BUILT (no coverage, or DRY=screen, which gated nothing) or its checked
## baseline commit. 1 = refused: the same inputs would refuse again, so the caller labels the members
## (land.sh's report is in "$GATE_LOG.follow"); 2 = could not run, the pass ends and nothing changes.
queue_follow() { # PR...
  local out obj rc
  [ "$DRY" = screen ] && { echo "$BUILT"; return 0; }
  out="$(queue_follow_run "$@")"; rc=$?
  [ "$rc" = 0 ] || return 2
  printf '%s\n' "$out" > "$GATE_LOG.follow"
  printf '%s\n' "$out" | sed 's/^/  /' >&2
  obj="$(queue_follow_object "$out" "$BUILT")" || return 1
  if [ "$obj" != "$BUILT" ]; then
    queue_follow_commit_ok "$BUILT" "$obj" "$GATE_LOG" ||
      { echo "queue: $obj is not one commit on $BUILT changing exactly the baselines the gate moves (the xbackend line by its new + x86fix figures, each grown IR floor to its figure)" >> "$GATE_LOG.follow"; return 1; }
  fi
  echo "$obj"
}
## A green batch whose baseline commit is refused would be re-gated every pass for the same refusal,
## about six minutes each time and silent. It leaves the queue instead, each member labelled.
queue_follow_failed() { # PR...
  local pr
  for pr in "$@"; do
    refused "$pr" follow "${HEAD[$pr]}" "the xbackend baseline commit on the green $BUILT was refused (#1383)"
    comment "$pr" "**Merge queue: refused after a green gate** on head \`${HEAD[$pr]}\` (\`scripts/queue.sh\`, #1383). Members $(prs_h "$@") were gated green as \`$BUILT\` (\`$(gate_line "$GATE_LOG")\`), but the xbackend baseline commit that must land with it was refused, so nothing was pushed. Its report (\`${GATE_LOG#"$ROOT"/}.follow\` on omen):

\`\`\`
$(tail -n 15 "$GATE_LOG.follow" 2>/dev/null)
\`\`\`

Repair the cause (most often \`scripts/xbackend_diff.baseline\` on main) and re-enqueue."
    relabel "$pr" queue-failed queue
  done
}

queue_land() { # PR... — publish exactly BUILT, or BUILT plus its one-file xbackend baseline commit
  [ "$BUILT_FOR" = "$*" ] || die "internal: asked to land [$*] but built [$BUILT_FOR]"
  local obj rc
  obj="$(queue_follow "$@")"; rc=$?
  case "$rc" in
    0) ;;
    1) say "the xbackend baseline commit on $BUILT was refused (#1383); nothing pushed, the members leave the queue"
       queue_follow_failed "$@"; return 1 ;;
    *) say "could not run land.sh --xbackend-follow on $BUILT; nothing pushed, this pass ends"; return 1 ;;
  esac
  ## #2074: the pending follow is consumed only by an object that carries it. Any other keeps it (the
  ## next compose finds main moved past its gated object and publishes it), and then this landing's own
  ## follow is not deferred either: one record never overwrites another. The carried follow must be THIS
  ## record's (a promotion held across a landing that recorded a newer one carries only the older).
  local carried=1
  if queue_pending_get && ! { [ -n "$QUEUE_FOLLOW_CARRIED_IN" ] && [ "$QUEUE_FOLLOW_CARRIED" = "$PF_GATED" ] &&
       git merge-base --is-ancestor "$QUEUE_FOLLOW_CARRIED_IN" "$BUILT" 2>/dev/null; }; then
    carried=0; say "$BUILT does not carry the pending follow of $PF_GATED; it is kept, and published on the next pass"
  fi
  ## The follow rides in the next merge; the gated object is pushed (#2074), the xbackend move too (#2079).
  QUEUE_FOLLOW_DEFERRED=0
  if [ "$carried" = 1 ] && [ "$obj" != "$BUILT" ] && queue_follow_defer "$(cat "$GATE_LOG.follow" 2>/dev/null)"; then
    QUEUE_FOLLOW_DEFERRED=1; obj="$BUILT"
    say "the follow of $BUILT is pending: it rides in the next merge (#2074, #2079)"
  fi
  [ "$obj" != "$BUILT" ] && say "xbackend baseline commit $obj on the gated $BUILT"
  queue_heads_held "$@" || return 1   # #2172: last, so no more than the push itself follows the read
  queue_publish "$obj" "$BUILT_BASE" || return 1
  [ "$carried" = 1 ] && queue_pending_clear
  [ "$QUEUE_FOLLOW_DEFERRED" = 1 ] && queue_pending_record "$BUILT" "$GATE_LOG" "$@"
  if [ "$QUEUE_STACK_SOLO" = 1 ]; then queue_accept "alone on the runner, composed by land.sh --compose (#2149)" "$obj" "$BUILT_BASE" "$GATE_LOG" "$@"
  else queue_accept "batch" "$obj" "$BUILT_BASE" "$GATE_LOG" "$@"; fi
}

queue_fail() { # PR
  local pr="$1"
  refused "$pr" gate "${HEAD[$pr]}" "red, isolated ($(gate_line "$GATE_LOG"))"
  comment "$pr" "**Merge queue: red** on head \`${HEAD[$pr]}\` (\`scripts/queue.sh\`, #1127).

Gated ${STACK_NOTE:-alone} on \`$BUILT_BASE\` as \`$BUILT\`: \`$(gate_line "$GATE_LOG")\`. $(queue_log_where "$GATE_LOG"); its failing lines:

\`\`\`
$(grep -E 'FAIL|MISMATCH|REFUSED|NOT LANDABLE|error' "$GATE_LOG" 2>/dev/null | tail -n 30)
\`\`\`

The label moved to \`queue-failed\`. Fix, push, and re-enqueue after review."
  relabel "$pr" queue-failed queue
  queue_reseed_clear "$pr"
}

## #2115: a member the queue cannot push leaves the queue for the integrator's hand landing over SSH,
## labelled `needs-hand-land` — never `queue-failed`: nothing about it is red — and the others go on.
queue_hand_land() { # pr why
  local pr="$1"
  refused "$pr" push "${HEAD[$pr]:-}" "needs a hand landing: $2"
  comment "$pr" "**Merge queue: needs a hand landing** on head \`${HEAD[$pr]:-}\` (\`scripts/queue.sh\`, #2115): $2.

The queue pushes over HTTPS with a token that lacks the \`workflow\` scope, so GitHub refuses any \`gate/**\` branch or \`main\` it pushes that changes \`.github/workflows/**\`. Nothing here is red. \`queue\` came off and \`needs-hand-land\` is on: the integrator gates and lands this PR by hand over SSH (alatyr-integrate). The other queued PRs go on without it."
  relabel "$pr" needs-hand-land queue
}
## The pass's up-front check of one screened member (its reviewed head fetched): 0 it stays, 1 it touches
## .github/workflows/** and went to a hand landing, 2 git could not tell (the pass ends).
queue_workflow_screen() { # pr base
  local pr="$1" paths
  paths="$(queue_touches_workflows "$2" "${HEAD[$pr]}")"
  case $? in
    1) return 0 ;;
    0) queue_hand_land "$pr" "it changes \`$(printf '%s' "$paths" | tr '\n' ' ')\`"; return 1 ;;
    *) return 2 ;;
  esac
}

## ---- the runner's side of the stacks (#1571) ----
## Every stack is pushed to gate/queue-<sha>, which runs .github/workflows/gate.yml on exactly that
## object; its verdict is the run's conclusion AND the one `*** FULL GATE` line of its `gate-<sha>`
## artifact (queue_runner_verdict). An omen gate and a runner gate never both claim an object: in this
## mode a batch is gated on the runner only, and a solo PR (oracle, predicted delta) on the runner too,
## as a one-stack round composed by land.sh (#2149, queue_solo_runner), or on omen only, through
## `land.sh N` as before, with ALATYR_QUEUE_SOLO=omen. Trust is the omen
## gate's: the composed tree's own full.sh judges it there, and the composed tree's own gate.yml here,
## both bounded by the §2 review that precedes --enqueue.
QUEUE_RUNNER_WAIT="${ALATYR_QUEUE_RUNNER_WAIT:-240}"   # minutes; the slowest of 30 runs took 146
STACK_BASE=""; STACK=(); STACK_FOR=(); SV=(); STACK_LOGS=(); STACK_RUNS=(); STACK_IDS=(); STACK_DROP=""
queue_stack_build() { # PR...
  local i pairs=()
  STACK=(); STACK_FOR=("$@"); SV=(); STACK_LOGS=(); STACK_RUNS=(); STACK_IDS=()
  if [ "$QUEUE_STACK_SOLO" = 1 ]; then queue_solo_compose "$@" || return 2   # #2149: land.sh composes it
  else queue_compose_onto_main "$@" || return 2; fi
  STACK_BASE="$COMPOSE_BASE"; STACK=("${COMPOSE_OBJS[@]}")
  for i in "${!STACK[@]}"; do pairs+=("${STACK[i]}=${HEAD[${STACK_FOR[i]}]}"); done
  queue_stack_chain_ok "$STACK_BASE" "${pairs[@]}" ||
    { say "the stacks of $(prs_h "$@") are not one chain on $STACK_BASE; this pass ends"; return 2; }
  say "stacks on $STACK_BASE:$(for i in "${!STACK[@]}"; do printf ' S%d=%s(+#%s)' $((i + 1)) "${STACK[i]:0:12}" "${STACK_FOR[i]}"; done)"
}
## Is the round decided? Every stack up to and including the first one that is not green has a verdict;
## or (#2093) the DEEPEST stack is green and no stack below it is red or owes a promotion AT THIS POLL.
## A red still to come below it would have stopped the landing under queue_stack_plan's rule, but the
## green deepest stack gated every member below it whole, so landing it is right whichever verdict comes
## later: the rule is "no red seen by the time the deepest is green", by design. The shallower runs it
## contains are left to finish (queue_stack_keeps), not cancelled.
queue_stack_decided() {
  local v last
  last="${SV[${#STACK[@]} - 1]:-}"
  if [ "${#STACK[@]}" -gt 0 ] && [ "$last" = g ]; then
    for v in ${SV[@]+"${SV[@]}"}; do case "$v" in r|p) last=""; break ;; esac; done
    [ "$last" = g ] && return 0
  fi
  for v in ${SV[@]+"${SV[@]}"}; do
    case "$v" in g) ;; '') return 1 ;; *) return 0 ;; esac
  done
  [ "${#SV[@]}" = "${#STACK[@]}" ]
}
queue_stack_gate() {
  local i obj line st id url dir deadline
  local -a MISS=()   # #2131: per-stack count of gate-<obj> artifact-download misses on a completed run
  SV=(); STACK_LOGS=(); STACK_RUNS=(); STACK_IDS=()
  for i in "${!STACK[@]}"; do SV[i]=""; STACK_LOGS[i]=""; STACK_RUNS[i]=""; STACK_IDS[i]=""; MISS[i]=0; done
  if [ "$DRY" = screen ]; then
    for i in "${!STACK[@]}"; do SV[i]=g; done; say "(dry=screen) no runner gate; every stack counted green"; return 0
  fi
  local err
  for i in "${!STACK[@]}"; do
    obj="${STACK[i]}"
    err="$(git push --quiet --no-verify origin "$obj:refs/heads/gate/queue-$obj" 2>&1)" && continue
    printf '%s\n' "$err" | sed 's/^/  /'
    ## #2115: refused as a workflow change. The stacks below were pushed, so member i+1 added it; it
    ## leaves the queue and the rest is composed again without it, instead of ending the pass.
    if queue_push_workflow_refused "$err"; then
      say "GitHub refused gate/queue-$obj as a workflow change: #${STACK_FOR[i]} goes to a hand landing (#2115)"
      STACK_DROP=$((i + 1)); queue_stack_cleanup; return 4
    fi
    say "could not push gate/queue-$obj; this pass ends"; sleep 15; queue_stack_cleanup; return 2
  done
  say "gating ${#STACK[@]} stack(s) on the runner (gate/queue-<sha>), at most $QUEUE_RUNNER_WAIT min"
  deadline=$(( $(date +%s) + QUEUE_RUNNER_WAIT * 60 ))
  while :; do
    for i in "${!STACK[@]}"; do
      [ -z "${SV[i]}" ] || continue
      obj="${STACK[i]}"
      line="$(gh_cmd run list -R "$REPO" --workflow gate.yml --branch "gate/queue-$obj" --limit 1 \
        --json headSha,status,conclusion,databaseId,url \
        --jq '.[0] | [.headSha, .status, (.conclusion // "" | if . == "" then "none" else . end), (.databaseId | tostring), .url] | @tsv' 2>/dev/null)"
      IFS=$'\t' read -r _ st _ id url <<< "$line"   # every field non-empty: tab is whitespace to read
      STACK_IDS[i]="$id"
      [ "$st" = completed ] || continue
      dir="$QDIR/stack-$obj"; rm -rf "$dir"; mkdir -p "$dir"
      gh_cmd run download "$id" -R "$REPO" -n "gate-$obj" -D "$dir" >/dev/null 2>&1 ||
        { sleep 20; gh_cmd run download "$id" -R "$REPO" -n "gate-$obj" -D "$dir" >/dev/null 2>&1; }
      # #2131: the run is `completed`, but its `gate-<obj>` artifact can lag that status by seconds
      # — both downloads then miss and leave no gate.log. Reading a verdict off a missing log gives
      # `n` (queue_runner_verdict's return 2), which locks this stack to `n` for the round and forces
      # a wasted re-gate. Leave SV[i] UNSET and `continue` instead: the deadline `while :` loop below
      # retries this run next iteration, and reads the verdict once the artifact lands. Bounded by
      # QUEUE_ARTIFACT_RETRIES (5 iterations, ~5 min at the loop's sleep 60) so a run whose artifact
      # is genuinely lost does not hold the queue to the whole QUEUE_RUNNER_WAIT deadline: past the
      # bound it falls through to the `n` it would have given, and re-gates.
      if [ ! -s "$dir/gate.log" ]; then
        MISS[i]=$(( ${MISS[i]:-0} + 1 ))
        if [ "${MISS[i]}" -lt "${QUEUE_ARTIFACT_RETRIES:-5}" ]; then
          say "S$((i + 1)) ${obj:0:12} (+#${STACK_FOR[i]}): completed, gate-$obj artifact not yet downloadable (try ${MISS[i]}) — will retry $url"
          continue
        fi
        say "S$((i + 1)) ${obj:0:12} (+#${STACK_FOR[i]}): gate-$obj artifact still missing after ${MISS[i]} tries — counting no verdict $url"
      fi
      STACK_LOGS[i]="$dir/gate.log"; STACK_RUNS[i]="$url"
      queue_runner_verdict "$obj" "$line" "$dir/gate.log"
      case $? in 0) SV[i]=g ;; 1) SV[i]=r ;; 3) SV[i]=p ;; *) SV[i]=n ;; esac
      # #2151: a red whose class is infra blames no one: i, gated again (queue_stack_infra).
      [ "${SV[i]}" = r ] && queue_red_is_infra "$dir/gate.log" && SV[i]=i
      # A verdict clears the member's stack strike, as any verdict does on omen; one that is not infra
      # clears its infra count too.
      case "${SV[i]}" in g|r|p) queue_strike_clear "$QDIR" "${STACK_FOR[i]}=${HEAD[${STACK_FOR[i]}]} infra" ;; esac
      [ "${SV[i]}" = n ] || queue_strike_clear "$QDIR" "${STACK_FOR[i]}=${HEAD[${STACK_FOR[i]}]} stack"
      say "S$((i + 1)) ${obj:0:12} (+#${STACK_FOR[i]}): ${SV[i]} — $(gate_line "$dir/gate.log") $url"
    done
    queue_stack_decided && break
    [ "$(date +%s)" -lt "$deadline" ] ||
      { say "no verdict within $QUEUE_RUNNER_WAIT min; a stack without one counts as n"; break; }
    sleep 60
  done
  queue_stack_cleanup
}
## The gate branches go once the round is decided; a run no verdict depends on any more is cancelled,
## so it frees its runners for the next round. A shallower run that a green deepest stack contains
## (#2093) is left to finish instead: its cancellation would count against the cancelled-gate share of
## #2070, and it costs the pool no more than the wait for it did.
queue_stack_keeps() { # index -> 0 when the run of stack <index> is left running
  local n="${#STACK[@]}" v
  [ "$n" -gt 0 ] && [ "$1" -lt $((n - 1)) ] && [ "${SV[$((n - 1))]:-}" = g ] || return 1
  for v in ${SV[@]+"${SV[@]}"}; do case "$v" in r|p) return 1 ;; esac; done   # the landing's condition
  return 0
}
queue_stack_cleanup() {
  local i id
  for i in "${!STACK[@]}"; do
    if [ -z "${SV[i]}" ] && ! queue_stack_keeps "$i"; then
      id="${STACK_IDS[i]}"   # unknown when the round ended before the run was first seen
      [ -n "$id" ] || id="$(gh_cmd run list -R "$REPO" --workflow gate.yml --branch "gate/queue-${STACK[i]}" \
        --limit 1 --json databaseId --jq '.[0].databaseId // empty' 2>/dev/null)"
      [ -n "$id" ] && gh_cmd run cancel "$id" -R "$REPO" >/dev/null 2>&1
    fi
    git push --quiet --no-verify origin --delete "gate/queue-${STACK[i]}" >/dev/null 2>&1
  done
  # A stack's artifacts stay 30 days on the runner; its copy here goes after 30 too.
  find "$QDIR" -maxdepth 1 -name 'stack-*' -mtime +30 -exec rm -rf {} + 2>/dev/null
  return 0
}
queue_main_now() { git fetch --quiet origin main && git rev-parse refs/remotes/origin/main; }
## Land stack K: the members it holds, its own object and log, and the base it was composed on.
queue_stack_select() { # K
  BUILT="${STACK[$1 - 1]}"; BUILT_BASE="$STACK_BASE"; GATE_LOG="${STACK_LOGS[$1 - 1]}"
  GATE_MACHINE="the GitHub runner"; GATE_RUN_URL="${STACK_RUNS[$1 - 1]}"
  STACK_NOTE="as stack S$1 of $(prs_h ${STACK_FOR[@]+"${STACK_FOR[@]}"}) on the runner"
  [ "$QUEUE_STACK_SOLO" = 1 ] && STACK_NOTE="alone on the runner (composed by land.sh --compose, #2149)"
  if [ "$1" -gt 1 ]; then
    if [ "${SV[$1 - 2]:-}" = g ]; then STACK_NOTE="$STACK_NOTE, over a green S$(($1 - 1))"
    else STACK_NOTE="$STACK_NOTE, which contains S1..S$(($1 - 1)) (not waited for, #2093)"; fi
  fi
}
queue_stack_land() { # K PR...
  local k="$1"; shift
  [ "$QUEUE_STACK_SOLO" = 1 ] && { queue_solo_runner_land "$k" "$@"; return; }   # #2149
  queue_stack_select "$k"; BUILT_FOR="$*"
  queue_land "$@"
}
queue_stack_fail() { # J PR
  queue_stack_select "$1"
  queue_fail "$2"
}
queue_stack_handland() { # J PR
  queue_hand_land "$2" "GitHub refused the push of its stack S$1 (\`gate/queue-${STACK[$1 - 1]:-?}\`) as a workflow change"
}
queue_stack_stop() { # J PR
  local pr="$2" key
  queue_stack_select "$1"; key="$pr=${HEAD[$pr]} stack"
  if [ "$(queue_strike "$QDIR" "$key")" -ge 2 ]; then
    queue_strike_clear "$QDIR" "$key"
    say "S$1 (+#$pr) ended with no verdict twice at the same head; charged to it as red"
    STACK_NOTE="$STACK_NOTE, twice with no verdict at this head, so charged to it"
    queue_fail "$pr"; return 0
  fi
  say "S$1 (+#$pr) ended with no verdict; this pass ends, everything stays queued"
}
## #2151: stack J is red and its class is infra. The member keeps `queue` and is gated again, at most
## QUEUE_INFRA_REGATES times at this head (counted across passes, cleared by any other verdict). Spent,
## it leaves the queue with a comment naming the class — `queue` off, never `queue-failed`: nothing in
## the PR is to fix — and the integrator re-enqueues it once the runner is healthy.
queue_stack_infra() { # J PR -> 0 gate it again, 1 the bound is spent
  local pr="$2" key n
  queue_stack_select "$1"; key="$pr=${HEAD[$pr]} infra"
  n="$(queue_strike "$QDIR" "$key")"
  if [ "$n" -le "$QUEUE_INFRA_REGATES" ]; then
    say "S$1 (+#$pr) red, class infra: infra, re-gating ($n of $QUEUE_INFRA_REGATES) — $(gate_line "$GATE_LOG")"
    return 0
  fi
  queue_strike_clear "$QDIR" "$key"
  refused "$pr" gate "${HEAD[$pr]}" "infra $n times in a row, left the queue unblamed ($(gate_line "$GATE_LOG"))"
  comment "$pr" "**Merge queue: infra** on head \`${HEAD[$pr]}\` (\`scripts/queue.sh\`, #2151).

Gated ${STACK_NOTE:-alone} on \`$BUILT_BASE\` as \`$BUILT\`: \`$(gate_line "$GATE_LOG")\`, \`*** FULL GATE CLASS: infra ***\`. $(queue_log_where "$GATE_LOG").

The gate's class is **infra**: the runner broke (a fetch, a lost or cancelled part), not this PR, and it did so $n times in a row at this head ($QUEUE_INFRA_REGATES re-gate allowed). Nothing in the PR needs fixing. The \`queue\` label came off (not \`queue-failed\`); the integrator re-enqueues it once the runner is healthy."
  relabel "$pr" "" queue
  return 1
}
## Stack J owes a promotion. It is promoted on S_J only while main is the object under S_J (the base,
## or the prefix just landed whole); after a follow commit or any other move, member J is composed and
## gated again next pass. #2178: PR... are the top members of S_J that owe it (RESEED OWED stacks
## on each other), and the object under them is the stack below the first of them.
queue_stack_under() { # J count -> the object under the top COUNT members of S_J
  local f=$(($1 - $2))
  if [ "$f" -gt 0 ]; then echo "${STACK[$f - 1]}"; else echo "$STACK_BASE"; fi
}
queue_stack_promote() { # J PR...
  local j="$1" under now; shift
  queue_stack_select "$j"; BUILT_FOR="$*"
  if [ "$QUEUE_STACK_SOLO" = 1 ]; then   # #2149: as the omen route's solo RESEED OWED
    queue_promotion_handoff "a solo landing's promotion is the integrator's: the predicted oracle is committed on the gated merge, which a RESEED OWED gate never reaches (#2149)" "" "$@"
    return 0
  fi
  under="$(queue_stack_under "$j" "$#")"
  now="$(queue_main_now)" || { say "could not read main before promoting S$j; this pass ends"; return 0; }
  [ "$now" = "$under" ] ||
    { say "S$j ($(prs_h "$@")) owes a promotion, but main is $now, not the object under it; it is composed again next pass"; return 0; }
  BUILT_BASE="$under"
  queue_promote "$@"
}

## ---- a RESEED OWED member waits for the landable ones (#2167): its records ----
## One directory per waiting object under RW_DIR, named by it: `members` (`PR<TAB>head` per line),
## `under` (the base the object was composed on), `obj`, `gate.log` (a copy of its RESEED OWED gate's),
## `machine`, `url`, `note`, `carried` (the pending follow its first merge carries, as the promotion
## record keeps it) and `at` (when its members first waited at these heads: the wait's bound counts from
## it, across every gate again). A ref keeps the object reachable while it waits.
QUEUE_RESEED_WAIT="${ALATYR_QUEUE_RESEED_WAIT:-7200}"
RW_DIR="$QDIR/reseed-wait"
queue_queued_prs() { gh_cmd pr list -R "$REPO" --label queue --state open --json number --jq '.[].number'; }
queue_reseed_waiting() { # -> `PR<TAB>head` of every waiting member
  local f
  for f in "$RW_DIR"/*/members; do [ -f "$f" ] && cat "$f"; done; return 0
}
queue_reseed_dir_of() { # PR [head] -> the record that holds PR (at head, when given); 1 none
  local f
  for f in "$RW_DIR"/*/members; do
    [ -f "$f" ] || continue
    if [ -n "${2:-}" ]; then grep -qx "$1"$'\t'"$2" "$f" || continue
    else cut -f1 "$f" | grep -qx "$1" || continue; fi
    dirname "$f"; return 0
  done
  return 1
}
## Seconds since the earliest wait of these PRs (at HEAD[pr] when it is known); nothing when none has
## waited, `x` when a record's time is not one the queue can trust (garbled, or more than 300 s ahead).
queue_reseed_age() { # PR...
  local pr d at best="" now; now="$(queue_now_s)"
  for pr in "$@"; do
    d="$(queue_reseed_dir_of "$pr" "${HEAD[$pr]:-}")" || continue
    at="$(cat "$d/at" 2>/dev/null)"
    case "$at" in ''|*[!0-9]*) echo x; return 0 ;; esac
    [ $((10#$at)) -le $((now + 300)) ] || { echo x; return 0; }
    if [ -z "$best" ] || [ $((10#$at)) -lt "$best" ]; then best=$((10#$at)); fi
  done
  [ -z "$best" ] || echo $((now - best))
}
queue_reseed_clear() { # PR... — every record that holds one of them, and its ref
  local pr d
  for pr in "$@"; do
    while d="$(queue_reseed_dir_of "$pr")"; do
      [ "$DRY" = 0 ] || return 0
      git update-ref -d "refs/queue/reseed-wait/$(basename "$d")" 2>/dev/null
      rm -rf "$d"
    done
  done
  return 0
}
## Does the RESEED OWED object for OWED wait? Asks GitHub what is queued now — the PRs enqueued while it
## was gated count, as they did on 2026-12-19, when #2158 and #2160 were enqueued during #2162's gate —
## and counts with the later members AFTER of this round. 0 wait (RESEED_OTHERS names the others), 1
## promote now. A queue GitHub cannot list counts only AFTER: promoting is what the queue did before.
## #2178: a PR whose head contains the head of an owed or waiting member (HEAD[pr] known: a member
## screened this pass) carries that member's change, so it owes the same promotion and is no other.
RESEED_OTHERS=""
queue_reseed_contains() { # head head... -> 0 the first contains one of the others, 1 not or unknown
  local h="$1" x; shift
  [ -n "$h" ] || return 1
  for x in "$@"; do [ -n "$x" ] && git merge-base --is-ancestor "$x" "$h" 2>/dev/null && return 0; done
  return 1
}
queue_reseed_waits() { # AFTER... -- OWED...
  local after=() waiting queued others age n heads o kept=""
  while [ $# -gt 0 ] && [ "$1" != -- ]; do after+=("$1"); shift; done
  [ $# -gt 0 ] && shift
  waiting="$(queue_reseed_waiting | cut -f1 | tr '\n' ' ')"
  heads="$(queue_reseed_waiting | cut -f2 | tr '\n' ' ')"
  for o in "$@"; do heads="$heads ${HEAD[$o]:-}"; done
  queued="$(queue_queued_prs 2>/dev/null)" ||
    { queued=""; say "could not list the queue on GitHub; only this round's later members count as others"; }
  # shellcheck disable=SC2086
  others="$(queue_reseed_others "$*" "$waiting" ${after[@]+"${after[@]}"} $queued)"
  for o in $others; do
    # shellcheck disable=SC2086
    if queue_reseed_contains "${HEAD[$o]:-}" $heads; then
      say "#$o contains the head of a member owing a promotion; it is not landable without it (#2178)"
    else kept="$kept$o"$'\n'; fi
  done
  others="$kept"
  n="$(printf '%s' "$others" | grep -c .)"
  age="$(queue_reseed_age "$@")"
  RESEED_OTHERS="$(printf '%s ' $others | sed 's/ $//')"
  queue_reseed_defers "$age" "$QUEUE_RESEED_WAIT" "$n" && return 0
  if [ "$n" -gt 0 ]; then
    say "RESEED OWED for $(prs_h "$@") has waited ${age}s, past ALATYR_QUEUE_RESEED_WAIT (${QUEUE_RESEED_WAIT}s): it is promoted now, though $(prs_h $RESEED_OTHERS) are queued (#2167)"
  fi
  return 1
}
## Record BUILT (gated RESEED OWED on UNDER, for exactly PR...) as waiting. Its `at` is the earliest wait
## of these PRs at these heads, so a gate again does not restart the bound; the first wait comments.
queue_reseed_defer() { # under PR...
  local under="$1" pr d at first=1 age; shift
  say "RESEED OWED on $BUILT for $(prs_h "$@"): its promotion waits while $(prs_h $RESEED_OTHERS) can land without it (#2167)"
  [ "$DRY" = 0 ] || { say "(dry) would record the wait of $BUILT"; return 0; }
  age="$(queue_reseed_age "$@")"
  case "$age" in '') at="$(queue_now_s)" ;; x) at="$(queue_now_s)"; first=0 ;; *) at=$(( $(queue_now_s) - age )); first=0 ;; esac
  queue_reseed_clear "$@"
  d="$RW_DIR/$BUILT"
  mkdir -p "$d" && cp "$GATE_LOG" "$d/gate.log" 2>/dev/null
  for pr in "$@"; do printf '%s\t%s\n' "$pr" "${HEAD[$pr]}"; done > "$d/members" &&
    printf '%s\n' "$under" > "$d/under" && printf '%s\n' "$BUILT" > "$d/obj" &&
    printf '%s\n' "$GATE_MACHINE" > "$d/machine" && printf '%s\n' "$GATE_RUN_URL" > "$d/url" &&
    printf '%s\n' "$STACK_NOTE" > "$d/note" &&
    printf '%s %s\n' "${QUEUE_FOLLOW_CARRIED:--}" "${QUEUE_FOLLOW_CARRIED_IN:--}" > "$d/carried" &&
    printf '%s\n' "$at" > "$d/at" || { say "could not record the wait of $BUILT; it is composed and gated again"; rm -rf "$d"; return 0; }
  git update-ref "refs/queue/reseed-wait/$BUILT" "$BUILT" 2>/dev/null
  [ "$first" = 1 ] || return 0
  for pr in "$@"; do
    comment "$pr" "**Merge queue: RESEED OWED — the promotion waits for the landable PRs** on head \`${HEAD[$pr]}\` (\`scripts/queue.sh\`, #2167).

Members $(prs_h "$@") were gated ${STACK_NOTE:-alone} as \`$BUILT\` on \`$under\`: \`$(gate_line "$GATE_LOG")\` — green but for the seed (#2043). A promotion holds the queue for hours, so it starts once nothing else landable is queued: $(prs_h $RESEED_OTHERS) go first. This PR stays queued. If main has not moved by then, the promotion is made on this exact object; otherwise it is composed and gated again on the new main first. The wait lasts at most $((QUEUE_RESEED_WAIT / 60)) min (\`ALATYR_QUEUE_RESEED_WAIT\`)."
  done
}
## Stack J owes a promotion for its top members PR... and waits: the object under them is the stack below
## the first of them, or the stacks' base (#2178).
queue_stack_defer() { # J PR...
  local j="$1"; shift
  queue_stack_select "$j"; BUILT_FOR="$*"
  queue_reseed_defer "$(queue_stack_under "$j" "$#")" "$@"
}
## Nothing else landable is queued: promote the waiting PRs, in screen order. The first one's record is
## promoted on its recorded gate when queue_reseed_reuse_ok says that gate still holds (0). Otherwise
## (1) the caller composes every waiting PR onto main as a batch and gates it again, and a RESEED OWED
## there is promoted (or, when a PR was enqueued meanwhile, waits again with its bound kept).
queue_reseed_resume() { # PR... -> 0 promoted on the recorded gate (the pass ends), 1 compose them again
  local d m now members="" screened="" pr prs=()
  for pr in "$@"; do screened="$screened $pr=${HEAD[$pr]}"; done
  if d="$(queue_reseed_dir_of "$1" "${HEAD[$1]}")"; then
    while IFS=$'\t' read -r pr m; do [ -n "$pr" ] && { members="$members $pr=$m"; prs+=("$pr"); }; done < "$d/members"
    now="$(queue_main_now)" || { say "could not read main before resuming the wait of $(prs_h "$@"); this pass ends"; return 0; }
    if queue_reseed_reuse_ok "$now" "$(cat "$d/under")" "$members" "$screened" &&
       [ "$(git rev-parse -q --verify "$(cat "$d/obj")^{commit}" 2>/dev/null)" = "$(cat "$d/obj")" ]; then
      BUILT="$(cat "$d/obj")"; BUILT_BASE="$now"; BUILT_FOR="${prs[*]}"; GATE_LOG="$d/gate.log"
      GATE_MACHINE="$(cat "$d/machine")"; GATE_RUN_URL="$(cat "$d/url")"; STACK_NOTE="$(cat "$d/note")"
      read -r QUEUE_FOLLOW_CARRIED QUEUE_FOLLOW_CARRIED_IN < "$d/carried"
      QUEUE_FOLLOW_CARRIED="${QUEUE_FOLLOW_CARRIED#-}"; QUEUE_FOLLOW_CARRIED_IN="${QUEUE_FOLLOW_CARRIED_IN#-}"
      say "nothing else landable is queued: promoting $BUILT for $(prs_h "${prs[@]}") on its recorded RESEED OWED gate — main is still $now, the exact base it was composed on (#2167)"
      queue_promote "${prs[@]}"
      return 0
    fi
  fi
  say "nothing else landable is queued: $(prs_h "$@") are composed onto main and gated again, main not being the base of their recorded RESEED OWED gate (#2167)"
  return 1
}

## ---- the promotion a RESEED OWED gate owes (#2074) ----
## A RESEED OWED gate is green but for the seed: FIXPOINT found seed != Stage1 and Stage1 == Stage2
## (#2043). The queue makes the promotion AGENTS.md "Reproducibility" describes, with the base's
## scripts/promote.sh (`prepare` on the gated object, a PATCH version), fills what it can of the
## PROMOTE-OWED markers (queue_promotion_fill), commits, and gates merge + promotion as one object on
## the same gate a batch gets (omen's full.sh, or a gate/queue-<sha> run). Green, it is HELD: the
## members are labelled `reseed-owed`, each gets a `promotion-held: <sha>` comment with the delta
## summary, and nothing lands until the integrator reads the normalized seed delta and states it in one
## sentence with `--accept-promotion N=SHA "<sentence>"` — or until the hold limit below (#2103), when
## the sentence was not pre-stated at enqueue. Each pass tends the hold first
## (queue_promotion_tend): accepted, the promotion lands through queue_land (its own follow included);
## dropped when main moved past its base, or a member left the queue or moved its head. Anything the
## queue cannot finish — prepare or commit refused, a promotion gate not green, a solo landing (its
## predicted oracle is published on the merge by land.sh PHASE 6a, which a RESEED OWED gate never
## reaches) — goes to the integrator: `queue` comes off, `reseed-owed` stays, and nothing is red.
## #2103: the hold is off the critical path. A member enqueued with `--promotion "<sentence>."` carries
## the reading pre-stated (queue_promotion_prestated); a green promotion whose members all carry one is
## accepted by the pass that sees it green, each sentence posted as the `promotion-delta:` line
## --accept-promotion would write, and lands at once. Any other hold lasts at most QUEUE_PROMOTION_HOLD
## seconds; then it is dropped: its members leave the queue labelled `reseed-owed`, with a comment on
## how to re-enqueue with --promotion, and the pass goes on to the other queued PRs.
QUEUE_PROMOTION_HOLD="${ALATYR_QUEUE_PROMOTION_HOLD:-7200}"
queue_now_s() { date +%s; }
PM_DIR="$QDIR/promotion"
PM_OBJ=""; PM_BASE=""; PM_GATED=""; PM_OLD=""; PM_NEW=""; PM_LOG=""; PM_PRS=""; PM_AT=""
PM_MACHINE=""; PM_URL=""; PM_CARRIED=""; PM_CARRIED_IN=""; PM_V=""; PROMOTION_SENTENCE=""
queue_promotion_get() { # -> sets PM_* and HEAD/BRANCH/LINK of its members; 1 none
  local pr h b l
  PM_OBJ=""; PM_PRS=""
  [ -s "$PM_DIR/obj" ] && [ -s "$PM_DIR/members" ] || return 1
  PM_OBJ="$(cat "$PM_DIR/obj")"; PM_BASE="$(cat "$PM_DIR/base")"; PM_GATED="$(cat "$PM_DIR/gated")"
  read -r PM_OLD PM_NEW < "$PM_DIR/version"; PM_LOG="$(cat "$PM_DIR/log")"; PM_AT="$(cat "$PM_DIR/at")"
  PM_MACHINE="$(cat "$PM_DIR/machine")"; PM_URL="$(cat "$PM_DIR/url")"
  read -r PM_CARRIED PM_CARRIED_IN < "$PM_DIR/carried"
  while IFS=$'\t' read -r pr h b l; do
    [ -n "$pr" ] || continue
    PM_PRS="${PM_PRS:+$PM_PRS }$pr"; HEAD[$pr]="$h"; BRANCH[$pr]="$b"; LINK[$pr]="$l"
  done < "$PM_DIR/members"
  [ "${#PM_OBJ}" = 40 ] && [ -n "$PM_PRS" ] && [ -n "$PM_BASE" ]
}
queue_promotion_record() { # delta-dir PR... — the hold of PM_OBJ, a promotion of BUILT on BUILT_BASE
  local dd="$1" pr; shift
  [ "$DRY" = 0 ] || return 0
  rm -rf "$PM_DIR"; mkdir -p "$PM_DIR" || return 1
  cp "$dd/delta.txt" "$dd/delta.diff" "$PM_DIR/" 2>/dev/null
  for pr in "$@"; do printf '%s\t%s\t%s\t%s\n' "$pr" "${HEAD[$pr]}" "${BRANCH[$pr]}" "${LINK[$pr]}"; done > "$PM_DIR/members" &&
    printf '%s\n' "$BUILT_BASE" > "$PM_DIR/base" && printf '%s\n' "$BUILT" > "$PM_DIR/gated" &&
    printf '%s %s\n' "$PM_OLD" "$PM_NEW" > "$PM_DIR/version" && printf '%s\n' "$PM_LOG" > "$PM_DIR/log" &&
    printf '%s\n' "$PM_MACHINE" > "$PM_DIR/machine" && printf '%s\n' "$PM_URL" > "$PM_DIR/url" &&
    printf '%s %s\n' "${QUEUE_FOLLOW_CARRIED:--}" "${QUEUE_FOLLOW_CARRIED_IN:--}" > "$PM_DIR/carried" &&
    date +%s > "$PM_DIR/at" && printf '%s\n' "$PM_OBJ" > "$PM_DIR/obj"   # obj last: it marks a whole record
}
queue_promotion_clear() {
  [ "$DRY" = 0 ] || return 0
  rm -rf "$PM_DIR"; git update-ref -d refs/queue/promotion 2>/dev/null; return 0
}
## The base's scripts/promote.sh, as the base's land.sh is run (## Trust): the checkout stands at
## BUILT_BASE, and `prepare` works in its own derived worktree on the gated object. Its build and
## fixpoint run the gated tree's code, so they run as its gate does: no token, no global git or gh config.
queue_promotion_prepare_run() { # new-version worktree gated log
  local empty_gh rc; empty_gh="$(mktemp -d "$QDIR/gh-empty.XXXXXX")"
  git switch --quiet --detach "$BUILT_BASE" || return 2
  ( ulimit -c 0
    env -u GH_TOKEN -u GITHUB_TOKEN GIT_CONFIG_GLOBAL=/dev/null GH_CONFIG_DIR="$empty_gh" \
      nix develop -c bash scripts/promote.sh prepare "$1" --worktree "$2" --base "$3" ) > "$4" 2>&1 9>&-
  rc=$?; rm -rf "$empty_gh"; return "$rc"
}
queue_promotion_commit_run() { # worktree log — the base's promote.sh commit (markers, atomic set, trailer)
  git switch --quiet --detach "$BUILT_BASE" || return 2
  bash scripts/promote.sh commit "$1" >> "$2" 2>&1 9>&-
}
queue_promotion_scrub() { # worktree — the queue's own derived worktree, never anyone else's
  [ -e "$1" ] || return 0
  git worktree remove --force "$1" 2>/dev/null || rm -rf "$1"
  git worktree prune 2>/dev/null; return 0
}
## Gate the promotion OBJ as a batch is gated: omen's full.sh in this checkout, or its own gate/queue-<sha>
## run. Sets PM_V (g green, r red, p RESEED OWED again, n no verdict), PM_LOG, PM_MACHINE, PM_URL.
queue_promotion_gate() { # obj PR...
  local obj="$1" rc; shift
  PM_V=n; PM_LOG=""; PM_MACHINE=omen; PM_URL=""
  if [ "$RUNNER" = github ]; then
    STACK=("$obj"); STACK_FOR=("$1"); queue_stack_gate
    PM_V="${SV[0]:-n}"; PM_LOG="${STACK_LOGS[0]}"; PM_URL="${STACK_RUNS[0]}"; PM_MACHINE="the GitHub runner"
    STACK=(); STACK_FOR=(); SV=(); return 0
  fi
  wait_for_box || return 0
  git switch --quiet --detach "$obj" || return 0
  PM_LOG="$QDIR/gate-$(date -u +%Y%m%dT%H%M%S)-${obj:0:9}-promotion.log"
  say "gating the promotion $obj of $BUILT for $(prs_h "$@"); log $PM_LOG"
  queue_full_gate "$PM_LOG"; rc=$?
  git diff --exit-code --quiet && git diff --cached --exit-code --quiet && [ "$(git rev-parse HEAD)" = "$obj" ] ||
    { say "the tree moved during the promotion's gate"; return 0; }
  queue_gate_verdict "$rc" "$PM_LOG"
  case $? in 0) PM_V=g ;; 1) PM_V=r ;; 3) PM_V=p ;; esac
  return 0
}
## The promotion the queue cannot finish goes to the integrator: `queue` comes off, `reseed-owed` goes
## on, nothing is red (the gate on the merge was green but for the seed).
queue_promotion_handoff() { # why log PR...
  local why="$1" log="$2" pr; shift 2
  say "the promotion of $BUILT for $(prs_h "$@") goes to the integrator: $why"
  for pr in "$@"; do
    refused "$pr" promote "${HEAD[$pr]}" "RESEED OWED; promotion handed to the integrator: $why"
    comment "$pr" "**Merge queue: RESEED OWED — the promotion is the integrator's** on head \`${HEAD[$pr]}\` (\`scripts/queue.sh\`, #2074).

Members $(prs_h "$@") were gated as \`$BUILT\` on \`$BUILT_BASE\`: \`$(gate_line "$GATE_LOG")\` — every stage green but FIXPOINT, whose seed is stale against Stage1 == Stage2 (#2043). This is not red. The queue's own promotion stopped: $why.${log:+ Its log: \`${log#"$ROOT"/}\` on omen.}

\`queue\` came off and \`reseed-owed\` is on: promote on this merge by hand (alatyr-integrate §3, \`scripts/promote.sh\`), or fix the cause and re-enqueue."
    relabel "$pr" reseed-owed queue
  done
}
## A RESEED OWED gate on BUILT (on BUILT_BASE, for exactly PR...): promote, gate, hold. Always 0: the
## pass ends after it, whatever it decided.
queue_promote() { # PR...
  [ "$BUILT_FOR" = "$*" ] || die "internal: asked to promote [$*] but built [$BUILT_FOR]"
  local pr wt plog obj dd
  say "RESEED OWED on $BUILT for $(prs_h "$@"): promoting the seed on it (#2074)"
  if [ "$DRY" != 0 ]; then say "(dry) would run scripts/promote.sh prepare on $BUILT and hold the promotion"; return 0; fi
  queue_reseed_clear "$@"   # #2167: the wait is over; the promotion and its hold take it from here
  for pr in "$@"; do relabel "$pr" reseed-owed ""; done
  PM_OLD="$(git show "$BUILT:seed/VERSION" 2>/dev/null | sed -n 's/^current-seed-version: //p' | head -n 1)"
  PM_NEW="$(queue_promotion_version "$PM_OLD")" ||
    { queue_promotion_handoff "the seed version '$PM_OLD' of $BUILT is not MAJOR.MINOR.PATCH" "" "$@"; return 0; }
  wt="$QDIR/promote-$PM_NEW"; plog="$QDIR/promote-${BUILT:0:12}.log"; dd="$QDIR/promote-delta"
  queue_promotion_scrub "$wt"; rm -rf "$dd"
  say "scripts/promote.sh prepare $PM_NEW on $BUILT in $wt; log $plog"
  if ! queue_promotion_prepare_run "$PM_NEW" "$wt" "$BUILT" "$plog"; then
    queue_promotion_handoff "\`scripts/promote.sh prepare $PM_NEW\` failed: $(tail -n 1 "$plog" 2>/dev/null)" "$plog" "$@"
    queue_promotion_scrub "$wt"; return 0
  fi
  queue_promotion_fill "$wt" "$PM_OLD" "$PM_NEW" "$BUILT" \
    "$(for pr in "$@"; do printf '#%s%s, ' "$pr" "${LINK[$pr]:+ (#${LINK[$pr]##*#})}"; done | sed 's/, $//')" "$(prs_h "$@")"
  if ! queue_promotion_commit_run "$wt" "$plog"; then
    queue_promotion_handoff "\`scripts/promote.sh commit\` refused: $(tail -n 1 "$plog" 2>/dev/null)" "$plog" "$@"
    queue_promotion_scrub "$wt"; return 0
  fi
  obj="$(git -C "$wt" rev-parse HEAD 2>/dev/null)"
  mkdir -p "$dd" && cp "$wt/target/promote/delta.txt" "$wt/target/promote/delta.diff" "$dd/" 2>/dev/null
  queue_promotion_scrub "$wt"
  if ! queue_promotion_shape_ok "$BUILT" "$obj"; then
    queue_promotion_handoff "the promotion $obj is not one commit on $BUILT changing seed/alatyr within the atomic set" "$plog" "$@"
    return 0
  fi
  git update-ref refs/queue/promotion "$obj"   # the held object stays reachable until it lands or drops
  PM_OBJ="$obj"
  queue_promotion_gate "$obj" "$@"
  if [ "$PM_V" != g ]; then
    queue_promotion_handoff "the gate on the promotion $obj is not green: \`$(gate_line "$PM_LOG")\`" "$PM_LOG" "$@"
    git update-ref -d refs/queue/promotion 2>/dev/null; return 0
  fi
  queue_promotion_record "$dd" "$@" || { say "could not record the hold of $obj; this pass ends"; return 0; }
  if queue_promotion_prestatements "$@"; then   # #2103: accepted by this pass, no hold
    queue_promotion_accept_prestated "$@"
    queue_promotion_get && queue_promotion_land "$PRESTATED"
    return 0
  fi
  say "HELD the promotion $obj ($PM_OLD -> $PM_NEW) of $(prs_h "$@") for --accept-promotion"
  for pr in "$@"; do
    comment "$pr" "**Merge queue: seed promotion held for the integrator** (\`scripts/queue.sh\`, #2074).

Members $(prs_h "$@") were gated as \`$BUILT\` on \`$BUILT_BASE\`: \`$(gate_line "$GATE_LOG")\` — green but for the seed (#2043). The queue promoted the seed $PM_OLD -> $PM_NEW (PATCH) on it with \`scripts/promote.sh\` as \`$obj\`, and gated that object on $PM_MACHINE: \`$(gate_line "$PM_LOG")\`${PM_URL:+ ($PM_URL)}. Nothing is pushed until the normalized seed->Stage1 delta is read and stated in one sentence (AGENTS.md, Reproducibility):

\`scripts/queue.sh --accept-promotion $pr=$obj \"<one sentence>.\"\`

Unaccepted, the hold is dropped after $(queue_promotion_hold_h) (#2103); re-enqueuing the same head with \`--promotion \"<one sentence>.\"\` also accepts it.

The summary (\`delta.txt\`; \`delta.diff\` is under \`target/queue/promotion/\` on omen):

\`\`\`
$(head -n 24 "$PM_DIR/delta.txt" 2>/dev/null)
\`\`\`

promotion-held: $obj"
  done
  return 0
}
## Drop the hold: `reseed-owed` off every member, the record and its ref gone. A member still labelled
## `queue` is composed and gated again by this pass or the next.
queue_promotion_drop() { # why
  local pr
  say "the held promotion $PM_OBJ of $(prs_h $PM_PRS) is dropped: $1"
  for pr in $PM_PRS; do
    comment "$pr" "**Merge queue: held promotion dropped** (\`$PM_OBJ\`, #2074): $1. A member still labelled \`queue\` is composed and gated again."
    relabel "$pr" "" reseed-owed
  done
  queue_promotion_clear
}
## #2103: does every member carry a pre-stated reading for its reviewed head? 0 yes, and PRESTATED is
## the reading the landing quotes (each distinct sentence once), PRESTATED_S[pr] and PRESTATED_BY[pr]
## each member's; 1 a member carries none; 2 GitHub could not be read.
PRESTATED=""; PRESTATED_S=(); PRESTATED_BY=()
queue_promotion_prestatements() { # PR...
  local pr lines out
  PRESTATED=""; PRESTATED_S=(); PRESTATED_BY=()
  for pr in "$@"; do
    lines="$(pr_comment_lines "$pr")" || return 2
    out="$(queue_promotion_prestated "$lines" "${HEAD[$pr]}")" || return 1
    PRESTATED_S[$pr]="$(printf '%s\n' "$out" | head -n 1)"
    PRESTATED_BY[$pr]="$(printf '%s\n' "$out" | sed -n 2p)"
    case " $PRESTATED " in *" ${PRESTATED_S[$pr]} "*) ;; *) PRESTATED="${PRESTATED:+$PRESTATED }${PRESTATED_S[$pr]}" ;; esac
  done
  [ -n "$PRESTATED" ]
}
## Post, on each member, the acceptance --accept-promotion would write, with that member's pre-stated
## sentence (so the HISTORY.md and commit pointer to the `promotion-delta:` line stays true), and log it
## with who stated it and when. Reads PM_OBJ and what queue_promotion_prestatements set.
queue_promotion_accept_prestated() { # PR...
  local pr
  for pr in "$@"; do
    say "the promotion $PM_OBJ of $(prs_h "$@") is accepted for #$pr by the reading pre-stated at its enqueue (#2103), by ${PRESTATED_BY[$pr]:-an unrecorded author}: ${PRESTATED_S[$pr]:-}"
    comment "$pr" "**Merge queue: seed promotion accepted by the pre-stated reading** (\`scripts/queue.sh\`, #2103).

The promotion \`$PM_OBJ\` ($PM_OLD -> $PM_NEW, PATCH) of $(prs_h "$@") was gated green on $PM_MACHINE: \`$(gate_line "$PM_LOG")\`${PM_URL:+ ($PM_URL)}. Its normalized seed->Stage1 delta was stated at the enqueue of \`${HEAD[$pr]}\` by ${PRESTATED_BY[$pr]:-an unrecorded author} (\`--enqueue --promotion\`), and the queue lands it with no hold. The summary (\`delta.txt\`):

\`\`\`
$(head -n 24 "$PM_DIR/delta.txt" 2>/dev/null)
\`\`\`

promotion-accepted: $PM_OBJ
promotion-delta: ${PRESTATED_S[$pr]:-}"
  done
}
## The hold's age in seconds; nothing when PM_AT is not a time it can trust: not all digits, or more
## than 300 s in the future. Such a hold is overdue at once — a garbled or future `at` must never hold
## the queue (#2104 review), and must not reach shell arithmetic (under set -u a word aborts the pass).
queue_promotion_age() {
  local now; now="$(queue_now_s)"
  case "$PM_AT" in ''|*[!0-9]*) return 0 ;; esac
  [ $((10#$PM_AT)) -le $((now + 300)) ] || return 0
  echo $((now - 10#$PM_AT))
}
## Is the hold (held at PM_AT) at or past QUEUE_PROMOTION_HOLD seconds, or its time untrustworthy?
queue_promotion_overdue() {
  local age; age="$(queue_promotion_age)"
  [ -z "$age" ] || [ "$age" -ge "$QUEUE_PROMOTION_HOLD" ]
}
queue_promotion_hold_h() { # the limit, readable
  if [ $((QUEUE_PROMOTION_HOLD % 3600)) = 0 ]; then echo "$((QUEUE_PROMOTION_HOLD / 3600)) h"
  else echo "$((QUEUE_PROMOTION_HOLD / 60)) min"; fi
}
## #2103: a hold past its limit is dropped as a moved main drops it, but its members do not stay queued:
## they would be gated into the same RESEED OWED again. They leave the queue labelled `reseed-owed`,
## each with a comment saying how to re-enqueue with the reading pre-stated; the pass goes on.
queue_promotion_expire() {
  local pr age held
  age="$(queue_promotion_age)"
  if [ -n "$age" ]; then held="unaccepted for $((age / 60)) min"
  else held="its hold time '$PM_AT' is not a time the queue can trust (garbled, or in the future)"; fi
  say "the held promotion $PM_OBJ of $(prs_h $PM_PRS) is dropped: $held, past ALATYR_QUEUE_PROMOTION_HOLD ($(queue_promotion_hold_h)); its members leave the queue labelled reseed-owed and the others go on (#2103)"
  for pr in $PM_PRS; do
    comment "$pr" "**Merge queue: held promotion dropped at the hold limit** (\`$PM_OBJ\`, $PM_OLD -> $PM_NEW; #2103).

It was held with no \`--accept-promotion\` ($held), past the limit of $(queue_promotion_hold_h) (\`ALATYR_QUEUE_PROMOTION_HOLD\`), so the queue stopped holding it rather than stop every other landing. \`queue\` came off and \`reseed-owed\` stays. Read the delta summary in the \`promotion-held\` comment above, then re-enqueue with the reading pre-stated; the queue gates, promotes and lands it with no hold:

\`scripts/queue.sh --enqueue $pr=${HEAD[$pr]} --promotion \"<one sentence>.\"\`"
    relabel "$pr" reseed-owed queue
  done
  queue_promotion_clear
}
## What GitHub says of a member: `<state> <head> <labels,comma>`.
queue_promotion_pr_state() { # pr
  gh_cmd pr view "$1" -R "$REPO" --json state,headRefOid,labels --jq '[.state, .headRefOid, ([.labels[].name] | join(","))] | join(" ")'
}
## The hold comes first in every pass. 0: the pass ends (still held, landed, or GitHub could not be
## read); 1: no hold, or it was dropped, and the pass goes on.
queue_promotion_tend() {
  local now pr st h lb lines s="" rc
  queue_promotion_get || return 1
  now="$(queue_main_now)" || { say "could not read main while a promotion is held; this pass ends"; return 0; }
  [ "$now" = "$PM_BASE" ] || { queue_promotion_drop "main moved from its base $PM_BASE to $now"; return 1; }
  for pr in $PM_PRS; do
    read -r st h lb <<< "$(queue_promotion_pr_state "$pr")"
    [ -n "$st" ] || { say "could not read #$pr from GitHub while its promotion is held; this pass ends"; return 0; }
    if [ "$st" != OPEN ] || [ "$h" != "${HEAD[$pr]}" ] || [[ ",$lb," != *,queue,* ]]; then
      queue_promotion_drop "#$pr is $st at ${h:0:12}, labelled '${lb}': it left the queue or moved past the reviewed head"; return 1
    fi
  done
  for pr in $PM_PRS; do
    lines="$(pr_comment_lines "$pr")" || { say "could not read #$pr's comments; this pass ends"; return 0; }
    s="$(queue_promotion_accepted "$lines" "$PM_OBJ")" && break
  done
  if [ -z "$s" ]; then
    # shellcheck disable=SC2086
    queue_promotion_prestatements $PM_PRS; rc=$?
    [ "$rc" = 2 ] && { say "could not read the comments of $(prs_h $PM_PRS); this pass ends"; return 0; }
    # shellcheck disable=SC2086
    [ "$rc" = 0 ] && { queue_promotion_accept_prestated $PM_PRS; s="$PRESTATED"; }
  fi
  if [ -z "$s" ]; then
    queue_promotion_overdue && { queue_promotion_expire; return 1; }   # #2103: a hold is bounded
    say "the promotion $PM_OBJ of $(prs_h $PM_PRS) is held for \`--accept-promotion N=$PM_OBJ\`; nothing else lands until $(queue_promotion_hold_h) after it was held"
    return 0
  fi
  say "the promotion $PM_OBJ of $(prs_h $PM_PRS) was accepted: $s"
  queue_promotion_land "$s"
  return 0
}
## Land the held promotion (PM_*, from queue_promotion_get) with the reading S, through queue_land.
queue_promotion_land() { # sentence
  local pr rc
  BUILT="$PM_OBJ"; BUILT_BASE="$PM_BASE"; BUILT_FOR="$PM_PRS"; GATE_LOG="$PM_LOG"
  GATE_MACHINE="$PM_MACHINE"; GATE_RUN_URL="$PM_URL"; STACK_NOTE=""
  QUEUE_FOLLOW_CARRIED="${PM_CARRIED#-}"; QUEUE_FOLLOW_CARRIED_IN="${PM_CARRIED_IN#-}"; PROMOTION_SENTENCE="$1"
  # shellcheck disable=SC2086
  queue_land $PM_PRS; rc=$?
  PROMOTION_SENTENCE=""
  if [ "$rc" = 0 ]; then
    for pr in $PM_PRS; do relabel "$pr" "" reseed-owed; done
    queue_promotion_clear
  fi
  return 0
}

## Which of the screened PRs compose onto origin/main, in order? One that conflicts with main alone is
## sent back for a rebase; one that conflicts only with an earlier member waits for the next pass. The
## queue resolves nothing itself: `queue_merge_member` asks land.sh's append-only settle (#1390) and a
## refusal is the old refusal.
COMPOSED=""
queue_compose_screen() { # PR...
  local base pr mt rc
  COMPOSED=""
  git fetch --quiet origin main || return 0
  base="$(git rev-parse refs/remotes/origin/main)"
  git switch --quiet --detach "$base" || return 0
  QUEUE_LAND_REF="$base"     # the base's copy of land.sh settles, never a batch's (#1390)
  for pr in "$@"; do
    git fetch --quiet origin "+refs/pull/$pr/head:refs/remotes/pr/$pr" || continue
    queue_merge_member "refs/remotes/pr/$pr" "screen #$pr"; rc=$?
    if [ "$rc" = 0 ]; then
      COMPOSED="$COMPOSED $pr"
      [ -z "$QUEUE_MERGE_NOTE" ] ||
        say "#$pr composes with a settle by land.sh (#1390, #1438): $(printf '%s ' "$QUEUE_MERGE_NOTE" | tr -s '\n ' ' ')"
      continue
    fi
    git merge --abort 2>/dev/null
    # rc 2 still asks merge-tree: a PR that conflicts with main goes back to its author even when the
    # settle could not run, as before #1390.
    git merge-tree --write-tree "$base" "refs/remotes/pr/$pr" >/dev/null 2>&1; mt=$?
    # Two rows for one registry key is a conflict merge-tree cannot see (#1438); with main alone, the PR's.
    [ "$mt" = 0 ] && [ "$rc" = 1 ] && [ -z "$COMPOSED" ] && mt=1
    case "$mt" in
      0) if [ "$rc" = 2 ]; then say "git could not compose #$pr onto the batch; it waits for the next pass"
         else say "#$pr conflicts with an earlier member of this batch in a shape the settle does not cover; it waits for the next pass"; fi ;;
      1) refused "$pr" compose "${HEAD[$pr]}" "conflicts with main $base"
         comment "$pr" "**Merge queue: conflicts with main** on head \`${HEAD[$pr]}\`. Rebase onto \`$base\` and re-enqueue after review. The append-only settle (#1390) covers a conflict confined to \`scripts/e2e.sh\` where both sides only add lines at one anchor; this conflict is not that.${QUEUE_MERGE_NOTE:+

\`\`\`
$QUEUE_MERGE_NOTE
\`\`\`}"
         relabel "$pr" queue-failed queue ;;
      *) say "git merge-tree failed (rc $mt) on #$pr; it waits for the next pass" ;;
    esac
  done
  git switch --quiet --detach "$base"
}

## A PR with an oracle file or a predicted delta is gated alone by land.sh, whose PHASE 6a owns that
## path (and PHASE 6c the landing's baselines follow, deferred here to the next merge), on exactly the
## reviewed head.
## The queue pushes the object land.sh names; land.sh never pushes.
## The queue's own check of a green solo object OBJ on BASE (#2074). CARRY set: OBJ's first-parent chain
## holds the merge carrying the pending follow, and that merge differs from itself with the baselines put
## back to its first parent's by exactly what queue_follow_merge_ok computes from the record — or no
## line of the record moves anything on BASE any more. SD holds a record: it is OBJ's.
queue_solo_follow_ok() { # carry sd base obj -> 0 ok, 1 not
  local carry="$1" sd="$2" base="$3" obj="$4" c p1 p2 mb src idx f m lf
  if [ -n "$carry" ]; then
    c="$(queue_pending_carrier "$PF_GATED" "$obj")"
    if [ -z "$c" ]; then
      lf="$PF_DIR/solo-on-lines"
      queue_pending_lines_on "$PF_GATED" "$base" "$PF_DIR/lines" > "$lf" || { rm -f "$lf"; return 1; }
      [ "$(queue_follow_gate_move "$lf")" = '0 0' ] && [ -z "$(queue_follow_gate_floors "$lf")" ] || { rm -f "$lf"; return 1; }
      rm -f "$lf"
    else
      git merge-base --is-ancestor "$base" "$c" 2>/dev/null && [ "$(git rev-parse "$c^1" 2>/dev/null)" = "$base" ] || return 1
      p1="$base"; p2="$(git rev-parse "$c^2")"; mb="$(git merge-base "$p1" "$p2")" || return 1
      idx="$QDIR/solo-follow-idx.$$"
      GIT_INDEX_FILE="$idx" git read-tree "$c" || { rm -f "$idx"; return 1; }
      ## #2143: a baseline the member changed is put back to the member's, not the first parent's, so
      ## a follow rides beside a disjoint member move; a file both sides changed is not reconstructed.
      for f in scripts/xbackend_diff.baseline scripts/ir_census.src.baseline scripts/ir_census.targets.baseline scripts/ir_census.x86legacy.baseline; do
        src="$p1"
        if [ "$(git rev-parse -q --verify "$mb:$f")" != "$(git rev-parse -q --verify "$p2:$f")" ]; then
          [ "$(git rev-parse -q --verify "$mb:$f")" = "$(git rev-parse -q --verify "$p1:$f")" ] || { rm -f "$idx"; return 1; }
          src="$p2"
        fi
        GIT_INDEX_FILE="$idx" git update-index --cacheinfo "$(git ls-tree "$src" -- "$f" | awk '{ print $1 "," $3 }'),$f" || { rm -f "$idx"; return 1; }
      done
      m="$(git log -1 --format=%s "$c" | git commit-tree "$(GIT_INDEX_FILE="$idx" git write-tree)" -p "$p1" -p "$(git rev-parse "$c^2")")"
      rm -f "$idx"
      [ -n "$m" ] && queue_follow_merge_ok "$m" "$c" "$PF_DIR/lines" "$PF_GATED" || return 1
    fi
  fi
  if [ -e "$sd" ]; then
    [ -s "$sd/gated" ] && [ -s "$sd/lines" ] && [ -s "$sd/prs" ] && [ "$(head -n 1 "$sd/gated")" = "$obj" ] || return 1
  fi
  return 0
}
queue_solo() { # pr -> 0 done (landed, failed or dropped), 2 the pass ends
  local pr="$1" log="$QDIR/solo-$1-$(date -u +%Y%m%dT%H%M%S).log" out obj
  GATE_MACHINE=omen; GATE_RUN_URL=""; STACK_NOTE=""
  if [ "$DRY" = screen ]; then say "(dry=screen) #$pr would be landed alone"; return 0; fi
  wait_for_box || return 2
  ## #2074: land.sh's own merge carries the pending follow (ALATYR_LAND_CARRY_FOLLOW), and its own
  ## follow is recorded for the next merge (ALATYR_LAND_DEFER_FOLLOW, into SD, installed after the
  ## push): a solo landing publishes no follow commit either.
  git fetch --quiet origin main || { say "could not fetch main before the solo landing of #$pr; this pass ends"; return 2; }
  local carry="" sd="$QDIR/solo-follow"
  rm -rf "$sd"
  queue_solo_carry || return 2
  carry="$SOLO_CARRY"
  say "solo landing #$pr (oracle or predicted delta) at ${HEAD[$pr]}${carry:+, carrying the pending follow of $PF_GATED}; log $log"
  ( env -u GH_TOKEN -u GITHUB_TOKEN ALATYR_LAND_EXPECT_HEAD="${HEAD[$pr]}" ALATYR_LAND_CARRY_FOLLOW="$carry" \
      ALATYR_LAND_DEFER_FOLLOW="$sd" bash scripts/land.sh "$pr" ) > "$log" 2>&1 9>&-
  GATE_LOG="$log"
  BUILT_BASE="$(sed -n 's/^  base=\([0-9a-f]\{40\}\)$/\1/p' "$log")"
  BUILT="$(sed -n 's/^  merged as \([0-9a-f]\{40\}\)$/\1/p' "$log")"
  out="$(queue_solo_outcome "$log")"
  git switch --quiet --detach refs/remotes/origin/main 2>/dev/null
  case "$out" in
    green\ *)
      obj="${out#green }"
      if [ "$(printf '%s\n' "$BUILT_BASE" | wc -l | tr -d ' ')" != 1 ] || [ -z "$BUILT_BASE" ] ||
         ! git merge-base --is-ancestor "$BUILT_BASE" "$obj" || ! git merge-base --is-ancestor "${HEAD[$pr]}" "$obj"; then
        say "#$pr: the green object $obj does not contain the base and the reviewed head; this pass ends"; return 2
      fi
      if ! queue_solo_follow_ok "$carry" "$sd" "$BUILT_BASE" "$obj"; then
        say "#$pr: the green object $obj does not carry the pending follow, or its own deferred follow is not recorded on it; nothing pushed, this pass ends"
        return 2
      fi
      queue_heads_held "$pr" || return 2   # #2172
      queue_publish "$obj" "$BUILT_BASE" || return 2
      [ -n "$carry" ] && queue_pending_clear
      if [ -s "$sd/gated" ]; then
        rm -rf "$PF_DIR"; mv "$sd" "$PF_DIR" && say "the follow of $obj is pending: it rides in the next merge (#2074)"
        QUEUE_FOLLOW_DEFERRED=1
      else
        QUEUE_FOLLOW_DEFERRED=0
      fi
      queue_accept "alone, through land.sh" "$obj" "$BUILT_BASE" "$log" "$pr" ;;
    follow)
      ## land.sh could not make its merge carry the pending follow: the fault path publishes it as a
      ## commit of its own, and the next pass lands the PR alone on the main that made.
      say "#$pr: land.sh refused to carry the pending follow of $PF_GATED in its merge"
      queue_pending_publish "$(git rev-parse refs/remotes/origin/main)" "the solo landing of #$pr could not carry it" || return 2
      return 2 ;;
    red) queue_strike_clear "$QDIR" "$pr=${HEAD[$pr]}"; queue_fail "$pr" ;;
    reseed) queue_strike_clear "$QDIR" "$pr=${HEAD[$pr]}"; BUILT_FOR="$pr"
      queue_promotion_handoff "a solo landing's promotion is the integrator's: land.sh publishes its predicted oracle on the merge (PHASE 6a), which a RESEED OWED gate never reaches" "$log" "$pr" ;;
    *) queue_solo_settle "$pr" "$out" "$log" "land.sh $pr"; return $? ;;
  esac
  return 0
}
## The pending follow a solo merge carries (#2074), read before land.sh runs on origin/main: SOLO_CARRY
## is PF_DIR when there is one to carry, empty when there is none — or main already carries it, or no
## longer holds its gated object, and the record is cleared. 2: HAND OVER (main changed the xbackend line
## after the gated object), the record kept and the pass ends.
SOLO_CARRY=""
queue_solo_carry() {
  local carrier
  SOLO_CARRY=""
  queue_pending_get || return 0
  if ! git merge-base --is-ancestor "$PF_GATED" refs/remotes/origin/main 2>/dev/null; then
    say "main does not contain the gated $PF_GATED: its follow has no object to apply to; cleared"; queue_pending_clear
  elif carrier="$(queue_pending_carrier "$PF_GATED" "$(git rev-parse refs/remotes/origin/main)")" && [ -n "$carrier" ]; then
    say "main already carries the follow of $PF_GATED, in $carrier; the record is cleared"; queue_pending_clear
  else
    queue_pending_lines_on "$PF_GATED" "$(git rev-parse refs/remotes/origin/main)" "$PF_DIR/lines" > /dev/null
    if [ $? = 2 ]; then
      say "HAND OVER: the pending follow of $PF_GATED moves the xbackend line, and main changed that line after it; the record is KEPT ($PF_DIR) and this pass ends (#2079)"
      return 2
    fi
    SOLO_CARRY="$PF_DIR"
  fi
  return 0
}
## The outcomes the solo landing on omen and the solo compose for the runner (#2149) share, from
## queue_solo_outcome: refused (back to the author), moved (dropped), and anything that is not the
## PR's (a strike; the second at one head charges it). WHAT names the land.sh run. 0 done, 2 the pass ends.
queue_solo_settle() { # pr outcome log what
  local pr="$1" out="$2" log="$3" what="$4"
  case "$out" in
    refused)
      refused "$pr" solo "${HEAD[$pr]}" "$(grep -m1 -E 'REFUSE|^\*\*\* LAND REFUSED' "$log" | sed 's/^ *//')"
      comment "$pr" "**Merge queue: refused** on head \`${HEAD[$pr]}\` before any gate ran (\`$what\`, solo). Its verdict lines:

\`\`\`
$(grep -E '^\*\*\* |REFUSE' "$log" | tail -n 15)
\`\`\`"
      relabel "$pr" queue-failed queue ;;
    moved)
      refused "$pr" solo "${HEAD[$pr]}" "dropped: the head moved past the reviewed one"
      comment "$pr" "**Merge queue: dropped.** The head moved past the reviewed \`${HEAD[$pr]}\` before its solo gate. Review the current head and re-enqueue."
      relabel "$pr" "" queue ;;
    *) if [ "$(queue_strike "$QDIR" "$pr=${HEAD[$pr]}")" -ge 2 ]; then
         queue_strike_clear "$QDIR" "$pr=${HEAD[$pr]}"
         refused "$pr" solo "${HEAD[$pr]}" "stopped twice without a verdict"
         comment "$pr" "**Merge queue: stopped twice** on head \`${HEAD[$pr]}\` without a verdict that blames this PR, so it leaves the queue rather than block it. Last verdict lines (\`$(basename "$log")\` under \`target/queue/\` on omen):

\`\`\`
$(grep -E '^\*\*\* ' "$log" | tail -n 10)
\`\`\`"
         relabel "$pr" queue-failed queue; return 0
       fi
       say "solo landing of #$pr (\`$what\`) stopped for a reason that is not the PR's; this pass ends, see $log"; return 2 ;;
  esac
  return 0
}

## ---- a solo PR on the runner (#2149) ----
## With ALATYR_QUEUE_RUNNER=github, a PR the screen sends alone (an oracle file, a predicted delta, a
## CHANGELOG settle) is not landed by the serial `land.sh N` on omen any more: the base's land.sh composes
## its merge M (`--compose`: PHASES 0-3 — preconditions, provenance, shape, the delta rebase, the merge
## and its settles, the pending follow carried), M is gated alone as a one-stack round on a
## gate/queue-<M> run, and every verdict is the stacks' (queue_stack_drive): red isolates it, no verdict
## strikes it, infra re-gates it, RESEED OWED hands it to the integrator. Green, the oracle commit O of
## its predicted delta is made on M from that run's own `corpus.manifest` (queue_solo_runner_land), and
## O lands with its baselines follow through queue_land: one push, leased on the base. ALATYR_QUEUE_SOLO=
## omen keeps the omen route.
QUEUE_SOLO_ON="${ALATYR_QUEUE_SOLO:-runner}"
QUEUE_STACK_SOLO=0; QUEUE_GATED=""; QUEUE_ORACLE=""
queue_sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
## What `land.sh N --compose` decided, from its log: `composed <merge> <base>` — exactly one
## `land-compose:` line of two full ids, and its COMPOSED verdict — or queue_solo_outcome's refused,
## moved or follow; anything else is infra. A compose gates nothing, so it is never green or red.
queue_compose_outcome() { # log
  local l
  l="$(grep '^land-compose: ' "$1" 2>/dev/null)"
  if [ "$(printf '%s' "$l" | grep -c .)" = 1 ] && grep -q '^\*\*\* COMPOSED — ' "$1" &&
     printf '%s\n' "$l" | grep -qE '^land-compose: merged=[0-9a-f]{40} base=[0-9a-f]{40}$'; then
    printf '%s\n' "$l" | sed 's/^land-compose: merged=\([0-9a-f]*\) base=\([0-9a-f]*\)$/composed \1 \2/'; return
  fi
  case "$(queue_solo_outcome "$1")" in refused|moved|follow) queue_solo_outcome "$1" ;; *) echo infra ;; esac
}
## The queue's own check of the oracle commit the base's `land.sh --oracle-follow` made on the gated
## merge M, independent of land.sh's: M is the merge of the reviewed HEAD onto BASE (its two parents);
## O has ONE parent, M, and changes scripts/corpus.manifest alone, to the artifact's bytes; and the
## artifact is the result_sha256 M's own scripts/corpus.expected-delta declares, so a manifest of another
## object passes only by being that very walk. 0 ok, 1 not.
queue_oracle_commit_ok() { # merge oracle manifest base head
  local m="$1" o="$2" f="$3" res
  [ -n "$m" ] && [ -n "$o" ] && [ -s "$f" ] || return 1
  [ "$(git rev-list --parents -n 1 "$m" 2>/dev/null)" = "$m $4 $5" ] || return 1
  [ "$(git rev-list --parents -n 1 "$o" 2>/dev/null)" = "$o $m" ] || return 1
  [ "$(git diff --no-renames --name-only "$m" "$o" 2>/dev/null)" = scripts/corpus.manifest ] || return 1
  [ "$(git rev-parse "$o:scripts/corpus.manifest" 2>/dev/null)" = "$(git hash-object "$f")" ] || return 1
  res="$(git show "$m:scripts/corpus.expected-delta" 2>/dev/null | sed -n 's/^result_sha256=//p' | head -n 1)"
  [ -n "$res" ] && [ "$(queue_sha256 < "$f")" = "$res" ]
}
## queue_stack_build's solo half: the base's land.sh composes the merge on origin/main, carrying the
## pending follow (checked here as queue_solo checks a solo landing's object). Sets COMPOSE_BASE and
## COMPOSE_OBJS=(M). 0 composed; 2 the pass ends (the PR refused, dropped or struck, or not the PR's).
queue_solo_compose() { # pr
  local pr="$1" log="$QDIR/compose-$1-$(date -u +%Y%m%dT%H%M%S).log" out m b carry
  COMPOSE_OBJS=(); COMPOSE_BASE=""; QUEUE_FOLLOW_CARRIED=""; QUEUE_FOLLOW_CARRIED_IN=""
  git fetch --quiet origin main && git switch --quiet --detach refs/remotes/origin/main ||
    { say "could not fetch main before composing #$pr; this pass ends"; return 2; }
  queue_solo_carry || return 2
  carry="$SOLO_CARRY"
  say "composing #$pr alone (oracle or predicted delta) at ${HEAD[$pr]} with land.sh --compose, for the runner${carry:+, carrying the pending follow of $PF_GATED}; log $log"
  ( env -u GH_TOKEN -u GITHUB_TOKEN ALATYR_LAND_EXPECT_HEAD="${HEAD[$pr]}" ALATYR_LAND_CARRY_FOLLOW="$carry" \
      bash scripts/land.sh "$pr" --compose ) > "$log" 2>&1 9>&-
  GATE_LOG="$log"
  out="$(queue_compose_outcome "$log")"
  case "$out" in
    composed\ *) read -r _ m b <<< "$out" ;;
    follow)
      say "#$pr: land.sh refused to carry the pending follow of $PF_GATED in its merge"
      git switch --quiet --detach refs/remotes/origin/main 2>/dev/null
      queue_pending_publish "$(git rev-parse refs/remotes/origin/main)" "the solo compose of #$pr could not carry it"; return 2 ;;
    *) git switch --quiet --detach refs/remotes/origin/main 2>/dev/null
       queue_solo_settle "$pr" "$out" "$log" "land.sh $pr --compose"; return 2 ;;
  esac
  [ "$(git rev-parse HEAD)" = "$m" ] && git diff --quiet && git diff --cached --quiet ||
    { say "#$pr: the checkout is not clean at the composed merge $m; this pass ends"; return 2; }
  if [ -n "$carry" ]; then
    queue_solo_follow_ok "$carry" "" "$b" "$m" ||
      { say "#$pr: the composed merge $m does not carry the pending follow of $PF_GATED; nothing gated, this pass ends"; return 2; }
    QUEUE_FOLLOW_CARRIED="$PF_GATED"; QUEUE_FOLLOW_CARRIED_IN="$m"
  fi
  COMPOSE_BASE="$b"; COMPOSE_OBJS=("$m"); QUEUE_LAND_REF="$b"
}
## queue_stack_land's solo half. When the runner's gate realised M's predicted delta, the BASE's land.sh
## (--oracle-follow: one GREEN verdict for M alone, the declared-delta match, the delta re-decided from
## the files) makes the oracle commit O on M from the run's own corpus.manifest; the queue checks O again
## (queue_oracle_commit_ok), and O lands. A refused O pushes nothing and the member leaves the queue
## `queue-failed`, as a refused baselines commit does; a land.sh that cannot run ends the pass.
queue_solo_runner_land() { # K PR
  local pr="$2" m out rc o f
  queue_stack_select "$1"; BUILT_FOR="$pr"; m="$BUILT"; QUEUE_GATED="$m"; QUEUE_ORACLE=""
  if grep -q '^corpus manifest: match by the declared delta' "$GATE_LOG" 2>/dev/null; then
    f="$(dirname "$GATE_LOG")/corpus.manifest"
    git switch --quiet --detach "$BUILT_BASE" ||
      { say "could not switch to the base $BUILT_BASE for the oracle of #$pr; this pass ends"; return 1; }
    out="$(QUEUE_LAND_REF="$BUILT_BASE" queue_base_land --oracle-follow "$m" "$f" "$GATE_LOG" "$pr" 2>&1)"; rc=$?
    printf '%s\n' "$out" > "$GATE_LOG.oracle"
    [ "$rc" = 2 ] && { say "could not run land.sh --oracle-follow on $m; nothing pushed, this pass ends"; return 1; }
    o="$(printf '%s\n' "$out" | sed -n 's/^oracle-follow: commit \([0-9a-f]\{40\}\)$/\1/p')"
    if [ "$rc" != 0 ] || [ "$(printf '%s' "$o" | grep -c .)" != 1 ] ||
       ! queue_oracle_commit_ok "$m" "$o" "$f" "$BUILT_BASE" "${HEAD[$pr]}"; then
      echo "queue: ${o:-no commit} is not the one-file oracle commit on $m of the artifact that realises its delta" >> "$GATE_LOG.oracle"
      say "the oracle commit on the green $m was refused (#2149); nothing pushed, #$pr leaves the queue"
      queue_oracle_failed "$pr"; return 1
    fi
    say "oracle commit $o on the gated $m, from the runner's artifact gate-$m (#2149)"
    BUILT="$o"; QUEUE_ORACLE="$o"
  fi
  queue_land "$pr"
}
queue_oracle_failed() { # PR
  local pr="$1"
  refused "$pr" oracle "${HEAD[$pr]}" "the oracle commit on the green $QUEUE_GATED was refused (#2149)"
  comment "$pr" "**Merge queue: refused after a green gate** on head \`${HEAD[$pr]}\` (\`scripts/queue.sh\`, #2149). It was gated alone on the runner as \`$QUEUE_GATED\` (\`$(gate_line "$GATE_LOG")\`; $(queue_log_where "$GATE_LOG")), but the oracle commit of its predicted delta, made from that run's \`corpus.manifest\` by the base's \`land.sh --oracle-follow\`, was refused, so nothing was pushed. Its report:

\`\`\`
$(tail -n 20 "$GATE_LOG.oracle" 2>/dev/null)
\`\`\`

The label moved to \`queue-failed\`. Fix the cause (most often a \`scripts/corpus.expected-delta\` the gated walk does not realise), and re-enqueue after review."
  relabel "$pr" queue-failed queue
}
queue_solo_runner() { # pr
  if [ "$DRY" = screen ]; then say "(dry=screen) #$1 would be composed by land.sh --compose and gated alone on the runner"; return 0; fi
  QUEUE_STACK_SOLO=1; queue_stack_drive "$1"; QUEUE_STACK_SOLO=0
  QUEUE_GATED=""; QUEUE_ORACLE=""
}

## A main that land.sh's PHASE 1b cannot prove (#1510) refuses every PR at the screen, and that is no PR's
## fault: nothing is labelled, so on 2026-11-07 every pass ended in the same few log lines and main stood
## still until someone read them. A refusal can also pass by itself: on 2026-12-19 the queue's own landing
## 1104ba2e was refused seven minutes after its push and accepted by the next pass. So the first refusal of
## a tip is only recorded; the second one alerts, comments once on the PR it was screening, and every later
## pass opens with the alert until main moves or a screen passes provenance.
queue_base_alert_set() { # pr screen-output
  local m; m="$(git rev-parse refs/remotes/origin/main)" || return 0
  [ "$(head -n 1 "$QDIR/base-refused" 2>/dev/null)" = "$m" ] && return 0
  if [ "$(cat "$QDIR/base-refused-once" 2>/dev/null)" != "$m" ]; then
    echo "$m" > "$QDIR/base-refused-once"
    say "main's tip $m has no proved provenance yet; a second refusal of it alerts (#1510)"
    return 0
  fi
  { echo "$m"; printf '%s\n' "$2" | grep 'REFUSE:' | sed 's/^ *//'; } > "$QDIR/base-refused"
  comment "$1" "**Merge queue: stopped, and not by this PR.** main's tip \`$m\` has no proved provenance, so \`land.sh\` refuses to build on it and nothing lands until that is settled by hand (alatyr-integrate, Provenance; #1510):

\`\`\`
$(tail -n +2 "$QDIR/base-refused")
\`\`\`"
  queue_base_alert
}
queue_base_alert_clear() { rm -f "$QDIR/base-refused" "$QDIR/base-refused-once"; }
queue_base_alert() { # the first lines of a pass; a record of another tip is spent
  local m; [ -f "$QDIR/base-refused" ] || return 0
  m="$(git rev-parse refs/remotes/origin/main)" || return 0
  [ "$(head -n 1 "$QDIR/base-refused")" = "$m" ] || { rm -f "$QDIR/base-refused"; return 0; }
  say "*** ALERT (#1510): NOTHING CAN LAND — main's tip $m has no proved provenance. Read what it is; if it"
  say "*** ALERT (#1510): is acceptable, land one PR by hand with ALATYR_LAND_ACCEPT_BASE=$m scripts/land.sh <pr>"
  tail -n +2 "$QDIR/base-refused" | sed 's/^/queue:   /'
}

## Recover the queue checkout to `origin/main` before a pass (#1423). A compose that conflicts mid-merge
## leaves `MERGE_HEAD` in `.worktrees/queue`; `git switch` refuses to move while a merge is in flight, so
## every later pass died at bootstrap with rc 128 and the queue sat silent for two hours. The checkout is
## dedicated to the queue — every object it ever holds is either `origin/main` or a compose that was
## already refused and is recomputed next pass — so recovering it is safe, and silence about it is not:
## each step says what it found and what it discarded. Returns 0 when the checkout stands clean at
## `origin/main`, 1 when a human must look.
queue_bootstrap_recover() { # [dir]
  local d="${1:-$ROOT}" g target dirty was=""
  g="$(git -C "$d" rev-parse --absolute-git-dir 2>/dev/null)" || { say "queue: no git checkout at $d"; return 1; }
  target="$(git -C "$d" rev-parse --verify refs/remotes/origin/main 2>/dev/null)" ||
    { say "queue: no origin/main to stand on in $d"; return 1; }
  if [ -e "$g/MERGE_HEAD" ] || [ -e "$g/rebase-merge" ] || [ -e "$g/rebase-apply" ] ||
     [ -e "$g/CHERRY_PICK_HEAD" ] || [ -e "$g/BISECT_LOG" ]; then
    was="an unfinished merge or sequencer at $(git -C "$d" rev-parse HEAD)"
    say "queue: #1423 — $was; aborting it, the pass that left it there is over"
    git -C "$d" merge --abort >/dev/null 2>&1 || git -C "$d" merge --quit >/dev/null 2>&1 || true
    git -C "$d" rebase --abort >/dev/null 2>&1 || true
    git -C "$d" cherry-pick --abort >/dev/null 2>&1 || true
    git -C "$d" bisect reset >/dev/null 2>&1 || true
  fi
  if [ "$(git -C "$d" rev-parse HEAD 2>/dev/null)" != "$target" ]; then
    say "queue: #1423 — the checkout stood at $(git -C "$d" rev-parse HEAD), not refs/remotes/origin/main $target; detaching"
    git -C "$d" switch -q --detach "$target" 2>/dev/null || {
      dirty="$(git -C "$d" status --porcelain --untracked-files=no | head -n 5)"
      say "queue: #1423 — switch refused; hard-resetting to $target, discarding: $(echo "$dirty" | tr '\n' ' ')"
      git -C "$d" reset --hard -q "$target" || { say "queue: #1423 recovery FAILED — cannot reach $target"; return 1; }
    }
  fi
  dirty="$(git -C "$d" status --porcelain --untracked-files=no)"
  if [ -n "$dirty" ]; then
    say "queue: #1423 — tracked files differ from origin/main; resetting, discarding:"
    echo "$dirty" | head -n 10 | sed 's/^/queue:   /'
    git -C "$d" reset --hard -q "$target" || { say "queue: #1423 recovery FAILED"; return 1; }
    [ -z "$(git -C "$d" status --porcelain --untracked-files=no)" ] ||
      { say "queue: the checkout is dirty after recovery — a human looks at $d now"; return 1; }
  fi
  [ "$(git -C "$d" rev-parse HEAD)" = "$target" ] ||
    { say "queue: recovery ended at $(git -C "$d" rev-parse HEAD), not $target"; return 1; }
  [ -e "$g/MERGE_HEAD" ] && { say "queue: MERGE_HEAD survived recovery in $d"; return 1; }
  [ -n "$was" ] && say "queue: #1423 — recovered, the checkout stands at origin/main $target"
  return 0
}

queue_once() {
  mkdir -p "$QDIR" || die "cannot create $QDIR"
  if [ "${QUEUE_LOCK_HELD:-0}" != 1 ]; then
    exec 9> "$QDIR/lock"
    flock -n 9 || { say "another pass holds the lock"; return 0; }
  fi
  case "$RUNNER" in omen|github) ;; *) die "ALATYR_QUEUE_RUNNER is omen or github, not '$RUNNER'" ;; esac
  case "$QUEUE_SOLO_ON" in runner|omen) ;; *) die "ALATYR_QUEUE_SOLO is runner or omen, not '$QUEUE_SOLO_ON'" ;; esac
  case "$QUEUE_PROMOTION_HOLD" in ''|*[!0-9]*) die "ALATYR_QUEUE_PROMOTION_HOLD is a number of seconds, not '$QUEUE_PROMOTION_HOLD'" ;; esac
  QUEUE_PROMOTION_HOLD=$((10#$QUEUE_PROMOTION_HOLD))   # base 10: `0800` is 800 s, not an octal error
  case "$QUEUE_RESEED_WAIT" in ''|*[!0-9]*) die "ALATYR_QUEUE_RESEED_WAIT is a number of seconds, not '$QUEUE_RESEED_WAIT'" ;; esac
  QUEUE_RESEED_WAIT=$((10#$QUEUE_RESEED_WAIT))
  queue_bootstrap_recover || die "the queue checkout cannot be cleaned to origin/main (#1423) — see above"
  queue_base_alert
  ## #2074: a held promotion is first in line; while it is held, nothing else lands — for at most
  ## ALATYR_QUEUE_PROMOTION_HOLD, after which it is dropped and the pass goes on (#2103).
  if queue_promotion_tend; then git switch --quiet --detach refs/remotes/origin/main 2>/dev/null; return 0; fi
  local prs pr head marker out why solo batch=() shead rc base draft labels body
  local all wpr waiting=() wlist="" olist="" wage
  all="$(queue_queued_prs)" || { say "could not list the queue on GitHub; this pass ends"; return 0; }
  all="$(printf '%s\n' "$all" | sort -n)"
  ## #2167: a waiting record whose member left the queue goes; the waiting members are screened last
  ## (a member whose wait is spent, first), so they never take the places of landable PRs.
  while IFS=$'\t' read -r wpr _; do
    [ -n "$wpr" ] || continue
    if ! printf '%s\n' "$all" | grep -qx "$wpr"; then
      say "#$wpr left the queue while its RESEED OWED promotion waited; its wait record goes (#2167)"
      queue_reseed_clear "$wpr"; continue
    fi
    wlist="$wlist $wpr"
    wage="$(HEAD=(); queue_reseed_age "$wpr")"
    queue_reseed_defers "$wage" "$QUEUE_RESEED_WAIT" 1 || olist="$olist $wpr"
  done < <(queue_reseed_waiting)
  # shellcheck disable=SC2086
  prs="$(queue_reseed_order "$wlist" "$olist" $all | head -n "$QUEUE_MAX")"
  [ -n "$prs" ] || { say "queue empty"; queue_pending_idle; git switch --quiet --detach refs/remotes/origin/main 2>/dev/null; return 0; }
  say "queued: $(echo $prs)"
  for pr in $prs; do
    head="$(pr_field "$pr" headRefOid .headRefOid)" && [ -n "$head" ] &&
      marker="$(pr_marker "$pr")" || { say "could not read #$pr from GitHub; this pass ends"; return 0; }
    if ! queue_head_ok "$marker" "$head"; then
      refused "$pr" marker "$head" "dropped: the reviewed head is ${marker:-none}"
      comment "$pr" "**Merge queue: dropped.** The reviewed head is \`${marker:-none}\`; the current head is \`$head\`. A verdict covers one object: review the current head and re-enqueue (\`scripts/queue.sh --enqueue $pr=<reviewed sha>\`)."
      relabel "$pr" "" queue; continue
    fi
    base="$(pr_field "$pr" baseRefName .baseRefName)" && [ -n "$base" ] &&
      draft="$(pr_field "$pr" isDraft .isDraft)" && [ -n "$draft" ] &&
      labels="$(pr_field "$pr" labels '[.labels[].name] | join(",")')" &&
      body="$(pr_field "$pr" body .body)" || { say "could not read #$pr from GitHub; this pass ends"; return 0; }
    why="$(queue_entry_refusal "$base" "$draft" "$labels" "$body")"
    if [ -n "$why" ]; then
      refused "$pr" entry "$head" "$why"
      comment "$pr" "**Merge queue: refused** on head \`$head\`: $why."
      relabel "$pr" queue-failed queue; continue
    fi
    out="$(ALATYR_LAND_EXPECT_HEAD="$head" bash scripts/land.sh "$pr" --screen 2>&1 9>&-)"; rc=$?
    shead="$(printf '%s\n' "$out" | sed -n 's/^land-screen: pr=[0-9]* head=\([0-9a-f]*\) .*$/\1/p')"
    if [ "$rc" != 0 ] || ! queue_head_ok "$head" "$shead"; then
      if printf '%s\n' "$out" | grep -q -e '^\*\*\* LAND REFUSED (PR shape)' -e '^\*\*\* LAND REFUSED (screen)'; then
        refused "$pr" screen "$head" "$(printf '%s\n' "$out" | grep -m1 -E 'REFUSE|^\*\*\* ' | sed 's/^ *//')"
        comment "$pr" "**Merge queue: refused at the screen** on head \`$head\` (\`land.sh $pr --screen\`):

\`\`\`
$(printf '%s\n' "$out" | tail -n 25)
\`\`\`"
        relabel "$pr" queue-failed queue; continue
      fi
      say "the screen of #$pr stopped for a reason that is not the PR's; this pass ends:"
      printf '%s\n' "$out" | tail -n 8
      printf '%s\n' "$out" | grep -q '^\*\*\* LAND REFUSED (provenance of main)' && queue_base_alert_set "$pr" "$out"
      return 0
    fi
    queue_base_alert_clear   # this screen passed provenance
    HEAD[$pr]="$head"
    LINK[$pr]="$(queue_relation_link "$body")"
    if [ "$(printf '%s\n' "$out" | sed -n 's/^land-screen: .* link=\(.*\)$/\1/p')" != "${LINK[$pr]}" ]; then
      refused "$pr" link "$head" "the line-initial marker ${LINK[$pr]} is not land.sh's link"
      comment "$pr" "**Merge queue: refused** on head \`$head\`: the body's line-initial marker is \`${LINK[$pr]}\`, but land.sh reads the first relation anywhere in the title and body as another issue. Remove the other mention, or reword it, and re-enqueue."
      relabel "$pr" queue-failed queue; continue
    fi
    BRANCH[$pr]="$(pr_field "$pr" headRefName .headRefName)" && [ -n "${BRANCH[$pr]}" ] ||
      { say "could not read #$pr's branch from GitHub; this pass ends"; return 0; }
    ## #2115: a member that changes .github/workflows/** cannot be pushed by the queue; it goes to a
    ## hand landing before anything is composed, so it never jams the members stacked with it.
    git fetch --quiet origin main "+refs/pull/$pr/head:refs/remotes/pr/$pr" ||
      { say "could not fetch #$pr; this pass ends"; return 0; }
    queue_workflow_screen "$pr" refs/remotes/origin/main
    case $? in
      0) ;;
      1) continue ;;
      *) say "git could not tell whether #$pr changes .github/workflows; this pass ends"; return 0 ;;
    esac
    ## #2167: a member waiting at its recorded head is set aside while anything else can land (one whose
    ## wait is spent is composed as any member); at another head, its wait is void.
    case " $wlist " in *" $pr "*)
      if queue_reseed_dir_of "$pr" "$head" >/dev/null; then
        case " $olist " in *" $pr "*) ;; *) waiting+=("$pr"); continue ;; esac
      else
        say "#$pr is queued at $head, not the head its RESEED OWED gate waited at; its wait record goes (#2167)"
        queue_reseed_clear "$pr"
      fi ;;
    esac
    solo="$(printf '%s\n' "$out" | sed -n 's/^land-screen: .* solo=\([a-z]*\) .*$/\1/p')"
    if [ "$solo" = yes ]; then
      [ "${#batch[@]}" = 0 ] || continue   # a solo PR waits until it is first in line
      if [ "$RUNNER" = github ] && [ "$QUEUE_SOLO_ON" = runner ]; then queue_solo_runner "$pr"   # #2149
      else queue_solo "$pr"; fi
      git switch --quiet --detach refs/remotes/origin/main 2>/dev/null; return 0
    fi
    batch+=("$pr")
  done
  ## #2167: nothing else landable: the waiting members' promotion starts — on their recorded gate when
  ## main is still its base, else composed onto main and gated again as a batch.
  if [ "${#batch[@]}" = 0 ] && [ "${#waiting[@]}" -gt 0 ]; then
    if queue_reseed_resume "${waiting[@]}"; then git switch --quiet --detach refs/remotes/origin/main 2>/dev/null; return 0; fi
    batch=("${waiting[@]}")
  elif [ "${#waiting[@]}" -gt 0 ]; then
    say "$(prs_h "${waiting[@]}") wait for their RESEED OWED promotion while $(prs_h "${batch[@]}") can land (#2167)"
  fi
  if [ "${#batch[@]}" -gt 0 ]; then
    queue_compose_screen "${batch[@]}"
    # shellcheck disable=SC2086
    if [ -z "$COMPOSED" ]; then :
    elif [ "$RUNNER" = github ]; then queue_stack_drive $COMPOSED   # #1571
    else queue_drive $COMPOSED; fi
  fi
  git switch --quiet --detach refs/remotes/origin/main 2>/dev/null
  return 0
}

## `--promotion "<sentence>."` after N=SHA pre-states that PR's reading of the seed delta a RESEED OWED
## gate on it would owe (#2103); it is checked as --accept-promotion checks its sentence, before anything
## is written.
queue_enqueue() { # PR=SHA [--promotion SENTENCE] ...  — the SHA is the head the review read
  local arg pr want head i n=0 by pairs=() sents=()
  while [ $# -gt 0 ]; do
    if [ "$1" = --promotion ]; then
      [ "$n" -gt 0 ] && [ -z "${sents[n - 1]}" ] && [ $# -ge 2 ] || die "use --enqueue N=SHA --promotion \"<one sentence>.\""
      queue_delta_sentence_ok "$2" ||
        die "pre-state the normalized seed delta in ONE sentence, one line ending with a period (AGENTS.md, Reproducibility)"
      sents[n - 1]="$2"; shift 2; continue
    fi
    pairs[n]="$1"; sents[n]=""; n=$((n + 1)); shift
  done
  for arg in "${pairs[@]}"; do
    pr="${arg%%=*}"; want="${arg#*=}"
    case "$pr" in ''|0*|*[!0-9]*) die "use --enqueue N=<reviewed 40-hex sha>, got '$arg'" ;; esac
    case "$want" in ''|*[!0-9a-f]*) die "use --enqueue N=<reviewed 40-hex sha>, got '$arg'" ;; esac
    [ "${#want}" = 40 ] || die "use the full 40-hex sha of the reviewed head, got '$want'"
  done
  for i in "${!pairs[@]}"; do
    arg="${pairs[i]}"; pr="${arg%%=*}"; want="${arg#*=}"
    head="$(pr_field "$pr" headRefOid .headRefOid)" || die "cannot read #$pr"
    [ "$head" = "$want" ] || die "#$pr's head is $head, not the reviewed $want: review the current head"
    if [ -n "${sents[i]}" ]; then
      by="$(gh_cmd api user --jq .login 2>/dev/null)" || by=""
      gh_cmd pr comment "$pr" -R "$REPO" --body "Reviewed (alatyr-integrate §2); entering the merge queue (#1127). The reading of the seed delta a RESEED OWED gate on this head would owe is pre-stated (#2103): a green promotion of it lands with no hold.

queue-head: $head
promotion-prestated: ${sents[i]}
promotion-stated-by: ${by:-the enqueuing account}, $(date -u +%FT%TZ)" >/dev/null || die "could not comment on #$pr"
    else
      gh_cmd pr comment "$pr" -R "$REPO" --body "Reviewed (alatyr-integrate §2); entering the merge queue (#1127).

queue-head: $head" >/dev/null || die "could not comment on #$pr"
    fi
    gh_cmd pr edit "$pr" -R "$REPO" --add-label queue >/dev/null || die "could not label #$pr"
    gh_cmd pr edit "$pr" -R "$REPO" --remove-label queue-failed >/dev/null 2>&1 || true
    echo "enqueued #$pr at $head"
  done
}

## The integrator's acceptance of a held promotion (#2074): after reading the normalized seed delta
## (the `promotion-held` comment, target/queue/promotion/delta.diff on omen), state it in one sentence.
## Refused unless PR is labelled reseed-owed and SHA is the promotion the queue said it holds for it.
queue_accept_promotion() { # PR=SHA sentence
  local arg="$1" s="${2:-}" pr want held lb
  pr="${arg%%=*}"; want="${arg#*=}"
  case "$pr" in ''|0*|*[!0-9]*) die "use --accept-promotion N=<held 40-hex sha> \"<one sentence>.\", got '$arg'" ;; esac
  case "$want" in ''|*[!0-9a-f]*) die "use --accept-promotion N=<held 40-hex sha> \"<one sentence>.\", got '$arg'" ;; esac
  [ "${#want}" = 40 ] || die "use the full 40-hex sha of the held promotion, got '$want'"
  queue_delta_sentence_ok "$s" ||
    die "state the normalized seed delta in ONE sentence, one line ending with a period, as the second argument (AGENTS.md, Reproducibility)"
  lb="$(pr_field "$pr" labels '[.labels[].name] | join(",")')" || die "cannot read #$pr"
  [[ ",$lb," == *,reseed-owed,* ]] || die "#$pr is not labelled reseed-owed: the queue holds no promotion of it"
  held="$(queue_trusted_marker promotion-held "$(pr_comment_lines "$pr")")" || die "cannot read #$pr's comments"
  [ "$held" = "$want" ] || die "the promotion held for #$pr is ${held:-none}, not $want: read the latest promotion-held comment"
  gh_cmd pr comment "$pr" -R "$REPO" --body "Promotion accepted: the normalized seed->Stage1 delta was read (AGENTS.md, Reproducibility; #2074).

promotion-accepted: $want
promotion-delta: $s" >/dev/null || die "could not comment on #$pr"
  echo "accepted the promotion $want of #$pr; the next pass pushes it"
}

queue_status() {
  local pr head marker labels
  if queue_promotion_get; then
    printf 'promotion %s (%s -> %s) of %s on base %s, held since %s for --accept-promotion (#2074), dropped %s after (#2103)\n' "$PM_OBJ" \
      "$PM_OLD" "$PM_NEW" "$(prs_h $PM_PRS)" "${PM_BASE:0:12}" "$(date -u -d "@$PM_AT" +%FT%TZ 2>/dev/null || echo "at $PM_AT")" \
      "$(queue_promotion_hold_h)"
  fi
  if queue_pending_get; then
    printf 'pending follow of %s (%s), recorded %s; the next merge carries it (#2074)\n' "${PF_GATED:0:12}" \
      "$(prs_h $PF_PRS)" "$(date -u -d "@$PF_AT" +%FT%TZ 2>/dev/null || echo "at $PF_AT")"
  fi
  for pr in $(gh_cmd pr list -R "$REPO" --state open --search 'label:queue,queue-failed' --json number --jq '.[].number' | sort -n); do
    head="$(pr_field "$pr" headRefOid .headRefOid)"; marker="$(pr_marker "$pr")"
    labels="$(pr_field "$pr" labels '[.labels[].name | select(startswith("queue"))] | join(",")')"
    printf '#%s\t%s\thead %s\t%s\n' "$pr" "$labels" "${head:0:12}" \
      "$(queue_head_ok "$marker" "$head" && echo 'reviewed head is the current head' || echo "STALE (reviewed ${marker:0:12})")"
  done
}

## A user timer runs with no login session only under lingering: `loginctl enable-linger` (set on omen
## 2026-10-30; `loginctl show-user $USER -p Linger` says yes). The timer runs in a checkout of its own: a gate switches the tree, and two target-producing gates
## never share a checkout (AGENTS.md). The bootstrap takes the lock BEFORE it moves the tree.
queue_install() {
  local wt="$ROOT" unit="$HOME/.config/systemd/user"
  [ "$(basename "$wt")" = queue ] && [ "$(basename "$(dirname "$wt")")" = .worktrees ] ||
    die "run --install from the dedicated checkout .worktrees/queue, not $wt"
  mkdir -p "$unit" "$wt/target/queue" || die "cannot create $unit"
  cat > "$unit/alatyr-queue.service" <<EOF
[Unit]
Description=Alatyr compiler merge queue, one pass (scripts/queue.sh, #1127)

[Service]
Type=oneshot
WorkingDirectory=$wt
Environment=PATH=/run/current-system/sw/bin:/etc/profiles/per-user/%u/bin:%h/.nix-profile/bin
Environment=QUEUE_LOCK_HELD=1
ExecStart=/run/current-system/sw/bin/flock -n -o $wt/target/queue/lock /run/current-system/sw/bin/bash -c 'exec >> target/queue/queue.log 2>&1; if [ -e "$(git rev-parse --absolute-git-dir)/MERGE_HEAD" ]; then echo "queue: #1423 — an unfinished merge was left here at $(git rev-parse HEAD); aborting before the pass"; git merge --abort 2>/dev/null || git merge --quit 2>/dev/null || true; fi; git fetch -q origin main && { git switch -q --detach refs/remotes/origin/main || { echo "queue: #1423 — switch refused, hard-resetting to $(git rev-parse refs/remotes/origin/main)"; git reset --hard -q refs/remotes/origin/main || { echo "queue: bootstrap FAILED — the checkout cannot reach refs/remotes/origin/main"; exit 1; }; }; } && git show refs/remotes/origin/main:scripts/queue.sh > target/queue/queue-run.sh && nix build --inputs-from . nixpkgs#gh -o target/queue/gh-tool && PATH="\$\$PWD/target/queue/gh-tool/bin:\$\$PATH" exec bash target/queue/queue-run.sh --once || { echo "queue: bootstrap failed (rc \$\$?)"; exit 1; }'
TimeoutStartSec=infinity
EOF
  cat > "$unit/alatyr-queue.timer" <<EOF
[Unit]
Description=Run the Alatyr merge queue 15 minutes after the previous pass ends

[Timer]
OnBootSec=5min
OnUnitInactiveSec=15min

[Install]
WantedBy=timers.target
EOF
  systemctl --user daemon-reload && systemctl --user enable --now alatyr-queue.timer &&
    systemctl --user list-timers alatyr-queue.timer --no-pager
}

case "${1:-}" in
  --self-test) queue_self_test ;;
  --enqueue)   shift; [ $# -gt 0 ] || die "--enqueue needs PR numbers"; queue_enqueue "$@" ;;
  --status)    queue_status ;;
  --accept-promotion) shift; [ $# = 2 ] || die "--accept-promotion N=SHA \"<one sentence>.\""; queue_accept_promotion "$@" ;;
  --once)
    ## Only in the dedicated checkout (a pass detaches and switches the tree), and only from a copy
    ## under target/queue/ (a switch rewrites scripts/queue.sh under the running bash, the #1093 hazard).
    [ "$(basename "$ROOT")" = queue ] && [ "$(basename "$(dirname "$ROOT")")" = .worktrees ] ||
      [ "${ALATYR_QUEUE_ANY_CHECKOUT:-0}" = 1 ] || die "--once runs in .worktrees/queue, not $ROOT"
    case "$(basename "$SELF")" in
      queue-run-once-*.sh) trap 'rm -f "$SELF"' EXIT ;;
      *) mkdir -p "$QDIR" && cp "$SELF" "$QDIR/queue-run-once-$$.sh" || die "cannot copy myself to $QDIR"
         exec bash "$QDIR/queue-run-once-$$.sh" --once ;;
    esac
    cd "$ROOT" && queue_once ;;
  --install)   queue_install ;;
  *) sed -n '/^# ## Usage/,/^set -u/p' "$SELF" | sed -e 's/^# \{0,1\}//' -e '$d'; exit 2 ;;
esac

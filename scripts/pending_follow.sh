#!/usr/bin/env bash
# scripts/pending_follow.sh — the merge queue's pending baselines follow, as a gate reads it (#2079).
#
# Why this exists. A landing moves the baselines its gate measured past: the xbackend line by the
# coverage it added (#1383, #1526), the IR floors it grew (#1957), the x86 legacy ceilings it lowered
# (#2044). Since #2074 the queue pushes the gated object ALONE and the next merge it composes onto
# that object carries the follow inside the merge commit (scripts/land.sh `--follow-into-merge`).
# Until that merge lands, main's committed baselines lag by one follow. For the floors that is slack;
# for the xbackend baseline it is a red gate: every gate on main counts the landed coverage as
# existing paths and finds the line GREW past a baseline that never saw it (#1309). So the queue
# publishes the pending follow on origin, refs/queue/pending-follow, and every gate whose BASE is the
# gated object reads its baselines moved by exactly that follow, with the arithmetic the follow
# commit and the carrying merge use (land.sh fm_follow_texts: xb_follow_baseline_text,
# fl_follow_text). The gate's own numbers are then judged against the line main will hold once the
# follow lands, never a looser one: the moves are the gated object's measured moves, nothing else.
#
# What counts as the gate's base: `git merge-base <remote>/main HEAD` (else `main`), the order
# scripts/xbackend_diff.sh resolves its own --base in. A follow of any other object is not applied:
# a tree on an older main never contained the landing, one on a newer main contains its follow.
# A tree that already moves a file the follow moves (the carrying merge itself, a stack composed on
# it) is not applied twice.
#
# Usage:
#   scripts/pending_follow.sh --resolve <dir>
#       Prints exactly one line, `pending follow applied: <gated sha>` (the moved baselines are then
#       under <dir>/scripts/, for the ratchets to read) or `pending follow applied: none (<why>)`.
#       Exit 0 either way. Exit 1 when the published follow does not read as one (the gate REFUSES
#       before any stage: the queue published it, so it is infrastructure, never the PR's fault, and
#       it is never taken for "none"). Exit 2 on bad usage.
#       ALATYR_PENDING_FOLLOW_REMOTE (default origin) names the remote. A remote that cannot be read
#       applies nothing and says so: the committed baselines, the strict reading.
#   scripts/pending_follow.sh --self-test
#       planted repositories with a bare origin: a follow on the base is applied, one on another
#       object is ignored, a malformed one refuses, no ref is none, a tree that carries it is none.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REF=refs/queue/pending-follow

## pf_resolve DIR -> the one `pending follow applied:` line; 0, or 1 (refused: the reasons printed)
pf_resolve() {
  local dir="$1" remote="${ALATYR_PENDING_FOLLOW_REMOTE:-origin}" base ls rc sha out
  rm -rf "$dir" "$dir.msg"
  base="$(git -C "$ROOT" merge-base "$remote/main" HEAD 2>/dev/null || git -C "$ROOT" merge-base main HEAD 2>/dev/null)"
  ls="$(git -C "$ROOT" ls-remote --exit-code "$remote" "$REF" 2>/dev/null)"; rc=$?
  if [ "$rc" = 2 ]; then echo "pending follow applied: none (no $REF on $remote)"; return 0; fi
  if [ "$rc" != 0 ]; then
    echo "pending follow applied: none ($remote could not be read, rc=$rc: the committed baselines hold, the strict reading)"
    return 0
  fi
  sha="$(printf '%s\n' "$ls" | awk -v r="$REF" '$2 == r { print $1 }')"
  case "$sha" in *[!0-9a-f]*|'') echo "  REFUSE: $remote answered no object for $REF"; return 1 ;; esac
  [ "${#sha}" = 40 ] || { echo "  REFUSE: $remote answered '$sha' for $REF, not a full sha"; return 1; }
  if [ -z "$base" ]; then
    echo "pending follow applied: none (this tree has no merge base with $remote/main: nothing is its base)"; return 0
  fi
  if ! git -C "$ROOT" fetch --quiet --no-tags "$remote" "+$REF:$REF" 2>/dev/null; then
    echo "pending follow applied: none ($REF could not be fetched from $remote: the committed baselines hold, the strict reading)"
    return 0
  fi
  [ "$(git -C "$ROOT" rev-parse -q --verify "$REF" 2>/dev/null)" = "$sha" ] &&
    [ "$(git -C "$ROOT" cat-file -t "$sha" 2>/dev/null)" = commit ] ||
    { echo "  REFUSE: $REF on $remote is not the commit $sha it named"; return 1; }
  mkdir -p "$(dirname "$dir")" && git -C "$ROOT" log -1 --format=%B "$sha" > "$dir.msg" ||
    { echo "  REFUSE: could not read the message of $sha"; return 1; }
  out="$(bash "$ROOT/scripts/land.sh" --pending-baselines "$dir.msg" "$base" "$dir" 2>&1)"; rc=$?
  case "$rc" in
    0) printf '%s\n' "$out" | grep -v '^pending-baselines: ' | sed 's/^/  /'
       printf '  %s\n' "$(printf '%s\n' "$out" | grep '^pending-baselines: applied ' | sed 's/^pending-baselines: //')"
       echo "pending follow applied: $(git -C "$ROOT" log -1 --format=%s "$sha" | sed 's/^queue: pending follow of //')" ;;
    4) echo "pending follow applied: none ($(printf '%s\n' "$out" | sed -n 's/^pending-baselines: none — //p' | head -n 1))" ;;
    *) printf '%s\n' "$out" | sed 's/^/  /'
       echo "  REFUSE: the pending follow $sha on $remote does not read (land.sh --pending-baselines rc=$rc)"
       rm -rf "$dir"; return 1 ;;
  esac
}

pf_self_test() {
  local t n=0 bad="" here="$PWD" g l out rc held xb
  t="$(mktemp -d)" || return 1
  ck() { n=$((n + 1)); [ "$2" = 0 ] || bad="$bad $1"; }
  export GIT_AUTHOR_NAME=pf GIT_AUTHOR_EMAIL=pf@example.invalid GIT_COMMITTER_NAME=pf GIT_COMMITTER_EMAIL=pf@example.invalid
  held="$(printf '%s\n' 'ir src ratchet: src/ and lib/ builder coverage at or above the baseline (src=4022 lib=218)' \
    'ir targets gate: all four backends lower from the shared IR, at or above the baseline' \
    'x86 legacy gate: every set at or below its legacy ceiling (src=1772 lib=962 corpus=2278 refused=921)')"
  xb='xbackend diff: paths=906 rows=2487 sources=2383 hw-defined=8 raw-escape=0 target-na=6 quiet=0 attributed=0 unexplained=0 new-paths=1 new-rows=3 x86fix-paths=0 x86fix-rows=0'
  ## The landing gated G and deferred this follow: one xbackend path and a src floor.
  pfmsg() { # gated -> the message the queue publishes
    printf 'queue: pending follow of %s\n\nBaselines-follow: %s (the landing of #7, #2074)\n' "$1" "$1"
    { printf '%s\n' "$held"; echo "$xb"; echo 'ir src ratchet: NOTE — src/ GREW its builder coverage 4022 -> 4030; raise the floor when landing.'; } | sed 's/^/  /'
  }
  pfpub() { # message-file -> pushes it as the ref, a parentless commit on the empty tree
    git -C "$t/w" push -q -f origin "$(git -C "$t/w" commit-tree "$(git -C "$t/w" hash-object -w -t tree /dev/null)" < "$1"):$REF"
  }
  ( set -e
    git init -q --bare "$t/origin.git"
    git init -q "$t/w"; cd "$t/w"
    mkdir -p scripts
    cp "$ROOT/scripts/land.sh" "$ROOT/scripts/attribution.sh" "$ROOT/scripts/pending_follow.sh" scripts/
    printf 'paths=906\nrows=2487\nhw-defined=8\nraw-escape=0\ntarget-na=6\nunexplained=0\n' > scripts/xbackend_diff.baseline
    printf 'src=4022\n## lib-coverage-ok: #1084 — planted: an ack the follow keeps.\nlib=218\n' > scripts/ir_census.src.baseline
    printf 'x86_64=4644\naarch64=2663\nriscv64=2663\nwasm=2094\n' > scripts/ir_census.targets.baseline
    printf '# planted prose.\nsrc=1772\nlib=962\ncorpus=2278\nrefused=921\n' > scripts/ir_census.x86legacy.baseline
    git add -A; git commit -q -m 'chore: base'; git branch -M main
    git remote add origin "$t/origin.git"; git push -q origin main; git fetch -q origin
    git switch -q -c lane; echo x > other; git add other; git commit -q -m 'feat: a lane on the gated object'
  ) || { rm -rf "$t"; echo "pending_follow self-test: could not build the planted repository" >&2; return 1; }
  cd "$t/w" || return 1
  g="$(git rev-parse main)"; l="$(git rev-parse lane)"
  r() { out="$(bash scripts/pending_follow.sh --resolve "$t/w/target/pf")"; rc=$?; }
  # No ref on origin: none, and nothing written.
  r; [ "$rc" = 0 ] && [ "$out" = "pending follow applied: none (no $REF on origin)" ] && [ ! -e "$t/w/target/pf" ]
  ck "no-ref-was-not-none($out)" $?
  # A follow on the gate's base: applied, by exactly its lines, every other line and ack kept.
  pfmsg "$g" > "$t/m-g"; pfpub "$t/m-g"
  r; [ "$rc" = 0 ] && [ "$(printf '%s\n' "$out" | grep -c '^pending follow applied: ')" = 1 ] &&
    [ "$(printf '%s\n' "$out" | tail -n 1)" = "pending follow applied: $g" ] &&
    [ "$(tr '\n' ' ' < target/pf/scripts/xbackend_diff.baseline)" = 'paths=907 rows=2490 hw-defined=8 raw-escape=0 target-na=6 unexplained=0 ' ] &&
    [ "$(tr '\n' ' ' < target/pf/scripts/ir_census.src.baseline)" = 'src=4030 ## lib-coverage-ok: #1084 — planted: an ack the follow keeps. lib=218 ' ] &&
    [ ! -e target/pf/scripts/ir_census.targets.baseline ] && [ ! -e target/pf/scripts/ir_census.x86legacy.baseline ]
  ck "follow-on-the-base-was-not-applied($out)" $?
  # A follow of another object (here the lane's own head, which is no gate's base): ignored.
  pfmsg "$l" > "$t/m-l"; pfpub "$t/m-l"
  r; [ "$rc" = 0 ] && [ "${out#pending follow applied: none (it is the follow of $l}" != "$out" ] && [ ! -e target/pf ]
  ck "follow-on-another-object-was-not-ignored($out)" $?
  # Malformed: no section, or a line that does not read. Refused, never read as none.
  printf 'queue: pending follow of %s\n\nno section here\n' "$g" > "$t/m-bad"; pfpub "$t/m-bad"
  r; [ "$rc" = 1 ] && ! printf '%s\n' "$out" | grep -q '^pending follow applied: ' && [ ! -e target/pf ]
  ck "malformed-follow-did-not-refuse($out)" $?
  sed 's/new-rows=3 /new-rows=x /' "$t/m-g" > "$t/m-bad2"; pfpub "$t/m-bad2"
  r; [ "$rc" = 1 ] && ! printf '%s\n' "$out" | grep -q '^pending follow applied: '
  ck "follow-with-an-unreadable-xbackend-line-did-not-refuse($out)" $?
  # A tree that carries the follow already (the next merge, a stack on it): not applied twice.
  pfpub "$t/m-g"
  printf 'paths=907\nrows=2490\nhw-defined=8\nraw-escape=0\ntarget-na=6\nunexplained=0\n' > scripts/xbackend_diff.baseline
  r; [ "$rc" = 0 ] && [ "${out#pending follow applied: none (this tree}" != "$out" ] && [ ! -e target/pf ]
  ck "follow-applied-twice-on-a-tree-that-carries-it($out)" $?
  git checkout -q -- scripts/xbackend_diff.baseline
  cd "$here"; rm -rf "$t"; unset -f ck pfmsg pfpub r
  unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
  if [ -n "$bad" ] || [ "$n" != 6 ]; then
    echo "*** pending_follow self-test: FAILED ($n checks, expected 6):$bad ***"; return 1
  fi
  echo "ok   pending_follow self-test: $n checks — a pending follow on the gate's base is applied by exactly its"
  echo "     lines, one of another object is ignored, a malformed one refuses, no ref and a carried one are none (#2079)"
}

case "${1:-}" in
  --resolve) [ "$#" = 2 ] || { echo "usage: $0 --resolve <dir>" >&2; exit 2; }; pf_resolve "$2"; exit $? ;;
  --self-test) pf_self_test; exit $? ;;
  *) sed -n '2,/^set -u/p' "$0" | sed -e 's/^# \{0,1\}//' -e '$d'; exit 2 ;;
esac

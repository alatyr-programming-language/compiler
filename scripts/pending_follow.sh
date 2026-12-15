#!/usr/bin/env bash
# scripts/pending_follow.sh — the deferred xbackend follow, as a gate reads it from history (#2079).
#
# Why this exists. A landing moves the xbackend baseline by the coverage its gate admitted beside the
# line (new-paths/new-rows, x86fix rows; #1383, #1526). Since #2074/#2079 the merge queue pushes the
# gated object G ALONE and the next merge it composes onto G carries that move inside the merge commit
# (`Baselines-follow: <G>`, scripts/land.sh --follow-into-merge, checked by land.sh follow_merge_ok).
# Until then main's committed xbackend baseline lags G's measurement, and a gate whose base is G counts
# G's admitted coverage as existing paths: its ratchet goes red although the change under test added
# nothing (#1309).
#
# The rule (the integrator's, #2099 review): a gate's verdict depends only on PROTECTED, reproducible
# sources — the tree under test and origin/main's history. Never on a ref any pusher can force
# (refs/queue/* has no ruleset), and never on anything fetched while the gate runs. So:
#
#   1. The tree under test carries its own line (its baseline differs from its base's: the queue's
#      carrying merge, a stack on it, a re-measurement): nothing is applied. The numbers are printed,
#      and the carrying merge named when there is one.
#   2. Else, origin/main's history carries the follow of the base B: the commit on its first-parent
#      chain whose first parent is B is either a merge with a `Baselines-follow: <B>` section that
#      land.sh follow_merge_ok accepts, or the old follow commit on B (`chore(gates): baselines follow
#      the landing of …`, touching only baseline files). Its xbackend baseline is the line this gate is
#      held to — the line main has held since. A carrier that does not check REFUSES (rc 1): history
#      itself is broken, and the gate must not guess.
#   3. Else nothing in history carries a follow of B (the window between G landing and the merge that
#      carries it, or a base with nothing to follow): nothing is applied, the committed line holds, and
#      B is recorded as a WINDOW base. Should the ratchet then go red, `--window` asks the one question
#      that tells the lag from a fault: does the same measurement hold with `--base B^1` — the view
#      B's own gate had, which admitted B's coverage beside the line? Yes: the red is only B's move not
#      yet in history, class `baseline` (a re-gate after the carrying merge lands answers green). No:
#      the red is the tree's own, class `pr`. Only a classification: nothing is applied, the stage stays
#      red. Its one blind spot is a change that worsens a fixture B itself added; the queue's gate, on
#      the carrying merge, judges that exactly.
#
# The ref and origin/main as read: the remote-tracking ref `refs/remotes/origin/main` as it is in this
# checkout, by its full name (ALATYR_PENDING_FOLLOW_MAIN overrides) — a short `origin/main` would resolve
# a pushed tag of that name first — never fetched here; the name and its sha are printed, so the
# verdict is re-derivable from the log.
# One consumer: only the xbackend stage (part `corpus`) reads the line, so the parts of a parts run
# cannot disagree on it. The IR floors and x86 legacy ceilings are not read here: lagging, they are
# only looser, and the queue's gate reads them from the carrying merge itself (#2074).
#
# Usage:
#   scripts/pending_follow.sh --resolve <dir>
#       Prints `pending follow: base <B> …`, a numbers line when a line differs from B's, and exactly
#       one `pending follow applied: <carrier sha> (…)` or `pending follow applied: none (…)`. When
#       applied, the line is at <dir>/scripts/xbackend_diff.baseline; for a window base <dir>/window
#       holds B. Exit 0 either way; 1 when a carrier on origin/main does not check (refuse).
#   scripts/pending_follow.sh --window <dir> <manifest> <baseline> <log>
#       After a red ratchet: 0 and one `xbackend window:` line saying class baseline when <dir> marks a
#       window base and the ratchet holds with --base <B^1>; 1 (and the line saying why) otherwise.
#       ALATYR_PENDING_FOLLOW_XB overrides the xbackend_diff command (the self-test's probe).
#   scripts/pending_follow.sh --self-test
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
XB=scripts/xbackend_diff.baseline
PF_FILES="$XB scripts/ir_census.src.baseline scripts/ir_census.targets.baseline scripts/ir_census.x86legacy.baseline"
PF_FOLLOW_SUBJECT='chore(gates): baselines follow the landing of '

pf_nums() { awk -F= '$1 == "paths" { p = $2 } $1 == "rows" { r = $2 } END { print (p == "" ? "?" : p) " " (r == "" ? "?" : r) }'; }
## pf_move FROM-TEXT TO-TEXT SOURCE -> `  scripts/xbackend_diff.baseline: paths A -> A', rows R -> R' (SOURCE)`
pf_move() {
  local a b
  read -r a1 a2 <<< "$(printf '%s\n' "$1" | pf_nums)"; read -r b1 b2 <<< "$(printf '%s\n' "$2" | pf_nums)"
  echo "  $XB: paths $a1 -> $b1, rows $a2 -> $b2 ($3)"
}
## pf_child B TIP -> the commit on TIP's first-parent chain whose first parent is B; 1 none
pf_child() {
  local c
  c="$(git -C "$ROOT" rev-list --first-parent --reverse "$1..$2" 2>/dev/null | head -n 1)"
  [ -n "$c" ] && [ "$(git -C "$ROOT" rev-parse -q --verify "$c^1" 2>/dev/null)" = "$1" ] && echo "$c"
}
## pf_later B TIP -> the oldest commit on TIP's first-parent chain after B whose message has a
## `Baselines-follow: <B>` section; nothing when none has (#2074: carried on a main that moved past B)
pf_later() {
  local c
  for c in $(git -C "$ROOT" rev-list --first-parent --reverse "$1..$2" 2>/dev/null); do
    git -C "$ROOT" log -1 --format=%B "$c" | grep -q "^Baselines-follow: $1\\( \\|\$\\)" && { echo "$c"; return 0; }
  done
  return 0
}
## pf_carrier C B -> 0 C carries B's follow (prints merge|commit), 3 it carries none, 1 it claims one that
## does not check (the reasons printed)
pf_carrier() {
  local c="$1" b="$2" np out rc f
  np="$(git -C "$ROOT" rev-list --parents -n 1 "$c" | wc -w | tr -d ' ')"
  if git -C "$ROOT" log -1 --format=%B "$c" | grep -q "^Baselines-follow: $b\( \|$\)"; then
    out="$(cd "$ROOT" && bash scripts/land.sh --follow-merge-ok "$c" 2>&1)"; rc=$?
    [ "$rc" = 0 ] && { echo merge; return 0; }
    printf '%s\n' "$out" | sed 's/^/  /'
    echo "  REFUSE: $c on origin/main carries a follow of $b that land.sh follow_merge_ok does not accept (rc=$rc)"
    return 1
  fi
  [ "$np" = 2 ] || return 3   # the old follow commit has exactly one parent, the base
  case "$(git -C "$ROOT" log -1 --format=%s "$c")" in "$PF_FOLLOW_SUBJECT"*) ;; *) return 3 ;; esac
  for f in $(git -C "$ROOT" diff --name-only "$b" "$c"); do
    case " $PF_FILES " in *" $f "*) ;; *)
      echo "  REFUSE: $c on origin/main is titled a baselines follow of $b but changes $f"; return 1 ;;
    esac
  done
  echo commit
}

pf_resolve() { # dir -> 0, 1 refuse
  local dir="$1" ref="${ALATYR_PENDING_FOLLOW_MAIN:-refs/remotes/origin/main}" tip base c kind rc tree btxt ctxt
  rm -rf "$dir"; mkdir -p "$dir" || { echo "  REFUSE: could not make $dir"; return 1; }
  tip="$(git -C "$ROOT" rev-parse -q --verify "$ref^{commit}" 2>/dev/null)"
  if [ -z "$tip" ]; then
    echo "pending follow applied: none ($ref does not resolve here: the committed line holds)"; return 0
  fi
  base="$(git -C "$ROOT" merge-base "$tip" HEAD 2>/dev/null)"
  if [ -z "$base" ]; then
    echo "pending follow applied: none (HEAD has no merge base with $ref $tip: the committed line holds)"; return 0
  fi
  echo "pending follow: base $base (merge-base of HEAD $(git -C "$ROOT" rev-parse HEAD) and $ref $tip)"
  btxt="$(git -C "$ROOT" show "$base:$XB" 2>/dev/null)"
  ## 1. The tree carries its own line.
  if [ "$(git -C "$ROOT" hash-object "$ROOT/$XB" 2>/dev/null)" != "$(git -C "$ROOT" rev-parse -q --verify "$base:$XB" 2>/dev/null)" ]; then
    tree="this tree moves it itself"
    c="$(pf_child "$base" HEAD)" && git -C "$ROOT" log -1 --format=%B "$c" | grep -q "^Baselines-follow: $base\( \|$\)" &&
      tree="carried in this tree by $c"
    pf_move "$btxt" "$(cat "$ROOT/$XB")" "$tree"
    echo "pending follow applied: none (this tree carries its own xbackend line: $tree)"; return 0
  fi
  ## 2. origin/main's history carries the follow of the base: its first-parent child, or (#2074) the
  ##    first later merge on that chain whose section names the base — the follow rode in the next
  ##    merge on a main that moved past the base (land.sh follow_merge_ok then holds the xbackend move
  ##    to the line the base itself had).
  c="$(pf_child "$base" "$tip")"; rc=3
  if [ -n "$c" ]; then
    kind="$(pf_carrier "$c" "$base")"; rc=$?
  fi
  if [ "$rc" = 3 ] && c2="$(pf_later "$base" "$tip")" && [ -n "$c2" ] && [ "$c2" != "$c" ]; then
    c="$c2"; kind="$(pf_carrier "$c" "$base")"; rc=$?
  fi
  if [ -n "$c" ]; then
    [ "$rc" = 1 ] && { printf '%s\n' "$kind"; rm -rf "$dir"; return 1; }
    if [ "$rc" = 0 ]; then
      ctxt="$(git -C "$ROOT" show "$c:$XB" 2>/dev/null)"
      if [ "$ctxt" != "$btxt" ]; then
        mkdir -p "$dir/scripts" && printf '%s\n' "$ctxt" > "$dir/$XB" || { echo "  REFUSE: could not write $dir/$XB"; return 1; }
        pf_move "$btxt" "$ctxt" "from $c:$XB, the follow $kind of $base on $ref"
        echo "pending follow applied: $c (the follow of $base, carried on $ref by the $kind $c)"; return 0
      fi
      echo "pending follow applied: none ($c on $ref carries the follow of $base, and it moves no xbackend line)"; return 0
    fi
  fi
  ## 3. Nothing in history carries it: a window base.
  printf '%s\n' "$base" > "$dir/window"
  if [ "$base" = "$tip" ]; then
    echo "pending follow applied: none (nothing on $ref carries a follow of its tip $base yet: the committed line holds)"
  else
    echo "pending follow applied: none (no commit on $ref carries a follow of $base: the committed line holds)"
  fi
}

pf_window() { # dir manifest baseline log -> 0 class baseline, 1 not
  local dir="$1" b p rc
  [ -s "$dir/window" ] || { echo "xbackend window: none (the base's follow is in this tree or in history): the red is this tree's"; return 1; }
  b="$(cat "$dir/window")"
  p="$(git -C "$ROOT" rev-parse -q --verify "$b^1" 2>/dev/null)" ||
    { echo "xbackend window: $b has no first parent to hold the measurement against: the red is this tree's"; return 1; }
  ${ALATYR_PENDING_FOLLOW_XB:-bash "$ROOT/scripts/xbackend_diff.sh"} --ratchet --base "$p" --baseline "$3" "$2" > "$4" 2>&1; rc=$?
  if [ "$rc" = 0 ]; then
    echo "xbackend window: the ratchet holds with --base $p (the view $b's own gate had): the red is only $b's own move, not on origin/main yet — class baseline (#2079)"
    return 0
  fi
  echo "xbackend window: the ratchet is red with --base $p too (rc=$rc, $4): the red is this tree's"
  return 1
}

pf_self_test() {
  local t n=0 bad="" here="$PWD" b0 g m mx fc lane out rc held xb fake
  t="$(mktemp -d)" || return 1
  ck() { n=$((n + 1)); [ "$2" = 0 ] || bad="$bad $1"; }
  export GIT_AUTHOR_NAME=pf GIT_AUTHOR_EMAIL=pf@example.invalid GIT_COMMITTER_NAME=pf GIT_COMMITTER_EMAIL=pf@example.invalid
  held="$(printf '%s\n' 'ir src ratchet: src/ and lib/ builder coverage at or above the baseline (src=4022 lib=218)' \
    'ir targets gate: all four backends lower from the shared IR, at or above the baseline' \
    'x86 legacy gate: every set at or below its legacy ceiling (src=1772 lib=962 corpus=2278 refused=921)')"
  xb='xbackend diff: paths=906 rows=2487 sources=2383 hw-defined=8 raw-escape=0 target-na=6 quiet=0 attributed=0 unexplained=0 new-paths=1 new-rows=3 x86fix-paths=0 x86fix-rows=0'
  ( set -e
    git init -q "$t/w"; cd "$t/w"
    mkdir -p scripts
    cp "$ROOT/scripts/land.sh" "$ROOT/scripts/attribution.sh" "$ROOT/scripts/pending_follow.sh" scripts/
    printf 'paths=906\nrows=2487\nhw-defined=8\nraw-escape=0\ntarget-na=6\nunexplained=0\n' > scripts/xbackend_diff.baseline
    printf 'src=4022\nlib=218\n' > scripts/ir_census.src.baseline
    printf 'x86_64=4644\naarch64=2663\nriscv64=2663\nwasm=2094\n' > scripts/ir_census.targets.baseline
    printf '# planted prose.\nsrc=1772\nlib=962\ncorpus=2278\nrefused=921\n' > scripts/ir_census.x86legacy.baseline
    git add -A; git commit -q -m 'chore: base'; git branch -M main; git tag b0
    git switch -q -c m7; echo a > a.al; git add a.al; git commit -q -m 'feat: member 7'
    git switch -q main; git merge -q --no-ff -m 'merge #7: planted' m7; git tag g   # G: gated, its move deferred
    git switch -q -c m8 b0; echo b > b.al; git add b.al; git commit -q -m 'feat: member 8'
    git switch -q --detach g; git merge -q --no-ff -m 'merge #8: planted' m8; git tag m0
    git switch -q -c lane g; echo x > lane.txt; git add lane.txt; git commit -q -m 'feat: a lane on G'
  ) >/dev/null 2>&1 || { rm -rf "$t"; echo "pending_follow self-test: could not build the planted repository" >&2; return 1; }
  cd "$t/w" || return 1
  b0="$(git rev-parse b0)"; g="$(git rev-parse g)"; lane="$(git rev-parse lane)"
  { printf '%s\n' "$held"; echo "$xb"; } > "$t/lines"
  ## The carrying merge exactly as the queue builds it: land.sh --follow-into-merge on G.
  m="$(bash scripts/land.sh --follow-into-merge "$(git rev-parse m0)" "$t/lines" "$g" 8 2>/dev/null |
       sed -n 's/^follow-merge: commit \([0-9a-f]\{40\}\) paths+1 rows+3 floors+0$/\1/p')"
  r() { out="$(bash scripts/pending_follow.sh --resolve "$t/pf")"; rc=$?; }
  main_at() { git update-ref refs/remotes/origin/main "$1"; }
  # 1. Window: origin/main is G, nothing carries G's follow. A forged ref with a looser line is never read.
  git update-ref refs/queue/pending-follow "$(printf 'queue: pending follow of %s\n\nBaselines-follow: %s (forged)\n  %s\n' "$g" "$g" \
    "${xb/new-paths=1 new-rows=3/new-paths=50 new-rows=90}" | git commit-tree "$(git hash-object -w -t tree /dev/null)")"
  main_at "$g"; r
  [ "$rc" = 0 ] && [ "$(printf '%s\n' "$out" | tail -n 1)" = "pending follow applied: none (nothing on refs/remotes/origin/main carries a follow of its tip $g yet: the committed line holds)" ] &&
    [ "$(cat "$t/pf/window")" = "$g" ] && [ ! -e "$t/pf/$XB" ]
  ck "window-base-not-marked-or-a-forged-ref-was-read($out)" $?
  # 2. An older base: origin/main went on to the carrying merge. Its line is applied, numbers and source printed.
  [ -n "$m" ] && main_at "$m" && r
  [ "$rc" = 0 ] && [ "$(printf '%s\n' "$out" | tail -n 1)" = "pending follow applied: $m (the follow of $g, carried on refs/remotes/origin/main by the merge $m)" ] &&
    printf '%s\n' "$out" | grep -qxF "  $XB: paths 906 -> 907, rows 2487 -> 2490 (from $m:$XB, the follow merge of $g on refs/remotes/origin/main)" &&
    [ "$(head -n 2 "$t/pf/$XB" | tr '\n' ' ')" = 'paths=907 rows=2490 ' ] && [ ! -e "$t/pf/window" ]
  ck "older-base-did-not-read-the-carrying-merge-from-history($out)" $?
  # 3. A carrier on origin/main that does not check (its line one path looser than the quoted move): refused.
  fake="$(git commit-tree "$(git ls-tree "$m" | sed "s/$(git rev-parse "$m:scripts")/$(
      { git ls-tree "$m:scripts" | grep -v xbackend_diff.baseline
        printf '100644 blob %s\txbackend_diff.baseline\n' "$(git show "$m:$XB" | sed 's/^paths=907$/paths=908/' | git hash-object -w --stdin)"; } | git mktree)/" | git mktree)" \
      -p "$g" -p "$(git rev-parse m8)" -m "$(git log -1 --format=%B "$m")")"
  main_at "$fake"; r
  [ "$rc" = 1 ] && ! printf '%s\n' "$out" | grep -q '^pending follow applied: ' && [ ! -e "$t/pf/$XB" ]
  ck "carrier-that-does-not-check-was-applied($out)" $?
  # 4. The old follow commit on G (idle fallback, a refused merge): applied the same way.
  git switch -q --detach g
  sed -i.b 's/^paths=906$/paths=907/; s/^rows=2487$/rows=2490/' scripts/xbackend_diff.baseline && rm -f scripts/xbackend_diff.baseline.b
  git commit -q -am 'chore(gates): baselines follow the landing of #7' -m body; fc="$(git rev-parse HEAD)"
  git switch -q lane; main_at "$fc"; r
  [ "$rc" = 0 ] && [ "$(printf '%s\n' "$out" | tail -n 1)" = "pending follow applied: $fc (the follow of $g, carried on refs/remotes/origin/main by the commit $fc)" ] &&
    [ "$(head -n 2 "$t/pf/$XB" | tr '\n' ' ')" = 'paths=907 rows=2490 ' ]
  ck "old-follow-commit-on-the-base-was-not-applied($out)" $?
  # 5. A first-parent child of the base that carries nothing: none, and a window base.
  main_at "$(git rev-parse m0)"; r
  [ "$rc" = 0 ] && [ "$(printf '%s\n' "$out" | tail -n 1)" = "pending follow applied: none (no commit on refs/remotes/origin/main carries a follow of $g: the committed line holds)" ] &&
    [ ! -e "$t/pf/$XB" ] && [ "$(cat "$t/pf/window")" = "$g" ]
  ck "child-that-carries-nothing-applied-something($out)" $?
  # 6. The tree under test carries the follow (the queue's carrying merge, gated on origin/main = G).
  git switch -q --detach "$m"; main_at "$g"; r
  [ "$rc" = 0 ] && [ "$(printf '%s\n' "$out" | tail -n 1)" = "pending follow applied: none (this tree carries its own xbackend line: carried in this tree by $m)" ] &&
    printf '%s\n' "$out" | grep -qxF "  $XB: paths 906 -> 907, rows 2487 -> 2490 (carried in this tree by $m)" &&
    [ ! -e "$t/pf/$XB" ] && [ ! -e "$t/pf/window" ]
  ck "tree-that-carries-its-line-was-applied-again-or-unnamed($out)" $?
  # 7–9. The window classification: it asks the ratchet with --base G^1, and only for a window base.
  git switch -q lane; main_at "$g"; r
  printf '#!/usr/bin/env bash\n[ "$2" = "--base" ] && [ "$3" = "%s" ]\n' "$b0" > "$t/xb-holds-on-b0"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$t/xb-red"
  out="$(ALATYR_PENDING_FOLLOW_XB="bash $t/xb-holds-on-b0" bash scripts/pending_follow.sh --window "$t/pf" mf bl "$t/wl")"; rc=$?
  [ "$rc" = 0 ] && [ "${out#xbackend window: the ratchet holds with --base $b0 }" != "$out" ]
  ck "window-red-of-the-base-move-alone-not-class-baseline($out)" $?
  out="$(ALATYR_PENDING_FOLLOW_XB="bash $t/xb-red" bash scripts/pending_follow.sh --window "$t/pf" mf bl "$t/wl")"; rc=$?
  [ "$rc" = 1 ]
  ck "window-red-of-the-tree-itself-called-class-baseline($out)" $?
  main_at "$m"; r
  out="$(ALATYR_PENDING_FOLLOW_XB="bash $t/xb-holds-on-b0" bash scripts/pending_follow.sh --window "$t/pf" mf bl "$t/wl")"; rc=$?
  [ "$rc" = 1 ]
  ck "red-against-a-follow-from-history-called-class-baseline($out)" $?
  # 11. #2074: main moved past G (an integrator commit X), and the next merge carried G's follow on X.
  #     A gate on G finds that merge further up the first-parent chain and reads its line.
  git switch -q --detach g; echo x > x.txt; git add x.txt; git commit -q -m 'chore: moved' -m body
  git merge -q --no-ff -m 'merge #8: planted' m8
  mx="$(bash scripts/land.sh --follow-into-merge "$(git rev-parse HEAD)" "$t/lines" "$g" 8 2>/dev/null |
       sed -n 's/^follow-merge: commit \([0-9a-f]\{40\}\) paths+1 rows+3 floors+0$/\1/p')"
  git switch -q lane; [ -n "$mx" ] && main_at "$mx" && r
  [ "$rc" = 0 ] && [ "$(git rev-parse "$mx^1^1")" = "$g" ] &&
    [ "$(printf '%s\n' "$out" | tail -n 1)" = "pending follow applied: $mx (the follow of $g, carried on refs/remotes/origin/main by the merge $mx)" ] &&
    [ "$(head -n 2 "$t/pf/$XB" | tr '\n' ' ')" = 'paths=907 rows=2490 ' ] && [ ! -e "$t/pf/window" ]
  ck "follow-carried-on-a-moved-main-not-read-from-history($out)" $?
  # 10. A pushed tag named origin/main (a short name outranks the remote-tracking ref) pointing at the
  #     carrying merge: never read; the remote-tracking ref (G, a window base) is, by its full name.
  main_at "$g"; git tag origin/main "$m" 2>/dev/null; r
  [ "$rc" = 0 ] && [ "$(printf '%s\n' "$out" | tail -n 1)" = "pending follow applied: none (nothing on refs/remotes/origin/main carries a follow of its tip $g yet: the committed line holds)" ] &&
    [ ! -e "$t/pf/$XB" ] && [ "$(cat "$t/pf/window")" = "$g" ]
  ck "a-tag-named-origin/main-was-read-instead-of-the-remote-tracking-ref($out)" $?
  git tag -d origin/main >/dev/null 2>&1
  cd "$here"; rm -rf "$t"; unset -f ck r main_at
  unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
  if [ -n "$bad" ] || [ "$n" != 11 ]; then
    echo "*** pending_follow self-test: FAILED ($n checks, expected 11):$bad ***"; return 1
  fi
  echo "ok   pending_follow self-test: $n checks — the line is the tree's or origin/main history's, never a ref's;"
  echo "     a carrier that does not check refuses; a window red is class baseline only when --base B^1 holds (#2079);"
  echo "     a follow carried on a main that moved past its base is read from history too (#2074)"
}

case "${1:-}" in
  --resolve) [ "$#" = 2 ] || { echo "usage: $0 --resolve <dir>" >&2; exit 2; }; pf_resolve "$2"; exit $? ;;
  --window) [ "$#" = 5 ] || { echo "usage: $0 --window <dir> <manifest> <baseline> <log>" >&2; exit 2; }
            pf_window "$2" "$3" "$4" "$5"; exit $? ;;
  --self-test) pf_self_test; exit $? ;;
  *) sed -n '2,/^set -u/p' "$0" | sed -e 's/^# \{0,1\}//' -e '$d'; exit 2 ;;
esac

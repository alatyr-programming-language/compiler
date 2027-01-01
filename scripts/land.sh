#!/usr/bin/env bash
# scripts/land.sh — the only path to `main`.
#
# ## Why a script and not a paragraph
#
# There is no CI. Nothing on GitHub runs the gate, so the merge button computes a NEW merge commit at
# the instant of the click, against whatever `main` is then — a tree no gate has ever seen. That is
# worse here than in an ordinary repository for one specific reason: `scripts/corpus.manifest` is a
# whole-tree behaviour oracle, and so are the fixpoint and `idiom_gate.sh`. Two independently green
# pull requests can merge textually clean into a tree whose manifest matches NEITHER of them, and
# nothing would notice until someone ran the gate by hand, days and several merges later, bisecting to
# a merge commit rather than to a change.
#
# So: the object that is gated is the object that is published, by identity. Nothing is re-derived
# between the gate and the push.
#
# ## Why the phases are not chained
#
# A destructive action must never share an `&&` chain with its own verification. A failed fast-forward
# followed by a successful `git branch -D` once lost a lane's work, recovered only from dangling
# commits. `gh pr merge --delete-branch` is that same shape wearing a nicer name: a state change plus
# a deletion in one action, whose precondition is textual mergeability rather than a green gate. This
# script therefore prints a verdict between phases and stops; the push is a separate invocation and
# the branch deletion is a third, with `git merge-base --is-ancestor` as its own precondition.
#
# ## Usage
#
#   scripts/land.sh <pr-number> [--push] [--no-rewalk]
#       prepare + gate the merge, print the push command, stop; with --push, publish it if green.
#       --no-rewalk skips the ~160 s corpus re-walk that spot-checks a predicted oracle commit (below).
#   scripts/land.sh <pr-number> --screen
#       PHASES 0-2 only (preconditions, fetch, provenance, PR shape); merges nothing. Prints one line
#       `land-screen: pr=N head=SHA solo=yes|no link=<relation marker>` and exits 0 when the PR may be
#       merged; solo=yes when it carries an oracle file or a predicted delta, which is gated alone.
#       scripts/queue.sh (#1127) screens each queued PR this way before batching it.
#   scripts/land.sh <pr-number> --compose
#       #2149: PHASES 0-3 (preconditions, provenance, shape, the delta rebase, the merge and its
#       CHANGELOG and delta settles, the pending follow it carries) and stop, gating nothing. Prints
#       `land-compose: merged=<M> base=<B>`. The queue's runner route for a solo PR: M is gated on the
#       runner, and its oracle commit is made from that gate's artifact with --oracle-follow.
#   scripts/land.sh --oracle-follow <merge-sha> <manifest> <gate-log> <PR>
#       #2149: the gate log must hold one GREEN verdict, name only <merge-sha> as its gate object and
#       say `match by the declared delta`; then the one-file oracle commit O on the merge is made by the
#       same function as PHASE 6a (oracle_follow_make): the manifest must realise the merge's own delta
#       and be its result_sha256 byte for byte. Prints `oracle-follow: commit <O>`; moves no checkout.
#   scripts/land.sh --settle-append-only <path>...
#       PHASE 3's conflict settle alone, in a merge already in progress in this tree, for the queue's
#       batch composer (#1390). Settles scripts/e2e.sh with land_append_only_merge, only when every
#       hunk is a pure addition on both sides at one anchor; refuses every other path (CHANGELOG.md
#       among them: entries are changelog.d fragments, #1566) and every other hunk, leaving the merge
#       untouched for the caller to abort. Prints one sentence per settled path, for the merge message.
#   scripts/land.sh --normalize-registries
#       #1438: for the merge commit at HEAD, recompute the rows of the two `merge=union` registries both
#       parents changed (land_registry_merge); stages them and prints one sentence each, for the queue.
#   ALATYR_LAND_EXPECT_HEAD=<sha>  refuse unless the fetched PR head is exactly <sha> (the queue's
#                                  reviewed head)
#   scripts/land.sh --self-test          exercise the PR-shape, provenance and oracle-commit deciders
#                                        without GitHub or a merge
#   scripts/land.sh --follow-into-merge <merge-sha> <gate-lines> <gated-sha> <PR>...
#       #2074: rebuild <merge-sha>, composed on <gated-sha> or on a main that moved past it (then only
#       the lines still applying there, fm_lines_on), with the baselines the gate lines move
#       (the xbackend line since #2079, the IR floors, the x86 legacy ceilings) set inside the merge
#       commit, and a `Baselines-follow:` section quoting them; prints `follow-merge: commit <sha>
#       paths+N rows+M floors+K` or `follow-merge: none`. The queue's pending follow
#       (scripts/queue.sh). The provenance walk checks such a merge (follow_merge_ok).
#   scripts/land.sh --follow-merge-ok <merge-sha>
#       #2079: does <merge-sha> carry exactly the follow its `Baselines-follow:` section names
#       (follow_merge_ok)? 0 yes, 3 it carries none, 1 refused (the reasons printed). How a gate reads
#       a follow from origin/main's history (scripts/pending_follow.sh).
#   scripts/land.sh --baselines-follow <gated-sha> <gate-log> <PR>...   (also: --xbackend-follow)
#       PHASE 6c alone (#1383): when the gate log's `xbackend diff:` line reports new-paths/new-rows
#       or x86fix-paths/x86fix-rows (#1526), or its IR stage reports a floor that GREW (#1957), make
#       and check the one baselines commit on <gated-sha> — the xbackend baseline moved by their sum,
#       each grown IR floor set to the gate's figure — and print it; `none` otherwise.
#       A hand landing publishes that commit, never the gated object alone, unless it defers (below).
#
#   ALATYR_LAND_ACCEPT_BASE=<sha>  acknowledge, for this one run, that origin/main's tip <sha> did NOT
#                                  come through a pull request (see "PHASE 1 — provenance" below)
#   ALATYR_LAND_CARRY_FOLLOW=<dir> #2074: the pending-follow record in <dir> rides in this landing's
#                                  merge, before the gate (PHASE 3), or the landing is refused
#   ALATYR_LAND_DEFER_FOLLOW=<dir> #2074: PHASE 6c records this landing's follow in <dir> for the next
#                                  merge to carry, and publishes no follow commit (the queue's solo path)
#
# An intentional behaviour change that moves `scripts/corpus.manifest` is gated ONCE. The feature PR
# stays oracle-free and DECLARES the shift in `scripts/corpus.expected-delta` (written by
# `scripts/corpus_manifest.sh --emit-expected`, reviewed in the PR's diff, part of the gated object).
# When the gate on the merge is green and its corpus stage reports `match by the declared delta`,
# PHASE 6a commits the fresh manifest that run generated as a one-file oracle commit on top of the merge,
# proves it is that file byte for byte and touches nothing else, runs the `xbackend_diff.sh` ratchet on
# it, and publishes THAT object. The ratchet runs on the FRESH manifest, never on the committed one:
# while the oracle commit is still pending, the committed manifest still contains the rows that have
# demonstrably moved, so a ratchet run before it cannot see the improvement — it reports the old count
# unchanged through the whole gate and drops only after the oracle commit. Ordering is the assertion.
#
# The second full gate it replaces could only ever have differed from
# the first in those two manifest-reading checks; everything else the gate runs is a function of the
# source tree, and an oracle commit changes no source byte.
#
# A delta predicted against an older manifest (another delta PR's oracle commit landed first) is not
# refused for that alone: PHASE 2 rebases it onto BASE's manifest with `corpus_manifest.sh
# --rebase-delta` (#1264), and refuses only when a declared pair overlaps what moved, or when its rows
# do not rebuild its own result. PHASE 3 puts that rebased copy into the merge commit. Every delta PR
# edits the one `-merge` file, so PHASE 3 settles a conflict there; it also settles CHANGELOG.md when
# both sides only added `## Unreleased` bullets, or main opened a release heading there (#1312), and
# refuses every other conflict; on a clean merge too, a line the PR added that git filed under a release
# heading moves back to `## Unreleased` (#1319). The merge message says so, and the PR's branch is never
# rewritten. `scripts/queue.sh`'s batch composer settles the other append anchor, scripts/e2e.sh,
# through `--settle-append-only <path>`, so a batch whose members only append `run` rows composes
# instead of every second PR going back for a hand rebase (#1390); the queue writes no resolver of its own.
# The rebased rows are a hypothesis about main's code, not
# a fact (#1215), so PHASE 3b walks the corpus alone on the merge and refuses there when the walk does
# not realise them. The gate then reads the rebased delta as the merged tree's own file, and PHASE 6a
# commits what it realised.
#
# Without a delta file nothing changed: an oracle mismatch is a red gate, the merged tree is left
# detached for inspection, and the maintainer's separate oracle commit plus a complete second gate is
# the path (alatyr-integrate §4). `idiom.baseline` and `needle.baseline` always take that path.
#
# Run it from the integration checkout, inside `nix develop` (or it re-enters via `nix develop -c`).
# This helper fetches one selected PR snapshot and deliberately leaves it for alatyr-integrate §5;
# that procedure deletes the exact snapshot only after successful acceptance.
set -u

SELF="$0"
ROOT="$(cd "$(dirname "$SELF")/.." && pwd)"
## RUN FROM A COPY (#1093). bash reads a script incrementally, seeking through the file as it runs.
## PHASE 3 merges the PR into this tree, so a PR that edits scripts/land.sh would rewrite the file
## under the interpreter and execution would resume at a byte offset into different text. So the
## script re-executes itself from a private copy under target/ before doing anything; ROOT resolves
## to the same repository root from there. The version the integrator invoked governs this landing;
## a merged change to land.sh takes effect from the next one.
land_is_private_copy() { case "$(basename "$1")" in land-run-*.sh) return 0 ;; *) return 1 ;; esac; }
if ! land_is_private_copy "$SELF"; then
  mkdir -p "$ROOT/target" || { printf 'land: cannot create %s/target for the private copy\n' "$ROOT" >&2; exit 2; }
  LAND_COPY="$ROOT/target/land-run-$$.sh"
  cp "$SELF" "$LAND_COPY" || { printf 'land: cannot copy %s to %s\n' "$SELF" "$LAND_COPY" >&2; exit 2; }
  exec "${BASH:-bash}" "$LAND_COPY" "$@"
fi
land_is_private_copy "$SELF" && trap 'rm -f "$SELF"' EXIT   # never the tracked file
cd "$ROOT" || exit 2
REPO="${ALATYR_REPO:-alatyr-programming-language/compiler}"

say()  { printf '\n=== %s\n' "$*"; }
die()  { printf 'land: %s\n' "$*" >&2; exit 2; }
verdict() { printf '\n*** %s ***\n' "$*"; }
sha256_of() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

# A JSON or shell layer that escapes a newline one time too many leaves the two literal characters
# backslash+n in a one-line message. Existing main history contains this debt and is deliberately not
# rescanned here: landing checks the selected PR body and only the commits it introduces, so the check
# prevents new malformed records without rewriting or blocking on old ones. A real newline makes a
# literal \n in prose or a fenced example harmless; trailing transport newlines are not separators.
message_shape_check() {
  local object="$1"
  local message="$2"
  local normalized="$message"
  local literal_backslash_n='\n'
  local real_newline=$'\n'

  while [[ "$normalized" == *"$real_newline" ]]; do
    normalized="${normalized%"$real_newline"}"
  done
  if [[ "$normalized" == *"$literal_backslash_n"* &&
        "$normalized" != *"$real_newline"* ]]; then
    printf '  REFUSE: %s contains literal backslash-n as its only line separator\n' "$object"
    return 1
  fi
  return 0
}

land_message_shape_self_test() {
  local malformed prose fenced output rc

  malformed=$'Summary\\n\\nVerification\n'
  output="$(message_shape_check 'commit deadbeef' "$malformed" 2>&1)"
  rc=$?
  if [ "$rc" = 0 ]; then
    echo 'land self-test: malformed one-line message was accepted' >&2
    return 1
  fi
  case "$output" in
    *'commit deadbeef'*) ;;
    *)
      echo 'land self-test: malformed message did not name the offending object' >&2
      return 1
      ;;
  esac

  prose=$'Summary\n\nThe prose mentions literal \\n as data.\n\nVerification.\n'
  message_shape_check 'PR #prose' "$prose" || {
    echo 'land self-test: a formatted prose example was rejected' >&2
    return 1
  }
  fenced=$'Summary\n\n```text\nliteral \\n\n```\n\nVerification.\n'
  message_shape_check 'PR #fenced' "$fenced" || {
    echo 'land self-test: a formatted fenced example was rejected' >&2
    return 1
  }
  echo 'ok   land message-shape self-test: malformed body rejected; formatted literal examples accepted'
}

# ------------------------------------------------------------------------------------------------
# THE PR-SHAPE REFUSAL DECIDERS (issue #600).
#
# Each of these four is the ONLY thing standing between a malformed PR and a merge, and until this
# issue not one of them was exercised by anything: `--self-test` drove `message_shape_check` alone,
# so `land.sh --self-test` and `full.sh --self-test` both reported green with the oracle-mixing and
# seed-binary refusals turned into notes — measured on the parent. They are factored out here, out
# of PHASE 2's inline `if`s, for the same reason `fmt_classify` was in #599: a decision a self-test
# cannot call is a decision nothing can plant against.
#
# Each returns 0 to allow and 1 to refuse, prints its own REFUSE line, and reads only its
# arguments — no repository state — so the self-test drives the REAL decision without a merge, a
# network call, or a git object.
ORACLE_PATH_RE='^(scripts/corpus\.manifest|scripts/idiom\.baseline|scripts/needle\.baseline)$'

## A feature PR and an oracle regeneration are separate review objects.
pr_oracle_mix_check() { # changed-paths
  local oracle non_oracle
  oracle="$(printf '%s\n' "$1" | grep -E "$ORACLE_PATH_RE" || true)"
  non_oracle="$(printf '%s\n' "$1" | grep -Ev "$ORACLE_PATH_RE" | grep -v '^$' || true)"
  [ -n "$oracle" ] && [ -n "$non_oracle" ] || return 0
  echo "  REFUSE: this PR mixes an oracle path with non-oracle paths. The feature PR must be oracle-free;"
  echo "          the maintainer regenerates each affected oracle after the local merge in its own commit."
  return 1
}

## A reseed is the maintainer's act and its three-stage evidence is not a property of a diff.
pr_seed_binary_check() { # changed-paths
  printf '%s\n' "$1" | grep -qx 'seed/alatyr' || return 0
  echo "  REFUSE: the PR contains seed/alatyr. A reseed is the maintainer's act and its three-stage"
  echo "          evidence is not a property of a diff — GitHub renders it as 'Binary file not shown'."
  return 1
}

## The seed's promotion journal is append-only: never rewrite an entry to make an old hash resolve.
## Since #1130 the journal is `seed/HISTORY.md`, and `seed/VERSION` keeps only its header and the
## CURRENT SEED block. So the protected lines are every line of `seed/HISTORY.md`, plus the two
## `current-seed-*` lines and the `rs-ancestor:` line of `seed/VERSION`, which a PR never moves (a promotion is the integrator's,
## and it is landed by hand). The header prose of `seed/VERSION` is not history and may be edited.
pr_seed_version_append_only_check() { # changed-paths deleted-line-count
  printf '%s\n' "$1" | grep -qxE 'seed/(VERSION|HISTORY\.md)' || return 0
  case "${2:-0}" in ''|0) return 0 ;; esac
  echo "  REFUSE: the seed journal is append-only and this PR deletes ${2} protected line(s)."
  echo '          Protected means every line of seed/HISTORY.md (the dated promotion entries) and the'
  echo '          `current-seed-sha256`, `current-seed-version` and `rs-ancestor:` lines of seed/VERSION: rewriting them is'
  echo '          how an old hash is made to resolve. A new promotion entry is APPENDED to seed/HISTORY.md.'
  echo '          The ONE mutable line is `# spec-pin:` in seed/VERSION, which moves with the pin.'
  return 1
}

## The deletions the rule above PROTECTS, from `git diff` lines on stdin, given the file they come from.
## In seed/HISTORY.md every deleted line counts. In seed/VERSION only the two `current-seed-*` fields
## count, with the fixed `rs-ancestor:` provenance line: `# spec-pin:` is the CURRENT pin claim and moving the pin REQUIRES rewriting exactly that line
## (#1080 hit this when every deletion counted: one modified `spec-pin:` line, LAND REFUSED), and the
## header prose is description, not the journal.
pr_seed_version_protected_deletions() { # file ; deleted diff lines on stdin -> count of protected ones
  case "${1:-seed/VERSION}" in
    seed/HISTORY.md) grep -c '' ;;
    *) grep -cE '^-(current-seed-(sha256|version)|rs-ancestor):' ;;
  esac
}

## The xbackend baseline is the line the ratchet holds, and a PR that moves it blesses its own
## disagreement (#1019: `xb_ratchet` prints "do NOT raise the baseline" in prose, to a log, and
## nothing checks it). The landing moves it instead, in PHASE 6c, and only by the paths and rows the
## gate reported as newly covered — coverage added, never a disagreement on a path that had a test.
## One edit blesses nothing: a PR that changes this file alone and only LOWERS `paths`/`rows`. It makes
## the ratchet stricter, and its own gate measures the same tree against the lower line, so a number
## below the measurement is red. A lowering beside any other file stays refused: that PR's gate would
## not say which of the two moved the count.
## Defined up here so the self-test, which ends in `exit`, can reach it.
xb_baseline_only_lowers() { # old-text new-text -> 0 `paths`/`rows` fell or held, one fell, all else equal
  local k o n fell=0
  [ "$(printf '%s\n' "$1" | grep -Ev '^(paths|rows)=')" = "$(printf '%s\n' "$2" | grep -Ev '^(paths|rows)=')" ] || return 1
  for k in paths rows; do
    o="$(printf '%s\n' "$1" | sed -n "s/^$k=//p")"; n="$(printf '%s\n' "$2" | sed -n "s/^$k=//p")"
    ## Two lines of one key, an empty value or a non-number: unreadable, so not a lowering.
    case "$o" in ''|0?*|*[!0-9]*) return 1 ;; esac
    case "$n" in ''|0?*|*[!0-9]*) return 1 ;; esac
    [ "$n" -le "$o" ] || return 1
    [ "$n" = "$o" ] || fell=1
  done
  [ "$fell" = 1 ]
}
pr_xbackend_baseline_edit_check() { # changed-paths [old-text new-text] -> 0 clean, 1 REFUSE
  printf '%s\n' "$1" | grep -qx "scripts/xbackend_diff.baseline" || return 0
  if [ "$1" = scripts/xbackend_diff.baseline ] && xb_baseline_only_lowers "${2:-}" "${3:-}"; then
    echo "  xbackend baseline: this PR only lowers it, and changes nothing else"
    return 0
  fi
  echo "  REFUSE: this PR edits scripts/xbackend_diff.baseline. The baseline moves at landing"
  echo "          (scripts/land.sh PHASE 6c) by exactly the newly covered paths and rows the gate"
  echo "          printed; a PR that moves it by hand is blessing its own disagreement (#1019)."
  echo "          Only a PR that changes this one file, and only lowers paths= or rows=, may edit it."
  return 1
}

## Every issue the known deviations name is OPEN (#1126 S2). The gate holds the table's consistency
## and runs with no GitHub credentials (queue.sh strips them), so the one fact it cannot see, an
## issue's state, is checked here. The lines judged are the ones the PR adds (land_deviation_added_lines,
## #2177), read with `git diff`, never by running the PR's own scripts. A fix PR that closes an issue
## deletes its rows and its table line in the same PR, so a closed issue still in the table is a row that
## outlived its fix, or a fix that never came.
## Inputs: the table text and the open issue numbers, one per line. An empty open list is a failed query.
pr_deviation_issues_open_check() { # table-text open-numbers -> 0 clean, 1 REFUSE, 2 no answer
  [ -n "$1" ] || return 0
  [ -n "$2" ] || { echo "  REFUSE: the open-issue list is empty, so the known-deviation issues cannot be checked (not a pass)"; return 2; }
  local closed
  closed="$(printf '%s\n' "$1" | awk -F'\t' 'NR == FNR { O[$1] = 1; next } /^#/ || $0 == "" { next } !($1 in O) { printf " #%s", $1 }' \
    <(printf '%s\n' "$2") - )"
  [ -z "$closed" ] && return 0
  echo "  REFUSE: scripts/known-deviations.issues.tsv names issue(s) that are not open:$closed."
  echo "          The fix that closed each one deletes its rows and its table line (#1126 S2)."
  return 1
}

## A PR that closes an issue leaves no line of it in the table (#2064). The open check above compares the
## table with the issues open NOW, so it passes the very PR whose landing closes the issue; the stale line
## then refuses every later PR screened on the new main. This check sees the closing marker instead.
## `Refs #N` is a bounded slice that leaves the issue open, so its line stays.
## Inputs: the table text and the PR's title plus body. Empty text is a failed query: every PR has a title.
pr_deviation_issues_closed_by_pr_check() { # table-text pr-text -> 0 clean, 1 REFUSE, 2 no answer
  [ -n "$1" ] || return 0
  [ -n "$2" ] || { echo "  REFUSE: the PR title and body are empty, so its closing markers cannot be checked (not a pass)"; return 2; }
  local closing hit
  closing="$(printf '%s\n' "$2" | grep -oiE '(^|[^[:alnum:]_])(close[sd]?|fix(e[sd])?|resolve[sd]?)(:[[:space:]]*|[[:space:]]+)#[0-9]+' | grep -oE '[0-9]+$' | sort -u)"
  [ -n "$closing" ] || return 0
  hit="$(printf '%s\n' "$1" | awk -F'\t' 'NR == FNR { C[$1] = 1; next } /^#/ || $0 == "" { next } ($1 in C) && !S[$1]++ { printf " #%s", $1 }' \
    <(printf '%s\n' "$closing") - )"
  [ -z "$hit" ] && return 0
  echo "  REFUSE: this PR closes issue(s) that scripts/known-deviations.issues.tsv still names:$hit."
  echo "          The fix deletes each one's rows and its table line (#1126 S2); a slice that leaves"
  echo "          the issue open says \`Refs #N\` instead (#2064)."
  return 1
}

## GitHub closes an issue from a COMMIT message as readily as from the PR body, and with no word boundary
## before the keyword: a commit saying `Closes #1705` under a body saying `Refs #1705` closed it, and so
## did the title "fixtures for the fail-closed #1719 refusal" (#1750). So the title and every landed
## commit message are read whole, line breaks as spaces, and a keyword for an issue the PR body does not
## itself close is refused. The body's own markers keep the word boundary, as in the check above.
## A stacked PR carries the commits of the PRs under it, and each of those closes its own issue: the
## caller then passes their bodies too (land_stack_bodies).
CLOSING_KW_RE='(close[sd]?|fix(e[sd])?|resolve[sd]?)([[:space:]]*:[[:space:]]*|[[:space:]]+)((https://github\.com/)?alatyr-programming-language/compiler(/issues/|/pull/|#)|#)[0-9]+'
pr_commit_closing_check() { # object message pr-body -> 0 clean, 1 REFUSE
  local hits closing n k bad=0
  hits="$(printf '%s\n' "$2" | tr '\n' ' ' | grep -oiE "$CLOSING_KW_RE")"
  [ -n "$hits" ] || return 0
  closing="$(printf '%s\n' "$3" | grep -oiE "(^|[^[:alnum:]_-])$CLOSING_KW_RE" | grep -oE '[0-9]+$' | sort -u)"
  while IFS= read -r k; do
    n="${k##*[!0-9]}"
    printf '%s\n' "$closing" | grep -qx "$n" && continue
    echo "  REFUSE: $1 says \"$k\", so landing it closes #$n, which the PR body does not close (#1750)."
    echo "          Reword it (\`Refs #$n\`), or make the body's marker close #$n if the PR completes it."
    bad=1
  done <<< "$hits"
  return "$bad"
}

## The bodies of the PRs that GitHub associates with <commit> and that <head> contains whole: their head
## is <head> or an ancestor of it. A PR stacked ABOVE <head> is not one: its content does not land here.
land_stack_bodies() { # commit head -> bodies on stdout; 1 GitHub did not answer
  local rows h b
  rows="$(gh api "repos/$REPO/commits/$1/pulls" --jq '.[] | [.head.sha, ((.body // "") | @base64)] | @tsv' 2>/dev/null)" || return 1
  while IFS=$'\t' read -r h b; do
    [ -n "$h" ] && git merge-base --is-ancestor "$h" "$2" 2>/dev/null || continue
    printf '%s' "$b" | base64 -d; echo
  done <<< "$rows"
}

## The deviation table as it will stand on main once the PR lands: the one at a clean merge of <head> into
## <base>, else (a conflict, or no table in the merge) the head's own (#2064). The head alone is not it: a
## PR branched before main closed an issue and dropped its line still carries that line, which the merge
## drops, and the open check refused such a PR for a line it never touched (#2075 after #2067, 2026-12-11).
land_deviation_table() { # base head -> the table text on stdout
  local f=scripts/known-deviations.issues.tsv tree
  tree="$(git merge-tree --write-tree --no-messages "$1" "$2" 2>/dev/null)" && git cat-file -e "$tree:$f" 2>/dev/null &&
    { git show "$tree:$f"; return 0; }
  git show "$2:$f" 2>/dev/null
}

## A PR that moves the pin publishes what it leaves unmet (#1644): the table as it will stand on main names
## every open issue labelled `spec-<release>`. The decider and its plants are spec_pin_check's. A table the
## PR deletes is refused here, so this is not asked only where the head has one.
pr_pin_move_deviations_check() { # base head -> 0 no pin move, or every issue is listed; 1 REFUSE
  local d rc=0
  git diff --name-only "$1...$2" | grep -qx 'src/spec_revision\.al' || return 0
  d="$(mktemp -d)" || { echo "  REFUSE: no scratch directory, so the pin's known deviations cannot be checked"; return 1; }
  land_deviation_table "$1" "$2" > "$d/table"
  gh issue list -R "$REPO" --state open --limit 5000 --json number,labels \
    --jq '.[] | "\(.number)\t\([.labels[].name] | join(","))"' > "$d/issues" 2>/dev/null || : > "$d/issues"
  bash "$ROOT/scripts/spec_pin_check.sh" --deviations "$d/table" "$d/issues" > "$d/out" 2>&1 || rc=1
  sed 's/^/  /' "$d/out"; rm -rf "$d"
  [ "$rc" = 0 ] || echo "  REFUSE: the pin moves without its known deviations (#1644)"
  return "$rc"
}

## The table lines the PR itself adds or rewrites: `+` lines of the diff from its merge base with <base>
## to <head> (#2177). The open check judges only these. A line inherited from an old base is not the PR's:
## main's own table answers for main, and the merged table above falls back to the head on any conflict
## anywhere in the tree, which refused #2165, #2171 and #2175 for #1739 rows main had already deleted.
## No merge base is no answer: the head's whole table is judged, as before.
land_deviation_added_lines() { # base head -> the added table lines on stdout
  local f=scripts/known-deviations.issues.tsv mb
  mb="$(git merge-base "$1" "$2" 2>/dev/null)" || { git show "$2:$f" 2>/dev/null; return 0; }
  git diff --no-color --unified=0 "$mb" "$2" -- "$f" 2>/dev/null | awk '/^\+\+\+ / { next } /^\+/ { print substr($0, 2) }'
}

## A regenerated oracle owns a commit that touches nothing else.
pr_oracle_commit_isolation_check() { # oracle-path commit other-file-count
  case "${3:-0}" in ''|0) return 0 ;; esac
  echo "  REFUSE: commit $2 changes $1 AND $3 other file(s)."
  echo "          A regenerated oracle owns a commit that touches nothing else, or the review is"
  echo "          reading a diff \`.gitattributes\` has told GitHub not to render."
  return 1
}

## The predicted delta must be a prediction against the oracle this merge starts from, because a delta
## whose base is not the committed manifest is INERT, and the walk then needs a byte-for-byte match it
## cannot have. Decided here, before a 55-minute gate:
##   0  nothing to decide (no delta, a deleted one), or LIVE: predicted against this very manifest
##   1  refused: no base_sha256 at all
##   3  STALE: predicted against another manifest. Another delta PR's oracle commit makes every other
##      delta in flight stale (#1264), so the caller REBASES it (`corpus_manifest.sh --rebase-delta`)
##      and refuses only when that refuses, when a declared pair overlaps what moved.
DELTA_REL=scripts/corpus.expected-delta
pr_delta_base_check() { # changed-paths declared-base-sha|absent base-manifest-sha
  printf '%s\n' "$1" | grep -qx "$DELTA_REL" || return 0
  [ "$2" = absent ] && return 0          # the PR deletes a spent delta: nothing is declared
  [ -n "$2" ] && [ "$2" = "$3" ] && return 0
  if [ -z "$2" ]; then
    echo "  REFUSE: $DELTA_REL names no base_sha256, so it is a prediction against nothing."
    echo "          Re-emit it with scripts/corpus_manifest.sh --emit-expected; never hand-edit it."
    return 1
  fi
  echo "  predicted delta: STALE — $DELTA_REL was predicted against manifest $2,"
  echo "          but this merge starts from ${3:-<unknown>}; rebasing it onto that manifest (#1264)"
  return 3
}

## The manifest a stale delta was predicted against, found by its sha256 among the manifests of
## <revs> (tried in order) and written to <out>. Its job: `--rebase-from` checks on it that the delta's
## rows rebuild its own result there. A delta whose base is nowhere in reach cannot be checked that
## way, and is refused rather than rebased blind.
land_manifest_by_sha() { # sha256 out rev...
  local want="$1" out="$2" rev; shift 2
  for rev in "$@"; do
    git show "$rev:scripts/corpus.manifest" > "$out" 2>/dev/null || continue
    [ "$(sha256_of < "$out")" = "$want" ] && return 0
  done
  rm -f "$out"; return 1
}

## THE PRE-WALK (#1264). A rebased delta is a hypothesis, not a fact. Its rows were measured on the
## code of the PR's own base, and the rebase checks them against main's manifest, never against main's
## code. A change on main can move what the PR's own new or changed fixtures do while no row the delta
## names moves in the manifest. #1215 is the case: #1227's guard turned its new fixture's run/7 into
## run/132-134, and the four mechanically rebased ADDED rows still said run/7. The full gate catches
## that (MISPREDICTED, red), but only after ~90 minutes. So a landing that rebased its delta builds the
## merged compiler (seed -> Stage1 -> Stage2) and walks the corpus alone first: ~15 minutes on omen
## (measured on #1215: 833 s, of which the walk was 255 s at four jobs). The full gate runs only when that
## walk realises the rebased delta, and a walk that cannot answer leaves the decision to the full gate.
## A live delta goes straight to the full gate, as before: its author walked it against the manifest
## main still holds, and the landing did not rewrite it. The pre-walk is for a prediction the landing
## rewrote.
##   land_prewalk_needed: 0 run the pre-walk, 1 go straight to the full gate
land_prewalk_needed() { [ -n "$1" ]; } # rebased-from-sha|''
## What the pre-walk decided, from its exit status and log. Prints one of:
##   realised    `match by the declared delta`, exit 0: the full gate runs
##   unrealised  the walk finished and the fresh manifest is NOT the rebased delta's result: refuse now
##   unknown     anything else (a build failure, a malformed delta, a TIMED-OUT pair, an inert delta, a
##               walk that died): not a verdict on the prediction, so the full gate decides
land_prewalk_outcome() { # walk-rc walk-log
  if [ "$1" = 0 ] && grep -q '^corpus manifest: match by the declared delta' "$2" 2>/dev/null; then
    echo realised; return; fi
  ## The timeout test reads the delta report alone: the walk's own self-test banners name
  ## `compile_timeout` and `TIMED-OUT` on every run (measured on #1215's pre-walk log).
  if [ "$1" = 1 ] && grep -q '^corpus manifest: MISMATCH against the declared delta' "$2" 2>/dev/null &&
     grep -q '^corpus delta: the fresh manifest does NOT differ' "$2" &&
     ! land_prewalk_report "$2" | grep -q -E 'TIMED-OUT|_timeout/'; then
    echo unrealised; return; fi
  echo unknown
}
## The walk's delta report: from its first line to the MISMATCH verdict, nothing else of the log.
land_prewalk_report() { # walk-log
  sed -n '/^corpus delta: the fresh manifest does NOT differ/,/^corpus manifest: MISMATCH against the declared delta/p' "$1"
}

## CHANGELOG.md in PHASE 3's merge (#1312). Every PR that adds an `## Unreleased` bullet adds it at the
## same place, so after one lands the next conflicts there, and a seed promotion that opens a release
## heading under `## Unreleased` does the same. This settles exactly those shapes and refuses the rest:
## each conflict hunk must be a pure addition on both sides (an empty base), sit under `## Unreleased`,
## and have a bullet run (`- ` lines and their indented continuations) on the PR's side. Main's side is
## either a bullet run, kept first with the PR's after it, or a release heading over bullets, in which
## case the PR's run goes above it, still under `## Unreleased`. Input: `git merge-file --diff3` output.
## Writes the resolved file to stdout and `<hunks> <headings>` to <summary>; a refusal names its hunk
## on stderr and exits 1.
land_changelog_resolve() { # diff3-merged-file summary-file
  awk -v sum="$2" '
    function isbul(s) { return s ~ /^- / || s ~ /^  +[^ ]/ }
    function isrel(s) { return s ~ /^## [0-9]+\.[0-9]+\.[0-9]+([^0-9]|$)/ }
    function fail(m)  { print "CHANGELOG.md conflict hunk " h ": " m > "/dev/stderr"; bad = 1; exit 1 }
    function emit(s)  { print s; if (s ~ /^## /) sec = s }
    function resolve(   p, s, i, ob, oe, tb, te, ok) { # ok: main side without its trailing blanks
      h++
      if (nb > 0) fail("both sides rewrite existing lines; only additions are settled")
      p = 0; while (p < no && p < nt && o[p+1] == t[p+1]) { p++; emit(o[p]) }
      s = 0; while (s < no - p && s < nt - p && o[no-s] == t[nt-s]) s++
      if (sec !~ /^## Unreleased[[:space:]]*$/) fail("it sits under \"" sec "\", not ## Unreleased")
      ob = p + 1; oe = no - s; tb = p + 1; te = nt - s
      while (te >= tb && t[te] == "") te--
      if (te < tb || t[tb] !~ /^- /) fail("the PR side is not a bullet run")
      for (i = tb; i <= te; i++) if (!isbul(t[i])) fail("the PR side is not a bullet run: \"" t[i] "\"")
      while (ob <= oe && o[ob] == "") ob++
      if (ob > oe) fail("main side is empty")
      if (o[ob] ~ /^- /) {
        for (i = ob; i <= oe; i++) if (o[i] != "" && !isbul(o[i])) fail("main side is not a bullet run: \"" o[i] "\"")
        ok = oe; while (o[ok] == "") ok--
        for (i = p + 1; i <= ok; i++) emit(o[i])
        for (i = tb; i <= te; i++) emit(t[i])
        for (i = 0; i < oe - ok || i < nt - s - te; i++) emit("")
      } else if (isrel(o[ob])) {
        for (i = ob + 1; i <= oe; i++) if (o[i] != "" && !isbul(o[i])) fail("main side under its release heading is not bullets: \"" o[i] "\"")
        for (i = tb; i <= te; i++) emit(t[i])
        emit("")
        for (i = ob; i <= oe; i++) emit(o[i])
        heads++
      } else fail("main side is neither a bullet run nor a release heading: \"" o[ob] "\"")
      for (i = nt - s + 1; i <= nt; i++) emit(t[i])
    }
    st == 0 && /^<<<<<<< / { st = 1; no = 0; nb = 0; nt = 0; next }
    st == 1 && /^\|\|\|\|\|\|\| / { st = 2; next }
    st == 1 && /^=======$/ { h++; fail("no base section (not diff3 output)") }
    st == 2 && /^=======$/ { st = 3; next }
    st == 3 && /^>>>>>>> / { resolve(); st = 0; next }
    st == 1 { o[++no] = $0; next }
    st == 2 { b[++nb] = $0; next }
    st == 3 { t[++nt] = $0; next }
    { emit($0) }
    END {
      if (bad) exit 1
      if (st != 0) { print "CHANGELOG.md: an unterminated conflict hunk" > "/dev/stderr"; exit 1 }
      if (h == 0) { print "CHANGELOG.md: no conflict hunk to settle" > "/dev/stderr"; exit 1 }
      print h + 0, heads + 0 > sum
    }' "$1"
}
## Settles a conflicted CHANGELOG.md in the merge in progress from its three index stages, stages the
## result, and prints the sentence the merge message and the log carry. 1 (merge left as it was): any
## stage is missing (an add/add or a deletion), or land_changelog_resolve refused.
land_changelog_merge() {
  local d rc n hd
  d="$(git rev-parse --absolute-git-dir)/land-changelog" && rm -rf "$d" && mkdir -p "$d" || return 1
  git show :1:CHANGELOG.md > "$d/base" 2>/dev/null && git show :2:CHANGELOG.md > "$d/main" 2>/dev/null &&
    git show :3:CHANGELOG.md > "$d/pr" 2>/dev/null ||
    { echo "  CHANGELOG.md: not a content conflict (a side added or deleted the file)" >&2; rm -rf "$d"; return 1; }
  ## git merge-file writes 7-character markers, and land_changelog_resolve reads them; a version that
  ## already holds such a line would end a hunk early and pass the rest unchecked into the merge (#1312).
  if grep -Eq '^(<{7}|[|]{7}|={7}|>{7})' "$d/base" "$d/main" "$d/pr"; then
    echo "  CHANGELOG.md: a line in base, main or the PR looks like a conflict marker; settle it by hand" >&2
    rm -rf "$d"; return 1
  fi
  git merge-file -p --diff3 -L main -L base -L pr "$d/main" "$d/base" "$d/pr" > "$d/merged"; rc=$?
  if [ "$rc" -lt 0 ] || [ "$rc" -gt 127 ] || ! land_changelog_resolve "$d/merged" "$d/sum" > "$d/out"; then
    rm -rf "$d"; return 1
  fi
  cp "$d/out" CHANGELOG.md && git add -- CHANGELOG.md || { rm -rf "$d"; return 1; }
  read -r n hd < "$d/sum"; rm -rf "$d"
  printf 'CHANGELOG.md: %s conflict hunk(s) under ## Unreleased settled by scripts/land.sh (#1312):\n' "$n"
  printf "both bullet runs kept, main's first"
  [ "$hd" -gt 0 ] && printf "; in %s, main's side opened a release heading, so the PR's run stays\nunder ## Unreleased above it" "$hd"
  printf '.\n'
}

## A pure-addition conflict in any other line-oriented file (#1390). `scripts/e2e.sh` is the case:
## every PR appends its `run` rows at the end of the fixture list, so two of them collide at one
## anchor and the batch sent both back for a hand rebase. The test is git's own, not a guess: in
## `--diff3` output a hunk's base section holds every line the two sides could not agree on that
## EXISTS in the base, so an EMPTY base section says both sides only inserted lines, at the same
## anchor, and that neither deleted nor rewrote one. Any other hunk refuses. Keeps both runs, ours
## first. Input: `git merge-file --diff3` output; the resolved file goes to stdout, `<hunks>` to
## <summary>; a refusal names its hunk on stderr and exits 1.
land_append_only_resolve() { # diff3-merged-file summary-file
  awk -v sum="$2" '
    function fail(m) { print "conflict hunk " h ": " m > "/dev/stderr"; bad = 1; exit 1 }
    function resolve(   i) {
      h++
      if (nb > 0) fail("the base holds " nb " line(s): one side deleted or rewrote an existing line")
      if (no == 0) fail("our side added nothing")
      if (nt == 0) fail("their side added nothing")
      for (i = 1; i <= no; i++) print o[i]
      for (i = 1; i <= nt; i++) print t[i]
    }
    st == 0 && /^<<<<<<< / { st = 1; no = 0; nb = 0; nt = 0; next }
    st == 1 && /^\|\|\|\|\|\|\| / { st = 2; next }
    st == 1 && /^=======$/ { h++; fail("no base section (not diff3 output)") }
    st == 2 && /^=======$/ { st = 3; next }
    st == 3 && /^>>>>>>> / { resolve(); st = 0; next }
    st == 1 { o[++no] = $0; next }
    st == 2 { b[++nb] = $0; next }
    st == 3 { t[++nt] = $0; next }
    { print }
    END {
      if (bad) exit 1
      if (st != 0) { print "the settled file ends inside a conflict hunk" > "/dev/stderr"; exit 1 }
      if (h == 0) { print "no conflict hunk to settle" > "/dev/stderr"; exit 1 }
      print h + 0 > sum
    }' "$1"
}
## Settles ONE conflicted path in the merge in progress as a pure addition on both sides, stages it
## and prints the sentence the merge message carries. 1 (the merge is left as it was, for the caller
## to abort): a stage is missing (an add/add or a deletion), a side holds a line that looks like a
## conflict marker, the resolver refused a hunk, or the settled file lost a line either side had.
land_append_only_merge() { # path
  local p="$1" d rc n
  d="$(git rev-parse --absolute-git-dir)/land-append-only" && rm -rf "$d" && mkdir -p "$d" || return 1
  git show ":1:$p" > "$d/base" 2>/dev/null && git show ":2:$p" > "$d/ours" 2>/dev/null &&
    git show ":3:$p" > "$d/theirs" 2>/dev/null ||
    { echo "  $p: not a content conflict (a side added or deleted the file)" >&2; rm -rf "$d"; return 1; }
  ## git merge-file writes 7-character markers, and land_append_only_resolve reads them; a side that
  ## already holds such a line would end a hunk early and pass the rest of it unchecked (#1312).
  if grep -Eq '^(<{7}|[|]{7}|={7}|>{7})' "$d/base" "$d/ours" "$d/theirs"; then
    echo "  $p: a line in base, ours or theirs looks like a conflict marker; settle it by hand" >&2
    rm -rf "$d"; return 1
  fi
  git merge-file -p --diff3 -L ours -L base -L theirs "$d/ours" "$d/base" "$d/theirs" > "$d/merged"; rc=$?
  if [ "$rc" -lt 0 ] || [ "$rc" -gt 127 ] || ! land_append_only_resolve "$d/merged" "$d/sum" > "$d/out"; then
    rm -rf "$d"; return 1
  fi
  ## Every line each side had must still be in the settled file: the resolver's claim, checked
  ## against its input rather than taken from it.
  if comm -23 <(sort "$d/ours") <(sort "$d/out") | grep -q . ||
     comm -23 <(sort "$d/theirs") <(sort "$d/out") | grep -q .; then
    echo "  $p: the settled file lost a line one side had; settle it by hand" >&2
    rm -rf "$d"; return 1
  fi
  cp "$d/out" "$p" && git add -- "$p" || { rm -rf "$d"; return 1; }
  read -r n < "$d/sum"; rm -rf "$d"
  printf '%s: %s conflict hunk(s) settled by scripts/land.sh (#1390): both sides added at the same\nanchor and neither deleted nor rewrote a line, so both runs are kept, ours first.\n' "$p" "$n"
}

## A CLEAN CHANGELOG.md merge can misfile too (#1319): over a seed promotion that opened a release
## heading under `## Unreleased`, git puts a PR's added bullet where the old Unreleased content was,
## now under the release. This compares main's file with the merged one. Every run of lines the merge
## inserted (`diff` "a" hunks: the PR's additions) that sits under a release heading (`## X.Y.Z`) moves
## to the end of `## Unreleased`, its leading and trailing blank lines dropped. Lines under the policy
## headings above `## Unreleased` are the policy's own text and stay. A rewrite of a released line
## (a "c" hunk that adds no line) stays where it is: it edits that entry. Refused (1, stderr): a hunk
## under a release that rewrites lines and adds more, an inserted release heading, or no `## Unreleased`
## to move to. Writes the file to stdout and `<runs moved>` then each heading moved from to <summary>.
land_changelog_relocate() { # main-file merged-file summary-file
  [ -f "$1" ] && [ -f "$2" ] || return 1
  awk -v sum="$3" '
    function isrel(s) { return s ~ /^## [0-9]+\.[0-9]+\.[0-9]+([^0-9]|$)/ }
    function fail(m)  { print "CHANGELOG.md: " m > "/dev/stderr"; bad = 1; exit 1 }
    FILENAME == ARGV[1] {
      if ($0 !~ /^[0-9]+(,[0-9]+)?[acd][0-9]+(,[0-9]+)?$/) next
      match($0, /[acd]/); op = substr($0, RSTART, 1)
      nl = split(substr($0, 1, RSTART - 1), la, ","); nr = split(substr($0, RSTART + 1), ra, ",")
      del = (nl == 2) ? la[2] - la[1] + 1 : 1; r1 = ra[1] + 0; r2 = (nr == 2) ? ra[2] + 0 : r1
      if (op == "a") { run++; for (i = r1; i <= r2; i++) RUN[i] = run }
      else if (op == "c" && r2 - r1 + 1 > del) for (i = r1; i <= r2; i++) GROW[i] = 1
      next
    }
    { L[++n] = $0 }
    END {
      if (bad) exit 1
      sec = ""
      for (i = 1; i <= n; i++) {
        s = L[i]
        if (s ~ /^## /) { if ((i in RUN) && isrel(s)) fail("line " i ": the PR adds the release heading \"" s "\"; place it by hand"); sec = s; continue }
        if (!isrel(sec)) continue
        if ((i in GROW) && s != "") fail("line " i ": under \"" sec "\" the PR rewrites lines and adds more; place them by hand")
        if (i in RUN) { DROP[i] = 1; if (s != "") { HAS[RUN[i]] = 1; if (!(sec in FROM)) { FROM[sec] = 1; from[++nf] = sec } } }
      }
      for (i = 1; i <= n; i++) if ((i in DROP) && !(RUN[i] in HAS)) delete DROP[i]
      for (i = 1; i <= n; i++) if (i in DROP) {
        r = RUN[i]; if (r != last) { nruns++; last = r; lead = 1; pend = 0 }
        if (L[i] == "") { if (!lead) pend++; continue }
        for (; pend > 0; pend--) mv[++m] = ""
        lead = 0; mv[++m] = L[i]
      }
      st = 0
      for (i = 1; i <= n; i++) {
        if (i in DROP) continue
        s = L[i]
        if (st == 1 && s ~ /^## /) { flush(1); st = 2 }
        if (st == 1) { if (s == "") nb++; else { for (; nb > 0; nb--) print ""; print s; content = 1 }; continue }
        print s
        if (st == 0 && s ~ /^## Unreleased[[:space:]]*$/) { st = 1; nb = 0; content = 0 }
      }
      if (st == 1) flush(0)
      if (st == 0 && m > 0) fail("no ## Unreleased heading to move the PR'"'"'s lines under")
      print nruns + 0 > sum
      for (j = 1; j <= nf; j++) print from[j] > sum
    }
    function flush(more,   j) {
      if (m > 0 && !content) print ""
      for (j = 1; j <= m; j++) print mv[j]
      if (m > 0 && more && nb == 0) nb = 1
      for (; nb > 0; nb--) print ""
    }' <(diff "$1" "$2") "$2"
}
## Applies land_changelog_relocate to the merge in progress (index against HEAD), stages the result,
## and prints the sentence the merge message carries; prints nothing when no line moved. 1: refused.
land_changelog_place() {
  local d n
  git cat-file -e HEAD:CHANGELOG.md 2>/dev/null && git cat-file -e :CHANGELOG.md 2>/dev/null || return 0
  git diff --cached --quiet HEAD -- CHANGELOG.md && return 0
  d="$(git rev-parse --absolute-git-dir)/land-changelog-place" && rm -rf "$d" && mkdir -p "$d" || return 1
  git show HEAD:CHANGELOG.md > "$d/main" && git show :CHANGELOG.md > "$d/merged" &&
    land_changelog_relocate "$d/main" "$d/merged" "$d/sum" > "$d/out" || { rm -rf "$d"; return 1; }
  n="$(head -n 1 "$d/sum")"
  if [ "$n" -gt 0 ]; then
    cp "$d/out" CHANGELOG.md && git add -- CHANGELOG.md || { rm -rf "$d"; return 1; }
    printf 'CHANGELOG.md: %s run(s) the PR added landed under a release heading, and scripts/land.sh\nmoved them to the end of ## Unreleased (#1319). Moved from: %s.\n' \
      "$n" "$(sed 1d "$d/sum" | paste -sd ';' - | sed 's/;/; /g')"
  fi
  rm -rf "$d"
}
## Would a clean merge of <pr> into <base> file a line the PR adds under a release heading? The screen
## sends such a PR alone, where PHASE 3 moves it or refuses (#1319); the queue's batch merges never do.
land_changelog_misfiled() { # base pr
  local tree d n
  tree="$(git merge-tree --write-tree --no-messages "$1" "$2" 2>/dev/null)" || return 1
  git cat-file -e "$1:CHANGELOG.md" 2>/dev/null && git cat-file -e "$tree:CHANGELOG.md" 2>/dev/null || return 1
  d="$(git rev-parse --absolute-git-dir)/land-changelog-screen" && rm -rf "$d" && mkdir -p "$d" || return 1
  git show "$1:CHANGELOG.md" > "$d/main" && git show "$tree:CHANGELOG.md" > "$d/merged" &&
    land_changelog_relocate "$d/main" "$d/merged" "$d/sum" > /dev/null 2>&1 || { rm -rf "$d"; return 0; }
  n="$(head -n 1 "$d/sum")"; rm -rf "$d"; [ "${n:-0}" -gt 0 ]
}

## Does merging <pr> into <base> conflict in CHANGELOG.md and, besides it, at most in the delta file?
## The screen's question: such a PR is landed alone, where PHASE 3 settles those two (#1312).
land_changelog_only_conflict() { # base pr
  local out rc
  out="$(git merge-tree --write-tree --name-only --no-messages "$1" "$2" 2>/dev/null)"; rc=$?
  [ "$rc" = 1 ] || return 1
  out="$(printf '%s\n' "$out" | sed 1d | sed '/^$/d')"
  printf '%s\n' "$out" | grep -qx CHANGELOG.md || return 1
  [ -z "$(printf '%s\n' "$out" | grep -vx -e CHANGELOG.md -e "$DELTA_REL")" ]
}

## The registries `merge=union` merges (.gitattributes) are rows under one key, sorted and unique, and a
## union keeps every line either side of a hunk holds: two PRs that delete neighbouring rows bring each
## other's row back, two that add rows leave them out of order or twice, and `fixture_expect.sh --gate`
## then turns a gate red that neither PR deserves (#1438). So the merge's rows are recomputed as the
## three-way set they mean: (ours + theirs) - what ours deleted - what theirs deleted, LC_ALL=C sorted,
## each once. The comment lines are the merge's own, first. Two different rows under one key (backend,
## path) is a disagreement no set can settle: refused.
LAND_REGISTRIES='scripts/known-deviations.tsv scripts/container-matrix.deviations.tsv'
land_registry_rows() { # base ours theirs merged sum -> the normalized file; 1 a key with two rows (on stderr), 2 could not run
  local d rc=0
  d="$(mktemp -d)" || return 2
  local b="$d/b" o="$d/o" t="$d/t" m="$d/m"
  grep -v -e '^#' -e '^$' "$1" | LC_ALL=C sort -u > "$b"; grep -v -e '^#' -e '^$' "$2" | LC_ALL=C sort -u > "$o"
  grep -v -e '^#' -e '^$' "$3" | LC_ALL=C sort -u > "$t"; grep -v -e '^#' -e '^$' "$4" > "$m"
  { LC_ALL=C comm -23 "$b" "$o"; LC_ALL=C comm -23 "$b" "$t"; } | LC_ALL=C sort -u > "$d/gone"
  LC_ALL=C sort -u "$o" "$t" | LC_ALL=C comm -23 - "$d/gone" > "$d/rows"
  awk -F'\t' '($1 FS $2) in seen { print "  two rows for " $1 " " $2 ": `" seen[$1 FS $2] "` and `" $0 "`"; bad = 1 }
    { seen[$1 FS $2] = $0 } END { exit bad }' "$d/rows" >&2 || rc=1
  if [ "$rc" = 0 ]; then
    grep -e '^#' -e '^$' "$4"; cat "$d/rows"
    printf '%s row(s) one side deleted dropped, %s duplicate(s) dropped, %s row(s) in the file\n' \
      "$(LC_ALL=C sort -u "$m" | LC_ALL=C comm -12 - "$d/gone" | grep -c .)" \
      "$(LC_ALL=C sort "$m" | uniq -d | grep -c .)" "$(grep -c . "$d/rows")" > "$5"
  fi
  rm -rf "$d"; return "$rc"
}
## Applied to one merge: OURS and THEIRS are its parents, INDEX prefixes the merged copy (`:` for a merge
## in progress, `HEAD:` for one just made). Stages each file it rewrites and prints one sentence for it.
## A file only one side changed is that side's, untouched, so the gate still reads what a PR wrote.
land_registry_merge() { # ours theirs index -> 0 (sentences for what moved), 1 refused, 2 could not run
  local f d mb rc
  mb="$(git merge-base "$1" "$2" 2>/dev/null)" || return 0
  for f in $LAND_REGISTRIES; do
    git cat-file -e "$mb:$f" 2>/dev/null && git cat-file -e "$1:$f" 2>/dev/null && git cat-file -e "$2:$f" 2>/dev/null &&
      git cat-file -e "$3$f" 2>/dev/null || continue
    git diff --quiet "$mb" "$1" -- "$f" && continue
    git diff --quiet "$mb" "$2" -- "$f" && continue
    d="$(git rev-parse --absolute-git-dir)/land-registry" && rm -rf "$d" && mkdir -p "$d" || return 2
    git show "$mb:$f" > "$d/b" && git show "$1:$f" > "$d/o" && git show "$2:$f" > "$d/t" && git show "$3$f" > "$d/m" ||
      { rm -rf "$d"; return 2; }
    land_registry_rows "$d/b" "$d/o" "$d/t" "$d/m" "$d/sum" > "$d/out"; rc=$?
    [ "$rc" != 1 ] || echo "  $f: the two sides disagree; settle it by hand" >&2
    [ "$rc" = 0 ] || { rm -rf "$d"; return "$rc"; }
    if ! cmp -s "$d/m" "$d/out"; then
      cp "$d/out" "$f" && git add -- "$f" || { git checkout-index -fu -- "$f"; rm -rf "$d"; return 2; }   # as merged, so --abort works
      printf '%s: rows normalized by scripts/land.sh (#1438) after the union merge: %s, sorted.\n' "$f" "$(cat "$d/sum")"
    fi
    rm -rf "$d"
  done
}

## PHASE 3's merge. Every delta PR edits the ONE file scripts/corpus.expected-delta, and .gitattributes
## marks it `-merge`, so after any delta PR lands, every other one conflicts on it, whatever else it
## does. <landing-delta> is the prediction this landing gates (the PR's own when it is live, its
## rebase when it was stale), and the merge carries it: on a conflict there it takes that side, and on a
## clean merge whose copy differs, it replaces that copy. A conflicted CHANGELOG.md is settled by
## land_changelog_merge, or refused (#1312). Any other conflicted path aborts the merge, as before.
## Then, conflict or not, land_changelog_place moves a line the PR added under a release heading to
## `## Unreleased`, or refuses (#1319).
## A registry both sides changed is normalized by land_registry_merge, or refused (#1438).
## <note> goes into the merge message whenever the delta was written, so the merge commit says why its
## delta differs from the PR's; each CHANGELOG sentence goes there whenever that file was settled or moved.
##   0  merged (HEAD is the merge commit)    1  a conflict this does not resolve (merge aborted)
##   2  a registry could not be normalized: a failed command, not the PR's conflict (merge aborted)
land_merge_pr() { # pr-ref subject link landing-delta|'' note
  local ref="$1" subj="$2" link="$3" ld="$4" note="$5" unmerged wrote=0 msg p clnote='' plnote rgnote rc
  if ! git merge --no-ff --no-commit --no-verify "$ref" >/dev/null 2>&1; then
    unmerged="$(git diff --name-only --diff-filter=U)"
    [ -n "$unmerged" ] || { git merge --abort 2>/dev/null; return 1; }
    while IFS= read -r -d '' p; do  # NUL-separated and unexpanded: the case is the only guard
      case "$p" in
        "$DELTA_REL") [ -n "$ld" ] || { git merge --abort 2>/dev/null; return 1; } ;;
        CHANGELOG.md) ;;
        *) git merge --abort 2>/dev/null; return 1 ;;
      esac
    done < <(git diff -z --name-only --diff-filter=U)
    if printf '%s\n' "$unmerged" | grep -qx CHANGELOG.md; then
      clnote="$(land_changelog_merge)" || {
        echo "  CHANGELOG.md conflicts in a shape scripts/land.sh does not settle (above)"
        git merge --abort 2>/dev/null; return 1; }
      printf '%s\n' "$clnote" | sed 's/^/  /'
    fi
  fi
  plnote="$(land_changelog_place)" || {
    echo "  CHANGELOG.md: the PR adds lines under a release heading in a shape scripts/land.sh does not move (above)"
    git merge --abort 2>/dev/null; return 1; }
  [ -z "$plnote" ] || printf '%s\n' "$plnote" | sed 's/^/  /'
  if git rev-parse -q --verify MERGE_HEAD >/dev/null; then
    rgnote="$(land_registry_merge HEAD MERGE_HEAD :)"; rc=$?
    [ "$rc" != 1 ] || echo "  a registry both sides changed has two rows for one key (above)"
    [ "$rc" = 0 ] || { git merge --abort 2>/dev/null; return "$rc"; }
    [ -z "$rgnote" ] || printf '%s\n' "$rgnote" | sed 's/^/  /'
  fi
  if [ -n "$ld" ] && { [ -n "$(git diff --name-only --diff-filter=U)" ] || ! cmp -s "$ld" "$DELTA_REL"; }; then
    cp "$ld" "$DELTA_REL" && git add -- "$DELTA_REL" || { git merge --abort 2>/dev/null; return 1; }
    wrote=1
  fi
  msg="$subj"
  [ "$wrote" = 1 ] && [ -n "$note" ] && msg="$msg

$note"
  [ -n "$clnote" ] && msg="$msg

$clnote"
  [ -n "$plnote" ] && msg="$msg

$plnote"
  [ -n "$rgnote" ] && msg="$msg

$rgnote"
  [ -n "$link" ] && msg="$msg

$link"
  git commit --quiet --no-verify -m "$msg" >/dev/null 2>&1 || { git merge --abort 2>/dev/null; return 1; }
  [ -z "$ld" ] || git show "HEAD:$DELTA_REL" | cmp -s - "$ld" || return 1
  return 0
}

## The oracle commit PHASE 6a makes changes the corpus manifest and NOTHING else — the whole argument
## that its source tree was already gated rests on that set being exactly one path.
oracle_commit_paths_check() { # changed-paths-of-the-oracle-commit
  [ "$1" = scripts/corpus.manifest ] && return 0
  echo "  REFUSE: the oracle commit changes {$(printf '%s' "$1" | tr '\n' ' ')} — it must change exactly"
  echo "          {scripts/corpus.manifest}, or the gate on its parent is not a verdict on it."
  return 1
}

## `--normalize-registries` (#1438): land_registry_merge for the merge commit at HEAD, run by the queue
## from the BASE's copy right after it merged a member. Stages what it rewrote and prints its sentences,
## for the caller to amend the merge with; 1 refuses, and nothing is staged for the file refused; 2 could
## not run (no temporary directory, a failed `git add`), which is never the PR's conflict.
if [ "${1:-}" = '--normalize-registries' ]; then
  [ "$#" = 1 ] || die "use --normalize-registries"
  git rev-parse -q --verify MERGE_HEAD >/dev/null && die "a merge is in progress; commit it first"
  git rev-parse -q --verify 'HEAD^2' >/dev/null || die "HEAD is not a merge"
  land_registry_merge 'HEAD^1' 'HEAD^2' HEAD:; exit $?
fi

## `--settle-append-only <path>...` (#1390): a conflict settle for a merge the QUEUE has already
## started and stopped on a conflict. Every fixture PR appends its `run` rows at the end of the list in
## scripts/e2e.sh, so every second queued PR went back for a hand rebase. The queue calls this rather
## than carry a resolver of its own, from the BASE's copy of this script (never the batch's), in the
## tree its merge is in progress in. scripts/e2e.sh goes to land_append_only_merge, which accepts a hunk
## only when its diff3 base section is empty. NOTHING ELSE IS ON THE LIST. CHANGELOG.md is not: an
## entry is a changelog.d fragment (#1566), and the full gate refuses an added Unreleased line, so a
## CHANGELOG conflict is a PR to rebase, not a batch to compose. Nor is a counted registry —
## scripts/known-deviations.tsv, sorted and unique under `fixture_expect.sh --gate`, and
## scripts/seed_forms.tsv, whose `# live-rows: N` must equal its parsed rows: keeping both sides means
## re-sorting it and rewriting that declaration, a decision, not an addition. A path off the list, or a
## hunk that deleted or rewrote a line, exits 1 with the reason and leaves the merge exactly as it was,
## for the caller to abort; every path is checked against the list before any file is touched. Prints
## one sentence per settled path.
## It dispatches HERE, before attribution.sh is sourced: it needs nothing above it, and a tree that is
## mid-merge holds the batch's copy of that file, which this script must not take (#1390).
if [ "${1:-}" = '--settle-append-only' ]; then
  shift; [ $# -gt 0 ] || die "use --settle-append-only <path>..."
  git rev-parse -q --verify MERGE_HEAD >/dev/null || die "no merge in progress to settle"
  for ap_path in "$@"; do
    case "$ap_path" in scripts/e2e.sh) ;; *)
      printf '  %s: not a file the append-only settle covers (#1390): only scripts/e2e.sh is, so keeping both sides here is a decision, not an addition\n' "$ap_path" >&2
      exit 1 ;;
    esac
  done
  for ap_path in "$@"; do
    case "$ap_path" in
      scripts/e2e.sh) land_append_only_merge "$ap_path" || exit 1 ;;
    esac
  done
  exit 0
fi

## ATTRIBUTION. The decider and the pattern live in `scripts/attribution.sh`, which the pre-commit
## hook sources too — one definition, so the hook and the landing gate can never disagree about the
## same message. The rule, its reason and its scope boundary are documented there.
source "$ROOT/scripts/attribution.sh"

## PROVENANCE. `main` is advanced only over commits that came through a pull request: the merge this
## script (or a batch) makes, plus the integrator's own TAIL on top of such a merge — a one-oracle
## commit (the manifest, optionally with the xbackend ratchet line it moves; or the IR coverage floors,
## scripts/ir_census.{src,targets}.baseline, that alatyr-integrate has the integrator move after a landing
## that grows them, #1786/#1877) or a reseed. A direct push
## of anything else was never gated as a landing, and building the next merge on it would quietly make
## the next gate its first one. One step of the first-parent walk from origin/main's tip:
##   0  a merge whose second parent is the head of a PR merged into main — provenance established
##   3  an integrator tail commit — keep walking to its first parent
##   4  by its paths, a seed-forms retirement (#1648) — its shape is checked, then as 3
##   5  by its paths, an IR coverage floors commit (#1879) — its numbers are checked, then as 3
##   1  anything else — refuse
LAND_TAIL_ORACLE_RE='^(scripts/corpus\.manifest|scripts/idiom\.baseline|scripts/needle\.baseline|scripts/xbackend_diff\.baseline)$'
LAND_TAIL_RESEED_RE='^(package\.al|seed/alatyr|seed/VERSION|seed/HISTORY\.md|scripts/package_cli_test\.sh|CHANGELOG\.md|changelog\.d/[1-9][0-9]*-[a-z0-9-]+\.md)$'
## A seed-forms retirement (#1648): the promotion's gate is red until the promoted seed's newly
## answered form leaves scripts/seed_forms.tsv (scripts/seed_forms_check.sh: "the seed now
## handles"), so a promotion that answers one carries a commit removing that row and deleting its
## planted program. Paths alone say only that it COULD be one (return 4); `seed_retirement_shape_ok`
## checks the shape and `provenance_tail_order_ok` that a reseed sits under it. A workaround comment
## in src/ or lib/ is not part of it: the check does not require its removal, so the rewrite is a
## later PR's. A `tree` row never retires this way: it tracks a tree defect, which no promotion
## answers, so its removal in a tail is refused. What the shape cannot see is WHICH `seed` row the
## promoted seed answers: any of them may go, with its tree-regression guard, while a reseed sits
## under it in a tail no landing has walked yet. That trust is the reseed's own: the integrator's
## tail, gated as the promotion before it is pushed.
LAND_TAIL_RETIRE_RE='^(scripts/seed_forms\.tsv|scripts/seed_forms/[a-z0-9_]+\.al)$'
## An IR coverage floors commit (#1879): paths alone say only that it COULD be one (return 5). The
## gate's ratchet compares a measurement with the committed floor and nothing else, so a direct push
## that lowers a floor would pass the walk and let a later slice drop coverage to it with a green gate.
## `ir_floors_shape_ok` holds what alatyr-integrate states: a floor never goes down unless the same
## commit adds a `## <key>-coverage-ok: #<issue>` ack for it. An ack the parent already carried does
## not count — it excused an earlier shortfall, not this lowering.
## The x86 legacy ceilings (#2044) are a floors file in the walk's sense: the follow commit moves them,
## and `fl_shape_ok` holds each file to its own direction (a floor never down, a ceiling never up).
LAND_TAIL_FLOORS_RE='^(scripts/ir_census\.src\.baseline|scripts/ir_census\.targets\.baseline|scripts/ir_census\.x86legacy\.baseline)$'
main_provenance_step() { # parent-count pr-merged(yes|no|-) changed-paths commit
  [ "$2" = landed ] && return 0
  if [ "$1" -ge 2 ]; then
    [ "$2" = yes ] && return 0
    echo "  REFUSE: main's merge $4 merges a head that is not the head of any PR merged into main."
    return 1
  fi
  if [ "$1" = 1 ] && [ -n "$3" ]; then
    ## The floors are checked before the oracle set that also lists them: a floors commit carries no
    ## other oracle (#1879), so the walk can read its numbers. The one file beside them is the xbackend
    ## baseline, which PHASE 6c's follow commit moves in the same commit when one gate grew both (#1957).
    if printf '%s\n' "$3" | grep -Eq "$LAND_TAIL_FLOORS_RE"; then
      printf '%s\n' "$3" | grep -Evx "$LAND_TAIL_FLOORS_RE|scripts/xbackend_diff\\.baseline" | grep -q . || return 5
      echo "  REFUSE: main's $4 mixes the IR coverage floors with other paths; a floors commit changes"
      echo "          scripts/ir_census.{src,targets,x86legacy}.baseline, and at most scripts/xbackend_diff.baseline"
      echo "          beside them, and nothing else (#1879, #1957, #2044)."
      return 1
    fi
    printf '%s\n' "$3" | grep -Evq "$LAND_TAIL_ORACLE_RE" || return 3
    printf '%s\n' "$3" | grep -Evq "$LAND_TAIL_RESEED_RE" || {
      printf '%s\n' "$3" | grep -qx seed/alatyr && return 3; }
    printf '%s\n' "$3" | grep -Evq "$LAND_TAIL_RETIRE_RE" || {
      printf '%s\n' "$3" | grep -qx scripts/seed_forms.tsv && return 4; }
  fi
  echo "  REFUSE: main's $4 did not come through a pull request — it is neither a PR merge nor an"
  echo "          oracle, reseed or seed-forms retirement commit on top of one (it changes: $(printf '%s' "$3" | tr '\n' ' '))."
  echo "          Land it through a PR, or, if the owner accepts it as it is, re-run with"
  echo "          ALATYR_LAND_ACCEPT_BASE=<origin/main's full sha> to acknowledge it for this one landing."
  return 1
}
## Is <commit> ITSELF what GitHub records as the merge commit of a PR merged into main (#2017)? A PR merged
## by fast-forward is: no commit merges its head, the head is main's tip and is recorded as the merge
## commit, so the walk above read #1989's d205e80b as a direct push and stopped the queue. Input: the PRs
## GitHub associates with the commit, one per line: merged-at, base branch, merge commit, TAB-separated.
main_provenance_landed() { # commit pr-rows -> 0 landed as a PR, 1 not
  [ -n "$1" ] && printf '%s\n' "$2" | awk -F'\t' -v c="$1" '$1 != "" && $2 == "main" && $3 == c { f = 1 } END { exit !f }'
}
## The PR a merge names in its subject (`merge #N: ...`). When a PR landed inside another one, GitHub's
## commits/<head>/pulls answers with either of them, one per call and at random (#2290), so a list without
## the head's own PR proves nothing: PR N itself is then asked. The number only picks the PR to ask; what
## proves the merge is GitHub's record of that PR, checked by main_provenance_pr_ok.
main_provenance_subject_pr() { # subject -> N on stdout; 1 the subject names none
  local n; n="$(printf '%s\n' "$1" | sed -n '1s/^merge #\([1-9][0-9]*\): .*$/\1/p')"
  [ -n "$n" ] && printf '%s\n' "$n"
}
main_provenance_pr_ok() { # second-parent "merged-at TAB base-branch TAB head" -> 0 that PR merged it, 1 not
  [ -n "$1" ] && printf '%s\n' "$2" | awk -F'\t' -v h="$1" 'NR == 1 && $1 != "" && $2 == "main" && $3 == h { f = 1 } END { exit !f }'
}
## Is a return-4 commit a retirement in fact? Input: its `git diff-tree --name-status -r` lines and the
## +/- lines of its scripts/seed_forms.tsv diff. It modifies the registry, deletes at least one planted
## program and adds none; the removed rows are exactly the deleted programs; and the registry gains no
## line but its `# live-rows:` count — so no row was added, re-dated or rewritten under a promotion's name.
seed_retirement_shape_ok() { # name-status-lines tsv-diff-lines -> 0 ok, 1 not (says why)
  local st p n del=0 why="" gone=""
  while IFS=$'\t' read -r st p; do
    [ -n "$st" ] || continue
    case "$st:$p" in
      M:scripts/seed_forms.tsv) ;;
      D:scripts/seed_forms/*.al)
        del=$((del + 1)); n="$(basename "$p" .al)"; gone="$gone$n"$'\n'
        printf '%s\n' "$2" | grep -q "^-$n"$'\t' || why="$why its deleted $p has no removed row;" ;;
      *) why="$why it ${st} $p;" ;;
    esac
  done <<< "$1"
  [ "$del" -gt 0 ] || why="$why it deletes no planted program;"
  for n in $(printf '%s\n' "$2" | sed -n 's/^-\([a-z0-9_][a-z0-9_]*\)\t.*$/\1/p'); do
    printf '%s' "$gone" | grep -qx "$n" || why="$why it removes row $n but keeps its program;"
  done
  printf '%s\n' "$2" | grep -E '^-[a-z0-9_]+'$'\t' | awk -F'\t' '$2 != "seed"' | grep -q . &&
    why="$why it removes a row whose state is not seed (a tree defect no promotion answers);"
  n="$(printf '%s\n' "$2" | grep -c '^+')"
  [ "$n" -le 1 ] && ! printf '%s\n' "$2" | grep '^+' | grep -Evq '^\+# live-rows: [0-9]+$' ||
    why="$why it adds registry lines other than the live-rows count;"
  [ -z "$why" ] && return 0
  echo "  REFUSE: not a seed-forms retirement:$why"
  return 1
}
seed_retirement_commit_ok() { # commit — the shape, read from git
  seed_retirement_shape_ok "$(git diff-tree --no-commit-id --name-status -r "$1")" \
    "$(git diff-tree -p --no-color --no-ext-diff --no-textconv "$1^" "$1" -- scripts/seed_forms.tsv |
       sed -n '/^@@/,$p' | grep -E '^[+-]')"
}
## Does one floor file's change keep every number, or lower one only under an ack it adds? Input: the
## path (for the message), the parent's text and the commit's text. Every `<key>=<n>` of the parent
## must survive with a number at least as large (the smallest, if the key repeats), unless the new text
## has a `## <key>-coverage-ok:` line citing `#<issue>` that the parent did not have verbatim. A key the
## parent lacked is new coverage, not a lowering. Parsing the rest is ir_census.sh's: the gate refuses
## a malformed floor file on its next run.
ir_floors_shape_ok() { # path parent-text commit-text -> 0 ok, 1 not (says why)
  local line k v nv a acked why=""
  while IFS= read -r line; do
    case "$line" in [a-z0-9_]*=*) ;; *) continue ;; esac
    k="${line%%=*}"; v="${line#*=}"
    case "$v" in ''|*[!0-9]*) continue ;; esac
    nv="$(printf '%s\n' "$3" | awk -F= -v k="$k" '$1 == k { if (m == "" || $2 + 0 < m + 0) m = $2 } END { print m }')"
    case "$nv" in
      '') why="$why it drops $k (was $v);"; continue ;;
      *[!0-9]*) why="$why its $k is not a number ($nv);"; continue ;;
    esac
    [ "$nv" -lt "$v" ] || continue
    acked=no
    while IFS= read -r a; do
      [ -n "$a" ] || continue
      printf '%s\n' "$2" | grep -qxF -- "$a" || acked=yes
    done <<< "$(printf '%s\n' "$3" | grep -E "^## ${k}-coverage-ok:.*#[0-9]")"
    [ "$acked" = yes ] || why="$why it lowers $k $v -> $nv with no '## $k-coverage-ok: #<issue>' ack of its own;"
  done <<< "$2"
  [ -z "$why" ] && return 0
  echo "  REFUSE: $1 is not an IR coverage floors follow:$why"
  echo "          A floor never goes down without an ack (alatyr-integrate, #1879)."
  return 1
}
## Does the x86 legacy ceilings file's change only LOWER src/lib/corpus (#2044)? Input as above. Every
## line that is not `src=`/`lib=`/`corpus=` — `refused=`, the prose, any `## <set>-legacy-ok` ack — must
## stay byte for byte, and each of the three must be present, decimal, and no higher than the parent's.
## A raise is a reviewed PR's (the ratchet's own message says so), never a landing tail's.
x86_ceilings_shape_ok() { # path parent-text commit-text -> 0 ok, 1 not (says why)
  local k v nv why=""
  [ "$(printf '%s\n' "$2" | grep -Ev '^(src|lib|corpus)=')" = "$(printf '%s\n' "$3" | grep -Ev '^(src|lib|corpus)=')" ] ||
    why="$why it changes a line other than src=/lib=/corpus= (refused=, the prose, an ack);"
  for k in src lib corpus; do
    v="$(printf '%s\n' "$2" | sed -n "s/^$k=//p")"; nv="$(printf '%s\n' "$3" | sed -n "s/^$k=//p")"
    case "$v" in ''|*[!0-9]*) why="$why the parent's $k is not one number ($v);"; continue ;; esac
    case "$nv" in ''|*[!0-9]*) why="$why its $k is not one number ($nv);"; continue ;; esac
    [ "$nv" -le "$v" ] || why="$why it raises the $k ceiling $v -> $nv;"
  done
  [ -z "$why" ] && return 0
  echo "  REFUSE: $1 is not an x86 legacy ceilings follow:$why"
  echo "          A ceiling never goes up in a landing tail (#2044); raise one in a reviewed PR."
  return 1
}
## The rule for one floors-or-ceilings file, by its path.
fl_shape_ok() { # file msg parent-text commit-text
  if [ "$1" = scripts/ir_census.x86legacy.baseline ]; then x86_ceilings_shape_ok "$2" "$3" "$4"
  else ir_floors_shape_ok "$2" "$3" "$4"; fi
}
ir_floors_commit_ok() { # commit — every floor or ceiling file it changes, read from git
  local p rc=0
  for p in $(git diff-tree --no-commit-id --name-only -r "$1" | grep -E "$LAND_TAIL_FLOORS_RE"); do
    fl_shape_ok "$p" "$p in $(git rev-parse --short "$1")" \
      "$(git show "$1^:$p" 2>/dev/null)" "$(git show "$1:$p" 2>/dev/null)" || rc=1
  done
  return $rc
}
## The tail's kinds from main's tip down to the PR merge (oracle, reseed, retire): a retirement counts
## only above a reseed, the promotion that answers its form. One pushed alone is a row dropped ungated.
provenance_tail_order_ok() { # kind... (tip first)
  local k need=0
  for k in "$@"; do
    case "$k" in retire) need=1 ;; reseed) need=0 ;; esac
  done
  [ "$need" = 0 ] && return 0
  echo "  REFUSE: a seed-forms retirement in main's tail has no reseed under it: a row was dropped"
  echo "          by a direct push, not by the promotion whose seed answers its form."
  return 1
}

## THE XBACKEND BASELINE FOLLOWS EVERY LANDING (#1383). The full gate holds the ratchet on the paths
## that already had a test and reports what the landing newly covers, `new-paths=N new-rows=M` on its
## one `xbackend diff: paths=` line. Once the object is on main those paths are existing, so a baseline
## left where it was turns every next gate on main red on the ratchet alone (#1309 did that to 906/2487).
## So every landing that adds coverage — land.sh's PHASE 6c, oracle or not, and the queue's batch path
## through `--xbackend-follow` — publishes one more commit: the gated object's baseline with `paths`
## and `rows` moved by exactly N and M, every other line unchanged, and nothing else. It is arithmetic
## on the parent's file, not a re-measurement: a re-measured `--write` would also LOWER the line where
## the gate measured less, and lowering is a reviewed follow-up of its own (alatyr-integrate §4). The
## gate's verdict covers the parent; the commit changes one file the gate does not build from, and
## xb_follow_commit_check proves that shape before anything publishes it. N=M=0 makes no commit.
## #1526 adds the line's second pair, `x86fix-paths=P x86fix-rows=R`: an x86_64 fix on an existing path
## whose twins stay at a trap or refusal listed under an open issue. The move is then N+P and M+R, and
## the commit message names each x86fix row with its issue, from the gate's `xbackend x86fix:` lines.
XB_BASELINE=scripts/xbackend_diff.baseline
XB_DIR='(run [0-9]+|trap|reject)'   # an `## expect:` outcome as an x86fix row prints it (never `accept`)
xb_follow_gate_line() { # gate-log -> prints its one `xbackend diff: paths=` line; 1 none or several
  local n
  n="$(grep -c '^xbackend diff: paths=' "$1" 2>/dev/null)"
  [ "$n" = 1 ] && { grep '^xbackend diff: paths=' "$1"; return 0; }
  echo "  REFUSE: the gate log $1 holds ${n:-no} 'xbackend diff: paths=' line(s), not one: what this"
  echo "          landing newly covered is unknown, and an unknown is not zero."
  return 1
}
## Since #1526 the line ends in a second pair, `x86fix-paths=P x86fix-rows=R`: rows on an EXISTING path
## where x86_64 now meets the fixture's `## expect:` and every twin row is a trap or refusal listed under
## an open issue (xbackend_diff.sh, xb_x86fix_current). They leave the ratchet line like coverage, so
## the baseline follows them too. A line from before #1526 carries no such pair and reads as P=R=0.
xb_follow_coverage() { # gate-line -> "N M P R"; 1 when the line does not end in new-paths=N new-rows=M [x86fix-paths=P x86fix-rows=R]
  local c
  c="$(printf '%s\n' "$1" | sed -n 's/^xbackend diff: paths=[0-9][0-9]* .* new-paths=\([0-9][0-9]*\) new-rows=\([0-9][0-9]*\) x86fix-paths=\([0-9][0-9]*\) x86fix-rows=\([0-9][0-9]*\)$/\1 \2 \3 \4/p')"
  [ -n "$c" ] || c="$(printf '%s\n' "$1" | sed -n 's/^xbackend diff: paths=[0-9][0-9]* .* new-paths=\([0-9][0-9]*\) new-rows=\([0-9][0-9]*\)$/\1 \2 0 0/p')"
  [ -n "$c" ] || return 1
  echo "$c"
}
## The x86fix rows, by name, from the same log:
## `xbackend x86fix: <path> <backend> <phase/exit> #<issue> expect: <base> -> <head>`, the last part the
## fixture's x86_64 directive at the base and at the gated object (xbackend_diff.sh clause 5b).
## Their number must be the line's R and their distinct paths its P, or what the baseline would bless
## is not what the gate named: refused, never guessed.
xb_follow_x86fix_rows() { # gate-log P R -> the rows, one per line; 1 REFUSE
  local rows n np
  rows="$(grep '^xbackend x86fix: ' "$1" 2>/dev/null | sed 's/^xbackend x86fix: //')"
  n="$(printf '%s' "$rows" | grep -c .)"
  np="$(printf '%s\n' "$rows" | awk 'NF { print $1 }' | sort -u | grep -c .)"
  if [ "$n" != "$3" ] || [ "$np" != "$2" ] ||
     { [ -n "$rows" ] && printf '%s\n' "$rows" | grep -vqE "^test/[^ ]+\\.al (aarch64|riscv64|wasm) [a-z_]+/[0-9]+ #[0-9]+ expect: $XB_DIR -> $XB_DIR\$"; }; then
    echo "  REFUSE: the gate reported x86fix-paths=$2 x86fix-rows=$3 but named $np path(s) in $n well-formed"
    echo "          'xbackend x86fix:' row(s); what the baseline would bless is not what the gate named."
    return 1
  fi
  [ -z "$rows" ] || printf '%s\n' "$rows"
}
xb_follow_baseline_text() { # parent-baseline-text N M -> that text with paths+N rows+M; 1 malformed
  printf '%s\n' "$1" | awk -F= -v np="$2" -v nr="$3" '
    $1 == "paths" { if ($2 !~ /^[0-9]+$/ || NF != 2) bad = 1; printf "paths=%d\n", $2 + np; p++; next }
    $1 == "rows"  { if ($2 !~ /^[0-9]+$/ || NF != 2) bad = 1; printf "rows=%d\n", $2 + nr; r++; next }
    { print }
    END { if (p != 1 || r != 1 || bad) exit 1 }'
}
xb_follow_body() { # gate-object gate-line N M P R x86fix-rows old-paths old-rows PR... -> the xbackend part of the message
  local obj="$1" line="$2" np="$3" nr="$4" fp="$5" fr="$6" fixrows="$7" op="$8" orow="$9" prs tp tr changed; shift 9
  tp=$((np + fp)); tr=$((nr + fr))
  prs="$(printf '#%s, ' "$@" | sed 's/, $//')"
  if [ "$#" -gt 1 ]; then
    printf 'The batch %s was gated as one object, %s. Its full gate held the\n' "$prs" "$(git rev-parse --short "$obj")"
  else
    printf 'The full gate on %s (the landing of %s) held the\n' "$(git rev-parse --short "$obj")" "$prs"
  fi
  printf 'xbackend ratchet on the paths and rows that already had a test, and reported %s path(s)\n' "$np"
  printf 'and %s row(s) as NEWLY COVERED: fixtures this landing adds, whose cross-backend difference was\n' "$nr"
  printf 'already in the compiler with no test on it.'
  if [ "$fp" != 0 ] || [ "$fr" != 0 ]; then
    printf ' It also reported %s path(s) and %s row(s) as X86_64 FIXED:\n' "$fp" "$fr"
    printf 'existing paths where x86_64 now meets the fixture'"'"'s expect: and did not at the base, while every\n'
    printf 'twin row is a trap or refusal listed in scripts/known-deviations.tsv under an open issue (#1526):\n\n'
    printf '%s\n' "$fixrows" | sed 's/^/  /'
    printf '\n'
    printf 'Each row ends in the x86_64 `## expect:` at the base and at the gated object.\n'
    changed="$(printf '%s\n' "$fixrows" | awk '{ p = $1; sub(/.* expect: /, ""); split($0, d, " -> ") } d[1] != d[2] { print p ": " $0 }' | sort -u)"
    if [ -n "$changed" ]; then
      printf 'Where they differ, the base registered a trap or a reject and this landing states the value\n'
      printf 'the fix now meets; check that value against the specification:\n\n'
      printf '%s\n' "$changed" | sed 's/^/  directive changed: /'
    fi
    printf '\n'
  else
    printf '\n'
  fi
  printf 'After the push those paths are existing, so the line moves by exactly those figures and by nothing\n'
  printf 'else: paths %s -> %s, rows %s -> %s, every other line unchanged (#1383, #1526).\n' \
    "$op" "$((op + tp))" "$orow" "$((orow + tr))"
  printf '\nThe gate'"'"'s line, verbatim:\n\n  %s\n' "$line"
}
## THE IR COVERAGE FLOORS FOLLOW IN THE SAME COMMIT (#1957). The gate's IR stage holds
## scripts/ir_census.{src,targets}.baseline as floors and passes coverage above one with a note,
## `ir src ratchet: NOTE — <set>/ GREW its builder coverage A -> B; …` or `ir targets ratchet: <backend>
## GREW its IR coverage A -> B; …` (ir_census.sh). A floor left at A lets a later slice fall back to it
## with the gate green, so the follow commit sets each grown number to the gate's B. Every other line,
## every `## <key>-coverage-ok` ack included, stays verbatim: this is the gate's own figure written
## into the parent's file, never a re-measurement (`--ratchet-write` would drop the acks), and a floor
## that did not grow is not touched. A is checked against the parent's floor: a gate that measured
## against another floor did not gate this object. The two "held" lines prove the IR stage ran in this
## log; a log without them says nothing about the floors, and an unknown is not zero.
FL_SRC=scripts/ir_census.src.baseline
FL_TARGETS=scripts/ir_census.targets.baseline
FL_SRC_HELD='ir src ratchet: src/ and lib/ builder coverage at or above the baseline ('
FL_TARGETS_HELD='ir targets gate: all four backends lower from the shared IR, at or above the baseline'
## THE X86 LEGACY CEILINGS FOLLOW TOO (#2044). The x86 legacy ratchet (ir_census.sh, #1993) holds
## scripts/ir_census.x86legacy.baseline as CEILINGS and passes a set that fell with `x86 legacy ratchet:
## NOTE — <set> FELL A -> B; lower the ceiling when landing.` Nobody did: src fell 2141 -> 1772 and its
## ceiling stayed for three days (#2042 lowered it by hand), room for a later change to move functions
## back onto `emit_fn` with the gate green. So the same commit lowers src/lib/corpus to the gate's B, the
## mirror of a floor: only down, never up. `refused=` and every `#` line stay verbatim: `refused` moves
## by hand with the prose that says why each refusal is right. The held line proves the census ran.
FL_X86=scripts/ir_census.x86legacy.baseline
FL_X86_HELD='x86 legacy gate: every set at or below its legacy ceiling ('
fl_follow_lines() { # gate-log -> its GREW lines and its followed FELL lines, verbatim
  LC_ALL=C grep -E '^ir (src|targets) ratchet: .*GREW|^x86 legacy ratchet: NOTE — (src|lib|corpus) FELL' "$1" 2>/dev/null
}
fl_rows_of() { # GREW/FELL lines on stdin -> "path key A B" for each that reads; any other line prints nothing
  LC_ALL=C sed -nE \
    -e "s#^ir src ratchet: NOTE — (src|lib)/ GREW its builder coverage ([0-9]+) -> ([0-9]+); raise the floor when landing\\.\$#$FL_SRC \\1 \\2 \\3#p" \
    -e "s#^ir targets ratchet: (x86_64|aarch64|riscv64|wasm) GREW its IR coverage ([0-9]+) -> ([0-9]+); raise the floor when landing\\.\$#$FL_TARGETS \\1 \\2 \\3#p" \
    -e "s#^x86 legacy ratchet: NOTE — (src|lib|corpus) FELL ([0-9]+) -> ([0-9]+); lower the ceiling when landing\\.\$#$FL_X86 \\1 \\2 \\3#p"
}
fl_follow_grew() { # gate-log -> "path key A B" per grown floor or fallen ceiling, one per line; 1 REFUSE (says why)
  local log="$1" n raw rows why=""
  n="$(grep -c -- "^$FL_SRC_HELD" "$log" 2>/dev/null)"; [ "$n" = 1 ] || why="$why ${n:-no} '${FL_SRC_HELD% (}' lines;"
  n="$(grep -cxF -- "$FL_TARGETS_HELD" "$log" 2>/dev/null)"; [ "$n" = 1 ] || why="$why ${n:-no} '$FL_TARGETS_HELD' lines;"
  n="$(grep -c -- "^$FL_X86_HELD" "$log" 2>/dev/null)"; [ "$n" = 1 ] || why="$why ${n:-no} '${FL_X86_HELD% (}' lines;"
  raw="$(fl_follow_lines "$log")"
  rows="$(printf '%s\n' "$raw" | fl_rows_of)"
  [ "$(printf '%s' "$raw" | grep -c .)" = "$(printf '%s' "$rows" | grep -c .)" ] ||
    why="$why a GREW or FELL line that does not read as '<key> A -> B';"
  n="$(printf '%s\n' "$rows" | awk 'NF { print $1, $2 }' | sort | uniq -d)"
  [ -z "$n" ] || why="$why $(printf '%s' "$n" | awk '{ print $2 }' | tr '\n' ' ')reported twice;"
  n="$(printf '%s\n' "$rows" | awk -v x="$FL_X86" 'NF && $1 != x && $4 + 0 <= $3 + 0 { print $2 }')"
  [ -z "$n" ] || why="$why $(printf '%s' "$n" | tr '\n' ' ')'GREW' to no more than its floor;"
  n="$(printf '%s\n' "$rows" | awk -v x="$FL_X86" 'NF && $1 == x && $4 + 0 >= $3 + 0 { print $2 }')"
  [ -z "$n" ] || why="$why $(printf '%s' "$n" | tr '\n' ' ')'FELL' to no less than its ceiling;"
  if [ -n "$why" ]; then
    echo "  REFUSE: the gate log $log does not say what the IR floors must follow:$why"
    echo "          the IR stage's lines are unknown here, and an unknown is not zero (#1957)."
    return 1
  fi
  [ -z "$rows" ] || printf '%s\n' "$rows"
}
## The parent's floor file with each grown key set to B. Every grown key must be on exactly one
## `<key>=A` line, A the gate's own; every other line is printed as it was.
fl_follow_text() { # parent-text grew-rows-for-this-file -> the new text; 1 REFUSE (says why)
  FL_GREW="$2" awk '
    BEGIN { n = split(ENVIRON["FL_GREW"], g, "\n")
            for (i = 1; i <= n; i++) if (split(g[i], f, " ") == 4) { a[f[2]] = f[3]; b[f[2]] = f[4] } }
    { k = $0; sub(/=.*/, "", k) }
    /^#/ || index($0, "=") == 0 || !(k in a) { out[++o] = $0; next }
    { v = substr($0, length(k) + 2); seen[k]++
      if (v != a[k]) bad = bad " " k "=" v " where the gate measured against " a[k] ";"
      out[++o] = k "=" b[k] }
    END { for (k in a) if (seen[k] != 1) bad = bad " " k " is on " (seen[k] + 0) " lines, not one;"
          if (bad != "") { print "  REFUSE: the parent'"'"'s floors are not the ones the gate held:" bad; exit 1 }
          for (i = 1; i <= o; i++) print out[i] }' <<< "$1"
}
fl_follow_body() { # gate-log grew-rows -> the floors part of the message
  printf 'The full gate'"'"'s IR stage measured coverage above the IR floors (#1786), or x86_64 legacy\n'
  printf 'emission below its ceilings (#1993). Once this lands that is the new floor or ceiling, so each\n'
  printf 'moved number is set to the gate'"'"'s measurement and every other line, every ack, refused= and\n'
  printf 'the prose included, stays as it was (#1957, #2044):\n\n'
  printf '%s\n' "$2" | awk 'NF { printf "  %s: %s %s -> %s\n", $1, $2, $3, $4 }'
  printf '\nThe gate'"'"'s lines, verbatim:\n\n'
  fl_follow_lines "$1" | sed 's/^/  /'
}
## Does commit C sit on PARENT, move the xbackend baseline by exactly N/M, set exactly the grown IR
## floors (GREW rows, `path key A B`) to their B, and change no other file? Prints each refusal. The
## file set is the moved ones: the xbackend baseline when N/M is not zero (or when nothing else moves),
## each floor file with a grown key. A floor that goes down is refused twice over: by the exact text,
## and by ir_floors_shape_ok, the rule the provenance walk holds a floors commit to (#1879).
xb_follow_commit_check() { # parent commit N M [grew-rows] -> 0 ok, 1 REFUSE
  local parent="$1" c="$2" np="$3" nr="$4" grew="${5:-}" fail=0 paths wantp want pm cm f fr
  [ "$(git rev-list --parents -n 1 "$c" 2>/dev/null | wc -w | tr -d ' ')" = 2 ] &&
    [ "$(git rev-parse "$c^" 2>/dev/null)" = "$(git rev-parse "$parent^{commit}" 2>/dev/null)" ] ||
    { echo "  REFUSE: the baseline commit $c is not the one child of the gated object $parent"; fail=1; }
  wantp="$( { { [ "$np" != 0 ] || [ "$nr" != 0 ] || [ -z "$grew" ]; } && echo "$XB_BASELINE"
              printf '%s\n' "$grew" | awk 'NF { print $1 }'; } | sort -u)"
  paths="$(git diff --name-only "$parent" "$c" 2>/dev/null | sort)"
  [ "$paths" = "$wantp" ] ||
    { echo "  REFUSE: the baseline commit changes {$(printf '%s' "$paths" | tr '\n' ' ')}, not {$(printf '%s' "$wantp" | tr '\n' ' ')} alone"; fail=1; }
  for f in $wantp; do
    pm="$(git ls-tree "$parent" -- "$f" | cut -d' ' -f1)"; cm="$(git ls-tree "$c" -- "$f" | cut -d' ' -f1)"
    [ -n "$pm" ] && [ "$pm" = "$cm" ] || { echo "  REFUSE: $f's mode moved ($pm -> $cm)"; fail=1; }
    if [ "$f" = "$XB_BASELINE" ]; then
      if want="$(xb_follow_baseline_text "$(git show "$parent:$XB_BASELINE" 2>/dev/null)" "$np" "$nr")"; then
        [ "$(printf '%s\n' "$want" | git hash-object --stdin)" = "$(git rev-parse "$c:$XB_BASELINE" 2>/dev/null)" ] ||
          { echo "  REFUSE: $XB_BASELINE in $c is not the parent's moved by exactly paths+$np rows+$nr"; fail=1; }
      else
        echo "  REFUSE: the parent's $XB_BASELINE is malformed (one paths= and one rows= line, decimal)"; fail=1
      fi
      continue
    fi
    fr="$(printf '%s\n' "$grew" | awk -v f="$f" '$1 == f')"
    if want="$(fl_follow_text "$(git show "$parent:$f" 2>/dev/null)" "$fr")"; then
      [ "$(printf '%s\n' "$want" | git hash-object --stdin)" = "$(git rev-parse "$c:$f" 2>/dev/null)" ] ||
        { echo "  REFUSE: $f in $c is not the parent's with exactly $(printf '%s' "$fr" | awk '{ printf "%s=%s ", $2, $4 }')set"; fail=1; }
    else
      printf '%s\n' "$want"; fail=1
    fi
    fl_shape_ok "$f" "$f in $c" "$(git show "$parent:$f" 2>/dev/null)" "$(git show "$c:$f" 2>/dev/null)" || fail=1
  done
  return "$fail"
}
## Make the baselines commit on TOP from the gate's log, by plumbing: no checkout moves, so the queue can
## run it beside the tree it gated. The xbackend line is read from GATE-LOG, the IR floors' lines from
## $XB_IR_LOG when set (PHASE 6c: full.sh writes them to another file), else from the same log (the
## gate's whole output: the queue's, gate.yml's gate.log). Last line `xbackend-follow: none` (nothing
## moves, no commit) or `xbackend-follow: commit <sha> paths+N rows+M[ floors+K]`; the name and the shape
## without floors are #1383's, so a queue.sh from before #1957 still reads every commit it can check.
## Anything it refuses exits 1 with the reasons.
xb_follow() { # top gate-log PR...
  local top="$1" log="$2" line cov np nr fp fr tp tr fixrows grew nfl text blob idx tree mode c op orow trc f prs; shift 2
  line="$(xb_follow_gate_line "$log")" || { printf '%s\n' "$line"; return 1; }
  cov="$(xb_follow_coverage "$line")" ||
    { echo "  REFUSE: the gate's line names no new-paths=/new-rows= pair: $line"; return 1; }
  read -r np nr fp fr <<< "$cov"
  fixrows="$(xb_follow_x86fix_rows "$log" "$fp" "$fr")" || { printf '%s\n' "$fixrows"; return 1; }
  grew="$(fl_follow_grew "${XB_IR_LOG:-$log}")" || { printf '%s\n' "$grew"; return 1; }
  nfl="$(printf '%s' "$grew" | grep -c .)"
  tp=$((np + fp)); tr=$((nr + fr))
  echo "  the gate: $line"
  [ -z "$fixrows" ] || printf '%s\n' "$fixrows" | sed 's/^/  x86_64 fixed, twin listed: /'
  [ -z "$grew" ] || printf '%s\n' "$grew" | awk '{ printf "  IR floor grew: %s %s %s -> %s\n", $1, $2, $3, $4 }'
  if [ "$tp" = 0 ] && [ "$tr" = 0 ] && [ "$nfl" = 0 ]; then echo "xbackend-follow: none"; return 0; fi
  idx="$(git rev-parse --absolute-git-dir)/xb-follow-index.$$"
  GIT_INDEX_FILE="$idx" git read-tree "$top" || { rm -f "$idx"; echo "  REFUSE: could not read $top"; return 1; }
  if [ "$tp" != 0 ] || [ "$tr" != 0 ]; then
    text="$(git show "$top:$XB_BASELINE" 2>/dev/null)"
    op="$(printf '%s\n' "$text" | sed -n 's/^paths=//p')"; orow="$(printf '%s\n' "$text" | sed -n 's/^rows=//p')"
    text="$(xb_follow_baseline_text "$text" "$tp" "$tr")" ||
      { rm -f "$idx"; echo "  REFUSE: $XB_BASELINE in $top is malformed"; return 1; }
    mode="$(git ls-tree "$top" -- "$XB_BASELINE" | cut -d' ' -f1)"
    blob="$(printf '%s\n' "$text" | git hash-object -w --stdin)" &&
      GIT_INDEX_FILE="$idx" git update-index --cacheinfo "$mode,$blob,$XB_BASELINE" ||
      { rm -f "$idx"; echo "  REFUSE: could not stage $XB_BASELINE"; return 1; }
  fi
  for f in $(printf '%s\n' "$grew" | awk 'NF { print $1 }' | sort -u); do
    text="$(fl_follow_text "$(git show "$top:$f" 2>/dev/null)" "$(printf '%s\n' "$grew" | awk -v f="$f" '$1 == f')")" ||
      { rm -f "$idx"; printf '%s\n' "$text"; return 1; }
    mode="$(git ls-tree "$top" -- "$f" | cut -d' ' -f1)"
    [ -n "$mode" ] && blob="$(printf '%s\n' "$text" | git hash-object -w --stdin)" &&
      GIT_INDEX_FILE="$idx" git update-index --cacheinfo "$mode,$blob,$f" ||
      { rm -f "$idx"; echo "  REFUSE: could not stage $f"; return 1; }
  done
  tree="$(GIT_INDEX_FILE="$idx" git write-tree)"; trc=$?
  rm -f "$idx"
  [ "$trc" = 0 ] || { echo "  REFUSE: could not build the baseline commit's tree"; return 1; }
  prs="$(printf '#%s, ' "$@" | sed 's/, $//')"
  c="$( { printf 'chore(gates): baselines follow the landing of %s\n\n' "$prs"
          if [ "$tp" != 0 ] || [ "$tr" != 0 ]; then
            xb_follow_body "$top" "$line" "$np" "$nr" "$fp" "$fr" "$fixrows" "$op" "$orow" "$@"; printf '\n'
          fi
          [ -z "$grew" ] || { fl_follow_body "${XB_IR_LOG:-$log}" "$grew"; printf '\n'; }
          printf 'Checked before publishing (scripts/land.sh xb_follow_commit_check): the commit changes\n\n'
          git diff --name-only "$top" "$tree" | sed 's/^/  /'
          printf '\nand nothing else, its one parent is the gated object %s, and each file is the\n' "$(git rev-parse --short "$top")"
          printf 'parent'"'"'s moved by exactly the gate'"'"'s figures above, no floor lower. A PR never raises these\n'
          printf 'numbers: land.sh PHASE 2 takes a lone lowering of the xbackend baseline (#1019, #2628), the floors are the\n'
          printf 'landing'"'"'s to move (alatyr-integrate, #1786).\n'
        } | git commit-tree "$tree" -p "$top")" ||
    { echo "  REFUSE: git commit-tree failed"; return 1; }
  message_shape_check "baseline commit $c" "$(git log -1 --format=%b "$c")" || return 1
  attribution_trailer_check "baseline commit $c" "$(git log -1 --format=%B "$c")" || return 1
  xb_follow_commit_check "$top" "$c" "$tp" "$tr" "$grew" || return 1
  if [ "$nfl" = 0 ]; then echo "xbackend-follow: commit $c paths+$tp rows+$tr"
  else echo "xbackend-follow: commit $c paths+$tp rows+$tr floors+$nfl"; fi
}
## The publish rule, PHASE 6c's last word before the GREEN verdict: anything to follow means the object
## to publish is a commit whose parent is the gated object; nothing means the gated object itself. N/M
## are the xbackend move, K the grown IR floors (#1957). PHASE 6c builds its arguments from what it just
## made, so today it cannot refuse; it holds the rule against a later edit of that phase. The queue does
## not call it: queue_follow re-checks land.sh's commit itself (#1386).
xb_follow_publish_ok() { # N M top publish publish-parent [K] -> 0 ok, 1 REFUSE
  if [ "$1" = 0 ] && [ "$2" = 0 ] && [ "${6:-0}" = 0 ]; then
    [ "$4" = "$3" ] && return 0
    echo "  REFUSE: the gate added no coverage, yet the published object is not the gated one"; return 1
  fi
  [ "$4" != "$3" ] && [ "$5" = "$3" ] && return 0
  echo "  REFUSE: the gate reported new-paths=$1 new-rows=$2 and ${6:-0} grown IR floor(s), but $4 is not the"
  echo "          baseline commit on $3: pushing it would leave every next gate on main red on the ratchet"
  echo "          alone (#1383), or a grown floor where a later slice can fall back to it (#1957)"
  return 1
}

## THE FOLLOW RIDES IN THE NEXT MERGE (#2074, #2079). A follow commit of its own is one more
## first-parent commit per landing (15 of 47 in the week to 2026-12-11), and main's tip is then an
## object no gate ran on. So the queue records the gate's lines as a PENDING follow and pushes the gated
## object alone; the NEXT merge it composes onto that object carries the follow inside the merge commit,
## before that merge is gated. The floors and ceilings are only looser while they lag, by one landing's
## delta, and the queue's gate runs on the merge that carries the follow, so no queue landing uses the
## slack; a hand landing while a follow is pending is refused (land_pending_follow_check). The xbackend
## baseline lagging is worse: below the measured count it turns a gate on the gated object red on the
## ratchet (#1309). It rides in the next merge too (#2079); a gate on an older base reads the line from
## the merge on origin/main that carried it (scripts/pending_follow.sh, `--follow-merge-ok` below), and
## a gate in the window before that merge lands says its red is class `baseline` when that is all it is.
##
## The merge carries the gate's lines in its message, `Baselines-follow: <gated sha> (…)` and below it
## each line quoted with two spaces: the xbackend line and its `xbackend x86fix:` rows, the three "held"
## lines, and every GREW/FELL line. follow_merge_ok proves, from the commit alone, that its baseline
## files are its first parent's moved by exactly those lines (fm_follow_texts: the same
## xb_follow_baseline_text and fl_follow_text arithmetic as the follow commit) and that no member
## changed any of them (#2143: one the follow does not move may carry the member's change). The
## provenance walk (PHASE 1b) asks it of every merge that carries the section; a merge without one is
## what it was before.
FM_SECTION='Baselines-follow:'
FM_COMPOSED='Baselines-composed:'   # #2164: one line per baseline line the member and the follow both move
FM_FILES="$XB_BASELINE $FL_SRC $FL_TARGETS $FL_X86"
fm_quote_lines() { # gate-log -> the lines a follow is computed from, verbatim, in log order
  LC_ALL=C grep -E '^xbackend diff: paths=|^xbackend x86fix: |^ir src ratchet: |^ir targets (gate|ratchet): |^x86 legacy (gate|ratchet): ' "$1" 2>/dev/null
}
## The section of a commit message. Prints the gated sha on the first line, then the quoted lines
## without their indent. 3 when the message has no section; 1 when it has one that does not read
## (two sections, an abbreviated sha, no quoted line).
fm_section() { # message
  local n sha
  n="$(printf '%s\n' "$1" | grep -c "^$FM_SECTION")"
  [ "$n" = 0 ] && return 3
  [ "$n" = 1 ] || { echo "  REFUSE: the message has $n '$FM_SECTION' lines, not one"; return 1; }
  sha="$(printf '%s\n' "$1" | sed -n "s/^$FM_SECTION \\([0-9a-f]\\{40\\}\\)\\( .*\\)\\{0,1\\}\$/\\1/p")"
  [ -n "$sha" ] || { echo "  REFUSE: the '$FM_SECTION' line names no full gated sha"; return 1; }
  printf '%s\n' "$sha"
  printf '%s\n' "$1" | awk -v s="$FM_SECTION" '
    index($0, s) == 1 { on = 1; next }
    on && /^  / { print substr($0, 3); q++; next }
    on { exit }
    END { if (!q) exit 1 }' || { echo "  REFUSE: the '$FM_SECTION' section quotes no gate line"; return 1; }
}
## The baseline files a follow's gate lines move, each as it is in BASE moved by exactly those lines:
## the xbackend baseline by new + x86fix (xb_follow_baseline_text; the x86fix rows named as
## xb_follow_x86fix_rows asks), each floor or ceiling by fl_follow_text (A checked against BASE's file).
## Writes each moved file's new text to DIR/<path> and prints the paths, one per line; nothing when the
## lines move nothing. 1 REFUSE (says why): the one place a carried or pending follow is computed.
fm_follow_texts() { # base lines-file dir
  local base="$1" lines="$2" dir="$3" line cov np nr fp fr grew f text out=""
  line="$(xb_follow_gate_line "$lines")" || { printf '%s\n' "$line"; return 1; }
  cov="$(xb_follow_coverage "$line")" ||
    { echo "  REFUSE: the follow's 'xbackend diff:' line names no new-paths=/new-rows= pair: $line"; return 1; }
  read -r np nr fp fr <<< "$cov"
  text="$(xb_follow_x86fix_rows "$lines" "$fp" "$fr")" || { printf '%s\n' "$text"; return 1; }
  grew="$(fl_follow_grew "$lines")" || { printf '%s\n' "$grew"; return 1; }
  if [ "$((np + fp))" != 0 ] || [ "$((nr + fr))" != 0 ]; then
    text="$(xb_follow_baseline_text "$(git show "$base:$XB_BASELINE" 2>/dev/null)" "$((np + fp))" "$((nr + fr))")" ||
      { echo "  REFUSE: $XB_BASELINE in $base is malformed (one paths= and one rows= line, decimal)"; return 1; }
    mkdir -p "$dir/$(dirname "$XB_BASELINE")" && printf '%s\n' "$text" > "$dir/$XB_BASELINE" ||
      { echo "  REFUSE: could not write $dir/$XB_BASELINE"; return 1; }
    out="$XB_BASELINE"
  fi
  for f in $(printf '%s\n' "$grew" | awk 'NF { print $1 }' | sort -u); do
    git cat-file -e "$base:$f" 2>/dev/null || { echo "  REFUSE: $base has no $f to move"; return 1; }
    text="$(fl_follow_text "$(git show "$base:$f" 2>/dev/null)" "$(printf '%s\n' "$grew" | awk -v f="$f" '$1 == f')")" ||
      { printf '%s\n' "$text"; return 1; }
    mkdir -p "$dir/$(dirname "$f")" && printf '%s\n' "$text" > "$dir/$f" || { echo "  REFUSE: could not write $dir/$f"; return 1; }
    out="${out:+$out
}$f"
  done
  [ -z "$out" ] || printf '%s\n' "$out"
}
## A MEMBER THAT MOVES THE SAME BASELINE (#2164). Every #1992 PR moves the census baselines, so the
## next member after a landing that grew a floor or lowered a ceiling usually changes a file its pending
## follow moves too. Refusing that merge published the follow as a commit of its own and left the member
## conflicting with it. The two moves compose as a hand rebase composes them: on each line the follow
## moves, the member's delta lands on the follow's value, `member - base + follow` (the base the member's
## merge base, which is the first parent's file: a first parent that changed the file since the merge
## base still refuses, as there is then no one text to compose on), and every other line is the
## member's. The merge's gate judges the composed number like any other. Refused only where a line is
## not a plain number: a key on other than one `<key>=<decimal>` line at the base or in the member's
## file, a base that is not the follow's A, or a negative result. The xbackend baseline composes the
## same way (the member's paths=/rows= moved by the follow's relative figures).
## The composed text of FILE from the member's copy, on stdout; one `Baselines-composed:` line per key
## the member moved, appended to NOTES. 1 REFUSE (says why, on stdout).
fm_compose_text() { # file base-rev member-rev lines-file notes-file
  local f="$1" b="$2" p="$3" lines="$4" notes="$5" np nr fp fr bt pt t t2 k bv pv
  bt="$(git show "$b:$f" 2>/dev/null)"; pt="$(git show "$p:$f" 2>/dev/null)"
  if [ "$f" = "$XB_BASELINE" ]; then
    read -r np nr fp fr <<< "$(xb_follow_coverage "$(xb_follow_gate_line "$lines")")"
    t="$(xb_follow_baseline_text "$pt" "$((np + fp))" "$((nr + fr))")" && xb_follow_baseline_text "$bt" 0 0 >/dev/null ||
      { echo "  REFUSE: $f at the base or in the member is not one paths= and one rows= line, decimal; the moves do not compose"; return 1; }
    for k in paths rows; do
      bv="$(printf '%s\n' "$bt" | sed -n "s/^$k=//p")"; pv="$(printf '%s\n' "$pt" | sed -n "s/^$k=//p")"
      [ "$bv" = "$pv" ] && continue
      if [ "$k" = paths ]; then t2=$((np + fp)); else t2=$((nr + fr)); fi
      printf '%s %s %s: the member moves %s -> %s and the follow %s -> %s, so %s (#2164)\n' \
        "$FM_COMPOSED" "$f" "$k" "$bv" "$pv" "$bv" "$((bv + t2))" "$((pv + t2))" >> "$notes"
    done
    printf '%s\n' "$t"; return 0
  fi
  FC_ROWS="$(fl_follow_grew "$lines" | awk -v f="$f" '$1 == f')" FC_BASE="$bt" awk -v f="$f" -v notes="$notes" -v c="$FM_COMPOSED" '
    BEGIN { n = split(ENVIRON["FC_ROWS"], g, "\n")
            for (i = 1; i <= n; i++) if (split(g[i], x, " ") == 4) { a[x[2]] = x[3]; b[x[2]] = x[4] }
            m = split(ENVIRON["FC_BASE"], bl, "\n")
            for (i = 1; i <= m; i++) { k = bl[i]; if (k ~ /^#/ || index(k, "=") == 0) continue
              sub(/=.*/, "", k); if (!(k in a)) continue; bs[k]++; bv[k] = substr(bl[i], length(k) + 2) } }
    { k = $0; sub(/=.*/, "", k) }
    /^#/ || index($0, "=") == 0 || !(k in a) { out[++o] = $0; next }
    { seen[k]++; mv[k] = substr($0, length(k) + 2); ko[++o] = k }
    END { for (k in a) {
            if (seen[k] != 1 || bs[k] != 1) { bad = bad " " k " is on " (seen[k] + 0) " line(s) of the member'"'"'s file and " (bs[k] + 0) " of the base'"'"'s, not one each;"; continue }
            if (mv[k] !~ /^[0-9]+$/ || bv[k] !~ /^[0-9]+$/) { bad = bad " " k "=" mv[k] " (the member) or " k "=" bv[k] " (the base) is not a plain number;"; continue }
            if (bv[k] != a[k]) { bad = bad " the base holds " k "=" bv[k] " where the gate measured against " a[k] ";"; continue }
            r[k] = mv[k] - bv[k] + b[k]
            if (r[k] < 0) bad = bad " " k " composes to " r[k] ";" }
          if (bad != "") { print "  REFUSE: " f ": the member'"'"'s move and its follow'"'"'s do not compose:" bad; exit 1 }
          for (i = 1; i <= o; i++) print ((i in ko) ? ko[i] "=" r[ko[i]] : out[i])
          for (k in a) if (mv[k] != bv[k])
            printf "%s %s %s: the member moves %s -> %s and the follow %s -> %s, so %d (#2164)\n", c, f, k, bv[k], mv[k], a[k], b[k], r[k] >> notes }' <<< "$pt"
}
## Does merge M carry exactly the follow its section names? 0 yes; 3 it has no section (nothing to
## check); 1 REFUSE, with the reasons. M has two parents, the first is the section's gated object or a
## main that moved past it (#2074: then an xbackend move needs the gated object's own line there); the
## quoted lines read as a follow (fm_follow_texts: the xbackend line and its x86fix rows, the held
## lines, A against the floor) that moves something; a file the follow moves and the member changed is
## the member's composed with the follow (fm_compose_text, #2164), the first parent's file the merge
## base's, and the message names each composed line (`Baselines-composed:`); each other moved file is
## its first parent's moved by
## exactly those lines (a floors file also passes fl_shape_ok); every other baseline file is the first
## parent's byte for byte, or (#2143) one the member changed and the first parent did not since the
## merge base, which M holds exactly as the member does.
follow_merge_ok() { # merge
  local m="$1" sec rc sha p1 p2 mb lines moved f fail=0 tmp dir text notes
  sec="$(fm_section "$(git log -1 --format=%B "$m" 2>/dev/null)")"; rc=$?
  [ "$rc" = 3 ] && return 3
  [ "$rc" = 0 ] || { printf '%s\n' "$sec"; return 1; }
  sha="$(printf '%s\n' "$sec" | head -n 1)"; lines="$(printf '%s\n' "$sec" | tail -n +2)"
  [ "$(git rev-list --parents -n 1 "$m" 2>/dev/null | wc -w | tr -d ' ')" = 3 ] ||
    { echo "  REFUSE: $m carries a follow but is not a two-parent merge"; return 1; }
  p1="$(git rev-parse "$m^1")"; p2="$(git rev-parse "$m^2")"
  [ "$p1" = "$sha" ] || git merge-base --is-ancestor "$sha" "$p1" 2>/dev/null ||
    { echo "  REFUSE: $m carries the follow of $sha, which is neither its first parent $p1 nor an ancestor of it"; return 1; }
  tmp="$(git rev-parse --absolute-git-dir)/fm-lines.$$"; dir="$tmp.d"; rm -rf "$dir"
  printf '%s\n' "$lines" > "$tmp"
  moved="$(fm_follow_texts "$p1" "$tmp" "$dir")" || { rm -rf "$tmp" "$dir"; printf '%s\n' "$moved"; return 1; }
  [ -n "$moved" ] || { rm -rf "$tmp" "$dir"; echo "  REFUSE: the follow in $m moves nothing (no xbackend move, no GREW or FELL line)"; return 1; }
  ## On a main that moved past the gated object (#2074): the xbackend move is relative, so it is placed
  ## only on the line the gated object held; each floor's A is already checked against the first parent.
  if [ "$p1" != "$sha" ] && printf '%s\n' "$moved" | grep -qxF "$XB_BASELINE" &&
     [ "$(git rev-parse -q --verify "$sha:$XB_BASELINE" 2>/dev/null)" != "$(git rev-parse -q --verify "$p1:$XB_BASELINE" 2>/dev/null)" ]; then
    rm -rf "$tmp" "$dir"
    echo "  REFUSE: $m moves the xbackend line of $sha on $p1, whose line changed after $sha; a relative move is never placed by guess"
    return 1
  fi
  mb="$(git merge-base "$p1" "$p2" 2>/dev/null)" || { rm -rf "$tmp" "$dir"; echo "  REFUSE: $m's parents have no merge base"; return 1; }
  notes="$tmp.notes"; : > "$notes"
  for f in $FM_FILES; do
    if [ "$(git rev-parse -q --verify "$mb:$f" 2>/dev/null)" != "$(git rev-parse -q --verify "$p2:$f" 2>/dev/null)" ]; then
      ## #2143: the member changed F. A disjoint one rides beside the follow when M holds exactly the
      ## member's F and nothing after the merge base changed F on the first-parent side (no three-way
      ## result to vouch for). #2164: a file the follow moves too rides on the same terms, composed:
      ## M holds the member's F with the follow's move composed on each line it moves (fm_compose_text).
      if [ "$(git rev-parse -q --verify "$mb:$f" 2>/dev/null)" != "$(git rev-parse -q --verify "$p1:$f" 2>/dev/null)" ]; then
        echo "  REFUSE: the member merged by $m changes $f, and so does its first parent since their merge base; a follow does not ride on that merge"; fail=1
      elif printf '%s\n' "$moved" | grep -qxF "$f"; then
        text="$(fm_compose_text "$f" "$mb" "$p2" "$tmp" "$notes")" || { printf '%s\n' "$text"; fail=1; continue; }
        [ "$(printf '%s\n' "$text" | git hash-object --stdin)" = "$(git rev-parse "$m:$f" 2>/dev/null)" ] &&
          [ "$(git ls-tree "$p2" -- "$f" | cut -d' ' -f1)" = "$(git ls-tree "$m" -- "$f" | cut -d' ' -f1)" ] ||
          { echo "  REFUSE: $f in $m is not the member's $f with the follow's move composed on each line it moves (#2164)"; fail=1; continue; }
        [ "$f" = "$XB_BASELINE" ] ||
          fl_shape_ok "$f" "$f in $m" "$(git show "$p2:$f" 2>/dev/null)" "$(git show "$m:$f" 2>/dev/null)" || fail=1
      elif [ "$(git ls-tree "$p2" -- "$f")" != "$(git ls-tree "$m" -- "$f")" ]; then
        echo "  REFUSE: $f in $m is not the member's $f that $m merges"; fail=1
      fi
      continue
    fi
    if printf '%s\n' "$moved" | grep -qxF "$f"; then
      [ "$(git hash-object "$dir/$f")" = "$(git rev-parse "$m:$f" 2>/dev/null)" ] &&
        [ "$(git ls-tree "$p1" -- "$f" | cut -d' ' -f1)" = "$(git ls-tree "$m" -- "$f" | cut -d' ' -f1)" ] ||
        { echo "  REFUSE: $f in $m is not its first parent's moved by exactly the quoted lines' figures"; fail=1; continue; }
      [ "$f" = "$XB_BASELINE" ] ||
        fl_shape_ok "$f" "$f in $m" "$(git show "$p1:$f" 2>/dev/null)" "$(git show "$m:$f" 2>/dev/null)" || fail=1
    else
      [ "$(git rev-parse -q --verify "$p1:$f" 2>/dev/null)" = "$(git rev-parse -q --verify "$m:$f" 2>/dev/null)" ] ||
        { echo "  REFUSE: $m changes $f, which its follow does not move"; fail=1; }
    fi
  done
  ## #2164: the message says each composed line, exactly the ones the tree holds composed.
  [ "$(sort "$notes" 2>/dev/null)" = "$(git log -1 --format=%B "$m" | grep "^$FM_COMPOSED " | sort)" ] ||
    { echo "  REFUSE: the '$FM_COMPOSED' lines of $m are not the member's moves its follow was composed with:"
      sed 's/^/    want: /' "$notes"; fail=1; }
  rm -rf "$tmp" "$dir" "$notes"
  return "$fail"
}
## The lines of a follow recorded on GATED that still apply on ON, a main at or past it (#2074). All of
## them when ON is GATED. On a main that moved past it, a GREW/FELL line whose `<key>=A` is no longer in
## ON's file was set by a later commit (a later follow, or a reviewed change) and is that commit's, so it
## is left out; every other line stays. 1 ON does not contain GATED (main was rewritten: nothing to
## apply to). 2 HAND OVER: the lines move the xbackend line and ON's line is not GATED's — the move is
## relative (paths+N rows+M, no `key=A` to find), so it is never zeroed nor applied twice by guess.
## The queue's queue_pending_lines_on is the independent second reading of the same rule.
fm_lines_on() { # gated on lines-file
  local g on l row rf rk ra cov np nr fp fr
  g="$(git rev-parse -q --verify "$1^{commit}" 2>/dev/null)"; on="$(git rev-parse -q --verify "$2^{commit}" 2>/dev/null)"
  [ -n "$g" ] && [ -n "$on" ] || return 1
  [ "$g" = "$on" ] && { cat "$3"; return 0; }
  git merge-base --is-ancestor "$g" "$on" 2>/dev/null || return 1
  if cov="$(xb_follow_coverage "$(xb_follow_gate_line "$3")")"; then
    read -r np nr fp fr <<< "$cov"
    if [ "$((np + fp + nr + fr))" != 0 ] &&
       [ "$(git rev-parse -q --verify "$g:$XB_BASELINE" 2>/dev/null)" != "$(git rev-parse -q --verify "$on:$XB_BASELINE" 2>/dev/null)" ]; then
      return 2
    fi
  fi
  while IFS= read -r l; do
    row="$(printf '%s\n' "$l" | fl_rows_of)"
    if [ -n "$row" ]; then   # `file key A B`: kept only while ON's file still holds key=A
      read -r rf rk ra _ <<< "$row"
      git show "$on:$rf" 2>/dev/null | grep -qxF "$rk=$ra" || continue
    fi
    printf '%s\n' "$l"
  done < "$3"
}
## Build the merge that carries a pending follow: M's parents, M's message plus the section, M's tree
## with each moved baseline set from its first parent's file (fm_follow_texts). M's first parent is the
## gated object, or a main that moved past it: then only the lines fm_lines_on keeps are applied and
## quoted (#2074), so a follow rides in the merge whatever reached main after the gated object, and is
## never a commit of its own. Moves no checkout.
## Prints `follow-merge: commit <sha> paths+N rows+M floors+K` (the xbackend move and the moved floors
## and ceilings; #2079 — before it, `follow-merge: commit <sha> floors+K`, floors only), or
## `follow-merge: none` when the lines move nothing (on a moved main: nothing is left to move); exits 1
## with the reasons on anything it refuses.
fm_follow_merge() { # merge gate-lines gated PR...
  local m="$1" log="$2" gated="$3" p1 p2 mb lf rc moved dir idx f mode blob tree c prs np nr fp fr nfl text notes; shift 3
  [ "$(git rev-list --parents -n 1 "$m" 2>/dev/null | wc -w | tr -d ' ')" = 3 ] ||
    { echo "  REFUSE: $m is not a two-parent merge"; return 1; }
  p1="$(git rev-parse "$m^1")"
  lf="$(git rev-parse --absolute-git-dir)/fm-follow-lines.$$"
  fm_lines_on "$gated" "$p1" "$log" > "$lf"; rc=$?
  case "$rc" in
    0) ;;
    2) rm -f "$lf"; echo "  REFUSE: $m is composed on $p1, whose xbackend line changed after the gated object $gated; its relative move is handed over"; return 1 ;;
    *) rm -f "$lf"; echo "  REFUSE: $m is composed on $p1, which does not contain the gated object $gated"; return 1 ;;
  esac
  log="$lf"
  dir="$(git rev-parse --absolute-git-dir)/fm-follow-texts.$$"; rm -rf "$dir"
  moved="$(fm_follow_texts "$p1" "$log" "$dir")" || { rm -rf "$dir" "$lf"; printf '%s\n' "$moved"; return 1; }
  [ -n "$moved" ] || { rm -rf "$dir" "$lf"; echo "follow-merge: none"; return 0; }
  ## #2164: a file the member moves too is the member's with the follow's move composed on it, when the
  ## first parent did not change it since the merge base (else follow_merge_ok refuses, below).
  p2="$(git rev-parse "$m^2")"; mb="$(git merge-base "$p1" "$p2" 2>/dev/null)"; notes="$dir.notes"; : > "$notes"
  for f in $moved; do
    [ -n "$mb" ] && [ "$(git rev-parse -q --verify "$mb:$f" 2>/dev/null)" != "$(git rev-parse -q --verify "$p2:$f" 2>/dev/null)" ] &&
      [ "$(git rev-parse -q --verify "$mb:$f" 2>/dev/null)" = "$(git rev-parse -q --verify "$p1:$f" 2>/dev/null)" ] || continue
    text="$(fm_compose_text "$f" "$mb" "$p2" "$log" "$notes")" || { rm -rf "$dir" "$lf" "$notes"; printf '%s\n' "$text"; return 1; }
    printf '%s\n' "$text" > "$dir/$f" || { rm -rf "$dir" "$lf" "$notes"; echo "  REFUSE: could not write $dir/$f"; return 1; }
  done
  idx="$(git rev-parse --absolute-git-dir)/fm-follow-index.$$"
  GIT_INDEX_FILE="$idx" git read-tree "$m" || { rm -rf "$idx" "$dir" "$lf" "$notes"; echo "  REFUSE: could not read $m"; return 1; }
  for f in $moved; do
    mode="$(git ls-tree "$m" -- "$f" | cut -d' ' -f1)"
    [ -n "$mode" ] && blob="$(git hash-object -w "$dir/$f")" &&
      GIT_INDEX_FILE="$idx" git update-index --cacheinfo "$mode,$blob,$f" ||
      { rm -rf "$idx" "$dir" "$lf" "$notes"; echo "  REFUSE: could not stage $f"; return 1; }
  done
  rm -rf "$dir"
  tree="$(GIT_INDEX_FILE="$idx" git write-tree)" || { rm -f "$idx" "$lf" "$notes"; echo "  REFUSE: could not write the tree"; return 1; }
  rm -f "$idx"
  prs="$(printf '#%s, ' "$@" | sed 's/, $//')"
  c="$( { git log -1 --format=%B "$m" | awk '{ l[NR] = $0 } END { n = NR; while (n > 0 && l[n] == "") n--; for (i = 1; i <= n; i++) print l[i] }'
          printf '\n%s %s (the landing of %s, #2074)\n' "$FM_SECTION" "$(git rev-parse "$gated^{commit}")" "$prs"
          fm_quote_lines "$log" | sed 's/^/  /'
          [ ! -s "$notes" ] || { printf '\n'; sort "$notes"; }
        } | git commit-tree "$tree" -p "$(git rev-parse "$m^1")" -p "$(git rev-parse "$m^2")")" ||
    { rm -f "$lf" "$notes"; echo "  REFUSE: git commit-tree failed"; return 1; }
  rm -f "$notes"
  follow_merge_ok "$c" || { rm -f "$lf"; return 1; }
  read -r np nr fp fr <<< "$(xb_follow_coverage "$(xb_follow_gate_line "$log")")"
  nfl="$(fl_follow_grew "$log" | grep -c .)"; rm -f "$lf"
  echo "follow-merge: commit $c paths+$((np + fp)) rows+$((nr + fr)) floors+$nfl"
}
## A HAND LANDING WHILE A FOLLOW IS PENDING (#2079 review, finding 4). The merge queue keeps its pending
## follow in its own checkout (.worktrees/queue/target/queue/pending-follow/, scripts/queue.sh) until the
## next merge it composes carries it. A landing made by hand meanwhile gates main as it stands, without
## that follow: the floors' slack is then usable, and the gated object's xbackend move cannot be placed
## after another landing's follow without guessing. So a hand landing refuses and hands over to the
## integrator, who lets the queue carry the follow or names it in ALATYR_LAND_CARRY_FOLLOW, so this
## landing's own merge carries it (PHASE 3, below); it never lands past it. The record named there is
## the one this landing carries, so it is not a reason to refuse.
land_pending_follow_dirs() { # -> each pending-follow directory of this repository's worktrees
  if [ -n "${ALATYR_QUEUE_PENDING_DIR:-}" ]; then printf '%s\n' "$ALATYR_QUEUE_PENDING_DIR"; return 0; fi
  git worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p' | sed 's|$|/target/queue/pending-follow|'
}
land_same_dir() { # a b -> 0 when both name one existing directory
  [ -d "$1" ] && [ -d "$2" ] && [ "$(cd "$1" && pwd -P)" = "$(cd "$2" && pwd -P)" ]
}
land_pending_follow_check() { # -> 0 no follow pending; 1 REFUSE (says whose and where)
  local d g
  while IFS= read -r d; do
    [ -n "$d" ] && [ -s "$d/gated" ] || continue
    [ -n "${ALATYR_LAND_CARRY_FOLLOW:-}" ] && land_same_dir "$d" "$ALATYR_LAND_CARRY_FOLLOW" && continue
    g="$(head -n 1 "$d/gated")"
    echo "  REFUSE: the merge queue holds a pending baselines follow of $g ($d)."
    echo "  A hand landing now would gate main without it and could not place it after its own follow."
    echo "  Hand over to the integrator: enqueue the PR so the queue's next merge carries the follow, or"
    echo "  carry it in this landing's merge: ALATYR_LAND_CARRY_FOLLOW=$d (#2074)."
    return 1
  done <<< "$(land_pending_follow_dirs)"
  return 0
}
## THE SOLO LANDING CARRIES AND DEFERS (#2074). A landing through this script used to publish its
## follow as a commit of its own (PHASE 6c), and the queue published its pending follow as one before a
## solo landing. Two environment variables fold both into merges, as the queue's batches do:
##   ALATYR_LAND_CARRY_FOLLOW=<dir>  a pending-follow record (gated, lines, prs): PHASE 3 makes the merge
##       carry it before the gate (fm_follow_merge, follow_merge_ok), or refuses with
##       `LAND REFUSED (pending follow)` and gates nothing.
##   ALATYR_LAND_DEFER_FOLLOW=<dir>  PHASE 6c records this landing's follow there, the same record, as
##       the queue's pending follow for the NEXT merge, and publishes no follow commit. The record is
##       checked first: its lines, applied on the object to publish, give exactly the tree of the follow
##       commit xb_follow built and checked (xb_follow_commit_check), so a deferred follow is the same
##       numbers the commit would have carried.
land_carried_follow_report() { # dir merge -> the merge carrying the record's follow, or M; 1 REFUSE
  local d="$1" m="$2" out c
  [ -s "$d/gated" ] && [ -s "$d/lines" ] && [ -s "$d/prs" ] ||
    { echo "  REFUSE: $d is not a whole pending-follow record (gated, lines, prs)" >&2; return 1; }
  # shellcheck disable=SC2046
  out="$(fm_follow_merge "$m" "$d/lines" "$(head -n 1 "$d/gated")" $(head -n 1 "$d/prs"))" ||
    { printf '%s\n' "$out" >&2; return 1; }
  printf '%s\n' "$out" | sed 's/^/  /' >&2
  c="$(printf '%s\n' "$out" | sed -n 's/^follow-merge: commit \([0-9a-f]\{40\}\) .*$/\1/p')"
  [ -n "$c" ] && { echo "$c"; return 0; }
  printf '%s\n' "$out" | grep -qx 'follow-merge: none' && { echo "$m"; return 0; }
  echo "  REFUSE: fm_follow_merge gave no verdict line" >&2; return 1
}
## Record a deferred follow: GATED (the object to publish) and the gate's lines, checked against the
## follow commit C that xb_follow made on GATED: the lines' texts on GATED are C's files, file for file.
land_defer_follow() { # dir gated follow-commit lines-file PR... -> 0 recorded; 1 REFUSE
  local d="$1" g="$2" c="$3" lines="$4" tx moved f; shift 4
  tx="$(git rev-parse --absolute-git-dir)/defer-texts.$$"; rm -rf "$tx"
  moved="$(fm_follow_texts "$g" "$lines" "$tx")" || { printf '%s\n' "$moved"; rm -rf "$tx"; return 1; }
  [ "$(printf '%s\n' "$moved" | sort | grep .)" = "$(git diff --name-only "$g" "$c" | sort)" ] ||
    { rm -rf "$tx"; echo "  REFUSE: the deferred lines move {$(printf '%s' "$moved" | tr '\n' ' ')}, the follow commit $c {$(git diff --name-only "$g" "$c" | tr '\n' ' ')}"; return 1; }
  for f in $moved; do
    [ "$(git hash-object "$tx/$f")" = "$(git rev-parse "$c:$f" 2>/dev/null)" ] ||
      { rm -rf "$tx"; echo "  REFUSE: the deferred lines do not give $f as the follow commit $c has it"; return 1; }
  done
  rm -rf "$tx" "$d"; mkdir -p "$d" || { echo "  REFUSE: could not make $d"; return 1; }
  cp "$lines" "$d/lines" && printf '%s\n' "$*" > "$d/prs" && date +%s > "$d/at" &&
    printf '%s\n' "$(git rev-parse "$g^{commit}")" > "$d/gated" ||   # gated last: it marks a whole record
    { echo "  REFUSE: could not write the record in $d"; return 1; }
}

## ---- THE ORACLE FOLLOW (#2149) ----
## PHASE 6a's predicted oracle commit, made with git plumbing on a gated merge M, so it needs no
## checkout of M and no walk here. The solo landing makes it in PHASE 6a from its own gate's fresh
## manifest; the queue's runner route (`--oracle-follow`, scripts/queue.sh) makes it from the
## `corpus.manifest` of the `gate-<M>` artifact. One function for both, so the two routes cannot drift.
## What it proves, from the files and never from a log line: M carries a predicted delta; the manifest
## realises it against M's committed manifest (`corpus_manifest.sh --check-delta`) and is byte for byte
## the `result_sha256` M's delta declares — so a manifest from another object passes only by being the
## very result the gated tree declares; the xbackend ratchet (M's line) holds on it, as PHASE 6a ran it;
## and the commit O has one parent, M, changes scripts/corpus.manifest alone, holds that manifest byte
## for byte, and has a well-shaped body with no attribution trailer. Everything it reads of M is M's own
## blob (`git show M:path`): the delta, the committed manifest, the xbackend line. The scripts it runs
## are this checkout's, never M's: the queue runs it from the base's copy.
## Prints the checks' lines, then `oracle-follow: commit <O>`. 1 REFUSE (says why); 4 the manifest does
## not realise M's delta (the gate's own walk then was not what the delta says: the PR's fault).
oracle_follow_make() { # merge fresh-manifest PR
  local m="$1" fresh="$2" pr="$3" tmp idx res base_sha rebased="" issue pairs ratchet rrc o mode blob tree p2d
  [ -f "$fresh" ] || { echo "  REFUSE: no manifest at '$fresh'"; return 1; }
  git cat-file -e "$m:$DELTA_REL" 2>/dev/null ||
    { echo "  REFUSE: $m carries no $DELTA_REL: there is no prediction whose oracle could be committed"; return 1; }
  tmp="$(mktemp -d)" || { echo "  REFUSE: no scratch directory"; return 1; }
  git show "$m:scripts/corpus.manifest" > "$tmp/committed" 2>/dev/null && git show "$m:$DELTA_REL" > "$tmp/delta" 2>/dev/null &&
    git show "$m:$XB_BASELINE" > "$tmp/xb" 2>/dev/null ||
    { rm -rf "$tmp"; echo "  REFUSE: could not read the manifest, the delta or the xbackend line of $m"; return 1; }
  if ! bash "$ROOT/scripts/corpus_manifest.sh" --check-delta "$tmp/committed" "$fresh" "$tmp/delta" > "$tmp/cd" 2>&1; then
    sed 's/^/  /' "$tmp/cd"; rm -rf "$tmp"
    echo "  REFUSE: the manifest does not realise $m's $DELTA_REL when re-checked from the files"; return 4
  fi
  sed 's/^/  /' "$tmp/cd"
  res="$(sed -n 's/^result_sha256=//p' "$tmp/delta" | head -n 1)"
  [ -n "$res" ] && [ "$(sha256_of < "$fresh")" = "$res" ] ||
    { rm -rf "$tmp"; echo "  REFUSE: the manifest is not the result_sha256 $m's $DELTA_REL declares (${res:-none}): it is not that tree's walk"; return 1; }
  ratchet="$(bash "$ROOT/scripts/xbackend_diff.sh" --self-test >/dev/null 2>&1 &&
             bash "$ROOT/scripts/xbackend_diff.sh" --ratchet --baseline "$tmp/xb" "$fresh" 2>&1)"; rrc=$?
  printf '%s\n' "$ratchet" | grep -E '^xbackend (diff|ratchet):' | sed 's/^/  /'
  [ "$rrc" = 0 ] || { rm -rf "$tmp"; echo "  REFUSE: the xbackend ratchet refuses the new manifest (rc $rrc)"; return 1; }
  base_sha="$(sha256_of < "$tmp/committed")"
  ## A delta PHASE 2 rebased (#1264): the PR's own file, M's second parent's, was declared against another base.
  p2d="$(git show "$m^2:$DELTA_REL" 2>/dev/null | sed -n 's/^base_sha256=//p' | head -n 1)"
  [ -n "$p2d" ] && [ "$p2d" != "$(sed -n 's/^base_sha256=//p' "$tmp/delta" | head -n 1)" ] && rebased="$p2d"
  issue="$(git log -1 --format=%B "$m" | sed -n -E 's/^(Closes|Fixes|Resolves|Refs) #([0-9]+).*$/\2/p' | head -n 1)"
  pairs="$(sed -n 's/^pairs=//p' "$tmp/delta" | head -n 1)"
  {
    printf 'chore(oracle): record the corpus transitions #%s predicted\n\n' "$pr"
    printf 'The corpus manifest the full gate generated on merge %s, committed byte for byte. That\n' "$(git rev-parse --short "$m")"
    printf 'walk differed from the committed manifest by exactly the %s pair(s) declared in\n' "$pairs"
    printf '%s (base %s, result %s)' "$DELTA_REL" "$(printf '%s' "$base_sha" | cut -c1-12)" "$(printf '%s' "$res" | cut -c1-12)"
    [ -n "$rebased" ] && printf ',\nrebased by PHASE 2 from the PR'"'"'s prediction against %s (#1264)' "$(printf '%s' "$rebased" | cut -c1-12)"
    printf ', so this commit\n'
    printf 'changes no source byte and the gate on its parent is its verdict (scripts/land.sh, oracle_follow_make).\n\n'
    printf 'scripts/corpus_manifest.sh --explain <baseline> <new>, verbatim:\n\n'
    ALATYR_CORPUS_EXPLAIN_CAP=400 bash "$ROOT/scripts/corpus_manifest.sh" --explain "$tmp/committed" "$fresh" 2>&1 | sed 's/^/  /'
    printf '\nVerification: corpus_manifest.sh --check-delta and sha256 against result_sha256; the commit\n'
    printf 'changes scripts/corpus.manifest alone; xbackend_diff.sh --ratchet on it:\n'
    printf '%s\n' "$ratchet" | grep -E '^xbackend (diff|ratchet):' | sed 's/^/  /'
    [ -n "$issue" ] && printf '\nRefs #%s\n' "$issue"
  } > "$tmp/msg"
  idx="$tmp/index"; mode="$(git ls-tree "$m" -- scripts/corpus.manifest | cut -d' ' -f1)"
  blob="$(git hash-object -w "$fresh")" && [ -n "$mode" ] && GIT_INDEX_FILE="$idx" git read-tree "$m" &&
    GIT_INDEX_FILE="$idx" git update-index --cacheinfo "$mode,$blob,scripts/corpus.manifest" &&
    tree="$(GIT_INDEX_FILE="$idx" git write-tree)" && o="$(git commit-tree "$tree" -p "$m" -F "$tmp/msg")" ||
    { rm -rf "$tmp"; echo "  REFUSE: could not make the oracle commit on $m"; return 1; }
  rm -rf "$tmp"
  oracle_follow_commit_ok "$m" "$o" "$fresh" || return 1
  echo "oracle-follow: commit $o"
}
## Is O the one-file oracle commit of FRESH on M? One parent, M; scripts/corpus.manifest alone, at its
## mode, byte for byte FRESH; a body of the required shape and no attribution trailer. 1 REFUSE.
oracle_follow_commit_ok() { # merge oracle-commit fresh-manifest
  local m="$1" o="$2" fresh="$3" fail=0
  [ "$(git rev-list --parents -n 1 "$o" 2>/dev/null)" = "$(git rev-parse "$o" 2>/dev/null) $(git rev-parse "$m" 2>/dev/null)" ] ||
    { echo "  FAIL: the oracle commit $o does not have exactly one parent, the gated merge $m"; fail=1; }
  oracle_commit_paths_check "$(git diff --name-only "$m" "$o" 2>/dev/null)" || fail=1
  [ "$(git ls-tree "$m" -- scripts/corpus.manifest | cut -d' ' -f1)" = "$(git ls-tree "$o" -- scripts/corpus.manifest | cut -d' ' -f1)" ] ||
    { echo "  FAIL: the oracle commit changes the manifest's mode"; fail=1; }
  [ "$(git rev-parse "$o:scripts/corpus.manifest" 2>/dev/null)" = "$(git hash-object "$fresh")" ] ||
    { echo "  FAIL: the committed oracle is not the gated run's manifest"; fail=1; }
  message_shape_check "oracle commit $o" "$(git log -1 --format=%b "$o")" || fail=1
  attribution_trailer_check "oracle commit $o" "$(git log -1 --format=%B "$o")" || fail=1
  return "$fail"
}
## The runner's gate log (#2149), before its manifest is believed: ONE verdict line, GREEN; every
## `gate object:` line it holds names M and none another; and the corpus stage realised the declared delta.
## The queue reads the same run's conclusion and object (queue_runner_verdict); this holds on its own.
oracle_follow_gate_ok() { # merge gate-log -> 0 ok, 1 REFUSE
  local m="$1" log="$2" n fail=0
  n="$(grep -c '^\*\*\* FULL GATE:' "$log" 2>/dev/null)"
  [ "$n" = 1 ] && grep -qx '\*\*\* FULL GATE: GREEN (sweeps RAN) \*\*\*' "$log" ||
    { echo "  REFUSE: the gate log's verdict is not one GREEN (sweeps RAN) line ($n verdict line(s)): $(grep -m1 '^\*\*\* FULL GATE:' "$log" 2>/dev/null)"; fail=1; }
  grep -q "^gate object: $m " "$log" 2>/dev/null ||
    { echo "  REFUSE: the gate log names no part gating $m"; fail=1; }
  [ -z "$(grep '^gate object: ' "$log" 2>/dev/null | grep -v "^gate object: $m ")" ] ||
    { echo "  REFUSE: the gate log names another gate object: $(grep '^gate object: ' "$log" | grep -v "^gate object: $m " | head -n 1)"; fail=1; }
  grep -q '^corpus manifest: match by the declared delta' "$log" 2>/dev/null ||
    { echo "  REFUSE: the gate's corpus stage did not say 'match by the declared delta'"; fail=1; }
  return "$fail"
}

# ------------------------------------------------------------------------------------------------
# THE GATE OF THE GATE. Counted, recorded in files, and run in a SUBSHELL: an unbound variable or
# an arithmetic error inside a driven function unwinds to top level and ENDS THE SCRIPT, so the
# diagnostic written for that case can never print. The marker check below is what notices.
LAND_SELFTEST_EXPECTED=352  # the exact count run, compared with -ne; +2 #1106, +4 #1091, +4 #1090, +3 #1089, +5 #1093, +2 #1130, +9 #1264, +9 #1264 pre-walk, +4 #1126 S2, +10 #1312, +5 #1319, +17 #1383, +5 #1386, +7 #1526, +2 #1566, +17 #1648, +2 #1877, +23 #1957, +16 #2044, +10 #2074, +7 #2064, +5 #2079, +9 #2074 carry, +5 #2143, +9 #2164, +14 #2149, +2 #2177, +8 #1333, +11 #1750, +5 #2017, +6 #2290, +11 #1438, +16 #2628
## Can this checkout push? An SSH remote authenticates without a credential helper; an HTTPS one needs
## either a helper or a token in the environment. Empty answers on all three means the push at PHASE 7
## would stall waiting for a prompt that has no terminal to appear on (#1085, ~30 minutes of nothing).
## Defined ABOVE `land_shape_self_test`, which calls it: bash defines a function when execution reaches
## its definition, and the self-test runs before the PHASE 0 block that uses it for real.
## The `+` is load-bearing (#1091). The PR ref caches what the remote says `refs/pull/N/head` is, and
## GitHub moves that ref BACKWARDS on every rebase and force-push — which PHASE 3's own conflict verdict
## asks for. Without `+` the second landing attempt of any rebased PR dies as "fetch failed". The ref is
## only a local cache: PHASE 1 compares what it fetched with the head GitHub reports before using it.
land_fetch_pr_ref() { # remote pr-number local-ref -> git fetch's status
  git fetch --quiet "$1" main "+refs/pull/$2/head:$3"
}

land_push_capability_ok() { # remote-url credential-helper token -> 0 can, 1 cannot
  case "$1" in
    git@*|ssh://*) return 0 ;;
    https://*|http://*|"" ) : ;;
    * ) return 0 ;;
  esac
  [ -n "$2" ] && return 0
  [ -n "$3" ] && return 0
  return 1
}

## Is the integration checkout dirty for the purpose of a gate? (#1090) Input: `git status --porcelain`.
## Every tracked or staged change counts, and so does every untracked path, with ONE exception: the
## root-level `.worktrees/` directory, which holds other checkouts (on omen a nested set of lane
## worktrees sits there) and which no gate stage reads: the walkers use `git ls-files` or are limited to
## `src/`, `lib/` and `test/`. The match is exact, so a lookalike such as `.worktrees.bak/` still counts.
## Anything else untracked
## still refuses — a stray `package.al` or fixture is exactly the hazard AGENTS.md records.
land_tree_dirty() { # porcelain-text -> prints offending lines; 0 dirty, 1 clean
  local rest
  rest="$(printf '%s\n' "$1" | grep -v -x -e '' -e '?? .worktrees/' || true)"
  [ -n "$rest" ] || return 1
  printf '%s\n' "$rest"
  return 0
}

## Which credential helper would git use for this remote? (#1089) `gh auth setup-git` writes the
## HOST-SPECIFIC key `credential.https://github.com.helper`, which is what git consults for an HTTPS
## remote; reading only the generic `credential.helper` refused a checkout that could push. git's own
## URL matching answers the question the push will ask, generic and host-specific keys alike.
land_cred_helper_for() { # remote-url -> prints the helper git would use, or nothing
  git config --get-urlmatch credential.helper "$1" 2>/dev/null || true
}

land_shape_self_test() { # work-dir
  local st="$1" bad="" k=0 out
  rm -rf "$st"; mkdir -p "$st" || return 1
  _ck() { k=$((k+1)); [ "$1" = 0 ] || bad="$bad $2"; }

  # The pre-existing message-shape self-test, kept exactly as it was and counted as the one
  # verdict it reports. It is deliberately NOT inflated to the three directions it asserts
  # internally: the printed count is proof of work, and a count that credits checks this
  # function did not itself make is the sort of decoration this issue exists to remove.
  land_message_shape_self_test; _ck $? message-shape-self-test

  # ---- 1 · the oracle-mixing refusal, both directions and every oracle. --------------------
  local oracle
  for oracle in scripts/corpus.manifest scripts/idiom.baseline scripts/needle.baseline; do
    out="$(pr_oracle_mix_check "$(printf '%s\n%s' "$oracle" src/lower.al)" 2>&1)"
    [ $? = 1 ]; _ck $? "oracle-mix-allowed-$oracle-beside-a-source-file"
    case "$out" in *'mixes an oracle path with non-oracle paths'*) _ck 0 x ;;
                   *) _ck 1 "oracle-mix-did-not-say-why($oracle)" ;; esac
    pr_oracle_mix_check "$oracle" >/dev/null 2>&1
    _ck $? "oracle-mix-refused-an-oracle-ONLY-PR($oracle)"
  done
  # …and the eraser control: a PR touching no oracle at all must pass. A predicate that refused
  # everything would satisfy every check above and block every landing.
  pr_oracle_mix_check "$(printf '%s\n%s' src/lower.al test/x.al)" >/dev/null 2>&1
  _ck $? oracle-mix-refused-an-ordinary-PR
  # A path that merely LOOKS like an oracle is not one; the anchors in the pattern are load-bearing.
  pr_oracle_mix_check "$(printf '%s\n%s' scripts/corpus.manifest.bak src/lower.al)" >/dev/null 2>&1
  _ck $? oracle-mix-treated-a-lookalike-path-as-an-oracle

  # ---- 2 · the seed binary. ----------------------------------------------------------------
  out="$(pr_seed_binary_check "$(printf '%s\n%s' src/lower.al seed/alatyr)" 2>&1)"
  [ $? = 1 ]; _ck $? seed-binary-allowed-a-PR-carrying-seed/alatyr
  case "$out" in *'A reseed is the maintainer'*) _ck 0 x ;; *) _ck 1 seed-binary-did-not-say-why ;; esac
  pr_seed_binary_check "$(printf '%s\n%s' seed/VERSION src/lower.al)" >/dev/null 2>&1
  _ck $? seed-binary-refused-a-PR-that-does-not-carry-the-binary

  # ---- 3 · seed/VERSION is append-only, and only when it is in the PR at all. --------------
  out="$(pr_seed_version_append_only_check seed/VERSION 4 2>&1)"
  [ $? = 1 ]; _ck $? append-only-allowed-a-deletion-from-seed/VERSION
  case "$out" in *'deletes 4 protected line(s)'*) _ck 0 x ;; *) _ck 1 append-only-did-not-name-the-deletion-count ;; esac
  # #1106 · the refusal exists to tell the integrator WHICH lines are protected, so it has to
  # NAME them. They were written in backticks inside a double-quoted echo, which bash runs as
  # command substitution: `current-seed-*` became "command not found" and `# spec-pin:` — a
  # comment, exit 0, empty output — vanished, leaving "The ONE mutable line is" with nothing
  # after it. A refusal that names no field cannot be acted on, and the existing checks above
  # passed the whole time because they only ever looked for the count.
  case "$out" in *'current-seed-sha256'*) _ck 0 x ;; *) _ck 1 append-only-refusal-did-not-name-current-seed-sha256 ;; esac
  case "$out" in *'ONE mutable line is `# spec-pin:`'*) _ck 0 x ;; *) _ck 1 append-only-refusal-ate-the-mutable-line-name ;; esac
  pr_seed_version_append_only_check seed/VERSION 0 >/dev/null 2>&1
  _ck $? append-only-refused-a-pure-append
  pr_seed_version_append_only_check src/lower.al 4 >/dev/null 2>&1
  _ck $? append-only-fired-on-a-PR-that-does-not-touch-seed/VERSION
  ## The xbackend baseline: a PR never raises the line the ratchet holds (#1019).
  out="$(pr_xbackend_baseline_edit_check "src/lower.al
test/issue502_deref_inferred_str_operand.al" 2>&1)"; rc=$?
  [ "$rc" = 0 ]; _ck $? "baseline-edit-allowed-a-PR-that-touches-no-baseline"
  out="$(pr_xbackend_baseline_edit_check "scripts/xbackend_diff.baseline
src/lower.al" 2>&1)"; rc=$?
  [ "$rc" = 1 ]; _ck $? "baseline-edit-refused-a-PR-that-moved-the-ratchet-line"
  case "$out" in *'#1019'*) _ck 0 x ;; *) _ck 1 baseline-edit-did-not-name-1019 ;; esac
  ## A path that merely contains the name is not the file (`grep -qx`, not a substring match).
  pr_xbackend_baseline_edit_check "scripts/xbackend_diff.baseline.bak
docs/xbackend_diff.baseline-notes.md" >/dev/null 2>&1
  _ck $? "baseline-edit-allowed-a-lookalike-path"
  ## The one edit allowed: this file alone, `paths`/`rows` lower, every other line as it was.
  _xo="$(printf 'paths=10\nrows=20\nhw-defined=8\nunexplained=3')"
  for _xn in 'paths=9\nrows=18\nhw-defined=8\nunexplained=3' 'paths=10\nrows=19\nhw-defined=8\nunexplained=3'; do
    pr_xbackend_baseline_edit_check scripts/xbackend_diff.baseline "$_xo" "$(printf "$_xn")" >/dev/null 2>&1
    _ck $? "baseline-edit-refused-a-lone-lowering($_xn)"
  done
  for _xn in 'paths=11\nrows=18\nhw-defined=8\nunexplained=3' 'paths=9\nrows=21\nhw-defined=8\nunexplained=3' \
             'paths=10\nrows=20\nhw-defined=8\nunexplained=3' 'paths=9\nrows=18\nhw-defined=9\nunexplained=3' \
             'paths=9\nrows=18\nhw-defined=8\nunexplained=2' 'paths=9\nrows=18\nhw-defined=8' \
             'paths=\nrows=18\nhw-defined=8\nunexplained=3' 'rows=18\nhw-defined=8\nunexplained=3' \
             'paths=9\npaths=99\nrows=18\nhw-defined=8\nunexplained=3' \
             'paths=09\nrows=18\nhw-defined=8\nunexplained=3' 'paths=-9\nrows=18\nhw-defined=8\nunexplained=3' \
             'paths= 9\nrows=18\nhw-defined=8\nunexplained=3' ''; do
    pr_xbackend_baseline_edit_check scripts/xbackend_diff.baseline "$_xo" "$(printf "$_xn")" >/dev/null 2>&1
    [ $? = 1 ]; _ck $? "baseline-edit-took-what-is-not-a-lowering($_xn)"
  done
  pr_xbackend_baseline_edit_check "scripts/xbackend_diff.baseline
src/lower.al" "$_xo" "$(printf 'paths=9\nrows=18\nhw-defined=8\nunexplained=3')" >/dev/null 2>&1
  [ $? = 1 ]; _ck $? "baseline-edit-took-a-lowering-beside-another-file"
  ## A PR that closes an issue leaves no line of it in the table (#2064).
  _dt="$(printf '# issue\trule\tdifference\trows|none\n11\tr\td\trows\n14\tr\td\tnone')"
  out="$(pr_deviation_issues_closed_by_pr_check "$_dt" "Fix the exit. Closes #14" 2>&1)"; rc=$?
  [ "$rc" = 1 ]; _ck $? "deviation-closed-by-pr-allowed-a-closing-pr-that-keeps-its-line"
  case "$out" in *'#14.'*) _ck 0 x ;; *) _ck 1 deviation-closed-by-pr-did-not-name-the-issue ;; esac
  pr_deviation_issues_closed_by_pr_check "$_dt" "A bounded slice. Refs #14" >/dev/null 2>&1
  _ck $? "deviation-closed-by-pr-refused-a-refs-marker"
  pr_deviation_issues_closed_by_pr_check "$_dt" "CLOSES: #14" >/dev/null 2>&1; [ "$?" = 1 ]
  _ck $? "deviation-closed-by-pr-missed-a-colon-marker"
  pr_deviation_issues_closed_by_pr_check "$_dt" "" >/dev/null 2>&1; [ "$?" = 2 ]
  _ck $? "deviation-closed-by-pr-took-an-empty-pr-text-for-a-pass"
  pr_deviation_issues_closed_by_pr_check "$_dt" "Closes #140; disclosed #11" >/dev/null 2>&1
  _ck $? "deviation-closed-by-pr-matched-a-longer-number-or-a-word-inside-a-word"
  ## The known-deviation issues are open (#1126 S2).
  _dt="$(printf '# issue\trule\tdifference\trows|none\n11\tr\td\trows\n14\tr\td\tnone')"
  pr_deviation_issues_open_check "$_dt" "$(printf '11\n14\n99')" >/dev/null 2>&1
  _ck $? "deviation-issues-refused-a-table-of-open-issues"
  out="$(pr_deviation_issues_open_check "$_dt" "$(printf '11\n99')" 2>&1)"; rc=$?
  [ "$rc" = 1 ]; _ck $? "deviation-issues-allowed-a-closed-issue"
  case "$out" in *'#14.'*) _ck 0 x ;; *) _ck 1 deviation-issues-did-not-name-the-closed-one ;; esac
  pr_deviation_issues_open_check "$_dt" "" >/dev/null 2>&1; [ "$?" = 2 ]
  _ck $? "deviation-issues-took-an-empty-answer-for-a-pass"

  # ---- 3b · the ONE mutable line: `# spec-pin:` moves, the journal does not. ----------------
  # A pin move rewrites exactly one line and `git diff` spells that as a deletion. The counter
  # must not count it, or the rule refuses the change its own target file mandates (#1080).
  [ "$(printf '%s\n' '-# spec-pin: 1.1.0 (tag v1.1.0, spec commit 65a0c9b)' |
      pr_seed_version_protected_deletions)" = 0 ]
  _ck $? spec-pin-modification-counted-as-a-protected-deletion
  [ "$(printf '%s\n' '-current-seed-version: 0.2.17' |
      pr_seed_version_protected_deletions)" = 1 ]
  _ck $? spec-pin-exemption-ate-a-seed-version-deletion
  [ "$(printf '%s\n' '-# Self-promoted 2026-08-19 — nested enum and Slice(T) payload construction' |
      pr_seed_version_protected_deletions seed/HISTORY.md)" = 1 ]
  _ck $? journal-deletion-from-seed/HISTORY.md-not-counted
  ## #1130: the journal is a file of its own, and every line of it is protected — the spec-pin
  ## exemption is a property of seed/VERSION's CURRENT SEED block, never of an old entry.
  [ "$(printf '%s\n' '-# spec-pin: 1.1.0 (tag v1.1.0, spec commit 65a0c9b)' |
      pr_seed_version_protected_deletions seed/HISTORY.md)" = 1 ]
  _ck $? spec-pin-exemption-leaked-into-seed/HISTORY.md
  pr_seed_version_append_only_check seed/HISTORY.md 1 >/dev/null 2>&1; [ $? = 1 ]
  _ck $? append-only-allowed-a-deletion-from-seed/HISTORY.md
  [ "$(printf '%s\n%s\n' '-# spec-pin: 1.1.0 (tag v1.1.0, spec commit 65a0c9b)' \
      '-current-seed-sha256: ce7dca80b820918d80a0fab5c18460d74dd23d370700392558cb853e30e9dd0c' |
      pr_seed_version_protected_deletions)" = 1 ]
  _ck $? spec-pin-exemption-hid-an-unrelated-deletion
  ## seed/VERSION's header prose is description, not the journal, since #1130 moved the entries out.
  [ "$(printf '%s\n' '-# a plain comment line' | pr_seed_version_protected_deletions seed/VERSION)" = 0 ]
  _ck $? seed/VERSION-header-prose-counted-as-journal

  # ---- push capability: the PHASE 7 stall, caught in PHASE 0 (#1085). ------------------
  # Both directions, so the probe cannot pass by always answering either way.
  # #1090 · the dirt check tolerates the root `.worktrees/` and nothing else.
  land_tree_dirty "?? .worktrees/" >/dev/null; [ $? = 1 ]; _ck $? dirty-check-refused-the-root-worktrees-dir
  land_tree_dirty "$(printf '%s\n%s' '?? .worktrees/' '?? package.al')" >/dev/null; _ck $? dirty-check-missed-a-stray-file-beside-worktrees
  land_tree_dirty " M src/lower.al" >/dev/null; _ck $? dirty-check-missed-a-tracked-edit
  land_tree_dirty "?? .worktrees.bak/" >/dev/null; _ck $? dirty-check-tolerated-a-lookalike-of-worktrees
  # #1093 · only the private copy under target/ runs the procedure; the tracked file re-executes.
  land_is_private_copy /r/target/land-run-123.sh; _ck $? private-copy-not-recognised
  land_is_private_copy /r/scripts/land.sh; [ $? = 1 ]; _ck $? tracked-script-taken-for-a-private-copy
  # …and this very run is such a copy (fails if the re-exec is gone), and a run through the tracked
  # file leaves no copy behind (fails if the EXIT trap is gone). The usage path exits 2 at once.
  land_is_private_copy "$SELF"; _ck $? self-test-not-running-from-a-private-copy
  local before after
  before="$(ls "$ROOT"/target/land-run-*.sh 2>/dev/null | sort)"
  bash "$ROOT/scripts/land.sh" x >/dev/null 2>&1; [ $? = 2 ]; _ck $? usage-path-did-not-exit-2
  after="$(ls "$ROOT"/target/land-run-*.sh 2>/dev/null | sort)"
  [ "$before" = "$after" ]; _ck $? private-copy-left-behind-after-a-run
  # #1089 · the helper git would use for the remote. Configured as `gh auth setup-git` writes it (an
  # empty reset, then the gh helper, on the HOST-SPECIFIC key), with the machine's own global and
  # system config shut out, so a generic helper elsewhere cannot make the answer right by accident.
  git init -q "$st/cred" >/dev/null 2>&1
  git -C "$st/cred" config --add credential.https://github.com.helper ''
  git -C "$st/cred" config --add credential.https://github.com.helper '!gh auth git-credential'
  [ "$(cd "$st/cred" && GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 land_cred_helper_for https://github.com/o/r.git)" = '!gh auth git-credential' ]
  _ck $? cred-helper-missed-the-host-specific-key
  [ -z "$(cd "$st/cred" && GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 land_cred_helper_for https://example.org/o/r.git)" ]; _ck $? cred-helper-applied-another-hosts-key
  [ "$(cd "$st/cred" && GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 land_cred_helper_for https://user@github.com/o/r.git)" = '!gh auth git-credential' ]
  _ck $? cred-helper-missed-a-remote-url-with-a-user
  land_push_capability_ok "git@github.com:o/r.git" "" ""; _ck $? push-capability-ssh-needs-no-helper
  land_push_capability_ok "ssh://git@github.com/o/r" "" ""; _ck $? push-capability-ssh-url-needs-no-helper
  land_push_capability_ok "https://github.com/o/r" "store" ""; _ck $? push-capability-https-with-helper
  land_push_capability_ok "https://github.com/o/r" "" "ghp_token"; _ck $? push-capability-https-with-token
  land_push_capability_ok "https://github.com/o/r" "" ""; [ $? = 1 ]
  _ck $? push-capability-https-without-helper-or-token-was-accepted
  # #1091 · a PR ref that moved BACKWARDS on the remote (a rebase) is fetched again, not refused.
  local fo="$st/fetch-origin.git" fc="$st/fetch-clone" p1 p2
  git init -q --bare "$fo" && git init -q "$fc" &&
    git -C "$fc" -c user.name=t -c user.email=t@t commit -q --allow-empty -m one &&
    git -C "$fc" -c user.name=t -c user.email=t@t commit -q --allow-empty -m two &&
    git -C "$fc" push -q "$fo" HEAD:refs/heads/main HEAD:refs/pull/7/head &&
    git -C "$fc" remote add origin "$fo"; _ck $? fetch-fixture-could-not-be-built
  ( cd "$fc" && land_fetch_pr_ref origin 7 refs/remotes/pr/7 ); _ck $? fetch-pr-ref-failed-on-a-first-fetch
  p1="$(git -C "$fc" rev-parse HEAD~1)"
  git -C "$fo" update-ref refs/pull/7/head "$p1"
  ( cd "$fc" && land_fetch_pr_ref origin 7 refs/remotes/pr/7 ) 2>/dev/null; _ck $? fetch-pr-ref-refused-a-ref-that-moved-backwards
  p2="$(git -C "$fc" rev-parse refs/remotes/pr/7 2>/dev/null)"
  [ "$p2" = "$p1" ]; _ck $? fetch-pr-ref-kept-the-stale-head

  # ---- 4 · an oracle commit touches that oracle alone. -------------------------------------
  out="$(pr_oracle_commit_isolation_check scripts/corpus.manifest deadbeef 2 2>&1)"
  [ $? = 1 ]; _ck $? oracle-commit-allowed-a-commit-carrying-two-other-files
  case "$out" in *deadbeef*'AND 2 other file(s)'*) _ck 0 x ;;
                 *) _ck 1 oracle-commit-did-not-name-the-commit-and-the-count ;; esac
  pr_oracle_commit_isolation_check scripts/corpus.manifest deadbeef 0 >/dev/null 2>&1
  _ck $? oracle-commit-refused-a-one-file-oracle-commit

  # ---- 5 · the predicted delta's base, checked before the gate. ----------------------------
  #     A stale delta is neither passed as live nor refused outright: it is handed to the rebase (3).
  out="$(pr_delta_base_check "$(printf '%s\n%s' src/lower.al "$DELTA_REL")" aaaa bbbb 2>&1)"
  [ $? = 3 ]; _ck $? delta-base-did-not-send-a-stale-delta-to-the-rebase
  case "$out" in *'predicted against manifest aaaa'*'starts from bbbb'*) _ck 0 x ;;
                 *) _ck 1 delta-base-did-not-name-both-manifests ;; esac
  case "$out" in *REFUSE*) _ck 1 delta-base-refused-a-stale-delta-before-the-rebase-decided ;; *) _ck 0 x ;; esac
  pr_delta_base_check "$(printf '%s\n%s' src/lower.al "$DELTA_REL")" bbbb bbbb >/dev/null 2>&1
  _ck $? delta-base-refused-a-delta-predicted-against-this-merge-base
  pr_delta_base_check "$(printf '%s\n%s' src/lower.al "$DELTA_REL")" '' bbbb >/dev/null 2>&1
  [ $? = 1 ]; _ck $? delta-base-allowed-a-delta-with-no-base

  # ---- 5b · PHASE 3's merge on a real repository: the delta file is the one conflict it settles. --
  #      main and the PR both changed scripts/corpus.expected-delta (`-merge`, as in this repository).
  local g="$st/git" lb
  ( set -e
    git init --quiet -b b0 "$g"; cd "$g"
    git config user.name t; git config user.email t@t; git config commit.gpgsign false; git config core.hooksPath /dev/null
    mkdir scripts; printf '%s -merge\n' "$DELTA_REL" > .gitattributes
    echo spent-0 > "$DELTA_REL"; echo x0 > x; echo m0 > scripts/corpus.manifest
    git add -A; git commit --quiet -m base
    git switch --quiet -c pr; echo pr-delta > "$DELTA_REL"; echo y > y; git add -A; git commit --quiet -m pr
    git switch --quiet -c prx b0; echo pr-delta > "$DELTA_REL"; echo x-pr > x; git add -A; git commit --quiet -m prx
    git switch --quiet -c prc b0; echo y > y; git add -A; git commit --quiet -m prc
    git switch --quiet -c trunk b0; echo spent-1 > "$DELTA_REL"; echo x-main > x; echo m1 > scripts/corpus.manifest
    git add -A; git commit --quiet -m main ) >/dev/null 2>&1
  _ck $? selftest-could-not-build-the-merge-repository
  echo rebased-delta > "$st/ld"
  ( cd "$g" && git switch --quiet --detach trunk &&
    land_merge_pr pr 'merge #1: pr' 'Closes #9' "$st/ld" 'NOTE: rebased' &&
    [ "$(git rev-list --parents -n 1 HEAD | wc -w | tr -d ' ')" = 3 ] &&
    [ "$(git show "HEAD:$DELTA_REL")" = rebased-delta ] && [ "$(git show HEAD:y)" = y ] &&
    [ "$(git show HEAD:x)" = x-main ] && [ "$(git log -1 --format=%B HEAD)" = "$(printf 'merge #1: pr\n\nNOTE: rebased\n\nCloses #9')" ] &&
    [ "$(git show pr:"$DELTA_REL")" = pr-delta ] ) >/dev/null 2>&1
  _ck $? merge-did-not-settle-the-delta-conflict-with-the-landing-delta
  ( cd "$g" && git switch --quiet --detach trunk && lb="$(git rev-parse HEAD)" &&
    ! land_merge_pr pr 'merge #1: pr' '' '' '' &&
    [ "$(git rev-parse HEAD)" = "$lb" ] && ! git rev-parse -q --verify MERGE_HEAD ) >/dev/null 2>&1
  _ck $? merge-settled-a-delta-conflict-with-no-landing-delta
  ( cd "$g" && git switch --quiet --detach trunk && lb="$(git rev-parse HEAD)" &&
    ! land_merge_pr prx 'merge #2: prx' '' "$st/ld" 'NOTE' &&
    [ "$(git rev-parse HEAD)" = "$lb" ] && [ -z "$(git status --porcelain --untracked-files=no)" ] ) >/dev/null 2>&1
  _ck $? merge-settled-a-conflict-in-another-file-beside-the-delta
  ( cd "$g" && git switch --quiet --detach trunk &&
    land_merge_pr prc 'merge #3: prc' '' "$st/ld" 'NOTE: rebased' &&
    [ "$(git show "HEAD:$DELTA_REL")" = rebased-delta ] && git log -1 --format=%B HEAD | grep -qx 'NOTE: rebased' ) >/dev/null 2>&1
  _ck $? merge-left-a-stale-delta-on-a-clean-merge
  ( cd "$g" && git switch --quiet --detach trunk &&
    land_merge_pr prc 'merge #4: prc' '' '' 'NOTE' &&
    [ "$(git show "HEAD:$DELTA_REL")" = spent-1 ] && ! git log -1 --format=%B HEAD | grep -q NOTE ) >/dev/null 2>&1
  _ck $? merge-touched-the-delta-of-a-PR-that-declares-none
  # …and the old-base finder: by sha256, among the revisions given, or nothing.
  ( cd "$g" && land_manifest_by_sha "$(printf 'm0\n' | sha256_of)" "$st/ob" trunk b0 && [ "$(cat "$st/ob")" = m0 ] ) >/dev/null 2>&1
  _ck $? old-base-finder-missed-a-manifest-in-reach
  ( cd "$g" && ! land_manifest_by_sha "$(printf 'zz\n' | sha256_of)" "$st/ob2" trunk b0 && [ ! -e "$st/ob2" ] ) >/dev/null 2>&1
  _ck $? old-base-finder-invented-a-manifest
  pr_delta_base_check src/lower.al aaaa bbbb >/dev/null 2>&1
  _ck $? delta-base-fired-on-a-PR-that-does-not-carry-a-delta
  pr_delta_base_check "$DELTA_REL" absent bbbb >/dev/null 2>&1
  _ck $? delta-base-refused-the-deletion-of-a-spent-delta

  # ---- 5d · PHASE 3's merge settles CHANGELOG.md beside the delta, and refuses every other shape
  #      (#1312). d1 and d2 are two delta PRs off one base, each with an `## Unreleased` bullet.
  local gc="$st/gc" cb cw ct
  ( set -e
    git init --quiet -b b0 "$gc"; cd "$gc"
    git config user.name t; git config user.email t@t; git config commit.gpgsign false; git config core.hooksPath /dev/null
    mkdir scripts; printf '%s -merge\n' "$DELTA_REL" > .gitattributes
    printf '# C\n\n## Unreleased\n\n## 0.1.0 — d\n\n- old\n' > CHANGELOG.md
    echo spent-0 > "$DELTA_REL"; echo src-0 > src; git add -A; git commit --quiet -m base
    unrel() { ADD="$1" awk '{ print } /^## Unreleased$/ { getline; print; printf "%s\n", ENVIRON["ADD"] }' CHANGELOG.md > c.tmp; mv c.tmp CHANGELOG.md; }
    git switch --quiet -c d1 b0; echo d1-delta > "$DELTA_REL"; echo src-1 > src; unrel '- one
  cont
'; git add -A; git commit --quiet -m d1
    git switch --quiet -c d2 b0; echo d2-delta > "$DELTA_REL"; echo two > two; unrel '- two
'; git add -A; git commit --quiet -m d2
    git switch --quiet -c sx b0; echo src-x > src; unrel '- six
'; git add -A; git commit --quiet -m sx
    git switch --quiet -c bad b0; unrel 'Some prose.
'; git add -A; git commit --quiet -m bad
    mk7='>>>>>>''>'  # split so that the file itself holds no marker line for git diff --check
    git switch --quiet -c mk b0; unrel "- pr one
$mk7 pr
Not a bullet.
## 9.9.9 fake
"; git add -A; git commit --quiet -m mk
    git switch --quiet -c rw b0; sed 's/^- old$/- old (pr)/' CHANGELOG.md > c.tmp; mv c.tmp CHANGELOG.md; git commit --quiet -am rw
  ) >/dev/null 2>&1
  _ck $? selftest-could-not-build-the-changelog-repository
  echo d1-delta > "$st/ld1"; echo d2-delta > "$st/ld2"
  ( cd "$gc" && git switch --quiet --detach b0 && land_merge_pr d1 'merge #1: d1' '' "$st/ld1" 'NOTE' &&
    git branch t1 && git switch --quiet -c tr t1 &&
    sed 's/^- old$/- old (main)/' CHANGELOG.md > c.tmp && mv c.tmp CHANGELOG.md && git commit --quiet -am reword &&
    git switch --quiet -c tp t1 &&
    awk '/^## Unreleased$/ { print; print ""; print "## 0.2.0 — e"; next } { print }' CHANGELOG.md > c.tmp &&
    mv c.tmp CHANGELOG.md && git commit --quiet -am promote ) >/dev/null 2>&1
  _ck $? changelog-selftest-first-delta-PR-did-not-land
  ( cd "$gc" && git switch --quiet --detach t1 &&
    land_merge_pr d2 'merge #2: d2' 'Closes #8' "$st/ld2" 'NOTE: d2' &&
    [ "$(git show "HEAD:$DELTA_REL")" = d2-delta ] && [ "$(git show HEAD:two)" = two ] && [ "$(git show HEAD:src)" = src-1 ] &&
    [ "$(git show HEAD:CHANGELOG.md | tr '\n' '|')" = '# C||## Unreleased||- one|  cont|- two||## 0.1.0 — d||- old|' ] &&
    [ "$(git log -1 --format=%B HEAD)" = "$(printf '%s\n\n%s\n\n%s\n%s\n\n%s' 'merge #2: d2' 'NOTE: d2' \
      'CHANGELOG.md: 1 conflict hunk(s) under ## Unreleased settled by scripts/land.sh (#1312):' \
      "both bullet runs kept, main's first." 'Closes #8')" ] ) >/dev/null 2>&1
  _ck $? second-delta-PR-did-not-land-after-the-first-without-a-rebase
  ( cd "$gc" && git switch --quiet --detach tp &&
    land_merge_pr d2 'merge #2: d2' '' "$st/ld2" 'NOTE' &&
    [ "$(git show HEAD:CHANGELOG.md | tr '\n' '|')" = '# C||## Unreleased||- two||## 0.2.0 — e||- one|  cont||## 0.1.0 — d||- old|' ] &&
    git log -1 --format=%B HEAD | grep -q 'opened a release heading' ) >/dev/null 2>&1
  _ck $? changelog-run-not-kept-under-Unreleased-above-a-release-main-opened
  for lb in 'sx source-file-conflict-beside-the-changelog t1' 'bad changelog-paragraph-that-is-no-bullet t1' \
            'rw changelog-line-both-sides-rewrote tr' 'mk changelog-whose-PR-side-holds-a-conflict-marker-line t1'; do
    read -r cb cw ct <<< "$lb"
    ( cd "$gc" && git switch --quiet --detach "$ct" && b="$(git rev-parse HEAD)" &&
      ! land_merge_pr "$cb" "merge: $cb" '' '' '' && [ "$(git rev-parse HEAD)" = "$b" ] &&
      ! git rev-parse -q --verify MERGE_HEAD && [ -z "$(git status --porcelain --untracked-files=no)" ] ) >/dev/null 2>&1
    _ck $? "merge-settled-a-$cw"
  done
  ( cd "$gc" && land_changelog_only_conflict t1 d2 ) >/dev/null 2>&1; _ck $? screen-missed-a-changelog-only-conflict
  ( cd "$gc" && ! land_changelog_only_conflict t1 sx && ! land_changelog_only_conflict b0 d2 ) >/dev/null 2>&1
  _ck $? screen-sent-alone-a-source-conflict-or-a-clean-merge

  # ---- 5d2 · the deviation table is read at the merge, not at the head (#2064). dm is main after a fix
  #      dropped line 14; dp branched before it and touches another file. The merge has no line 14; the
  #      head does. A conflict on the table falls back to the head.
  local gd="$st/gd" dt=scripts/known-deviations.issues.tsv
  ( set -e
    git init --quiet -b d0 "$gd"; cd "$gd"
    git config user.name t; git config user.email t@t; git config commit.gpgsign false; git config core.hooksPath /dev/null
    mkdir scripts; printf '# issue\n11\ta\n14\tb\n' > "$dt"; git add -A; git commit --quiet -m base
    git switch --quiet -c dm d0; printf '# issue\n11\ta\n' > "$dt"; git commit --quiet -am fix14
    git switch --quiet -c dp d0; echo x > other; git add other; git commit --quiet -m other
    git switch --quiet -c dc d0; printf '# issue\n11\tc\n14\tb\n' > "$dt"; git commit --quiet -am edit11
    [ "$(land_deviation_table dm dp | tr '\n' '|')" = '# issue|11	a|' ] &&
    [ "$(land_deviation_table dm dc | tr '\n' '|')" = '# issue|11	c|14	b|' ] ) >/dev/null 2>&1
  _ck $? deviation-table-read-at-the-head-instead-of-the-merge
  ## The open check judges the lines the PR adds (#2177). dq branched before the fix and conflicts with dm
  ## in another file, so the merged table falls back to the head with line 14; the PR added none of it.
  ## da adds a line naming 17, closed.
  ( set -e; cd "$gd"
    git switch --quiet dm; echo m > other2; git add other2; git commit --quiet -m m
    git switch --quiet -c dq d0; echo q > other2; git add other2; git commit --quiet -m q
    land_deviation_table dm dq | grep -q '^14'
    pr_deviation_issues_open_check "$(land_deviation_added_lines dm dq)" 11 ) >/dev/null 2>&1
  _ck $? deviation-issues-refused-a-stale-line-the-pr-inherited
  ( set -e; cd "$gd"
    git switch --quiet -c da d0; printf '17\tz\n' >> "$dt"; git commit --quiet -am add17
    rc=0; out="$(pr_deviation_issues_open_check "$(land_deviation_added_lines dm da)" "$(printf '11\n14')")" || rc=$?
    [ "${rc:-0}" = 1 ] && case "$out" in *' #17.'*) ;; *) false ;; esac ) >/dev/null 2>&1
  _ck $? deviation-issues-allowed-an-added-line-naming-a-closed-issue

  ## A pin move is refused without a row for each labelled issue, and without the table (#1644). pa moves
  ## the pin and keeps the table; pd moves it and deletes the table; da moves nothing.
  ( set -e; cd "$gd"
    git switch --quiet -c pa d0; mkdir src; echo 2 > src/spec_revision.al; git add src; git commit --quiet -m pin
    git switch --quiet -c pd; git rm --quiet "$dt"; git commit --quiet -m drop ) >/dev/null 2>&1
  ( cd "$gd" && gh() { printf '11\tspec-1.2.0\n15\tbug\n'; }; pr_pin_move_deviations_check dm pa ) >/dev/null 2>&1
  _ck $? pin-move-refused-with-every-labelled-issue-listed
  out="$( cd "$gd" && gh() { printf '11\tspec-1.2.0\n15\tspec-1.2.0\n'; }; pr_pin_move_deviations_check dm pa 2>&1 )"; rc=$?
  [ "$rc" = 1 ] && case "$out" in *' #15.'*) ;; *) false ;; esac; _ck $? pin-move-allowed-with-an-unlisted-issue
  out="$( cd "$gd" && gh() { printf '11\tspec-1.2.0\n'; }; pr_pin_move_deviations_check dm pd 2>&1 )"; rc=$?
  [ "$rc" = 1 ] && case "$out" in *'no known-deviations issue table'*) ;; *) false ;; esac; _ck $? pin-move-allowed-to-delete-the-table
  ( cd "$gd" && gh() { return 1; }; pr_pin_move_deviations_check dm pa ) >/dev/null 2>&1; [ $? = 1 ]
  _ck $? pin-move-took-a-failed-issue-query-for-a-pass
  ( cd "$gd" && gh() { return 1; }; pr_pin_move_deviations_check dm da ) >/dev/null 2>&1
  _ck $? pin-check-asked-of-a-pr-that-moves-no-pin

  # ---- 5e · a CLEAN CHANGELOG.md merge over a promotion still files the PR's bullet under
  #      `## Unreleased` (#1319). u0 has one Unreleased bullet; ua adds one below it; up promotes u0's
  #      bullet into 0.2.0. Git merges ua over up cleanly, with `- b` under 0.2.0.
  local gu="$st/gu"
  ( set -e
    git init --quiet -b u0 "$gu"; cd "$gu"
    git config user.name t; git config user.email t@t; git config commit.gpgsign false; git config core.hooksPath /dev/null
    printf '# C\n\n## Policy\n\ntext\n\n## Unreleased\n\n- a\n\n## 0.1.0 — d\n\n- old\n' > CHANGELOG.md
    git add -A; git commit --quiet -m base
    git switch --quiet -c ua u0; sed 's/^- a$/- a\
- b/' CHANGELOG.md > c.tmp; mv c.tmp CHANGELOG.md; git commit --quiet -am ua
    git switch --quiet -c uw u0; sed 's/^- old$/- old (fixed)/; s/^text$/text, edited/' CHANGELOG.md > c.tmp; mv c.tmp CHANGELOG.md; git commit --quiet -am uw
    git switch --quiet -c ug u0; sed 's/^- old$/- old (fixed)\
- more/' CHANGELOG.md > c.tmp; mv c.tmp CHANGELOG.md; git commit --quiet -am ug
    git switch --quiet -c up u0
    awk '/^## Unreleased$/ { print; print ""; print "## 0.2.0 — e"; next } { print }' CHANGELOG.md > c.tmp
    mv c.tmp CHANGELOG.md; git commit --quiet -am promote
    [ "$(git merge-tree --write-tree up ua | wc -l | tr -d ' ')" = 1 ] ) >/dev/null 2>&1
  _ck $? selftest-could-not-build-a-clean-changelog-merge-over-a-promotion
  ( cd "$gu" && git switch --quiet --detach up && land_merge_pr ua 'merge #5: ua' '' '' '' &&
    [ "$(git show HEAD:CHANGELOG.md | tr '\n' '|')" = '# C||## Policy||text||## Unreleased||- b||## 0.2.0 — e||- a||## 0.1.0 — d||- old|' ] &&
    git log -1 --format=%B HEAD | grep -q 'moved them to the end of ## Unreleased (#1319). Moved from: ## 0.2.0 — e.' ) >/dev/null 2>&1
  _ck $? clean-merge-filed-the-PR-bullet-under-the-release-it-merged-over
  ( cd "$gu" && git switch --quiet --detach u0 && land_merge_pr ua 'merge #6: ua' '' '' '' &&
    [ "$(git show HEAD:CHANGELOG.md | tr '\n' '|')" = '# C||## Policy||text||## Unreleased||- a|- b||## 0.1.0 — d||- old|' ] &&
    ! git log -1 --format=%B HEAD | grep -q '#1319' &&
    git switch --quiet --detach up && land_merge_pr uw 'merge #7: uw' '' '' '' &&
    [ "$(git show HEAD:CHANGELOG.md | tr '\n' '|')" = '# C||## Policy||text, edited||## Unreleased||## 0.2.0 — e||- a||## 0.1.0 — d||- old (fixed)|' ] &&
    ! git log -1 --format=%B HEAD | grep -q '#1319' ) >/dev/null 2>&1
  _ck $? changelog-move-touched-an-Unreleased-bullet-a-policy-edit-or-a-released-line-rewrite
  ( cd "$gu" && git switch --quiet --detach up && b="$(git rev-parse HEAD)" && ! land_merge_pr ug 'merge #8: ug' '' '' '' &&
    [ "$(git rev-parse HEAD)" = "$b" ] && ! git rev-parse -q --verify MERGE_HEAD &&
    [ -z "$(git status --porcelain --untracked-files=no)" ] ) >/dev/null 2>&1
  _ck $? merge-kept-a-rewrite-under-a-release-that-adds-a-line
  ( cd "$gu" && land_changelog_misfiled up ua && ! land_changelog_misfiled u0 ua && ! land_changelog_misfiled up uw &&
    land_changelog_misfiled up ug ) >/dev/null 2>&1
  _ck $? screen-batched-a-PR-whose-clean-changelog-merge-misfiles

  # ---- 5b' · #1438: the union-merged registries are the three-way row set, sorted and unique. ----
  local gr="$st/gr" kd=scripts/known-deviations.tsv
  ( set -e; mkdir -p "$gr"; cd "$gr"; git init --quiet -b r0 .
    git config user.name t; git config user.email t@t; git config commit.gpgsign false; git config core.hooksPath /dev/null
    mkdir scripts; printf '%s merge=union\n' $LAND_REGISTRIES > .gitattributes
    rows() { echo '# head'; for x in "$@"; do printf 'a\ttest/%s.al\trun/%s\t#1\n' "${x%%=*}" "${x#*=}"; done; }
    rows b=1 c=1 d=1 e=1 > "$kd"; git add -A; git commit --quiet -m base
    mk() { local n="$1"; shift; git switch --quiet -c "$n" r0; rows "$@" > "$kd"; git commit --quiet -am "$n"; }
    mk od b=1 d=1 e=1; mk td b=1 c=1 e=1               # neighbouring deletions: union brings both back
    mk oa b=1 c=1 d=1 e=1 g=1 z=1; mk ta b=1 c=1 d=1 e=1 f=1 g=1 h=1   # one anchor: disorder, a duplicate
    mk ok2 b=1 c=2 d=1 e=1; mk tk3 b=1 c=3 d=1 e=1     # one key, two different rows
    mk tb c=1 b=1 d=1 e=1 ) >/dev/null 2>&1               # a PR's own disorder, main unchanged
  _ck $? selftest-could-not-build-the-registry-fixture
  rgk() { git show "HEAD:$kd" | sed -n 's/^a.test.\([a-z]\)\.al.run.\([0-9]\).*/\1\2/p' | tr '\n' ' '; }
  ( cd "$gr" && git switch --quiet --detach od && git merge --quiet --no-ff -m m td && [ "$(rgk)" != 'b1 e1 ' ] ) >/dev/null 2>&1
  _ck $? the-planted-union-merge-shows-no-defect-to-fix
  ( cd "$gr" && git switch --quiet --detach oa && git merge --quiet --no-ff -m m ta && k="$(rgk | tr ' ' '\n' | sed '/^$/d')" &&
    [ "$(printf '%s\n' "$k" | sort | uniq -d)" = g1 ] && ! printf '%s\n' "$k" | LC_ALL=C sort -c ) >/dev/null 2>&1
  _ck $? the-planted-union-merge-shows-no-duplicate-or-disorder
  ( cd "$gr" && git switch --quiet --detach od && land_merge_pr td 'merge #1: td' 'Closes #9' '' '' && [ "$(rgk)" = 'b1 e1 ' ] &&
    git show "HEAD:$kd" | head -n 1 | grep -qx '# head' && git log -1 --format=%B | grep -q "^$kd: rows normalized by scripts/land.sh (#1438)" &&
    [ "$(git log -1 --format=%B | sed '/^$/d' | tail -n 1)" = 'Closes #9' ] ) >/dev/null 2>&1
  _ck $? registry-merge-kept-a-row-one-side-deleted
  ( cd "$gr" && git switch --quiet --detach oa && land_merge_pr ta 'merge #2: ta' '' '' '' && [ "$(rgk)" = 'b1 c1 d1 e1 f1 g1 h1 z1 ' ] ) >/dev/null 2>&1
  _ck $? registry-merge-kept-a-duplicate-or-the-wrong-order
  ( cd "$gr" && git switch --quiet --detach ok2 && b="$(git rev-parse HEAD)" && ! land_merge_pr tk3 'merge #3: tk3' '' '' '' &&
    [ "$(git rev-parse HEAD)" = "$b" ] && [ -z "$(git status --porcelain --untracked-files=no)" ] ) >/dev/null 2>&1
  _ck $? registry-merge-chose-between-two-rows-of-one-key
  ( cd "$gr" && git switch --quiet --detach r0 && land_merge_pr tb 'merge #4: tb' '' '' '' && [ "$(rgk)" = 'c1 b1 d1 e1 ' ] &&
    ! git log -1 --format=%B | grep -q '#1438' ) >/dev/null 2>&1
  _ck $? registry-merge-rewrote-a-file-only-the-PR-changed
  # The queue's route: the merge is a commit already, HEAD's parents are the sides.
  ( cd "$gr" && git switch --quiet --detach od && git merge --quiet --no-ff -m m td && [ -n "$(land_registry_merge 'HEAD^1' 'HEAD^2' HEAD:)" ] &&
    git commit --quiet --amend --no-edit && [ "$(rgk)" = 'b1 e1 ' ] && [ "$(git rev-parse HEAD^1 HEAD^2)" = "$(git rev-parse od td)" ] ) >/dev/null 2>&1
  _ck $? registry-merge-missed-a-merge-already-committed
  # A command that fails is 2, never the PR's disagreement (1): mktemp, mkdir and `git add` in turn.
  ( cd "$gr" && git switch --quiet --detach od && git merge --quiet --no-ff -m m td || exit 1
    mktemp() { return 1; }; land_registry_merge 'HEAD^1' 'HEAD^2' HEAD:; [ $? = 2 ] ) >/dev/null 2>&1
  _ck $? registry-merge-called-a-failed-mktemp-a-disagreement
  ( cd "$gr" && git switch --quiet --detach od && git merge --quiet --no-ff -m m td || exit 1
    mkdir() { return 1; }; land_registry_merge 'HEAD^1' 'HEAD^2' HEAD:; [ $? = 2 ] ) >/dev/null 2>&1
  _ck $? registry-merge-called-a-failed-mkdir-a-disagreement
  ( cd "$gr" && git switch --quiet --detach od && b="$(git rev-parse HEAD)" || exit 1
    git() { [ "$1" != add ] || return 1; command git "$@"; }
    land_merge_pr td 'merge #5: td' '' '' ''; [ $? = 2 ] && [ "$(git rev-parse HEAD)" = "$b" ] &&
      ! git rev-parse -q --verify MERGE_HEAD ) >/dev/null 2>&1
  _ck $? registry-merge-called-a-failed-git-add-a-disagreement
  unset -f rgk

  # ---- 5c · PHASE 3b: a rebased delta is walked alone before the full gate; a live one is not. ----
  land_prewalk_needed aaaa; _ck $? prewalk-skipped-for-a-rebased-delta
  land_prewalk_needed ''; [ $? = 1 ]; _ck $? prewalk-ran-for-a-delta-the-landing-did-not-rebase
  printf 'corpus manifest: rows=8\ncorpus manifest: match by the declared delta — x\n' > "$st/pw-ok"
  [ "$(land_prewalk_outcome 0 "$st/pw-ok")" = realised ]; _ck $? prewalk-missed-a-realised-delta
  #      The log's shape is #1215's real pre-walk: the walk's self-test banners (which name
  #      compile_timeout and TIMED-OUT on every run) come first, then the report, then the verdict.
  { echo 'corpus manifest: stream separation self-test ok (child hash stable, supervisor stderr separate, run rc=124, compile_timeout preserved)'
    echo '  unrealised, mispredicted (exit, hash, class), wrong result, malformed and TIMED-OUT deltas refused;'
    echo 'corpus delta: the fresh manifest does NOT differ from the committed one by exactly the declared delta'
    printf '  MISPREDICTED  x86_64   test/n.al  declared ADDED  - -> run/7 out:e3b0c442 err:e3b0c442\n'
    printf '%72s observed ADDED  - -> run/132 out:e3b0c442 err:e3b0c442\n' ''
    echo 'corpus delta: 0 undeclared, 0 unrealised, 1 mispredicted pair(s)'
    echo 'corpus manifest: MISMATCH against the declared delta in scripts/corpus.expected-delta (report above)'; } > "$st/pw-red"
  [ "$(land_prewalk_outcome 1 "$st/pw-red")" = unrealised ]; _ck $? prewalk-missed-an-unrealised-delta
  [ "$(land_prewalk_outcome 0 "$st/pw-red")" = unknown ]; _ck $? prewalk-refused-on-a-log-its-exit-contradicts
  sed 's|- -> run/132 out|- -> run_timeout/124 out|' "$st/pw-red" > "$st/pw-to"
  [ "$(land_prewalk_outcome 1 "$st/pw-to")" = unknown ]; _ck $? prewalk-refused-on-a-timeout
  [ "$(land_prewalk_report "$st/pw-red" | grep -c '')" = 5 ]; _ck $? prewalk-report-is-not-the-delta-report-alone
  printf 'error: seed build failed\n' > "$st/pw-died"
  [ "$(land_prewalk_outcome 1 "$st/pw-died")" = unknown ]; _ck $? prewalk-refused-on-a-walk-that-never-ran
  printf 'corpus manifest: match (8 rows)\n' > "$st/pw-inert"
  [ "$(land_prewalk_outcome 0 "$st/pw-inert")" = unknown ]; _ck $? prewalk-took-a-plain-match-as-the-rebased-delta

  # ---- 6 · the oracle commit PHASE 6a makes is exactly one path. ----------------------------
  oracle_commit_paths_check scripts/corpus.manifest >/dev/null 2>&1
  _ck $? oracle-paths-refused-a-manifest-only-commit
  oracle_commit_paths_check "$(printf '%s\n%s' scripts/corpus.manifest src/lower.al)" >/dev/null 2>&1
  [ $? = 1 ]; _ck $? oracle-paths-allowed-a-source-file-beside-the-manifest
  oracle_commit_paths_check "$(printf '%s\n%s' scripts/corpus.manifest scripts/xbackend_diff.baseline)" >/dev/null 2>&1
  [ $? = 1 ]; _ck $? oracle-paths-allowed-the-ratchet-line-beside-the-manifest
  oracle_commit_paths_check '' >/dev/null 2>&1
  [ $? = 1 ]; _ck $? oracle-paths-allowed-an-empty-commit

  # ---- 6a · an attribution trailer is refused, and prose that mentions it is not. ----------
  out="$(attribution_trailer_check 'commit deadbeef' "$(printf '%s\n%s' 'fix(x): y' 'Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>')" 2>&1)"
  [ $? = 1 ]; _ck $? attribution-allowed-a-commit-carrying-the-trailer
  case "$out" in *'second author of record'*'noreply@anthropic.com'*) _ck 0 x ;;
                 *) _ck 1 attribution-did-not-name-the-trailer-line ;; esac
  # Every spelling the tooling has actually emitted, and every case of it.
  local spell
  for spell in 'Co-authored-by: X <x@y>' 'CO-AUTHORED-BY: X <x@y>' 'Assisted-by: Copilot' 'AI-assisted: yes' 'Generated with: some-tool'; do
    attribution_trailer_check 'commit v' "$(printf '%s\n%s' 'fix(x): y' "$spell")" >/dev/null 2>&1
    [ $? = 1 ]; _ck $? "attribution-allowed-the-$spell-spelling"
  done
  # The eraser control: an ordinary body must pass. A predicate that refused every message would
  # satisfy every case above and block every landing.
  attribution_trailer_check 'PR #1 body' "$(printf '%s\n%s' '## Summary' 'Fixes the thing. Verified by the full gate.')" >/dev/null 2>&1
  _ck $? attribution-refused-an-ordinary-PR-body
  # Prose that MENTIONS the rule is not a trailer: the commit adding this rule, and AGENTS.md,
  # both write the word. Only trailer syntax at line start is refused.
  attribution_trailer_check 'commit rule' "$(printf '%s\n%s' 'docs(agents): forbid the co-author attribution trailer' 'The rule: no agent adds a co-author trailer to a commit message, because')" >/dev/null 2>&1
  _ck $? attribution-refused-prose-mentioning-a-co-author-trailer
  # Indentation does not excuse it, and a trailer below the body is still a trailer.
  attribution_trailer_check 'commit indented' "$(printf '%s\n%s' 'fix(x): y' '   Co-Authored-By: X <x@y>')" >/dev/null 2>&1
  [ $? = 1 ]; _ck $? attribution-allowed-an-indented-trailer

  # ---- 6b · the author and committer of a landed commit are the owner's (#1333). The constants are
  # replaced by planted ones, so no address is spelled here; the real ones are proved to be digests.
  [ "${#OWNER_EMAIL_SHA256}" = 64 ] && [ "${#WEB_COMMITTER_EMAIL_SHA256}" = 64 ]; _ck $? identity-constants-are-no-sha256
  local id_o="$OWNER_EMAIL_SHA256" id_w="$WEB_COMMITTER_EMAIL_SHA256"
  OWNER_EMAIL_SHA256="$(email_sha256 owner@example.invalid)"; WEB_COMMITTER_EMAIL_SHA256="$(email_sha256 web@example.invalid)"
  commit_identity_check c Owner@example.invalid owner@example.invalid >/dev/null; _ck $? identity-refused-the-owner
  commit_identity_check c owner@example.invalid web@example.invalid >/dev/null; _ck $? identity-refused-a-web-commit-of-the-owner
  out="$(commit_identity_check 'commit deadbeef' rv@local owner@example.invalid)"; [ $? = 1 ]; _ck $? identity-allowed-a-foreign-author
  case "$out" in *rv@local*) _ck 1 identity-printed-the-address ;; *'commit deadbeef has a foreign author address'*) _ck 0 x ;;
                 *) _ck 1 identity-did-not-name-the-commit-and-field ;; esac
  commit_identity_check c owner@example.invalid rv@local >/dev/null; [ $? = 1 ]; _ck $? identity-allowed-a-foreign-committer
  commit_identity_check c web@example.invalid web@example.invalid >/dev/null; [ $? = 1 ]; _ck $? identity-allowed-the-web-address-as-author
  commit_identity_check c '' '' >/dev/null; [ $? = 1 ]; _ck $? identity-allowed-an-empty-address
  OWNER_EMAIL_SHA256="$id_o"; WEB_COMMITTER_EMAIL_SHA256="$id_w"

  # ---- 6c · a commit message closes no issue the PR body only references (#1750). ----------
  out="$(pr_commit_closing_check 'commit deadbeef' "$(printf 'fix(x): y\n\nWhy.\n\nCloses #1705')" 'Refs #1705')"
  [ $? = 1 ]; _ck $? closing-keyword-allowed-under-a-Refs-body
  case "$out" in *'commit deadbeef'*'#1705'*) _ck 0 x ;; *) _ck 1 closing-keyword-refusal-did-not-name-commit-and-issue ;; esac
  pr_commit_closing_check c "$(printf 'fix(x): y\n\nCloses #1705')" "$(printf 'Text.\n\nCloses #1705')" >/dev/null
  _ck $? closing-keyword-refused-under-a-Closes-body
  pr_commit_closing_check c 'test(sema): fixtures for the fail-closed #1719 refusal' 'Refs #1719' >/dev/null
  [ $? = 1 ]; _ck $? closing-keyword-inside-a-hyphenated-word-allowed
  pr_commit_closing_check c 'fix: x' 'Refs #1719, a fail-closed #1719 refusal' >/dev/null &&
    ! pr_commit_closing_check c 'closes #1719' 'Refs #1719, a fail-closed #1719 refusal' >/dev/null
  _ck $? a-hyphenated-word-in-the-body-read-as-its-closing-marker
  pr_commit_closing_check c "$(printf 'fix(x): y\n\nThis fixes\n#12 at last')" 'Closes #13' >/dev/null
  [ $? = 1 ]; _ck $? closing-keyword-across-a-line-break-or-for-another-issue-allowed
  pr_commit_closing_check c 'fix: Resolves: alatyr-programming-language/compiler#12' 'Refs #12' >/dev/null
  [ $? = 1 ]; _ck $? closing-keyword-with-the-repository-name-allowed
  pr_commit_closing_check c "$(printf 'fix(x): y (#12)\n\nFixed as #12 asks. Refs #12')" 'Refs #12' >/dev/null
  _ck $? a-plain-mention-was-read-as-a-closing-keyword

  # A stack: the PR under this one closes its own issue in its own commit; a PR above it lends nothing.
  local sg="$st/stack" sc
  git init -q "$sg" && for sc in a b c; do
    GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t \
      git -C "$sg" -c commit.gpgsign=false commit -q --no-verify --allow-empty -m "$sc" && git -C "$sg" tag "$sc"
  done
  out="$( cd "$sg" && REPO=x/y
    gh() { printf '%s\t%s\n' "$(git rev-parse a)" "$(printf 'Closes #1' | base64)" \
             "$(git rev-parse c)" "$(printf 'Closes #3' | base64)"; }
    land_stack_bodies a b | tr '\n' '|' )"
  [ "$out" = 'Closes #1|' ]; _ck $? "stack-bodies-are-not-those-of-the-PRs-under-the-head($out)"
  pr_commit_closing_check c 'Closes #1' "$(printf 'Refs #2\nCloses #1')" >/dev/null; _ck $? closing-keyword-of-a-stacked-member-refused
  ( cd "$sg" && gh() { return 1; }; land_stack_bodies a b ) >/dev/null 2>&1; [ $? = 1 ]; _ck $? an-unanswered-stack-query-read-as-no-bodies

  # ---- 7 · provenance of origin/main's tip. ------------------------------------------------
  # A PR merged by fast-forward (#2017): GitHub records the tip itself as the merge commit.
  local ff=d205e80bb4a3054301d00e69ff1b94d85836eb24 fr='2026-12-04T07:16:41Z' ft=$'\t'
  main_provenance_landed "$ff" "$fr${ft}main$ft$ff" && main_provenance_step 1 landed src/x.al ff >/dev/null
  _ck $? provenance-refused-a-fast-forwarded-PR
  main_provenance_landed "$ff" "${ft}main$ft$ff"; [ $? = 1 ]; _ck $? provenance-took-an-open-PR-as-landed
  main_provenance_landed "$ff" "$fr${ft}side$ft$ff"; [ $? = 1 ]; _ck $? provenance-took-a-PR-merged-into-another-branch
  main_provenance_landed "$ff" "$fr${ft}main${ft}deadbeef"; [ $? = 1 ]; _ck $? provenance-took-a-commit-inside-a-PR-as-its-merge
  main_provenance_landed "$ff" ''; [ $? = 1 ]; _ck $? provenance-took-a-commit-of-no-PR-as-landed
  # GitHub named another PR that contains the merged head (#2290): the PR of the subject is asked.
  [ "$(main_provenance_subject_pr 'merge #2232: lane/irC-2048')" = 2232 ]; _ck $? provenance-read-no-PR-from-a-merge-subject
  ! main_provenance_subject_pr 'merge: main into lane/x (#7)' >/dev/null && ! main_provenance_subject_pr '' >/dev/null
  _ck $? provenance-read-a-PR-from-a-subject-that-names-none
  main_provenance_pr_ok 5d1af55e "$fr${ft}main${ft}5d1af55e"; _ck $? provenance-refused-the-PR-of-the-subject
  main_provenance_pr_ok 5d1af55e "$fr${ft}main${ft}fd94249c"; [ $? = 1 ]; _ck $? provenance-took-a-PR-with-another-head
  main_provenance_pr_ok 5d1af55e "${ft}main${ft}5d1af55e"; [ $? = 1 ]; _ck $? provenance-took-an-unmerged-PR-of-the-subject
  main_provenance_pr_ok 5d1af55e "$fr${ft}side${ft}5d1af55e"; [ $? = 1 ]; _ck $? provenance-took-a-PR-of-the-subject-merged-elsewhere
  main_provenance_step 2 yes '' m1 >/dev/null 2>&1; _ck $? provenance-refused-a-PR-merge
  main_provenance_step 2 no '' m2 >/dev/null 2>&1; [ $? = 1 ]; _ck $? provenance-allowed-a-merge-of-no-PR
  out="$(main_provenance_step 1 - docs/ir-slice-3.md 3381d25 2>&1)"
  [ $? = 1 ]; _ck $? provenance-allowed-a-direct-push
  case "$out" in *3381d25*'docs/ir-slice-3.md'*ALATYR_LAND_ACCEPT_BASE*) _ck 0 x ;;
                 *) _ck 1 provenance-did-not-name-the-commit-its-paths-and-the-acknowledgement ;; esac
  main_provenance_step 1 - scripts/corpus.manifest o1 >/dev/null 2>&1
  [ $? = 3 ]; _ck $? provenance-stopped-at-an-oracle-commit
  main_provenance_step 1 - "$(printf '%s\n%s' scripts/corpus.manifest scripts/xbackend_diff.baseline)" o2 >/dev/null 2>&1
  [ $? = 3 ]; _ck $? provenance-stopped-at-a-manifest-plus-ratchet-commit
  main_provenance_step 1 - "$(printf '%s\n' package.al seed/alatyr seed/VERSION seed/HISTORY.md scripts/package_cli_test.sh CHANGELOG.md)" r1 >/dev/null 2>&1
  [ $? = 3 ]; _ck $? provenance-stopped-at-a-reseed-commit
  main_provenance_step 1 - "$(printf '%s\n' package.al seed/alatyr seed/VERSION seed/HISTORY.md scripts/package_cli_test.sh CHANGELOG.md changelog.d/12-a-fix.md)" r2 >/dev/null 2>&1
  [ $? = 3 ]; _ck $? provenance-stopped-at-a-reseed-that-released-fragments
  main_provenance_step 1 - "$(printf '%s\n' CHANGELOG.md changelog.d/12-a-fix.md)" c2 >/dev/null 2>&1
  [ $? = 1 ]; _ck $? provenance-allowed-a-direct-fragment-push-as-a-reseed
  main_provenance_step 1 - CHANGELOG.md c1 >/dev/null 2>&1
  [ $? = 1 ]; _ck $? provenance-allowed-a-direct-CHANGELOG-push-as-a-reseed
  # #1877: the IR coverage floors' follow commit (alatyr-integrate, #1786) is an integrator tail; one
  # refused here stopped the merge queue for every PR after #1820's landing (4ecf44f0).
  main_provenance_step 1 - "$(printf '%s\n%s' scripts/ir_census.src.baseline scripts/ir_census.targets.baseline)" f1 >/dev/null 2>&1
  [ $? = 5 ]; _ck $? provenance-did-not-take-an-ir-coverage-floors-commit-as-a-candidate
  main_provenance_step 1 - scripts/ir_census.targets.baseline f3 >/dev/null 2>&1
  [ $? = 5 ]; _ck $? provenance-did-not-take-a-targets-only-floors-commit-as-a-candidate
  main_provenance_step 1 - "$(printf '%s\n%s' scripts/ir_census.src.baseline src/ir/build.al)" f2 >/dev/null 2>&1
  [ $? = 1 ]; _ck $? provenance-allowed-a-source-change-riding-an-ir-floors-commit
  main_provenance_step 1 - "$(printf '%s\n%s' scripts/ir_census.targets.baseline scripts/corpus.manifest)" f4 >/dev/null 2>&1
  [ $? = 1 ]; _ck $? provenance-allowed-another-oracle-riding-an-ir-floors-commit
  # #1879: a floors commit's numbers. The targets file before and after 5db1b0c0, which raised all four.
  local fl0 fl1 fa
  fl0="$(printf 'x86_64=1597\naarch64=2269\nriscv64=2269\nwasm=1692')"
  fl1="$(printf 'x86_64=1934\naarch64=2384\nriscv64=2384\nwasm=1826')"
  fa='## wasm-coverage-ok: #1084 — planted: mis-lowered functions now refused; slice N restores them.'
  ir_floors_shape_ok t "$fl0" "$fl1" >/dev/null; _ck $? floors-refused-the-5db1b0c0-raise
  ir_floors_shape_ok t "$fl1" "$fl1" >/dev/null; _ck $? floors-refused-an-unchanged-file
  out="$(ir_floors_shape_ok t "$fl1" "$(printf '%s' "$fl1" | sed 's/^wasm=1826$/wasm=1800/')")"
  [ $? = 1 ]; _ck $? floors-allowed-a-lowering-without-an-ack
  case "$out" in *'lowers wasm 1826 -> 1800'*) _ck 0 x ;; *) _ck 1 floors-did-not-name-the-lowered-key ;; esac
  ir_floors_shape_ok t "$fl1" "$(printf '%s\n%s' "$(printf '%s' "$fl1" | sed 's/^wasm=1826$/wasm=1800/')" "$fa")" >/dev/null
  _ck $? floors-refused-a-lowering-with-its-own-ack
  ir_floors_shape_ok t "$(printf '%s\n%s' "$fl1" "$fa")" "$(printf '%s\n%s' "$(printf '%s' "$fl1" | sed 's/^wasm=1826$/wasm=1800/')" "$fa")" >/dev/null
  [ $? = 1 ]; _ck $? floors-allowed-a-lowering-under-an-ack-the-parent-already-had
  ir_floors_shape_ok t "$fl1" "$(printf '%s\n%s' "$(printf '%s' "$fl1" | sed 's/^wasm=1826$/wasm=1800/')" '## wasm-coverage-ok: it is fine.')" >/dev/null
  [ $? = 1 ]; _ck $? floors-allowed-a-lowering-under-an-ack-citing-no-issue
  ir_floors_shape_ok t "$fl1" "$(printf '%s\n%s' "$(printf '%s' "$fl1" | sed 's/^wasm=1826$/wasm=1800/')" "${fa/wasm-/x86_64-}")" >/dev/null
  [ $? = 1 ]; _ck $? floors-allowed-a-lowering-under-another-keys-ack
  ir_floors_shape_ok t "$fl1" "$(printf '%s' "$fl1" | grep -v '^wasm=')" >/dev/null
  [ $? = 1 ]; _ck $? floors-allowed-a-dropped-key
  ir_floors_shape_ok t "$fl1" "$(printf '%s\nwasm=10' "$fl1")" >/dev/null
  [ $? = 1 ]; _ck $? floors-allowed-a-repeated-key-that-lowers
  ir_floors_shape_ok s "$(printf 'src=2946\nlib=209')" "$(printf 'src=2950\nlib=209\nnew=1')" >/dev/null
  _ck $? floors-refused-a-src-raise-with-a-new-key
  # The same, read from git in a planted repository: a raise, a targets-only raise, then a lowering.
  ( set -e; mkdir -p "$st/fl/scripts"; cd "$st/fl"; git init -q -b main .
    git config user.email r@x; git config user.name r; git config commit.gpgsign false; git config core.hooksPath /dev/null
    printf 'src=2900\nlib=209\n' > scripts/ir_census.src.baseline; printf '%s\n' "$fl0" > scripts/ir_census.targets.baseline
    git add -A; git commit -qm base
    printf 'src=2946\nlib=209\n' > scripts/ir_census.src.baseline; printf '%s\n' "$fl1" > scripts/ir_census.targets.baseline
    git commit -qam raise; git tag raise
    printf '%s\n' "$fl1" | sed 's/^wasm=1826$/wasm=1900/' > scripts/ir_census.targets.baseline
    git commit -qam targets; git tag targets
    printf 'src=2000\nlib=209\n' > scripts/ir_census.src.baseline; git commit -qam lower; git tag lower ) >/dev/null 2>&1
  ( cd "$st/fl" && ir_floors_commit_ok raise ) >/dev/null 2>&1; _ck $? floors-read-from-git-refused-a-raise
  ( cd "$st/fl" && ir_floors_commit_ok targets ) >/dev/null 2>&1; _ck $? floors-read-from-git-refused-a-targets-only-raise
  ( cd "$st/fl" && git rev-parse -q --verify lower >/dev/null && ! ir_floors_commit_ok lower ) >/dev/null 2>&1
  _ck $? floors-read-from-git-allowed-a-lowering
  main_provenance_step 1 - "$(printf '%s\n%s' scripts/corpus.manifest src/lower.al)" x1 >/dev/null 2>&1
  [ $? = 1 ]; _ck $? provenance-allowed-a-source-change-riding-an-oracle-commit
  main_provenance_step 0 - '' root >/dev/null 2>&1
  [ $? = 1 ]; _ck $? provenance-allowed-a-root-commit
  # A seed-forms retirement (#1648): its paths make it a candidate, its shape and a reseed under it
  # make it a tail commit; a workaround comment riding it, or a row dropped with no promotion, do not.
  main_provenance_step 1 - "$(printf '%s\n' scripts/seed_forms.tsv scripts/seed_forms/store_call_aggregate.al)" t1 >/dev/null 2>&1
  [ $? = 4 ]; _ck $? provenance-did-not-take-a-retirement-as-a-candidate
  main_provenance_step 1 - "$(printf '%s\n' scripts/seed_forms.tsv scripts/seed_forms/store_call_aggregate.al src/driver.al)" t2 >/dev/null 2>&1
  [ $? = 1 ]; _ck $? provenance-allowed-a-source-change-riding-a-retirement
  main_provenance_step 1 - scripts/seed_forms/store_call_aggregate.al t3 >/dev/null 2>&1
  [ $? = 1 ]; _ck $? provenance-allowed-a-program-change-without-its-registry
  local rt_ns rt_d T=$'\t'
  rt_ns="$(printf 'M\tscripts/seed_forms.tsv\nD\tscripts/seed_forms/store_call_aggregate.al')"
  rt_d="$(printf -- '-# live-rows: 1\n+# live-rows: 0\n-store_call_aggregate\tseed\t42\t#1237\tsrc/driver.al:d_idxop_expr')"
  seed_retirement_shape_ok "$rt_ns" "$rt_d" >/dev/null; _ck $? retirement-refused-the-0.3.0-retirement
  seed_retirement_shape_ok "$(printf '%s\nM\tsrc/driver.al' "$rt_ns")" "$rt_d" >/dev/null; [ $? = 1 ]
  _ck $? retirement-allowed-a-source-change
  seed_retirement_shape_ok "$(printf '%s\nA\tscripts/seed_forms/new_form.al' "$rt_ns")" "$rt_d" >/dev/null; [ $? = 1 ]
  _ck $? retirement-allowed-a-new-planted-program
  seed_retirement_shape_ok "$rt_ns" "$(printf '%s\n+new_form%sseed%s7%s#1%ssrc/x.al:f' "$rt_d" "$T" "$T" "$T" "$T")" >/dev/null; [ $? = 1 ]
  _ck $? retirement-allowed-an-added-row
  seed_retirement_shape_ok "$rt_ns" "$(printf -- '-# live-rows: 1\n+# live-rows: 0\n-other_form\tseed\t42\t#9\tsrc/x.al:f')" >/dev/null; [ $? = 1 ]
  _ck $? retirement-allowed-a-deleted-program-whose-row-stayed
  seed_retirement_shape_ok "$(printf 'M\tscripts/seed_forms.tsv')" "$rt_d" >/dev/null; [ $? = 1 ]
  _ck $? retirement-allowed-a-registry-edit-that-deletes-no-program
  seed_retirement_shape_ok "$rt_ns" "$(printf '%s\n-store_call\tseed\t7\t#9\tsrc/x.al:f' "$rt_d")" >/dev/null; [ $? = 1 ]
  _ck $? retirement-allowed-a-row-removed-while-its-program-stays
  seed_retirement_shape_ok "$rt_ns" "$(printf '%s' "$rt_d" | sed 's/\tseed\t/\ttree\t/')" >/dev/null; [ $? = 1 ]
  _ck $? retirement-allowed-a-tree-row
  provenance_tail_order_ok oracle oracle retire reseed >/dev/null; _ck $? tail-order-refused-the-0.3.0-tail
  provenance_tail_order_ok oracle retire >/dev/null; [ $? = 1 ]; _ck $? tail-order-allowed-a-retirement-with-no-reseed
  provenance_tail_order_ok reseed retire >/dev/null; [ $? = 1 ]; _ck $? tail-order-allowed-a-retirement-under-the-reseed
  provenance_tail_order_ok >/dev/null; _ck $? tail-order-refused-an-empty-tail
  # The same shape read from git, in a planted repository: the retirement, then one that also edits src/.
  ( set -e; mkdir -p "$st/rt/scripts/seed_forms" "$st/rt/src"; cd "$st/rt"; git init -q -b main .
    git config user.email r@x; git config user.name r; git config commit.gpgsign false; git config core.hooksPath /dev/null
    printf '# live-rows: 1\nstore_call_aggregate\tseed\t42\t#1237\tsrc/driver.al:d\n' > scripts/seed_forms.tsv
    echo 'fn main() -> i32 { return 42 }' > scripts/seed_forms/store_call_aggregate.al; echo '// works around #1237' > src/driver.al
    git add -A; git commit -qm base
    printf '# live-rows: 0\n' > scripts/seed_forms.tsv; git rm -q scripts/seed_forms/store_call_aggregate.al
    git commit -qam retire; git tag retire
    echo '// fixed' > src/driver.al; git commit -qam comment; git reset -q --soft HEAD~2; git commit -qm both; git tag both ) >/dev/null 2>&1
  ( cd "$st/rt" && seed_retirement_commit_ok retire ) >/dev/null 2>&1; _ck $? retirement-read-from-git-was-refused
  ( cd "$st/rt" && git rev-parse -q --verify both >/dev/null && ! seed_retirement_commit_ok both ) >/dev/null 2>&1
  _ck $? retirement-read-from-git-allowed-a-source-change

  # ---- 8 · the predicted-delta decider in corpus_manifest.sh, which PHASE 6a relies on. ------
  bash "$ROOT/scripts/corpus_manifest.sh" --delta-self-test >"$st/delta.out" 2>&1
  _ck $? "corpus-manifest-predicted-delta-self-test($(tail -3 "$st/delta.out" | tr '\n' ' '))"

  # ---- 9 · the xbackend baseline follows every landing that added coverage (#1383). ---------
  #      A throwaway repository with a real baseline; the gate lines are #1309's batch gate.
  local xr="$st/xr" here="$PWD" g0 g1 xtop xc xo xf flh
  g0='xbackend diff: paths=906 rows=2487 sources=2383 hw-defined=8 raw-escape=0 target-na=6 quiet=0 attributed=0 unexplained=0'
  # Every log below is a gate's whole output, so it carries the IR stage's two "held" lines (#1957);
  # they lead it, so a log cut short by `head` loses its xbackend rows, not them.
  flh="$(printf '%s(src=4022 lib=218)\n%s\n%s(src=1772 lib=962 corpus=2278 refused=921)' "$FL_SRC_HELD" "$FL_TARGETS_HELD" "$FL_X86_HELD")"
  printf '%s\n%s new-paths=2 new-rows=6\n' "$flh" "$g0" > "$st/xg-cov"
  printf '%s\nstuff\n%s new-paths=0 new-rows=0\n*** FULL GATE: GREEN (sweeps RAN) ***\n' "$flh" "$g0" > "$st/xg-zero"
  printf '*** FULL GATE: GREEN (sweeps RAN) ***\n' > "$st/xg-none"
  cat "$st/xg-cov" "$st/xg-zero" > "$st/xg-two"
  export GIT_AUTHOR_NAME=st GIT_AUTHOR_EMAIL=st@example.invalid GIT_COMMITTER_NAME=st GIT_COMMITTER_EMAIL=st@example.invalid
  mkdir -p "$xr/scripts" && cd "$xr" && git init -q . &&
    printf 'paths=906\nrows=2487\nhw-defined=8\nraw-escape=0\ntarget-na=6\nunexplained=0\n' > "$XB_BASELINE" &&
    printf 'src=4022\n## lib-coverage-ok: #1084 — planted: an ack the follow must keep.\nlib=218\n' > "$FL_SRC" &&
    printf 'x86_64=4644\naarch64=2663\nriscv64=2663\n## wasm-coverage-ok: #1084 — planted: an ack on a floor that does not grow.\nwasm=2094\n' > "$FL_TARGETS" &&
    printf '# planted: the prose the follow must keep.\nsrc=1772\nlib=962\ncorpus=2278\nrefused=921\n' > "$FL_X86" &&
    printf 'x\n' > other && git add -A && git commit -q -m 'chore: base' -m 'body' && xtop="$(git rev-parse HEAD)" ||
    { cd "$here"; echo "land self-test: cannot build the baseline fixture repository" >&2; return 1; }
  [ "$(xb_follow_coverage "$(xb_follow_gate_line "$st/xg-cov")")" = "2 6 0 0" ]; _ck $? xb-follow-misread-the-gate-line
  # #1526: the x86fix pair moves the baseline too, and every row it counts is named in the log with
  # its issue (#1389's shape: one path, three twin rows under #1201). A count the named rows do not
  # match — fewer rows, or rows under a line that claims none — is refused, never guessed.
  local xfr='test/issue1182_for_array_param_agg.al'
  local xfd='expect: trap -> run 42'
  printf '%s\n%s new-paths=2 new-rows=6 x86fix-paths=1 x86fix-rows=3\nxbackend x86fix: %s aarch64 run/133 #1201 %s\nxbackend x86fix: %s riscv64 run/133 #1201 %s\nxbackend x86fix: %s wasm run/134 #1201 %s\n' \
    "$flh" "$g0" "$xfr" "$xfd" "$xfr" "$xfd" "$xfr" "$xfd" > "$st/xg-fix"
  # A row without the base -> head directive (the clause-5b review of #1527) is not well formed.
  sed 's/ expect: trap -> run 42$//' "$st/xg-fix" > "$st/xg-fix-nodir"
  sed 's/ expect: trap -> run 42$/ expect: reject -> accept/' "$st/xg-fix" > "$st/xg-fix-accept"
  head -n 5 "$st/xg-fix" > "$st/xg-fix-short"
  { printf '%s\n%s new-paths=2 new-rows=6\n' "$flh" "$g0"; tail -n 1 "$st/xg-fix"; } > "$st/xg-fix-orphan"
  [ "$(xb_follow_coverage "$(xb_follow_gate_line "$st/xg-fix")")" = "2 6 1 3" ]; _ck $? xb-follow-misread-the-x86fix-pair
  xb_follow_gate_line "$st/xg-none" >/dev/null; [ $? = 1 ]; _ck $? xb-follow-took-a-gate-log-with-no-coverage-line-as-zero
  xb_follow_gate_line "$st/xg-two" >/dev/null; [ $? = 1 ]; _ck $? xb-follow-took-a-gate-log-with-two-coverage-lines
  # Coverage moves the baseline by exactly N/M, alone, on the gated object; every other line holds.
  xo="$(xb_follow "$xtop" "$st/xg-cov" 1309 1320)"
  xc="$(printf '%s\n' "$xo" | sed -n 's/^xbackend-follow: commit \([0-9a-f]\{40\}\) paths+2 rows+6$/\1/p')"
  [ -n "$xc" ] && [ "$(git rev-parse "$xc^")" = "$xtop" ] && [ "$(git diff --name-only "$xtop" "$xc")" = "$XB_BASELINE" ] &&
    [ "$(git show "$xc:$XB_BASELINE" | tr '\n' ' ')" = 'paths=908 rows=2493 hw-defined=8 raw-escape=0 target-na=6 unexplained=0 ' ]
  _ck $? "xb-follow-did-not-move-the-baseline-by-exactly-the-coverage($(printf '%s' "$xo" | tail -n 3 | tr '\n' ' '))"
  [ -n "$xc" ] && git log -1 --format=%B "$xc" | grep -qxF "  $g0 new-paths=2 new-rows=6" &&
    git log -1 --format=%s "$xc" | grep -qxF 'chore(gates): baselines follow the landing of #1309, #1320'
  _ck $? xb-follow-message-lacks-the-verbatim-gate-line-or-a-batch-member
  xo="$(xb_follow "$xtop" "$st/xg-fix" 1389)"
  xf="$(printf '%s\n' "$xo" | sed -n 's/^xbackend-follow: commit \([0-9a-f]\{40\}\) paths+3 rows+9$/\1/p')"
  [ -n "$xf" ] && [ "$(git show "$xf:$XB_BASELINE" | tr '\n' ' ')" = 'paths=909 rows=2496 hw-defined=8 raw-escape=0 target-na=6 unexplained=0 ' ] &&
    xb_follow_commit_check "$xtop" "$xf" 3 9 >/dev/null
  _ck $? "xb-follow-did-not-move-the-baseline-by-new-plus-x86fix($(printf '%s' "$xo" | tail -n 3 | tr '\n' ' '))"
  [ -n "$xf" ] && git log -1 --format=%B "$xf" | grep -qxF "  $xfr wasm run/134 #1201 $xfd" &&
    git log -1 --format=%B "$xf" | grep -qxF "  directive changed: $xfr: trap -> run 42" &&
    git log -1 --format=%B "$xf" | grep -qF 'paths 906 -> 909, rows 2487 -> 2496'
  _ck $? xb-follow-message-does-not-name-the-x86fix-rows-with-their-issue-and-directive-change
  xb_follow "$xtop" "$st/xg-fix-short" 1389 >/dev/null; [ $? = 1 ]; _ck $? xb-follow-moved-by-an-x86fix-count-its-named-rows-do-not-match
  xb_follow "$xtop" "$st/xg-fix-orphan" 1389 >/dev/null; [ $? = 1 ]; _ck $? xb-follow-ignored-a-named-x86fix-row-under-a-line-without-the-pair
  xb_follow "$xtop" "$st/xg-fix-nodir" 1389 >/dev/null; [ $? = 1 ]; _ck $? xb-follow-took-an-x86fix-row-without-its-base-and-head-directive
  # `accept` states no value for the landing to check, so no x86fix row may end in it.
  xb_follow "$xtop" "$st/xg-fix-accept" 1389 >/dev/null; [ $? = 1 ]; _ck $? xb-follow-took-an-x86fix-row-whose-head-directive-is-accept
  # Zero coverage makes no commit.
  xo="$(xb_follow "$xtop" "$st/xg-zero" 1309)"
  [ "$(printf '%s\n' "$xo" | tail -n 1)" = 'xbackend-follow: none' ] && [ "$(git rev-parse HEAD)" = "$xtop" ]
  _ck $? xb-follow-made-a-commit-for-zero-coverage
  xb_follow "$xtop" "$st/xg-none" 1309 >/dev/null; [ $? = 1 ]; _ck $? xb-follow-landed-with-no-coverage-line
  # A baseline commit touching any other file, moving by another number, or on another parent is refused.
  git show "$xc:$XB_BASELINE" > "$XB_BASELINE" && printf 'y\n' > other && git add -A &&
    git commit -q -m 'chore(gates): x' -m 'body' && xo="$(git rev-parse HEAD)" && git reset -q --hard "$xtop"
  xb_follow_commit_check "$xtop" "$xo" 2 6 >/dev/null; [ $? = 1 ]; _ck $? xb-follow-allowed-a-baseline-commit-touching-another-file
  xb_follow_commit_check "$xtop" "$xc" 2 6 >/dev/null; _ck $? xb-follow-check-refused-the-exact-baseline-commit
  xb_follow_commit_check "$xtop" "$xc" 3 6 >/dev/null; [ $? = 1 ]; _ck $? xb-follow-allowed-a-mismatched-paths-number
  xb_follow_commit_check "$xtop" "$xc" 2 5 >/dev/null; [ $? = 1 ]; _ck $? xb-follow-allowed-a-mismatched-rows-number
  xb_follow_commit_check "$xo" "$xc" 2 6 >/dev/null; [ $? = 1 ]; _ck $? xb-follow-allowed-a-commit-on-another-parent
  # Each row below fails exactly ONE clause, the right file with the right numbers otherwise (#1386):
  # an empty commit between it and the gated object; a second parent; the baseline made executable.
  local xe xpar xtwo xmode xidx="$st/xb-idx"
  xe="$(git commit-tree "$xtop^{tree}" -p "$xtop" -m e)" && xpar="$(git commit-tree "$xc^{tree}" -p "$xe" -m par)" &&
    xtwo="$(git commit-tree "$xc^{tree}" -p "$xtop" -p "$xe" -m two)" &&
    GIT_INDEX_FILE="$xidx" git read-tree "$xc" && GIT_INDEX_FILE="$xidx" git update-index --cacheinfo "100755,$(git rev-parse "$xc:$XB_BASELINE"),$XB_BASELINE" &&
    xmode="$(git commit-tree "$(GIT_INDEX_FILE="$xidx" git write-tree)" -p "$xtop" -m mode)"
  _ck $? xb-follow-could-not-build-the-one-clause-commits
  xb_follow_commit_check "$xtop" "$xpar" 2 6 >/dev/null; [ $? = 1 ]; _ck $? xb-follow-allowed-the-right-file-on-an-intermediate-parent
  xb_follow_commit_check "$xtop" "$xtwo" 2 6 >/dev/null; [ $? = 1 ]; _ck $? xb-follow-allowed-a-two-parent-commit
  xb_follow_commit_check "$xtop" "$xmode" 2 6 >/dev/null; [ $? = 1 ]; _ck $? xb-follow-allowed-a-mode-change-of-the-baseline

  # ---- 9b · the IR coverage floors follow in the same commit (#1957). ---------------------------
  #      The gate's GREW lines as ir_census.sh prints them; each planted floor file carries an ack.
  local gs gl gx gr fz fs ft fb fo fsrc ftg fw
  gs='ir src ratchet: NOTE — src/ GREW its builder coverage 4022 -> 4030; raise the floor when landing.'
  gl='ir src ratchet: NOTE — lib/ GREW its builder coverage 218 -> 220; raise the floor when landing.'
  gx='ir targets ratchet: x86_64 GREW its IR coverage 4644 -> 4650; raise the floor when landing.'
  gr='ir targets ratchet: riscv64 GREW its IR coverage 2663 -> 2671; raise the floor when landing.'
  fz="$g0 new-paths=0 new-rows=0 x86fix-paths=0 x86fix-rows=0"
  fsrc='src=4030 ## lib-coverage-ok: #1084 — planted: an ack the follow must keep. lib=218 '
  ftg='x86_64=4650 aarch64=2663 riscv64=2671 ## wasm-coverage-ok: #1084 — planted: an ack on a floor that does not grow. wasm=2094 '
  printf '%s\n%s\n%s\n' "$flh" "$gs" "$fz" > "$st/fg-src"
  printf '%s\n%s\n%s\n%s\n' "$flh" "$gx" "$gr" "$fz" > "$st/fg-tgt"
  printf '%s\n%s\n%s\n%s\n%s new-paths=2 new-rows=6\n' "$flh" "$gs" "$gl" "$gx" "$g0" > "$st/fg-both"
  # src only: one file, the grown key set to B, the other key and the ack kept; xbackend untouched.
  xo="$(xb_follow "$xtop" "$st/fg-src" 1957)"
  fs="$(printf '%s\n' "$xo" | sed -n 's/^xbackend-follow: commit \([0-9a-f]\{40\}\) paths+0 rows+0 floors+1$/\1/p')"
  [ -n "$fs" ] && [ "$(git diff --name-only "$xtop" "$fs")" = "$FL_SRC" ] && [ "$(git show "$fs:$FL_SRC" | tr '\n' ' ')" = "$fsrc" ] &&
    git log -1 --format=%B "$fs" | grep -qxF "  $gs" && git log -1 --format=%s "$fs" | grep -qxF 'chore(gates): baselines follow the landing of #1957'
  _ck $? "floors-follow-src-only-is-not-the-src-file-with-src-set-and-the-ack-kept($(printf '%s' "$xo" | tail -n 2 | tr '\n' ' '))"
  # targets only: two grown backends, the ack on the third kept; the src floor untouched.
  xo="$(xb_follow "$xtop" "$st/fg-tgt" 1957)"
  ft="$(printf '%s\n' "$xo" | sed -n 's/^xbackend-follow: commit \([0-9a-f]\{40\}\) paths+0 rows+0 floors+2$/\1/p')"
  [ -n "$ft" ] && [ "$(git diff --name-only "$xtop" "$ft")" = "$FL_TARGETS" ] && [ "$(git show "$ft:$FL_TARGETS" | tr '\n' ' ')" = "$ftg" ]
  _ck $? "floors-follow-targets-only-is-not-the-targets-file-with-two-backends-set-and-the-ack-kept($(printf '%s' "$xo" | tail -n 2 | tr '\n' ' '))"
  # both, with xbackend coverage: one commit, three files, every gate line quoted verbatim.
  xo="$(xb_follow "$xtop" "$st/fg-both" 1957 1960)"
  fb="$(printf '%s\n' "$xo" | sed -n 's/^xbackend-follow: commit \([0-9a-f]\{40\}\) paths+2 rows+6 floors+3$/\1/p')"
  [ -n "$fb" ] && [ "$(git diff --name-only "$xtop" "$fb" | tr '\n' ' ')" = "$FL_SRC $FL_TARGETS $XB_BASELINE " ] &&
    [ "$(git show "$fb:$FL_SRC" | tr '\n' ' ')" = "${fsrc/lib=218/lib=220}" ] &&
    [ "$(git show "$fb:$FL_TARGETS" | tr '\n' ' ')" = "${ftg/riscv64=2671/riscv64=2663}" ] &&
    [ "$(git show "$fb:$XB_BASELINE" | head -n 2 | tr '\n' ' ')" = 'paths=908 rows=2493 ' ] &&
    git log -1 --format=%B "$fb" | grep -qxF "  $gl" && git log -1 --format=%B "$fb" | grep -qxF "  $gx" &&
    git log -1 --format=%B "$fb" | grep -qxF "  $g0 new-paths=2 new-rows=6" &&
    xb_follow_commit_check "$xtop" "$fb" 2 6 "$(fl_follow_grew "$st/fg-both")" >/dev/null
  _ck $? "floors-follow-both-is-not-one-commit-of-the-three-files($(printf '%s' "$xo" | tail -n 2 | tr '\n' ' '))"
  # neither: nothing grew and no xbackend coverage, so no commit (xg-zero above is that log).
  [ "$(xb_follow "$xtop" "$st/xg-zero" 1957 | tail -n 1)" = 'xbackend-follow: none' ] && [ -z "$(fl_follow_grew "$st/xg-zero")" ]
  _ck $? floors-follow-made-a-commit-when-nothing-grew
  # The log must say what the IR stage held: no held lines, a GREW line twice, one that does not read,
  # one that did not grow, or an A that is not the gated object's floor is refused, never guessed.
  grep -v '^ir targets gate: ' "$st/fg-src" > "$st/fg-noheld"
  grep -v '^ir src ratchet: src/ and lib/' "$st/fg-src" > "$st/fg-nosrcheld"
  cat "$st/fg-src" > "$st/fg-dup"; printf '%s\n' "$gs" >> "$st/fg-dup"
  sed 's/GREW its builder coverage 4022 -> 4030/GREW its builder coverage 4022 => 4030/' "$st/fg-src" > "$st/fg-bad"
  sed 's/4022 -> 4030/4022 -> 4022/' "$st/fg-src" > "$st/fg-flat"
  sed 's/4022 -> 4030/4000 -> 4030/' "$st/fg-src" > "$st/fg-wrongA"
  for fw in noheld nosrcheld dup bad flat; do
    xb_follow "$xtop" "$st/fg-$fw" 1957 >/dev/null; [ $? = 1 ]; _ck $? "floors-follow-took-a-log-$fw"
  done
  xo="$(xb_follow "$xtop" "$st/fg-wrongA" 1957)"; [ $? = 1 ] && case "$xo" in *'src=4022 where the gate measured against 4000'*) true ;; *) false ;; esac
  _ck $? floors-follow-took-a-gate-that-measured-against-another-floor
  # The commit check: one wrong number, a floor lowered, a dropped ack, a floor file moved that did not
  # grow, a grown one left out. Each is the src-only commit with ONE thing changed.
  fo() { # file text -> a commit on xtop with FILE set to TEXT, beside what fs changed
    local i="$st/fo-idx"
    GIT_INDEX_FILE="$i" git read-tree "${3:-$fs}" && GIT_INDEX_FILE="$i" git update-index --cacheinfo \
      "100644,$(printf '%s\n' "$2" | git hash-object -w --stdin),$1" &&
      git commit-tree "$(GIT_INDEX_FILE="$i" git write-tree)" -p "$xtop" -m 'chore(gates): planted' -m body; rm -f "$i"
  }
  local fgs; fgs="$(fl_follow_grew "$st/fg-src")"
  xb_follow_commit_check "$xtop" "$fs" 0 0 "$fgs" >/dev/null; _ck $? floors-check-refused-the-exact-src-only-commit
  xb_follow_commit_check "$xtop" "$(fo "$FL_SRC" "$(git show "$fs:$FL_SRC")")" 0 0 "$fgs" >/dev/null
  _ck $? floors-check-planted-commit-builder-is-not-neutral
  xb_follow_commit_check "$xtop" "$(fo "$FL_SRC" "$(git show "$fs:$FL_SRC" | sed 's/^src=4030$/src=4031/')")" 0 0 "$fgs" >/dev/null
  [ $? = 1 ]; _ck $? floors-check-allowed-a-number-the-gate-line-does-not-hold
  xb_follow_commit_check "$xtop" "$(fo "$FL_SRC" "$(git show "$fs:$FL_SRC" | sed 's/^lib=218$/lib=200/')")" 0 0 "$fgs" >/dev/null
  [ $? = 1 ]; _ck $? floors-check-allowed-a-floor-that-goes-down
  xb_follow_commit_check "$xtop" "$(fo "$FL_SRC" "$(git show "$fs:$FL_SRC" | grep -v '^## ')")" 0 0 "$fgs" >/dev/null
  [ $? = 1 ]; _ck $? floors-check-allowed-a-dropped-coverage-ok-ack
  xb_follow_commit_check "$xtop" "$(fo "$FL_TARGETS" "$(git show "$xtop:$FL_TARGETS" | sed 's/^wasm=2094$/wasm=2100/')")" 0 0 "$fgs" >/dev/null
  [ $? = 1 ]; _ck $? floors-check-allowed-a-floor-file-the-gate-did-not-grow
  xb_follow_commit_check "$xtop" "$fs" 2 6 "$fgs" >/dev/null
  [ $? = 1 ]; _ck $? floors-check-allowed-a-commit-without-the-xbackend-move-it-owes
  xb_follow_commit_check "$xtop" "$fs" 0 0 "$(fl_follow_grew "$st/fg-tgt")" >/dev/null
  [ $? = 1 ]; _ck $? floors-check-allowed-a-commit-without-a-grown-floor-file
  # The publish rule counts grown floors: the gated object alone is refused when one grew.
  xb_follow_publish_ok 0 0 "$xtop" "$xtop" "" 1 >/dev/null; [ $? = 1 ]; _ck $? floors-publish-allowed-the-gated-object-with-a-grown-floor
  xb_follow_publish_ok 0 0 "$xtop" "$fs" "$xtop" 1 >/dev/null; _ck $? floors-publish-refused-the-floors-commit
  # The provenance walk takes the combined commit as a floors commit, and nothing more beside it.
  main_provenance_step 1 - "$(printf '%s\n' "$XB_BASELINE" "$FL_SRC" "$FL_TARGETS")" fx1 >/dev/null 2>&1
  [ $? = 5 ]; _ck $? provenance-did-not-take-a-floors-and-xbackend-follow-commit-as-a-candidate
  main_provenance_step 1 - "$(printf '%s\n' "$XB_BASELINE" "$FL_SRC" scripts/corpus.manifest)" fx2 >/dev/null 2>&1
  [ $? = 1 ]; _ck $? provenance-allowed-the-manifest-riding-a-floors-and-xbackend-commit
  ir_floors_commit_ok "$fb" >/dev/null; _ck $? provenance-floors-check-refused-the-combined-follow-commit

  # ---- 9c · the x86 legacy ceilings follow DOWN, never up (#2044). ------------------------------
  #      The ratchet's FELL notes as ir_census.sh prints them; `refused=` and the prose never move.
  local cs cc cr xs xs2 xm fx9 fxs
  cs='x86 legacy ratchet: NOTE — src FELL 1772 -> 1700; lower the ceiling when landing.'
  cc='x86 legacy ratchet: NOTE — corpus FELL 2278 -> 2270; lower the ceiling when landing.'
  cr='x86 legacy ratchet: NOTE — refused FELL 921 -> 900; lower the ceiling when landing.'
  fx9='# planted: the prose the follow must keep. src=1700 lib=962 corpus=2278 refused=921 '
  printf '%s\n%s\n%s\n' "$flh" "$cs" "$fz" > "$st/fx-src"
  printf '%s\n%s\n%s\n%s\n' "$flh" "$cs" "$cc" "$fz" > "$st/fx-two"
  printf '%s\n%s\n%s\n%s\n' "$flh" "$gs" "$cs" "$fz" > "$st/fx-mix"
  printf '%s\n%s\n%s\n' "$flh" "$cr" "$fz" > "$st/fx-refused"
  # src fell: one file, src set to B, lib/corpus/refused and the prose as they were.
  xo="$(xb_follow "$xtop" "$st/fx-src" 2044)"
  xs="$(printf '%s\n' "$xo" | sed -n 's/^xbackend-follow: commit \([0-9a-f]\{40\}\) paths+0 rows+0 floors+1$/\1/p')"
  [ -n "$xs" ] && [ "$(git diff --name-only "$xtop" "$xs")" = "$FL_X86" ] && [ "$(git show "$xs:$FL_X86" | tr '\n' ' ')" = "$fx9" ] &&
    git log -1 --format=%B "$xs" | grep -qxF "  $cs" && xb_follow_commit_check "$xtop" "$xs" 0 0 "$(fl_follow_grew "$st/fx-src")" >/dev/null
  _ck $? "ceilings-follow-src-fell-is-not-the-x86-file-with-src-lowered-and-the-rest-kept($(printf '%s' "$xo" | tail -n 2 | tr '\n' ' '))"
  # two sets fell: both lowered in the one file.
  xo="$(xb_follow "$xtop" "$st/fx-two" 2044)"
  xs2="$(printf '%s\n' "$xo" | sed -n 's/^xbackend-follow: commit \([0-9a-f]\{40\}\) paths+0 rows+0 floors+2$/\1/p')"
  [ -n "$xs2" ] && [ "$(git show "$xs2:$FL_X86" | tr '\n' ' ')" = "${fx9/corpus=2278/corpus=2270}" ]
  _ck $? "ceilings-follow-two-fallen-sets-are-not-both-lowered($(printf '%s' "$xo" | tail -n 2 | tr '\n' ' '))"
  # a floor grew and a ceiling fell: one commit, the two files.
  xo="$(xb_follow "$xtop" "$st/fx-mix" 2044)"
  xm="$(printf '%s\n' "$xo" | sed -n 's/^xbackend-follow: commit \([0-9a-f]\{40\}\) paths+0 rows+0 floors+2$/\1/p')"
  [ -n "$xm" ] && [ "$(git diff --name-only "$xtop" "$xm" | tr '\n' ' ')" = "$FL_SRC $FL_X86 " ] &&
    [ "$(git show "$xm:$FL_SRC" | tr '\n' ' ')" = "$fsrc" ] && [ "$(git show "$xm:$FL_X86" | tr '\n' ' ')" = "$fx9" ] &&
    xb_follow_commit_check "$xtop" "$xm" 0 0 "$(fl_follow_grew "$st/fx-mix")" >/dev/null
  _ck $? "ceilings-follow-with-a-grown-floor-is-not-one-commit-of-the-two-files($(printf '%s' "$xo" | tail -n 2 | tr '\n' ' '))"
  # `refused` FELL is the prose's to move: no commit.
  [ "$(xb_follow "$xtop" "$st/fx-refused" 2044 | tail -n 1)" = 'xbackend-follow: none' ] && [ -z "$(fl_follow_grew "$st/fx-refused")" ]
  _ck $? ceilings-follow-moved-refused
  # No held line, a FELL to no less, an A that is not the gated object's ceiling: refused.
  grep -v "^$FL_X86_HELD" "$st/fx-src" > "$st/fx-noheld"
  sed 's/src FELL 1772 -> 1700/src FELL 1772 -> 1772/' "$st/fx-src" > "$st/fx-flat"
  sed 's/src FELL 1772 -> 1700/src FELL 1772 -> 1800/' "$st/fx-src" > "$st/fx-up"
  sed 's/src FELL 1772 -> 1700/src FELL 1800 -> 1700/' "$st/fx-src" > "$st/fx-wrongA"
  for fw in noheld flat up wrongA; do
    xb_follow "$xtop" "$st/fx-$fw" 2044 >/dev/null; [ $? = 1 ]; _ck $? "ceilings-follow-took-a-log-$fw"
  done
  # The commit check: each is the src-fell commit with ONE thing changed.
  fxs="$(fl_follow_grew "$st/fx-src")"
  xb_follow_commit_check "$xtop" "$(fo "$FL_X86" "$(git show "$xs:$FL_X86" | sed 's/^src=1700$/src=1701/')" "$xs")" 0 0 "$fxs" >/dev/null
  [ $? = 1 ]; _ck $? ceilings-check-allowed-a-number-the-gate-line-does-not-hold
  xb_follow_commit_check "$xtop" "$(fo "$FL_X86" "$(git show "$xs:$FL_X86" | sed 's/^lib=962$/lib=990/')" "$xs")" 0 0 "$fxs" >/dev/null
  [ $? = 1 ]; _ck $? ceilings-check-allowed-a-ceiling-that-goes-up
  xb_follow_commit_check "$xtop" "$(fo "$FL_X86" "$(git show "$xs:$FL_X86" | sed 's/^refused=921$/refused=900/')" "$xs")" 0 0 "$fxs" >/dev/null
  [ $? = 1 ]; _ck $? ceilings-check-allowed-refused-to-move
  xb_follow_commit_check "$xtop" "$(fo "$FL_X86" "$(git show "$xs:$FL_X86" | grep -v '^# ')" "$xs")" 0 0 "$fxs" >/dev/null
  [ $? = 1 ]; _ck $? ceilings-check-allowed-the-prose-to-move
  # Provenance: a ceilings commit is a follow candidate; its file check takes a fall, refuses a raise.
  main_provenance_step 1 - "$FL_X86" fx3 >/dev/null 2>&1
  [ $? = 5 ]; _ck $? provenance-did-not-take-a-ceilings-follow-commit-as-a-candidate
  ir_floors_commit_ok "$xs" >/dev/null; _ck $? provenance-ceilings-check-refused-the-follow-commit
  ir_floors_commit_ok "$(fo "$FL_X86" "$(git show "$xtop:$FL_X86" | sed 's/^corpus=2278$/corpus=2300/')" "$xtop")" >/dev/null
  [ $? = 1 ]; _ck $? provenance-ceilings-check-allowed-a-raised-ceiling
  ir_floors_commit_ok "$(fo "$FL_X86" "$(git show "$xtop:$FL_X86" | sed 's/^refused=921$/refused=922/')" "$xtop")" >/dev/null
  [ $? = 1 ]; _ck $? provenance-ceilings-check-allowed-refused-to-move
  # ---- 9d · the follow rides in the next merge (#2074). ----------------------------------------
  #      xtop is the landed object; fp2 a member composed onto it; fm0 their plain merge. fg-src grew
  #      src 4022 -> 4030 with a zero xbackend move, so the follow is the floor alone.
  local fi="$st/fm-idx" fp2 fp2f fm0 fm0f fmc fmo fm
  fmt() { # base file text [parent1 parent2] -> BASE's tree with FILE set to TEXT, BASE's message, two parents
    GIT_INDEX_FILE="$fi" git read-tree "$1" && GIT_INDEX_FILE="$fi" git update-index --cacheinfo \
      "100644,$(printf '%s\n' "$3" | git hash-object -w --stdin),$2" &&
      git log -1 --format=%B "$1" | git commit-tree "$(GIT_INDEX_FILE="$fi" git write-tree)" -p "${4:-$xtop}" -p "${5:-$fp2}"
    rm -f "$fi"
  }
  fp2="$(GIT_INDEX_FILE="$fi" git read-tree "$xtop" && GIT_INDEX_FILE="$fi" git update-index --cacheinfo \
      "100644,$(printf 'member\n' | git hash-object -w --stdin),other" &&
      git commit-tree "$(GIT_INDEX_FILE="$fi" git write-tree)" -p "$xtop" -m 'feat: planted member' -m body)"; rm -f "$fi"
  fm0="$(git commit-tree "$fp2^{tree}" -p "$xtop" -p "$fp2" -m 'merge #9: planted' -m 'Refs #2074')"
  fp2f="$(fmt "$fp2" "$FL_SRC" "$(git show "$xtop:$FL_SRC"; echo '## src-coverage-ok: #1 — planted')" "$fp2" "$fp2")"
  fp2f="$(git commit-tree "$fp2f^{tree}" -p "$xtop" -m 'feat: planted member moving a floor' -m body)"
  fm0f="$(git commit-tree "$fp2f^{tree}" -p "$xtop" -p "$fp2f" -m 'merge #9: planted' -m 'Refs #2074')"
  fmo="$(fm_follow_merge "$fm0" "$st/fg-src" "$xtop" 9)"
  fmc="$(printf '%s\n' "$fmo" | sed -n 's/^follow-merge: commit \([0-9a-f]\{40\}\) paths+0 rows+0 floors+1$/\1/p')"
  [ -n "$fmc" ] && follow_merge_ok "$fmc" >/dev/null &&
    [ "$(git rev-parse "$fmc^1") $(git rev-parse "$fmc^2")" = "$xtop $fp2" ] &&
    git show "$fmc:$FL_SRC" | grep -qx 'src=4030' && git show "$fmc:$FL_SRC" | grep -q '^## lib-coverage-ok' &&
    [ "$(git rev-parse "$fmc:other")" = "$(git rev-parse "$fp2:other")" ] &&
    git log -1 --format=%B "$fmc" | grep -q "^$FM_SECTION $xtop " &&
    git log -1 --format=%B "$fmc" | grep -qxF "  $gs" && git log -1 --format=%B "$fmc" | head -n 1 | grep -qx 'merge #9: planted'
  _ck $? "follow-merge-did-not-carry-the-pending-follow($fmo)"
  follow_merge_ok "$fm0" >/dev/null; [ $? = 3 ]; _ck $? follow-merge-check-did-not-pass-a-merge-with-no-section
  fm="$(fmt "$fmc" "$FL_SRC" "$(git show "$fmc:$FL_SRC" | sed 's/^src=4030$/src=4031/')")"
  follow_merge_ok "$fm" >/dev/null; [ $? = 1 ]; _ck $? follow-merge-check-took-a-floor-one-unit-off-the-quoted-line
  fm="$(fmt "$fmc" "$FL_TARGETS" "$(git show "$xtop:$FL_TARGETS" | sed 's/^wasm=2094$/wasm=2095/')")"
  follow_merge_ok "$fm" >/dev/null; [ $? = 1 ]; _ck $? follow-merge-check-took-a-baseline-the-follow-does-not-move
  fm="$(git log -1 --format=%B "$fmc" | sed "s/^$FM_SECTION $xtop/$FM_SECTION $fp2/" | git commit-tree "$fmc^{tree}" -p "$xtop" -p "$fp2")"
  follow_merge_ok "$fm" >/dev/null; [ $? = 1 ]; _ck $? follow-merge-check-took-a-follow-of-another-object-than-the-first-parent
  fm="$(git log -1 --format=%B "$fmc" | sed "s/src\\/ GREW its builder coverage 4022 -> 4030/src\\/ GREW its builder coverage 4022 -> 4031/" |
        git commit-tree "$fmc^{tree}" -p "$xtop" -p "$fp2")"
  follow_merge_ok "$fm" >/dev/null; [ $? = 1 ]; _ck $? follow-merge-check-took-a-quoted-line-the-tree-does-not-hold
  # #2164: a member that changed the floor file the follow moves (an ack of its own) composes: the
  # member's file, the follow's src on it, and no composed line, as the member moved no number.
  fmo="$(fm_follow_merge "$fm0f" "$st/fg-src" "$xtop" 9)"
  fm="$(printf '%s\n' "$fmo" | sed -n 's/^follow-merge: commit \([0-9a-f]\{40\}\) paths+0 rows+0 floors+1$/\1/p')"
  [ -n "$fm" ] && follow_merge_ok "$fm" >/dev/null && git show "$fm:$FL_SRC" | grep -qx 'src=4030' &&
    git show "$fm:$FL_SRC" | grep -qx '## src-coverage-ok: #1 — planted' && ! git log -1 --format=%B "$fm" | grep -q "^$FM_COMPOSED"
  _ck $? "follow-merge-did-not-compose-on-a-member-that-changed-the-floor-file($fmo)"
  # #2143: a member moving a DISJOINT baseline (the x86-legacy ceiling) carries the src floor follow beside
  # it; the merge holds both, and no follow is left to a first-parent commit of its own.
  local fp2x fm0x fmxc mvc
  fp2x="$(fmt "$fp2" "$FL_X86" "$(git show "$xtop:$FL_X86" | sed 's/^corpus=2278$/corpus=2279/')" "$fp2" "$fp2")"
  fp2x="$(git commit-tree "$fp2x^{tree}" -p "$xtop" -m 'feat: planted member moving a ceiling' -m body)"
  fm0x="$(git commit-tree "$fp2x^{tree}" -p "$xtop" -p "$fp2x" -m 'merge #9: planted' -m 'Refs #2143')"
  fmo="$(fm_follow_merge "$fm0x" "$st/fg-src" "$xtop" 9)"
  fmxc="$(printf '%s\n' "$fmo" | sed -n 's/^follow-merge: commit \([0-9a-f]\{40\}\) paths+0 rows+0 floors+1$/\1/p')"
  [ -n "$fmxc" ] && follow_merge_ok "$fmxc" >/dev/null &&
    [ "$(git rev-parse "$fmxc^1") $(git rev-parse "$fmxc^2")" = "$xtop $fp2x" ] &&
    git show "$fmxc:$FL_SRC" | grep -qx 'src=4030' && git show "$fmxc:$FL_X86" | grep -qx 'corpus=2279' &&
    [ "$(git rev-parse "$fmxc:$FL_X86")" = "$(git rev-parse "$fp2x:$FL_X86")" ] &&
    git log -1 --format=%B "$fmxc" | grep -q "^$FM_SECTION $xtop " && git log -1 --format=%B "$fmxc" | grep -qxF "  $gs" &&
    [ -z "$(git rev-list --first-parent "$xtop..$fmxc" | while read -r c; do git log -1 --format=%s "$c"; done | grep '^chore(gates): baselines follow')" ]
  _ck $? "follow-merge-did-not-carry-the-follow-beside-a-member-moving-a-disjoint-ceiling($fmo)"
  fm="$(fmt "$fmxc" "$FL_X86" "$(git show "$xtop:$FL_X86")" "$xtop" "$fp2x")"
  follow_merge_ok "$fm" 2>&1 | grep -q "is not the member's"; _ck $? follow-merge-check-took-a-merge-that-dropped-the-member-ceiling
  fm="$(fmt "$fmxc" "$FL_SRC" "$(git show "$xtop:$FL_SRC")" "$xtop" "$fp2x")"
  follow_merge_ok "$fm" >/dev/null; [ $? = 1 ]; _ck $? follow-merge-check-took-a-merge-that-dropped-the-follow-floor
  fm="$(fmt "$fm0f" "$FL_SRC" "$(git show "$fmxc:$FL_SRC")" "$xtop" "$fp2f")"
  fm="$(git log -1 --format=%B "$fmxc" | git commit-tree "$fm^{tree}" -p "$xtop" -p "$fp2f")"
  follow_merge_ok "$fm" 2>&1 | grep -q "composed on each line it moves"; _ck $? follow-merge-check-took-a-merge-that-dropped-the-member-change-to-a-followed-file
  # #2164: the member moves the same line (src 4022 -> 4025) the follow moves (4022 -> 4030): one merge
  # carries both, src = 4025 - 4022 + 4030 = 4033, the message says so, and no follow commit is made.
  local fp2s fm0s fmsc fmsm cl
  fp2s="$(fmt "$fp2" "$FL_SRC" "$(git show "$xtop:$FL_SRC" | sed 's/^src=4022$/src=4025/')" "$fp2" "$fp2")"
  fp2s="$(git commit-tree "$fp2s^{tree}" -p "$xtop" -m 'feat: planted member moving the src floor' -m body)"
  fm0s="$(git commit-tree "$fp2s^{tree}" -p "$xtop" -p "$fp2s" -m 'merge #9: planted' -m 'Refs #2164')"
  cl="$FM_COMPOSED $FL_SRC src: the member moves 4022 -> 4025 and the follow 4022 -> 4030, so 4033 (#2164)"
  fmo="$(fm_follow_merge "$fm0s" "$st/fg-src" "$xtop" 9)"
  fmsc="$(printf '%s\n' "$fmo" | sed -n 's/^follow-merge: commit \([0-9a-f]\{40\}\) paths+0 rows+0 floors+1$/\1/p')"
  [ -n "$fmsc" ] && follow_merge_ok "$fmsc" >/dev/null && [ "$(git rev-parse "$fmsc^1") $(git rev-parse "$fmsc^2")" = "$xtop $fp2s" ] &&
    [ "$(git show "$fmsc:$FL_SRC" | tr '\n' ' ')" = "${fsrc/src=4030/src=4033}" ] && git log -1 --format=%B "$fmsc" | grep -qxF "$cl" &&
    git log -1 --format=%B "$fmsc" | grep -qxF "  $gs" && [ "$(git rev-list --first-parent "$xtop..$fmsc" | wc -l | tr -d ' ')" = 1 ]
  _ck $? "follow-merge-did-not-compose-a-member-moving-the-same-floor-line($fmo)"
  for fw in 4030 4025 4034; do   # the follow alone, the member alone, one unit off: each refused
    fm="$(fmt "$fmsc" "$FL_SRC" "$(git show "$fmsc:$FL_SRC" | sed "s/^src=4033\$/src=$fw/")" "$xtop" "$fp2s")"
    fm="$(git log -1 --format=%B "$fmsc" | git commit-tree "$fm^{tree}" -p "$xtop" -p "$fp2s")"
    follow_merge_ok "$fm" 2>&1 | grep -q "composed on each line it moves"; _ck $? "follow-merge-check-took-a-wrong-composition-src=$fw"
  done
  fm="$(git log -1 --format=%B "$fmsc" | grep -v "^$FM_COMPOSED" | git commit-tree "$fmsc^{tree}" -p "$xtop" -p "$fp2s")"
  follow_merge_ok "$fm" 2>&1 | grep -q "lines of .* are not the member's moves"; _ck $? follow-merge-check-took-a-composed-line-the-message-does-not-say
  fm="$(git log -1 --format=%B "$fmsc" | sed 's/so 4033 (#2164)$/so 4034 (#2164)/' | git commit-tree "$fmsc^{tree}" -p "$xtop" -p "$fp2s")"
  follow_merge_ok "$fm" >/dev/null; [ $? = 1 ]; _ck $? follow-merge-check-took-a-composed-line-with-a-wrong-number
  # A line that is not a plain number does not compose: refused, nothing made.
  fmsm="$(fmt "$fp2" "$FL_SRC" "$(git show "$xtop:$FL_SRC" | sed 's/^src=4022$/src=4025 + 1/')" "$fp2" "$fp2")"
  fmsm="$(git commit-tree "$fmsm^{tree}" -p "$xtop" -m 'feat: planted member, a src line that is no number' -m body)"
  fmsm="$(git commit-tree "$fmsm^{tree}" -p "$xtop" -p "$fmsm" -m 'merge #9: planted' -m body)"
  fmo="$(fm_follow_merge "$fmsm" "$st/fg-src" "$xtop" 9)"; [ $? = 1 ] && case "$fmo" in *'is not a plain number'*) true ;; *) false ;; esac
  _ck $? "follow-merge-composed-a-line-that-is-not-a-plain-number($fmo)"
  # A ceiling composes the same way, downwards: member src 1772 -> 1760, follow 1772 -> 1700, so 1688.
  fmsm="$(fmt "$fp2" "$FL_X86" "$(git show "$xtop:$FL_X86" | sed 's/^src=1772$/src=1760/')" "$fp2" "$fp2")"
  fmsm="$(git commit-tree "$fmsm^{tree}" -p "$xtop" -m 'feat: planted member lowering the src ceiling' -m body)"
  fmsm="$(git commit-tree "$fmsm^{tree}" -p "$xtop" -p "$fmsm" -m 'merge #9: planted' -m body)"
  fmo="$(fm_follow_merge "$fmsm" "$st/fx-src" "$xtop" 9)"
  fm="$(printf '%s\n' "$fmo" | sed -n 's/^follow-merge: commit \([0-9a-f]\{40\}\) paths+0 rows+0 floors+1$/\1/p')"
  [ -n "$fm" ] && follow_merge_ok "$fm" >/dev/null && [ "$(git show "$fm:$FL_X86" | tr '\n' ' ')" = "${fx9/src=1700/src=1688}" ] &&
    git log -1 --format=%B "$fm" | grep -qxF "$FM_COMPOSED $FL_X86 src: the member moves 1772 -> 1760 and the follow 1772 -> 1700, so 1688 (#2164)"
  _ck $? "follow-merge-did-not-compose-a-member-lowering-the-same-ceiling($fmo)"
  # The xbackend line: the member's paths 906 -> 907, the follow's +2, so 909; rows only the follow's.
  fmsm="$(fmt "$fp2" "$XB_BASELINE" "$(git show "$xtop:$XB_BASELINE" | sed 's/^paths=906$/paths=907/')" "$fp2" "$fp2")"
  fmsm="$(git commit-tree "$fmsm^{tree}" -p "$xtop" -m 'feat: planted member moving the xbackend line' -m body)"
  fmsm="$(git commit-tree "$fmsm^{tree}" -p "$xtop" -p "$fmsm" -m 'merge #9: planted' -m body)"
  fmo="$(fm_follow_merge "$fmsm" "$st/fg-both" "$xtop" 9)"
  fm="$(printf '%s\n' "$fmo" | sed -n 's/^follow-merge: commit \([0-9a-f]\{40\}\) paths+2 rows+6 floors+3$/\1/p')"
  [ -n "$fm" ] && follow_merge_ok "$fm" >/dev/null && [ "$(git show "$fm:$XB_BASELINE" | head -n 2 | tr '\n' ' ')" = 'paths=909 rows=2493 ' ] &&
    [ "$(git log -1 --format=%B "$fm" | grep -c "^$FM_COMPOSED")" = 1 ] &&
    git log -1 --format=%B "$fm" | grep -qxF "$FM_COMPOSED $XB_BASELINE paths: the member moves 906 -> 907 and the follow 906 -> 908, so 909 (#2164)"
  _ck $? "follow-merge-did-not-compose-a-member-moving-the-xbackend-line($fmo)"
  mvc="$(fmt "$xtop" "$FL_X86" "$(git show "$xtop:$FL_X86" | sed 's/^corpus=2278$/corpus=2277/')")"
  mvc="$(git commit-tree "$mvc^{tree}" -p "$xtop" -m 'chore: planted later ceiling' -m body)"
  fm="$(git log -1 --format=%B "$fmxc" | git commit-tree "$fmxc^{tree}" -p "$mvc" -p "$fp2x")"
  follow_merge_ok "$fm" 2>&1 | grep -q "and so does its first parent"; _ck $? follow-merge-check-took-a-ceiling-both-sides-moved
  # #2074: main moved past the gated object. mv1 is a later landing on xtop that moves no baseline; fp3
  # a member on it; fmv their plain merge. The follow rides in fmv, never a commit of its own.
  local mv1 fp3 fmv fmvc mvs fmvs mvx fmvx
  mv1="$(fmt "$xtop" other 'moved')"; mv1="$(git commit-tree "$mv1^{tree}" -p "$xtop" -m 'merge #8: planted later' -m body)"
  fp3="$(fmt "$mv1" other 'member3')"; fp3="$(git commit-tree "$fp3^{tree}" -p "$mv1" -m 'feat: planted member 3' -m body)"
  fmv="$(git commit-tree "$fp3^{tree}" -p "$mv1" -p "$fp3" -m 'merge #10: planted' -m 'Refs #2074')"
  fmo="$(fm_follow_merge "$fmv" "$st/fg-src" "$xtop" 9)"
  fmvc="$(printf '%s\n' "$fmo" | sed -n 's/^follow-merge: commit \([0-9a-f]\{40\}\) paths+0 rows+0 floors+1$/\1/p')"
  [ -n "$fmvc" ] && follow_merge_ok "$fmvc" >/dev/null &&
    [ "$(git rev-parse "$fmvc^1") $(git rev-parse "$fmvc^2")" = "$mv1 $fp3" ] && git show "$fmvc:$FL_SRC" | grep -qx 'src=4030' &&
    [ "$(git rev-parse "$fmvc:other")" = "$(git rev-parse "$fp3:other")" ] &&
    git log -1 --format=%B "$fmvc" | grep -q "^$FM_SECTION $xtop " &&
    [ -z "$(git rev-list --first-parent "$xtop..$fmvc" | while read -r c; do git log -1 --format=%s "$c"; done | grep '^chore(gates): baselines follow')" ]
  _ck $? "follow-merge-did-not-carry-the-follow-on-a-moved-main-or-left-a-standalone-follow($fmo)"
  fm="$(fmt "$fmvc" "$FL_SRC" "$(git show "$fmvc:$FL_SRC" | sed 's/^src=4030$/src=4031/')" "$mv1" "$fp3")"
  follow_merge_ok "$fm" >/dev/null; [ $? = 1 ]; _ck $? follow-merge-check-took-a-floor-one-unit-off-on-a-moved-main
  # A later commit already set src: the line is that commit's, so nothing is left to move.
  mvs="$(fmt "$mv1" "$FL_SRC" "$(git show "$fs:$FL_SRC")")"; mvs="$(git commit-tree "$mvs^{tree}" -p "$xtop" -m 'chore: planted later floor' -m body)"
  fmvs="$(git commit-tree "$mvs^{tree}" -p "$mvs" -p "$fp2" -m 'merge #10: planted' -m body)"
  [ -z "$(fm_lines_on "$xtop" "$mvs" "$st/fg-src" | fl_rows_of)" ] && [ "$(fm_follow_merge "$fmvs" "$st/fg-src" "$xtop" 9)" = 'follow-merge: none' ]
  _ck $? follow-merge-applied-a-floor-line-a-later-commit-already-moved
  # A later commit changed the xbackend line: the relative move is handed over, never guessed.
  mvx="$(fmt "$xtop" "$XB_BASELINE" "$(git show "$xtop:$XB_BASELINE" | sed 's/^paths=906$/paths=907/')")"
  mvx="$(git commit-tree "$mvx^{tree}" -p "$xtop" -m 'chore: planted later xbackend' -m body)"
  fmvx="$(git commit-tree "$mvx^{tree}" -p "$mvx" -p "$fp2" -m 'merge #10: planted' -m body)"
  fm_lines_on "$xtop" "$mvx" "$st/fg-both" >/dev/null; [ $? = 2 ] &&
    { fm_follow_merge "$fmvx" "$st/fg-both" "$xtop" 9 >/dev/null; [ $? = 1 ]; }
  _ck $? follow-merge-placed-a-relative-xbackend-move-on-a-changed-line
  fm="$(fmt "$fmvx" "$XB_BASELINE" "$(git show "$mvx:$XB_BASELINE" | sed 's/^paths=907$/paths=909/;s/^rows=2487$/rows=2493/')" "$mvx" "$fp2")"
  fm="$( { git log -1 --format=%B "$fm"; printf '\n%s %s (planted)\n' "$FM_SECTION" "$xtop"; fm_quote_lines "$st/fg-both" | sed 's/^/  /'; } |
         git commit-tree "$fm^{tree}" -p "$mvx" -p "$fp2")"
  follow_merge_ok "$fm" >/dev/null; [ $? = 1 ]; _ck $? follow-merge-check-took-an-xbackend-move-on-a-changed-line
  # Not contained: a merge on xtop cannot carry the follow of fp2, which xtop does not contain.
  fm_follow_merge "$fm0" "$st/fg-src" "$fp2" 9 >/dev/null; [ $? = 1 ]; _ck $? follow-merge-applied-a-follow-its-first-parent-does-not-contain
  # The deferral: the record holds exactly the numbers of the commit xb_follow built; a wrong delta is refused.
  land_defer_follow "$st/df" "$xtop" "$fb" "$st/fg-both" 7 8 >/dev/null && [ "$(cat "$st/df/gated")" = "$xtop" ] &&
    [ "$(cat "$st/df/prs")" = '7 8' ] && cmp -s "$st/df/lines" "$st/fg-both"
  _ck $? defer-follow-refused-the-lines-of-its-own-follow-commit
  sed 's/4022 -> 4030/4022 -> 4031/' "$st/fg-src" > "$st/fg-src-off"
  rm -rf "$st/df"; land_defer_follow "$st/df" "$xtop" "$fs" "$st/fg-src-off" 7 >/dev/null; [ $? = 1 ] && [ ! -e "$st/df/gated" ]
  _ck $? defer-follow-recorded-a-delta-one-unit-off-its-follow-commit
  land_defer_follow "$st/df" "$xtop" "$fs" "$st/fg-both" 7 >/dev/null; [ $? = 1 ] && [ ! -e "$st/df/gated" ]
  _ck $? defer-follow-recorded-lines-that-move-more-than-its-follow-commit
  rm -rf "$st/df"
  [ "$(fm_follow_merge "$fm0" "$st/xg-zero" "$xtop" 9)" = 'follow-merge: none' ]; _ck $? follow-merge-made-a-commit-for-nothing-grown
  # #2079: the xbackend move rides in the merge too, by new + x86fix, the floors beside it.
  fmo="$(fm_follow_merge "$fm0" "$st/fg-both" "$xtop" 9)"
  fm="$(printf '%s\n' "$fmo" | sed -n 's/^follow-merge: commit \([0-9a-f]\{40\}\) paths+2 rows+6 floors+3$/\1/p')"
  [ -n "$fm" ] && follow_merge_ok "$fm" >/dev/null && [ "$(git show "$fm:$XB_BASELINE" | head -n 2 | tr '\n' ' ')" = 'paths=908 rows=2493 ' ] &&
    [ "$(git show "$fm:$FL_SRC" | tr '\n' ' ')" = "${fsrc/lib=218/lib=220}" ] && [ "$(git rev-parse "$fm:other")" = "$(git rev-parse "$fp2:other")" ]
  _ck $? "follow-merge-did-not-carry-an-xbackend-move-with-the-floors($fmo)"
  fm="$(fmt "$fm" "$XB_BASELINE" "$(git show "$fm:$XB_BASELINE" | sed 's/^paths=908$/paths=909/')")"
  follow_merge_ok "$fm" >/dev/null; [ $? = 1 ]; _ck $? follow-merge-check-took-an-xbackend-baseline-one-path-off
  fmo="$(fm_follow_merge "$fm0" "$st/xg-fix" "$xtop" 9)"
  fm="$(printf '%s\n' "$fmo" | sed -n 's/^follow-merge: commit \([0-9a-f]\{40\}\) paths+3 rows+9 floors+0$/\1/p')"
  [ -n "$fm" ] && follow_merge_ok "$fm" >/dev/null && [ "$(git show "$fm:$XB_BASELINE" | head -n 2 | tr '\n' ' ')" = 'paths=909 rows=2496 ' ] &&
    git log -1 --format=%B "$fm" | grep -qxF "  xbackend x86fix: $xfr wasm run/134 #1201 $xfd"
  _ck $? "follow-merge-did-not-carry-an-x86fix-move-with-its-named-rows($fmo)"
  unset -f fmt
  # #2079 review (finding 4): a hand landing refuses while the queue holds a pending follow, found in
  # any worktree of this repository or where ALATYR_QUEUE_PENDING_DIR says.
  mkdir -p "$st/pq"; ALATYR_QUEUE_PENDING_DIR="$st/pq" land_pending_follow_check >/dev/null
  _ck $? hand-landing-refused-with-no-follow-pending
  echo "$xtop" > "$st/pq/gated"; ALATYR_QUEUE_PENDING_DIR="$st/pq" land_pending_follow_check >/dev/null; [ $? = 1 ]
  _ck $? hand-landing-went-ahead-while-a-follow-is-pending
  ALATYR_QUEUE_PENDING_DIR="$st/pq" ALATYR_LAND_CARRY_FOLLOW="$st/pq/." land_pending_follow_check >/dev/null
  _ck $? hand-landing-refused-the-follow-it-carries-itself
  git worktree add -q --detach "$st/wq" HEAD 2>/dev/null && mkdir -p "$st/wq/target/queue/pending-follow" &&
    echo "$xtop" > "$st/wq/target/queue/pending-follow/gated" &&
    { ALATYR_QUEUE_PENDING_DIR="" land_pending_follow_check >/dev/null; [ $? = 1 ]; }
  _ck $? hand-landing-did-not-find-the-queue-worktrees-pending-follow
  rm -rf "$st/wq" "$st/pq"; git worktree prune
  # #2149: the oracle follow, on a planted merge M whose PR declares a one-pair delta A -> B. Each
  # planted defect is one the runner route must refuse: a manifest from another object, the base's own
  # manifest, a merge with no prediction, a gate log that is not one GREEN verdict on M with the
  # declared-delta match, and an oracle commit that is not the one file on M, byte for byte, unsigned.
  local oe='e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855' ob of ofn om omn oo o ox ol
  local orow='test/accept_call_arg_conform_wide.al'
  {
    printf '# Alatyr per-file corpus manifest; generated by scripts/corpus_manifest.sh\n# planted (#2149)\n'
    printf 'format=alatyr-corpus-manifest-v2\nsource_glob=test/*.al\nscope=planted\nsource_count=1\n'
    printf 'backend_order=x86_64,aarch64,riscv64,wasm\nexcluded_pairs=0\nrow_count=3\n'
    printf 'columns=backend<TAB>path<TAB>phase<TAB>exit<TAB>stdout_sha256<TAB>stderr_sha256\n'
    printf 'x86_64\t%s\trun\t8\t%s\t%s\naarch64\t%s\tassemble\t1\t%s\t%s\nriscv64\t%s\tassemble\t1\t%s\t%s\n' \
      "$orow" "$oe" "$oe" "$orow" "$oe" "$oe" "$orow" "$oe" "$oe"
  } > "$st/om-A"
  awk -F'\t' 'BEGIN{OFS="\t"} $1=="aarch64"{$4=99}1' "$st/om-A" > "$st/om-B"
  awk -F'\t' 'BEGIN{OFS="\t"} $1=="x86_64"{$4=77}1' "$st/om-A" > "$st/om-C"
  bash "$ROOT/scripts/corpus_manifest.sh" --emit-expected "$st/om-A" "$st/om-B" > "$st/om-D" 2>/dev/null
  oft() { # base path file -> a commit on BASE with PATH holding FILE's bytes
    local i="$st/oft-idx" b; rm -f "$i"
    b="$(git hash-object -w "$3")" && GIT_INDEX_FILE="$i" git read-tree "$1" &&
      GIT_INDEX_FILE="$i" git update-index --add --cacheinfo "100644,$b,$2" &&
      git commit-tree "$(GIT_INDEX_FILE="$i" git write-tree)" -p "$1" -m 'test: planted' -m body; rm -f "$i"
  }
  ob="$(oft "$xtop" scripts/corpus.manifest "$st/om-A")" && of="$(oft "$ob" "$DELTA_REL" "$st/om-D")" &&
    ofn="$(oft "$ob" other "$st/om-C")" &&
    om="$(git commit-tree "$of^{tree}" -p "$ob" -p "$of" -m 'merge #9: planted' -m body -m 'Closes #2149')" &&
    omn="$(git commit-tree "$ofn^{tree}" -p "$ob" -p "$ofn" -m 'merge #9: planted' -m body -m 'Closes #2149')" ||
    { cd "$here"; echo "land self-test: cannot build the oracle-follow fixture" >&2; return 1; }
  oo="$(oracle_follow_make "$om" "$st/om-B" 9)"
  o="$(printf '%s\n' "$oo" | sed -n 's/^oracle-follow: commit \([0-9a-f]\{40\}\)$/\1/p')"
  [ -n "$o" ] && [ "$(git rev-list --parents -n 1 "$o")" = "$o $om" ] &&
    [ "$(git rev-parse "$o:scripts/corpus.manifest")" = "$(git hash-object "$st/om-B")" ] &&
    [ "$(git log -1 --format=%s "$o")" = 'chore(oracle): record the corpus transitions #9 predicted' ] &&
    git log -1 --format=%B "$o" | grep -qx 'Refs #2149'
  _ck $? "oracle-follow-did-not-commit-the-manifest-that-realises-the-delta($oo)"
  oracle_follow_make "$om" "$st/om-C" 9 >/dev/null; [ $? = 4 ]; _ck $? oracle-follow-took-a-manifest-from-another-object
  oracle_follow_make "$om" "$st/om-A" 9 >/dev/null; [ $? = 4 ]; _ck $? oracle-follow-took-the-base-manifest-as-the-predicted-one
  oracle_follow_make "$omn" "$st/om-B" 9 >/dev/null; [ $? = 1 ]; _ck $? oracle-follow-committed-an-oracle-for-a-merge-with-no-delta
  oracle_follow_make "$om" "$st/om-none" 9 >/dev/null; [ $? = 1 ]; _ck $? oracle-follow-went-ahead-with-no-manifest
  ol="$st/om-log"
  printf 'gate object: %s  base: %s\nstuff\ncorpus manifest: match by the declared delta (1 pair)\n*** FULL GATE: GREEN (sweeps RAN) ***\ngate object: %s  base: %s\n' \
    "$om" "$ob" "$om" "$ob" > "$ol"
  oracle_follow_gate_ok "$om" "$ol" >/dev/null; _ck $? oracle-follow-refused-a-green-gate-log-of-the-merge
  sed 's/GREEN (sweeps RAN)/RED (1 FAILURE)/' "$ol" > "$ol-red"
  oracle_follow_gate_ok "$om" "$ol-red" >/dev/null; [ $? = 1 ]; _ck $? oracle-follow-took-a-red-gate
  { cat "$ol"; printf 'gate object: %s  base: %s\n' "$of" "$ob"; } > "$ol-other"
  oracle_follow_gate_ok "$om" "$ol-other" >/dev/null; [ $? = 1 ]; _ck $? oracle-follow-took-a-gate-log-naming-another-object
  grep -v '^corpus manifest:' "$ol" > "$ol-nod"
  oracle_follow_gate_ok "$om" "$ol-nod" >/dev/null; [ $? = 1 ]; _ck $? oracle-follow-took-a-gate-whose-corpus-stage-did-not-match-the-delta
  { cat "$ol"; printf '*** FULL GATE: GREEN (sweeps RAN) ***\n'; } > "$ol-two"
  oracle_follow_gate_ok "$om" "$ol-two" >/dev/null; [ $? = 1 ]; _ck $? oracle-follow-took-a-gate-log-with-two-verdicts
  ox="$(git commit-tree "$o^{tree}" -p "$ob" -F <(git log -1 --format=%B "$o"))"
  oracle_follow_commit_ok "$om" "$ox" "$st/om-B" >/dev/null; [ $? = 1 ]; _ck $? oracle-commit-check-took-a-commit-on-another-parent
  ox="$(oft "$o" other "$st/om-B")"
  oracle_follow_commit_ok "$om" "$(git commit-tree "$ox^{tree}" -p "$om" -m 'chore(oracle): x' -m body)" "$st/om-B" >/dev/null; [ $? = 1 ]
  _ck $? oracle-commit-check-took-a-commit-changing-a-second-file
  oracle_follow_commit_ok "$om" "$(oft "$om" scripts/corpus.manifest "$st/om-C")" "$st/om-B" >/dev/null; [ $? = 1 ]
  _ck $? oracle-commit-check-took-a-manifest-other-than-the-artifact
  oracle_follow_commit_ok "$om" "$(git commit-tree "$o^{tree}" -p "$om" -m 'chore(oracle): x' -m body -m 'Co-Authored-By: X <x@y>')" "$st/om-B" >/dev/null
  [ $? = 1 ]; _ck $? oracle-commit-check-took-an-attribution-trailer
  unset -f oft
  printf 'paths=x\nrows=1\n' > "$XB_BASELINE" && git commit -q -am 'chore: bad' -m 'body' &&
    { xb_follow HEAD "$st/xg-cov" 1 >/dev/null; [ $? = 1 ]; }; _ck $? xb-follow-moved-a-malformed-baseline
  cd "$here"; unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
  # The publish rule: a green gate with coverage, pushed without the baseline commit, is refused.
  xb_follow_publish_ok 2 6 "$xtop" "$xtop" "" >/dev/null; [ $? = 1 ]; _ck $? xb-follow-publish-allowed-the-gated-object-without-the-baseline-commit
  xb_follow_publish_ok 2 6 "$xtop" "$xc" "$xtop" >/dev/null; _ck $? xb-follow-publish-refused-the-baseline-commit
  xb_follow_publish_ok 2 6 "$xtop" "$xc" "$xo" >/dev/null; [ $? = 1 ]; _ck $? xb-follow-publish-allowed-a-commit-on-another-parent
  xb_follow_publish_ok 0 0 "$xtop" "$xtop" "" >/dev/null; _ck $? xb-follow-publish-refused-a-zero-coverage-gated-object
  xb_follow_publish_ok 0 0 "$xtop" "$xc" "$xtop" >/dev/null; [ $? = 1 ]; _ck $? xb-follow-publish-allowed-a-commit-for-zero-coverage

  printf '%s' "$bad" > "$st/bad"; printf '%s' "$k" > "$st/checks"; : > "$st/complete"
  if [ -n "$bad" ]; then echo "*** land self-test: FAILED —$bad ***" >&2; return 1; fi
  if [ "$k" -ne "$LAND_SELFTEST_EXPECTED" ]; then
    echo "*** land self-test: ran $k checks, expected exactly $LAND_SELFTEST_EXPECTED — a self-test" >&2
    echo "    that reports fewer checks than it owes is a failure, not a shortcut to green, and more" >&2
    echo "    means the count was not updated (or a merge kept a stale one) ***" >&2
    return 1
  fi
  echo "ok   land PR-shape self-test: $k checks — the oracle-mixing, seed-binary, seed/VERSION"
  echo "     append-only, one-file-oracle-commit, predicted-delta base, oracle-commit path-set and"
  echo "     main-provenance refusals and the push-capability probe, each in both directions, the"
  echo "     predicted-delta decider, and the baselines commit (xbackend line, IR floors) a landing makes"
  return 0
}

if [ "${1:-}" = '--self-test' ]; then
  LAND_ST="$(mktemp -d)"
  ( land_shape_self_test "$LAND_ST" ); LAND_ST_RC=$?
  if [ ! -f "$LAND_ST/complete" ]; then
    echo "land self-test: did NOT run to completion (rc=$LAND_ST_RC) — it recorded no verdict, so" >&2
    echo "     this run proves nothing about the PR-shape refusals" >&2
    rm -rf "$LAND_ST"; exit 1
  fi
  if [ -s "$LAND_ST/bad" ]; then
    echo "land self-test: recorded failures — $(cat "$LAND_ST/bad")" >&2; rm -rf "$LAND_ST"; exit 1
  fi
  if [ "$(cat "$LAND_ST/checks")" -ne "$LAND_SELFTEST_EXPECTED" ]; then
    echo "land self-test: recorded $(cat "$LAND_ST/checks") checks, expected exactly $LAND_SELFTEST_EXPECTED" >&2
    rm -rf "$LAND_ST"; exit 1
  fi
  rm -rf "$LAND_ST"
  exit "$LAND_ST_RC"
fi

## `--baselines-follow <gated-sha> <gate-log> <PR>...` (its #1383 name `--xbackend-follow` is the same
## entry): PHASE 6c alone, for an object gated elsewhere — the queue's batch (run from the base's copy of
## this script, never the batch's), or a hand landing gated on omen or by gate.yml. The log is the
## gate's whole output (gate.yml's gate.log, or full.sh's stdout on omen): it carries both the xbackend
## line and the IR stage's floor lines (#1957). Moves no checkout; prints xb_follow's report.
if [ "${1:-}" = '--xbackend-follow' ] || [ "${1:-}" = '--baselines-follow' ]; then
  [ "$#" -ge 4 ] || die "use $1 <gated 40-hex sha> <gate log> <PR>..."
  unset XB_IR_LOG
  case "$2" in *[!0-9a-f]*) die "the gated object must be a full sha, got '$2'" ;; esac
  [ "${#2}" = 40 ] && git cat-file -e "$2^{commit}" 2>/dev/null || die "the gated object '$2' is not a full commit sha here"
  [ -f "$3" ] || die "no gate log at '$3'"
  for a in "${@:4}"; do case "$a" in ''|0*|*[!0-9]*) die "PR numbers only, got '$a'" ;; esac; done
  xb_follow "$2" "$3" "${@:4}"
  exit $?
fi
## `--follow-into-merge <merge-sha> <gate-lines> <gated-sha> <PR>...` (#2074): the queue's pending follow,
## carried by the next merge it composes. Run from the base's copy of this script; moves no checkout;
## prints fm_follow_merge's report.
if [ "${1:-}" = '--follow-into-merge' ]; then
  [ "$#" -ge 5 ] || die "use $1 <merge sha> <gate lines> <gated sha> <PR>..."
  for a in "$2" "$4"; do
    case "$a" in *[!0-9a-f]*) die "a full sha, got '$a'" ;; esac
    [ "${#a}" = 40 ] && git cat-file -e "$a^{commit}" 2>/dev/null || die "'$a' is not a full commit sha here"
  done
  [ -f "$3" ] || die "no gate lines at '$3'"
  for a in "${@:5}"; do case "$a" in ''|0*|*[!0-9]*) die "PR numbers only, got '$a'" ;; esac; done
  fm_follow_merge "$2" "$3" "$4" "${@:5}"
  exit $?
fi
## `--follow-merge-ok <merge-sha>` (#2079): follow_merge_ok alone, for a gate reading a carried follow
## from origin/main's history (scripts/pending_follow.sh). Moves no checkout.
if [ "${1:-}" = '--follow-merge-ok' ]; then
  [ "$#" = 2 ] || die "use $1 <merge sha>"
  case "$2" in *[!0-9a-f]*) die "a full sha, got '$2'" ;; esac
  [ "${#2}" = 40 ] && git cat-file -e "$2^{commit}" 2>/dev/null || die "'$2' is not a full commit sha here"
  follow_merge_ok "$2"
  exit $?
fi
## `--oracle-follow <merge-sha> <manifest> <gate-log> <PR>` (#2149): the oracle commit of a merge gated
## on the runner — the queue's route for a PR with a predicted delta. The gate log and the manifest are
## the `gate-<M>` artifact's. Run from the base's copy of this script; moves no checkout; prints
## oracle_follow_make's report, ending `oracle-follow: commit <O>`.
if [ "${1:-}" = '--oracle-follow' ]; then
  [ "$#" = 5 ] || die "use $1 <merge sha> <manifest> <gate log> <PR>"
  case "$2" in *[!0-9a-f]*) die "a full sha, got '$2'" ;; esac
  [ "${#2}" = 40 ] && git cat-file -e "$2^{commit}" 2>/dev/null || die "'$2' is not a full commit sha here"
  [ -f "$3" ] || die "no manifest at '$3'"
  [ -f "$4" ] || die "no gate log at '$4'"
  case "$5" in ''|0*|*[!0-9]*) die "a PR number, got '$5'" ;; esac
  oracle_follow_gate_ok "$2" "$4" || exit 1
  oracle_follow_make "$2" "$3" "$5"; rc=$?
  [ "$rc" = 0 ] || exit 1
  exit 0
fi

PR="${1:-}"
case "$PR" in
  ''|*[!0-9]*) sed -n '/^# ## Usage/,/^set -u/p' "$SELF" | sed -e 's/^# \{0,1\}//' -e '$d'; exit 2 ;;
esac
DO_PUSH=0
DO_REWALK=1
DO_SCREEN=0
DO_COMPOSE=0
for a in "${@:2}"; do
  case "$a" in
    --push) DO_PUSH=1 ;;
    --screen) DO_SCREEN=1 ;;
    --compose) DO_COMPOSE=1 ;;
    --no-rewalk) DO_REWALK=0 ;;
    *) die "unknown option: $a" ;;
  esac
done
[ "$DO_COMPOSE" = 1 ] && { [ "$DO_PUSH" = 0 ] && [ "$DO_SCREEN" = 0 ] || die "--compose gates and pushes nothing; it takes neither --push nor --screen"; }

# --- PHASE 0 — preconditions ----------------------------------------------------------------------
# Each of these has cost somebody a measurement. A dirty tree makes "the gate ran on the merge" false;
# a stash means uncommitted work exists that the gate cannot see; a missing `gh` means the PR head
# cannot be fetched at all.
say "PHASE 0 — preconditions"
command -v gh  >/dev/null 2>&1 || die "gh is required to resolve PR #$PR"
command -v git >/dev/null 2>&1 || die "git is required"
DIRT="$(land_tree_dirty "$(git status --porcelain)")" && die "the integration checkout is dirty; commit or clean it first:
$DIRT"
[ -z "$(git stash list)" ] || die "a stash exists. \`git stash\` is forbidden here (one ref per repository,
     and two trees stashing at once swap each other's work). Resolve it before landing."
git rev-parse --verify -q refs/heads/main >/dev/null || die "no local main"
echo "  clean tree, no stash, gh present"
[ "$DO_SCREEN" = 1 ] || land_pending_follow_check || die "a pending baselines follow is held by the merge queue; hand over to the integrator (above)"

## PUSH CAPABILITY (#1085). `--push` reaches PHASE 7 and runs the one irreversible command in this
## procedure. On `omen` it sat there for ~30 minutes with ZERO bytes of I/O — no credential helper
## configured (`git config --get credential.helper` empty), `gh` not on PATH even inside `nix develop`,
## although `~/.config/gh/hosts.yml` held a valid token. A stall at the publish step is worse than a
## refusal: the gate has already cost ~90 minutes by then, and nothing tells you why nothing is happening.
## An SSH remote needs no helper; an HTTPS one needs a helper OR a token in the environment.
if [ "$DO_PUSH" = 1 ]; then
  REMOTE_URL="$(git remote get-url origin 2>/dev/null || true)"
  CRED_HELPER="$(land_cred_helper_for "$REMOTE_URL")"
  if ! land_push_capability_ok "$REMOTE_URL" "$CRED_HELPER" "${GH_TOKEN:-}${GITHUB_TOKEN:-}"; then
    die "this checkout cannot push over HTTPS: remote is '$REMOTE_URL', no credential.helper is configured
     for that URL (generic or host-specific key) and neither \$GH_TOKEN nor \$GITHUB_TOKEN is set.
     Gate the tree here if you want, but publish from a checkout that can (the same object, the
     same --force-with-lease). Run \`gh auth setup-git\` there."
  fi
  echo "  push capability: present"
fi

ISSUE_META="$(gh pr view "$PR" -R "$REPO" --json body,title \
          --jq '[.body, .title] | join(" ")
                | capture("(?i)(?<relation>closes|fixes|resolves|refs) #[[:space:]]*(?<number>[0-9]+)")
                | "\(.relation | ascii_downcase)|\(.number)"' 2>/dev/null || true)"
RELATION="${ISSUE_META%%|*}"
ISSUE="${ISSUE_META#*|}"
case "$RELATION" in
  closes)   ISSUE_LINK="Closes #$ISSUE" ;;
  fixes)    ISSUE_LINK="Fixes #$ISSUE" ;;
  resolves) ISSUE_LINK="Resolves #$ISSUE" ;;
  refs)     ISSUE_LINK="Refs #$ISSUE" ;;
  *)        RELATION=; ISSUE=; ISSUE_LINK= ;;
esac
HEAD_LABEL="$(gh pr view "$PR" -R "$REPO" --json headRefName --jq .headRefName 2>/dev/null || true)"
HEAD_OID="$(gh pr view "$PR" -R "$REPO" --json headRefOid --jq .headRefOid 2>/dev/null || true)"
IS_FORK="$(gh pr view "$PR" -R "$REPO" --json headRepositoryOwner \
            --jq 'if .headRepositoryOwner.login == "alatyr-programming-language" then "no" else "yes" end' 2>/dev/null || echo unknown)"
echo "  PR #$PR  head=${HEAD_LABEL:-?}  issue=${ISSUE_LINK:-<none declared>}  fork=$IS_FORK"
[ -n "$ISSUE_LINK" ] || echo "  NOTE: no valid issue relation in the PR — verify the issue linkage before landing."
[ "$RELATION" = refs ] && echo "  NOTE: bounded slice — the referenced issue remains open; record landed and residual scope in acceptance."
[ -n "$HEAD_OID" ] || die "could not resolve the selected PR head"

say "PHASE 1 — fetch the PR head"
PR_REF="refs/remotes/pr/$PR"
land_fetch_pr_ref origin "$PR" "$PR_REF" \
  || die "fetch failed: could not update $PR_REF from origin refs/pull/$PR/head (or origin main)"
git rev-parse --verify -q "$PR_REF" >/dev/null || die "no selected PR head on origin"
BASE="$(git rev-parse refs/remotes/origin/main)"
HEAD_SHA="$(git rev-parse "$PR_REF")"
[ "$HEAD_SHA" = "$HEAD_OID" ] || die "selected PR head changed while fetching"
## The merge queue (#1127) names the head its reviewer approved; any other object is not this landing's.
if [ -n "${ALATYR_LAND_EXPECT_HEAD:-}" ] && [ "$HEAD_SHA" != "$ALATYR_LAND_EXPECT_HEAD" ]; then
  verdict "LAND REFUSED (head moved) — the PR head is $HEAD_SHA, the reviewed head is $ALATYR_LAND_EXPECT_HEAD"
  exit 1
fi
echo "  base=$BASE"
echo "  head=$HEAD_SHA"

# --- PHASE 1b — provenance of the base -------------------------------------------------------------
# The merge below is built ON origin/main, and the push advances main over it, so whatever sits at
# origin/main's tip is published again under this PR's gate. A commit pushed straight to main never
# went through a landing — no PR, no audit, no gate on that object as a landing — and building on it
# silently makes this PR's gate its first one. Walk the first-parent chain from the tip: the
# integrator's tail commits (an oracle or a reseed) are passed over, and the first other commit must be
# a merge of a PR that GitHub records as merged into main. Earlier history is not rescanned; each
# landing proves its own base, so the chain is proved one link at a time from here on.
say "PHASE 1b — provenance: origin/main's tip came through a pull request"
prov_c="$BASE"; prov_ok=1; prov_n=0; prov_kinds=()
while :; do
  set -- $(git rev-list --parents -n 1 "$prov_c")
  prov_np=$(($# - 1)); prov_v=-; prov_files=
  if [ "$prov_np" -ge 2 ]; then
    prov_p2="$3"
    prov_count="$(gh api "repos/$REPO/commits/$prov_p2/pulls" \
      --jq "[.[] | select(.merged_at != null and .head.sha == \"$prov_p2\" and .base.ref == \"main\")] | length" \
      2>/dev/null)" || die "could not ask GitHub which PR merged $prov_p2; provenance unknown, refusing"
    case "$prov_count" in ''|*[!0-9]*) die "unreadable PR association for $prov_p2; refusing" ;; esac
    [ "$prov_count" -ge 1 ] && prov_v=yes || prov_v=no
    if [ "$prov_v" = no ] && prov_n2="$(main_provenance_subject_pr "$(git log -1 --format=%s "$prov_c")")"; then
      prov_rows="$(gh api "repos/$REPO/pulls/$prov_n2" --jq '[.merged_at // "", .base.ref, .head.sha] | @tsv' 2>/dev/null)" ||
        die "could not ask GitHub about #$prov_n2, which $prov_c names; provenance unknown, refusing"
      if main_provenance_pr_ok "$prov_p2" "$prov_rows"; then prov_v=yes; fi
    fi
  else
    prov_files="$(git diff-tree --no-commit-id --name-only -r "$prov_c")"
  fi
  prov_out="$(main_provenance_step "$prov_np" "$prov_v" "$prov_files" "$(git rev-parse --short "$prov_c")")"; prov_rc=$?
  if [ "$prov_rc" = 1 ]; then
    prov_rows="$(gh api "repos/$REPO/commits/$prov_c/pulls" \
      --jq '.[] | [.merged_at // "", .base.ref, .merge_commit_sha // ""] | @tsv' 2>/dev/null)" ||
      die "could not ask GitHub which PR landed $prov_c; provenance unknown, refusing"
    if main_provenance_landed "$prov_c" "$prov_rows"; then prov_v=landed; prov_rc=0; prov_out=; fi
  fi
  [ -z "$prov_out" ] || printf '%s\n' "$prov_out"
  if [ "$prov_rc" = 4 ]; then
    seed_retirement_commit_ok "$prov_c" && prov_rc=3 || prov_rc=1
  elif [ "$prov_rc" = 5 ]; then
    ir_floors_commit_ok "$prov_c" && prov_rc=3 || prov_rc=1
  fi
  case "$prov_rc" in
    0) if [ "$prov_v" = landed ]; then echo "  $(git rev-parse --short "$prov_c") is itself the merge commit GitHub records for a PR merged into main (#2017)"
       else echo "  $(git rev-parse --short "$prov_c") merges a PR head GitHub records as merged into main"; fi
       ## #2074: a merge that carries the previous landing's follow moves the baselines by exactly
       ## the gate lines it quotes, and no member moved them.
       follow_merge_ok "$prov_c"; prov_fm=$?
       case "$prov_fm" in
         0) echo "  $(git rev-parse --short "$prov_c") carries the follow of its first parent, by exactly the gate lines it quotes (#2074)" ;;
         3) ;;
         *) prov_ok=0 ;;
       esac
       provenance_tail_order_ok ${prov_kinds[@]+"${prov_kinds[@]}"} || prov_ok=0
       break ;;
    3) if printf '%s\n' "$prov_files" | grep -qx seed/alatyr; then prov_kinds+=(reseed)
       elif printf '%s\n' "$prov_files" | grep -qx scripts/seed_forms.tsv; then prov_kinds+=(retire)
       else prov_kinds+=(oracle); fi
       echo "  $(git rev-parse --short "$prov_c") is an integrator tail commit ($(printf '%s' "$prov_files" | tr '\n' ' '))"
       prov_c="$(git rev-parse "$prov_c^")"; prov_n=$((prov_n + 1))
       [ "$prov_n" -le 8 ] || { echo "  REFUSE: more than 8 tail commits above the last PR merge"; prov_ok=0; break; } ;;
    *) prov_ok=0; break ;;
  esac
done
if [ "$prov_ok" = 0 ]; then
  if [ -n "${ALATYR_LAND_ACCEPT_BASE:-}" ] && [ "$ALATYR_LAND_ACCEPT_BASE" = "$BASE" ]; then
    echo "  ACKNOWLEDGED by the operator (ALATYR_LAND_ACCEPT_BASE=$BASE): main's tip is accepted as it is."
    echo "  Record that acknowledgement in this PR's acceptance comment."
  else
    [ -n "${ALATYR_LAND_ACCEPT_BASE:-}" ] && echo "  (ALATYR_LAND_ACCEPT_BASE=$ALATYR_LAND_ACCEPT_BASE is not origin/main's tip $BASE)"
    verdict "LAND REFUSED (provenance of main) — nothing was merged"
    exit 1
  fi
fi

# The shape checks that are cheap, mechanical, and each anchored to an incident.
say "PHASE 2 — PR shape"
shape_fail=0
CHANGED="$(git diff --name-only "$BASE...$HEAD_SHA")"
# The PR body is mutable GitHub metadata, so read it after the immutable head was fetched and checked.
# Commit messages are read from the fetched objects, not executed; only BASE..HEAD is inspected, while
# the 39 historical malformed bodies already reachable from main remain grandfathered.
PR_BODY="$(gh pr view "$PR" -R "$REPO" --json body --jq .body 2>/dev/null)" || die "could not read the selected PR body"
message_shape_check "PR #$PR body" "$PR_BODY" || shape_fail=1
attribution_trailer_check "PR #$PR body" "$PR_BODY" || shape_fail=1
PR_TITLE="$(gh pr view "$PR" -R "$REPO" --json title --jq .title 2>/dev/null)" && [ -n "$PR_TITLE" ] ||
  die "could not read the selected PR title"
pr_commit_closing_check "the title of PR #$PR" "$PR_TITLE" "$PR_BODY" || shape_fail=1
for c in $(git rev-list "$BASE..$HEAD_SHA"); do
  COMMIT_OBJECT="$(git cat-file commit "$c")" || die "could not read commit $c"
  COMMIT_MESSAGE="${COMMIT_OBJECT#*$'\n\n'}"
  COMMIT_BODY="${COMMIT_MESSAGE#*$'\n\n'}"
  message_shape_check "commit $c" "$COMMIT_BODY" || shape_fail=1
  attribution_trailer_check "commit $c" "$COMMIT_MESSAGE" || shape_fail=1
  if ! CLOSING_OUT="$(pr_commit_closing_check "commit $c" "$COMMIT_MESSAGE" "$PR_BODY")"; then
    STACK_BODIES="$(land_stack_bodies "$c" "$HEAD_SHA")" || die "could not ask GitHub which PRs hold commit $c"
    pr_commit_closing_check "commit $c" "$COMMIT_MESSAGE" "$PR_BODY"$'\n'"$STACK_BODIES" || shape_fail=1
  fi
  commit_identity_check "commit $c" "$(git show -s --format=%ae "$c")" "$(git show -s --format=%ce "$c")" || shape_fail=1
done
# A feature PR and an oracle regeneration are separate review objects. Checking each oracle commit in
# isolation is not enough: a PR can otherwise hide a feature change beside an oracle-only commit, and
# the resulting combined review would violate the worker/maintainer boundary even when both commits
# are individually one-file-shaped.
pr_oracle_mix_check "$CHANGED" || shape_fail=1
pr_seed_binary_check "$CHANGED" || shape_fail=1
DELTA_DECLARED_BASE=absent
if git cat-file -e "$HEAD_SHA:$DELTA_REL" 2>/dev/null; then
  DELTA_DECLARED_BASE="$(git show "$HEAD_SHA:$DELTA_REL" | sed -n 's/^base_sha256=//p' | head -n 1)"
fi
BASE_MANIFEST_SHA="$(git show "$BASE:scripts/corpus.manifest" | sha256_of)"
## LANDING_DELTA is the prediction this landing gates and PHASE 3 puts into the merge: the PR's own
## file when it is live, its rebase onto BASE's manifest when it was stale (#1264). The PR's branch is
## never rewritten; the merge commit carries the rebased copy and says so.
LANDING_DELTA=
DELTA_REBASED_FROM=
LD_DIR="$ROOT/target/land-delta-$PR"
pr_delta_base_check "$CHANGED" "$DELTA_DECLARED_BASE" "$BASE_MANIFEST_SHA"; dbc_rc=$?
case "$dbc_rc" in
  0)
    if printf '%s\n' "$CHANGED" | grep -qx "$DELTA_REL" && [ "$DELTA_DECLARED_BASE" != absent ]; then
      rm -rf "$LD_DIR"; mkdir -p "$LD_DIR" && git show "$HEAD_SHA:$DELTA_REL" > "$LD_DIR/pr.delta" ||
        die "could not stage $DELTA_REL under $LD_DIR"
      LANDING_DELTA="$LD_DIR/pr.delta"
    fi ;;
  3)
    rm -rf "$LD_DIR"; mkdir -p "$LD_DIR" && git show "$HEAD_SHA:$DELTA_REL" > "$LD_DIR/pr.delta" &&
      git show "$BASE:scripts/corpus.manifest" > "$LD_DIR/base.manifest" ||
      die "could not stage $DELTA_REL and main's manifest under $LD_DIR"
    if ! land_manifest_by_sha "$DELTA_DECLARED_BASE" "$LD_DIR/old.manifest" \
           "$(git merge-base "$BASE" "$HEAD_SHA")" "$HEAD_SHA" $(git rev-list -n 60 "$BASE" -- scripts/corpus.manifest); then
      echo "  REFUSE: no manifest with sha256 $DELTA_DECLARED_BASE is in reach (the PR's merge base, its"
      echo "          head, or the last 60 versions on main), so the rebase cannot check that the delta's rows"
      echo "          rebuild its own result. Rebase onto main and re-emit it with --emit-expected."
      shape_fail=1
    elif bash scripts/corpus_manifest.sh --rebase-delta "$LD_DIR/pr.delta" "$LD_DIR/base.manifest" \
           "$LD_DIR/rebased.delta" --rebase-from "$LD_DIR/old.manifest" > "$LD_DIR/rebase.log" 2>&1; then
      sed 's/^/  /' "$LD_DIR/rebase.log"
      LANDING_DELTA="$LD_DIR/rebased.delta"
      DELTA_REBASED_FROM="$DELTA_DECLARED_BASE"
    else
      sed 's/^/  /' "$LD_DIR/rebase.log"
      echo "  REFUSE: $DELTA_REL is stale and cannot be rebased mechanically (above). Rebase onto main and"
      echo "          re-emit it with scripts/corpus_manifest.sh --emit-expected from a walk of the rebased branch."
      shape_fail=1
    fi ;;
  *) shape_fail=1 ;;
esac
[ -n "$LANDING_DELTA" ] &&
  echo "  predicted delta: $DELTA_REL declares $(sed -n 's/^pairs=//p' "$LANDING_DELTA") pair(s) against main's manifest$([ -n "$DELTA_REBASED_FROM" ] && echo ' (rebased)')"
dels=0
for _sf in seed/VERSION seed/HISTORY.md; do
  printf '%s\n' "$CHANGED" | grep -qx "$_sf" || continue
  _n="$(git diff "$BASE...$HEAD_SHA" -- "$_sf" | grep -E '^-' | grep -v '^--- ' |
        pr_seed_version_protected_deletions "$_sf")"
  dels=$((dels + ${_n:-0}))
done
pr_xbackend_baseline_edit_check "$CHANGED" "$(git show "$(git merge-base "$BASE" "$HEAD_SHA"):scripts/xbackend_diff.baseline" 2>/dev/null)" \
  "$(git show "$HEAD_SHA:scripts/xbackend_diff.baseline" 2>/dev/null)" || shape_fail=1
if git cat-file -e "$HEAD_SHA:scripts/known-deviations.issues.tsv" 2>/dev/null; then
  DEV_OPEN="$(gh issue list -R "$REPO" --state open --limit 5000 --json number --jq '.[].number' 2>/dev/null)" || DEV_OPEN=""
  DEV_TABLE="$(land_deviation_table "$BASE" "$HEAD_SHA")"
  pr_deviation_issues_open_check "$(land_deviation_added_lines "$BASE" "$HEAD_SHA")" "$DEV_OPEN" || shape_fail=1
  PR_TEXT="$(gh pr view "$PR" -R "$REPO" --json body,title --jq '.title + "\n" + .body' 2>/dev/null || true)"
  pr_deviation_issues_closed_by_pr_check "$DEV_TABLE" "$PR_TEXT" || shape_fail=1
fi
pr_pin_move_deviations_check "$BASE" "$HEAD_SHA" || shape_fail=1
pr_seed_version_append_only_check "$CHANGED" "${dels:-0}" || shape_fail=1
for oracle in scripts/corpus.manifest scripts/idiom.baseline scripts/needle.baseline; do
  printf '%s\n' "$CHANGED" | grep -qx "$oracle" || continue
  # An oracle regeneration owns its own commit. Squash/rebase merging is disabled at the repo level
  # for exactly this reason; here we check the commits that actually exist.
  for c in $(git rev-list "$BASE..$HEAD_SHA" -- "$oracle"); do
    others="$(git show --name-only --format= "$c" | grep -v "^$oracle$" | grep -c '' || true)"
    pr_oracle_commit_isolation_check "$oracle" "$(git rev-parse --short "$c")" "$others" || shape_fail=1
  done
done
# A path with history is a resurrection: a lane once overwrote a stronger existing fixture that way.
for f in $(git diff --name-only --diff-filter=A "$BASE...$HEAD_SHA"); do
  [ -n "$(git log --oneline -1 -- "$f" 2>/dev/null)" ] || continue
  echo "  WARN: $f is added by this PR but has history. Read \`git log -- $f\` before landing."
done
[ "$shape_fail" = 0 ] && echo "  shape ok"
[ "$shape_fail" = 0 ] || { verdict "LAND REFUSED (PR shape) — nothing was merged"; exit 1; }
if [ "$DO_SCREEN" = 1 ]; then
  SOLO=no
  printf '%s\n' "$CHANGED" | grep -qx -e scripts/corpus.manifest -e scripts/idiom.baseline \
    -e scripts/needle.baseline -e "$DELTA_REL" && SOLO=yes
  ## The queue composes a batch with plain merges and never resolves one, so a PR that conflicts with
  ## main only in CHANGELOG.md lands alone, through PHASE 3, which settles it (#1312).
  if [ "$SOLO" = no ] && land_changelog_only_conflict "$BASE" "$HEAD_SHA"; then
    SOLO=yes; echo "  CHANGELOG.md conflicts with main and nothing else does: solo, so PHASE 3 settles it"
  fi
  if [ "$SOLO" = no ] && land_changelog_misfiled "$BASE" "$HEAD_SHA"; then
    SOLO=yes; echo "  a clean merge files a CHANGELOG.md line under a release heading: solo, so PHASE 3 moves it (#1319)"
  fi
  [ "$IS_FORK" = no ] || { verdict "LAND REFUSED (screen) — a fork PR is landed by hand, never by the queue"; exit 1; }
  echo "land-screen: pr=$PR head=$HEAD_SHA solo=$SOLO link=$ISSUE_LINK"
  verdict "SCREEN OK — nothing was merged"
  exit 0
fi
[ "$IS_FORK" = yes ] && {
  echo
  echo "  This PR is from a FORK. The gate below compiles and RUNS its fixtures — freestanding"
  echo "  programs making raw syscalls, under qemu and wasmtime — and invokes whatever scripts/e2e.sh"
  echo "  the checkout contains. Read these diffs line by line before continuing:"
  git diff --name-only "$BASE...$HEAD_SHA" -- scripts/ test/ | sed 's/^/    /'
}

# --- PHASE 3 — build the merge locally ------------------------------------------------------------
say "PHASE 3 — merge locally (--no-ff, so the PR head stays an ancestor and GitHub marks it Merged)"
git switch --quiet --detach "$BASE" || die "could not detach at base"
DELTA_NOTE="$DELTA_REL: the PR's own prediction, taken over the copy on main."
[ -n "$DELTA_REBASED_FROM" ] && DELTA_NOTE="$DELTA_REL: the PR's prediction rebased from manifest
$(printf '%s' "$DELTA_REBASED_FROM" | cut -c1-12) onto $(printf '%s' "$BASE_MANIFEST_SHA" | cut -c1-12) by scripts/corpus_manifest.sh --rebase-delta (#1264).
Its rows are the PR's verbatim; base_sha256 and result_sha256 are recomputed."
land_merge_pr "$PR_REF" "merge #$PR: ${HEAD_LABEL:-pr-$PR}" "$ISSUE_LINK" "$LANDING_DELTA" "$DELTA_NOTE" || {
  mrc=$?
  git merge --abort 2>/dev/null
  git switch --quiet - 2>/dev/null
  [ "$mrc" != 2 ] || die "a registry could not be normalized (#1438): a command failed here; the PR is not at fault"
  verdict "LAND REFUSED (the merge conflicts) — ask for a rebase onto $BASE"
  exit 1
}
M="$(git rev-parse HEAD)"
## #2074: the pending follow named in ALATYR_LAND_CARRY_FOLLOW rides in this merge, before the gate.
if [ -n "${ALATYR_LAND_CARRY_FOLLOW:-}" ] && [ -s "$ALATYR_LAND_CARRY_FOLLOW/gated" ]; then
  if ! CARRY_C="$(land_carried_follow_report "$ALATYR_LAND_CARRY_FOLLOW" "$M")"; then
    git switch --quiet - 2>/dev/null
    verdict "LAND REFUSED (pending follow) — the merge cannot carry the follow in $ALATYR_LAND_CARRY_FOLLOW; nothing was gated"
    exit 1
  fi
  if [ "$CARRY_C" != "$M" ]; then
    git switch --quiet --detach "$CARRY_C" || die "could not move to the merge carrying the follow, $CARRY_C"
    echo "  the merge $CARRY_C carries the pending follow of $(head -n 1 "$ALATYR_LAND_CARRY_FOLLOW/gated") (#2074)"
    M="$CARRY_C"
  else
    echo "  the pending follow of $(head -n 1 "$ALATYR_LAND_CARRY_FOLLOW/gated") has nothing left to move on $BASE (#2074)"
  fi
fi
echo "  merged as $M"
[ -n "$LANDING_DELTA" ] && ! git diff --quiet "$PR_REF" "$M" -- "$DELTA_REL" &&
  echo "  $DELTA_REL in the merge is $LANDING_DELTA; the PR's branch is unchanged"
## #2149: --compose stops here. The queue gates M on the runner and makes the oracle commit from that
## gate's artifact (--oracle-follow). PHASE 3b is not run: it only fails a rebased delta early, and the
## full gate decides the same question.
if [ "$DO_COMPOSE" = 1 ]; then
  echo "land-compose: merged=$M base=$BASE"
  verdict "COMPOSED — $M is the merge to gate; nothing was gated"
  exit 0
fi
echo "  a reseed, if one is owed, is committed ON TOP OF THIS COMMIT, before the gate runs —"
echo "  so that the fixpoint that is verified is the fixpoint that ships."

# --- PHASE 3b — the corpus pre-walk, when PHASE 2 rebased the delta (#1264) -----------------------
# See land_prewalk_needed: the rebased rows are a hypothesis about main's code, and this tests it in
# minutes. It builds the merged compiler the way fixpoint.sh does (seed -> Stage1 -> Stage2) and runs
# the corpus stage alone. Only an `unrealised` answer stops here; full.sh rebuilds and re-walks anyway.
if land_prewalk_needed "$DELTA_REBASED_FROM"; then
  say "PHASE 3b — corpus pre-walk: does the merged tree realise the REBASED $DELTA_REL? (~15 min: two self-builds and one walk)"
  PW_LOG="$ROOT/target/land-prewalk.log"
  ( ulimit -c 0; nix develop -c bash -c '
      rm -f target/debug/alatyr target/debug/alatyr.s target/debug/alatyr.o &&
      seed/alatyr build package.al && cp target/debug/alatyr target/land-prewalk-stage1 &&
      target/land-prewalk-stage1 build package.al && rm -f target/land-prewalk-stage1 &&
      bash scripts/corpus_manifest.sh --check' ) > "$PW_LOG" 2>&1
  pw_rc=$?
  grep -E '^corpus manifest: (rows=|match|MISMATCH)' "$PW_LOG" | sed 's/^/  /'
  case "$(land_prewalk_outcome "$pw_rc" "$PW_LOG")" in
    realised) echo "  the walk realises the rebased delta; the full gate decides" ;;
    unrealised)
      echo "  The rebased delta is NOT what the merged tree does: the rows were measured on the PR's old base,"
      echo "  and main's code changed what they describe (or they never held). The walk's report"
      echo "  (log $PW_LOG):"
      land_prewalk_report "$PW_LOG" | head -n 60 | sed 's/^/  pre-walk MISMATCH | /'
      echo "  Rebase the branch onto main and re-emit $DELTA_REL from a native walk of it (--emit-expected)."
      verdict "NOT LANDABLE — the corpus pre-walk does not realise the rebased $DELTA_REL; the full gate was not run"
      echo "The merge commit $M is left in place, detached, for inspection. \`git switch main\` to leave it."
      exit 1 ;;
    *) echo "  the pre-walk gave no answer on the prediction (rc $pw_rc, log $PW_LOG); the full gate decides" ;;
  esac
fi

# --- PHASE 4 — the authoritative gate, on the merge -----------------------------------------------
say "PHASE 4 — the authoritative gate, on the merged tree"
GATE_STAMP="$ROOT/target/land-gate.stamp"
mkdir -p "$ROOT/target" && : > "$GATE_STAMP"
( ulimit -c 0; nix develop -c bash scripts/full.sh --force-sweeps )
gate_rc=$?
echo "  full.sh exited $gate_rc"

# --- PHASE 5 — assert the tree the gate ran on did not move ---------------------------------------
# This is the REAL version of the "git status is clean" claim. A clean status does not prove the
# manifest ran in --check rather than --write: a committed --write regeneration leaves it clean too.
# What proves it is that the gated tree is unchanged, checked against the index and the worktree
# separately, plus the commit-shape check in PHASE 2.
say "PHASE 5 — post-gate assertions"
post_fail=0
git diff --exit-code --quiet        || { echo "  FAIL: the worktree moved during the gate"; post_fail=1; }
git diff --cached --exit-code --quiet || { echo "  FAIL: the index moved during the gate"; post_fail=1; }
git diff --exit-code --quiet -- scripts/corpus.manifest scripts/idiom.baseline scripts/needle.baseline \
  || { echo "  FAIL: an oracle file was rewritten by the gate (a --write slipped in)"; post_fail=1; }
[ "$M" = "$(git rev-parse HEAD)" ] || { echo "  FAIL: HEAD is no longer the gated commit"; post_fail=1; }
[ "$post_fail" = 0 ] && echo "  the gated tree is exactly $M"

# --- PHASE 6 — the verdict, and then STOP ---------------------------------------------------------
## rc 3 is `*** FULL GATE: RESEED OWED` (#2043): not landable either. The promotion is the integrator's
## (alatyr-integrate §3), and the promoted tree's own gate must say GREEN.
if [ "$gate_rc" != 0 ] || [ "$post_fail" != 0 ]; then
  [ "$gate_rc" = 3 ] && echo "  the gate says RESEED OWED: promote the seed on this merge (alatyr-integrate), then gate the promoted tree"
  verdict "NOT LANDABLE — gate rc $gate_rc, post-gate assertions $([ "$post_fail" = 0 ] && echo ok || echo FAILED)"
  echo "The merge commit $M is left in place, detached, for inspection. \`git switch main\` to leave it."
  exit 1
fi

# --- PHASE 6a — the predicted oracle commit, when the gate realised a declared delta ----------------
# The corpus stage passed by `match by the declared delta`: the fresh walk differs from the committed
# manifest by exactly the rows the feature declared, and it left that fresh manifest in target/. That
# file IS the oracle. Commit it byte for byte on top of M, prove the commit is that file and changes
# nothing else, and run the one other gate check that reads the manifest as data — the xbackend
# ratchet, which is arithmetic over the manifest and needs no compiler. Every other stage of a second
# full gate is a function of the source tree, which this commit does not touch. A re-walk of the
# corpus on the new object (~160 s, not ~55 min) is kept as a DETERMINISM spot-check of the walk, not
# as the verdict. M alone is never published from here: its committed oracle would be stale.
CM_LOG="$ROOT/target/full_corpus_manifest.log"
FRESH="$ROOT/target/corpus-manifest/corpus.manifest"
PUBLISH="$M"
if [ -f "$CM_LOG" ] && [ "$CM_LOG" -nt "$GATE_STAMP" ] && grep -q '^corpus manifest: match by the declared delta' "$CM_LOG"; then
  say "PHASE 6a — the predicted oracle commit (the gate realised $DELTA_REL exactly)"
  [ -f "$FRESH" ] && [ "$FRESH" -nt "$GATE_STAMP" ] || die "the gate's fresh manifest $FRESH is missing or older than this gate"
  # Re-decide from the files rather than trusting the log line: oracle_follow_make, the one maker of
  # the oracle commit, which the queue's runner route runs too (#2149).
  O_OUT="$(oracle_follow_make "$M" "$FRESH" "$PR")"; o_rc=$?
  printf '%s\n' "$O_OUT" | grep -v '^oracle-follow: '
  O="$(printf '%s\n' "$O_OUT" | sed -n 's/^oracle-follow: commit \([0-9a-f]\{40\}\)$/\1/p')"
  [ "$o_rc" = 4 ] && { verdict "NOT LANDABLE — the fresh manifest does not realise $DELTA_REL when re-checked"; exit 1; }
  [ "$o_rc" = 0 ] && [ -n "$O" ] || { verdict "NOT LANDABLE — the predicted oracle failed its checks; $M left detached"; exit 1; }
  git switch --quiet --detach "$O" || die "could not move to the oracle commit $O"
  echo "  oracle commit $O: scripts/corpus.manifest alone, byte-identical to the gated run's fresh walk"

  if [ "$DO_REWALK" = 1 ]; then
    say "PHASE 6b — determinism spot-check: one corpus re-walk on $O (not the verdict)"
    ( ulimit -c 0; nix develop -c bash scripts/corpus_manifest.sh --check ) > "$ROOT/target/land-rewalk.log" 2>&1
    rw_rc=$?
    grep -E '^corpus manifest: (rows=|match|MISMATCH|note)' "$ROOT/target/land-rewalk.log" | sed 's/^/  /'
    if [ "$rw_rc" != 0 ] || ! grep -q '^corpus manifest: match (' "$ROOT/target/land-rewalk.log"; then
      verdict "NOT LANDABLE — a second walk of the same tree did not reproduce the oracle (rc $rw_rc); the walk is not deterministic here, see target/land-rewalk.log"
      exit 1
    fi
  else
    echo "  re-walk skipped (--no-rewalk)"
  fi
  git diff --exit-code --quiet && git diff --cached --exit-code --quiet && [ "$(git rev-parse HEAD)" = "$O" ] ||
    { verdict "NOT LANDABLE — the tree moved after the oracle commit"; exit 1; }
  PUBLISH="$O"
fi

# --- PHASE 6c — the xbackend baseline follows every landing that added coverage (#1383) -----------
## The gate held the line on existing paths and reported what it newly covered. Once this lands those
## paths ARE existing, so a baseline that did not move would refuse the NEXT landing on rows this one
## legitimately added: every gate on main red on the ratchet alone, which is what #1309's landing did.
## The landing owns the rise, oracle or not; the PR cannot (PHASE 2 takes only a lone lowering, #1019, #2628). The numbers
## are the gate's own line (full.sh's target/full_xbackend.log of THIS gate), and the commit sits on
## the object the gate's verdict covers: the merge, or its one-file oracle commit.
## The IR coverage floors the same gate grew move in the same commit (#1957); their lines are in the
## IR stage's own log, full.sh's target/full_ir_verify.log of THIS gate.
XB_GATE_LOG="$ROOT/target/full_xbackend.log"
[ -f "$XB_GATE_LOG" ] && [ "$XB_GATE_LOG" -nt "$GATE_STAMP" ] ||
  { verdict "NOT LANDABLE — the gate left no fresh $XB_GATE_LOG; what it newly covered is unknown"; exit 1; }
XB_IR_LOG="$ROOT/target/full_ir_verify.log"
[ -f "$XB_IR_LOG" ] && [ "$XB_IR_LOG" -nt "$GATE_STAMP" ] ||
  { verdict "NOT LANDABLE — the gate left no fresh $XB_IR_LOG; whether it grew an IR floor is unknown"; exit 1; }
export XB_IR_LOG
XB_OUT="$(xb_follow "$PUBLISH" "$XB_GATE_LOG" "$PR")"; xb_rc=$?
XB_C="$(printf '%s\n' "$XB_OUT" | sed -n 's/^xbackend-follow: commit \([0-9a-f]\{40\}\) .*$/\1/p')"
if [ "$xb_rc" != 0 ] || { [ -z "$XB_C" ] && [ "$(printf '%s\n' "$XB_OUT" | tail -n 1)" != 'xbackend-follow: none' ]; }; then
  printf '%s\n' "$XB_OUT"
  verdict "NOT LANDABLE — the xbackend baseline commit failed its checks; $PUBLISH left detached"
  exit 1
fi
if [ -n "$XB_C" ] && [ -n "${ALATYR_LAND_DEFER_FOLLOW:-}" ]; then
  ## #2074: the follow is recorded for the next merge to carry, and no follow commit is published.
  say "PHASE 6c — the baselines follow is deferred to the next merge (#2074)"
  printf '%s\n' "$XB_OUT"
  DF_LINES="$ROOT/target/land-deferred-follow.lines"
  cat "$XB_GATE_LOG" "$XB_IR_LOG" | fm_quote_lines /dev/stdin > "$DF_LINES"
  land_defer_follow "$ALATYR_LAND_DEFER_FOLLOW" "$PUBLISH" "$XB_C" "$DF_LINES" "$PR" ||
    { verdict "NOT LANDABLE — the deferred follow does not reproduce the checked follow commit $XB_C; $PUBLISH left detached"; exit 1; }
  rm -f "$DF_LINES"
  echo "follow-deferred: $PUBLISH $(printf '%s\n' "$XB_OUT" | sed -n 's/^xbackend-follow: commit [0-9a-f]\{40\} \(.*\)$/\1/p') (recorded in $ALATYR_LAND_DEFER_FOLLOW)"
  XB_C=""; XB_DEFERRED=1
else
  XB_DEFERRED=0
fi
if [ -n "$XB_C" ]; then
  say "PHASE 6c — the xbackend baseline and the IR floors follow what this gate measured"
  printf '%s\n' "$XB_OUT"
  git switch --quiet --detach "$XB_C" || die "could not move to the baseline commit $XB_C"
  echo "  baseline commit $XB_C: $(git diff --name-only "$PUBLISH" "$XB_C" | tr '\n' ' ')alone, on $PUBLISH"
  XB_PARENT="$PUBLISH"; PUBLISH="$XB_C"
else
  XB_PARENT=""
fi
XB_COV="$(xb_follow_coverage "$(xb_follow_gate_line "$XB_GATE_LOG")" | awk '{ print $1 + $3, $2 + $4 }')"
XB_NFL="$(fl_follow_grew "$XB_IR_LOG" | grep -c .)"
if [ "$XB_DEFERRED" = 1 ]; then
  ## A deferred follow publishes the gated object itself; the record is what carries the coverage.
  [ -s "$ALATYR_LAND_DEFER_FOLLOW/gated" ] && [ "$(head -n 1 "$ALATYR_LAND_DEFER_FOLLOW/gated")" = "$(git rev-parse "$PUBLISH")" ] ||
    { verdict "NOT LANDABLE — the deferred follow is not recorded on the object to publish"; exit 1; }
else
  xb_follow_publish_ok ${XB_COV% *} ${XB_COV#* } "${XB_PARENT:-$PUBLISH}" "$PUBLISH" "$(git rev-parse "$PUBLISH^" 2>/dev/null)" "$XB_NFL" ||
    { verdict "NOT LANDABLE — the object to publish does not carry the gate's coverage"; exit 1; }
fi

verdict "GATE GREEN on the merged tree — $PUBLISH is landable"
[ "$PUBLISH" != "$M" ] && echo "  ($PUBLISH = gated merge $M + its tail: the predicted oracle and/or the baselines commit)"
cat <<EOF

Publish EXACTLY this object. The lease is the integrator token: it fails, server-side, if main moved
after $BASE was read, and then this PR must be re-merged and re-gated.

    git push origin $PUBLISH:refs/heads/main --force-with-lease=refs/heads/main:$BASE

Afterwards, follow alatyr-integrate §5. It re-reads the branch and performs the separately
preconditioned remote-branch deletion, claim release, acceptance readback, selected snapshot cleanup,
and conservative local cleanup. Do not copy a branch-deletion command assembled from PR metadata.
EOF

if [ "$DO_PUSH" = 1 ]; then
  say "PHASE 7 — publish"
  git push origin "$PUBLISH:refs/heads/main" --force-with-lease=refs/heads/main:"$BASE" || {
    verdict "PUSH REJECTED — main moved after $BASE. Re-run: the merge must be re-gated."
    exit 1
  }
  verdict "LANDED — main is now $PUBLISH"
  echo "The selected PR snapshot $PR_REF is deliberately retained after this push."
  echo "Follow alatyr-integrate §5 for feature-branch/local worktree cleanup, claim release,"
  echo "acceptance readback, and exact snapshot cleanup; retain dirty, diverged, or ambiguous state."
fi
exit 0

#!/usr/bin/env bash
# scripts/gate_fetch_artifact.sh — wait for one artifact of THIS gate.yml run and unpack it (#2100).
#
#   gate_fetch_artifact.sh NAME JOB DIR [SECONDS]
#
# The fixpoint part builds Stage2 while gate.yml's two fixpoint gas jobs emit the seed's and Stage1's GAS
# (scripts/fixpoint.sh, SEPARATE JOBS). A job cannot `needs:` an artifact it only reads at its end, so the
# part starts this in the background: it polls the run's artifacts for NAME, unpacks it into DIR, and then
# writes DIR.done, ALWAYS, as its last step and through a rename. DIR.done says what happened: `fetched`,
# `missing` (job JOB completed and NAME is not there) or `timed out`. It decides nothing about the
# contents: fixpoint.sh waits for DIR.done and refuses a missing, foreign or empty artifact itself
# (fp_given_gas_bad), so every way this fails reads red there, never green.
#
# Needs GITHUB_REPOSITORY, GITHUB_RUN_ID and a token with `actions: read` (GH_TOKEN), and `gh`, `python3`.
set -u

fa_artifact_id() { # name -> the artifact's id in this run, or nothing
  gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/artifacts?name=$1&per_page=100" \
    --jq '[.artifacts[] | select(.expired | not)] | (.[0].id // empty)' 2>/dev/null
}
fa_job_state() { # job name -> "<status> <conclusion>" of that job in this run, or nothing
  gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/jobs?per_page=100" \
    --jq ".jobs[] | select(.name == \"$1\") | .status + \" \" + (.conclusion // \"\")" 2>/dev/null | head -1
}
fa_download() { # id zip-file
  gh api "repos/$GITHUB_REPOSITORY/actions/artifacts/$1/zip" > "$2" 2>/dev/null
}
fa_unzip() { # zip-file dir
  python3 -I -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$1" "$2"
}
fa_sleep() { sleep "$1"; }

## fa_fetch NAME JOB DIR SECONDS POLL -> DIR unpacked (when found) and DIR.done, always
fa_fetch() {
  local name="$1" job="$2" dir="$3" limit="$4" poll="$5" t=0 id st msg=""
  case "$poll" in ''|*[!0-9]*|0) poll=20 ;; esac   # a zero poll would never reach the limit
  rm -rf "$dir" "$dir.done" "$dir.done.tmp" "$dir.zip"
  while :; do
    id="$(fa_artifact_id "$name")"
    if [ -z "$id" ]; then
      st="$(fa_job_state "$job")"
      ## The job uploads in an `always()` step before it completes, so a completed job's artifact is
      ## listed by now; ask once more, against the race of both answers changing between the two calls.
      case "$st" in completed*) id="$(fa_artifact_id "$name")"
        [ -n "$id" ] || msg="missing: job '$job' is ${st% } and uploaded no '$name'" ;; esac
    fi
    if [ -n "$id" ]; then
      if fa_download "$id" "$dir.zip" && mkdir -p "$dir" && fa_unzip "$dir.zip" "$dir"; then
        msg="fetched: '$name' (artifact $id) after ${t}s"
      else
        rm -rf "$dir"; msg="missing: '$name' (artifact $id) could not be downloaded or unpacked"
      fi
    fi
    [ -z "$msg" ] || break
    if [ "$t" -ge "$limit" ]; then msg="timed out: no '$name' after ${t}s (job '$job': ${st:-not listed})"; break; fi
    fa_sleep "$poll"; t=$((t + poll))
  done
  rm -f "$dir.zip"
  echo "$msg" > "$dir.done.tmp" && mv "$dir.done.tmp" "$dir.done"
  echo "gate fetch: $msg"
}

fa_self_test() {
  local d rc=0 n=0
  d="$(mktemp -d)"
  fa_sleep() { :; }
  ck() { n=$((n + 1)); [ "$2" = "$3" ] || { echo "FAIL gate fetch self-test: $1: got [$2], want [$3]" >&2; rc=1; }; }
  ## The queries and the sleep are stubbed (the clock still advances by the poll), the loop is the real one. A planted defect must end in DIR.done saying so.
  python3 -I -c 'import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z: z.writestr("gas.s", "gas\n"); z.writestr("kind", "seed\n")' "$d/good.zip"
  fa_download() { cp "$d/good.zip" "$2"; }
  ## control: listed on the third poll, unpacked, fetched
  : > "$d/polls"
  fa_artifact_id() { echo x >> "$d/polls"; [ "$(wc -l < "$d/polls")" -ge 3 ] && echo 42; true; }
  fa_job_state() { echo "in_progress "; }
  fa_fetch a job "$d/a" 100 1 > /dev/null
  ck "control: a listed artifact is unpacked" "$(cat "$d/a/gas.s" 2>/dev/null)" gas
  ck "control: a fetched artifact says fetched" "$(cut -d: -f1 "$d/a.done" 2>/dev/null)" fetched
  ## plant: the job completed (failed) without uploading -> missing, no directory
  fa_artifact_id() { true; }
  fa_job_state() { echo "completed failure"; }
  fa_fetch b job "$d/b" 100 1 > /dev/null
  ck "plant: a completed job with no artifact says missing" "$(cut -d: -f1 "$d/b.done" 2>/dev/null)" missing
  ck "plant: a missing artifact leaves no directory" "$([ -e "$d/b" ] && echo dir || echo none)" none
  ## plant: never listed, the job still running -> timed out
  fa_job_state() { echo "in_progress "; }
  fa_fetch c job "$d/c" 2 1 > /dev/null
  ck "plant: an artifact never listed times out" "$(cut -d: -f1 "$d/c.done" 2>/dev/null)" "timed out"
  ## plant: listed but not a zip -> missing, no directory
  fa_artifact_id() { echo 43; }
  fa_download() { echo junk > "$2"; }
  fa_fetch e job "$d/e" 100 1 > /dev/null 2>&1
  ck "plant: an artifact that does not unpack says missing" "$(cut -d: -f1 "$d/e.done" 2>/dev/null)" missing
  ck "plant: an artifact that does not unpack leaves no directory" "$([ -e "$d/e" ] && echo dir || echo none)" none
  ## plant: a stale directory and marker of an earlier fetch do not survive a new one
  mkdir -p "$d/f"; echo stale > "$d/f/gas.s"; echo "fetched: old" > "$d/f.done"
  fa_artifact_id() { true; }; fa_job_state() { echo "completed cancelled"; }
  fa_fetch f job "$d/f" 100 1 > /dev/null
  ck "plant: an earlier fetch's files do not stand in for this one" "$([ -e "$d/f/gas.s" ] && echo stale || cut -d: -f1 "$d/f.done")" missing
  rm -rf "$d"
  [ "$rc" = 0 ] && echo "gate fetch self-test: $n checks — fetched, missing (no upload, no unpack), timed out, no stale files"
  return "$rc"
}

if [ "${1:-}" = "--self-test" ]; then fa_self_test; exit $?; fi
[ "$#" -ge 3 ] || { echo "usage: gate_fetch_artifact.sh NAME JOB DIR [SECONDS] | --self-test" >&2; exit 2; }
: "${GITHUB_REPOSITORY:?}" "${GITHUB_RUN_ID:?}"
fa_fetch "$1" "$2" "$3" "${4:-7000}" "${ALATYR_FETCH_POLL:-20}"

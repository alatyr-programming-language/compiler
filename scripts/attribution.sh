#!/usr/bin/env bash
# scripts/attribution.sh — the ONE definition of what an attribution trailer is and how to refuse it.
#
# Sourced, never executed: `scripts/land.sh` calls the decider at landing (PHASE 2, over the PR body
# and every commit in BASE..HEAD), and `scripts/hooks/pre-commit` calls it before a commit is created.
# Both read this file, so the two can never disagree about the same message — a private copy of the
# pattern in the hook is the same defect class as a private `*_field_is_scalar` in an emitter: one
# place decides, the rest alias it.
#
# WHY THE RULE EXISTS. A commit records who wrote it. Every commit in this repository is authored and
# committed under the owner's identity, and an agent working here has no standing to add a co-author
# trailer: GitHub renders `Co-Authored-By:` as a SECOND AUTHOR OF RECORD, so the trailer is not a
# courtesy note but a false statement about authorship in the permanent record — and it is the kind of
# false statement no later reader can audit, because there is no such co-author to ask. Nine such
# commits reached main before this decider existed, all naming an AI model. The prohibition had been
# given in conversation and never written where the next session reads it, which is the failure mode
# #600 removed for the other shape rules: a decision no self-test can call is a decision nothing can
# plant against. An agent's contribution is recorded where it IS true and reviewable — in the PR
# discussion, the review, and the gate evidence — not in the author field.
#
# SCOPE, and its boundary. Anchored to trailer syntax at line start, so prose that MENTIONS the
# words (this file, `AGENTS.md`, and the commit that adds this rule) is not refused; only an actual
# trailer is. Case-insensitive, because the tooling has emitted several casings. Hyphen or space both
# match, because "Generated with:" and "Generated-with:" are the same claim. In prose and commit
# bodies, write "co-author trailer" without the colon — the colon is what makes it a trailer.
ATTRIBUTION_TRAILER_RE='^[[:space:]]*(co[- ]authored[- ]by|co[- ]author|assisted[- ]by|ai[- ]assisted|generated[- ]with|generated[- ]by)[[:space:]]*:'

## Returns 0 to allow, 1 to refuse. Reads only its arguments — no repository state — so the land
## self-test drives the real decision without a merge, a network call, or a git object.
attribution_trailer_check() { # object message
  local hit
  hit="$(printf '%s\n' "$2" | grep -inE "$ATTRIBUTION_TRAILER_RE" | head -n 3 || true)"
  [ -z "$hit" ] && return 0
  printf '  REFUSE: %s carries an attribution trailer. Every commit here is authored under the owner'"'"'s\n' "$1"
  printf '          identity; GitHub renders this as a second author of record, which is not true.\n'
  printf '          Remove the trailer. The contribution belongs in the PR discussion and the gate\n'
  printf '          evidence, not in authorship. Matched:\n'
  printf '%s\n' "$hit" | sed 's/^/            /'
  return 1
}

## IDENTITY (#1333). The trailer rule covers the message; this covers the commit object. A session once
## wrote another user.name and user.email into the shared .git/config, and every commit made after it
## carried that identity into four open PRs, one of them already in a batch gate. The accepted addresses
## are held as sha256 of the lower-cased address, so this public file spells none of them.
##   OWNER_EMAIL_SHA256           author and committer of every commit here
##   WEB_COMMITTER_EMAIL_SHA256   GitHub's own committer address, on a commit made with its web buttons;
##                                its author must still be the owner
OWNER_EMAIL_SHA256=57deab41e5a1f9d803dc477bebc0b555945afb72b8850cee7b011162d7ab5543
WEB_COMMITTER_EMAIL_SHA256=3c205d8fc749f72977b9331e3179773c315bb1f4860c366de2abe9ec9337730b
email_sha256() { # address -> the sha256 of its lower-cased form
  printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z' |
    { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1
}
## Returns 0 to allow, 1 to refuse. Reads only its arguments. The refusal is posted in public by the
## queue, so it names the commit and the field, never the address.
commit_identity_check() { # object author-email committer-email
  local bad="" c
  [ "$(email_sha256 "$2")" = "$OWNER_EMAIL_SHA256" ] || bad="author"
  c="$(email_sha256 "$3")"
  [ "$c" = "$OWNER_EMAIL_SHA256" ] || [ "$c" = "$WEB_COMMITTER_EMAIL_SHA256" ] || bad="${bad:+$bad and }committer"
  [ -z "$bad" ] && return 0
  printf "  REFUSE: %s has a foreign %s address: every commit here is authored and committed under the\n" "$1" "$bad"
  printf "          owner's identity (#1333). Read it with git show -s --format=fuller, fix user.name and\n"
  printf "          user.email (git config --show-origin user.email), and re-make the commit with\n"
  printf "          git commit --amend --reset-author, or git rebase --exec with it for several.\n"
  return 1
}

# Authority and the pin — rationale

Why the compiler answers to a tagged spec release, and what the pin does and does not claim.

Moved verbatim from `AGENTS.md` (#1130). `AGENTS.md` states each rule briefly; this file is the full
text, with the reasons, measurements and history. Line citations are as of the move.

## Authority

- This is the canonical self-hosted Alatyr compiler. The language specification is the source of truth;
  the compiler conforms to it, never the reverse.
- Decide language questions in the specification before changing `src/`. If the specification is silent,
  stop and get the decision recorded; do not infer semantics from current behavior.
- **The pin.** This repository is answerable to the specification revision `src/spec_revision.al` names
  (**1.6.0**, tag `v1.6.0`, `01c75ab`, when this text was written). The pin names a TAGGED RELEASE and
  never a moving branch head: one number says what a range
  and two hashes used to, and the tag is what makes a citation resolve to exact text. It moved several
  revisions in one step, because the first candidates were tagged carrying defects an independent review
  found after each tag was pushed — a contradiction in Functions §1.4 over whether a heterogeneous
  `ptr`↔`usize` binding is admissible, and a derived `Pointer` walk whose mechanism was named as
  something outside the lattice. Both are resolved in the revision pinned here, which is the first of
  them that describes a mechanism the reference implementation can actually have. A tag is never
  rewritten, so earlier revisions stay citable; this tree answers to the one above.
- The pin records what the compiler is **answerable to**, not what it has already implemented: the tree
  may lag it, and each gap is an open issue. The number the compiler *reports* lives in
  `src/spec_revision.al` and is printed by `alatyr version` beside its own version, per TOOL-21
  (#1000); `scripts/spec_pin_check.sh` refuses a tree where that constant and the prose statements of
  it — README.md, this bullet, `scripts/package_cli_test.sh`'s expected `--version` line, and
  `seed/VERSION`'s CURRENT SEED pin note — drift apart. Move the pin only in a separate, explicit
  commit; never silently update it in a feature. Cite specification
  anchors, chapter sections, or issue numbers. Repository workstream tags are search tags, not
  specification citations.

## Moving the pin

One PR of its own, with no feature in it (#1522 and #2063 are the pattern):

1. Read the release's changelog, `v<old>..v<new>`. For every rule the tree does not meet, open an issue
   (or relabel its `spec-next` one) with the label `spec-<new>`, a program, and what is observed and due.
2. Add one line per such issue to `scripts/known-deviations.issues.tsv`: issue, rule, observable
   difference, and `rows` when `scripts/known-deviations.tsv` has rows under it, else `none`. Overview §6
   requires the revision to publish this list; the 1.9.0 move (#1522) forgot it (#1644).
3. Move `src/spec_revision.al` and the prose copies `scripts/spec_pin_check.sh` compares.

`scripts/land.sh` PHASE 2 refuses a PR that changes `src/spec_revision.al` while an open issue labelled
`spec-<major>.<minor>.<patch>` has no line in the table (`spec_pin_check.sh --deviations`). It asks for
every released revision, so a gap an earlier move left is found too. Whether the label is on every unmet
rule is step 1's judgement; no script can check it.

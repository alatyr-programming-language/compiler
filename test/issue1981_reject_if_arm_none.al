## e2e / issue #1981 — a variant constructor through an unapplied type-function in an `if` arm whose
## value feeds an inferred binding.
##
## Comptime §3.3 (CT-15): the slot reaches a constructor through the arms of an `if`, and so does its
## absence; the other arm's written type is no slot. A located Semantic diagnostic at the constructor.
##
## Parent `76b3d031` (x86_64, omen): `check` rc 0, built and ran to 42 where a refusal was due.
main := fn() -> u64 {
  c := true
  x := if c { Option.None } else { Option(u64).Some(1) }
  42
}
## expect: reject "takes its type arguments from the slot" "at line 10"

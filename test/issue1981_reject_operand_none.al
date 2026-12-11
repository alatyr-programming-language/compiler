## e2e / issue #1981 — a variant constructor through an unapplied type-function, as an operator's operand.
##
## Comptime §3.3 (CT-15): an operand of an operator is no slot, so `Option.None` beside `o` does not take
## `o`'s type; writing `Option(u64).None` is the well-formed spelling (issue1981_slot_controls).
##
## Parent `59c10c9e` (x86_64, omen): `check` rc 0, built and ran to 42 where a refusal was due.
main := fn() -> u64 {
  o : Option(u64) = Option.Some(7)
  if o == Option.None { return 1 }
  42
}
## expect: reject "takes its type arguments from the slot" "at line 9"

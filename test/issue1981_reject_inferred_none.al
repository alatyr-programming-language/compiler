## e2e / issue #1981 — a variant constructor through an unapplied type-function, in an inferred binding.
##
## Comptime §3.3 (CT-15): an inferred binding is no slot, so `Option.None` there takes its type arguments
## from its own arguments, and it has none: a located Semantic diagnostic naming the type-function.
##
## Parent `59c10c9e` (x86_64, omen): `check` rc 0, built and ran to 42 where a refusal was due.
main := fn() -> u64 {
  a := Option.None
  42
}
## expect: reject "takes its type arguments from the slot" "at line 8"

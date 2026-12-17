## e2e / issue #1981 — a variant constructor through an unapplied type-function as the argument of
## another such constructor, in an inferred binding.
##
## Comptime §3.3 (CT-15): the outer constructor has no slot, so its component's type is not fixed and
## the inner `Option.None` has no type to take either: a located Semantic diagnostic.
##
## Parent `76b3d031` (x86_64, omen): `check` rc 0, built and ran to 42 where a refusal was due.
main := fn() -> u64 {
  x := Option.Some(Option.None)
  42
}
## expect: reject "takes its type arguments from the slot" "at line 9"

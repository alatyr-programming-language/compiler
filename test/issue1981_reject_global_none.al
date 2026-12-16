## e2e / issue #1981 — a variant constructor through an unapplied type-function in a module-level
## inferred binding.
##
## Comptime §3.3 (CT-15): an inferred binding is no slot at module level as in a body, so `Option.None`
## there has no type to take: a located Semantic diagnostic.
##
## Parent `76b3d031` (x86_64, omen): `check` rc 0, built and ran to 42 where a refusal was due.
G := Option.None
main := fn() -> u64 {
  42
}
## expect: reject "takes its type arguments from the slot" "at line 8"

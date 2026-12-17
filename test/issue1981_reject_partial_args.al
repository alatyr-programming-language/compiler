## e2e / issue #1981 — a variant constructor through an unapplied type-function whose arguments leave a
## type argument undetermined, in an inferred binding.
##
## Comptime §3.3 (CT-15): with no slot the type arguments come from the constructor's own arguments.
## `Ok(T)` names `T` of `Result(T, E)` and nothing names `E`: a located Semantic diagnostic.
##
## Parent `76b3d031` (x86_64, omen): `check` rc 0, built and ran to 42 where a refusal was due.
main := fn() -> u64 {
  x := Result.Ok(5)
  42
}
## expect: reject "takes its type arguments from the slot" "at line 9"

## e2e / issue #1981 — a variant constructor through an unapplied type-function at a generic callee's
## parameter whose type names a type parameter the call has not written.
##
## Comptime §3.3 (CT-15): such a parameter is no slot; the slot rule never feeds a generic function's
## own inference, so `Option.None` there has no type to take: a located Semantic diagnostic.
##
## Parent `76b3d031` (x86_64, omen): `check` rc 0, built and ran to 42 where a refusal was due.
id := fn(T : type, v : T) -> T { v }
main := fn() -> u64 {
  o := id(Option.None)
  42
}
## expect: reject "takes its type arguments from the slot" "at line 10"

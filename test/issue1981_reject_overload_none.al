## e2e / issue #1981 — a variant constructor through an unapplied type-function, as an overload set's argument.
##
## Comptime §3.3 (CT-15): a parameter of an overload set (Functions §1.4) is no slot; the call is resolved
## by its argument types only, so `Option.None` has no type to take: a located Semantic diagnostic.
##
## Parent `59c10c9e` (x86_64, omen): `check` rc 0, built and ran to 42 where a refusal was due.
g := fn(o : Option(u64)) -> u64 { 42 }
g := fn(o : Option(u8), x : u8) -> u64 { 7 }
main := fn() -> u64 {
  g(Option.None)
}
## expect: reject "takes its type arguments from the slot" "at line 10"

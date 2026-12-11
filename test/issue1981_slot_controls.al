## e2e / issue #1981 — the slots CT-15 names still type an unapplied variant constructor.
##
## Comptime §3.3 (CT-15): a binding's annotation, an assignment's place, a parameter of a single
## declaration, a constructor component, `return` and the body's final expression through `if` arms
## are slots; with no slot, a constructor whose arguments determine the type (`Option.Some(n)`) and a
## written `Option(u64).None` stay well-formed. Each runs on the parent and must keep running.
S := struct { o : Option(u64) }
one := fn(o : Option(u64)) -> u64 {
  match o {
    Option::Some(v) => { v }
    Option::None => { 0 }
  }
}
pick := fn(c : bool) -> Option(u64) {
  if c { return Option.None }
  if c { Option.None } else { Option.Some(9) }
}
main := fn() -> u64 {
  mut a : Option(u64) = Option.None
  a = Option.None
  s := S(o = Option.None)
  n : u64 = 30
  b := Option.Some(n)
  w := Option(u64).None
  one(Option.None) + one(b) + one(pick(false)) + one(a) + one(s.o) + one(w) + 3
}
## expect: run 42

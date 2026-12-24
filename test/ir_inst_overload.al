## #1994 slice 5 (docs/ir.md §7.2 slice 6): an instance of a member of a generic overload set is built by
## the shared IR and defined under the label legacy gives it, `emit_generic_label` plus the member's
## per-signature suffix (`emit_generic_sig_suffix`, #472). Its callers here are legacy (an IR-built call
## to an overload set is still refused, `ECallOverload`), so a label that drifted from the legacy one
## would not link, and a member bound to the wrong body answers its own code.
##   * `pick`: three members, two of one arity told apart by a struct parameter, the third longer,
##     each at two instances (`u64`, `u8`);
##   * `tag`: two members, one taking an enum, one a struct. The enum comes from a typed local and
##     as a literal, whose type is `E` too, also spelled through the alias `F` (Functions §1.4,
##     Declarations §1.3; it took the last-declared member, #2134);
##   * a parameter spelled with no type parameter is the same in every instance, so a struct or enum
##     one arrives as a plain function's aggregate parameter (the address of a caller-owned copy).
## Each row is its own function, so one the IR does not take leaves the others measured; 42 when all hold.
A := struct { x : u64 }
B := struct { p : u64, y : u64 }
E := enum { One(u64), Two(u64, u64) }
F := E
pick := fn(T : type, a : A) -> u64 { a.x }
pick := fn(T : type, b : B) -> u64 { b.p * 10 + b.y }
pick := fn(T : type, b : B, k : T) -> T { k }
tag := fn(T : type, e : E) -> u64 {
  match e {
    One(v) => { v }
    Two(u, w) => { u * 10 + w }
  }
}
tag := fn(T : type, a : A) -> u64 { a.x + 100 }
picks := fn() -> u64 {
  if pick(u64, A(x = 3)) != 3 { return 10 }
  if pick(u64, B(p = 4, y = 2)) != 42 { return 11 }
  if pick(u8, A(x = 5)) != 5 { return 12 }
  if pick(u8, B(p = 1, y = 7)) != 17 { return 13 }
  if pick(u64, B(p = 9, y = 9), 6) != 6 { return 14 }
  if pick(u8, B(p = 9, y = 9), 8) != 8 { return 15 }
  0
}
tags := fn() -> u64 {
  e1 : E = E.One(7)
  e2 : E = E.Two(2, 3)
  if tag(u64, e1) != 7 { return 16 }
  if tag(u64, e2) != 23 { return 17 }
  if tag(u64, E.One(7)) != 7 { return 19 }
  if tag(u64, E.Two(2, 3)) != 23 { return 20 }
  if tag(u64, F.One(7)) != 7 { return 21 }
  if tag(u64, A(x = 1)) != 101 { return 18 }
  0
}
main := fn() -> u64 {
  r := picks() + tags()
  if r != 0 { return r }
  42
}
## expect(x86_64): run 42

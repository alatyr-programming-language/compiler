## #2367, Comptime §8.2 — a comptime `match` used as a condition is the value of the FIRST arm that covers the
## type. The fold answered "is the first arm's case the type's case" and never read an arm's value, so a
## negated test, a test below the first arm and a wildcard came out inverted.
S := struct { a : u64 }
E := enum { A, B }
## One digit per form: the negated test, the test below the first arm, the wildcard that is always true.
arms := fn(T : type, v : T) -> u64 {
  mut r : u64 = 0
  comptime if (match typeinfo(T) { Struct(_) => false; _ => true }) { r = r + 100 }
  comptime if (match typeinfo(T) { Struct(_) => false; Enum(_) => true; _ => false }) { r = r + 10 }
  comptime if (match typeinfo(T) { Struct(_) => true; _ => true }) { r = r + 1 }
  r
}
main := fn() -> u64 {
  if arms(S, S(a = 1)) != 1 { return 1 }
  if arms(E, E.A) != 111 { return 2 }
  if arms(u16, 1) != 101 { return 3 }
  42
}
## expect: run 42

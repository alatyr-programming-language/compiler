## Issue #1244 — `char(n)` in a function that also handles a function value. Such a function is built by the
## path that resolves a call by its name, and with no `base::char` in the program `char(…)` became a call of
## `<module>__char`: the parent stops at the linker. Stdlib appendix §3.2: `char(n)` is the prelude's
## conversion, so the name alone loads its module.
##
## A run-time operand and a literal one, the function passed on and bound to a name; each wrong step
## returns its own code.
holds := fn(c : char, f : fn(char) -> bool) -> bool { f(c) }
is_b := fn(c : char) -> bool { u32(c) == 98 }
main := fn() -> u64 {
  mut n : u32 = 97
  n = n + 1
  if not holds(char(n), is_b) { return 1 }
  if not holds(char(98), is_b) { return 2 }
  if holds(char(n + 1), is_b) { return 3 }
  f := is_b
  if f(char(n)) { 42 } else { 4 }
}
## expect: run 42

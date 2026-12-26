- **A call through an alias of a function is the call of that function** (#2156, Modules §4.1). With
  `mk2 := m::mk`, `v := mk2()` read a struct result as a scalar and gave wrong fields or a crash; with
  `z := loc`, `z(4).b` read 0 and `v := z(4)` did not link. The checker now writes the function's path into
  the call, so every backend sees `m::mk()`. A local of the alias's name hides it only until its block ends
  (Declarations §6.1). The call is checked like a direct one, with its refusals. Two more calls are refused
  with their line: one whose function a local hides, and one with named arguments. A call
  through an alias or a path (`m::f(6)`) now takes the callee's default for an argument it leaves out; it
  read whatever the register held. An alias of a type is no longer taken for a function of that name.
  Among overloads, an integer literal no longer selects a `bool` parameter, and a parameter whose type is an
  alias takes a literal as the type itself does: `f(6)` over `f(b : bool)` and `f(n : u64, k : u64 = 3)`
  answered the first and is 9 (Functions §1.4, §5.1).

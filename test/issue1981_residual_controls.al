## e2e / issue #1981 — the forms next to the refused residual positions stay well-formed.
##
## Comptime §3.3 (CT-15): arguments that determine every type argument (`Option.Some(n)`), written type
## arguments (`Result(u64, u8).Ok(5)`, `id(Option(u64), …)`), a generic callee's parameter whose type
## names no type parameter, an annotated module-level binding, and an `if` whose value fills an
## annotation. Each must stay well-formed and pass `check` (the property CT-15 is about). The exit value
## is not asserted: the generic `Option`/`Result` instances are #1191 aggregate-enum stubs that trap on
## the twins and wasm, so the fixture registers `check_accept`, not a run. `G` is declared and not read:
## reading an immutable module-level enum global is the separate defect family of #671 / #1997.
G : Option(u64) = Option.None
id := fn(T : type, v : T) -> T { v }
first := fn(T : type, a : T, o : Option(u64)) -> T { a }
one := fn(o : Option(u64)) -> u64 {
  match o {
    Option::Some(v) => { v }
    Option::None => { 0 }
  }
}
main := fn() -> u64 {
  c := false
  n : u64 = 20
  a := Option.Some(n)
  r := Result(u64, u8).Ok(5)
  k : u64 = match r {
    Result::Ok(v) => { v }
    Result::Err(_e) => { 0 }
  }
  b : Option(u64) = if c { Option.None } else { Option.Some(10) }
  w := id(Option(u64), Option.None)
  f : u64 = first(u64, 4, Option.None)
  one(a) + k + one(b) + one(w) + f + 3
}
## expect: accept

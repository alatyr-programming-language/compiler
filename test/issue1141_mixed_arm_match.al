## Issue #1141 / Grammar §3.7, Control Flow §5.3 — each arm of a `match` chooses a block or a bare
## expression for itself, in the tail of a function and in a statement alike.
## expect: run 42
block_first := fn(x : usize) -> usize {
  match x {
    1 => { 42 }
    _ => 1
  }
}
bare_first := fn(x : usize) -> usize {
  match x {
    0 => 1
    _ => { 42 }
  }
}
two := fn(x : Result(u64, u8)) -> u64 {
  match x {
    Result::Ok(v) => { n : u64 = 40 ; n + v }
    Result::Err(_) => 1
  }
}
E := enum { A, B, C }
stmt := fn(a : E, b : E) -> u64 {
  mut n : u64 = 0
  match a {
    A => match b {
      A => { n = 1 }
      _ => { }
    }
    B => if n == 0 { n = 5 }
    C => { n = 9 }
  }
  n
}
main := fn() -> u64 {
  if block_first(1) != 42 or block_first(2) != 1 { return 1 }
  if bare_first(1) != 42 or bare_first(0) != 1 { return 2 }
  if two(Result(u64, u8).Ok(2)) != 42 or two(Result(u64, u8).Err(3)) != 1 { return 3 }
  if stmt(E.A, E.A) != 1 or stmt(E.A, E.B) != 0 { return 4 }
  if stmt(E.B, E.A) != 5 or stmt(E.C, E.A) != 9 { return 5 }
  42
}

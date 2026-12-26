## Issue #1149 / Grammar §3.1, §3.7, Control Flow §3 — a branch of a value `match` or `if` is a block of
## any length: its value is its final expression, and a branch that diverges gives none. The parent read
## one expression and took the rest of the block for what follows the construct (a parse error far below).
## expect: run 42
several := fn(x : Option(u64)) -> u64 {
  y := match x {
    Some(c) => {
      c
    }
    None => {
      z := 1
      z
    }
  }
  y
}
leaves := fn(x : Option(u64)) -> u64 {
  y := match x {
    Some(c) => { c }
    None => {
      z := 1
      return z
    }
  }
  y + 1
}
chain := fn(b : bool, n : u64) -> u64 {
  a := if b {
    t := n + 1
    t * 2
  } else if n == 7 {
    return 5
  } else {
    3
  }
  c := { k := a ; k + 1 }
  c
}
in_loop := fn(n : u64) -> u64 {
  mut s : u64 = 0
  mut i : u64 = 0
  while i < n {
    i += 1
    v := match i {
      1 | 2 => {
        q := i * 10
        q
      }
      3 => { continue }
      6 => { break }
      _ => i
    }
    s += v
  }
  s
}
nested := fn(c : u64) -> u64 {
  y := if c != 0 {
    k := match c { 1 => { w : u64 = 10 ; w } ; _ => { return 7 } }
    k + 1
  } else {
    unchecked { 3 + 4 }
  }
  y + 1
}
main := fn() -> u64 {
  if several(Option(u64).Some(41)) != 41 { return 1 }
  if several(Option(u64).None) != 1 { return 2 }
  if leaves(Option(u64).Some(8)) != 9 { return 3 }
  if leaves(Option(u64).None) != 1 { return 4 }
  if chain(true, 11) != 25 { return 5 }
  if chain(false, 7) != 5 { return 6 }
  if chain(false, 1) != 4 { return 7 }
  if in_loop(9) != 39 { return 8 }
  if nested(1) != 12 { return 9 }
  if nested(2) != 7 { return 10 }
  if nested(0) != 8 { return 11 }
  42
}

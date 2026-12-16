## e2e — Tooling §4.3.3 and TOOL-23 at spec 1.15.0, for `fmt`'s `match` layout (#1551). A
## one-line-eligible `match` (every arm body one expression, bare or braced, no `comptime for` arm
## template) is written `match x { p1 => e1; p2 => e2 }` when it fits in 100 columns. Arms are
## separated by `; `, never `,`, which SYN-8 makes a Parse error. When it does not fit, it is wrapped
## one arm per line with no separator, and a braced arm body becomes a three-line block. Every other
## `match` is always wrapped. An arm body keeps the form it was written in: fmt neither adds nor drops
## its braces. Each check returns its own code (100..107) on a wrong value, so a layout that changed
## what the program computes cannot reach 42.
## expect: run 42
Shade := enum { Red, Green, Blue }

bump := fn(p : ptr(mut u64), by : u64) {
  deref(p) = deref(p) + by
}

joined := fn(s : Shade) -> u64 {
  x : u64 = match s {
    Shade.Red => 1
    Shade.Green => 2
    Shade.Blue => 3
  }
  x
}

braced := fn(o : Option(u64)) -> u64 {
  return match o { None => { 0 }; Some(v) => { v } }
}

mixed := fn(s : Shade) -> u64 {
  y : u64 = match s { Shade.Red | Shade.Green => 10; Shade.Blue => { 20 } }
  y
}

overflowing := fn(s : Shade) -> u64 {
  w : u64 = match s { Shade.Red => 1000000000000000001 + 1000000000000000002; Shade.Green => 2000000000000000000; Shade.Blue => { 3 } }
  w
}

stmt_eligible := fn(o : Option(u64)) -> u64 {
  mut acc : u64 = 0
  match o {
    None => { bump(ptr(mut acc), 4) }
    Some(v) => { bump(ptr(mut acc), v) }
  }
  acc
}

stmt_not_eligible := fn(s : Shade) -> u64 {
  mut r : u64 = 0
  match s { Shade.Red => { r = 7 }; Shade.Green => { r = 8 }; Shade.Blue => { r = 9 } }
  r
}

main := fn() -> u64 {
  if joined(Shade.Green) != 2 { return 100 }
  if braced(Option.Some(5)) != 5 { return 101 }
  if braced(Option.None) != 0 { return 102 }
  if mixed(Shade.Green) != 10 { return 103 }
  if mixed(Shade.Blue) != 20 { return 104 }
  if overflowing(Shade.Blue) != 3 { return 105 }
  if stmt_eligible(Option.Some(5)) != 5 { return 106 }
  if stmt_not_eligible(Shade.Blue) != 9 { return 107 }
  return 42
}

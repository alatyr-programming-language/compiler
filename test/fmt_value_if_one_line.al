## e2e — Tooling §4.3.3 and TOOL-24 at spec 1.15.0, for `fmt`'s value-`if` layout (#1552). A
## value-`if` whose every branch, through each `else if` link, holds one expression is
## one-line-eligible. It is written `if c { a } else if c2 { b } else { d }` when the line fits in 100
## columns, and a line of exactly 100 fits. Otherwise it takes the statement-`if` shape: each branch on
## its own lines one level deeper, `} else {` and `} else if c2 {` on the line closing the previous
## branch, the chain flat. The
## outermost construct wraps first. A value-`if` that overflows is wrapped as a whole, never broken
## inside a branch's operator chain. Its condition is broken after each operator only when the `if` line
## still overflows. A value-`if` that is not eligible keeps the block layout. Each check returns its own
## code (100..108) on a wrong value.
## expect: run 42
cond_long_name_here := fn(n : u64) -> bool {
  n > 3
}

joined := fn(c : bool) -> u64 {
  b : u64 = if c {
    5
  } else {
    6
  }
  b
}

chain_joined := fn(n : u64) -> u64 {
  d : u64 = if n == 0 { 1 } else if n == 1 { 2 } else { 3 }
  d
}

overflowing := fn(n : u64) -> u64 {
  z : u64 = if cond_long_name_here(n) { 3000000000000000000 } else { 4000000000000000000 + 10000000 }
  z % 1000
}

at_the_limit := fn(n : u64) -> u64 {
  y : u64 = if cond_long_name_here(n) { 3000000000000000000 } else { 4000000000000000000 + 1000000 }
  y % 1000
}

chain_overflowing := fn(n : u64) -> u64 {
  e : u64 = if n == 0 { 1000000000000000001 } else if n == 1 { 1000000000000000002 } else { 1000000000000000003 }
  e % 10
}

long_condition := fn(alpha_counter : u64, bravo_counter : u64, charlie_counter : u64, delta_counter : u64) -> u64 {
  if alpha_counter == 1 and bravo_counter == 1 and charlie_counter == 1 and delta_counter == 1 and alpha_counter != 9 { 42 } else { 1 }
}

branch_match := fn(o : Option(u64), c : bool) -> u64 {
  g : u64 = if c { match o { None => 1000000000000000000; Some(v) => v + 1000000000000000000 } } else { 7 }
  g % 100
}

not_eligible := fn(c : bool) -> u64 {
  if c {
    x : u64 = 30
    x + 1
  } else {
    2
  }
}

main := fn() -> u64 {
  if joined(false) != 6 { return 100 }
  if chain_joined(1) != 2 { return 101 }
  if overflowing(9) != 0 { return 102 }
  if chain_overflowing(1) != 2 { return 103 }
  if long_condition(1, 1, 1, 1) != 42 { return 104 }
  if branch_match(Option.Some(5), true) != 5 { return 105 }
  if not_eligible(true) != 31 { return 106 }
  if overflowing(1) != 0 { return 107 }
  if at_the_limit(1) != 0 { return 108 }
  return 42
}

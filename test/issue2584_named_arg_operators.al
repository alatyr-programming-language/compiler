## #2584 / Functions §5.1, §5.4: an operation of the language on values that cannot change shows nothing when it
## cannot trap, so its order beside a default is not seen. A comparison, `and`, `or`, `not`, a bitwise operation, a
## conversion to a wider type, a division by a literal and an operation inside `unchecked` are such.
## A `mut` local is no less fixed beside a default, which cannot reach it. Each call was refused.
seven := fn() -> u64 { 7 }
num := fn(a : u64 = seven(), b : u64) -> u64 { a * 10 + b }
flag := fn(a : u64 = seven(), b : bool) -> u64 { if b { a * 10 + 2 } else { a } }
Pt := struct { x : u64, y : u64 }

main := fn() -> u64 {
  n : u64 = 2
  m := 2
  c : char = 'A'
  h : f64 = 1.5
  yes := true
  small : u32 = 2
  if flag(b = n == 2) != 72 { return 1 }
  if flag(b = n < 5) != 72 { return 2 }
  if flag(b = c != 66) != 72 { return 3 }
  if flag(b = h < 2.0) != 72 { return 4 }
  if flag(b = n > 1 and yes) != 72 { return 5 }
  if flag(b = not yes) != 7 { return 6 }
  if num(b = u64(small)) != 72 { return 7 }
  if num(b = n & 3) != 72 { return 8 }
  if num(b = m | 0) != 72 { return 9 }
  if num(b = n / 1) != 72 { return 10 }
  if num(b = unchecked (n + 1)) != 73 { return 11 }
  if num(b = if m == 2 { 2 } else { 3 }) != 72 { return 12 }
  p : Pt = Pt(x = 4, y = 5)
  if flag(b = p.x >= 9 or p.y == 5) != 72 { return 13 }
  mut v : u64 = 2
  v = v + 1
  if num(b = v) != 73 { return 14 }
  mut q : Pt = Pt(x = 1, y = 3)
  q.x = 2
  if num(b = q.x) != 72 { return 16 }
  mut s : u64 = 0
  for i in 0..n { s = s + num(b = u64(i)) }
  if s != 141 { return 15 }
  42
}
## expect: run 42

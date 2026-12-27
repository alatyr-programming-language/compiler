## The ninth and later arguments of a call between two IR-built functions (`aarch64-ir`, #2189): each in its
## own stack slot, the ninth at the callee's entry `sp`. One, two and three stack arguments (odd counts
## take a pad slot), narrow and negative ones, a `str` (one word, the address of its pair) in the last
## register, a call whose stack arguments are themselves such calls, and a two-word struct result.
Pr := struct { lo : u64, hi : u64 }
## Each position has its own weight, so a swapped or shifted slot changes the sum.
n9 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64) -> u64 {
  a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + 7 * g + 8 * h + 9 * i
}
## two stack arguments, narrow: `i` a byte, `j` a negative 32-bit value
n10 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u8, j : i32) -> u64 {
  mut s : u64 = a + b + c + d + e + f + g + h + u64(i)
  if j < 0 { s = s + u64(0 - j) }
  s
}
## three stack arguments and a struct result
n11 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64, j : u64, k : u64) -> Pr {
  Pr(lo = a + b + c + d + e + f + g + h, hi = i + 10 * j + 100 * k)
}
## `s` is the eighth word, `z` the ninth
split := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, s : str, z : u64) -> u64 {
  a + b + c + d + e + f + g + s.len * 10 + z
}
main := fn() -> u64 {
  ## 1 + 2 + … + 8 + 9 * 7 = 99
  if n9(1, 1, 1, 1, 1, 1, 1, 1, 7) != 99 { return 1 }
  ## 8 + 200 + 5 = 213
  if n10(1, 1, 1, 1, 1, 1, 1, 1, 200, 0 - 5) != 213 { return 2 }
  p := n11(1, 2, 3, 4, 5, 6, 7, 8, 1, 2, 3)
  if p.lo != 36 or p.hi != 321 { return 3 }
  ## 7 + 30 + 4 = 41
  if split(1, 1, 1, 1, 1, 1, 1, "abc", 4) != 41 { return 4 }
  ## 8 + 45 + 13 = 66
  if n10(1, 1, 1, 1, 1, 1, 1, 1, u8(n9(1, 1, 1, 1, 1, 1, 1, 1, 1)), 0 - 13) != 66 { return 5 }
  42
}
## expect: run 42

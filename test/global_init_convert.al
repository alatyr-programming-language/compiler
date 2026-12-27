## e2e (#2579) — a scalar module value starts at its initializer's value, whatever constant expression
## that is: a conversion, a narrow or signed one, a comparison, an `if`, a constant declared further
## down. `mut a := u64(5)` started at zero on x86_64 with no diagnostic.
## Every check adds its own bit; `main` answers 42 when all of them are set.
mut a := u64(5)
mut b : u64 = u8(200)
mut c := i32(-7)
mut d := u64(17) / u64(5)
mut e := i64(-17) % i64(5)
mut f : u64 = LATE + 1
mut g : u8 = unchecked (u8(200) + u8(100))
mut h := 1 < 2
mut i := if LATE == 9 { u64(11) } else { u64(12) }
mut j := shl(u64(1), u64(5))
mut k : u64 = "abc".len
mut l := size(u32)
mut top := i32(2147483647)
kept := u64(6)
LATE := u64(9)

bit := fn(ok : bool, n : u64) -> u64 { if ok { n } else { 0 } }
low := fn() -> u64 {
  bit(a == 5, 1) + bit(b == 200, 2) + bit(i64(c) == -7, 4) + bit(d == 3, 8) + bit(e == -2, 16) + bit(f == 10, 32)
}
high := fn() -> u64 {
  bit(u64(g) == 44, 1) + bit(h, 2) + bit(i == 11, 4) + bit(j == 32, 8) + bit(k == 3, 16) + bit(l == 4 and kept == 6, 32)
}
main := fn() -> u64 {
  if low() != 63 { return 1 }
  if high() != 63 { return 2 }
  a = a + 1
  if a != 6 { return 3 }
  ## A store wraps at the type the initializer gave the value.
  top = unchecked (top + 1)
  if top >= 0 { return 4 }
  42
}
## expect: run 42

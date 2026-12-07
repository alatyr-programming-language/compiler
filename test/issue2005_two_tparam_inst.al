## #2005: in a generic instance with two or three type parameters, each value of a later type parameter
## is typed at ITS OWN argument, not at the first one's. sema bound every type parameter of an instance
## to the first argument (a literal payload pattern on the ordinal, #2051), so `b : B` in `neg(u8, i32, …)`
## read as an 8-bit unsigned value on the default path and under `x86-legacy` alike. With the binding
## right, the shared IR builds these instances (#1994 slice 2) and x86_64 selects them.
##   * `neg(u8, i32)` / `wid(u8, i32)`: the issue's program (a signed compare, an add at i32 width);
##   * `neg(u8, i8)` / `neg(i8, u8)`: same width, opposite signedness, in both orders, so a value read
##     at the other argument's signedness answers the wrong way;
##   * `third(u8, u32, i16)`: the third type parameter, a signed division at its own width.
## Each miss answers its own code; 42 when all hold.
neg := fn(A : type, B : type, a : A, b : B) -> bool { b < 0 }
wid := fn(A : type, B : type, a : A, b : B) -> B { b + 300 }
third := fn(A : type, B : type, C : type, a : A, b : B, c : C) -> C { c / 2 }
main := fn() -> u64 {
  if not neg(u8, i32, 1, -5) { return 1 }
  w : i32 = wid(u8, i32, 1, 100)
  if w != 400 { return 2 }
  if not neg(u8, i8, 200, -1) { return 3 }
  if neg(i8, u8, -1, 200) { return 4 }
  t : i16 = third(u8, u32, i16, 1, 2, -84)
  if t != -42 { return 5 }
  42
}
## expect: run 42

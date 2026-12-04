## Issue #1317 / Types §6.3 — a raw union member has no field name: `m : u64` is the struct spelling.
## The parent accepted it, ran it (9), and `fmt` printed `m,`, after which the program answered 0.
U := union { m : u64, f : f64 }
main := fn() -> u64 {
  u := U(m = 9)
  u.m
}
## expect: reject "raw union member has no field name" "at line 3"

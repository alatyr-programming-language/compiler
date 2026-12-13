## OP-13 (spec 1.15.0, Memory §1.6 "Store"; #2056): a store evaluates its place first, each index check
## at its own operation site (CG-13), then the right-hand side. So in `xs[k].f = side()` with `k` out of
## range the index traps BEFORE `side()` runs; `side()` exiting with 7 first would be the old order.
S := struct { f : u64, g : u64 }
side := fn() -> u64 { exit(7) }
main := fn() -> u64 {
  mut xs : [S; 2] = [S(f = 0, g = 0), S(f = 0, g = 0)]
  k : u64 = 5
  xs[k].f = side()
  return 1
}
## expect: trap

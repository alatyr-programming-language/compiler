## #2282 (Memory §5.9): `forget(x)` discharges the obligation to consume `x` and runs nothing. The shared IR refused
## the function that calls it as `call: built-in or intrinsic callee`.
Lease := @owning struct { id : u64, n : u64 }

drop_lease := fn(a : Lease) -> u64 {
  n := a.id + a.n
  forget(a)
  n
}

main := fn() -> u64 {
  b := Lease(id = 1, n = 1)
  forget(b)
  drop_lease(Lease(id = 40, n = 2))
}
## expect: run 42

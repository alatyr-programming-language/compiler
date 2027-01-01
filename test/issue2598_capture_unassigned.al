## Memory §6.1 copies a capture into the environment where the closure is built, so an unassigned variable is
## read there (Types §9.4) even when it has a value by the time of the call (#2598).
main := fn() -> u64 {
  mut c : u64
  f := fn(n : u64) -> u64 { return n + c }
  c = 41
  return f(1)
}
## expect: reject "unbound name" "at line 5"

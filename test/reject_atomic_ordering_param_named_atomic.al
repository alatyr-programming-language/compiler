## sema — a parameter named `atomic` is no head of a path: `atomic::load` is the built-in, whose load takes no `release`.
f := fn(p : ptr(mut u64), atomic : bool) -> u64 {
  if atomic { return atomic::load(p, Ordering.release) }
  deref(p)
}
main := fn() -> u64 { mut x : u64 = 42; f(ptr(x), true) }
## expect: reject

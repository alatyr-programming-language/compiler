## #2584 / Functions §5.1: `ptr (mut (v))` hands out the address of `v` like `ptr(mut v)`, and `bump`, the default of
## `a`, changes `v` through it. Only the second spelling was seen, and the call was built.
mut AT : usize = 0
bump := fn() -> u64 {
  ## unchecked-ok: the address `main` stored, of a local that is still live
  p := unchecked bitcast(ptr(mut u64), AT)
  deref(p) = deref(p) + 1
  deref(p)
}
two := fn(a : u64 = bump(), b : u64) -> u64 { a * 10 + b }
main := fn() -> u64 {
  mut v : u64 = 1
  ## unchecked-ok: an address kept as a word
  AT = unchecked bitcast(usize, ptr (mut (v)))
  two(b = v)
}
## expect: reject "leaves parameter `a` to its default, which would run before a written argument" "at line 15"

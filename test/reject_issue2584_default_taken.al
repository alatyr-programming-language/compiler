## #2584 / Functions §5.1, §5.4: a default reaches no local of its caller, unless the caller hands out its address:
## `bump`, the default of `a`, changes `v` through the pointer kept in `AT`.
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
  AT = unchecked bitcast(usize, ptr(mut v))
  two(b = v)
}
## expect: reject "leaves parameter `a` to its default, which would run before a written argument" "at line 15"

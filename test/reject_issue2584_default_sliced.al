## #2584 / Functions §5.1, §5.4: the pointer of a slice reaches the elements of a local array, so the default of `a`
## can change `t[0]` and its order beside the read is seen, though nobody wrote the address of `t`.
mut AT : usize = 0
bump := fn() -> u64 {
  ## unchecked-ok: the address `main` stored, of an array that is still live
  p := unchecked bitcast(ptr(mut u64), AT)
  deref(p) = 9
  1
}
two := fn(a : u64 = bump(), b : u64) -> u64 { a * 10 + b }
main := fn() -> u64 {
  mut t : [u64; 2] = [1, 2]
  s := t[0..2]
  ## unchecked-ok: an address kept as a word
  AT = unchecked bitcast(usize, s.ptr)
  two(b = t[0])
}
## expect: reject "leaves parameter `a` to its default, which would run before a written argument" "at line 16"

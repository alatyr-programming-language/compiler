## #1296 / Stdlib appendix §6: `vec::at` of a `Vec(Option(u64))` bound to an annotated local is the
## element pushed, `Some(40)`, so the program answers 40 + 2. x86_64 once read back the wrong payload.
vec := alloc::vec
sys_mmap := @abi(syscall) fn(num : usize, addr : usize, len : usize, prot : usize, flags : usize, fd : usize, off : usize) -> isize
main := fn() -> u64 {
  r := unchecked sys_mmap(std::sysno::MMAP, 0, 65536, 3, 34, bitcast(usize, 0 - 1), 0)
  mut ar := arena_over(unchecked bitcast(ptr(mut bits8), bitcast(usize, r)), 65536)
  mut v := vec::new(Option(u64), ptr(ar))
  p0 := vec::push(Option(u64), v, Option(u64).Some(40))
  a : Option(u64) = vec::at(Option(u64), ptr(v), 0)
  match a { Option::Some(x) => { x + 2 }; Option::None => { 100 } }
}
## expect(x86_64): run 42

## The root declares its own `S`, with another layout, beside `geo::S`.
S := struct { q : u64, a : u64, b : u64 }
sys_mmap := @abi(syscall) fn(num : usize, addr : usize, len : usize, prot : usize, flags : usize, fd : usize, off : usize) -> isize
main := fn() -> u64 {
  r := unchecked sys_mmap(std::sysno::MMAP, 0, 65536, 3, 34, bitcast(usize, 0 - 1), 0)
  mut ar := arena_over(unchecked bitcast(ptr(mut bits8), bitcast(usize, r)), 65536)
  mut v := alloc::vec::new(geo::S, ptr(ar))
  alloc::vec::push(geo::S, v, geo::S(a = 40, b = 2)).expect("p")
  local := S(q = 7, a = 1, b = 1)
  e := alloc::vec::at(geo::S, ptr(v), 0)
  if local.q != 7 { return 1 }
  e.a + e.b
}
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject

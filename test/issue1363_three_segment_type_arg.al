## #1363 / Types §4.5: `alloc::vec::Vec(u64)` spelled with its three-segment path is the same type as
## `Vec(u64)` and is sized as one, so two pushes make the length 2 and the program answers 42. x86_64
## once mis-sized the element.
sys_mmap := @abi(syscall) fn(num : usize, addr : usize, len : usize, prot : usize, flags : usize, fd : usize, off : usize) -> isize
main := fn() -> u64 {
  neg1 : isize = 0 - 1
  r := unchecked sys_mmap(std::sysno::MMAP, 0, 65536, 3, 34, bitcast(usize, neg1), 0)
  bp := unchecked bitcast(ptr(mut bits8), bitcast(usize, r))
  mut ar := arena_over(bp, 65536)
  mut a := alloc::vec::new(u64, ptr(ar))
  alloc::vec::push(u64, a, 1).expect("p")
  mut xs := alloc::vec::new(alloc::vec::Vec(u64), ptr(ar))
  alloc::vec::push(alloc::vec::Vec(u64), xs, a).expect("p")
  alloc::vec::push(alloc::vec::Vec(u64), xs, a).expect("p")
  u64(alloc::vec::len(alloc::vec::Vec(u64), ptr(xs))) + 40
}
## expect(x86_64): run 42

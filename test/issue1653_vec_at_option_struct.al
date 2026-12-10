## #1653 / Stdlib appendix §6: the explicit `alloc::vec::at(Option(S), ptr(v), 0)` and
## `alloc::vec::at(Result(S, u64), ptr(w), 0)` read the whole element, so both answer 40 + 2. x86_64
## once answered 41 for each.
S := struct { a : u64, b : u64 }
sys_mmap := @abi(syscall) fn(num : usize, addr : usize, len : usize, prot : usize, flags : usize, fd : usize, off : usize) -> isize
main := fn() -> u64 {
  r := unchecked sys_mmap(std::sysno::MMAP, 0, 65536, 3, 34, bitcast(usize, 0 - 1), 0)
  mut ar := arena_over(unchecked bitcast(ptr(mut bits8), bitcast(usize, r)), 65536)
  mut v := alloc::vec::new(Option(S), ptr(ar))
  alloc::vec::push(Option(S), v, Option(S).Some(S(a = 40, b = 2))).expect("p")
  o := alloc::vec::at(Option(S), ptr(v), 0)
  x : u64 = match o { Option::Some(s) => s.a + s.b; Option::None => 1 }
  if x != 42 { return x }
  mut w := alloc::vec::new(Result(S, u64), ptr(ar))
  alloc::vec::push(Result(S, u64), w, Result(S, u64).Ok(S(a = 40, b = 2))).expect("p")
  q := alloc::vec::at(Result(S, u64), ptr(w), 0)
  match q { Result::Ok(s) => s.a + s.b; Result::Err(e) => 2 }
}
## expect(x86_64): run 42

## #1914 / Functions §5.3, §5.5 (FN-16): the two disambiguations FN-16 prescribes by naming. Inside
## `alloc::with(amb)`, `dk(k = 42)` names no allocator, so it is elided and takes the ambient, and `k` is
## 42; `g(ar = ptr(mut other), x = 35)` names the allocator, the written intent, and `k` takes its
## default 7, so 35 + 7 = 42. `inner(k = 42)` is reached through `step2`'s own allocator parameter,
## which is the ambient in its body (step 2). The answer is 42 only when all three are.
sys_mmap := @abi(syscall) fn(num : usize, addr : usize, len : usize, prot : usize, flags : usize, fd : usize, off : usize) -> isize
dk := fn(ar : ptr(mut Arena), k : u64 = 7) -> u64 { k }
g := fn(ar : ptr(mut Arena), x : u64, k : u64 = 7) -> u64 { x + k }
step2 := fn(ar : ptr(mut Arena)) -> u64 { dk(k = 42) }
main := fn() -> u64 {
  neg1 : isize = 0 - 1
  r := unchecked sys_mmap(std::sysno::MMAP, 0, 65536, 3, 34, bitcast(usize, neg1), 0)
  bp := unchecked bitcast(ptr(mut bits8), bitcast(usize, r))
  mut amb := arena_over(bp, 32768)
  bq := unchecked bitcast(ptr(mut bits8), bitcast(usize, r) + 32768)
  mut other := arena_over(bq, 32768)
  mut v : u64 = 0
  mut w : u64 = 0
  alloc::with(amb) {
    v = dk(k = 42)
    w = g(ar = ptr(mut other), x = 35)
  }
  s := step2(ptr(mut amb))
  if v == 42 and w == 42 { s } else { 1 }
}
## expect: run 42

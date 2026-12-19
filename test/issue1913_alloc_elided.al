## #1913 / Functions §5.1, §5.5, FN-16: a call elides its allocator whenever the elided reading is the
## only viable one, not only when it is exactly one argument short. Inside `alloc::with(amb)`: `dk()`
## reaches no parameter with a positional argument, so it is elided and `k` takes 7; `g(35)` cannot be
## read with 35 binding `ar` (then `x` is unbound), so it is elided, 35 binds `x` and `k` takes 7; `h()`
## leaves `x` to its default 5 ahead of the allocator. `step2`'s own allocator is the ambient of
## `dk()` in its body (step 2). The answer is 42 only when all four are.
sys_mmap := @abi(syscall) fn(num : usize, addr : usize, len : usize, prot : usize, flags : usize, fd : usize, off : usize) -> isize
dk := fn(ar : ptr(mut Arena), k : u64 = 7) -> u64 { k }
g := fn(ar : ptr(mut Arena), x : u64, k : u64 = 7) -> u64 { x + k }
h := fn(x : u64 = 5, ar : ptr(mut Arena)) -> u64 { x }
step2 := fn(ar : ptr(mut Arena)) -> u64 { dk() }
main := fn() -> u64 {
  neg1 : isize = 0 - 1
  r := unchecked sys_mmap(std::sysno::MMAP, 0, 65536, 3, 34, bitcast(usize, neg1), 0)
  bp := unchecked bitcast(ptr(mut bits8), bitcast(usize, r))
  mut amb := arena_over(bp, 65536)
  mut a : u64 = 0
  mut b : u64 = 0
  mut c : u64 = 0
  alloc::with(amb) {
    a = dk()
    b = g(35)
    c = h()
  }
  s := step2(ptr(mut amb))
  if a == 7 and b == 42 and c == 5 and s == 7 { 42 } else { 1 }
}
## expect: run 42

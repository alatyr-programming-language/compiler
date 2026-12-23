getpid := @abi(syscall) fn(num : usize) -> usize

pub main := fn() -> usize {
  p := unchecked getpid(172)
  if p == 0 { return 1 }
  42
}

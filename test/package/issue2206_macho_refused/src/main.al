getpid := @abi(syscall) fn(num : usize) -> usize

pub main := fn() -> usize {
  p := unchecked getpid(172)
  if p == 0 { return 1 }
  42
}
## Compiled alone (the corpus walk), this is a Linux program; 172 is a call that does not answer 0.
## expect(x86_64): run 42
## expect(aarch64): run 42
## expect(riscv64): run 42

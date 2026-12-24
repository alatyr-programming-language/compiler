## An `@abi(syscall)` declaration (ABI §5) is called like any function: its trampoline is defined under
## the declaration's own label and takes the ordinary convention's arguments. On x86_64 a caller of one
## is built from the shared IR: `put` passes four arguments, `anon` the most there are, seven, the last
## on the stack, and `bad` reads a negative result back as the signed number the declaration names. The
## wasm emitter has no lowering for a system call, so there the program traps (#1186).
sys_write := @abi(syscall) fn(num : usize, fd : usize, buf : usize, n : usize) -> isize
sys_mmap := @abi(syscall) fn(num : usize, addr : usize, len : usize, prot : usize, flags : usize, fd : usize, off : usize) -> isize
sys_munmap := @abi(syscall) fn(num : usize, addr : usize, len : usize) -> isize

put := fn(fd : usize, at : usize, n : usize) -> isize {
  unchecked sys_write(std::sysno::WRITE, fd, at, n)
}
anon := fn(len : usize, fd : usize) -> usize {
  r := unchecked sys_mmap(std::sysno::MMAP, 0, len, 3, 34, fd, 0)
  if r < 0 { return 0 }
  usize(r)
}
drop := fn(at : usize, len : usize) -> bool {
  unchecked sys_munmap(std::sysno::MUNMAP, at, len) == 0
}
bad := fn() -> bool {
  r := put(1000, 0, 1)
  r < 0 and r > -4096
}
main := fn() -> u64 {
  none : usize = 0xffffffffffffffff
  m := anon(4096, none)
  if m == 0 { return 1 }
  p := unchecked bitcast(ptr(mut u64), m)
  if deref(p) != 0 { return 2 }
  deref(p) = 40
  v := deref(p)
  if not drop(m, 4096) { return 3 }
  if not bad() { return 4 }
  if put(1, 0, 0) != 0 { return 5 }
  v + 2
}
## expect: run 42

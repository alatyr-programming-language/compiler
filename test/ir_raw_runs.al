## Epic #1992 — raw machine instructions (Assembly Correspondence §2) are built by the shared IR, one `raw` op for
## each: a run of them beside ordinary code, one inside a branch after a loop, and naked functions (Functions §6.4) that end in
## an instruction or in the text of `asm`.
## expect(x86_64): run 42
forty := @abi(naked) fn() -> u64 {
  movq(rax, 20)
  shlq(rax, 1)
  ret()
}
two := @abi(naked) fn() -> u64 {
  unchecked { asm("movl $2, %eax") }
  unchecked { asm("ret") }
}
beside := fn(a : u64) -> u64 {
  b := a + 1
  movq(rcx, 7)
  unchecked { asm("negq %rcx"); notq(rcx) }
  negq(rcx)
  b + 1
}
leave := fn(c : bool) -> u64 {
  mut n : u64 = 0
  while n < 3 { n = n + 1 }
  if c {
    movq(rdi, 42)
    movq(rax, 60)
    syscall()
  }
  7
}
main := fn() -> u64 {
  if forty() + two() != 42 { return 1 }
  if beside(5) != 7 { return 2 }
  if leave(false) != 7 { return 3 }
  leave(true)
}

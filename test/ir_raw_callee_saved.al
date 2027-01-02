## Epic #1992 — a function whose own instructions write %rbx and %r12..%r15 keeps them for its caller, which the
## x86_64 ABI (`sysv`, ABI appendix §4.1) asks of every framed callee: `named` writes them in instruction
## intrinsics, `text` in the text of `asm`, `early` before a return that is not the last statement. `probe` holds
## a value in each across a call and counts what is left: 10 + 20 + 30 + 40 + 50 for every callee that keeps them.
## expect(x86_64): run 42
@export("rcs_named") named := fn(a : u64) -> u64 {
  b := a + 1
  movq(rbx, 1)
  movq(r12, 1)
  movq(r13, 1)
  movq(r14, 1)
  movq(r15, 1)
  b
}
@export("rcs_text") text := fn(a : u64) -> u64 {
  unchecked { asm("movq $2, %rbx"); asm("movq %rbx, %r12"); asm("movq %rbx, %r13"); asm("movq %rbx, %r14"); asm("movq %rbx, %r15") }
  a
}
@export("rcs_early") early := fn(a : u64) -> u64 {
  if a == a {
    movq(rbx, 3)
    movq(r15, 3)
    return 5
  }
  a
}
probe := @abi(naked) fn(which : u64) -> u64 {
  asm("pushq %rbx")
  asm("pushq %r12")
  asm("pushq %r13")
  asm("pushq %r14")
  asm("pushq %r15")
  movq(rbx, 10)
  movq(r12, 20)
  movq(r13, 30)
  movq(r14, 40)
  movq(r15, 50)
  asm("call rcs_named")
  asm("call rcs_text")
  asm("call rcs_early")
  movq(rax, rbx)
  addq(rax, r12)
  addq(rax, r13)
  addq(rax, r14)
  addq(rax, r15)
  asm("popq %r15")
  asm("popq %r14")
  asm("popq %r13")
  asm("popq %r12")
  asm("popq %rbx")
  ret()
}
main := fn() -> u64 {
  if named(1) != 2 or text(7) != 7 or early(1) != 5 { return 1 }
  if probe(0) != 150 { return 2 }
  42
}

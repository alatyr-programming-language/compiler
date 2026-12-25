## The test runner `alatyr test` links in place of the program's entry (Tooling §4.1; TOOL-5, TOOL-7).
##
## One runner per instruction set, and one report format for all three. The per-package part is data: a
## record for each selected `@test` naming its body, its description and whether it returns a `Result`.
## The code after it is fixed text that walks those records, so it does not grow with the package.
##
## What a run does:
##   - every selected test runs in its own child process, whether or not another test failed;
##   - a child's standard error is captured, and an `Err(message)` is written there by the child itself,
##     so a failure's detail is printed on that failure's own line whatever order the children end in;
##   - what a PASSING test wrote to standard error goes to standard error;
##   - `alatyr test: <p> passed, <f> failed` ends the report, and the exit status is the number of
##     failures, held at 255 because a status is one byte (256 failures must not read as success).
## If no capture file can be made the test still runs, with its standard error left where it was.
(push_str, push_byte, push_int, vec_get, vec_len) := rt
(Decl) := ast
decl_get := lower_ctx::decl_get

## The instruction sets a runner is written for.
pub TestArch := enum { X86_64, Aarch64, Riscv64 }

## Tooling §4.1 — `alatyr test <substring>` selects the tests whose description contains it; the empty
## filter selects every test.
pub test_selected := fn(src : ptr(u8), start : usize, len : usize, filter : str) -> bool {
  if filter.len > len { return false }
  mut i : usize = 0
  while i + filter.len <= len {
    if str_at((src + start + i), filter.len) == filter { return true }
    i += 1
  }
  false
}

## Sema has already held a test's result to nothing or `Result(usize, str)`; this asks which.
test_is_soft := fn(src : ptr(u8), ret_ts : usize, ret_tl : usize) -> bool {
  if ret_tl < 6 { return false }
  str_at((src + ret_ts), 6) == "Result"
}

## A description as `.byte` data, so a quote, a backslash or any UTF-8 byte cannot break the assembly.
emit_desc := fn(in out sb : rt::StrBuf, src : ptr(u8), start : usize, len : usize, ti : usize) {
  push_str(sb, ".Ltestdesc") ; push_int(sb, i64(ti)) ; push_str(sb, ":\n  .byte ")
  if len == 0 { push_byte(sb, 48) }
  desc := str_at((src + start), len)
  mut i : usize = 0
  while i < len {
    if i != 0 { push_str(sb, ", ") }
    push_int(sb, i64(bytes(desc)[i]))
    i += 1
  }
  push_byte(sb, 10)
}

## The runner for the tests of `decls` whose description contains `filter`. `jobs` bounds how many run at
## once on x86_64; the two cross-target runners go one test at a time.
pub emit_test_runner := fn(in out sb : rt::StrBuf, arch : TestArch, decls : ptr(rt::Vec), src : ptr(u8), filter : str, jobs : usize) {
  n := vec_len(deref(decls))
  mut count : usize = 0
  mut i : usize = 0
  ## These two lines come first: `lower::emit_program` knows the test artifact by them and keeps the bodies.
  push_str(sb, ".section .rodata\n.Ltestprefix: .ascii \"test \"\n")
  while i < n {
    d := deref(decl_get(decls, i))
    if d.kind == 5 and test_selected(src, d.name_start, d.name_len, filter) {
      emit_desc(sb, src, d.name_start, d.name_len, i)
      count += 1
    }
    i += 1
  }
  ## One record per test, 32 bytes: body, description, its length, 1 for a `Result` test.
  push_str(sb, "  .balign 8\n.Ltesttab:\n")
  i = 0
  while i < n {
    d := deref(decl_get(decls, i))
    if d.kind == 5 and test_selected(src, d.name_start, d.name_len, filter) {
      push_str(sb, "  .quad __test") ; push_int(sb, i64(i))
      push_str(sb, ", .Ltestdesc") ; push_int(sb, i64(i))
      push_str(sb, ", ") ; push_int(sb, i64(d.name_len))
      if test_is_soft(src, d.ret_ts, d.ret_tl) { push_str(sb, ", 1\n") } else { push_str(sb, ", 0\n") }
    }
    i += 1
  }
  push_str(sb, ".Ltestok: .ascii \": ok\\n\"\n.Ltestsoft: .ascii \": FAIL (soft)\"\n.Ltesttrap: .ascii \": FAIL (trap)\"\n")
  push_str(sb, ".Ltestcolon: .ascii \": \"\n.Ltestnl: .ascii \"\\n\"\n.Ltestsum: .ascii \"alatyr test: \"\n.Ltestpassed: .ascii \" passed, \"\n.Ltestfailed: .ascii \" failed\\n\"\n.Ltestmem: .asciz \"alatyr-test\"\n")
  ## x86_64 keeps 40 bytes per test: outcome, pid, capture fd, and the detail's offset and length.
  push_str(sb, ".bss\n  .balign 8\n.Ltestbuf: .zero 4096\n.Ltestword: .zero 8\n.Ltestout: .zero 8\n.Lteststate: .zero ") ; push_int(sb, i64(count * 40 + 8))
  push_str(sb, "\n.text\n.global _start\n_start:\n")
  mut width := jobs
  if width == 0 { width = 1 }
  match arch {
    TestArch.X86_64 => { emit_run_x86(sb, count, width) }
    TestArch.Aarch64 => { emit_run_a64(sb, count) }
    TestArch.Riscv64 => { emit_run_rv(sb, count) }
  }
}

## x86_64. Launch: %rbx tests launched, %r13 children alive, %r14 the length of the collected details and
## %r15 the file holding them. A child's capture is moved there when it ends, so the number of open files
## follows the job count and not the test count. An outcome is 2 (trap) until the child's status says 0
## (passed) or 1 (returned `Err`), so a child that cannot be started or waited for is a failure.
emit_run_x86 := fn(in out sb : rt::StrBuf, count : usize, jobs : usize) {
  push_str(sb, "  xorq %rbx, %rbx\n  xorq %r13, %r13\n  xorq %r14, %r14\n  call .Ltestcapture\n  movq %rax, %r15\n")
  push_str(sb, ".Ltestlaunch:\n  cmpq $") ; push_int(sb, i64(count))
  push_str(sb, ", %rbx\n  jge .Ltestdrain\n  cmpq $") ; push_int(sb, i64(jobs))
  push_str(sb, ", %r13\n  jge .Ltestwait\n  imulq $40, %rbx, %rax\n  leaq .Lteststate(%rip), %r12\n  addq %rax, %r12\n  movq $2, (%r12)\n  movq $-1, 16(%r12)\n")
  push_str(sb, "  cmpq $0, %r15\n  jl .Ltestfork\n  call .Ltestcapture\n  movq %rax, 16(%r12)\n")
  push_str(sb, ".Ltestfork:\n  movq $57, %rax\n  syscall\n  cmpq $0, %rax\n  je .Ltestchild\n  movq %rax, 8(%r12)\n  incq %rbx\n  cmpq $0, %rax\n  jl .Ltestlaunch\n  incq %r13\n  jmp .Ltestlaunch\n")
  push_str(sb, ".Ltestdrain:\n  cmpq $0, %r13\n  je .Ltestreports\n")
  push_str(sb, ".Ltestwait:\n  movq $-1, %rdi\n  leaq .Ltestword(%rip), %rsi\n  xorq %rdx, %rdx\n  xorq %r10, %r10\n  movq $61, %rax\n  syscall\n  cmpq $0, %rax\n  jl .Ltestreports\n")
  push_str(sb, "  leaq .Lteststate(%rip), %r12\n  xorq %rcx, %rcx\n.Ltestfind:\n  cmpq %rbx, %rcx\n  jge .Ltestlaunch\n  cmpq %rax, 8(%r12)\n  je .Ltestended\n  addq $40, %r12\n  incq %rcx\n  jmp .Ltestfind\n")
  ## The pid is cleared because the system may give it to a later child.
  push_str(sb, ".Ltestended:\n  movq $0, 8(%r12)\n  decq %r13\n  movl .Ltestword(%rip), %eax\n  cmpq $0, %rax\n  jne .Ltestnotok\n  movq $0, (%r12)\n  jmp .Ltestcollect\n")
  push_str(sb, ".Ltestnotok:\n  cmpq $256, %rax\n  jne .Ltestcollect\n  shlq $5, %rcx\n  leaq .Ltesttab(%rip), %rdx\n  cmpq $0, 24(%rdx,%rcx)\n  je .Ltestcollect\n  movq $1, (%r12)\n")
  push_str(sb, ".Ltestcollect:\n  movq 16(%r12), %r8\n  cmpq $0, %r8\n  jl .Ltestlaunch\n  movq %r15, .Ltestout(%rip)\n  xorq %r9, %r9\n  movq $2147483647, %rbp\n  call .Ltestcopy\n")
  push_str(sb, "  movq %r14, 24(%r12)\n  movq %r9, 32(%r12)\n  addq %r9, %r14\n  movq 16(%r12), %rdi\n  movq $3, %rax\n  syscall\n  jmp .Ltestlaunch\n")
  ## The child: standard error becomes the capture, then the body runs. An `Err` arrives as a nonzero tag
  ## in %rax with the message's address and length in %rdx and %rcx.
  push_str(sb, ".Ltestchild:\n  movq 16(%r12), %rdi\n  cmpq $0, %rdi\n  jl .Ltestbody\n  movq $2, %rsi\n  movq $33, %rax\n  syscall\n  movq 16(%r12), %rdi\n  movq $3, %rax\n  syscall\n  movq %r15, %rdi\n  movq $3, %rax\n  syscall\n")
  push_str(sb, ".Ltestbody:\n  shlq $5, %rbx\n  leaq .Ltesttab(%rip), %r12\n  addq %rbx, %r12\n  call *(%r12)\n  cmpq $0, 24(%r12)\n  je .Ltestpass\n  cmpq $0, %rax\n  je .Ltestpass\n")
  push_str(sb, "  movq %rdx, %rsi\n  movq %rcx, %rdx\n  movq $2, %rdi\n  movq $1, %rax\n  syscall\n  movq $1, %rdi\n  movq $60, %rax\n  syscall\n.Ltestpass:\n  xorq %rdi, %rdi\n  movq $60, %rax\n  syscall\n")
  ## The report, in source order: %rbx the test, %r12 its state, %r14 its record, %r13 the failures.
  push_str(sb, ".Ltestreports:\n  xorq %rbx, %rbx\n  xorq %r13, %r13\n  leaq .Lteststate(%rip), %r12\n  leaq .Ltesttab(%rip), %r14\n.Ltestreport:\n  cmpq $") ; push_int(sb, i64(count))
  push_str(sb, ", %rbx\n  jge .Ltestsummary\n  leaq .Ltestprefix(%rip), %rsi\n  movq $5, %rdx\n  call .Ltestput\n  movq 8(%r14), %rsi\n  movq 16(%r14), %rdx\n  call .Ltestput\n")
  push_str(sb, "  movq 24(%r12), %r9\n  movq %r9, %rbp\n  addq 32(%r12), %rbp\n  movq %r15, %r8\n  cmpq $0, (%r12)\n  jne .Ltestfail\n  leaq .Ltestok(%rip), %rsi\n  movq $5, %rdx\n  call .Ltestput\n  movq $2, .Ltestout(%rip)\n  call .Ltestcopy\n  jmp .Ltestnext\n")
  push_str(sb, ".Ltestfail:\n  incq %r13\n  leaq .Ltesttrap(%rip), %rsi\n  cmpq $1, (%r12)\n  jne .Ltestkind\n  leaq .Ltestsoft(%rip), %rsi\n.Ltestkind:\n  movq $13, %rdx\n  call .Ltestput\n  cmpq $0, 32(%r12)\n  je .Ltesteol\n")
  push_str(sb, "  leaq .Ltestcolon(%rip), %rsi\n  movq $2, %rdx\n  call .Ltestput\n  movq $1, .Ltestout(%rip)\n  call .Ltestcopy\n  movzbl .Ltestword(%rip), %eax\n  cmpq $10, %rax\n  je .Ltestnext\n.Ltesteol:\n  leaq .Ltestnl(%rip), %rsi\n  movq $1, %rdx\n  call .Ltestput\n")
  push_str(sb, ".Ltestnext:\n  incq %rbx\n  addq $40, %r12\n  addq $32, %r14\n  jmp .Ltestreport\n")
  push_str(sb, ".Ltestsummary:\n  cmpq $0, %rbx\n  je .Ltestexit\n  leaq .Ltestsum(%rip), %rsi\n  movq $13, %rdx\n  call .Ltestput\n  movq %rbx, %rax\n  subq %r13, %rax\n  call .Ltestnum\n  leaq .Ltestpassed(%rip), %rsi\n  movq $9, %rdx\n  call .Ltestput\n  movq %r13, %rax\n  call .Ltestnum\n  leaq .Ltestfailed(%rip), %rsi\n  movq $8, %rdx\n  call .Ltestput\n")
  push_str(sb, ".Ltestexit:\n  cmpq $255, %r13\n  jle .Ltestcode\n  movq $255, %r13\n.Ltestcode:\n  movq %r13, %rdi\n  movq $60, %rax\n  syscall\n")
  ## %rsi/%rdx to standard output.
  push_str(sb, ".Ltestput:\n  movq $1, %rdi\n  movq $1, %rax\n  syscall\n  ret\n")
  ## memfd_create(name, MFD_CLOEXEC): a file with no name and no size limit, so no child can block on it.
  push_str(sb, ".Ltestcapture:\n  leaq .Ltestmem(%rip), %rdi\n  movq $1, %rsi\n  movq $319, %rax\n  syscall\n  ret\n")
  ## %rax in decimal to standard output.
  push_str(sb, ".Ltestnum:\n  leaq .Ltestbuf+32(%rip), %rsi\n  movq $10, %rcx\n.Ltestdigit:\n  xorq %rdx, %rdx\n  divq %rcx\n  addq $48, %rdx\n  decq %rsi\n  movb %dl, (%rsi)\n  cmpq $0, %rax\n  jne .Ltestdigit\n  leaq .Ltestbuf+32(%rip), %rdx\n  subq %rsi, %rdx\n  jmp .Ltestput\n")
  ## The bytes [%r9, %rbp) of file %r8 to the file `.Ltestout`; %r9 ends where the reading did, and
  ## `.Ltestword` keeps the last byte.
  push_str(sb, ".Ltestcopy:\n  movq %rbp, %rdx\n  subq %r9, %rdx\n  cmpq $0, %rdx\n  jle .Ltestcopied\n  cmpq $4096, %rdx\n  jle .Ltestread\n  movq $4096, %rdx\n.Ltestread:\n  movq %r8, %rdi\n  leaq .Ltestbuf(%rip), %rsi\n  movq %r9, %r10\n  movq $17, %rax\n  syscall\n  cmpq $0, %rax\n  jle .Ltestcopied\n  addq %rax, %r9\n  movq %rax, %rdx\n")
  push_str(sb, "  movb -1(%rsi,%rdx), %al\n  movb %al, .Ltestword(%rip)\n.Ltestwrite:\n  movq .Ltestout(%rip), %rdi\n  movq $1, %rax\n  syscall\n  cmpq $0, %rax\n  jle .Ltestcopied\n  addq %rax, %rsi\n  subq %rax, %rdx\n  cmpq $0, %rdx\n  jg .Ltestwrite\n  jmp .Ltestcopy\n.Ltestcopied:\n  ret\n")
}

## AArch64 Linux, one test at a time: x19 failures, x20 the test's record, x21 the tests left, x22 the
## capture, x23 the wait status, x24 how much of the capture is printed, x25 its last byte, x26 where to.
## The body's `Err` message is not printed here: this backend does not lower a `str` payload in a
## returned `Result` yet and traps in the body instead.
emit_run_a64 := fn(in out sb : rt::StrBuf, count : usize) {
  push_str(sb, "  mov x19, #0\n  adrp x20, .Ltesttab\n  add x20, x20, :lo12:.Ltesttab\n  ldr x21, =") ; push_int(sb, i64(count))
  push_str(sb, "\n.Ltestnext:\n  cbz x21, .Ltestsummary\n  adrp x0, .Ltestmem\n  add x0, x0, :lo12:.Ltestmem\n  mov x1, #1\n  mov x8, #279\n  svc #0\n  mov x22, x0\n")
  push_str(sb, "  mov x0, #17\n  mov x1, #0\n  mov x2, #0\n  mov x3, #0\n  mov x4, #0\n  mov x8, #220\n  svc #0\n  cbz x0, .Ltestchild\n  mov x23, #127\n  cmp x0, #0\n  b.lt .Ltestended\n")
  push_str(sb, "  adrp x1, .Ltestword\n  add x1, x1, :lo12:.Ltestword\n  mov x2, #0\n  mov x3, #0\n  mov x8, #260\n  svc #0\n  cmp x0, #0\n  b.lt .Ltestended\n  adrp x1, .Ltestword\n  add x1, x1, :lo12:.Ltestword\n  ldr w23, [x1]\n")
  push_str(sb, ".Ltestended:\n  adrp x1, .Ltestprefix\n  add x1, x1, :lo12:.Ltestprefix\n  mov x2, #5\n  bl .Ltestput\n  ldr x1, [x20, #8]\n  ldr x2, [x20, #16]\n  bl .Ltestput\n  cbnz x23, .Ltestfail\n")
  push_str(sb, "  adrp x1, .Ltestok\n  add x1, x1, :lo12:.Ltestok\n  mov x2, #5\n  bl .Ltestput\n  mov x26, #2\n  b .Ltestdetail\n")
  push_str(sb, ".Ltestfail:\n  add x19, x19, #1\n  mov x26, #1\n  adrp x1, .Ltesttrap\n  add x1, x1, :lo12:.Ltesttrap\n  cmp x23, #256\n  b.ne .Ltestkind\n  ldr x0, [x20, #24]\n  cbz x0, .Ltestkind\n  adrp x1, .Ltestsoft\n  add x1, x1, :lo12:.Ltestsoft\n.Ltestkind:\n  mov x2, #13\n  bl .Ltestput\n")
  push_str(sb, ".Ltestdetail:\n  mov x24, #0\n  mov x25, #0\n.Ltestread:\n  mov x0, x22\n  adrp x1, .Ltestbuf\n  add x1, x1, :lo12:.Ltestbuf\n  mov x2, #4096\n  mov x3, x24\n  mov x8, #67\n  svc #0\n  cmp x0, #0\n  b.le .Ltestcopied\n  mov x27, x0\n  cbnz x24, .Ltestchunk\n  cmp x26, #1\n  b.ne .Ltestchunk\n  adrp x1, .Ltestcolon\n  add x1, x1, :lo12:.Ltestcolon\n  mov x2, #2\n  bl .Ltestput\n")
  push_str(sb, ".Ltestchunk:\n  add x24, x24, x27\n  adrp x1, .Ltestbuf\n  add x1, x1, :lo12:.Ltestbuf\n  add x25, x1, x27\n  ldrb w25, [x25, #-1]\n.Ltestwrite:\n  mov x0, x26\n  mov x2, x27\n  mov x8, #64\n  svc #0\n  cmp x0, #0\n  b.le .Ltestcopied\n  add x1, x1, x0\n  sub x27, x27, x0\n  cbnz x27, .Ltestwrite\n  b .Ltestread\n")
  push_str(sb, ".Ltestcopied:\n  cmp x26, #1\n  b.ne .Ltestclose\n  cmp x25, #10\n  b.eq .Ltestclose\n  adrp x1, .Ltestnl\n  add x1, x1, :lo12:.Ltestnl\n  mov x2, #1\n  bl .Ltestput\n.Ltestclose:\n  mov x0, x22\n  mov x8, #57\n  svc #0\n  add x20, x20, #32\n  sub x21, x21, #1\n  b .Ltestnext\n")
  push_str(sb, ".Ltestchild:\n  cmp x22, #0\n  b.lt .Ltestbody\n  mov x0, x22\n  mov x1, #2\n  mov x2, #0\n  mov x8, #24\n  svc #0\n  mov x0, x22\n  mov x8, #57\n  svc #0\n")
  push_str(sb, ".Ltestbody:\n  str x20, [sp, #-16]!\n  ldr x9, [x20]\n  blr x9\n  ldr x20, [sp], #16\n  ldr x1, [x20, #24]\n  cbz x1, .Ltestpass\n  cbz x0, .Ltestpass\n  mov x0, #1\n  mov x8, #93\n  svc #0\n.Ltestpass:\n  mov x0, #0\n  mov x8, #93\n  svc #0\n")
  push_str(sb, ".Ltestsummary:\n  ldr x21, =") ; push_int(sb, i64(count))
  push_str(sb, "\n  cbz x21, .Ltestexit\n  adrp x1, .Ltestsum\n  add x1, x1, :lo12:.Ltestsum\n  mov x2, #13\n  bl .Ltestput\n  sub x0, x21, x19\n  bl .Ltestnum\n  adrp x1, .Ltestpassed\n  add x1, x1, :lo12:.Ltestpassed\n  mov x2, #9\n  bl .Ltestput\n  mov x0, x19\n  bl .Ltestnum\n  adrp x1, .Ltestfailed\n  add x1, x1, :lo12:.Ltestfailed\n  mov x2, #8\n  bl .Ltestput\n")
  push_str(sb, ".Ltestexit:\n  cmp x19, #255\n  b.le .Ltestcode\n  mov x19, #255\n.Ltestcode:\n  mov x0, x19\n  mov x8, #93\n  svc #0\n.Ltestput:\n  mov x0, #1\n  mov x8, #64\n  svc #0\n  ret\n")
  push_str(sb, ".Ltestnum:\n  adrp x1, .Ltestbuf\n  add x1, x1, :lo12:.Ltestbuf\n  add x1, x1, #32\n  mov x4, x1\n  mov x3, #10\n.Ltestdigit:\n  udiv x5, x0, x3\n  msub x6, x5, x3, x0\n  add x6, x6, #48\n  sub x1, x1, #1\n  strb w6, [x1]\n  mov x0, x5\n  cbnz x0, .Ltestdigit\n  sub x2, x4, x1\n  b .Ltestput\n  .ltorg\n")
}

## RV64 Linux, the AArch64 runner's twin: s2 failures, s3 the test's record, s4 the tests left, s5 the
## capture, s6 the wait status, s7 how much of the capture is printed, s8 its last byte, s9 where to.
emit_run_rv := fn(in out sb : rt::StrBuf, count : usize) {
  push_str(sb, "  li s2, 0\n  la s3, .Ltesttab\n  li s4, ") ; push_int(sb, i64(count))
  push_str(sb, "\n.Ltestnext:\n  beqz s4, .Ltestsummary\n  la a0, .Ltestmem\n  li a1, 1\n  li a7, 279\n  ecall\n  mv s5, a0\n")
  push_str(sb, "  li a0, 17\n  li a1, 0\n  li a2, 0\n  li a3, 0\n  li a4, 0\n  li a7, 220\n  ecall\n  beqz a0, .Ltestchild\n  li s6, 127\n  bltz a0, .Ltestended\n")
  push_str(sb, "  la a1, .Ltestword\n  li a2, 0\n  li a3, 0\n  li a7, 260\n  ecall\n  bltz a0, .Ltestended\n  la a1, .Ltestword\n  lw s6, 0(a1)\n")
  push_str(sb, ".Ltestended:\n  la a1, .Ltestprefix\n  li a2, 5\n  call .Ltestput\n  ld a1, 8(s3)\n  ld a2, 16(s3)\n  call .Ltestput\n  bnez s6, .Ltestfail\n  la a1, .Ltestok\n  li a2, 5\n  call .Ltestput\n  li s9, 2\n  j .Ltestdetail\n")
  push_str(sb, ".Ltestfail:\n  addi s2, s2, 1\n  li s9, 1\n  la a1, .Ltesttrap\n  li t0, 256\n  bne s6, t0, .Ltestkind\n  ld t0, 24(s3)\n  beqz t0, .Ltestkind\n  la a1, .Ltestsoft\n.Ltestkind:\n  li a2, 13\n  call .Ltestput\n")
  push_str(sb, ".Ltestdetail:\n  li s7, 0\n  li s8, 0\n.Ltestread:\n  mv a0, s5\n  la a1, .Ltestbuf\n  li a2, 4096\n  mv a3, s7\n  li a7, 67\n  ecall\n  blez a0, .Ltestcopied\n  mv s10, a0\n  bnez s7, .Ltestchunk\n  li t0, 1\n  bne s9, t0, .Ltestchunk\n  la a1, .Ltestcolon\n  li a2, 2\n  call .Ltestput\n")
  push_str(sb, ".Ltestchunk:\n  add s7, s7, s10\n  la a1, .Ltestbuf\n  add t0, a1, s10\n  lbu s8, -1(t0)\n.Ltestwrite:\n  mv a0, s9\n  mv a2, s10\n  li a7, 64\n  ecall\n  blez a0, .Ltestcopied\n  add a1, a1, a0\n  sub s10, s10, a0\n  bnez s10, .Ltestwrite\n  j .Ltestread\n")
  push_str(sb, ".Ltestcopied:\n  li t0, 1\n  bne s9, t0, .Ltestclose\n  li t0, 10\n  beq s8, t0, .Ltestclose\n  la a1, .Ltestnl\n  li a2, 1\n  call .Ltestput\n.Ltestclose:\n  mv a0, s5\n  li a7, 57\n  ecall\n  addi s3, s3, 32\n  addi s4, s4, -1\n  j .Ltestnext\n")
  push_str(sb, ".Ltestchild:\n  bltz s5, .Ltestbody\n  mv a0, s5\n  li a1, 2\n  li a2, 0\n  li a7, 24\n  ecall\n  mv a0, s5\n  li a7, 57\n  ecall\n")
  push_str(sb, ".Ltestbody:\n  addi sp, sp, -16\n  sd s3, 0(sp)\n  ld t0, 0(s3)\n  jalr t0\n  ld s3, 0(sp)\n  addi sp, sp, 16\n  ld t0, 24(s3)\n  beqz t0, .Ltestpass\n  beqz a0, .Ltestpass\n  li a0, 1\n  li a7, 93\n  ecall\n.Ltestpass:\n  li a0, 0\n  li a7, 93\n  ecall\n")
  push_str(sb, ".Ltestsummary:\n  li s4, ") ; push_int(sb, i64(count))
  push_str(sb, "\n  beqz s4, .Ltestexit\n  la a1, .Ltestsum\n  li a2, 13\n  call .Ltestput\n  sub a0, s4, s2\n  call .Ltestnum\n  la a1, .Ltestpassed\n  li a2, 9\n  call .Ltestput\n  mv a0, s2\n  call .Ltestnum\n  la a1, .Ltestfailed\n  li a2, 8\n  call .Ltestput\n")
  push_str(sb, ".Ltestexit:\n  li t0, 255\n  ble s2, t0, .Ltestcode\n  mv s2, t0\n.Ltestcode:\n  mv a0, s2\n  li a7, 93\n  ecall\n.Ltestput:\n  li a0, 1\n  li a7, 64\n  ecall\n  ret\n")
  push_str(sb, ".Ltestnum:\n  la a1, .Ltestbuf\n  addi a1, a1, 32\n  mv t1, a1\n  li t2, 10\n.Ltestdigit:\n  remu t3, a0, t2\n  divu a0, a0, t2\n  addi t3, t3, 48\n  addi a1, a1, -1\n  sb t3, 0(a1)\n  bnez a0, .Ltestdigit\n  sub a2, t1, a1\n  j .Ltestput\n")
}

## #2214 — the result type of a declaration without a body may be longer than its first token (Grammar §3.11,
## `extern-decl` and `fn-sig`). The parser took `ptr` and read `(i32)` as the next declaration. The callee is
## this program's own `@export`, and `peek` is followed at once by another bodyless declaration.
mut CELL : i32 = 41
@export("issue2214_cell") cell := fn() -> ptr(i32) { ptr(CELL) }

peek := @extern("issue2214_cell") fn() -> ptr(i32)
brk := @abi(syscall) fn(num : usize, at : usize) -> ptr(mut bits8)
again := @extern("issue2214_cell") @abi(c) fn() -> ptr(i32)

main := fn() -> u64 {
  if deref(unchecked again()) != 41 { return 1 }
  u64(deref(unchecked peek())) + 1
}
## expect: run 42

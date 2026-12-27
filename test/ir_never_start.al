## Epic #1992 — a program's own `_start` is built by the shared IR. The kernel enters it with an aligned stack and
## no return address on it (ABI §3.3), and every call must be made with the stack aligned to 16 bytes (ABI §3.2):
## `sp`, a naked function, answers the stack pointer it was entered with, 8 past a multiple of 16.
##
## Parent 75cd941c (x86_64): exit 1, the legacy emitter gave the entry an ordinary function's frame, and every
## call out of it was misaligned by 8.
## expect(x86_64): run 42
sp := @abi(naked) fn() -> u64 {
  movq(rax, rsp)
  ret()
}
add := fn(a : u64, b : u64) -> u64 { a + b }
## `print` keeps its caller with the legacy emitter, so it stands apart.
entered := fn() { print("entry\n") }

_start := fn() {
  entered()
  if sp() % 16 != 8 { exit(1) }
  if add(40, 2) != 42 { exit(2) }
  exit(42)
}

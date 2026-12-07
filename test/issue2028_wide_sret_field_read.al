## #2028 — a field read straight off a struct-valued CALL, in value position with no destination local.
## `wide` returns TEN words, so on aarch64 and riscv64 the callee delivers the whole struct through the
## hidden result pointer (x8 / a0) and on wasm through its `$__sp` block; `wide(k).j` has no local to
## point any of them at, and all three twins fell to their fail-loud field arm — measured on the seed
## 0.8.13 at 50bff6d7: aarch64 133 (SIGTRAP), riscv64 133, wasm 134 (`unreachable`), x86_64 0. The
## ≤8-word twin of the same shape (`small`) is taken by the shared-IR selector and already answered 42,
## which is why `small` stays in the fixture as the control: it must keep answering.
## Each guard reads a DIFFERENT field of an ANONYMOUS result — the last word (the issue's own read),
## the first, a middle one — and the last two guards hold TWO sibling reads in ONE expression, which
## must land in two distinct blocks or the second call overwrites the first and the sum is wrong. A
## wrong word returns a non-zero code, never a silent 42.
W := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64, j : u64 }
V := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64 }
S := struct { a : u64, b : u64, c : u64 }
wide := fn(x : u64) -> W { W(a = 1, b = 2, c = 3, d = 4, e = 5, f = 6, g = 7, h = 8, i = 9, j = x) }
nine := fn(x : u64) -> V { V(a = 1, b = 2, c = 3, d = 4, e = 5, f = 6, g = 7, h = 8, i = x) }
small := fn(x : u64) -> S { S(a = 1, b = 2, c = x) }
pick := fn(k : u64) -> u64 {
  if wide(k).j != k { return 1 }
  if wide(k).a != 1 { return 2 }
  if wide(k).e != 5 { return 3 }
  if nine(k).i != k { return 4 }
  if nine(k).a != 1 { return 5 }
  if small(k).c != k { return 6 }
  if wide(k).b + wide(k).h != 10 { return 7 }
  if wide(k).c + nine(k).g != 10 { return 8 }
  k
}
main := fn() -> u64 { pick(42) }
## expect: run 42

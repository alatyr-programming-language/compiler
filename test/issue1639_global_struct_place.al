## e2e — #1639: a module-global `mut` struct is a place (Memory §1.6: a variable reference is a
## place-expression). Functions §2.3 binds an `in out` parameter by it, and by a field of it, read and
## written in place. MEASURED on the parent (native x86_64, Stage1 of PR #2011's head f4b5c71): the
## #1639 program alone answered 1 on x86_64 (the call wrote somewhere else) and trapped on aarch64 and
## riscv64 (133); `put(gs.b)` alone died with SIGSEGV (139) on x86_64, aarch64 and riscv64, the rest of
## #1696. The shared IR now builds the global as a place, its address `addr @G` plus the field offset:
##   1 the whole global struct bound to an `in out` aggregate parameter (`bump(g)`)
##   2 a field at a non-zero offset bound to an `in out` scalar parameter (`put(gs.b)`)
##   3 a field at offset 0 (`put(gs.a)`)
##   4 a field written and read in place (`gs.c = …`), and a global typed by its initializer only (`h`)
##   5 a local of the global's name shadows it (`shadow`)
##   6 the whole global read: a snapshot a later write does not reach (`snap := gs`), and a value
##     argument (`sum(g)`)
## wasm keeps `main` legacy, whose callee traps at the write (#1692).
## spec: Functions §2.1, §2.3, §4.1; Memory §1.6, §3.2, §3.3
## expect: run 42
P := struct { x : u64, y : u64 }
S := struct { mut a : u64, mut b : u64, mut c : u64 }
mut g : P = P(x = 1, y = 0)
mut gs : S = S(a = 1, b = 2, c = 3)
mut h := P(x = 5, y = 6)
bump := fn(in out p : P) { p.x = 40 ; p.y = 2 }
put := fn(in out x : u64) { x = x + 40 }
sum := fn(p : P) -> u64 { p.x + p.y }
## A local of the global's name shadows it: the place is the local's.
shadow := fn() -> u64 {
  mut g := P(x = 7, y = 8)
  bump(g)
  g.x + g.y
}

main := fn() -> u64 {
  if shadow() != 42 or g.x != 1 { return 6 }
  bump(g)
  if g.x != 40 or g.y != 2 { return 1 }
  put(gs.b)
  if gs.b != 42 or gs.a != 1 or gs.c != 3 { return 2 }
  put(gs.a)
  if gs.a != 41 or gs.b != 42 or gs.c != 3 { return 3 }
  gs.c = gs.a + 1
  if gs.c != 42 { return 4 }
  h.y = h.x + 30
  bump(h)
  if h.x != 40 or h.y != 2 { return 5 }
  snap := gs
  gs.a = 0
  if snap.a != 41 or snap.c != 42 or gs.a != 0 { return 7 }
  sum(g)
}

## e2e — `.len` / `.ptr` taken DIRECTLY on a `str`-returning CALL result (Types §9.4: a `str` IS the
## 2-word {ptr, len} pair). The result is NOT bound to a local, so the pair lives only in the return
## registers (ptr/%rax, len/%rdx). The `Expr::Field` arm had a `slice_ret_call` case for a `-> Slice(T)`
## call but no `str` dual: `rd().len` matched no arm, fell through to the slot default and pushed a
## garbage/zero word — a SILENT MISCOMPILE (`s := rd(); s.len`, the BOUND spelling, read 5, so the two
## spellings disagreed). Locks the direct read in every operand position (a binding RHS, an `if`
## condition, a call argument, arithmetic, an explicit `return`), since only the bare tail-expression
## form is exercised elsewhere. Returns 42 iff every read is exact.
rd   := fn() -> str { return "hello" }
emp  := fn() -> str { return "" }
pick := fn(b : bool) -> str { if b { return "abcd" } return "xy" }
takes := fn(k : usize) -> u64 { u64(k) }

## #2156 — an alias of a function whose caller the shared IR does not build: the call is the function's, after a
## local of the alias's name too (Modules §4.1, Declarations §6.1). Each read answered 0.
S := struct { a : u64, b : u64 }
loc := fn(n : u64) -> S { return S(a = n, b = n + 1) }
up := fn(n : u64) -> u64 { return n + 69 }
z := loc
rd2 := rd
al_str := fn() -> u64 {
  mut r : u64 = 0
  if r == 0 {
    rd2 : u64 = 0
    r = rd2
  }
  u64(rd2().len)
}
al_ct := fn() -> u64 {
  mut r : u64 = 0
  comptime if true {
    z : u64 = 0
    r = z
  }
  z(4).b + r
}
al_fnval := fn() -> u64 {
  mut r : u64 = 0
  if r == 0 {
    z := up
    r = z(1)
  }
  z(4).b + r
}
al_lambda := fn() -> u64 {
  g := fn(z : u64) -> u64 { z + 1 }
  z(4).b + g(1)
}
al_copy := fn() -> u64 {
  rd2 : str = "abc"
  y := rd2
  z := S(a = 1, b = 2)
  w := z
  u64(y.len) + w.b
}
al_float := fn() -> u64 {
  fs : [f64; 2] = [1.0, 2.0]
  if fs[1] < fs[0] { return 9 }
  v := z(4)
  v.b + z(6).a
}

main := fn() -> u64 {
  if al_str() != 5 { return 11 }
  if al_ct() != 5 { return 12 }
  if al_fnval() != 75 { return 13 }
  if al_lambda() != 7 { return 14 }
  if al_copy() != 5 { return 16 }
  if al_float() != 11 { return 15 }
  if rd().len != 5 { return 1 }                     ## an `if` condition — was 0
  n := rd().len                                     ## a binding RHS — was 0
  if u64(n) != 5 { return 2 }
  if takes(rd().len) != 5 { return 3 }              ## a call ARGUMENT
  if u64(rd().len) + 1 != 6 { return 4 }            ## an arithmetic operand
  if emp().len != 0 { return 5 }                    ## an empty str is genuinely 0 (not the old accident)
  s := rd()
  if s.len != rd().len { return 6 }                 ## bound and direct must agree
  if pick(true).len != 4 { return 7 }               ## a call WITH ARGS, through a branch
  if pick(false).len != 2 { return 8 }
  if rd().len + pick(false).len != 7 { return 9 }   ## two direct reads in one expression
  ## `.ptr` on the call result must be the SAME data pointer the bound spelling reads.
  if unchecked bitcast(usize, rd().ptr) != unchecked bitcast(usize, s.ptr) { return 10 }
  return 42
}
## expect: run 42

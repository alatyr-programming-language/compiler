## #1324: a generic instance whose result is an enum of eight words (`Option(W)` over a seven-word struct)
## needs the hidden result pointer, which x86_64 gives no instance. The shared IR leaves it to the
## legacy emitter, and the program crashes there (SIGSEGV), as on the parent of #1994's struct arguments.
## The seven-word result, one narrower, is held in scripts/e2e.sh (ir_inst_enum_struct). aarch64 and riscv64
## lose words of the payload (#2265) and read what the stack held there, so any wrong sum answers 1.
## expect: run 42
W := struct { a : i64, b : i64, c : i64, d : i64, e : i64, f : i64, g : i64 }
wrap := fn(T : type, v : T) -> Option(T) { Option(T).Some(v) }
rw := fn(o : Option(W)) -> i64 {
  match o { Some(w) => { w.a + w.b + w.c + w.d + w.e + w.f + w.g }; None => { 0 } }
}
main := fn() -> i32 {
  w := W(a = 3, b = 4, c = 5, d = 6, e = 7, f = 8, g = 9)
  o := wrap(W, w)
  if rw(o) != 42 { return 1 }
  42
}

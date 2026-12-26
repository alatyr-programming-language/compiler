## `GE[i] = mk()` — an enum-returning call into an element of an enum-element array global. The legacy x86_64
## emitter refuses it, because its scalar arm would store one word mid-element; the shared IR copies the whole
## element (#1992). aarch64, riscv64 and wasm still trap.
E := enum { N, A(u64) }
mut GE := [E.A(1), E.N]
mk := fn() -> E { E.A(9) }
main := fn() -> u64 {
  GE[0] = mk()
  match GE[0] { E::N => { return 0 } E::A(n) => { return n } }
}
## expect(x86_64): run 9

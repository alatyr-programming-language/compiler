## `for x in <enum-element array global>`. The legacy x86_64 emitter refuses it, because it binds the loop
## name to one word of a wider element; the shared IR steps by the element (#1992). aarch64, riscv64 and wasm
## still trap.
E := enum { N, A(u64) }
mut GE := [E.A(5), E.N]
main := fn() -> u64 {
  mut s : u64 = 0
  for e in GE { match e { E::N => {} E::A(n) => { s = s + n } } }
  s
}
## expect(x86_64): run 5

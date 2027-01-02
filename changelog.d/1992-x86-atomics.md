- **x86_64: atomic operations, `fence` and `volatile::load`/`store` of an eight-byte type are emitted from the shared
  IR (#1992);** so are the two `volatile::` ones on aarch64, riscv64 and wasm. A narrower location, and a `T` that is
  a brand, a `bool`, a float (but for `volatile::load` of an `f64`) or an `Option` of a pointer, stays with the older
  emitter.
- **A memory ordering that does not exist is rejected (#1992).** `atomic::load(p, Ordering.bogus)`, `fence` and every
  other atomic operation took any name after `Ordering.` as `seq_cst`; the checker now refuses it. A call that
  reaches a function of the program's own (`fence`, or one of its module `atomic`) is not judged by this.

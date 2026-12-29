- **x86_64: atomic operations, `fence` and `volatile::load`/`store` are emitted from the shared IR (#1992).** An
  atomic operation on an unsigned type narrower than eight bytes now touches that type's bytes alone; the older
  emitter read and wrote eight. A signed narrow location, and a `T` that is a brand, a `bool`, a float or an
  `Option` of a pointer, stays with the older emitter.
- **A memory ordering that does not exist is rejected (#1992).** `atomic::load(p, Ordering.bogus)`, `fence` and every
  other atomic operation took any name after `Ordering.` as `seq_cst`; the checker now refuses it.

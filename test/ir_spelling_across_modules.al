## Epic #1992, #1994 — a generic result spelled with a path of the callee's module (`std::os::arena` answers
## `Result(OsArena, io::IoError)`) is read from this one, where `io` names nothing. The spelling the shared IR
## synthesizes for `expect`'s receiver carries the bare name, which is the only type of it (`ib_push_bare`).
## `check_ir_took` pins that the shared IR builds `main`.
##
## Parent 2df4eef4 (x86_64): the same answer from the legacy emitter; `main` was refused.
## expect: run 42
main := fn() -> u64 {
  mut m := std::os::arena(65536).expect("arena")
  mut ar := m.region()
  mut v := alloc::vec::new(u64, ptr(ar))
  r := v.push(40).expect("push")
  return u64(v.len) + 41
}

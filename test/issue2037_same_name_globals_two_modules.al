## e2e / issue #2037 — two modules that each declare a module-level global of the same name.
##
## Modules §5 allows the same name in two scopes, and §6.7 makes every emitted linker symbol unique
## across the package. aarch64, riscv64 and wasm named a global's data cell by its BARE source name,
## so `m`'s `X` and this module's `X` were two cells under one label (`X: .quad 5` twice), and the
## assembler refused the program (`assemble/1`). The twins now qualify the label by its module
## (`m__X`) when two modules declare the name, through one spelling (`lower_layout::push_global_label`)
## shared by the cell and every address of it. The shared IR builder refused every read of such a
## name (`ir::build`'s `ib_global_decl`: a path and a bare name are one span after parsing), which
## sent `main` to the legacy emitter, where `m::bump()` is an undefined callee; it now reads the
## path's head back from the source and resolves a bare name in its own module (Modules §2, §3).
## `Y` is the shape of the issue (two consts), read bare and as `m::Y`; `X` is a `mut` pair, whose
## reads and writes go through the cell itself: `bump` writes `m`'s cell, `main` writes this module's,
## and neither may land in the other.
## `Y + X + b + m::Y` is 7 + 30 + 6 + 5 = 48; this module's `X` then becomes 36, and 48 + 36 - 42 = 42.
module m
pub Y : u64 = 5
mut X : u64 = 0

pub bump := fn() -> u64 {
  X = X + 6
  return X
}

module issue2037_same_name_globals_two_modules
Y : u64 = 7
mut X : u64 = 30

main := fn() -> u64 {
  b := m::bump()
  mut r : u64 = Y + X + b + m::Y
  X = X + 6
  r = r + X
  return r - 42
}
## expect: run 42

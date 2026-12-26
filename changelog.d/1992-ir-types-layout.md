- **Values the x86_64 back end got wrong are right (#1992).** Elements of a `[S; N]` parameter of structs, arrays of
  `str` passed and read, and views whose elements are structs, enums or views answer their own values; the
  arguments a `...T` gathers are evaluated in source order (OP-10); a tuple local in a loop no longer overwrites an
  outer one of the same name. `bitcast` between two structs or two enums runs on aarch64, riscv64 and wasm.
- **More programs build (#1992).** `fs[i](x)` of an array of functions, `[u8; N]` and `[i8; N]` results that are
  literals or forwarded calls, word arrays as results, and tuples inside tuples.

- **Values the x86_64 back end got wrong are right (#1992).** Elements of a `[S; N]` parameter of structs, arrays of
  `str` passed and read, and views whose elements are structs, enums or views answer their own values; the
  arguments a `...T` gathers are evaluated in source order (OP-10); a tuple local in a loop no longer overwrites an
  outer one of the same name. `bitcast` between two structs or two enums runs on aarch64, riscv64 and wasm.
- **More programs build (#1992).** `fs[i](x)` of an array of functions, `[u8; N]` and `[i8; N]` results that are
  literals or forwarded calls, word arrays as results, and tuples inside tuples. An array result needs every function
  that may call its function built from the shared IR too; otherwise the program builds, or is refused, as before.
- **A discarded wide result no longer overwrites memory (#1992).** A call written as a statement whose result is a tuple
  or an enum of eight words or more reads its own arguments.
- **A slice's own words read right for every element type (#1992).** `s.ptr`, `ptr(s)`, `s.len = n`, `s.ptr = p` and
  the same through a struct field answer for slices of structs, enums, `str` and slices, where several of them gave a
  wrong value or crashed.

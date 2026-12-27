- **Values the x86_64 back end got wrong are right (#1992).** Elements of a `[S; N]` parameter of structs, arrays of
  `str` passed and read, and views whose elements are structs, enums or views answer their own values; the
  arguments a `...T` gathers are evaluated in source order (OP-10); a tuple local in a loop no longer overwrites an
  outer one of the same name. `bitcast` between two structs or two enums runs on aarch64, riscv64 and wasm.
- **More programs build (#1992).** `fs[i](x)` of an array of functions, `[u8; N]` and `[i8; N]` results that are
  literals or forwarded calls, word arrays as results, and tuples inside tuples.
- **A fixed array read through a function value is refused, not misread (#1992).** So is one read from a generic
  instance at an array type, and from an `@inline` function in a caller the shared IR does not build: the compiler
  names the call instead of answering a wrong value. Call a plain named function, or return a struct. An array of one
  word stays accepted where it was read right, and so does every result nobody reads.
- **A discarded wide result no longer overwrites memory (#1992).** A call written as a statement whose result is a tuple
  or an enum of eight words or more reads its own arguments.
- **A slice's own words read right for every element type (#1992).** `s.ptr`, `ptr(s)`, `s.len = n`, `s.ptr = p` and
  the same through a struct field answer for slices of structs, enums, `str` and slices, where several of them gave a
  wrong value or crashed.
- **An array of one struct or enum returned as a literal answers its element (#1992).** Called through a function value
  and stored, `{ [P(a = 1)] }` left an address.

## Issue #1142 — `E.V(name = value)`: a variant's components are positional until the named form is
## implemented, and the name is refused where it stands. The `=` used to be read as an opening
## parenthesis: inside `[ … ]` the constructor's `)` went with it and the file "ended" too early.
E := enum { A(u64), B }
main := fn() -> u64 {
  xs := [E.A(n = 42)]
  match xs[0] { A(v) => { v }; B => { 1 } }
}
## expect: reject "takes its arguments by position; `name = value` is not supported here [module reject_variant_named_arg, at line 6"

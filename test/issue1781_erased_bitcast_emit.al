## e2e / #1781 — a function holding an identity-class `bitcast` is built by the shared IR on the emit
## path too, not only under `alatyr ir`.
##
## Types §4.4: `bitcast` preserves the bits; Memory §4.5 confines a pointer/integer crossing to an
## `unchecked` grant. The parser keeps an identity-class `bitcast` (a word-scalar or `ptr(<scalar>)`
## target) as a node sema types by its target, and every emit entry rewrites that node in place into a
## copy of its operand (`ast::bitcast_identity_erase`, #529). The builder met the copy under the
## target's record and refused the function as a sema-gap, so it ran through the legacy emitter.
##
## `nested` holds a bitcast whose operand is itself one (the outer node is a copy of the inner while
## both are erased); `peek` reads through a pointer fabricated from a sum, an operand that is not a
## name. The address never becomes the answer: 42 + 40 - 40.
nested := fn(p : ptr(u64)) -> u64 {
  a := unchecked bitcast(usize, unchecked bitcast(ptr(u8), p))
  q : ptr(u64) = unchecked bitcast(ptr(u64), a)
  deref(q) + 2
}
peek := fn(p : ptr(u64)) -> u64 {
  unchecked { deref(bitcast(ptr(u64), bitcast(usize, p) + 0)) }
}
main := fn() -> u64 {
  x : u64 = 40
  nested(ptr(x)) + peek(ptr(x)) - 40
}
## expect: run 42

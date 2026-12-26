## e2e / #1565 — a parameter that shadows a constant array is the parameter, in a program whose `main`
## takes a module global's address (Modules §3: the innermost binding of a name).
##
## The functions here were built by the shared IR except `main`: `ptr(G)` sent it to the legacy emitter,
## which passed the module's `A`. `f` reads an element, `c` copies the whole parameter first.
mut G : u64 = 0
A := [10, 20, 30]
f := fn(A : [u64; 3]) -> u64 { return A[1] }
c := fn(A : [u64; 3]) -> u64 {
  b : [u64; 3] = A
  return b[1]
}
main := fn() -> u64 {
  g := ptr(G)
  if f([1, 2, 3]) != 2 { return 1 }
  if c([1, 2, 3]) != 2 { return 2 }
  deref(g) + 42
}
## expect: run 42

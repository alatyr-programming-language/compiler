- **`f(…)?` with a struct payload is a value like any other in the shared IR (#1863).** On x86_64 a field of
  a struct inside the payload, `mk(x)?.p.y`, answered another field's value, and `use(f(x)?)` with a struct
  of several words was refused; both now answer.

## e2e / #1565 — a comment that names a function changes nothing (Grammar §2.5). The plan that decides who
## may call a fixed-array parameter function read `f`, `c` and `s` here as calls it could not see and held
## the three to the legacy emitter, which passed the module's `A` where the parameter `A` is due. A `#`
## inside a literal opens no comment, so the call after it on that line is still a call.
A := [10, 20, 30]
# f, not called here
f := fn(A : [u64; 3]) -> u64 { return A[1] }
c := fn(A : [u64; 3]) -> u64 {
  b : [u64; 3] = A  # what c copies is its parameter
  return b[1]
}
s := fn(t : str, h : char, A : [u64; 3]) -> u64 { return u64(t.len) + A[2] }
main := fn() -> u64 {
  if f([1, 2, 3]) != 2 { return 1 }
  if c([1, 2, 3]) != 2 { return 2 }
  return s("\"#", '#', [1, 2, 40])
}
## expect: run 42

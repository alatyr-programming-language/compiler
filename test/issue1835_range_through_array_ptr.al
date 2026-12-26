## e2e / #1835 — a range slice through a pointer to a fixed array is the pointee's (Types §6.4: `p[i]` is
## `deref(p)[i]`, one auto-deref, ranges included): annotated, inferred, from an offset, and spelled
## `deref(p)[lo..hi]`.
main := fn() -> u64 {
  mut arr : [u64; 3] = [40, 2, 7]
  p : ptr([u64; 3]) = ptr(arr)
  s : [u64] = p[0..2]
  if s.len != 2 or s[0] != 40 or s[1] != 2 { return 1 }
  t := p[1..3]
  if t.len != 2 or t[0] != 2 or t[1] != 7 { return 2 }
  d : [u64] = deref(p)[1..3]
  if d[0] != 2 or d[1] != 7 { return 3 }
  c : [u64] = arr[0..2]
  c[0] + s[1]
}
## expect: run 42

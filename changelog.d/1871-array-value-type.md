- An array value read through a pointer (`v : [u64; 2] = deref(p)` with `p : ptr([u64; 3])`), and an
  array assigned with `=`, must have the array type of its place. Another length or element type is now
  a type mismatch at check; it was accepted and ran with a different answer on each backend. (#1871)

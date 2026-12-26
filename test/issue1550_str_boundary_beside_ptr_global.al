## e2e / #1550 — `s[1]` inside the two-byte `é` is not a character boundary, so it traps (OP-9, Stdlib
## appendix §3.6), in a function that also takes a module global's address.
mut G : u64 = 0
main := fn() -> u64 {
  g := ptr(G)
  s : str = "é"
  b := s[1]
  u64(b)
}
## expect: trap

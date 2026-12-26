## #1342: a hexadecimal floating-point literal has the value it spells (Grammar §2.4): `h * 2^p`.
main := fn() -> u64 {
  a : f64 = 0x1p+0
  b : f64 = 0x1.8p+1
  c : f64 = 0x.8p+1
  d : f64 = 0x1.P-2
  if a != 1.0 { return 1 }
  if b != 3.0 { return 2 }
  if c != 1.0 { return 3 }
  if d != 0.25 { return 4 }
  42
}
## expect(x86_64): run 42

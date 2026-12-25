## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
pub k := fn() -> u64 { 20 }
pub run := fn() -> u64 {
  p := vec::P(v = 2)
  vec::g() + child::k() + p.v
}

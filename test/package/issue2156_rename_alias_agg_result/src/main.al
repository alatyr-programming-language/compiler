## Each alias has a name no function carries, so only its path names the callee.
mk2 := m::mk
wide2 := m::wide
weigh2 := m::weigh

main := fn() -> u64 {
  v := mk2()
  w := wide2(2)
  spare : m::S = m::S(a = 0, b = 0)
  return v.a + v.b + weigh2(v) + w.x * w.y * w.z - 24 + mk2().a + spare.a
}
## Compiled alone (the corpus walk), this file names the types of a module `m` it does not have.
## expect: reject

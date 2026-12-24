u16 := u64
valid := fn(in out s : a::S, in out c : u16) { a::add(s.q[1]) ; a::add(s.i.v) ; a::add(c) }
main := fn() -> u64 {
  mut s := a::S(n = 40, q = [1, 2], i = a::I(v = 3))
  mut c : u16 = 1
  valid(s, c)
  a::add(s.n)
  u64(s.n)
}
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject

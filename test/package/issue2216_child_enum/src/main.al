## Compiled alone (the corpus walk), this file names a module `geo` it does not have.
## expect: reject
main := fn() -> u64 {
  p := geo::os::kinds::P(a = 1, b = 20, c = 21)
  r : geo::os::kinds::Er = geo::os::mk(p)
  match r { A => { return 1 }; B(x) => { return x.a + x.b + x.c } }
}

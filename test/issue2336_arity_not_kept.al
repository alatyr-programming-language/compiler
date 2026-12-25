## Issue #2336 / Functions §1.4 (FN-7) — a program's own generic that does not take the call's number of
## arguments leaves a method call to the receiver's type: `v.push(42)` is `alloc::vec::push`, beside a
## one-parameter `push` of the program. At `a9c5fb87` the program's own ran and the element was lost.
##
## A control: parent e120af55 (x86_64) exits 42 as well.
push := fn(T : type, x : T) -> u64 { return 7 }
add := fn(in out v : alloc::vec::Vec(u64)) { v.push(42) }
main := fn() -> u64 {
  mut m := std::os::arena(65536).expect("arena")
  mut ar := m.region()
  mut v := alloc::vec::new(u64, ptr(ar))
  add(v)
  return u64(v.vlen()) + 34 + push(u64, 1)
}
## expect: run 42

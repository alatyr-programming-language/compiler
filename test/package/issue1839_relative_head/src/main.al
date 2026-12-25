bad := fn(got : u64, want : u64) -> u64 { if got == want { 0 } else { 1 } }
main := fn() -> u64 {
  v := x::Node(a = 7, b = 18)
  42 + bad(a::f(), 11) + bad(a::g(), 12) + bad(a::h(), 13) + bad(a::k(), 15) + bad(geo::vec::own(), 16) + bad(geo::c::near(), 17) + bad(v.b, 18)
}
## Compiled alone (the corpus walk), this file is a module of the package and no program.
## expect: reject

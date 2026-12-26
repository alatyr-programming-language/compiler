bad := fn(got : u64, want : u64) -> u64 { if got == want { 0 } else { 1 } }
main := fn() -> u64 {
  y : n::Node = n::Node(a = 4, b = 12)
  42 + bad(geo::c::rd(n::Node(a = 2, b = 11)), 11) + bad(geo::c::at(ptr(y)), 12) + bad(geo::c::mk(), 13) + bad(geo::c::via(n::Core(a = 5, b = 14)), 14) + bad(geo::c::hue(n::Color.Red(15)), 16) + bad(geo::own(), 7)
}
## Compiled alone (the corpus walk), this file is a module of the package and no program.
## expect: reject

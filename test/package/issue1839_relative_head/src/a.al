rd := fn(p : x::Node) -> u64 { p.b }
at := fn(p : ptr(x::Node)) -> u64 { deref(p).b }
hue := fn(c : x::Color) -> u64 {
  match c { x::Color::Red(v) => { return v + 1 }; x::Color::Blue(v) => { return v } }
}
pub f := fn() -> u64 { v := x::Node(a = 2, b = 11)
  v.b
}
pub g := fn() -> u64 { rd(x::Node(a = 3, b = 12)) }
pub h := fn() -> u64 { v := x::Node(a = 4, b = 13)
  at(ptr(v))
}
pub k := fn() -> u64 { hue(x::Color.Red(14)) }
## Compiled alone (the corpus walk), this file is a module of the package and no program.
## expect: reject

(Node, Color, Via) := n
pub rd := fn(x : Node) -> u64 { x.b }
pub at := fn(p : ptr(Node)) -> u64 { deref(p).b }
pub via := fn(x : Via) -> u64 { x.b }
pub mk := fn() -> u64 { x := Node(a = 3, b = 13)
  x.b
}
pub hue := fn(c : Color) -> u64 {
  match c { Color::Red(v) => { return v + 1 }; Color::Blue(v) => { return v } }
}
## Compiled alone (the corpus walk), this file is a module of the package and no program.
## expect: reject

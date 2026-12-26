Leaf := struct { a : u64, b : u64 }
Hue := enum { Blue(u64), Red(u64) }
Node := Leaf
Color := Hue
Via := Leaf
pub own := fn() -> u64 { x := Node(b = 7, a = 1)
  x.b
}
## Compiled alone (the corpus walk), this file is a module of the package and no program.
## expect: reject

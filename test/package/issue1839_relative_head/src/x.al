pub Leaf := struct { a : u64, b : u64 }
pub Hue := enum { Blue(u64), Red(u64) }
pub Node := Leaf
pub xb := fn(p : Node) -> u64 { p.b }
pub Color := Hue
## Compiled alone (the corpus walk), this file is a module of the package and no program.
## expect: reject

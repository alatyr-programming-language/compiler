pub Leaf := struct { b : u64, a : u64 }
pub Node := Leaf
pub rv := fn(p : Node) -> u64 { p.b }
pub own := fn() -> u64 { rv(vec::Node(a = 5, b = 16)) }
## Compiled alone (the corpus walk), this file is a module of the package and no program.
## expect: reject

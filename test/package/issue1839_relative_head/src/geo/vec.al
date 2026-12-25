pub Leaf := struct { b : u64, a : u64 }
pub Node := Leaf
pub own := fn() -> u64 { v := vec::Node(a = 5, b = 16)
  v.b
}
## Compiled alone (the corpus walk), this file is a module of the package and no program.
## expect: reject

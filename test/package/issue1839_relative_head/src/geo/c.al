pub near := fn() -> u64 { v := vec::Node(a = 6, b = 17)
  v.b
}
## Compiled alone (the corpus walk), this file is a module of the package and no program.
## expect: reject

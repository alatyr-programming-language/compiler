pub Node := struct { a : u64, b : u64 }
pub Tag := struct { a : u64, b : u64 }
pub own_n := fn() -> u64 { t := Node(a = 1, b = 7)
  g := Tag(a = 2, b = 7)
  h := unchecked bitcast(usize, ptr(t))
  p : ptr(Node) = unchecked bitcast(ptr(Node), h)
  deref(p).b - g.b
}
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject

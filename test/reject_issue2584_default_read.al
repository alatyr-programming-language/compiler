## #2584 / Functions §5.1, §5.4: `q` is immutable, but `q.v` is read through it (`p.f` is `deref(p).f`, Memory
## §1.6), and the default of `a` changes what it points to. So the order of the two can be seen, which the
## specification does not fix (spec #290).
Cell := struct { v : u64 }
mut C : Cell = Cell(v = 1)
bump := fn() -> u64 { C.v = C.v + 1 ; C.v }
two := fn(a : u64 = bump(), b : u64) -> u64 { a * 10 + b }
through := fn(q : ptr(Cell)) -> u64 { two(b = q.v) }
main := fn() -> u64 { through(ptr(C)) }
## expect: reject "leaves parameter `a` to its default, which would run before a written argument" "at line 8"

## #2584 / Functions §5.4, Types §5.3: `==` of two `Pt` is a function of this program, and it changes what the
## default of `a` reads. Only an operator of the language is known to show nothing.
Pt := struct { x : u64 }
mut N : u64 = 0
== := fn(p : Pt, q : Pt) -> bool { N = N + 1 ; p.x < q.x + N }
now := fn() -> u64 { N }
flag := fn(a : u64 = now(), b : bool) -> u64 { if b { a * 10 + 2 } else { a } }
main := fn() -> u64 { flag(b = Pt(x = 1) == Pt(x = 1)) }
## expect: reject "leaves parameter `a` to its default, which would run before a written argument" "at line 8"

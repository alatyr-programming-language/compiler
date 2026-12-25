## #2156 / Functions §1.4, §5.1 — an overload set in which one function has a default. The argument types choose
## the function, and the call takes the defaults of that function. The choice was made by the argument count:
## `f(6)` called the `bool` overload, which takes one argument too, and answered 1 for 9.
## spec: Functions §1.4, §5.1; Types §9.1
## expect: run 42
S := struct { a : u64, b : u64 }
f := fn(n : u64, k : u64 = 3) -> u64 { return n + k }
f := fn(b : bool) -> u64 { if b { return 1 } return 2 }
## the function without a default comes first here
g := fn(s : str) -> u64 { return s.len }
g := fn(n : u64, k : u64 = 4, j : u64 = 1) -> u64 { return n * k + j }
## two functions with a default each: the call takes the chosen one's
h := fn(n : u64, k : u64 = 5) -> u64 { return n + k }
h := fn(s : S, k : u64 = 7) -> u64 { return s.a + s.b + k }
## the `bool` function comes first: an integer literal is no `bool`
b := fn(on : bool) -> u64 { if on { return 1 } return 2 }
b := fn(n : u64, k : u64 = 3) -> u64 { return n + k }
## the parameter's type is spelled through an alias
N := u64
c := fn(n : N, k : u64 = 3) -> u64 { return n + k }
c := fn(on : bool) -> u64 { if on { return 1 } return 2 }
## in a generic the argument's type is each instance's own
via := fn(T : type, x : T) -> u64 { return f(x) }
due := fn(got : u64, want : u64, code : u64) -> u64 { if got == want { return 0 } return code }
main := fn() -> u64 {
  x : u64 = 6
  t := true
  s := S(a = 6, b = 1)
  mut r : u64 = 42
  r += due(f(6), 9, 1)
  r += due(x.f(), 9, 1)
  r += due(f(x + 1), 10, 1)
  r += due(f(6, 4), 10, 1)
  r += due(f(true), 1, 1)
  r += due(t.f(), 1, 1)
  r += due(f(x > 7), 2, 1)
  r += due(via(u64, x), 9, 1)
  r += due(b(6), 9, 1)
  r += due(b(true), 1, 1)
  r += due(c(6), 9, 1)
  r += due(c(false), 2, 1)
  r += due(g("abc"), 3, 1)
  r += due(g(2), 9, 1)
  r += due(g(2, 5), 11, 1)
  r += due(h(x), 11, 1)
  r += due(s.h(), 14, 1)
  r += due(h(S(a = 1, b = 2)), 10, 1)
  r
}

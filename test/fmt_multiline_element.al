## expect: run 42
## A list or an operator chain with an element that is laid out on several lines is wrapped one element
## per line, and so is the list around it (Tooling §4.3.3, TOOL-25, #1553).
E := enum { A, B }
a_function_with_a_long_name := fn(a : u64) -> u64 { a }
g := fn(a : u64, b : u64) -> u64 { a + b }
f := fn(e : E, y : u64) -> u64 {
  one := g(y, match e { A => 5; B => 6 })
  two := g(1, g(y, match e { A => a_function_with_a_long_name(11111111111); B => a_function_with_a_long_name(2) }))
  three := y + match e { A => a_function_with_a_long_name(1111111111111); B => a_function_with_a_long_name(22222) }
  if one != 42 { return 1 }
  if two != 11111111149 { return 2 }
  if three != 1111111111148 { return 3 }
  one
}
main := fn() -> u64 { f(E.A, 37) }

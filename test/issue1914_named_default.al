## #1914 / Functions §5.1, §5.2: a named call may omit an `in` parameter that has a default, wherever it
## stands in the list; the default is supplied. `add(a = 20)` is 20 + 10, `mid(c = 2, a = 5)` is
## 5 + 5 + 2 (a default between two named parameters), and `late(x = 0)` names a callee declared after
## its caller: 30 + 12 + 0 = 42. Every one of them was refused as "named call argument count does not
## match the function's arity", with no location.
add := fn(a : u64, b : u64 = 10) -> u64 { a + b }
mid := fn(a : u64, b : u64 = 5, c : u64) -> u64 { a + b + c }
main := fn() -> u64 {
  add(a = 20) + mid(c = 2, a = 5) + late(x = 0)
}
late := fn(x : u64, y : u64 = 0) -> u64 { x + y }
## expect: run 42

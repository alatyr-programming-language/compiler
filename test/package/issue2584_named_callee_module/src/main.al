diff := lib::diff
tick := lib::tick
Pt := struct { x : u64, y : u64 }
add := fn(a : u64, b : u64 = 2) -> u64 { a + b }
main := fn() -> u64 {
  if add(a = 40) != 42 { return 1 }
  if diff(b = 2, a = 44) != 42 { return 2 }
  p := Pt(y = 2, x = 40)
  if p.x + p.y != 42 { return 3 }
  ## Functions §5.4 across modules: the function made for the call belongs to `lib`
  if tick() != 1 or diff(b = tick(), a = tick()) != 1 { return 4 }
  42
}
## Compiled alone (the corpus walk), this file names a module `lib` it does not have.
## expect: reject

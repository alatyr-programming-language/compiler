(diff, tick, Me) := lib
Pt := struct { x : u64, y : u64 }
add := fn(a : u64, b : u64 = 2) -> u64 { a + b }
## the default is this module's constant, not the variable of its name in `other`
LIMIT : u64 = 7
capped := fn(a : u64 = LIMIT, b : u64) -> u64 { a * 10 + b }
of_me := fn(a : u64, b : Me) -> u64 { a * 10 + u64(b) }
main := fn() -> u64 {
  if add(a = 40) != 42 { return 1 }
  if diff(b = 2, a = 44) != 42 { return 2 }
  p := Pt(y = 2, x = 40)
  if p.x + p.y != 42 { return 3 }
  ## Functions §5.4 across modules: the function made for the call belongs to `lib`
  if tick() != 1 or diff(b = tick(), a = tick()) != 1 { return 4 }
  if capped(b = tick()) != 74 { return 5 }
  ## Types §4.6: the brand and its conversion are those of `lib`
  n := tick()
  if of_me(b = Me(n), a = tick() - n) != 27 { return 6 }
  42
}
## Compiled alone (the corpus walk), this file names a module `lib` it does not have.
## expect: reject

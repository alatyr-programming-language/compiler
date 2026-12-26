## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
## #2156 / Functions §5.1 — a call through an alias of another module's function gets the defaults it
## leaves out, as the qualified call it stands for does.
q := m::f
z := m::nine
v := m::w
main := fn() -> u64 {
  x : u64 = 6
  if m::f(1, 50) != 51 { return 6 }
  if m::f(6) != 9 { return 4 }
  if q(1, 50) != 51 { return 7 }
  if q(6) != 9 { return 1 }
  if x.q() != 9 { return 2 }
  if z() != 9 { return 3 }
  if q(6, 1) != 7 { return 5 }
  if v(7) != 42 { return 8 }
  if m::w(7) != 42 { return 9 }
  42
}

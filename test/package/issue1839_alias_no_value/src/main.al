main := fn() -> u64 {
  mut hue : u64 = 10
  hue = hue + 20
  hue + m::f()
}
## Compiled alone (the corpus walk), this file is a module of the package and no program.
## expect: reject

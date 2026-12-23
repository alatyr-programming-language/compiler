## `aarch64-ir` (#2190): generic instances with no legacy emitter beside them. `pick` is a generic of this
## module and, with the arguments' order reversed, of `m`; each is used at `u64` and at `u8`, so the program
## holds four instances whose labels differ only in the module or in the type.
pick := fn(T : type, a : T, b : T) -> T { a }
main := fn() -> u64 {
  w := pick(u64, 1000, 7)
  n := pick(u8, 200, 3)
  if w != 1000 or n != 200 { return 1 }
  if m::wide(1000, 7) != 7 { return 2 }
  if m::narrow(200, 3) != 3 { return 3 }
  42
}
## Compiled alone (the corpus walk), this file names a module `m` it does not have.
## expect: reject

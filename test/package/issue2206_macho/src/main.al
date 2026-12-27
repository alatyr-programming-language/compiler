pick := fn(T : type, first : bool, a : T, b : T) -> T { if first { a } else { b } }

## a global named as a function of `libSystem` that the program ends through
mut exit : usize = 0

pub main := fn() -> usize {
  n := count::of("banana", 97)        ## 3
  m := count::of("abc", 122)          ## 0
  if count::seen() != 9 { return 1 }
  if m != 0 { return 2 }
  exit = n * 14
  pick(usize, false, 7, exit)
}
## Compiled alone (the corpus walk), this file names a module `count` it does not have.
## expect: reject

pick := fn(T : type, first : bool, a : T, b : T) -> T { if first { a } else { b } }

pub main := fn() -> usize {
  n := count::of("banana", 97)        ## 3
  m := count::of("abc", 122)          ## 0
  if count::seen() != 9 { return 1 }
  if m != 0 { return 2 }
  pick(usize, false, 7, n * 14)
}
## Compiled alone (the corpus walk), this file names a module `count` it does not have.
## expect: reject

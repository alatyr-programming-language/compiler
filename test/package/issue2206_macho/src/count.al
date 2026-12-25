mut SEEN : usize = 0

## The bytes of `s` that equal `c`; `SEEN` counts every byte looked at.
pub of := fn(s : str, c : u8) -> usize {
  mut n : usize = 0
  mut i : usize = 0
  while i < s.len {
    if bytes(s)[i] == c { n = n + 1 }
    SEEN = SEEN + 1
    i = i + 1
  }
  n
}
pub seen := fn() -> usize { SEEN }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration,
## which is a Codegen-stage diagnostic before the linker (Manifest §3.2, TOOL-12).
## expect: reject

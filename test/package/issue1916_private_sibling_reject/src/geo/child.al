## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
pub run := fn() -> u64 { vec::g() + 2 }

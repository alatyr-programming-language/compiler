## The root's own `K`; `m::K` is the sibling's.
K : u64 = 1
main := fn() -> u64 { m::K + K }
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject

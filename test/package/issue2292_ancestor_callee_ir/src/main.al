main := fn() -> u64 { geo::child::run(1) + geo::child::leaf::run(1) - 8 }
## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject

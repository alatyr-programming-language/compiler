main := fn() -> u64 { geo::child::run(1) + geo::child::leaf::run(1) + geo::tag::by_brand(1) + geo::tag::by_only(1) + geo::tag::deep::by_brand(1) - 14 }
## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject

## sema — a module `atomic` of the program that declares no `load`: the call is of the built-in, and is judged as one.
module atomic
pub get := fn(p : ptr(mut u64)) -> u64 { atomic::load(p, Ordering.release) }
module app
main := fn() -> u64 { mut x : u64 = 42; atomic::get(ptr(x)) }
## expect: reject

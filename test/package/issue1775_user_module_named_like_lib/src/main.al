## The root calls the user module `char`.
main := fn() -> u64 { char::run() }
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject

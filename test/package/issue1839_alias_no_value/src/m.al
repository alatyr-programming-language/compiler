pub Event := struct { a : u64 }
pub Entry := enum { On(u64), Off }
pub Node := Event
pub Way := Entry
pub hue := Event
pub f := fn() -> u64 { x := Event(a = 12)
  x.a
}
## Compiled alone (the corpus walk), this file is a module of the package and no program.
## expect: reject

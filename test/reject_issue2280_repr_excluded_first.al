## #2280 / Comptime §9.2 — the active declaration is judged by its own `@repr`: 300 does not fit `u8`, and the
## excluded `u16` declaration before it is absent.
Level := @repr(u16) enum { A = 1, B = 2 } when target.os == Os.freebsd
Level := @repr(u8) enum { A = 1, B = 300 } when target.os != Os.freebsd
main := fn() -> u64 { match Level.B { Level::A => { 1 } Level::B => { 42 } } }
## expect: reject "at line 4"

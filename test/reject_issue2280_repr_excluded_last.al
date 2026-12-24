## #2280 / Comptime §9.2 — the twin of `reject_issue2280_repr_excluded_first.al` with the active declaration first.
Level := @repr(u8) enum { A = 1, B = 300 } when target.os != Os.freebsd
Level := @repr(u16) enum { A = 1, B = 2 } when target.os == Os.freebsd
main := fn() -> u64 { match Level.B { Level::A => { 1 } Level::B => { 42 } } }
## expect: reject "at line 2"

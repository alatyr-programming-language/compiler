## Comptime §9.2: the body of a declaration whose `when` is false is not checked, so neither the pin that
## `u8` cannot represent nor the two equal pins stop the build. The build checked both.
## expect: run 42
Wide := @repr(u8) enum { A = 1, B = 300 } when target.arch == Arch.aarch64

Twice := enum { A = 1, B = 1 } when target.arch == Arch.aarch64

main := fn() -> u64 { 42 }

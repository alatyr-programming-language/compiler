## #2212 — a `when` guard on `target.os` decides whether a declaration exists (Comptime §7.1, CT-5) on every
## backend. The twins folded only `Arch.<name>` in a guard, so every alternative of `part`, `rest` and `STEP`
## survived. The last alternative of each is for a target whose `os` equals no variant (TOOL-27, `wat`).
part := fn() -> u64 when target.os == Os.linux { 20 }
part := fn() -> u64 when target.os == Os.macos { 1 }
part := fn() -> u64 when target.os != Os.linux and target.os != Os.macos { 20 }
rest := fn() -> u64 when target.os == Os.macos { 2 }
rest := fn() -> u64 when not (target.os == Os.macos) { 12 }
STEP : u64 = 100 when target.os == Os.macos or target.os == Os.windows
STEP : u64 = 10 when target.os != Os.macos and target.os != Os.windows

main := fn() -> u64 { part() + rest() + STEP }
## expect: run 42

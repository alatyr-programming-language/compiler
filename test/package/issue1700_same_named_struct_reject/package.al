## #1700, Functions §2.3, Types §4.1: `a::S` has a `u32` field `n`, so `s.n` is no place of type `u64`, though
## `b::S` has a `u64` field of that name. The element and the nested field before it are places of type `u64`
## in `a`, not in `b`, and a program's own `u16 := u64` is `u64`: the one error is the last place.
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(
      arch = Arch.x86_64,
      os = Os.linux,
      env = Env.gnu,
      container = Container.elf,
      entry = "_start",
      output = "issue1700-same-named-struct-reject",
    ),
  ],
)
## expect: reject "type mismatch" "at line 7 in main"

## Issue #2051 / Declarations §5, Modules §3 — the payload components `Key` and `Tag` of `m::E` are `m`'s own alias
## and brand of `u64`, whatever `other` declares under these names. 2 * 10 + 5 + 1 + 16 = 42.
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
      kind = Kind.executable,
      output = "issue2051-scalar-namesake",
    ),
  ],
)
## expect: run 42

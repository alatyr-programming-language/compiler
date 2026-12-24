## #1994: modules `a` and `b` both declare a struct `F`, of one and of two words, and `gen::wrap` is
## instantiated at `b::F`. The shared IR builds an instance whose signature applies `Result` to a struct
## only when that struct is the only type of its name, so it refuses this one and `emit_fn` builds it.
## `ir1994_same_name_a` is the twin of this package over the other `F`: a builder that picked the first or the
## last `F` would answer wrong in one of the two. Both at once trap, #2267.
## expect: run 42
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
      output = "ir1994_same_name_b",
    ),
  ],
)

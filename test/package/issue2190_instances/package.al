## #2190: `aarch64-ir` on a package of generic instances. `pick` is declared in the root and in `m`, and
## the two answer different arguments; each is used at `u64` and at `u8`. Every function is built from the
## shared IR, so the program also runs where no legacy emitter defines an instance.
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
      output = "issue2190-instances",
    ),
  ],
)
## expect: run 42

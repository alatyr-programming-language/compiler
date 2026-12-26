## Issue #2156 / Declarations §5 — an alias of this module's struct is not an alias of an unrelated module's
## function of that name.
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
      output = "issue2156-alias-of-type-not-fn",
    ),
  ],
)
## expect: run 42

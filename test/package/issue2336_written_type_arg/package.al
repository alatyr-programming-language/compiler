## Issue #2336 / Functions §1.4 — `v.pk(u8, 5)` writes the type argument, so `b::pk` takes it as it stands.
## The namesake `z::pk` would take the receiver if the type arguments were left out, which they are not: the
## collected instance must be the one the emitted call names. A control: main e2e1f620 answers 42 too.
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
      output = "issue2336_written_type_arg",
    ),
  ],
)

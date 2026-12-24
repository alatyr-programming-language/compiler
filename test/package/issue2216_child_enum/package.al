## Issue #2216 — the mirror of `issue2216_alias_enum`: the alias `kinds := other::kinds` belongs to the
## parent `geo`, and `geo::os` has a child module `kinds` of its own. The child is nearer (Declarations §5),
## so `kinds::Er` in `geo::os` is `geo::os::kinds::Er`: 1 + 20 + 21 = 42. The alias's payload is one word.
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
      output = "issue2216-child-enum",
    ),
  ],
)
## spec: Modules §1, §3, §4.1; Declarations §5, §6.1
## expect: run 42

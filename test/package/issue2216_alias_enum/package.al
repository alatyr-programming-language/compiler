## Issue #2216 — the control for a head that is an alias of the spelling module. `kinds := other::kinds` in
## `geo::os` is nearer than the ancestor's child `geo::kinds` (Declarations §5), so `kinds::Er` is
## `other::kinds::Er` with its three-word payload: 1 + 20 + 21 = 42. The sibling's payload is one word.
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
      output = "issue2216-alias-enum",
    ),
  ],
)
## spec: Modules §1, §3, §4.1; Declarations §5, §6.1
## expect: run 42

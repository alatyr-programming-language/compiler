## Issue #2216 — an enum named through a sibling module inside a nested module. `kinds::Er` in `geo::os`
## is `geo::kinds::Er` (Modules §3, Declarations §5: an ancestor's items are in scope in every
## descendant). Before, `mk`'s payload was sized as no words and lost on x86_64 (2 for 12), and
## `Result(u64, kinds::Er)` was refused. (10 + 2) + 30 = 42.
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
      output = "issue2216-sibling-enum",
    ),
  ],
)
## spec: Modules §1, §3; Declarations §5, §6.1
## expect: run 42

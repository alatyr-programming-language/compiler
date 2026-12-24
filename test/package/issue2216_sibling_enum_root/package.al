## Issue #2216 — the control for `issue2216_sibling_enum` with a root module `kinds` that has an `Er` of
## its own, whose `B` carries no payload. In `geo::os` the nearest `kinds` is still `geo::kinds`
## (Modules §3, Declarations §5: the nearest scope first, the root last). Before, wasm took the root's
## `Er` and trapped. (10 + 2) + 30 = 42.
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
      output = "issue2216-sibling-enum-root",
    ),
  ],
)
## spec: Modules §1, §3; Declarations §5, §6.1
## expect: run 42

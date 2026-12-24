## #1777, Modules §4.5, §5 (MOD-8); Declarations §6.2 — `f := a::f`, then `(f, h) := b`: the listed projection binds
## `f` (Modules §4.1.1), so the module scope binds `f` twice. The two functions have one signature, so they
## are no overload set. Expected: check and build rc 1, located at the second binding, line 2 of `main`.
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
      output = "issue1777-alias-then-projection-reject",
    ),
  ],
)
## expect: reject "duplicate name" "at line 2"

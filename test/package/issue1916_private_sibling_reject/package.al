## #1916 (MOD-15, MOD-16): being in scope does not widen visibility. `geo::child` may name its sibling
## `vec` bare, but `vec::g` is private to `vec`, so the call is refused.
## expect: reject "the function is private to it" "at line 3"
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
      output = "issue1916_private_sibling_reject",
    ),
  ],
)

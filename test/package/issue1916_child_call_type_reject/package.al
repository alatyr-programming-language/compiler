## #1916 (Declarations §5, MOD-16): `x::f(3)` inside `a` calls the child `a::x::f`, which takes a `str`. The
## parent refused the head itself.
## expect: reject "type mismatch" "at line 3"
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
      output = "issue1916_child_call_type_reject",
    ),
  ],
)

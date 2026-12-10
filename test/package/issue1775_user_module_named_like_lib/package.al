## Issue #1775 — a user module `char` calls its own bare `to_upper`, which is `char::to_upper` of this
## package, not `base::char::to_upper` (Modules §5, Declarations §5): 97 - 55 = 42. The x86_64 legacy
## emitter once matched `base__char` by its last segment and ran the library function (65 for `a`).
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
      output = "issue1775-user-module-named-like-lib",
    ),
  ],
)
## expect: run 42

## Issue #1745: every member of an overload set reached ONLY through module-path calls from another
## module is emitted. x86_64 kept just the first-ranked member reachable, so `m::pick(u8(1))` called an
## unemitted `m__pick__u8` and the build failed at link. Expected exit 42: the `u64` member answers
## 40 + 1 and the `u8` member answers 1; neither is called from inside `m`.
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
      output = "issue1745-qualified-overload-only",
    ),
  ],
)
## expect: run 42

## #1922, Modules §5 — two imports of one name into one module clash: `main` projects the constant `LIMIT`
## from `util` and again from `other`. Expected: check and build rc 1, located at the second, line 3 of
## `main`.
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
      entry = "_start",
      output = "issue1922-projection-beside-projection-reject",
    ),
  ],
)
## expect: reject "duplicate name" "at line 3"

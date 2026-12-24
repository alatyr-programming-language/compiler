## #1922, Modules §5 — the projected `twice` is an alias of a function (MOD-4) with the signature of the one
## `main` declares, so the two are no overload set. Expected: check and build rc 1, located at the second
## binding, line 3 of `main`.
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
      output = "issue1922-decl-beside-alias-projection-reject",
    ),
  ],
)
## expect: reject "duplicate name" "at line 3"

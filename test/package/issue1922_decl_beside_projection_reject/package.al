## #1922, Modules §5 and Declarations §6.2 — a listed projection binds each name in the projecting module
## (Modules §4.1.1), so `main` binds `twice` twice in one scope: by `(twice) := util` and by its own
## function of the same signature. Expected: check and build rc 1, located at the second binding, line 3
## of `main`.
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
      output = "issue1922-decl-beside-projection-reject",
    ),
  ],
)
## expect: reject "duplicate name" "at line 3"

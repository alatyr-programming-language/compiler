## #1657 control, Modules §4.1: the argument of a generic instance is one type under each of its names: the
## projected `(T) := a` in `main`, the alias `T := a::T` in `alias`, and `T` in `a` itself. An unrelated
## `other::T` changes nothing. So the first error is the real one, at line 4 of `main`; `alias`, checked
## first, has none.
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
      output = "issue1657-after-reexported-argument-reject",
    ),
  ],
)
## expect: reject "type mismatch" "at line 4 in main"

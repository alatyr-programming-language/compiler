## #1700 control, Types §4.1: a struct is its declaration, not its name. `a::S` and `b::S` have fields of
## different types, and a field place of an `a::S` has the type `a` gives it, whether `a` is named by a
## path, by an alias, by a projection, or by a parameter's annotation. `p` also
## binds an annotated `ptr(S)`: what `check` finds for the name must not reach the emitter. The rule is
## `check`'s, so the calls with a field place only have to be accepted and built (`n` is never 0); what a
## field place evaluates to is `issue1696_field_place_arg`'s to hold.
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
      output = "issue1700-same-named-struct",
    ),
  ],
)
## expect: run 42

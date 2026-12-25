## Issue #2051 / Declarations §5, Modules §3 — the payload component `Key` of `m::E` is `m`'s own two-word struct.
## `other` declares a scalar `Key`, which `m` does not see. It was taken for the component, the refusal of a
## literal beside a component that is not a scalar was skipped, and the program answered 3 for 2.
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
      output = "issue2051-wide-namesake-neg",
    ),
  ],
)
## expect: reject "in a variant with several payload components" "at line 5"

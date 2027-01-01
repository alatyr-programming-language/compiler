## expect: run 42
## #2584 / Functions §5.5, Modules §3: a call that omits its allocator is completed from the function its name is
## bound to in the calling module, bare, through a module path or an alias. The last function of the name in the
## program was taken: its defaults were written into the call (52 for 42), and `plain`, which has no allocator
## parameter here, got an argument it does not take.
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, kind = Kind.executable, output = "issue2584_elided_callee_module"),
  ],
)

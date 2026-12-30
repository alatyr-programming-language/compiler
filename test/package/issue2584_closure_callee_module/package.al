## expect: run 42
## #2584 / Functions §6.2, Modules §3: a capturing closure passed by name is threaded into the function its call names
## from the calling module. The last function of the name in the program was copied for it, so the call of
## `ap` took that of module `other`, which has another type and adds nothing.
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, kind = Kind.executable, output = "issue2584_closure_callee_module"),
  ],
)

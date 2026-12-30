## expect: run 42
## #2584 / Functions §5.2, Modules §3: a named call takes the parameter list of the function its name is bound to in
## the calling module. Module `other` declares functions of the same names with the parameters exchanged and with
## other defaults; the last declaration of the name in the program was taken, so `add(a = …)` got the other default
## and `diff` its arguments exchanged. `Pt` is a struct here and a function there.
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, kind = Kind.executable, output = "issue2584_named_callee_module"),
  ],
)

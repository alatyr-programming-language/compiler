## expect: run 42
## #2188 — two modules each have a private function `helper`. The aarch64 verb's prune works on bare names,
## so it keeps the entry module alone and the call of `steps::run_all` is a trap (133, #41). `aarch64-ir` follows the callees the
## shared IR resolved, so both `helper`s are in the program. The two answer different values: calling the
## wrong one exits 41 or 43.
app := Package(
    version = "0.1.0",
    source_dir = "src",
    target_dir = "target",
    targets = [ Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "issue2188_two_helpers") ]
)

_start := fn() {
  r := main::main()
  exit(r)
}

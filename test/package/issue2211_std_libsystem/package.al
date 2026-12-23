## #2211 — `std::io` over the platform's own interface: system calls on Linux, `libSystem` on macOS (ABI
## appendix §5). A failure is `-errno` on both, and 9 is EBADF on both. `check_a64_macho_std` reads the text
## for `mac`. (12 bytes written) + (0 - -9) + 21 = 42.
app := Package(
    version = "0.1.0",
    source_dir = "src",
    target_dir = "target",
    targets = [
      Target(name = "host", arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf, entry = "_start", output = "issue2211_std_libsystem"),
      Target(name = "linux", machine = Machine.Linux(Arch.x86_64), entry = "_start", output = "issue2211_std_libsystem"),
      Target(name = "mac", machine = Machine.Macos(Arch.aarch64), entry = "_start", output = "issue2211_std_libsystem")
    ]
)

_start := fn() {
  r := main::main()
  exit(r)
}
## expect: run 42

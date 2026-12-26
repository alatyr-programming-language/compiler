## #2206 — what `aarch64-ir` refuses for `Machine.Macos`: a system call, which ABI appendix §5 does not have
## there, and `Startup.libc`, whose start-up files own the process entry.
app := Package(
    version = "0.1.0",
    source_dir = "src",
    target_dir = "target",
    targets = [
      Target(name = "mac_syscall", machine = Machine.Macos(Arch.aarch64), entry = "_start", output = "refused"),
      Target(name = "mac_libc", machine = Machine.Macos(Arch.aarch64, Startup.libc), output = "refused")
    ]
)

_start := fn() {
  r := main::main()
}
## expect: reject

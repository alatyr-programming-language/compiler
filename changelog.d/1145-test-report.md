- **`alatyr test` runs every test, prints each failure's message and ends with a summary** (#1145, Tooling
  §4.1): a failing test no longer stops the ones after it, an `Err` message or a trapping test's standard
  error stands on that test's line, and `alatyr test: 2 passed, 2 failed` closes the report. `-k` is still
  accepted and changes nothing.
- **`alatyr test <substring>` works without a manifest path** (#1144): the filter is the one operand that
  is not a `.al` file, and the value of an option such as `--target` is no longer taken for it.
- **`--target <name>` beside a bare file list is refused** (#571, Tooling §4): such a list has one unnamed
  target, for the host, and the option was ignored while an x86-64 artifact was reported as built.
  `wat`, `aarch64`, `riscv64` and `fmt` refuse a second file instead of ignoring it.

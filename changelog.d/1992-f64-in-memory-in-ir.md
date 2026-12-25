- **An `f64` in memory is built by the shared IR on x86_64 (#1992).** Struct fields, enum payloads, array and
  slice elements, `f64` places passed as `out` / `in out`, and `f64` values behind a pointer no longer send
  their function to the legacy emitter.

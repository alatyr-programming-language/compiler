## selfhost::cli — the self-hosted compiler's command-line front (step 1).
##
## Turns the GAS-emitting passes into a driveable tool: read the process arguments, resolve the
## assembler/linker on `$PATH`, and (in `driver`) write the emitted `.s` + invoke `as`/`ld` to
## produce an executable — all on the lean `rt` runtime (raw syscalls; no `std::process`/`std::io`,
## which the lean lower cannot compile). Process inputs are read from `/proc/self/<…>` (the kernel
## puts argv/environ on the stack, but the emitted `_start` does not forward it, so `/proc` is the
## portable source). Byte access is via the spec-canonical `bytes(s)[i]` (NOT `deref(bitcast(ptr(u8),
## …))`, which the self-host lower reads as a WORD — the documented type-discard byte facet).

## Raw Linux x86_64 unlink(2) used only for temporary artifacts created by manifest-less `run`/`test`.
## Package artifacts are deliberately retained under their manifest's `target_dir`; this declaration
## keeps the cleanup primitive local to the CLI while the runtime module is being used by another lane.
cli_unlink := @abi(syscall) fn(num : usize, path : usize) -> isize

## Read a whole `/proc` (or any) file at the NUL-terminated C-string `path_cstr` into a fresh
## `StrBuf` on `a`; return it as a `str` over the bytes read (0-len on open failure). `cap` is the
## budget for a file whose size the kernel will NOT report (every `/proc` file); a regular file is
## sized from the file itself, so `cap` cannot clip it. `truncated` is set to 1 iff the file held
## MORE bytes than the budget allowed — see `read_proc` below for why that must never be swallowed.
read_proc_lim := fn(in out a : rt::Arena, path_cstr : usize, cap : usize, in out truncated : usize) -> str {
  truncated = 0
  fd := rt::sys_open(2, path_cstr, 0, 0)
  if fd < 0 {
    mut miss := rt::strbuf(a, 8)
    return str_at(miss.data, 0)
  }
  ufd := unchecked bitcast(usize, fd)
  ## Size the buffer from the FILE when the kernel can say how big it is (`parser::embed` uses the
  ## same lseek pair): the read is then exact and truncation is IMPOSSIBLE, so `cap` never silently
  ## clips a source file. `/proc` files report size 0 — those keep `cap` as the budget, and the
  ## probe below decides whether the budget was actually enough.
  mut want := cap
  szr := rt::sys_lseek(8, ufd, 0, 2)                       ## lseek(fd, 0, SEEK_END) -> byte length
  rwd := rt::sys_lseek(8, ufd, 0, 0)                       ## lseek(fd, 0, SEEK_SET) -> rewind
  if szr > 0 { want = unchecked bitcast(usize, szr) + 16 }
  mut sb := rt::strbuf(a, want)
  mut done := false
  while done == false {
    ## bound each read by the remaining capacity (keep 8 bytes of slack) so a large file never
    ## overruns the buffer into the arena.
    mut room := 0
    if sb.len + 8 < want { room = want - sb.len - 8 }
    mut chunk := 8192
    if room < chunk { chunk = room }
    if chunk == 0 {
      ## The buffer is full. That is NOT the same as end-of-file: one more read decides which
      ## happened, and a short read is a fact the caller has to be told about (I11 - a truncated
      ## answer that looks like a complete one is exactly how a malformed `envp` reached execve).
      done = true
      probe := rt::bump(a, 8)
      np := rt::sys_read(0, ufd, probe, 8)
      if np > 0 { truncated = 1 }
    } else {
      nr := rt::sys_read(0, ufd, rt::sb_addr(sb) + sb.len, chunk)
      if nr <= 0 { done = true } else { sb.len = sb.len + unchecked bitcast(usize, nr) }
    }
  }
  cc := rt::sys_close(3, ufd)
  return str_at(sb.data, sb.len)
}

## The `str` at the NUL-terminated C-string address `p` (the inverse of `cstr`), for naming a file
## in a diagnostic.
cstr_str := fn(p : usize) -> str {
  mut n : usize = 0
  while bytes(str_at(p + n, 1))[0] != 0 { n = n + 1 }
  return str_at(p, n)
}

## Report a read that stopped at the capacity rather than at end-of-file. A silently short read is
## a wrong answer wearing a right answer's shape: it truncated `/proc/self/environ` mid-entry, which
## is how `build_envp` came to emit an unterminated `envp` array (see `build_envp`).
truncation_error := fn(in out a : rt::Arena, path_cstr : usize, cap : usize) {
  path := cstr_str(path_cstr)
  mut b := rt::strbuf(a, path.len + 160)
  rt::push_str(b, "alatyr: ")
  rt::push_str(b, path)
  rt::push_str(b, ": more than ")
  rt::push_int(b, cap)
  rt::push_str(b, " bytes; the rest was NOT read")
  msg := str_at(b.data, b.len)
  tool_error(msg)
}

## Read a whole file, REPORTING a truncated read on stderr. Every caller that can simply not cope
## with a short read uses this; the callers that must also FAIL (the process environment, which is
## handed to execve) call `read_proc_lim` and act on the flag themselves.
pub read_proc := fn(in out a : rt::Arena, path_cstr : usize, cap : usize) -> str {
  mut tr : usize = 0
  s := read_proc_lim(a, path_cstr, cap, tr)
  if tr != 0 { truncation_error(a, path_cstr, cap) }
  return s
}

## Build the NUL-terminated C-string for `path` (a span, not NUL-terminated) in a scratch StrBuf
## on `a`; return its address (for `sys_open`/`sys_execve`).
pub cstr := fn(in out a : rt::Arena, path : str) -> usize {
  mut pb := rt::strbuf(a, path.len + 8)
  mut k : usize = 0
  while k < path.len { kk := rt::push_byte(pb, bytes(path)[k]); k = k + 1 }
  kn := rt::push_byte(pb, 0)
  return unchecked bitcast(usize, rt::strbuf_base(pb))
}

## The whole process argv as a `str` (NUL-separated "prog\0arg1\0arg2\0…"), read from
## /proc/self/cmdline.
pub read_cmdline := fn(in out a : rt::Arena) -> str {
  pa := cstr(a, "/proc/self/cmdline")
  ## ARG_MAX-sized, not 64 KiB: argv and the environment share one kernel budget of a quarter of the
  ## stack rlimit (2 MiB on a default 8 MiB stack), so anything the kernel accepted fits here. A
  ## short read used to DROP arguments silently — the same truncation defect as the environ read.
  return read_proc(a, pa, 2097152)
}

## The number of NUL-separated arguments in a cmdline `str`. /proc/self/cmdline ends in a trailing
## NUL after the last arg, so the count is the number of NUL terminators.
pub arg_count := fn(cmd : str) -> usize {
  mut n : usize = 0
  mut i : usize = 0
  while i < cmd.len {
    if bytes(cmd)[i] == 0 { n = n + 1 }
    i += 1
  }
  return n
}

## The i-th (0-based) NUL-separated argument of a cmdline `str`, as a `str` span (0-len if past the
## end). Skips `i` NUL-terminated fields, then spans to the next NUL.
pub arg_at := fn(cmd : str, i : usize) -> str {
  mut off : usize = 0
  mut idx : usize = 0
  while idx < i and off < cmd.len {
    while off < cmd.len and bytes(cmd)[off] != 0 { off = off + 1 }
    off += 1
    idx += 1
  }
  mut e := off
  while e < cmd.len and bytes(cmd)[e] != 0 { e = e + 1 }
  if off > cmd.len { off = cmd.len }
  if e > cmd.len { e = cmd.len }
  base := cmd.ptr
  return str_at(base + off, e - off)
}

## Resolve a program `name` (e.g. "as"/"ld") to an ABSOLUTE NUL-terminated C-string by searching
## `$PATH` inside the ALREADY-READ environment block `env` (NUL-separated `KEY=VAL`); returns the
## C-string address of the first `<dir>/<name>` that exists (probed via `sys_open` O_RDONLY), or 0
## if none is found. execve needs an absolute path; this is the lean `execvp`-style search the
## driver uses for as/ld (Tooling §6.1 — resolution on `$PATH`, never a silent fallback).
##
## `env` is a PARAMETER, not a second `/proc/self/environ` read. It used to re-read the environment
## into the SAME arena the caller had just built its execve `envp` array out of, so the caller's
## `envp` was immediately followed by a fresh 64 KiB environ copy and then by these `<dir>/<name>`
## candidate strings — which is why an `envp` array that ran one word long overflowed straight into
## a PATH probe string ("…n/as" showed up as an environment pointer). One read, one buffer, one
## answer: the environment the tool is handed and the `$PATH` it is found on are now the same bytes.
pub resolve_in_path := fn(in out a : rt::Arena, env : str, name : str) -> usize {
  mut i : usize = 0
  mut pvs : usize = 0
  mut pve : usize = 0
  mut found := false
  while i < env.len and found == false {
    if i + 5 <= env.len and bytes(env)[i] == 80 and bytes(env)[i + 1] == 65 and bytes(env)[i + 2] == 84 and bytes(env)[i + 3] == 72 and bytes(env)[i + 4] == 61 {
      pvs = i + 5
      mut e := pvs
      while e < env.len and bytes(env)[e] != 0 { e = e + 1 }
      pve = e
      found = true
    } else {
      while i < env.len and bytes(env)[i] != 0 { i = i + 1 }
      i += 1
    }
  }
  if found == false { return 0 }
  mut ds := pvs
  mut res : usize = 0
  while ds < pve and res == 0 {
    mut de := ds
    while de < pve and bytes(env)[de] != 58 { de = de + 1 }
    mut cb := rt::strbuf(a, (de - ds) + name.len + 16)
    mut k := ds
    while k < de { kk := rt::push_byte(cb, bytes(env)[k]); k = k + 1 }
    ksl := rt::push_byte(cb, 47)
    mut m : usize = 0
    while m < name.len { mm := rt::push_byte(cb, bytes(name)[m]); m = m + 1 }
    kn := rt::push_byte(cb, 0)
    ca := unchecked bitcast(usize, rt::strbuf_base(cb))
    fd := rt::sys_open(2, ca, 0, 0)
    if fd >= 0 { cc := rt::sys_close(3, unchecked bitcast(usize, fd)); res = ca }
    ds = de + 1
  }
  return res
}

## Read the process environment for a toolchain hand-off, as ONE buffer that is both the `envp`
## source and the `$PATH` source. `truncated` is 1 iff the environment did not fit — the caller MUST
## refuse to spawn anything in that case (see `env_truncation_error`), because a mid-entry cut is
## exactly what `build_envp` cannot represent.
read_environ := fn(in out a : rt::Arena, in out truncated : usize) -> str {
  ec := cstr(a, "/proc/self/environ")
  ## ARG_MAX-sized (see `read_cmdline`): the kernel would have refused to start THIS process with a
  ## bigger environment, so a legitimate environment always fits and the error below stays unreachable.
  return read_proc_lim(a, ec, 2097152, truncated)
}

## The diagnostic for an environment that did not fit. It is a TOOLING diagnostic about the process
## environment (Tooling §6.1), never a statement about the emitted code.
env_truncation_error := fn() {
  tool_error("alatyr: the process environment is larger than alatyr can read (2 MiB); refusing to hand a truncated environment to the toolchain")
}

## Store a word `val` at byte address `addr` (for building execve's argv/envp pointer arrays). Every
## caller computes the slot address as a `usize` (`av + k * 8`), so `addr` is a `usize` and the one
## reinterpretation happens here, explicitly (#529). It was a `ptr(mut u8)` that every call reached
## only through the implicit usize->ptr seam; wrapping each argument instead would have put the
## `+ k * 8` arithmetic inside the `unchecked` scope and dropped its overflow guard.
pub wword := fn(addr : usize, val : usize) {
  p : ptr(mut usize) = unchecked bitcast(ptr(mut usize), addr)
  deref(p) = val
}

## Concatenate two `str`s into a fresh StrBuf on `a`; return the result as a `str`.
pub cat2 := fn(in out a : rt::Arena, s1 : str, s2 : str) -> str {
  mut b := rt::strbuf(a, s1.len + s2.len + 16)
  k1 := rt::push_str(b, s1)
  k2 := rt::push_str(b, s2)
  return str_at(b.data, b.len)
}

## Build an execve `envp` pointer array from the NUL-separated `environ` str: one pointer per
## entry (pointing in-place into the buffer, which is already NUL-terminated per entry) + a
## trailing 0 word. Returns the array's address. Passing the real environ lets the NixOS `as`/`ld`
## wrapper scripts find their NIX_* / PATH vars.
##
## THE ARRAY IS SIZED BY THE NUMBER OF POINTERS THE FILL LOOP WRITES, and the fill loop is bounded
## by that same number. It used to be sized `(NUL count + 1) * 8` while the loop ran once per
## ENTRY — one iteration MORE than the NUL count whenever the buffer did not end in a NUL, which a
## truncated `/proc/self/environ` read produced. The extra iteration put a pointer in the slot
## reserved for the terminator and wrote the terminating 0 word 8 bytes PAST the block. The result
## was an `envp` array with no terminator: execve walked off its end into the next arena allocation
## and failed EFAULT, the child exited 127, and the driver blamed the assembler.
##
## Two guards, in that order. An entry with no NUL is not a C string and can never be handed to
## execve, so reaching here with one means the caller skipped the environment check: that TRAPS,
## it is not quietly repaired (I11 — a short buffer fails loud, it never yields aliasing memory).
## Independently, the `k < cnt` bound makes the terminator's slot structurally in-bounds, so no
## future caller can reproduce the overrun even if the trap is ever relaxed.
pub build_envp := fn(in out a : rt::Arena, env : str) -> usize {
  base := unchecked bitcast(usize, env.ptr)
  mut cnt : usize = 0
  mut i : usize = 0
  while i < env.len {
    if bytes(env)[i] == 0 { cnt = cnt + 1 }
    i += 1
  }
  if env.len > 0 and bytes(env)[env.len - 1] != 0 {
    panic("cli: refusing to build an execve envp from an environment buffer whose last entry has no NUL terminator (a truncated /proc/self/environ read)")
  }
  arr := rt::bump(a, (cnt + 1) * 8)
  mut k : usize = 0
  mut off : usize = 0
  while off < env.len and k < cnt {
    wword(arr + k * 8, base + off)
    while off < env.len and bytes(env)[off] != 0 { off = off + 1 }
    off += 1
    k += 1
  }
  wword(arr + k * 8, 0)
  return arr
}

## Remove one path if it exists. `unlink(2)` reports an error for an absent file, which is harmless
## here: cleanup must be best-effort after an assembler/linker failure and must not replace the original
## diagnostic with a second cleanup error.
unlink_artifact := fn(in out a : rt::Arena, path : str) {
  path_c := cstr(a, path)
  ignored := cli_unlink(87, path_c)
}

## Construct a split-link intermediate name beside `<out>`, using the source module path when
## available (for example `geometry__vec.s` / `.o`).
## Keep the returned string in a local before passing it to `unlink_artifact`; this is the same
## self-host string materialization boundary used by the link path itself.
split_artifact_path := fn(in out a : rt::Arena, out : str, i : usize, suffix : str) -> str {
  mut b := rt::strbuf(a, out.len + suffix.len + 48)
  k0 := rt::push_str(b, out)
  k1 := rt::push_byte(b, 46)
  rt::push_int(b, i)
  k2 := rt::push_str(b, suffix)
  str_at(b.data, b.len)
}

## Return the driver's exact span-to-input list when a split build has one. The raw CLI path list is
## only the front-end input order; declaration-module ranges can additionally contain the package root,
## ambient modules, and synthetic manifest declarations, so it is not a safe attribution source.
emission_paths_for := fn(paths : str) -> str {
  p := driver::emission_paths_ptr()
  n := driver::emission_paths_len()
  if p != 0 and n != 0 { return str_at(p, n) }
  return paths
}

## The stable module-path stem for a split span. Package paths normally contain `/src/`; strip that
## source root, remove `.al`, and mangle path separators to `__` (Modules §6.1). Bare inputs fall
## back to the file basename. The final span is the compiler-generated monomorphized instance set.
split_module_path := fn(in out a : rt::Arena, paths : str, i : usize, nspan : usize) -> str {
  if i + 1 == nspan { return "instances" }
  span_paths := emission_paths_for(paths)
  ip := emission_input_path(span_paths, i)
  mut start : usize = 0
  mut j : usize = 0
  while j + 4 < ip.len {
    if bytes(ip)[j] == 47 and bytes(ip)[j + 1] == 115 and bytes(ip)[j + 2] == 114 and bytes(ip)[j + 3] == 99 and bytes(ip)[j + 4] == 47 { start = j + 5 }
    j += 1
  }
  if start == 0 {
    j = 0
    while j < ip.len { if bytes(ip)[j] == 47 { start = j + 1 } ; j += 1 }
  }
  mut end := ip.len
  if end >= 3 and bytes(ip)[end - 3] == 46 and bytes(ip)[end - 2] == 97 and bytes(ip)[end - 1] == 108 { end -= 3 }
  mut b := rt::strbuf(a, end - start + 32)
  if ip == "<unmapped-module>" {
    rt::push_str(b, "<unmapped-module>__")
    rt::push_int(b, i)
  } else {
    mut k := start
    while k < end {
      if bytes(ip)[k] == 47 { rt::push_str(b, "__") } else { rt::push_byte(b, bytes(ip)[k]) }
      k += 1
    }
  }
  return str_at(b.data, b.len)
}

split_module_artifact_path := fn(in out a : rt::Arena, out : str, paths : str, i : usize, nspan : usize, suffix : str) -> str {
  d := dir_of(out)
  stem := split_module_path(a, paths, i, nspan)
  mut b := rt::strbuf(a, d.len + stem.len + suffix.len + 32)
  if d.len != 0 { rt::push_str(b, d); rt::push_byte(b, 47) }
  rt::push_str(b, stem)
  ## Several declaration ranges can legitimately share one source path (the package root and
  ## manifest-generated declarations are the current example). Keep every intermediate name unique
  ## by span index; otherwise ld receives the same `.o` twice and reports duplicate local rodata labels.
  rt::push_str(b, "__")
  rt::push_int(b, i)
  rt::push_str(b, suffix)
  return str_at(b.data, b.len)
}

## Delete every file the split or single-object link path can create for a temporary artifact. A
## package caller never invokes this function: TOOL-10 intentionally leaves its `.s`/`.o`, sidecars and
## executable under `target_dir` for inspection. `spanbase` identifies the split case, including a
## partially completed link where only an initial subset of span files exists.
cleanup_temp_artifact := fn(in out a : rt::Arena, out : str, spanbase : usize, paths : str) {
  mut nspan := 0
  if spanbase != 0 {
    nspan = rt::rec_get(unchecked bitcast(ptr(mut u8), spanbase), 0)
  }
  if nspan > 1 {
    mut i := 0
    while i < nspan {
      sp := split_module_artifact_path(a, out, paths, i, nspan, ".s")
      unlink_artifact(a, sp)
      op := split_module_artifact_path(a, out, paths, i, nspan, ".o")
      unlink_artifact(a, op)
      i += 1
    }
    mp := cat2(a, out, ".manifest")
    unlink_artifact(a, mp)
    ip := cat2(a, out, ".interface")
    unlink_artifact(a, ip)
  } else {
    ss := cat2(a, out, ".s")
    unlink_artifact(a, ss)
    oo := cat2(a, out, ".o")
    unlink_artifact(a, oo)
  }
  unlink_artifact(a, out)
}

## Join args [fi, n) of `cmd` into a newline-separated path list `str` (the form compile_files
## expects). Extracted so `run_cli` stays small (the self-host lower has a per-function complexity
## ceiling — keep each driver fn lean).
pub join_files := fn(in out a : rt::Arena, cmd : str, fi : usize, n : usize) -> str {
  mut pb := rt::strbuf(a, 1048576)
  mut i := fi
  while i < n {
    f := arg_at(cmd, i)
    ks := rt::push_str(pb, f)
    kn := rt::push_byte(pb, 10)
    i += 1
  }
  return str_at(pb.data, pb.len)
}

## execve `prog_c` with argv = [prog_c, a1, a2, a3, NULL] and `envp`; block until it exits; return
## the CLASSIFIED outcome (`rt::Spawned` — check `.kind` for "the tool could not be run at all"
## BEFORE reading `.code`, the tool's own status). The 3-argument shape both `as <in> -o <out>`
## invocations need.
pub exec4 := fn(in out a : rt::Arena, prog_c : usize, a1 : usize, a2 : usize, a3 : usize, envp : usize) -> rt::Spawned {
  av := rt::bump(a, 40)
  wword(av + 0, prog_c)
  wword(av + 8, a1)
  wword(av + 16, a2)
  wword(av + 24, a3)
  wword(av + 32, 0)
  return rt::run(a, prog_c, av, envp)
}

## Like exec4 but with FIVE positional args (argv `[prog, a1..a5, NULL]`) — used to pass `ld … -e <entry>`
## when the manifest selects a non-default ELF entry symbol. Same `rt::Spawned` contract.
pub exec6 := fn(in out a : rt::Arena, prog_c : usize, a1 : usize, a2 : usize, a3 : usize, a4 : usize, a5 : usize, envp : usize) -> rt::Spawned {
  av := rt::bump(a, 56)
  wword(av + 0, prog_c)
  wword(av + 8, a1)
  wword(av + 16, a2)
  wword(av + 24, a3)
  wword(av + 32, a4)
  wword(av + 40, a5)
  wword(av + 48, 0)
  return rt::run(a, prog_c, av, envp)
}

## Run the current compiler again with the original argv, replacing the reserved `--target all`
## selector by one concrete target name. Reusing the complete argv preserves profile, target-dir,
## manifest and option-order behavior; each child then enters the already-tested single-target command
## pipeline with its own target selection globals and output path. `drop_selector` handles a one-target
## manifest whose Target.name is optional: `--target all` still means the sole default target. The same
## rewrite serves `plan` and `build --plan`; both commands remain the child's original argv surface.
run_target_command := fn(in out a : rt::Arena, exe_c : usize, cmd : str, n : usize, target : str, drop_selector : bool, envp : usize) -> rt::Spawned {
  av := rt::bump(a, (n + 1) * 8)
  mut i : usize = 0
  mut k : usize = 0
  while i < n {
    x := arg_at(cmd, i)
    mut selector := false
    if x == "--target" and i + 1 < n and arg_at(cmd, i + 1) == "all" { selector = true }
    if selector {
      if drop_selector {
        i += 2
      } else {
        wword(av + k * 8, cstr(a, x))
        k += 1
        wword(av + k * 8, cstr(a, target))
        k += 1
        i += 2
      }
    } else {
      if i == 0 { wword(av + k * 8, exe_c) }
      else { wword(av + k * 8, cstr(a, x)) }
      k += 1
      i += 1
    }
  }
  wword(av + k * 8, 0)
  return rt::run(a, exe_c, av, envp)
}

## Run a config-only check for one concrete target. `--target all` is a multi-artifact selection, so
## every selected target must pass the ordinary check path before the first build child can create an
## artifact. Replacing `build` with `check` keeps the manifest parser, selected target publication,
## profile validation, and source/type checks in one authoritative path; no shell is involved.
run_target_check := fn(in out a : rt::Arena, exe_c : usize, cmd : str, n : usize, target : str, drop_selector : bool, envp : usize) -> rt::Spawned {
  av := rt::bump(a, (n + 1) * 8)
  mut i : usize = 0
  mut k : usize = 0
  while i < n {
    x := arg_at(cmd, i)
    if i == 1 {
      wword(av + k * 8, cstr(a, "check"))
      k += 1
      i += 1
    } else {
      ## `build --plan --target all` reuses this preflight, but `--plan` belongs to build and must not
      ## leak into the check child (which would otherwise reject it before checking the target).
      if x == "--plan" {
        i += 1
      } else {
        mut selector := false
        if x == "--target" and i + 1 < n and arg_at(cmd, i + 1) == "all" { selector = true }
        if selector {
          if drop_selector {
            i += 2
          } else {
            wword(av + k * 8, cstr(a, x))
            k += 1
            wword(av + k * 8, cstr(a, target))
            k += 1
            i += 2
          }
        } else {
          if i == 0 { wword(av + k * 8, exe_c) }
          else { wword(av + k * 8, cstr(a, x)) }
          k += 1
          i += 1
        }
      }
    }
  }
  wword(av + k * 8, 0)
  return rt::run(a, exe_c, av, envp)
}

## Write one fragment to stderr. Verbose build telemetry composes dynamic paths without allocating more
## StrBufs after the linker has used most of the command arena; the caller owns line boundaries.
tool_stderr_piece := fn(msg : str) {
  w := rt::sys_write(1, 2, unchecked bitcast(usize, msg.ptr), msg.len)
}

tool_stderr_newline := fn() {
  nl := "\n"
  n := rt::sys_write(1, 2, unchecked bitcast(usize, nl.ptr), nl.len)
}

## Write one complete line to stderr. Toolchain failures use this primitive for their diagnostics, and
## successful manifest builds use it for their optional summary while stdout remains machine-readable.
tool_stderr_line := fn(msg : str) {
  tool_stderr_piece(msg)
  tool_stderr_newline()
}

## Report a toolchain failure on stderr. Every `link_exe` failure path used to return a BARE numeric
## code with no message at all — so `alatyr build` in a shell without binutils exited 11 in total
## silence, and a link error exited 14 with only `ld`'s own line and nothing saying which alatyr step
## produced it. The status codes are unchanged; only the diagnostic is new.
tool_error := fn(msg : str) {
  tool_stderr_line(msg)
}

## Report a failure to RUN a toolchain program at all. This is a DIFFERENT diagnosis from "the tool
## ran and rejected its input", and the two must never share a message: `link_exe` used to print
## "the assembler (`as`) rejected the emitted assembly" for a spawn failure too, and `rt::run`
## folded its own fork/wait errors into the same non-zero return — so a driver defect read as a
## codegen regression and was chased in the wrong subsystem for weeks. Tooling §6.1 puts a failed
## toolchain hand-off in the Tooling class: name the tool, say what failed, and claim nothing about
## the emitted code.
spawn_error := fn(in out a : rt::Arena, role : str, tool : str, sp : rt::Spawned) {
  mut b := rt::strbuf(a, role.len + tool.len + 256)
  rt::push_str(b, "alatyr: could not run the ")
  rt::push_str(b, role)
  rt::push_str(b, " (`")
  rt::push_str(b, tool)
  rt::push_str(b, "`): ")
  if sp.kind == 1 {
    rt::push_str(b, "execve failed, errno ")
    rt::push_int(b, 0 - sp.code)
  } else if sp.kind == 2 {
    rt::push_str(b, "fork failed, errno ")
    rt::push_int(b, 0 - sp.code)
  } else if sp.kind == 3 {
    rt::push_str(b, "wait4 failed, errno ")
    rt::push_int(b, 0 - sp.code)
  } else {
    rt::push_str(b, "the exec-status pipe could not be created, errno ")
    rt::push_int(b, 0 - sp.code)
  }
  rt::push_str(b, " -- the tool never ran, so this says nothing about the emitted code")
  msg := str_at(b.data, b.len)
  tool_error(msg)
}

## Write the emitted GAS `[gbase, gbase+glen)` to `<out>.s`, then assemble + link it into the
## executable `<out>` by driving `as`/`ld` (resolved on $PATH, execve'd with the real environ).
## Returns 0, or 10 (write) / 11 (no as) / 12 (no ld) / 13 (`as` RAN and rejected the input) /
## 14 (`ld` ran and failed) / 19 (a tool could not be RUN AT ALL — fork/execve/wait failed) /
## 21 (the process environment could not be read whole), each accompanied by a stderr diagnostic.
## 13/14 and 19 are deliberately distinct codes: the first pair is about the input, 19 is about
## this driver and its environment.
## `libnames` (newline-joined foreign-library names → `-l<name>`) + `lflags` (newline-joined
## `linker_flags`) + `any_dyn` (any lib is `LinkMode.dynamic`) drive MOD-9 foreign-library linking:
## when BOTH lists are empty the plain raw-`ld` path below runs unchanged (the compiler's own build
## has no libs → byte-identical → the TOOL-1 fixpoint holds); otherwise `link_with_libs` links via
## `cc` (any dynamic lib) or `ld -static` (all static). Non-manifest callers pass "", false, "".
pub link_exe := fn(in out a : rt::Arena, out : str, gbase : usize, glen : usize, entry : str, libnames : str, any_dyn : bool, lflags : str) -> usize {
  ## Bind each `str`-returning intermediate to a LOCAL before forwarding it as a `str` argument:
  ## the lean self-host lower passes a `str` PARAM by pointer, so an inline str-returning call as a
  ## str arg (`cstr(a, cat2(…))`) would forward only the value's data pointer (%rax), dropping the
  ## length (%rdx) — the callee then mis-reads the bytes as a {ptr,len} pair. A `name := <str-call>`
  ## binding materializes the {ptr,len} into a 2-word slot, and a str LOCAL forwards correctly.
  ssfx := cat2(a, out, ".s")
  osfx := cat2(a, out, ".o")
  outs_c := cstr(a, ssfx)
  outo_c := cstr(a, osfx)
  out_c := cstr(a, out)
  w := rt::write_file(outs_c, gbase, glen)
  if w != 0 { tool_error("alatyr: cannot write the emitted assembly"); return 10 }
  mut etr : usize = 0
  environ := read_environ(a, etr)
  if etr != 0 { env_truncation_error(); return 21 }
  envp := build_envp(a, environ)
  as_c := resolve_in_path(a, environ, "as")
  ld_c := resolve_in_path(a, environ, "ld")
  if as_c == 0 { tool_error("alatyr: `as` not found on PATH (the assembler is required to build)"); return 11 }
  if ld_c == 0 { tool_error("alatyr: `ld` not found on PATH (the linker is required to build)"); return 12 }
  dash_o := cstr(a, "-o")
  ra := exec4(a, as_c, outs_c, dash_o, outo_c, envp)
  if ra.kind != 0 { spawn_error(a, "assembler", "as", ra); return 19 }
  if ra.code != 0 { tool_error("alatyr: the assembler (`as`) rejected the emitted assembly"); return 13 }
  ## MOD-9: with foreign libraries / linker_flags, hand off to `link_with_libs` (cc/ld with a
  ## dynamically-built argv). With NEITHER (the compiler's own self-build, and every non-manifest
  ## build), fall through to the plain raw-`ld` path below — byte-identical to before → fixpoint-neutral.
  if libnames.len > 0 or lflags.len > 0 {
    return link_with_libs(a, outo_c, out_c, entry, libnames, any_dyn, lflags, environ, envp)
  }
  ## Default ELF entry (`_start`) → the plain 3-arg `ld` (byte-identical to before / the self-build);
  ## a custom manifest entry → `ld … -e <entry>` so the loader jumps to that symbol.
  if entry == "_start" {
    rl := exec4(a, ld_c, outo_c, dash_o, out_c, envp)
    if rl.kind != 0 { spawn_error(a, "linker", "ld", rl); return 19 }
    if rl.code != 0 { tool_error("alatyr: the linker (`ld`) failed"); return 14 }
  } else {
    dash_e := cstr(a, "-e")
    entry_c := cstr(a, entry)
    rl := exec6(a, ld_c, outo_c, dash_o, out_c, dash_e, entry_c, envp)
    if rl.kind != 0 { spawn_error(a, "linker", "ld", rl); return 19 }
    if rl.code != 0 { tool_error("alatyr: the linker (`ld`) failed"); return 14 }
  }
  return 0
}

## Assemble a library object without inventing an executable entry point. The emitted GAS is retained as
## `<out>.s` for diagnostics/reproducibility, while `<out>` is the requested object artifact.
assemble_object := fn(in out a : rt::Arena, out : str, gbase : usize, glen : usize) -> usize {
  ssfx := cat2(a, out, ".s")
  outs_c := cstr(a, ssfx)
  out_c := cstr(a, out)
  w := rt::write_file(outs_c, gbase, glen)
  if w != 0 { tool_error("alatyr: cannot write the library assembly"); return 10 }
  mut etr : usize = 0
  environ := read_environ(a, etr)
  if etr != 0 { env_truncation_error(); return 21 }
  envp := build_envp(a, environ)
  as_c := resolve_in_path(a, environ, "as")
  if as_c == 0 { tool_error("alatyr: `as` not found on PATH (the assembler is required for library targets)"); return 11 }
  dash_o := cstr(a, "-o")
  ra := exec4(a, as_c, outs_c, dash_o, out_c, envp)
  if ra.kind != 0 { spawn_error(a, "assembler", "as", ra); return 19 }
  if ra.code != 0 { tool_error("alatyr: the assembler (`as`) rejected the library assembly"); return 13 }
  return 0
}

## Build the deterministic one-object static archive required by Target.kind = static_lib. The current
## compiler emits one combined GAS stream for a package; archiving that one object is sufficient and keeps
## member order deterministic. The object is retained beside the archive as an inspectable intermediate.
build_static_archive := fn(in out a : rt::Arena, out : str, gbase : usize, glen : usize) -> usize {
  obj := cat2(a, out, ".o")
  ao := assemble_object(a, obj, gbase, glen)
  if ao != 0 { return ao }
  mut etr : usize = 0
  environ := read_environ(a, etr)
  if etr != 0 { env_truncation_error(); return 21 }
  envp := build_envp(a, environ)
  ar_c := resolve_in_path(a, environ, "ar")
  if ar_c == 0 { tool_error("alatyr: `ar` not found on PATH (the archiver is required for static_lib targets)"); return 16 }
  flags := cstr(a, "rcs")
  out_c := cstr(a, out)
  obj_c := cstr(a, obj)
  rr := exec4(a, ar_c, flags, out_c, obj_c, envp)
  if rr.kind != 0 { spawn_error(a, "archiver", "ar", rr); return 19 }
  if rr.code != 0 { tool_error("alatyr: the archiver (`ar`) failed to create the static library"); return 17 }
  return 0
}

## Build the released x86_64/Linux/ELF shared-library form from the same one-object GAS stream as the
## static-library path. The x86 emitter uses position-independent addressing for this surface; `ld
## -shared` is the target-specific link step and deliberately receives no executable entry point.
build_shared_library := fn(in out a : rt::Arena, out : str, gbase : usize, glen : usize) -> usize {
  obj := cat2(a, out, ".o")
  ao := assemble_object(a, obj, gbase, glen)
  if ao != 0 { return ao }
  mut etr : usize = 0
  environ := read_environ(a, etr)
  if etr != 0 { env_truncation_error(); return 21 }
  envp := build_envp(a, environ)
  ld_c := resolve_in_path(a, environ, "ld")
  if ld_c == 0 { tool_error("alatyr: `ld` not found on PATH (the linker is required for shared_lib targets)"); return 12 }
  shared_c := cstr(a, "-shared")
  dash_o := cstr(a, "-o")
  out_c := cstr(a, out)
  obj_c := cstr(a, obj)
  rr := exec6(a, ld_c, shared_c, obj_c, dash_o, out_c, 0, envp)
  if rr.kind != 0 { spawn_error(a, "linker", "ld", rr); return 19 }
  if rr.code != 0 { tool_error("alatyr: the linker (`ld`) failed to create the shared library"); return 14 }
  return 0
}

## Dispatch the three currently supported non-executable Target.kind values. A package target cannot
## smuggle executable-only foreign-link inputs into an object/archive: those inputs belong to a final
## executable target and are rejected because this bounded library surface has no dependency-archive ABI.
emit_library_artifact := fn(in out a : rt::Arena, kind : str, out : str, gbase : usize, glen : usize, libnames : str, any_dyn : bool, lflags : str) -> usize {
  if libnames.len > 0 or any_dyn or lflags.len > 0 {
    tool_error("alatyr: object/static_lib/shared_lib targets cannot declare executable linker inputs")
    return 18
  }
  if kind == "object" { return assemble_object(a, out, gbase, glen) }
  if kind == "static_lib" { return build_static_archive(a, out, gbase, glen) }
  return build_shared_library(a, out, gbase, glen)
}

## MOD-9 foreign-library link of the already-assembled `<out>.o` (at `outo_c`) into the executable
## `out_c`. Builds the linker argv word-by-word into a fixed arena slot array (a `-l<name>` per library
## name, each `linker_flag` verbatim BEFORE the `-l`s so `-L` search dirs are in effect), NUL-
## terminates it, and execve's the linker via `rt::run` with the real environ. Two link modes:
##   • any `LinkMode.dynamic` lib → `cc -nostartfiles <obj> -o <out> <flags> -l<name>…` — a dynamic
##     (PIE) binary; `-nostartfiles` keeps the program's OWN `_start`, and cc supplies the ELF
##     interpreter + default library search paths so `-lm` etc. resolve.
##   • all libs `LinkMode.static` (the hermetic default) → `ld -static <obj> -o <out> <flags> -l<name>…`.
##     (`cc -static` is unreliable in this environment — no system static libs on cc's default search
##     path — so a `-L<dir>` in `linker_flags` points `ld` at the `.a` archive to absorb.)
## A non-default `entry` symbol adds `-e <entry>` (ld) / `-Wl,-e,<entry>` (cc). Returns 0, or 12 (no
## ld) / 15 (no cc) / 14 (linker failed).
link_with_libs := fn(in out a : rt::Arena, outo_c : usize, out_c : usize, entry : str, libnames : str, any_dyn : bool, lflags : str, environ : str, envp : usize) -> usize {
  dash_o := cstr(a, "-o")
  mut prog_c : usize = 0
  ## argv slots (a generous fixed cap — a manifest names a handful of libs/flags).
  av := rt::bump(a, 4096)
  mut k : usize = 0
  if any_dyn {
    prog_c = resolve_in_path(a, environ, "cc")
    if prog_c == 0 { tool_error("alatyr: neither `cc` nor `ld` found on PATH (needed to link)"); return 15 }
    nostart := cstr(a, "-nostartfiles")
    wword(av + k * 8, prog_c) ; k = k + 1
    wword(av + k * 8, nostart) ; k = k + 1
  } else {
    prog_c = resolve_in_path(a, environ, "ld")
    if prog_c == 0 { tool_error("alatyr: `ld` not found on PATH (the linker is required to build)"); return 12 }
    dstatic := cstr(a, "-static")
    wword(av + k * 8, prog_c) ; k = k + 1
    wword(av + k * 8, dstatic) ; k = k + 1
  }
  ## <obj> -o <out>
  wword(av + k * 8, outo_c) ; k = k + 1
  wword(av + k * 8, dash_o) ; k = k + 1
  wword(av + k * 8, out_c) ; k = k + 1
  ## a non-default ELF entry symbol (default `_start` is the ELF entry with no flag).
  if entry == "_start" {
    ## nothing — `_start` is the conventional ELF entry
  } else {
    if any_dyn {
      wl := cat2(a, "-Wl,-e,", entry)
      wlc := cstr(a, wl)
      wword(av + k * 8, wlc) ; k = k + 1
    } else {
      dash_e := cstr(a, "-e")
      entry_c := cstr(a, entry)
      wword(av + k * 8, dash_e) ; k = k + 1
      wword(av + k * 8, entry_c) ; k = k + 1
    }
  }
  ## the raw linker_flags (each already a whole flag token, e.g. `-L/abs/dir`), BEFORE the `-l`s.
  lb := lflags.ptr
  mut fi : usize = 0
  while fi < lflags.len {
    mut fe := fi
    while fe < lflags.len and bytes(lflags)[fe] != 10 { fe = fe + 1 }
    if fe > fi {
      seg := str_at(lb + fi, fe - fi)
      fc := cstr(a, seg)
      wword(av + k * 8, fc) ; k = k + 1
    }
    fi = fe + 1
  }
  ## each library name as `-l<name>`.
  nb := libnames.ptr
  mut li : usize = 0
  while li < libnames.len {
    mut le := li
    while le < libnames.len and bytes(libnames)[le] != 10 { le = le + 1 }
    if le > li {
      nm := str_at(nb + li, le - li)
      lopt := cat2(a, "-l", nm)
      lc := cstr(a, lopt)
      wword(av + k * 8, lc) ; k = k + 1
    }
    li = le + 1
  }
  wword(av + k * 8, 0)
  rl := rt::run(a, prog_c, av, envp)
  if rl.kind != 0 { spawn_error(a, "linker", "ld", rl); return 19 }
  if rl.code != 0 { tool_error("alatyr: the linker (`ld`) failed"); return 14 }
  return 0
}

## TOOL-6 slice 1c-γ: assemble + link a PER-MODULE SPLIT build. `spanbase` holds the lower's span table
## (word 0 = span count N; then N × (start,len) byte spans of the GAS `[gbase, gbase+glen)`), already
## rewritten to post-peephole offsets by `lower::peephole_and_respan`. Each span is one module's block
## (plus one trailing instances span): it is written to its own `<out>.<i>.s`, assembled with `as` into
## `<out>.<i>.o`, and one `ld` links all N objects into `<out>`. Cross-module symbols were made `.globl`
## (slice 1c-α) so `as` leaves them as external references that `ld` resolves across the objects; the
## remaining `.L*` labels (control flow, strings, floats) are module-local. Falls back to the single-`.s`
## `link_exe` (byte-identical to the pre-split build) when N<=1 or foreign libraries are present (the
## split + `cc`/`-l` path is a later slice). `paths` is the same newline-joined, deterministic module
## input list passed to `driver::compile_files`; the lower records one span per path and one final
## instances span. Returns the same status codes as `link_exe`.
emission_span_hash := fn(base : usize, start : usize, len : usize) -> u64 {
  ## Stable GAS-span fingerprint: 64-bit FNV-1a over the exact post-peephole bytes, represented in
  ## the manifest as unsigned decimal. This is deliberately local to cli.al: no source reread,
  ## filesystem metadata, host hash, or platform-dependent tool is part of the fingerprint.
  mut h : u64 = 1469598103934665603
  mut i : usize = 0
  while i < len {
    b := u64(bytes(str_at(base + start + i, 1))[0])
    h = unchecked ((h ^ b) * 1099511628211)
    i += 1
  }
  h
}

## Append an unsigned u64 in decimal without routing through the signed `rt::push_int` surface.
## Hashes above 2^63 therefore remain self-describing and stable instead of acquiring a sign. The
## recursive decimal shape is the existing `alloc::strbuf::push_uint` idiom; using division in the
## guard keeps the comparison unsigned for the full u64 range.
emission_push_u64 := fn(in out b : rt::StrBuf, n : u64) {
  if n / 10 != 0 {
    emission_push_u64(b, n / 10)
  }
  rt::push_byte(b, u8(n % 10 + 48))
}

## Return the `want`-th non-empty line of the newline-joined compile list. Source paths cannot contain
## newlines, so this is an unambiguous claimed-input mapping. A mismatch is retained as an explicit
## marker rather than silently assigning a neighboring source to a GAS span.
emission_input_path := fn(paths : str, want : usize) -> str {
  base := paths.ptr
  mut seg : usize = 0
  mut i : usize = 0
  mut seen : usize = 0
  while i <= paths.len {
    mut end_line := false
    if i == paths.len { end_line = true }
    else if bytes(paths)[i] == 10 { end_line = true }
    if end_line {
      if i > seg {
        if seen == want { return str_at(base + seg, i - seg) }
        seen += 1
      }
      seg = i + 1
    }
    i += 1
  }
  "<unmapped-module>"
}

## Write the deterministic sidecar after every per-module `.s` has been materialized. The manifest
## records the exact FINAL span geometry, GAS hash, and driver-resolved source path; source bytes are not
## reread here because the emitted span is already the authoritative input to `as`. The final span
## is explicitly attributed to monomorphized instances, which have no source path of their own.
emission_manifest := fn(in out a : rt::Arena, out : str, paths : str, gbase : usize, glen : usize, spanbase : usize, nspan : usize) -> usize {
  mp := cat2(a, out, ".manifest")
  span_paths := emission_paths_for(paths)
  mut b := rt::strbuf(a, out.len + span_paths.len + nspan * 160 + 256)
  rt::push_str(b, "format=alatyr-emission-manifest\n")
  rt::push_str(b, "version=2\n")
  rt::push_str(b, "output=")
  rt::push_str(b, out)
  rt::push_byte(b, 10)
  rt::push_str(b, "hash=fnv1a64\n")
  rt::push_str(b, "hash_encoding=unsigned-decimal\n")
  rt::push_str(b, "emission_size=")
  emission_push_u64(b, u64(glen))
  rt::push_byte(b, 10)
  rt::push_str(b, "span_count=")
  emission_push_u64(b, u64(nspan))
  rt::push_byte(b, 10)
  mut prev : usize = 0
  mut bad_geometry := false
  mut bad_attribution := false
  mut i : usize = 0
  while i < nspan {
    st := rt::rec_get(unchecked bitcast(ptr(mut u8), spanbase), 1 + i * 2)
    ln := rt::rec_get(unchecked bitcast(ptr(mut u8), spanbase), 2 + i * 2)
    if st != prev { bad_geometry = true }
    if st > glen { bad_geometry = true }
    else if ln > glen - st { bad_geometry = true }
    prev = st + ln
    rt::push_str(b, "span=")
    emission_push_u64(b, u64(i))
    if i + 1 == nspan {
      rt::push_str(b, " kind=instances")
    } else {
      rt::push_str(b, " kind=module")
    }
    rt::push_str(b, " start=")
    emission_push_u64(b, u64(st))
    rt::push_str(b, " len=")
    emission_push_u64(b, u64(ln))
    rt::push_str(b, " gas_hash=")
    emission_push_u64(b, emission_span_hash(gbase, st, ln))
    rt::push_str(b, " input=")
    if i + 1 == nspan {
      rt::push_str(b, "<monomorphized-instances>")
    } else {
      ip := emission_input_path(span_paths, i)
      if ip == "<unmapped-module>" { bad_attribution = true }
      rt::push_str(b, ip)
    }
    rt::push_byte(b, 10)
    i += 1
  }
  if prev != glen { bad_geometry = true }
  if bad_geometry {
    tool_error("alatyr: emission manifest span geometry does not tile the final GAS")
    return 10
  }
  if bad_attribution {
    tool_error("alatyr: emission manifest has an unmapped module span")
    return 10
  }
  w := rt::write_file(cstr(a, mp), rt::sb_addr(b), b.len)
  if w != 0 {
    tool_error("alatyr: cannot write the emission manifest")
    return 10
  }
  0
}

## Write the deterministic interface/layout summary beside the split artifact. The compiler owns
## the summary bytes; cli only chooses the stable `<output>.interface` path and performs the write.
interface_summary_sidecar := fn(in out a : rt::Arena, out : str) -> usize {
  p := driver::interface_summary_ptr()
  n := driver::interface_summary_len()
  if p == 0 or n == 0 {
    tool_error("alatyr: interface summary is empty")
    return 10
  }
  ip := cat2(a, out, ".interface")
  w := rt::write_file(cstr(a, ip), p, n)
  if w != 0 {
    tool_error("alatyr: cannot write the interface summary")
    return 10
  }
  0
}

link_exe_split := fn(in out a : rt::Arena, out : str, paths : str, gbase : usize, glen : usize, spanbase : usize, entry : str, libnames : str, any_dyn : bool, lflags : str) -> usize {
  ## The per-module `.o` split is LIVE and OPT-IN. It runs only when the caller supplied a span table,
  ## which `ALATYR_OSPLIT=1` is what arranges (the opt-in is read at the `ALATYR_OSPLIT` site further
  ## down this file); an ordinary build passes `spanbase == 0`, takes the `nspan <= 1` arm below, and
  ## gets the proven single-`.s` `link_exe`, byte-identical to the pre-split build. Foreign libraries
  ## also fall back: the split + `cc`/`-l` path is a later slice.
  ##
  ## HISTORY, because this comment used to say the opposite and a reader could act on it. The split was
  ## once disabled by an unconditional guard, pending a base-emit codegen fault that corrupted a live
  ## StrBuf cap (→ `rt: StrBuf overflow`) under some heap layouts and evaporated under every probe. That
  ## fault was FOUND and fixed — a 64-byte name StrBuf overflowing for any `out` path >= 54 bytes, see
  ## the two `out.len + 64` sizings below — and the guard was removed with it. So `ALATYR_OSPLIT=1` now
  ## DOES split, where the old text promised it did not.
  ##
  ## Worth knowing before reaching for it: the split's payoff is <2%. `perf` measured `as` + `ld` at
  ## ~0.67 s of a ~28 s build — the compiler's OWN execution dominates, so parallelising or splitting
  ## the toolchain calls is not where a faster build comes from.
  mut nspan : usize = 0
  if spanbase != 0 { nspan = rt::rec_get(unchecked bitcast(ptr(mut u8), spanbase), 0) }
  if nspan <= 1 { return link_exe(a, out, gbase, glen, entry, libnames, any_dyn, lflags) }
  if libnames.len > 0 or lflags.len > 0 { return link_exe(a, out, gbase, glen, entry, libnames, any_dyn, lflags) }
  ## Dedicated scratch arena for ALL of the link step's transient allocations (environ read, envp array,
  ## ld argv, per-span `.s`/`.o` name buffers), kept off the shared `a` where the span table + GAS live.
  mut sc := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(sc, 16777216)
  mut etr : usize = 0
  environ := read_environ(sc, etr)
  if etr != 0 { env_truncation_error(); return 21 }
  envp := build_envp(sc, environ)
  as_c := resolve_in_path(sc, environ, "as")
  ld_c := resolve_in_path(sc, environ, "ld")
  if as_c == 0 { tool_error("alatyr: `as` not found on PATH (the assembler is required to build)"); return 11 }
  if ld_c == 0 { tool_error("alatyr: `ld` not found on PATH (the linker is required to build)"); return 12 }
  dash_o := cstr(sc, "-o")
  ## ld argv slots: ld + N object cstrs + `-o` + out + optional `-e <entry>` + NUL terminator.
  av := rt::bump(sc, nspan * 8 + 128)
  mut k : usize = 0
  wword(av + k * 8, ld_c) ; k = k + 1
  ## Build every module-path `.s` / `.o` name UP FRONT into its own scratch buffer, storing the `.o` cstr
  ## pointers in `av`, BEFORE running any `as`. Doing the name-building and the `as`/`write_file` in one
  ## interleaved loop tripped a self-host-lower codegen fault (a transient buffer's bytes bled into a live
  ## StrBuf header → "rt: StrBuf overflow", heisen-sensitive to allocation order); separating the two
  ## phases keeps each loop body simple and sidesteps it. `sos`/`oos` hold the per-span `.s`/`.o` cstrs.
  sos := rt::bump(sc, nspan * 8 + 64)
  oos := rt::bump(sc, nspan * 8 + 64)
  mut i : usize = 0
  while i < nspan {
    sname0 := split_module_artifact_path(sc, out, paths, i, nspan, ".s")
    mut nbs := rt::strbuf(sc, sname0.len + 8)
    rt::push_str(nbs, sname0)
    ## Bind `str_at(...)` to a LOCAL before forwarding it to `cstr` (a `str` param): the lean self-host
    ## lower passes a str arg by pointer, so an INLINE str-returning call as a str arg forwards only the
    ## data pointer (%rax) and DROPS the length (%rdx). (link_exe documents the same rule at its head.)
    sname := str_at(nbs.data, nbs.len)
    snc := cstr(sc, sname)
    oname0 := split_module_artifact_path(sc, out, paths, i, nspan, ".o")
    mut nbo := rt::strbuf(sc, oname0.len + 8)
    rt::push_str(nbo, oname0)
    oname := str_at(nbo.data, nbo.len)
    onc := cstr(sc, oname)
    wword(sos + i * 8, snc)
    wword(oos + i * 8, onc)
    wword(av + k * 8, onc) ; k = k + 1
    i = i + 1
  }
  ## Phase 2: write each span's bytes to its `.s` and assemble it into its `.o`. NO early `return` from
  ## inside the loop — the lean self-host lower mis-lowers an in-loop return into a layout-dependent stack
  ## corruption (documented at `lower::ra_env_init`; here it surfaced as a heisen "rt: StrBuf overflow").
  ## Accumulate an error code and return AFTER the loop instead.
  mut err : usize = 0
  mut j : usize = 0
  while j < nspan and err == 0 {
    st := rt::rec_get(unchecked bitcast(ptr(mut u8), spanbase), 1 + j * 2)
    ln := rt::rec_get(unchecked bitcast(ptr(mut u8), spanbase), 2 + j * 2)
    snc := rt::rec_get(unchecked bitcast(ptr(mut u8), sos), j)
    onc := rt::rec_get(unchecked bitcast(ptr(mut u8), oos), j)
    w := rt::write_file(snc, gbase + st, ln)
    if w != 0 { err = 10 }
    if err == 0 {
      ra := exec4(sc, as_c, snc, dash_o, onc, envp)
      if ra.kind != 0 { spawn_error(sc, "assembler", "as", ra); err = 19 }
      else if ra.code != 0 { err = 13 }
    }
    j = j + 1
  }
  if err != 0 { return err }
  em := emission_manifest(a, out, paths, gbase, glen, spanbase, nspan)
  if em != 0 { return em }
  im := interface_summary_sidecar(a, out)
  if im != 0 { return im }
  out_c := cstr(sc, out)
  wword(av + k * 8, dash_o) ; k = k + 1
  wword(av + k * 8, out_c) ; k = k + 1
  if entry == "_start" {
    ## default ELF entry — no `-e` flag (the plain `ld` path, matching link_exe's fixpoint-neutral case)
  } else {
    dash_e := cstr(sc, "-e")
    entry_c := cstr(sc, entry)
    wword(av + k * 8, dash_e) ; k = k + 1
    wword(av + k * 8, entry_c) ; k = k + 1
  }
  wword(av + k * 8, 0)
  rl := rt::run(sc, ld_c, av, envp)
  if rl.kind != 0 { spawn_error(sc, "linker", "ld", rl); return 19 }
  if rl.code != 0 { tool_error("alatyr: the linker (`ld`) failed"); return 14 }
  return 0
}

## Does `s` end with `suf`?
pub ends_with := fn(s : str, suf : str) -> bool {
  if s.len < suf.len { return false }
  off := s.len - suf.len
  mut i : usize = 0
  while i < suf.len {
    if bytes(s)[off + i] != bytes(suf)[i] { return false }
    i += 1
  }
  return true
}

## The directory part of a `/`-path (everything before the LAST `/`); 0-len if there is no `/`.
pub dir_of := fn(path : str) -> str {
  mut last := 0
  mut seen := false
  mut i : usize = 0
  while i < path.len {
    if bytes(path)[i] == 47 { last = i; seen = true }
    i += 1
  }
  base := path.ptr
  if seen == false { return str_at(base, 0) }
  return str_at(base, last)
}

## The parent of a lexical directory path. Discovery deliberately walks the filesystem tree by path
## spelling, not by VCS boundaries or realpath: TOOL-14 says the first package.al on the upward walk
## wins. The root is its own parent, which gives the caller a terminating comparison.
parent_dir := fn(path : str) -> str {
  if path.len == 0 { return "." }
  mut last := 0
  mut seen := false
  mut i : usize = 0
  while i < path.len {
    if bytes(path)[i] == 47 { last = i ; seen = true }
    i += 1
  }
  if seen == false { return "." }
  base := path.ptr
  if last == 0 { return str_at(base, 1) }
  return str_at(base, last)
}

## The stem of the first root source file for a manifest-less invocation (TOOL-11/14). Keep the
## directory out of the artifact name; the location is chosen separately by the CLI build mode.
file_stem := fn(path : str) -> str {
  mut start : usize = 0
  mut i : usize = 0
  while i < path.len {
    if bytes(path)[i] == 47 { start = i + 1 }
    i += 1
  }
  base := path.ptr
  mut n := path.len - start
  if n >= 3 and str_at(base + start + n - 3, 3) == ".al" { n = n - 3 }
  return str_at(base + start, n)
}

## List the `.al` module files below directory `dir`, EXCLUDING every `package.al` manifest, as a
## newline-joined `str` of paths for `driver::compile_files`. `list_al_in_tree` is the single
## getdents64 walker used by both package discovery and package-wide `fmt`; keeping the I/O in one
## implementation avoids the old one-level scan and a second recursive directory traversal drifting
## apart. The filter is deliberately path-based, so a nested directory named `package.al` cannot
## accidentally become a build module either. The result remains byte-lexicographically sorted by
## the shared tree walker, which is the deterministic module order required by the tooling contract.
## Byte-lexicographic `<` over two spans of the same `str` `astr` (`[s1,s1+l1)` vs `[s2,s2+l2)`): the
## first differing byte decides; a proper prefix is less. Deterministic ordering key for the module sort.
str_lt := fn(astr : str, s1 : usize, l1 : usize, s2 : usize, l2 : usize) -> bool {
  mut mn := l1
  if l2 < l1 { mn = l2 }
  mut i : usize = 0
  while i < mn {
    c1 := bytes(astr)[s1 + i]
    c2 := bytes(astr)[s2 + i]
    if c1 < c2 { return true }
    if c2 < c1 { return false }
    i += 1
  }
  return l1 < l2
}

## Sort a newline-joined path list `astr` into byte-lexicographic order (deterministic across
## filesystems — the getdents order is FS-state-dependent). Collect each line's (start, len) pair into an
## `rt` word table, selection-sort the pairs by `str_lt`, then rebuild the joined list. Returns the sorted
## newline-joined `str`. The table grows with the list (#801): it used to be two 256-entry arrays, and a
## package with more module files silently LOST every path past the 256th.
sort_path_lines := fn(in out a : rt::Arena, astr : str) -> str {
  mut tb := rt::WTab(0)
  mut tc := rt::Words(0)
  mut n : usize = 0
  mut p : usize = 0
  while p < astr.len {
    mut e := p
    while e < astr.len and bytes(astr)[e] != 10 { e = e + 1 }
    if e > p {
      rt::wtab_reserve(tb, tc, rt::wtab_words(n, 2), rt::wtab_words(n + 1, 2))
      rt::wtab_set(tb, rt::wtab_at(n, 2, 0), p)
      rt::wtab_set(tb, rt::wtab_at(n, 2, 1), e - p)
      n += 1
    }
    p = e + 1
  }
  mut i : usize = 0
  while i < n {
    mut mnj := i
    mut j := i + 1
    while j < n {
      if str_lt(astr, rt::wtab_get(tb, rt::wtab_at(j, 2, 0)), rt::wtab_get(tb, rt::wtab_at(j, 2, 1)), rt::wtab_get(tb, rt::wtab_at(mnj, 2, 0)), rt::wtab_get(tb, rt::wtab_at(mnj, 2, 1))) { mnj = j }
      j += 1
    }
    ts := rt::wtab_get(tb, rt::wtab_at(i, 2, 0))
    tl := rt::wtab_get(tb, rt::wtab_at(i, 2, 1))
    rt::wtab_set(tb, rt::wtab_at(i, 2, 0), rt::wtab_get(tb, rt::wtab_at(mnj, 2, 0)))
    rt::wtab_set(tb, rt::wtab_at(i, 2, 1), rt::wtab_get(tb, rt::wtab_at(mnj, 2, 1)))
    rt::wtab_set(tb, rt::wtab_at(mnj, 2, 0), ts)
    rt::wtab_set(tb, rt::wtab_at(mnj, 2, 1), tl)
    i += 1
  }
  mut out := rt::strbuf(a, astr.len + 16)
  ab := astr.ptr
  mut k : usize = 0
  while k < n {
    kp := rt::push_str(out, str_at(ab + rt::wtab_get(tb, rt::wtab_at(k, 2, 0)), rt::wtab_get(tb, rt::wtab_at(k, 2, 1))))
    kn := rt::push_byte(out, 10)
    k += 1
  }
  rt::wtab_free(tb, tc)
  return str_at(out.data, out.len)
}

pub list_al_in_dir := fn(in out a : rt::Arena, dir : str) -> str {
  ## The tree walk includes the manifest for fmt, so retain its output as the source list and
  ## remove only basename-exact `package.al` entries. This preserves the walk's sorted order and
  ## avoids opening any directory twice.
  all := list_al_in_tree(a, dir)
  mut out := rt::strbuf(a, all.len + 16)
  base := all.ptr
  mut p : usize = 0
  while p < all.len {
    mut e := p
    while e < all.len and bytes(all)[e] != 10 { e += 1 }
    if e > p {
      mut last := p
      mut j := p
      while j < e {
        if bytes(all)[j] == 47 { last = j + 1 }
        j += 1
      }
      is_manifest := e - last == 10 and str_at(base + e - 10, 10) == "package.al"
      if is_manifest == false {
        k1 := rt::push_str(out, str_at(base + p, e - p))
        k2 := rt::push_byte(out, 10)
      }
    }
    p = e + 1
  }
  return str_at(out.data, out.len)
}

## List every `.al` file below `root`, including the manifest, in deterministic path order. This is
## the package-wide `fmt` discovery surface (Tooling §4.3): unlike build module discovery, it walks
## subdirectories and must not discard `package.al`. Linux getdents64 supplies the directory-entry
## type byte, so the queue can descend without a stat pass. Paths are kept newline-joined because that
## is the proven self-host I/O boundary shape; the fixed arena bounds match the existing package scan.
list_al_in_tree := fn(in out a : rt::Arena, root : str) -> str {
  mut files := rt::strbuf(a, 1048576)
  mut dirs := rt::strbuf(a, 262144)
  k0 := rt::push_str(dirs, root)
  k1 := rt::push_byte(dirs, 10)
  mut qpos : usize = 0
  while qpos < dirs.len {
    mut qe := qpos
    while qe < dirs.len and bytes(str_at(dirs.data, dirs.len))[qe] != 10 { qe += 1 }
    if qe > qpos {
      dir := str_at(dirs.data + qpos, qe - qpos)
      dc := cstr(a, dir)
      fd := rt::sys_open(2, dc, 0, 0)
      if fd >= 0 {
        ufd := unchecked bitcast(usize, fd)
        buf := rt::bump(a, 65536)
        mut going := true
        while going {
          nr := rt::sys_getdents64(217, ufd, buf, 65536)
          if nr <= 0 { going = false } else {
            m := unchecked bitcast(usize, nr)
            bs := str_at(buf, m)
            mut pos : usize = 0
            while pos < m {
              reclen := usize(bytes(bs)[pos + 16]) + usize(bytes(bs)[pos + 17]) * 256
              if reclen == 0 { pos = m } else {
                mut e := pos + 19
                while e < m and bytes(bs)[e] != 0 { e += 1 }
                nlen := e - (pos + 19)
                mut dot := false
                if nlen == 1 and bytes(bs)[pos + 19] == 46 { dot = true }
                if nlen == 2 and bytes(bs)[pos + 19] == 46 and bytes(bs)[pos + 20] == 46 { dot = true }
                if dot == false {
                  dtype := bytes(bs)[pos + 18]
                  if dtype == 4 {
                    kd := rt::push_str(dirs, dir)
                    kds := rt::push_byte(dirs, 47)
                    mut j := pos + 19
                    while j < e { kn := rt::push_byte(dirs, bytes(bs)[j]); j += 1 }
                    kdn := rt::push_byte(dirs, 10)
                  } else {
                    mut isal := false
                    if nlen >= 3 {
                      if bytes(bs)[e - 3] == 46 and bytes(bs)[e - 2] == 97 and bytes(bs)[e - 1] == 108 { isal = true }
                    }
                    if isal {
                      kf := rt::push_str(files, dir)
                      kfs := rt::push_byte(files, 47)
                      mut j := pos + 19
                      while j < e { kn := rt::push_byte(files, bytes(bs)[j]); j += 1 }
                      kfn := rt::push_byte(files, 10)
                    }
                  }
                }
                pos += reclen
              }
            }
          }
        }
        cc := rt::sys_close(3, ufd)
      }
    }
    qpos = qe + 1
  }
  return sort_path_lines(a, str_at(files.data, files.len))
}

## Reformat each path in the newline-joined package list in place. `compile_file_fmt` only writes
## after a complete parse and therefore a malformed file remains byte-for-byte untouched; its
## fail-loud parse diagnostic still aborts the command. Valid files are processed in sorted order,
## making both the rewrite order and the first reported invalid path deterministic.
fmt_package_files := fn(in out a : rt::Arena, paths : str) -> usize {
  mut p : usize = 0
  while p < paths.len {
    mut e := p
    while e < paths.len and bytes(paths)[e] != 10 { e += 1 }
    if e > p {
      path := str_at(unchecked bitcast(usize, paths.ptr) + p, e - p)
      mut fsb := driver::compile_file_fmt(path, a)
      wr := rt::write_file(cstr(a, path), rt::sb_addr(fsb), fsb.len)
      if wr != 0 { return 41 }
    }
    p = e + 1
  }
  return 0
}

## Is `needle` present as a whole newline-delimited line in the accumulated set buffer `setbuf`?
## (The dedup membership test for transitive-dep package directories — terminates cycles + drops
## a dep reached by more than one path.)
line_in_set := fn(in out setbuf : rt::StrBuf, needle : str) -> bool {
  s := str_at(setbuf.data, setbuf.len)
  mut found := false
  mut i : usize = 0
  mut ls : usize = 0
  while i <= s.len and found == false {
    mut isnl := true
    if i < s.len { isnl = bytes(s)[i] == 10 }
    if isnl {
      if i - ls == needle.len {
        mut eq := true
        mut j : usize = 0
        while j < needle.len {
          if bytes(s)[ls + j] != bytes(needle)[j] { eq = false }
          j += 1
        }
        if eq { found = true }
      }
      ls = i + 1
    }
    i += 1
  }
  return found
}

## Collapse `seg/../` and `./` segments in a `/`-path purely as a string (no realpath syscall), so
## two spellings of the same directory normalize to one form — this DEDUPS a diamond dependency
## (reached two ways) and TERMINATES a dependency cycle (whose `..`-laden paths would otherwise keep
## differing and never match the seen-set). Preserves a leading `/` (absolute) vs none (relative).
pub normalize_path := fn(in out a : rt::Arena, p : str) -> str {
  abs := p.len > 0 and bytes(p)[0] == 47
  mut out := rt::strbuf(a, p.len + 16)
  if abs { kk := rt::push_byte(out, 47) }
  pbase := p.ptr
  mut minlen : usize = 0
  if abs { minlen = 1 }
  mut i : usize = 0
  while i < p.len {
    while i < p.len and bytes(p)[i] == 47 { i = i + 1 }   ## skip a run of '/'
    s := i
    while i < p.len and bytes(p)[i] != 47 { i = i + 1 }   ## the segment [s, i)
    if i > s {
      seg := str_at(pbase + s, i - s)
      if seg == ".." {
        ## pop the last out-segment (truncate to the previous '/', not below the root)
        obase := unchecked bitcast(usize, out.data)
        ob := str_at(out.data, out.len)
        mut cut := minlen        ## where the head ends once the last segment is dropped
        mut segs := minlen       ## where the last segment begins
        mut t := minlen
        while t < out.len {
          if bytes(ob)[t] == 47 { cut = t ; segs = t + 1 }
          t += 1
        }
        mut popped := false
        if out.len > minlen {
          lastseg := str_at(obase + segs, out.len - segs)
          if abs or lastseg != ".." { out.len = cut ; popped = true }
        }
        ## A RELATIVE path with nothing left to pop — or whose last segment is ITSELF `..` — keeps the
        ## `..`: `../dep` names a real directory ABOVE the package, not `dep`. Swallowing it silently
        ## retargeted a `DepSource.Path("../dep")` resolved from a BARE manifest path (empty pkgdir) at
        ## the wrong directory. An ABSOLUTE path still clamps at `/` (there is nothing above the root).
        if popped == false and abs == false {
          if out.len > 0 { ksep2 := rt::push_byte(out, 47) }
          kdd2 := rt::push_str(out, "..")
        }
      } else if seg == "." {
        ## drop a `.` segment
      } else {
        mut need_sep := out.len > 0
        if abs and out.len == 1 { need_sep = false }
        if need_sep { ksep := rt::push_byte(out, 47) }
        kseg := rt::push_str(out, seg)
      }
    }
  }
  ## A RELATIVE path whose every segment was dropped names the CURRENT directory, so its canonical
  ## form is `.`, never the empty string. The empty answer was a real defect: `DepSource.Path(".")`
  ## resolved from a bare `package.al` (empty `pkgdir` → base `.`) normalized `./.` to "", and the
  ## dependency manifest then came out as the ABSOLUTE `/package.al` — a self-dependency was reported
  ## as a missing manifest at the filesystem root instead of as the MOD-11 cycle it is. An ABSOLUTE
  ## path keeps its `/` (the loop already pushed it) and cannot reach here empty.
  if out.len == 0 and abs == false { kdot := rt::push_str(out, ".") }
  return str_at(out.data, out.len)
}

## MOD-10 / Modules §8 — a path dependency's IDENTITY IN THE GRAPH: its LEXICALLY-NORMALIZED
## ABSOLUTE path. An alias is package-local naming and never identifies a package, and a *relative*
## spelling does not either: `../c` reached from `a/` and `../../dia/c` reached from `b/` are the SAME
## dependency, so keying the graph by the relative spelling split one package into two — it was then
## walked twice, its modules compiled twice under the same alias, and the build died on a duplicate
## symbol (`c__math__answer` already defined) instead of resolving a diamond.
##
## Absolute means resolved against the process's current directory, and normalization stays
## LEXICAL — `..` pops a segment as text, no `realpath`, because MOD-10's rule is a lexical one and a
## filesystem query would make identity depend on the state of the disk. (The one unavoidable
## exception is the BASE: `/proc/self/cwd` is the kernel's already-resolved current directory. Two
## spellings that differ only by a symlink BELOW the cwd therefore remain two sources — the same
## deliberate choice MOD-10 makes for two spellings of one git URL.) A path that is already absolute
## is normalized as-is; an unreadable cwd link leaves it relative, which can only under-dedup.
abs_norm_path := fn(in out a : rt::Arena, p : str) -> str {
  if p.len > 0 { if bytes(p)[0] == 47 { return normalize_path(a, p) } }
  cw := cwd_dir(a)
  j1 := cat2(a, cw, "/")
  raw := cat2(a, j1, p)
  return normalize_path(a, raw)
}

## The first out-edge target of node `from` in `edges` (newline-joined `<from>TAB<to>` rows) whose
## target is NOT in `dead`; an EMPTY str when `from` has no live out-edge. The primitive both halves
## of the MOD-11 cycle check are built from — sink peeling asks "does this node still have one?" and
## the chain walk asks "which one?", and both must agree on the answer, so they share this scan.
edge_live_target := fn(in out edges : rt::StrBuf, in out dead : rt::StrBuf, from : str) -> str {
  s := str_at(edges.data, edges.len)
  sbase := s.ptr
  mut res := str_at(sbase, 0)
  mut found := false
  mut ls : usize = 0
  mut i : usize = 0
  while i <= s.len {
    mut isnl := true
    if i < s.len { isnl = bytes(s)[i] == 10 }
    if isnl {
      if i > ls and found == false {
        mut t := ls
        while t < i and bytes(s)[t] != 9 { t = t + 1 }
        if t < i {
          f := str_at(sbase + ls, t - ls)
          if f == from {
            to := str_at(sbase + t + 1, i - (t + 1))
            if line_in_set(dead, to) == false { res = to ; found = true }
          }
        }
      }
      ls = i + 1
    }
    i += 1
  }
  return res
}

## MOD-11 — the head node of the cycle `graph_cycle_chain` last found, published as (ptr, len) scalars
## so the caller can locate the diagnostic at the manifest that declares a closing edge. Zero length
## means "no cycle found" (the acyclic case never reads it).
mut CYCLE_HEAD_P := 0
mut CYCLE_HEAD_N := 0

## MOD-11 / Modules §8 — the closing chain of a cycle in the resolved package graph, rendered as
## `<src> -> <src> -> … -> <src>` (the first source repeated last), or an EMPTY str when the graph is
## acyclic. `nodes` is the newline-joined set of every package the walk resolved and `edges` its
## `<from>TAB<to>` dependency edges, both keyed by the package's SOURCE (MOD-10).
##
## Detection is SINK PEELING (Kahn on out-degree): a node with no out-edge to a still-live node cannot
## lie on a cycle, so it is removed, and the removal is repeated to a fixpoint. Whatever survives lies
## on a cycle or leads into one; following one live out-edge from a survivor therefore must revisit a
## node, and the revisited node opens the cycle. Peeling over the WHOLE edge set is what makes this
## sound: the walk visits each package exactly once, so a chain carried along the traversal path would
## miss a cycle that closes BESIDE it (`b -> c -> b`, discovered while walking `root -> a -> c`) —
## while every edge of that cycle is nonetheless recorded here.
graph_cycle_chain := fn(in out a : rt::Arena, nodes : str, in out edges : rt::StrBuf) -> str {
  nbase := nodes.ptr
  mut dead := rt::strbuf(a, 65536)
  mut changed := true
  while changed {
    changed = false
    mut ls : usize = 0
    mut i : usize = 0
    while i <= nodes.len {
      mut isnl := true
      if i < nodes.len { isnl = bytes(nodes)[i] == 10 }
      if isnl {
        if i > ls {
          nn := str_at(nbase + ls, i - ls)
          if line_in_set(dead, nn) == false {
            tgt := edge_live_target(edges, dead, nn)
            if tgt.len == 0 {
              kd := rt::push_str(dead, nn)
              kdn := rt::push_byte(dead, 10)
              changed = true
            }
          }
        }
        ls = i + 1
      }
      i += 1
    }
  }
  ## the first SURVIVOR, in the walk's (deterministic) discovery order — so the reported chain is the
  ## same one on every run and on every conforming implementation of this walk.
  mut start := str_at(nbase, 0)
  mut have := false
  mut ls1 : usize = 0
  mut i1 : usize = 0
  while i1 <= nodes.len {
    mut isnl := true
    if i1 < nodes.len { isnl = bytes(nodes)[i1] == 10 }
    if isnl {
      if i1 > ls1 and have == false {
        nn := str_at(nbase + ls1, i1 - ls1)
        if line_in_set(dead, nn) == false { start = nn ; have = true }
      }
      ls1 = i1 + 1
    }
    i1 += 1
  }
  if have == false { return str_at(nbase, 0) }
  ## follow one live out-edge at a time, recording the path, until a node repeats
  mut path := rt::strbuf(a, 65536)
  mut cur := start
  mut closing := str_at(nbase, 0)
  mut done := false
  while done == false {
    if line_in_set(path, cur) { closing = cur ; done = true }
    else {
      kp := rt::push_str(path, cur)
      kpn := rt::push_byte(path, 10)
      nxt := edge_live_target(edges, dead, cur)
      if nxt.len == 0 { done = true } else { cur = nxt }
    }
  }
  CYCLE_HEAD_P = unchecked bitcast(usize, closing.ptr)
  CYCLE_HEAD_N = closing.len
  ## render from the FIRST occurrence of the repeated node (the path may start with a tail that only
  ## LEADS INTO the cycle — those nodes survive the peel too, but they are not part of the cycle)
  ps := str_at(path.data, path.len)
  pbase := ps.ptr
  mut out := rt::strbuf(a, path.len + 256)
  mut emitting := false
  mut ls2 : usize = 0
  mut i2 : usize = 0
  while i2 <= ps.len {
    mut isnl := true
    if i2 < ps.len { isnl = bytes(ps)[i2] == 10 }
    if isnl {
      if i2 > ls2 {
        nn := str_at(pbase + ls2, i2 - ls2)
        if emitting == false and nn == closing { emitting = true }
        if emitting {
          if out.len > 0 { karr := rt::push_str(out, " -> ") }
          kseg := rt::push_str(out, nn)
        }
      }
      ls2 = i2 + 1
    }
    i2 += 1
  }
  if out.len > 0 {
    karr2 := rt::push_str(out, " -> ")
    kcl := rt::push_str(out, closing)
  }
  return str_at(out.data, out.len)
}

## Set when a dependency DECLARATION is unsupported or unresolvable (Modules §8 / Tooling §2.4). The
## command aborts on it: a manifest whose dependency graph could not be honoured must never produce an
## artifact built from a SILENTLY different graph (the git source ignored, a missing package skipped).
mut DEP_CONFIG_BAD := false
mut MANIFEST_CONFIG_BAD := false

## MANIFEST LEXER PRIMITIVES — the package manifest is ordinary Alatyr syntax, so searching for a raw
## byte spelling is not enough: trivia may occur between tokens, and comments/strings may contain every
## constructor name. These helpers deliberately do not evaluate manifest expressions. They only walk
## identifiers, calls and named fields, which is the safe boundary needed by the CLI's path resolver.
manifest_space := fn(c : usize) -> bool {
  return c == 32 or c == 9 or c == 10 or c == 13
}

manifest_skip_string := fn(s : str, start : usize, limit : usize) -> usize {
  mut p := start
  if p < limit and bytes(s)[p] == 34 { p = p + 1 }
  while p < limit {
    c := bytes(s)[p]
    if c == 92 {
      p = p + 1
      if p < limit { p = p + 1 }
    } else if c == 34 {
      return p + 1
    } else {
      p = p + 1
    }
  }
  return limit
}

manifest_skip_trivia := fn(s : str, start : usize, limit : usize) -> usize {
  mut p := start
  mut done := false
  while p < limit and done == false {
    if manifest_space(bytes(s)[p]) {
      p = p + 1
    } else if bytes(s)[p] == 35 {
      p = p + 1
      while p < limit and bytes(s)[p] != 10 { p = p + 1 }
    } else {
      done = true
    }
  }
  return p
}

manifest_ident_end := fn(s : str, start : usize, limit : usize) -> usize {
  mut p := start
  while p < limit and amb_idc(bytes(s)[p]) { p = p + 1 }
  return p
}

manifest_call_end := fn(s : str, open : usize, limit : usize) -> usize {
  mut p := open + 1
  mut depth := 1
  while p < limit and depth > 0 {
    c := bytes(s)[p]
    if c == 35 {
      p = manifest_skip_trivia(s, p, limit)
    } else if c == 34 {
      p = manifest_skip_string(s, p, limit)
    } else {
      if c == 40 { depth = depth + 1 }
      else if c == 41 { depth = depth - 1 }
      p = p + 1
    }
  }
  return p
}

mut MANIFEST_PACKAGE_OPEN : usize = 0
mut MANIFEST_PACKAGE_END : usize = 0

## Locate the Package constructor outside comments/strings and publish its argument span. A package
## command may still compile an ordinary source-only package.al when no Package value exists; such a
## file has no manifest fields or dependency declarations for this scanner to interpret.
manifest_package_bounds := fn(mtext : str) -> bool {
  MANIFEST_PACKAGE_OPEN = 0
  MANIFEST_PACKAGE_END = 0
  mut i : usize = 0
  base := mtext.ptr
  while i < mtext.len {
    c := bytes(mtext)[i]
    if c == 35 {
      i = manifest_skip_trivia(mtext, i, mtext.len)
    } else if c == 34 {
      i = manifest_skip_string(mtext, i, mtext.len)
    } else if amb_idc(c) {
      s := i
      e := manifest_ident_end(mtext, i, mtext.len)
      word := str_at(base + s, e - s)
      p := manifest_skip_trivia(mtext, e, mtext.len)
      if word == "Package" and p < mtext.len and bytes(mtext)[p] == 40 {
        MANIFEST_PACKAGE_OPEN = p
        MANIFEST_PACKAGE_END = manifest_call_end(mtext, p, mtext.len)
        return true
      }
      i = e
    } else {
      i = i + 1
    }
  }
  return false
}

## A Package manifest may also be the source of a supported single-file program. Recognize that
## existing form without treating arbitrary trailing text as a source tree: only a root-level `main`
## binding after the Package call exempts an empty configured source_dir from the module-directory
## diagnostic below.
manifest_has_root_main := fn(mtext : str) -> bool {
  mut i := MANIFEST_PACKAGE_END
  mut block_depth := 0
  base := mtext.ptr
  while i < mtext.len {
    c := bytes(mtext)[i]
    if c == 35 {
      i = manifest_skip_trivia(mtext, i, mtext.len)
    } else if c == 34 {
      i = manifest_skip_string(mtext, i, mtext.len)
    } else if c == 123 {
      block_depth += 1
      i += 1
    } else if c == 125 {
      if block_depth > 0 { block_depth -= 1 }
      i += 1
    } else if block_depth == 0 and amb_idc(c) {
      s := i
      e := manifest_ident_end(mtext, i, mtext.len)
      word := str_at(base + s, e - s)
      q := manifest_skip_trivia(mtext, e, mtext.len)
      if word == "main" and q + 1 < mtext.len and bytes(mtext)[q] == 58 and bytes(mtext)[q + 1] == 61 {
        return true
      }
      i = e
    } else {
      i += 1
    }
  }
  return false
}

manifest_package_field_known := fn(field : str) -> bool {
  return field == "version" or field == "targets" or field == "default_target" or field == "license"
    or field == "authors" or field == "repository" or field == "description"
    or field == "feature_aliases" or field == "limits" or field == "comptime_budget"
    or field == "dependencies" or field == "libs" or field == "linker_script"
    or field == "linker_flags" or field == "as_flags" or field == "profiles"
    or field == "profile_flags" or field == "default_profile" or field == "source_dir"
    or field == "target_dir"
}

## `alias` is retained as an implementation-level dependency namespace override used by the existing
## Modules §8 path-dependency surface; `name` remains the required local dependency name.
manifest_dependency_field_known := fn(field : str) -> bool {
  return field == "name" or field == "alias" or field == "source"
}

## Target's v1 schema is closed. The four flat fields remain accepted only for the pre-TOOL-18
## manifests already shipped in this repository; a Target carrying `machine` is checked against the
## variant schema below and cannot mix those compatibility fields with its published projections.
manifest_target_field_known := fn(field : str) -> bool {
  return field == "name" or field == "machine" or field == "kind" or field == "entry"
    or field == "output" or field == "features" or field == "vector_length" or field == "code_size"
    or field == "arm_mode" or field == "auto_cfi" or field == "arch" or field == "os"
    or field == "env" or field == "container"
}

manifest_machine_variant_known := fn(variant : str) -> bool {
  return variant == "Linux" or variant == "Freebsd" or variant == "Windows"
    or variant == "Macos" or variant == "Android" or variant == "Bare" or variant == "Com"
}

## Resolved Machine projections carried across the CLI/driver boundary. The codes are intentionally
## local scalars: the manifest scanner never passes a configuration aggregate through the lean module
## seam. 64-bit ISA rows are the bounded implementation here; 32-bit and non-x86 artifact emission
## remain explicit configuration failures below.
mut CLI_TARGET_ARCH : usize = 0
mut CLI_TARGET_OS : usize = 0
mut CLI_TARGET_ENV : usize = 0
mut CLI_TARGET_CONTAINER : usize = 0
mut CLI_TARGET_STARTUP : usize = 0
mut CLI_TARGET_SUBSYSTEM : usize = 0

manifest_trim := fn(s : str, start : usize, end : usize) -> str {
  base := s.ptr
  mut lo := start
  mut hi := end
  while lo < hi and manifest_space(bytes(s)[lo]) { lo += 1 }
  while hi > lo and manifest_space(bytes(s)[hi - 1]) { hi -= 1 }
  str_at(base + lo, hi - lo)
}

## End of one manifest value at the enclosing call's top level. Parentheses and brackets are balanced,
## strings/comments are skipped, so a nested Machine constructor cannot be cut at its first comma.
manifest_value_end := fn(s : str, start : usize, limit : usize) -> usize {
  mut p := start
  mut par := 0
  mut br := 0
  mut out := limit
  mut done := false
  while p < limit and not done {
    c := bytes(s)[p]
    if c == 35 { p = manifest_skip_trivia(s, p, limit) }
    else if c == 34 { p = manifest_skip_string(s, p, limit) }
    else if c == 40 { par += 1 ; p += 1 }
    else if c == 91 { br += 1 ; p += 1 }
    else if c == 41 {
      if par > 0 { par -= 1 ; p += 1 }
      else if br == 0 { out = p ; done = true }
      else { p += 1 }
    }
    else if c == 93 { if br > 0 { br -= 1 } ; p += 1 }
    else if c == 44 and par == 0 and br == 0 { out = p ; done = true }
    else { p += 1 }
  }
  out
}

## The direct `<field> = <value>` span in a bounded constructor call. The result is a view into the
## original manifest; the companion globals preserve the absolute field/value offsets for located
## diagnostics, including repeated fields and nested Machine arguments.
mut MANIFEST_FIELD_VALUE_S : usize = 0
mut MANIFEST_FIELD_VALUE_N : usize = 0
mut MANIFEST_FIELD_OFFSET : usize = 0
manifest_call_field_value := fn(s : str, open : usize, end : usize, wanted : str) -> bool {
  MANIFEST_FIELD_VALUE_S = 0
  MANIFEST_FIELD_VALUE_N = 0
  MANIFEST_FIELD_OFFSET = 0
  base := s.ptr
  mut p := open + 1
  mut depth := 0
  mut found := false
  while p < end and not found {
    c := bytes(s)[p]
    if c == 35 { p = manifest_skip_trivia(s, p, end) }
    else if c == 34 { p = manifest_skip_string(s, p, end) }
    else if c == 40 { depth += 1 ; p += 1 }
    else if c == 41 {
      if depth > 0 { depth -= 1 ; p += 1 }
      else { p = end }
    }
    else if depth == 0 and amb_idc(c) {
      fs := p
      fe := manifest_ident_end(s, p, end)
      q := manifest_skip_trivia(s, fe, end)
      if q < end and bytes(s)[q] == 61 and (q + 1 >= end or bytes(s)[q + 1] != 61) {
        field := str_at(base + fs, fe - fs)
        v := manifest_skip_trivia(s, q + 1, end)
        ve := manifest_value_end(s, v, end)
        if field == wanted {
          vv := manifest_trim(s, v, ve)
          MANIFEST_FIELD_VALUE_S = unchecked bitcast(usize, vv.ptr)
          MANIFEST_FIELD_VALUE_N = vv.len
          MANIFEST_FIELD_OFFSET = fs
          found = true
        }
        p = ve
      } else { p = fe }
    }
    else { p += 1 }
  }
  found
}

manifest_machine_variant := fn(s : str) -> str {
  base := s.ptr
  mut p := manifest_skip_trivia(s, 0, s.len)
  mut e := manifest_ident_end(s, p, s.len)
  if e == p or str_at(base + p, e - p) != "Machine" { return str_at(base, 0) }
  p = manifest_skip_trivia(s, e, s.len)
  if p >= s.len or bytes(s)[p] != 46 { return str_at(base, 0) }
  p = manifest_skip_trivia(s, p + 1, s.len)
  e = manifest_ident_end(s, p, s.len)
  str_at(base + p, e - p)
}

## The components a `Machine` variant declares (Manifest appendix §3.1), by position; "" past the last.
manifest_machine_component := fn(variant : str, index : usize) -> str {
  if index == 0 { if variant == "Com" { return "" } return "arch" }
  if index == 1 {
    if variant == "Linux" or variant == "Bare" { return "env" }
    if variant == "Windows" { return "subsystem" }
    if variant == "Android" { return "api" }
    if variant == "Freebsd" or variant == "Macos" { return "startup" }
    return ""
  }
  if index == 2 and (variant == "Linux" or variant == "Windows" or variant == "Android") { return "startup" }
  ""
}

## The name of a `<name> = <value>` constructor argument, "" when the argument is positional.
manifest_arg_name := fn(arg : str) -> str {
  e := manifest_ident_end(arg, 0, arg.len)
  q := manifest_skip_trivia(arg, e, arg.len)
  if e == 0 or q >= arg.len or bytes(arg)[q] != 61 { return str_at(arg.ptr, 0) }
  if q + 1 < arg.len and bytes(arg)[q + 1] == 61 { return str_at(arg.ptr, 0) }
  str_at(arg.ptr, e)
}

## The value a Machine constructor gives the component `wanted`, "" when it leaves it to its default.
## The named form is the constructor's own (Types §9.3): each argument binds the component of its name, in
## any order. The positional form older manifests use binds by position.
manifest_machine_arg := fn(s : str, wanted : str) -> str {
  variant := manifest_machine_variant(s)
  mut i : usize = 0
  while i < 4 {
    arg := manifest_machine_arg_at(s, i)
    name := manifest_arg_name(arg)
    if name.len != 0 {
      if name == wanted {
        eq := manifest_skip_trivia(arg, name.len, arg.len)
        value := manifest_skip_trivia(arg, eq + 1, arg.len)
        return str_at(arg.ptr + value, arg.len - value)
      }
    } else if manifest_machine_component(variant, i) == wanted { return arg }
    i += 1
  }
  str_at(s.ptr, 0)
}

## Refuse an argument list that does not fit the variant's components: a name it does not declare, a
## component given twice, more arguments than components, or the two forms mixed. A variant has at most
## three components, so a fourth argument is already one of these.
manifest_machine_args_reject := fn(in out a : rt::Arena, pkg_al : str, variant : str, s : str, off : usize) -> bool {
  owner := cat2(a, "Machine.", variant)
  mut named : usize = 0
  mut positional : usize = 0
  mut i : usize = 0
  while i < 4 {
    arg := manifest_machine_arg_at(s, i)
    name := manifest_arg_name(arg)
    if arg == "," {
      lead := cat2(a, "config: ", owner)
      manifest_machine_error(a, pkg_al, cat2(a, lead, " has an empty argument"), off)
      return true
    }
    if name.len != 0 {
      named += 1
      mut known := false
      mut c : usize = 0
      while c < 3 {
        if manifest_machine_component(variant, c) == name { known = true }
        c += 1
      }
      if not known { manifest_unknown_field_error(a, pkg_al, owner, name, off) ; return true }
      mut j : usize = 0
      while j < i {
        earlier := manifest_machine_arg_at(s, j)
        if manifest_arg_name(earlier) == name {
          lead := cat2(a, "config: ", owner)
          verb := cat2(a, lead, " is given more than one ")
          manifest_machine_error(a, pkg_al, cat2(a, verb, name), off)
          return true
        }
        j += 1
      }
    } else if arg.len != 0 {
      positional += 1
      component := manifest_machine_component(variant, i)
      if component.len == 0 {
        lead := cat2(a, "config: ", owner)
        manifest_machine_error(a, pkg_al, cat2(a, lead, " has too many arguments"), off)
        return true
      }
    }
    i += 1
  }
  if named != 0 and positional != 0 {
    lead := cat2(a, "config: ", owner)
    manifest_machine_error(a, pkg_al, cat2(a, lead, " mixes named and positional arguments"), off)
    return true
  }
  false
}

## The text of one Machine constructor argument, by position, without the comments around it; "" past the
## last, and "," for a slot left empty before a comma, which is no argument.
manifest_machine_arg_at := fn(s : str, wanted : usize) -> str {
  base := s.ptr
  mut open := s.len
  mut i : usize = 0
  while i < s.len and open == s.len {
    if bytes(s)[i] == 40 { open = i }
    i += 1
  }
  if open == s.len { return str_at(base, 0) }
  mut p := open + 1
  mut start := manifest_skip_trivia(s, p, s.len)
  mut last := start                      ## one past the argument's last byte that is no space or comment
  mut depth := 0
  mut index : usize = 0
  mut done := false
  while p <= s.len and not done {
    mut delimiter := false
    mut closing := false
    if p == s.len { delimiter = true }
    else {
      c := bytes(s)[p]
      if c == 35 or manifest_space(c) { p = manifest_skip_trivia(s, p, s.len) }
      else if c == 34 { p = manifest_skip_string(s, p, s.len) ; last = p }
      else if c == 40 { depth += 1 ; p += 1 ; last = p }
      else if c == 41 {
        if depth > 0 { depth -= 1 ; p += 1 ; last = p }
        else { delimiter = true ; closing = true }
      }
      else if c == 44 and depth == 0 { delimiter = true }
      else { p += 1 ; last = p }
    }
    if delimiter {
      if index == wanted {
        if last == start and p < s.len and not closing { return str_at(base + p, 1) }
        return str_at(base + start, last - start)
      }
      index += 1
      if closing or p == s.len { done = true }
      else { p += 1 ; start = manifest_skip_trivia(s, p, s.len) ; last = start }
    }
  }
  str_at(base, 0)
}

manifest_arch_code := fn(tok : str) -> usize {
  if tok == "Arch.x86_64" { return 0 }
  if tok == "Arch.i386" { return 1 }
  if tok == "Arch.aarch64" { return 2 }
  if tok == "Arch.aarch32" { return 3 }
  if tok == "Arch.riscv32" { return 4 }
  if tok == "Arch.riscv64" { return 5 }
  99
}

manifest_env_code := fn(tok : str) -> usize {
  if tok == "Env.gnu" { return 0 }
  if tok == "Env.musl" { return 1 }
  if tok == "Env.eabi" { return 2 }
  if tok == "Env.eabihf" { return 3 }
  if tok == "Env.bionic" { return 4 }
  if tok == "Env.none" { return 5 }
  99
}

manifest_startup_valid := fn(tok : str) -> bool {
  tok == "Startup.raw" or tok == "Startup.libc"
}

manifest_subsystem_valid := fn(tok : str) -> bool {
  tok == "Subsystem.console" or tok == "Subsystem.windows" or tok == "Subsystem.native"
}

manifest_decimal_u32_valid := fn(s : str) -> bool {
  if s.len == 0 { return false }
  mut v : usize = 0
  mut i : usize = 0
  mut ok := true
  while i < s.len {
    c := bytes(s)[i]
    if c < 48 or c > 57 { ok = false }
    else if v > 429496729 or (v == 429496729 and c > 53) { ok = false }
    else { v = v * 10 + (c - 48) }
    i += 1
  }
  ok
}

manifest_decimal_u32 := fn(s : str) -> usize {
  mut v : usize = 0
  mut i : usize = 0
  while i < s.len { v = v * 10 + (bytes(s)[i] - 48) ; i += 1 }
  v
}

manifest_machine_pair_supported := fn(variant : str, arch : usize) -> bool {
  if arch == 1 or arch == 3 or arch == 4 or arch > 5 { return false }
  if variant == "Linux" { return arch == 0 or arch == 2 or arch == 5 }
  if variant == "Freebsd" or variant == "Windows" { return arch == 0 }
  if variant == "Macos" { return arch == 0 or arch == 2 }
  if variant == "Android" { return arch == 0 or arch == 2 }
  if variant == "Bare" { return arch == 0 or arch == 2 or arch == 5 }
  false
}

manifest_unknown_field_error := fn(in out a : rt::Arena, pkg_al : str, owner : str, field : str, off : usize) {
  MANIFEST_CONFIG_BAD = true
  mut b := rt::strbuf(a, owner.len + field.len + 96)
  rt::push_str(b, "config: ")
  rt::push_str(b, owner)
  if field == "vendor_dir" and owner == "Package" {
    rt::push_str(b, " field vendor_dir is not supported in v1")
  } else {
    rt::push_str(b, " field ")
    rt::push_str(b, field)
  }
  msg := str_at(b.data, b.len)
  manifest_located_error_at(a, msg, pkg_al, off)
}

## Validate only named arguments at the immediate call depth. Nested Target/Lib/Profile/etc. calls are
## opaque here; their own schema belongs to the manifest checker. This pass is specifically the closed
## Package and Dependency field boundary that the CLI's raw scanner used to ignore.
manifest_validate_call_fields := fn(in out a : rt::Arena, mtext : str, open : usize, end : usize, owner : str, pkg_al : str) {
  base := mtext.ptr
  mut p := open + 1
  mut depth := 0
  while p < end {
    c := bytes(mtext)[p]
    if c == 35 {
      p = manifest_skip_trivia(mtext, p, end)
    } else if c == 34 {
      p = manifest_skip_string(mtext, p, end)
    } else if c == 40 {
      depth = depth + 1
      p = p + 1
    } else if c == 41 {
      if depth > 0 { depth = depth - 1 }
      p = p + 1
    } else if depth == 0 and amb_idc(c) {
      fs := p
      fe := manifest_ident_end(mtext, p, end)
      q := manifest_skip_trivia(mtext, fe, end)
      if q < end and bytes(mtext)[q] == 61 and (q + 1 >= end or bytes(mtext)[q + 1] != 61) {
        field := str_at(base + fs, fe - fs)
        mut known := false
        if owner == "Package" { known = manifest_package_field_known(field) }
        else if owner == "Dependency" { known = manifest_dependency_field_known(field) }
        else if owner == "Target" { known = manifest_target_field_known(field) }
        if known == false {
          manifest_unknown_field_error(a, pkg_al, owner, field, fs)
        }
      }
      p = fe
    } else {
      p = p + 1
    }
  }
}

manifest_machine_error := fn(in out a : rt::Arena, pkg_al : str, msg : str, off : usize) {
  MANIFEST_CONFIG_BAD = true
  manifest_located_error_at(a, msg, pkg_al, off)
}

## The env column of the per-arch appendix §1 `Machine.Linux` rows this compiler accepts: gnu or musl,
## and gnu alone on riscv64. Asked by the manifest validation and by a twin emit verb, whose composed
## target replaces the manifest's arch (#1578).
manifest_linux_env_supported := fn(arch : usize, env : usize) -> bool {
  if env > 1 { return false }
  if arch == 5 and env != 0 { return false }
  true
}

manifest_machine_validate := fn(in out a : rt::Arena, pkg_al : str, expr : str, off : usize) {
  variant := manifest_machine_variant(expr)
  if manifest_machine_variant_known(variant) == false {
    manifest_machine_error(a, pkg_al, "config: Target.machine must name a supported Machine variant", off)
    return
  }
  if variant == "Com" {
    manifest_machine_error(a, pkg_al, "config: Machine.Com is outside this 64-bit target unit", off)
    return
  }
  if manifest_machine_args_reject(a, pkg_al, variant, expr, off) { return }
  arch_v := manifest_machine_arg(expr, "arch")
  env_v := manifest_machine_arg(expr, "env")
  startup_v := manifest_machine_arg(expr, "startup")
  if arch_v.len == 0 {
    manifest_machine_error(a, pkg_al, "config: Machine variant requires an Arch argument", off)
    return
  }
  arch := manifest_arch_code(arch_v)
  if arch > 5 {
    manifest_machine_error(a, pkg_al, "config: Machine variant requires a valid Arch argument", off)
    return
  }
  if manifest_machine_pair_supported(variant, arch) == false {
    manifest_machine_error(a, pkg_al, "config: Machine variant/architecture combination is unsupported", off)
    return
  }
  if variant == "Linux" {
    mut env := 0
    if env_v.len != 0 { env = manifest_env_code(env_v) }
    if not manifest_linux_env_supported(arch, env) {
      manifest_machine_error(a, pkg_al, "config: Machine.Linux has an unsupported Env for this Arch", off)
      return
    }
    if startup_v.len != 0 and not manifest_startup_valid(startup_v) {
      manifest_machine_error(a, pkg_al, "config: Machine variant requires Startup.raw or Startup.libc", off)
    }
    return
  }
  if variant == "Freebsd" {
    if startup_v.len != 0 and not manifest_startup_valid(startup_v) {
      manifest_machine_error(a, pkg_al, "config: Machine variant requires Startup.raw or Startup.libc", off)
    }
    return
  }
  if variant == "Windows" {
    subsystem_v := manifest_machine_arg(expr, "subsystem")
    if subsystem_v.len != 0 and not manifest_subsystem_valid(subsystem_v) {
      manifest_machine_error(a, pkg_al, "config: Machine.Windows requires a valid Subsystem", off)
      return
    }
    if startup_v.len != 0 and not manifest_startup_valid(startup_v) {
      manifest_machine_error(a, pkg_al, "config: Machine variant requires Startup.raw or Startup.libc", off)
    }
    return
  }
  if variant == "Macos" {
    if startup_v.len != 0 and not manifest_startup_valid(startup_v) {
      manifest_machine_error(a, pkg_al, "config: Machine variant requires Startup.raw or Startup.libc", off)
    }
    return
  }
  if variant == "Android" {
    api_v := manifest_machine_arg(expr, "api")
    if api_v.len != 0 {
      if manifest_decimal_u32_valid(api_v) == false {
        manifest_machine_error(a, pkg_al, "config: Machine.Android api must be a u32", off)
        return
      }
      api := manifest_decimal_u32(api_v)
      if api < 21 {
        manifest_machine_error(a, pkg_al, "config: Android API must be at least 21", off)
        return
      }
    }
    if startup_v.len != 0 and not manifest_startup_valid(startup_v) {
      manifest_machine_error(a, pkg_al, "config: Machine variant requires Startup.raw or Startup.libc", off)
    }
    return
  }
  if variant == "Bare" {
    if env_v.len != 0 and manifest_env_code(env_v) != 5 {
      manifest_machine_error(a, pkg_al, "config: Machine.Bare requires Env.none", off)
    }
  }
}

## Validate one Target's closed field boundary and, when present, its complete Machine variant. The
## legacy flat target is deliberately left usable for the repository's existing package corpus; the
## new variant form cannot mix those fields because they are projections, not schema inputs.
manifest_validate_target_call := fn(in out a : rt::Arena, mtext : str, open : usize, end : usize, pkg_al : str) {
  manifest_validate_call_fields(a, mtext, open, end, "Target", pkg_al)
  has_machine := manifest_call_field_value(mtext, open, end, "machine")
  if has_machine == false { return }
  machine_s := MANIFEST_FIELD_VALUE_S
  machine_n := MANIFEST_FIELD_VALUE_N
  machine_off := MANIFEST_FIELD_OFFSET
  mut mixed := false
  mut fields := ["arch", "os", "env", "container"]
  mut i : usize = 0
  while i < 4 {
    if manifest_call_field_value(mtext, open, end, fields[i]) {
      mixed = true
      manifest_machine_error(a, pkg_al, "config: Target.machine owns arch/os/env/container projections", MANIFEST_FIELD_OFFSET)
    }
    i += 1
  }
  if mixed == false {
    expr := str_at(machine_s, machine_n)
    manifest_machine_validate(a, pkg_al, expr, machine_off)
  }
}

## Walk only Target constructors inside the Package call. Comments and strings are skipped and each
## target is balanced before the next one, so an untrusted example cannot create a phantom schema node.
manifest_validate_target_calls := fn(in out a : rt::Arena, mtext : str, package_open : usize, package_end : usize, pkg_al : str) {
  base := mtext.ptr
  mut p := package_open + 1
  while p < package_end {
    c := bytes(mtext)[p]
    if c == 35 { p = manifest_skip_trivia(mtext, p, package_end) }
    else if c == 34 { p = manifest_skip_string(mtext, p, package_end) }
    else if amb_idc(c) {
      s := p
      e := manifest_ident_end(mtext, p, package_end)
      word := str_at(base + s, e - s)
      q := manifest_skip_trivia(mtext, e, package_end)
      if word == "Target" and q < package_end and bytes(mtext)[q] == 40 {
        ce := manifest_call_end(mtext, q, package_end)
        manifest_validate_target_call(a, mtext, q, ce, pkg_al)
        p = ce
      } else { p = e }
    } else { p += 1 }
  }
}

## Read one direct string field from a structurally bounded call. Used for dependency aliases; unlike
## `mf_find_word`, this cannot take an `alias = …` written in a comment or nested constructor.
manifest_call_string_field := fn(s : str, open : usize, end : usize, wanted : str) -> str {
  base := s.ptr
  mut p := open + 1
  mut depth := 0
  while p < end {
    c := bytes(s)[p]
    if c == 35 { p = manifest_skip_trivia(s, p, end) }
    else if c == 34 { p = manifest_skip_string(s, p, end) }
    else if c == 40 { depth = depth + 1 ; p = p + 1 }
    else if c == 41 { if depth > 0 { depth = depth - 1 } ; p = p + 1 }
    else if depth == 0 and amb_idc(c) {
      fs := p
      fe := manifest_ident_end(s, p, end)
      q := manifest_skip_trivia(s, fe, end)
      if q < end and bytes(s)[q] == 61 {
        field := str_at(base + fs, fe - fs)
        if field == wanted {
          v := manifest_skip_trivia(s, q + 1, end)
          if v < end and bytes(s)[v] == 34 {
            ve := manifest_skip_string(s, v, end)
            if ve > v + 1 and bytes(s)[ve - 1] == 34 {
              return str_at(base + v + 1, ve - v - 2)
            }
          }
          return str_at(base, 0)
        }
      }
      p = fe
    } else { p = p + 1 }
  }
  return str_at(base, 0)
}

manifest_validate_dependency_calls := fn(in out a : rt::Arena, mtext : str, open : usize, end : usize, pkg_al : str) {
  base := mtext.ptr
  mut p := open + 1
  while p < end {
    c := bytes(mtext)[p]
    if c == 35 { p = manifest_skip_trivia(mtext, p, end) }
    else if c == 34 { p = manifest_skip_string(mtext, p, end) }
    else if amb_idc(c) {
      s := p
      e := manifest_ident_end(mtext, p, end)
      word := str_at(base + s, e - s)
      q := manifest_skip_trivia(mtext, e, end)
      if word == "Dependency" and q < end and bytes(mtext)[q] == 40 {
        de := manifest_call_end(mtext, q, end)
        manifest_validate_call_fields(a, mtext, q, de, "Dependency", pkg_al)
        p = de
      } else { p = e }
    } else { p = p + 1 }
  }
}

## The structural Package/Dependency preflight runs before module discovery. It is intentionally a
## validation-only pass; dependency resolution remains in `scan_deps_into_queue` so there is one owner
## for the path/Git decision and no second, divergent dependency table.
manifest_config_reject := fn(in out a : rt::Arena, pkg_al : str) {
  mc := cstr(a, pkg_al)
  mtext := read_proc(a, mc, 262144)
  if manifest_package_bounds(mtext) {
    mut package_open := MANIFEST_PACKAGE_OPEN
    mut package_end := MANIFEST_PACKAGE_END
    manifest_validate_call_fields(a, mtext, package_open, package_end, "Package", pkg_al)
    manifest_validate_target_calls(a, mtext, package_open, package_end, pkg_al)
    manifest_validate_dependency_calls(a, mtext, package_open, package_end, pkg_al)
  }
}

## Report an unsupported/unresolvable dependency declaration as a LOCATED manifest diagnostic and mark
## the configuration bad. The resolver anchors the result at the manifest's `dependencies` field — a
## file-relative line the user can act on — and `detail` names the offending source.
dep_config_error := fn(in out a : rt::Arena, msg : str, pkg_al : str, detail : str) {
  DEP_CONFIG_BAD = true
  mc := cstr(a, pkg_al)
  mtext := read_proc(a, mc, 262144)
  mut off : usize = 0
  fi := mf_find_word(mtext, 0, "dependencies")
  if fi >= 0 { off = usize(fi) }
  mut line := 1
  mut i : usize = 0
  while i < off and i < mtext.len { if bytes(mtext)[i] == 10 { line = line + 1 } ; i = i + 1 }
  mut db := rt::strbuf(a, msg.len + pkg_al.len + detail.len + 64)
  k0 := rt::push_str(db, msg)
  if detail.len != 0 {
    k1 := rt::push_str(db, " (")
    k2 := rt::push_str(db, detail)
    k3 := rt::push_byte(db, 41)
  }
  k4 := rt::push_str(db, " at line ")
  k5 := rt::push_int(db, i64(line))
  k6 := rt::push_str(db, " in ")
  k7 := rt::push_str(db, pkg_al)
  k8 := rt::push_byte(db, 10)
  w := rt::sys_write(1, 2, unchecked bitcast(usize, db.data), db.len)
}

## MOD-7 / Modules §8 — the EFFECTIVE ALIAS of the `Dependency(…)` record whose source expression sits
## at byte `hit`: the record's `alias = "…"` when non-empty, else its `name = "…"` (an empty alias means
## the dependency is reached under its own name). Locate the enclosing call structurally, so
## `Dependency ( … )` and comments/strings have the same meaning as the parser.
dep_alias_at := fn(mtext : str, hit : usize) -> str {
  mbase := mtext.ptr
  mut dep_open := 0
  mut dep_end := 0
  mut k : usize = 0
  while k < hit {
    c := bytes(mtext)[k]
    if c == 35 { k = manifest_skip_trivia(mtext, k, hit) }
    else if c == 34 { k = manifest_skip_string(mtext, k, hit) }
    else if amb_idc(c) {
      s := k
      e := manifest_ident_end(mtext, k, hit)
      word := str_at(mbase + s, e - s)
      q := manifest_skip_trivia(mtext, e, hit)
      if word == "Dependency" and q < hit and bytes(mtext)[q] == 40 {
        dep_open = q
        dep_end = manifest_call_end(mtext, q, mtext.len)
        k = q + 1
      } else { k = e }
    } else { k = k + 1 }
  }
  if dep_end != 0 {
    av := manifest_call_string_field(mtext, dep_open, dep_end, "alias")
    if av.len != 0 { return av }
    nv := manifest_call_string_field(mtext, dep_open, dep_end, "name")
    if nv.len != 0 { return nv }
  }
  return str_at(mbase, 0)
}

## Read the manifest at `pkg_al`, structurally scan its Package value for `DepSource.Path("relpath")`
## dependencies (the FULLY-QUALIFIED spelling, so a bare `Path(` inside a comment / a `linker_flags`
## string is not mistaken for a dependency), resolve each
## relative to the package dir `pkgdir`, and enqueue `<normalized dep dir>/package.al` TAB the
## dependency's effective ALIAS onto `queue` (one newline-terminated row per dependency). A missing /
## dep-less manifest enqueues nothing. The lean dual of the Rust seed's manifest dep walk.
##
## FAIL-LOUD (Modules §8 / Tooling §2.4): a `DepSource.Git(…)` source and a path dependency with no
## `package.al` are LOCATED Config diagnostics — v1 here resolves PATH sources only, and silently
## dropping a declared dependency builds a different program than the manifest asks for.
##
## Every resolved edge is ALSO recorded in `edges` as `<this package's source>TAB<the dependency's
## source>`, so the caller can check MOD-11 acyclicity over the complete edge set once the walk is
## done (`graph_cycle_chain`) rather than along one traversal path.
scan_deps_into_queue := fn(in out a : rt::Arena, pkg_al : str, pkgdir : str, in out queue : rt::StrBuf, in out edges : rt::StrBuf) {
  mc := cstr(a, pkg_al)
  mtext := read_proc(a, mc, 262144)
  mbase := mtext.ptr
  ## `base_dir` — the directory relative dependency paths resolve AGAINST, kept in the spelling the
  ## caller used so every file this resolver opens stays as relative as the manifest argument was. A
  ## BARE manifest path has an empty `pkgdir`: the package is then the CURRENT directory, `.`.
  mut base_dir := pkgdir
  if base_dir.len == 0 { base_dir = "." }
  ## this package's own graph IDENTITY (MOD-10) — the same key the BFS records in its seen-set, so an
  ## edge's two endpoints and the node set agree.
  from_key := abs_norm_path(a, base_dir)
  mut scan_start : usize = 0
  mut scan_end := mtext.len
  if manifest_package_bounds(mtext) {
    mut package_open := MANIFEST_PACKAGE_OPEN
    mut package_end := MANIFEST_PACKAGE_END
    scan_start = package_open + 1
    scan_end = package_end
  } else {
    ## A source-only package.al has no configuration value; never interpret ordinary source code as a
    ## dependency declaration merely because it mentions the config prelude's names.
    return
  }
  mut i := scan_start
  while i < scan_end {
    c := bytes(mtext)[i]
    if c == 35 {
      ## a `#`/`##` COMMENT runs to end of line — a manifest whose doc comment SPELLS a dependency
      ## (`## … DepSource.Path("../dep_lib") …`) must not thereby acquire one.
      i = manifest_skip_trivia(mtext, i, scan_end)
    } else if c == 34 {
      ## a STRING literal — skip it whole, so a `#` inside one starts no comment and a `DepSource.…`
      ## spelled inside one declares no dependency. Escaped quotes are consumed as part of the string.
      i = manifest_skip_string(mtext, i, scan_end)
    } else if amb_idc(c) {
      hs := i
      he := manifest_ident_end(mtext, i, scan_end)
      head := str_at(mbase + hs, he - hs)
      if head == "DepSource" {
        mut p := manifest_skip_trivia(mtext, he, scan_end)
        if p < scan_end and bytes(mtext)[p] == 46 {   ## '.' (46)
          p = manifest_skip_trivia(mtext, p + 1, scan_end)
          vs := p
          ve := manifest_ident_end(mtext, p, scan_end)
          q := manifest_skip_trivia(mtext, ve, scan_end)
          if ve > vs and q < scan_end and bytes(mtext)[q] == 40 {   ## '(' (40)
            variant := str_at(mbase + vs, ve - vs)
            call_end := manifest_call_end(mtext, q, scan_end)
            if variant == "Git" {
              dep_config_error(a, "config: a git dependency source is not supported yet — v1 resolves DepSource.Path only", pkg_al, "")
              i = call_end
            } else if variant == "Path" {
              arg := manifest_skip_trivia(mtext, q + 1, call_end)
              if arg < call_end and bytes(mtext)[arg] == 34 {
                arg_end := manifest_skip_string(mtext, arg, call_end)
                if arg_end > arg + 1 and bytes(mtext)[arg_end - 1] == 34 {
                  relp := str_at(mbase + arg + 1, arg_end - arg - 2)
                  dalias := dep_alias_at(mtext, hs)
                  ## resolve + NORMALIZE `<pkgdir>/<relp>` to a canonical dir (collapsing `..`), so the seen-set
                  ## dedup is exact (a diamond dep is compiled once; a dep cycle terminates). Bind every cat2 step
                  ## to a local (the str-call-as-str-arg trap). The package manifest is `<normdir>/package.al`.
                  ## A BARE manifest path (`package.al`) has an EMPTY `pkgdir`: the dep is then resolved against
                  ## the CURRENT directory (`.`), never against `/` — which would make it absolute.
                  d1 := cat2(a, base_dir, "/")
                  rawdir := cat2(a, d1, relp)
                  normdir := normalize_path(a, rawdir)
                  deppkg := cat2(a, normdir, "/package.al")
                  if dalias.len == 0 {
                    dep_config_error(a, "config: a dependency declares neither a name nor an alias", pkg_al, relp)
                  }
                  dc := cstr(a, deppkg)
                  dtext := read_proc(a, dc, 4096)
                  if dtext.len == 0 {
                    dep_config_error(a, "config: a path dependency has no package manifest", pkg_al, deppkg)
                  }
                  depkey := abs_norm_path(a, normdir)
                  ke1 := rt::push_str(edges, from_key)
                  ke2 := rt::push_byte(edges, 9)
                  ke3 := rt::push_str(edges, depkey)
                  ke4 := rt::push_byte(edges, 10)
                  kq := rt::push_str(queue, deppkg)
                  kt := rt::push_byte(queue, 9)
                  ka := rt::push_str(queue, dalias)
                  kn := rt::push_byte(queue, 10)
                  i = call_end
                } else {
                  dep_config_error(a, "config: a path dependency source must be a string literal", pkg_al, "")
                  i = call_end
                }
              } else {
                dep_config_error(a, "config: a path dependency source must be a string literal", pkg_al, "")
                i = call_end
              }
            } else {
              DEP_CONFIG_BAD = true
              mut vb := rt::strbuf(a, variant.len + 64)
              rt::push_str(vb, "config: unknown DepSource variant ")
              rt::push_str(vb, variant)
              vmsg := str_at(vb.data, vb.len)
              manifest_located_error_at(a, vmsg, pkg_al, vs)
              i = call_end
            }
          } else {
            i = he
          }
        } else {
          i = he
        }
      } else {
        i = he
      }
    } else {
      i = i + 1
    }
  }
}

## Read the manifest at `pkg_al` and return the string value of field `field` — this legacy scalar scan
## finds
## the literal field name then its following `"…"` string. Returns an EMPTY str when the field is
## absent (the caller applies the field's default). The lean dual of reading `‹name›.<field>` off
## the manifest comptime constant; a plain byte scan since the lean parser does not evaluate the
## manifest's `Package(…)` value. (Robustness matches `scan_deps_into_queue`'s `Path(` scan.)
manifest_field := fn(in out a : rt::Arena, pkg_al : str, field : str) -> str {
  mc := cstr(a, pkg_al)
  mtext := read_proc(a, mc, 262144)
  mbase := mtext.ptr
  if field.len == 0 { return str_at(mbase, 0) }
  mut i : usize = 0
  while i + field.len <= mtext.len {
    mut j : usize = 0
    mut ok := true
    while j < field.len {
      if bytes(mtext)[i + j] != bytes(field)[j] { ok = false }
      j += 1
    }
    if ok {
      ## require the field name to be FOLLOWED BY `=` (after optional whitespace), so a mention of
      ## the field in a COMMENT (`## modules live under source_dir`) is not mistaken for the
      ## assignment — which would then grab the next unrelated `"…"` (e.g. version's). Only a real
      ## `field = "…"` matches; a bare mention is skipped and the scan continues.
      mut p := i + field.len
      while p < mtext.len and (bytes(mtext)[p] == 32 or bytes(mtext)[p] == 9 or bytes(mtext)[p] == 10 or bytes(mtext)[p] == 13) { p = p + 1 }
      if p < mtext.len and bytes(mtext)[p] == 61 {   ## '=' (61)
        mut q := p + 1
        while q < mtext.len and bytes(mtext)[q] != 34 { q = q + 1 }   ## to the opening quote (34)
        if q < mtext.len {
          mut e := q + 1
          while e < mtext.len and bytes(mtext)[e] != 34 { e = e + 1 }   ## to the closing quote
          return str_at(mbase + q + 1, e - (q + 1))
        }
      }
    }
    i += 1
  }
  return str_at(mbase, 0)
}

## Normalize one manifest limit-list member to the spelling consumed by the common limit walkers.
## Manifest values are enum projections (`Limit.no_alloc`, `Limit.freestanding`, …), while the file
## attribute and sema/driver walkers intentionally use bare names. Keep every delimiter byte verbatim,
## but remove the one syntactic `Limit.` qualifier from each complete member. This is done at the single
## CLI extraction boundary so check/build/run/test cannot disagree about the package contract.
manifest_limits_normalize := fn(in out a : rt::Arena, raw : str) -> str {
  ## `rt::StrBuf` keeps eight bytes of slack for every push; the normalized list is no longer a view,
  ## so reserve the input length plus that invariant's headroom.
  mut out := rt::strbuf(a, raw.len + 16)
  base := raw.ptr
  mut i : usize = 0
  while i < raw.len {
    c := bytes(raw)[i]
    if c == 44 or c == 32 or c == 9 or c == 10 or c == 13 or c == 91 or c == 93 or c == 40 or c == 41 {
      rt::push_byte(out, c)
      i += 1
    } else {
      mut j := i
      mut scanning := true
      while j < raw.len and scanning {
        d := bytes(raw)[j]
        if d == 44 or d == 32 or d == 9 or d == 10 or d == 13 or d == 91 or d == 93 or d == 40 or d == 41 { scanning = false }
        else { j += 1 }
      }
      mut start := i
      if j - i >= 6 and str_at(base + i, 6) == "Limit." { start = i + 6 }
      rt::push_str(out, str_at(base + start, j - start))
      i = j
    }
  }
  str_at(out.data, out.len)
}

## The package's `limits` CEILING (Manifest appendix §140; FND-11) — the bracketed list text between
## `limits = [` and the matching `]`, e.g. `Limit.no_alloc, Limit.freestanding`. A file's `@limits(…)`
## may only be STRICTER (⊇ this ceiling; Tooling §2.3). The returned list is normalized to the bare
## names consumed by the shared `sema`/`driver` walkers. Empty str when absent — the byte scan is the
## LIST dual of `manifest_field` (which captures a `"…"` scalar): find the `limits` field name (preceded
## by a non-identifier byte so `no_limits`/`sublimits` never match, and followed by `=`), then the
## opening `[`, then capture to the matching `]`. A mention in a `##` comment lacks the `=` → skipped.
manifest_limits := fn(in out a : rt::Arena, pkg_al : str) -> str {
  mc := cstr(a, pkg_al)
  mtext := read_proc(a, mc, 262144)
  mbase := mtext.ptr
  mut i : usize = 0
  while i + 6 <= mtext.len {
    hit := bytes(mtext)[i] == 108 and bytes(mtext)[i+1] == 105 and bytes(mtext)[i+2] == 109 and bytes(mtext)[i+3] == 105 and bytes(mtext)[i+4] == 116 and bytes(mtext)[i+5] == 115   ## "limits"
    mut boundary := true
    if i > 0 { boundary = not amb_idc(bytes(mtext)[i-1]) }   ## a non-identifier byte precedes it
    if hit and boundary {
      mut p := i + 6
      while p < mtext.len and (bytes(mtext)[p] == 32 or bytes(mtext)[p] == 9 or bytes(mtext)[p] == 10 or bytes(mtext)[p] == 13) { p = p + 1 }
      if p < mtext.len and bytes(mtext)[p] == 61 {   ## '=' (61)
        mut q := p + 1
        while q < mtext.len and bytes(mtext)[q] != 91 { q = q + 1 }   ## to the opening '[' (91)
        if q < mtext.len {
          mut e := q + 1
          mut depth := 1
          mut in_str := false
          while e < mtext.len and depth > 0 {
            c := bytes(mtext)[e]
            if c == 34 { in_str = not in_str }
            else if not in_str {
              if c == 91 { depth = depth + 1 }
              else if c == 93 { depth = depth - 1 }
            }
            if depth > 0 { e = e + 1 }
          }
          raw := str_at(mbase + q + 1, e - (q + 1))
          return manifest_limits_normalize(a, raw)
        }
      }
    }
    i += 1
  }
  return str_at(mbase, 0)
}

## The RAW inner text of a bracketed LIST field `<field> = [ … ]` (the generic dual of
## `manifest_limits`, which is hard-wired to `limits`) — used for `libs = [Lib(…), …]` and
## `linker_flags = ["…", …]` (Manifest appendix §3.5/§3.7; MOD-9). Byte scan: find the field name at
## an identifier boundary (both sides — so `libs` never matches inside `sublibs`), require it to be
## FOLLOWED BY `=` (after optional whitespace) so a `##`-comment mention with no `=` is skipped, then
## capture from the opening `[` to the matching `]`. Empty str when absent (the caller's default).
manifest_list_field := fn(in out a : rt::Arena, pkg_al : str, field : str) -> str {
  mc := cstr(a, pkg_al)
  mtext := read_proc(a, mc, 262144)
  mbase := mtext.ptr
  if field.len == 0 { return str_at(mbase, 0) }
  mut i : usize = 0
  while i + field.len <= mtext.len {
    mut ok := true
    mut j : usize = 0
    while j < field.len {
      if bytes(mtext)[i + j] != bytes(field)[j] { ok = false }
      j += 1
    }
    mut boundary := true
    if i > 0 { boundary = not amb_idc(bytes(mtext)[i - 1]) }
    mut tboundary := true
    if i + field.len < mtext.len { tboundary = not amb_idc(bytes(mtext)[i + field.len]) }
    if ok and boundary and tboundary {
      mut p := i + field.len
      while p < mtext.len and (bytes(mtext)[p] == 32 or bytes(mtext)[p] == 9 or bytes(mtext)[p] == 10 or bytes(mtext)[p] == 13) { p = p + 1 }
      if p < mtext.len and bytes(mtext)[p] == 61 {   ## '=' (61)
        mut q := p + 1
        while q < mtext.len and bytes(mtext)[q] != 91 { q = q + 1 }   ## to the opening '[' (91)
        if q < mtext.len {
          mut e := q + 1
          mut depth := 1
          mut in_str := false
          while e < mtext.len and depth > 0 {
            c := bytes(mtext)[e]
            if c == 34 {
              mut esc := false
              if e > 0 { if bytes(mtext)[e - 1] == 92 { esc = true } }
              if not esc { in_str = not in_str }
            }
            else if not in_str {
              if c == 91 { depth = depth + 1 }
              else if c == 93 { depth = depth - 1 }
            }
            if depth > 0 { e = e + 1 }
          }
          return str_at(mbase + q + 1, e - (q + 1))
        }
      }
    }
    i += 1
  }
  return str_at(mbase, 0)
}

## Every `"…"` string literal inside `s`, one per line (newline-joined). Within a `libs = […]` block
## the only strings are the `Lib(name = "…")` values, so this yields exactly the library names; within
## a `linker_flags = […]` block it yields each raw flag. A trailing quote-less remainder is ignored.
extract_quoted_lines := fn(in out a : rt::Arena, s : str) -> str {
  sbase := s.ptr
  mut out := rt::strbuf(a, s.len + 64)
  mut i : usize = 0
  while i < s.len {
    if bytes(s)[i] == 34 {   ## '"' (34)
      mut e := i + 1
      while e < s.len and bytes(s)[e] != 34 { e = e + 1 }
      seg := str_at(sbase + i + 1, e - (i + 1))
      ks := rt::push_str(out, seg)
      kn := rt::push_byte(out, 10)
      i = e + 1
    } else {
      i += 1
    }
  }
  return str_at(out.data, out.len)
}

## Does `hay` contain `needle` as a byte substring? (Used to detect `LinkMode.dynamic` in a libs block.)
str_contains := fn(hay : str, needle : str) -> bool {
  if needle.len == 0 { return false }
  if needle.len > hay.len { return false }
  mut i : usize = 0
  while i + needle.len <= hay.len {
    mut ok := true
    mut j : usize = 0
    while j < needle.len {
      if bytes(hay)[i + j] != bytes(needle)[j] { ok = false }
      j += 1
    }
    if ok { return true }
    i += 1
  }
  return false
}

## The package's foreign-library NAMES (Manifest appendix §3.5; MOD-9), newline-joined — each is a
## `Lib(name = "…")` value inside `libs = [ … ]`. Empty when the manifest declares no `libs`.
manifest_lib_names := fn(in out a : rt::Arena, pkg_al : str) -> str {
  blk := manifest_list_field(a, pkg_al, "libs")
  return extract_quoted_lines(a, blk)
}

## The package's `linker_flags` (Manifest appendix §3.7; FN-8 escape), newline-joined — each raw flag
## string fed verbatim to the linker (e.g. `-L/abs/dir`). Empty when the manifest declares none.
manifest_linker_flags := fn(in out a : rt::Arena, pkg_al : str) -> str {
  blk := manifest_list_field(a, pkg_al, "linker_flags")
  return extract_quoted_lines(a, blk)
}

## Next byte offset in `s` at/after `from` where the identifier `word` occurs at a LEFT identifier
## boundary AND is FOLLOWED (after optional whitespace) by `=` — i.e. a real `word = …` field, not a
## substring or a comment mention; `0 - 1` (−1) if none. Walks the `profile_flags` FlagDecl fields.
mf_find_word := fn(s : str, from : usize, word : str) -> i64 {
  mut i := from
  while i + word.len <= s.len {
    ## A manifest field name is meaningful only in code. Skipping comments and strings here is
    ## essential for callers that inspect an untrusted manifest: `# link = …` and a quoted example
    ## must not become a real field merely because their bytes have identifier boundaries.
    if bytes(s)[i] == 35 {
      i = manifest_skip_trivia(s, i, s.len)
    } else if bytes(s)[i] == 34 {
      i = manifest_skip_string(s, i, s.len)
    } else {
      mut ok := true
      mut j : usize = 0
      while j < word.len { if bytes(s)[i + j] != bytes(word)[j] { ok = false } ; j += 1 }
      mut lb := true
      if i > 0 { lb = not amb_idc(bytes(s)[i - 1]) }
      mut rb := true
      if i + word.len < s.len { rb = not amb_idc(bytes(s)[i + word.len]) }
      if ok and lb and rb {
        mut p := manifest_skip_trivia(s, i + word.len, s.len)
        if p < s.len and bytes(s)[p] == 61 { return i64(i) }   ## '=' (61)
      }
      i += 1
    }
  }
  return 0 - 1
}

## The `"…"` string value of the `<field> = "…"` whose field name STARTS at `wi` (length `wl`) in `s`.
## Follow the field grammar and skip trivia before the value; searching blindly for the next quote
## would let a quoted comment supply a fake value. Empty if malformed. (Used for `name = "…"`.)
mf_quoted := fn(s : str, wi : usize, wl : usize) -> str {
  bb := s.ptr
  mut q := manifest_skip_trivia(s, wi + wl, s.len)
  if q >= s.len or bytes(s)[q] != 61 { return str_at(bb, 0) }   ## '=' (61)
  q = manifest_skip_trivia(s, q + 1, s.len)
  if q >= s.len or bytes(s)[q] != 34 { return str_at(bb, 0) }   ## opening '"' (34)
  mut e := q + 1
  while e < s.len {
    if bytes(s)[e] == 34 {
      mut esc := false
      if e > 0 { if bytes(s)[e - 1] == 92 { esc = true } }
      if not esc { return str_at(bb + q + 1, e - (q + 1)) }
    }
    e = e + 1
  }
  return str_at(bb + q + 1, e - (q + 1))
}

## The bare TOKEN value of the `<field> = <token>` whose field name STARTS at `wi` (length `wl`) in `s`:
## skip to `=`, skip whitespace, then a quoted `"…"` yields its inner text (a str-typed flag default) else
## read the token up to `,` / `)` / whitespace (a bool `true`/`false`, an integer, or an enum `E.V`).
mf_token := fn(s : str, wi : usize, wl : usize) -> str {
  bb := s.ptr
  mut p := manifest_skip_trivia(s, wi + wl, s.len)
  if p >= s.len or bytes(s)[p] != 61 { return str_at(bb, 0) }   ## '=' (61)
  p = manifest_skip_trivia(s, p + 1, s.len)
  if p < s.len and bytes(s)[p] == 34 {   ## a quoted str default
    mut qe := p + 1
    while qe < s.len {
      if bytes(s)[qe] == 34 {
        mut esc := false
        if qe > 0 { if bytes(s)[qe - 1] == 92 { esc = true } }
        if not esc { return str_at(bb + p + 1, qe - (p + 1)) }
      }
      qe = qe + 1
    }
    return str_at(bb + p + 1, qe - (p + 1))
  }
  mut e := p
  while e < s.len and bytes(s)[e] != 44 and bytes(s)[e] != 41 and bytes(s)[e] != 32 and bytes(s)[e] != 9 and bytes(s)[e] != 10 and bytes(s)[e] != 13 { e = e + 1 }
  return str_at(bb + p, e - p)
}

## The target selected by `--target`, or the first Target when the option is absent. The manifest parser
## owns the full schema; this deliberately small scanner only recovers the one Target record that the
## package-aware command is about to build. Keep the selected name as pointer/length facts: the command
## arena owns both the argv span and the manifest text for the lifetime of every later scanner call.
mut CLI_SELECTED_TARGET_P : usize = 0
mut CLI_SELECTED_TARGET_N : usize = 0

manifest_target_record := fn(in out a : rt::Arena, pkg_al : str) -> str {
  blk := manifest_list_field(a, pkg_al, "targets")
  bb := blk.ptr
  mut first_s : usize = 0
  mut first_n := 0
  mut i : usize = 0
  while i + 7 <= blk.len {
    mut is_target := true
    if bytes(blk)[i] != 84 { is_target = false }
    if bytes(blk)[i + 1] != 97 { is_target = false }
    if bytes(blk)[i + 2] != 114 { is_target = false }
    if bytes(blk)[i + 3] != 103 { is_target = false }
    if bytes(blk)[i + 4] != 101 { is_target = false }
    if bytes(blk)[i + 5] != 116 { is_target = false }
    if bytes(blk)[i + 6] != 40 { is_target = false }
    if is_target {
      mut e := i + 7
      mut depth := 1
      mut in_str := false
      while e < blk.len and depth > 0 {
        c := bytes(blk)[e]
        if c == 34 {
          mut esc := false
          if e > 0 and bytes(blk)[e - 1] == 92 { esc = true }
          if not esc { in_str = not in_str }
        } else if not in_str {
          if c == 40 { depth += 1 }
          if c == 41 { depth -= 1 }
        }
        e += 1
      }
      if first_n == 0 { first_s = i ; first_n = e - i }
      rec := str_at(bb + i, e - i)
      nwi := mf_find_word(rec, 0, "name")
      mut nm := str_at(0, 0)
      if nwi >= 0 { nm = mf_quoted(rec, usize(nwi), 4) }
      if CLI_SELECTED_TARGET_N != 0 and nm == str_at(CLI_SELECTED_TARGET_P, CLI_SELECTED_TARGET_N) {
        return rec
      }
      i = e
    } else {
      i += 1
    }
  }
  if CLI_SELECTED_TARGET_N == 0 and first_n != 0 { return str_at(bb + first_s, first_n) }
  str_at(bb, 0)
}

## Return the selected Target's raw enum token for the legacy flat manifest projection. The current
## compiler still accepts the pre-TOOL-18 `arch`/`os`/`env`/`container` spelling; plan serializes the
## same resolved projections, while the manifest checker remains authoritative for the newer schema.
manifest_target_token := fn(in out a : rt::Arena, pkg_al : str, field : str) -> str {
  rec := manifest_target_record(a, pkg_al)
  wi := mf_find_word(rec, 0, field)
  if wi < 0 { return "" }
  return mf_token(rec, usize(wi), field.len)
}

manifest_target_field_value := fn(rec : str, wanted : str) -> bool {
  mut open := rec.len
  mut i : usize = 0
  while i < rec.len and open == rec.len {
    if bytes(rec)[i] == 40 { open = i }
    i += 1
  }
  if open == rec.len { return false }
  manifest_call_field_value(rec, open, rec.len, wanted)
}

manifest_os_code := fn(tok : str) -> usize {
  if tok == "Os.linux" { return 0 }
  if tok == "Os.android" { return 1 }
  if tok == "Os.windows" { return 2 }
  if tok == "Os.macos" { return 3 }
  if tok == "Os.freebsd" { return 4 }
  if tok == "Os.none" { return 5 }
  99
}

manifest_container_code := fn(tok : str) -> usize {
  if tok == "Container.elf" { return 0 }
  if tok == "Container.pe" { return 1 }
  if tok == "Container.macho" { return 2 }
  if tok == "Container.com" { return 3 }
  99
}

## Resolve the selected Target's Machine projections. This is the single CLI-side owner of defaults;
## later consumers receive only the resulting scalar facts, never a partially specified target.
manifest_target_model := fn(in out a : rt::Arena, pkg_al : str) {
  CLI_TARGET_ARCH = 0
  CLI_TARGET_OS = 0
  CLI_TARGET_ENV = 0
  CLI_TARGET_CONTAINER = 0
  CLI_TARGET_STARTUP = 0
  CLI_TARGET_SUBSYSTEM = 0
  rec := manifest_target_record(a, pkg_al)
  if rec.len == 0 { return }
  if manifest_target_field_value(rec, "machine") {
    machine := str_at(MANIFEST_FIELD_VALUE_S, MANIFEST_FIELD_VALUE_N)
    variant := manifest_machine_variant(machine)
    CLI_TARGET_ARCH = manifest_arch_code(manifest_machine_arg(machine, "arch"))
    env_v := manifest_machine_arg(machine, "env")
    if manifest_machine_arg(machine, "startup") == "Startup.libc" { CLI_TARGET_STARTUP = 1 }
    if variant == "Linux" {
      if env_v.len != 0 { CLI_TARGET_ENV = manifest_env_code(env_v) }
    }
    if variant == "Freebsd" {
      CLI_TARGET_OS = 4
    }
    if variant == "Windows" {
      CLI_TARGET_OS = 2
      CLI_TARGET_ENV = 5
      CLI_TARGET_CONTAINER = 1
      if manifest_machine_arg(machine, "subsystem") == "Subsystem.windows" { CLI_TARGET_SUBSYSTEM = 1 }
      if manifest_machine_arg(machine, "subsystem") == "Subsystem.native" { CLI_TARGET_SUBSYSTEM = 2 }
    }
    if variant == "Macos" {
      CLI_TARGET_OS = 3
      CLI_TARGET_ENV = 5
      CLI_TARGET_CONTAINER = 2
    }
    if variant == "Android" {
      CLI_TARGET_OS = 1
      CLI_TARGET_ENV = 4
    }
    if variant == "Bare" {
      CLI_TARGET_OS = 5
      CLI_TARGET_ENV = 5
      if env_v.len != 0 { CLI_TARGET_ENV = manifest_env_code(env_v) }
    }
    return
  }
  atok := manifest_target_token(a, pkg_al, "arch")
  if atok.len != 0 { CLI_TARGET_ARCH = manifest_arch_code(atok) }
  otok := manifest_target_token(a, pkg_al, "os")
  if otok.len != 0 { CLI_TARGET_OS = manifest_os_code(otok) }
  etok := manifest_target_token(a, pkg_al, "env")
  if etok.len != 0 { CLI_TARGET_ENV = manifest_env_code(etok) }
  ctok := manifest_target_token(a, pkg_al, "container")
  if ctok.len != 0 { CLI_TARGET_CONTAINER = manifest_container_code(ctok) }
}

## #1578 — the `Arch` a twin emit verb selects, by `CLI_TWIN_PKG`'s code (`mode - 6`); "" for a code
## that is no twin with an `Arch` identity (wat has none, Tooling §2.7, and its leg waits on spec#143).
cli_twin_arch := fn(twin : usize) -> str {
  if twin == 2 { return "Arch.aarch64" }
  if twin == 3 { return "Arch.riscv64" }
  ""
}

## #1578 — the Machine model a twin emit verb publishes (Tooling §2.7: `target.*` is the selected
## Target, and the verb selects the machine it emits for). A bare file list publishes
## `Machine.Linux(arch = <arch>)` with the projections of its per-arch appendix §1 row: os linux,
## container elf, startup raw (the variant's default), subsystem console. The env column of the
## riscv64 row is gnu alone; that of the aarch64 row is gnu or musl, and the variant's default
## `‹arch-default›` (Manifest appendix §3.1) is a metavariable for an implementation-derived value
## (the `‹…›` convention, Manifest appendix §3.7).
## This compiler's is gnu, the env `manifest_target_model` already resolves for a manifest that
## writes `Machine.Linux` without one (`CLI_TARGET_ENV`'s reset value), so both agree. Over a package
## (`keep_manifest`) the verb keeps the manifest's resolved Linux projections
## (`manifest_target_command_reject` refuses every other os for it, but macos for `aarch64-ir`) and
## replaces only the arch.
cli_twin_target_model := fn(arch : str, keep_manifest : bool) -> i64 {
  if not keep_manifest {
    CLI_TARGET_OS = manifest_os_code("Os.linux")
    CLI_TARGET_ENV = manifest_env_code("Env.gnu")
    CLI_TARGET_CONTAINER = manifest_container_code("Container.elf")
    CLI_TARGET_STARTUP = 0
    CLI_TARGET_SUBSYSTEM = 0
  }
  CLI_TARGET_ARCH = manifest_arch_code(arch)
  driver::set_target_model(CLI_TARGET_ARCH, CLI_TARGET_OS, CLI_TARGET_ENV, CLI_TARGET_CONTAINER, CLI_TARGET_STARTUP, CLI_TARGET_SUBSYSTEM)
}

## CG-14 / TOOL-27 — a directly driven non-ISA backend has no Machine variant. Its projections
## match no enum variant (including `Os.none`/`Env.none`), rather than inheriting the host's Linux
## projections. The scalar codes are just outside each enum's v1 range; the shared target fold
## compares them without indexing an enum table and therefore folds every equality false.
cli_non_isa_target_model := fn() -> i64 {
  CLI_TARGET_ARCH = 6
  CLI_TARGET_OS = 6
  CLI_TARGET_ENV = 6
  CLI_TARGET_CONTAINER = 4
  CLI_TARGET_STARTUP = 2
  CLI_TARGET_SUBSYSTEM = 3
  driver::set_target_model(CLI_TARGET_ARCH, CLI_TARGET_OS, CLI_TARGET_ENV, CLI_TARGET_CONTAINER, CLI_TARGET_STARTUP, CLI_TARGET_SUBSYSTEM)
}

## Canonical text for the four target projections used by TOOL-20's fixed meta records. Defaults are
## the host-shaped target currently implemented by this compiler; an unknown explicit token remains
## `invalid` so plan can fail closed instead of describing a target it did not resolve.
manifest_target_projection := fn(in out a : rt::Arena, pkg_al : str, field : str) -> str {
  manifest_target_model(a, pkg_al)
  if field == "arch" {
    if CLI_TARGET_ARCH == 0 { return "x86_64" }
    if CLI_TARGET_ARCH == 1 { return "i386" }
    if CLI_TARGET_ARCH == 2 { return "aarch64" }
    if CLI_TARGET_ARCH == 3 { return "aarch32" }
    if CLI_TARGET_ARCH == 4 { return "riscv32" }
    if CLI_TARGET_ARCH == 5 { return "riscv64" }
    return "invalid"
  }
  if field == "os" {
    if CLI_TARGET_OS == 0 { return "linux" }
    if CLI_TARGET_OS == 1 { return "android" }
    if CLI_TARGET_OS == 2 { return "windows" }
    if CLI_TARGET_OS == 3 { return "macos" }
    if CLI_TARGET_OS == 4 { return "freebsd" }
    if CLI_TARGET_OS == 5 { return "none" }
    return "invalid"
  }
  if field == "env" {
    if CLI_TARGET_ENV == 0 { return "gnu" }
    if CLI_TARGET_ENV == 1 { return "musl" }
    if CLI_TARGET_ENV == 2 { return "eabi" }
    if CLI_TARGET_ENV == 3 { return "eabihf" }
    if CLI_TARGET_ENV == 4 { return "bionic" }
    if CLI_TARGET_ENV == 5 { return "none" }
    return "invalid"
  }
  if field == "container" {
    if CLI_TARGET_CONTAINER == 0 { return "elf" }
    if CLI_TARGET_CONTAINER == 1 { return "pe" }
    if CLI_TARGET_CONTAINER == 2 { return "macho" }
    if CLI_TARGET_CONTAINER == 3 { return "com" }
    return "invalid"
  }
  "invalid"
}

## The projections already published for the selected target. Unlike manifest_target_projection this
## view does not reread the manifest or allocate a scanner buffer, so verbose telemetry can safely run
## after code generation and linking have consumed the command arena.
manifest_resolved_projection := fn(field : str) -> str {
  if field == "arch" {
    if CLI_TARGET_ARCH == 0 { return "x86_64" }
    if CLI_TARGET_ARCH == 1 { return "i386" }
    if CLI_TARGET_ARCH == 2 { return "aarch64" }
    if CLI_TARGET_ARCH == 3 { return "aarch32" }
    if CLI_TARGET_ARCH == 4 { return "riscv32" }
    if CLI_TARGET_ARCH == 5 { return "riscv64" }
    return "invalid"
  }
  if field == "os" {
    if CLI_TARGET_OS == 0 { return "linux" }
    if CLI_TARGET_OS == 1 { return "android" }
    if CLI_TARGET_OS == 2 { return "windows" }
    if CLI_TARGET_OS == 3 { return "macos" }
    if CLI_TARGET_OS == 4 { return "freebsd" }
    if CLI_TARGET_OS == 5 { return "none" }
    return "invalid"
  }
  if field == "env" {
    if CLI_TARGET_ENV == 0 { return "gnu" }
    if CLI_TARGET_ENV == 1 { return "musl" }
    if CLI_TARGET_ENV == 2 { return "eabi" }
    if CLI_TARGET_ENV == 3 { return "eabihf" }
    if CLI_TARGET_ENV == 4 { return "bionic" }
    if CLI_TARGET_ENV == 5 { return "none" }
    return "invalid"
  }
  if field == "container" {
    if CLI_TARGET_CONTAINER == 0 { return "elf" }
    if CLI_TARGET_CONTAINER == 1 { return "pe" }
    if CLI_TARGET_CONTAINER == 2 { return "macho" }
    if CLI_TARGET_CONTAINER == 3 { return "com" }
    return "invalid"
  }
  "invalid"
}

## Tooling §2.2/§2.6 / issue #262 — report the successful manifest build's resolved profile, machine target and
## artifact path as one deterministic line. This is success telemetry, not a diagnostic: stderr keeps
## stdout available for machine-readable surfaces, and the write result is intentionally ignored so a
## completed build keeps its existing exit status even if its optional summary cannot be written.
manifest_build_summary := fn(in out a : rt::Arena, pkg_al : str, profile : str, artifact : str) {
  arch := manifest_target_projection(a, pkg_al, "arch")
  os := manifest_target_projection(a, pkg_al, "os")
  env := manifest_target_projection(a, pkg_al, "env")
  container := manifest_target_projection(a, pkg_al, "container")
  mut summary := rt::strbuf(a, profile.len + arch.len + os.len + env.len + container.len + artifact.len + 64)
  rt::push_str(summary, "built: profile=")
  rt::push_str(summary, profile)
  rt::push_str(summary, " target=")
  rt::push_str(summary, arch)
  rt::push_byte(summary, 45)
  rt::push_str(summary, os)
  rt::push_byte(summary, 45)
  rt::push_str(summary, env)
  rt::push_byte(summary, 45)
  rt::push_str(summary, container)
  rt::push_str(summary, " artifact=")
  rt::push_str(summary, artifact)
  msg := str_at(summary.data, summary.len)
  tool_stderr_line(msg)
}

## Tooling §2.2 / issue #262 — the build-only verbose view reports the resolved inputs and the
## phases that produced a successful artifact. It is deliberately emitted after the build succeeds:
## a failed build keeps its existing diagnostic stream, while a successful build gets deterministic
## facts on stderr and stdout remains available for machine-readable callers. Compose the lines from
## direct writes so telemetry cannot exhaust the command arena after linking. This is observation only;
## no compiler or linker input is changed.
manifest_build_verbose := fn(pkg_al : str, profile : str, artifact : str, paths : str) {
  if pkg_al.len > 0 {
    tool_stderr_piece("verbose: manifest=")
    tool_stderr_piece(pkg_al)
    tool_stderr_newline()
  } else {
    tool_stderr_line("verbose: source-list build")
  }
  tool_stderr_piece("verbose: profile=")
  tool_stderr_piece(profile)
  tool_stderr_newline()
  tool_stderr_piece("verbose: target=")
  if pkg_al.len > 0 {
    arch := manifest_resolved_projection("arch")
    os := manifest_resolved_projection("os")
    env := manifest_resolved_projection("env")
    container := manifest_resolved_projection("container")
    tool_stderr_piece(arch)
    tool_stderr_piece("-")
    tool_stderr_piece(os)
    tool_stderr_piece("-")
    tool_stderr_piece(env)
    tool_stderr_piece("-")
    tool_stderr_piece(container)
  } else {
    tool_stderr_piece("x86_64-linux-gnu-elf")
  }
  tool_stderr_newline()
  tool_stderr_line("verbose: modules")
  mut i : usize = 0
  while i < paths.len {
    mut e := i
    while e < paths.len and bytes(paths)[e] != 10 { e += 1 }
    if e > i {
      path := str_at(unchecked bitcast(usize, paths.ptr) + i, e - i)
      tool_stderr_piece("verbose: module=")
      tool_stderr_piece(path)
      tool_stderr_newline()
    }
    i = e + 1
  }
  tool_stderr_piece("verbose: assemble=")
  tool_stderr_piece(artifact)
  tool_stderr_piece(".s")
  tool_stderr_newline()
  tool_stderr_piece("verbose: link=")
  tool_stderr_piece(artifact)
  tool_stderr_newline()
}

## The first bounded plan slice describes only the currently emitted host target. Rejecting the other
## projections at the configuration boundary is safer than writing a plausible plan whose `as`/`ld`
## handoff and artifact naming do not match the compiler that will consume it.
manifest_plan_target_reject := fn(in out a : rt::Arena, pkg_al : str) -> usize {
  arch := manifest_target_projection(a, pkg_al, "arch")
  if arch != "x86_64" {
    manifest_located_error(a, "config: plan currently supports only the x86_64 target", pkg_al, "arch")
    return 46
  }
  os := manifest_target_projection(a, pkg_al, "os")
  if os != "linux" {
    manifest_located_error(a, "config: plan currently supports only the Linux target", pkg_al, "os")
    return 46
  }
  env := manifest_target_projection(a, pkg_al, "env")
  if env != "gnu" {
    manifest_located_error(a, "config: plan currently supports only the GNU environment", pkg_al, "env")
    return 46
  }
  container := manifest_target_projection(a, pkg_al, "container")
  if container != "elf" {
    manifest_located_error(a, "config: plan currently supports only the ELF container", pkg_al, "container")
    return 46
  }
  0
}

## Return the dynamically linked library names as a sorted, newline-terminated set. Static libraries
## are intentionally absent: TOOL-20's `dylib` records describe runtime dependencies only. The scan
## is structural and skips comments/strings so a quoted example cannot become a dependency record.
manifest_dynamic_lib_names := fn(in out a : rt::Arena, pkg_al : str) -> str {
  blk := manifest_list_field(a, pkg_al, "libs")
  base := blk.ptr
  mut out := rt::strbuf(a, blk.len + 32)
  mut i : usize = 0
  while i < blk.len {
    c := bytes(blk)[i]
    if c == 35 {
      i = manifest_skip_trivia(blk, i, blk.len)
    } else if c == 34 {
      i = manifest_skip_string(blk, i, blk.len)
    } else if amb_idc(c) {
      s := i
      e := manifest_ident_end(blk, i, blk.len)
      word := str_at(base + s, e - s)
      q := manifest_skip_trivia(blk, e, blk.len)
      if word == "Lib" and q < blk.len and bytes(blk)[q] == 40 {
        ce := manifest_call_end(blk, q, blk.len)
        rec := str_at(base + s, ce - s)
        lwi := mf_find_word(rec, 0, "link")
        if lwi >= 0 and mf_token(rec, usize(lwi), 4) == "LinkMode.dynamic" {
          nwi := mf_find_word(rec, 0, "name")
          if nwi >= 0 {
            nm := mf_quoted(rec, usize(nwi), 4)
            if nm.len > 0 {
              rt::push_str(out, nm)
              rt::push_byte(out, 10)
            }
          }
        }
        i = ce
      } else {
        i = e
      }
    } else {
      i += 1
    }
  }
  return sort_path_lines(a, str_at(out.data, out.len))
}

## Resolve the selector before any source parsing. An unknown target is a located Config error, never a
## silent fallback to the first record. Unnamed targets retain the stable `default` artifact component.
manifest_target_selection_resolve := fn(in out a : rt::Arena, pkg_al : str) -> usize {
  CLI_SELECTED_TARGET_P = 0
  CLI_SELECTED_TARGET_N = 0
  blk := manifest_list_field(a, pkg_al, "targets")
  if CLI_TARGET_SELECT_COUNT != 0 {
    wanted := str_at(CLI_TARGET_SELECT_P, CLI_TARGET_SELECT_N)
    CLI_SELECTED_TARGET_P = CLI_TARGET_SELECT_P
    CLI_SELECTED_TARGET_N = CLI_TARGET_SELECT_N
    rec := manifest_target_record(a, pkg_al)
    if rec.len == 0 {
      manifest_located_error(a, "config: --target names no Target in the manifest", pkg_al, "targets")
      return 43
    }
    ## `manifest_target_record` returns the first record when the selected name is empty only. An
    ## explicit selector is non-empty, so a returned record is a proof that the exact name matched.
    nwi := mf_find_word(rec, 0, "name")
    if nwi < 0 or mf_quoted(rec, usize(nwi), 4) != wanted {
      manifest_located_error(a, "config: --target names no Target in the manifest", pkg_al, "targets")
      return 43
    }
    return 0
  }
  ## No explicit selector: preserve the existing first-target default, but remember its name so every
  ## later field scanner (kind/code-size/output/entry/artifact directory) reads the same record.
  mut i : usize = 0
  while i + 7 <= blk.len {
    if bytes(blk)[i] == 84 and bytes(blk)[i + 1] == 97 and bytes(blk)[i + 2] == 114 and bytes(blk)[i + 3] == 103 and bytes(blk)[i + 4] == 101 and bytes(blk)[i + 5] == 116 and bytes(blk)[i + 6] == 40 {
      mut e := i + 7
      mut depth := 1
      mut in_str := false
      while e < blk.len and depth > 0 {
        c := bytes(blk)[e]
        if c == 34 {
          mut esc := false
          if e > 0 and bytes(blk)[e - 1] == 92 { esc = true }
          if not esc { in_str = not in_str }
        } else if not in_str {
          if c == 40 { depth += 1 }
          if c == 41 { depth -= 1 }
        }
        e += 1
      }
      rec := str_at(unchecked bitcast(usize, blk.ptr) + i, e - i)
      nwi := mf_find_word(rec, 0, "name")
      if nwi >= 0 {
        nm := mf_quoted(rec, usize(nwi), 4)
        CLI_SELECTED_TARGET_P = unchecked bitcast(usize, nm.ptr)
        CLI_SELECTED_TARGET_N = nm.len
      }
      return 0
    }
    i += 1
  }
  0
}

## The selected Target.kind token (`executable`, `object`, `static_lib`, …). The manifest parser already
## validates the enum through the Package schema; this CLI scan only publishes the selected artifact shape
## to the build dispatcher. Missing kind keeps the spec's executable default.
manifest_target_kind := fn(in out a : rt::Arena, pkg_al : str) -> str {
  rec := manifest_target_record(a, pkg_al)
  wi := mf_find_word(rec, 0, "kind")
  if wi < 0 { return "executable" }
  tok := mf_token(rec, usize(wi), 4)
  if tok == "Kind.executable" { return "executable" }
  if tok == "Kind.object" { return "object" }
  if tok == "Kind.static_lib" { return "static_lib" }
  if tok == "Kind.shared_lib" { return "shared_lib" }
  if tok == "Kind.source" { return "source" }
  return "invalid"
}

## Tooling §2.7 — the scalar code carried across the CLI/driver boundary for the selected artifact
## kind. Keep this mapping beside `manifest_target_kind`: the string is the CLI's config spelling,
## while the lower's comptime fact is deliberately a closed integer set. Unknown input remains code 5
## here and is rejected by `manifest_kind_reject` before any lowering; 0 is the executable default.
manifest_target_kind_code := fn(kind : str) -> usize {
  if kind == "executable" { return 0 }
  if kind == "object" { return 1 }
  if kind == "static_lib" { return 2 }
  if kind == "source" { return 3 }
  if kind == "shared_lib" { return 4 }
  return 5
}

## Tooling §2.7 / Manifest §3.2 — publish the selected x86 code-encoding mode. The manifest
## parser supplies the Target field; this narrow CLI scan carries only its closed enum scalar across
## the existing package boundary. x86_64's omitted/default value is CodeSize.b64.
manifest_target_code_size := fn(in out a : rt::Arena, pkg_al : str) -> usize {
  rec := manifest_target_record(a, pkg_al)
  wi := mf_find_word(rec, 0, "code_size")
  if wi < 0 { return 2 }
  tok := mf_token(rec, usize(wi), 9)
  if tok == "CodeSize.b16" { return 0 }
  if tok == "CodeSize.b32" { return 1 }
  if tok == "CodeSize.b64" { return 2 }
  return 3
}

manifest_code_size_reject := fn(in out a : rt::Arena, pkg_al : str, code_size : usize) -> usize {
  if code_size < 3 { return 0 }
  manifest_located_error(a, "config: Target.code_size is invalid or unsupported", pkg_al, "code_size")
  return 1
}

## Print a manifest-configuration diagnostic LOCATED at byte `off` (Tooling §2.2/§5):
## `<msg> at line <n> in <manifest>`, on stderr. Structural validation uses the byte offset so a
## repeated field, a comment and a string cannot move the diagnostic to an unrelated line.
manifest_located_error_at := fn(in out a : rt::Arena, msg : str, pkg_al : str, off : usize) {
  mc := cstr(a, pkg_al)
  mtext := read_proc(a, mc, 262144)
  mut line := 1
  mut i : usize = 0
  while i < off and i < mtext.len { if bytes(mtext)[i] == 10 { line = line + 1 } ; i = i + 1 }
  mut db := rt::strbuf(a, msg.len + pkg_al.len + 64)
  k0 := rt::push_str(db, msg)
  k1 := rt::push_str(db, " at line ")
  k2 := rt::push_int(db, i64(line))
  k3 := rt::push_str(db, " in ")
  k4 := rt::push_str(db, pkg_al)
  k5 := rt::push_byte(db, 10)
  w := rt::sys_write(1, 2, unchecked bitcast(usize, db.data), db.len)
}

## Print a manifest-configuration diagnostic located at the first structurally recognized `field`.
## Legacy callers use this form for scanners whose data is already bounded to one manifest record.
manifest_located_error := fn(in out a : rt::Arena, msg : str, pkg_al : str, anchor : str) {
  mc := cstr(a, pkg_al)
  mtext := read_proc(a, mc, 262144)
  mut off := 0
  fi := mf_find_word(mtext, 0, anchor)
  if fi >= 0 { off = usize(fi) }
  manifest_located_error_at(a, msg, pkg_al, off)
}

## TOOL-16 — vendoring is post-v1. Keep this check at the manifest configuration boundary: an
## unknown Package or Dependency field must not be silently ignored and must not reach source
## parsing/linking. The structural implementation is defined with the manifest lexer above.

## TOOL-11 — Target.output is an artifact FILE NAME, not a path. An omitted field keeps the
## deterministic default; an explicit empty value or path separator is a Config error before source
## compilation. NUL cannot occur in an Alatyr source literal.
manifest_output_reject := fn(in out a : rt::Arena, pkg_al : str) {
  ## Selection has already published the exact Target record; validate that record, not the first
  ## `output` anywhere in a multi-target manifest. An invalid unselected target must not poison the
  ## selected invocation, while the selected target must never inherit a safe field from a sibling.
  rec := manifest_target_record(a, pkg_al)
  wi := mf_find_word(rec, 0, "output")
  if wi < 0 { return }
  value := mf_quoted(rec, usize(wi), 6)
  mut bad := value.len == 0
  mut i : usize = 0
  while i < value.len {
    if bytes(value)[i] == 47 or bytes(value)[i] == 92 { bad = true }
    i += 1
  }
  ## Manifest §3.2: `Kind.source` has no artifact, so there is nothing for an `output` to name.
  if manifest_target_kind(a, pkg_al) == "source" {
    MANIFEST_CONFIG_BAD = true
    manifest_located_error(a, "config: Target.output names no artifact: Target.kind = Kind.source has none", pkg_al, "output")
    return
  }
  if bad {
    MANIFEST_CONFIG_BAD = true
    manifest_located_error(a, "config: Target.output must be a non-empty file name without path separators", pkg_al, "output")
  }
}

## TOOL-13 / Manifest §3.8 — validate only EXPLICIT project directories. The manifest parser's
## string extraction is deliberately reused here: this is the CLI configuration boundary, before
## source discovery can interpret a path. Paths are folded lexically (never realpath'd), so aliases
## such as `src/..` and `target/../target` are compared by their normalized package-relative form.
mf_path_has_escape := fn(v : str) -> bool {
  if v.len > 0 { if bytes(v)[0] == 47 { return true } }   ## an absolute POSIX path
  mut depth := 0
  mut i : usize = 0
  mut base := unchecked bitcast(usize, v.ptr)
  while i <= v.len {
    s := i
    while i < v.len and bytes(v)[i] != 47 { i += 1 }
    if i > s {
      seg := str_at(base + s, i - s)
      if seg == ".." {
        if depth == 0 { return true }
        depth -= 1
      } else if seg != "." {
        depth += 1
      }
    }
    i += 1
  }
  return false
}

## Whether normalized relative directory `parent` contains normalized relative directory `child`.
## Equality counts as containment: a source tree may not be the target tree itself.
mf_path_contains := fn(parent : str, child : str) -> bool {
  if parent == "." { return true }
  if parent == child { return true }
  if child.len <= parent.len { return false }
  mut i : usize = 0
  while i < parent.len {
    if bytes(parent)[i] != bytes(child)[i] { return false }
    i += 1
  }
  return bytes(child)[parent.len] == 47
}

manifest_path_reject := fn(in out a : rt::Arena, pkg_al : str) {
  mc := cstr(a, pkg_al)
  mtext := read_proc(a, mc, 262144)
  swi := mf_find_word(mtext, 0, "source_dir")
  twi := mf_find_word(mtext, 0, "target_dir")
  mut source_explicit := swi >= 0
  mut target_explicit := twi >= 0
  mut source_norm := "src"
  mut target_norm := "target"
  mut source_valid := true
  mut target_valid := true
  if source_explicit {
    sv := mf_quoted(mtext, usize(swi), 10)
    if mf_path_has_escape(sv) {
      source_valid = false
      MANIFEST_CONFIG_BAD = true
      manifest_located_error(a, "config: Package.source_dir must be relative and remain inside package root", pkg_al, "source_dir")
    } else {
      source_norm = normalize_path(a, sv)
    }
  }
  if target_explicit {
    tv := mf_quoted(mtext, usize(twi), 10)
    if mf_path_has_escape(tv) {
      target_valid = false
      MANIFEST_CONFIG_BAD = true
      manifest_located_error(a, "config: Package.target_dir must be relative and remain inside package root", pkg_al, "target_dir")
    } else {
      target_norm = normalize_path(a, tv)
    }
  }
  ## The effective source_dir is `src` when omitted. Apply containment to that effective value too:
  ## a target nested below the default source tree is just as invalid as one nested below an explicit
  ## source_dir. An explicit `.` normalizes to the package root and remains a located rejection.
  if source_valid {
    if source_norm == "." {
      MANIFEST_CONFIG_BAD = true
      manifest_located_error(a, "config: Package.source_dir must not contain the manifest file or package root", pkg_al, "source_dir")
    } else if target_valid and mf_path_contains(source_norm, target_norm) {
      MANIFEST_CONFIG_BAD = true
      if source_explicit {
        manifest_located_error(a, "config: Package.source_dir must not contain target_dir", pkg_al, "source_dir")
      } else if target_explicit {
        ## The effective default source_dir is not written in the manifest. Anchor this relation
        ## diagnostic on the written target_dir instead of inventing a span at line 1.
        manifest_located_error(a, "config: Package.target_dir must not be inside source_dir", pkg_al, "target_dir")
      } else {
        manifest_located_error(a, "config: Package.source_dir must not contain target_dir", pkg_al, "source_dir")
      }
    }
  }
}

## Tooling §2.2 / §5 — the selected target's `kind` decides what a command may produce: `run` (2) cannot
## execute a shared object, and `source` has no artifact to `build` (6) or `run`, so both point at `check`,
## whose caller skips this for it. `test` (5) builds an executable of its own whatever the package's kind
## (§4.1; TOOL-7).
manifest_kind_reject := fn(in out a : rt::Arena, pkg_al : str, kind : str, mode : usize) -> usize {
  if kind == "invalid" {
    manifest_located_error(a, "config: the target's kind is invalid or unsupported", pkg_al, "kind")
    return 40
  }
  if kind == "shared_lib" and mode == 2 {
    manifest_located_error(a, "config: Target.kind = Kind.shared_lib can only be built as a library", pkg_al, "kind")
    return 41
  }
  if kind == "source" and mode != 5 {
    manifest_located_error(a, "config: Target.kind = Kind.source has no artifact to build or run; use `alatyr check`", pkg_al, "kind")
    return 40
  }
  return 0
}

## Tooling §2.7 — map the selected Target.arch to the small backend selector carried by the driver.
## Unsupported architectures fail at the configuration boundary; they must not fall through to the host
## assembler or silently run an artifact for a different machine. The non-x86 selector is currently
## consumed only by the cross-target `test` path; build/run/dump/check reject it until their own
## target-specific link/execute contract is implemented.
manifest_target_backend := fn(in out a : rt::Arena, pkg_al : str) -> usize {
  manifest_target_model(a, pkg_al)
  if CLI_TARGET_ARCH == 0 { return 0 }
  if CLI_TARGET_ARCH == 2 { return 1 }
  if CLI_TARGET_ARCH == 5 { return 2 }
  return 3
}

manifest_target_arch_reject := fn(in out a : rt::Arena, pkg_al : str, backend : usize) -> usize {
  if backend < 3 { return 0 }
  rec := manifest_target_record(a, pkg_al)
  mut anchor := "arch"
  mut msg := "config: Target.arch is unsupported by this compiler"
  if manifest_target_field_value(rec, "machine") {
    anchor = "machine"
    msg = "config: Target.machine architecture is unsupported by this compiler"
  }
  manifest_located_error(a, msg, pkg_al, anchor)
  return 44
}

manifest_target_command_reject := fn(in out a : rt::Arena, pkg_al : str, backend : usize, mode : usize) -> usize {
  manifest_target_model(a, pkg_al)
  kind := manifest_target_kind(a, pkg_al)
  if kind == "shared_lib" and CLI_TARGET_OS == 5 {
    manifest_located_error(a, "config: Target.kind = Kind.shared_lib is incompatible with Os.none", pkg_al, "kind")
    return 45
  }
  if kind == "shared_lib" and CLI_TARGET_CONTAINER == 3 {
    manifest_located_error(a, "config: Target.kind = Kind.shared_lib is incompatible with Container.com", pkg_al, "kind")
    return 45
  }
  if mode == 3 { return 0 }
  ## #2206 — `aarch64-ir` writes the program of a `Machine.Macos` that starts at its own entry.
  if CLI_A64_IR and CLI_TARGET_OS == 3 and CLI_TARGET_STARTUP == 0 { return 0 }
  if CLI_TARGET_OS != 0 {
    manifest_located_error(a, "config: the selected Machine has no linker/ABI implementation in this command", pkg_al, "machine")
    return 45
  }
  if backend == 0 or mode == 5 { return 0 }
  manifest_located_error(a, "config: non-x86 targets are supported only by `test`", pkg_al, "arch")
  return 45
}

## The `flags = [ … ]` inner text of the Profile whose `name = "<sel>"` within the `profiles` list,
## or "" when no such profile / no flags. From the `name = "<sel>"` occurrence, scan forward to the
## real `flags = [` (a LEFT-boundary `flags` — `as_flags`/`linker_flags` are skipped by `mf_find_word`)
## and capture to the matching `]`. The `flags` values are the per-profile FlagSet overrides (§2.6).
manifest_profile_flags_block := fn(in out a : rt::Arena, plist : str, sel : str) -> str {
  pbase := plist.ptr
  mut i := 0
  mut done := false
  while not done {
    ni := mf_find_word(plist, i, "name")
    if ni < 0 { done = true }
    else {
      nus := usize(ni)
      nm := mf_quoted(plist, nus, 4)
      if nm == sel {
        fi := mf_find_word(plist, nus + 4, "flags")
        if fi >= 0 {
          mut q := usize(fi) + 5
          while q < plist.len and bytes(plist)[q] != 91 { q = q + 1 }   ## '['
          if q < plist.len {
            mut e := q + 1
            mut depth := 1
            mut in_str := false
            while e < plist.len and depth > 0 {
              c := bytes(plist)[e]
              if c == 34 {
                mut esc := false
                if e > 0 { if bytes(plist)[e - 1] == 92 { esc = true } }
                if not esc { in_str = not in_str }
              }
              else if not in_str {
                if c == 91 { depth = depth + 1 }
                else if c == 93 { depth = depth - 1 }
              }
              if depth > 0 { e = e + 1 }
            }
            return str_at(pbase + q + 1, e - (q + 1))
          }
        }
        done = true
      } else {
        i = nus + 4
      }
    }
  }
  return ""
}

## The VALUE override for a declared `profile_flags` flag within a Profile's `flags` block — the
## `FlagSet(name = "<flag_name>", value = <token>)` whose name matches; "" when the profile does not
## override that flag (the declared default then applies, §2.6).
profile_flag_override := fn(in out a : rt::Arena, fblk : str, flag_name : str) -> str {
  mut i := 0
  mut done := false
  while not done {
    ni := mf_find_word(fblk, i, "name")
    if ni < 0 { done = true }
    else {
      nus := usize(ni)
      nm := mf_quoted(fblk, nus, 4)
      if nm == flag_name {
        vi := mf_find_word(fblk, nus + 4, "value")
        if vi >= 0 { return mf_token(fblk, usize(vi), 5) }
        done = true
      } else {
        i = nus + 4
      }
    }
  }
  return ""
}

pub mf_is_int_type := fn(t : str) -> bool {
  return t == "u8" or t == "u16" or t == "u32" or t == "u64" or t == "usize" or t == "i8" or t == "i16" or t == "i32" or t == "i64" or t == "isize"
}

mf_is_digits := fn(v : str) -> bool {
  if v.len == 0 { return false }
  mut i : usize = 0
  while i < v.len { c := bytes(v)[i] ; if c < 48 or c > 57 { return false } ; i += 1 }
  return true
}

mf_is_digits_from := fn(v : str, from : usize) -> bool {
  if from >= v.len { return false }
  mut i := from
  while i < v.len { c := bytes(v)[i] ; if c < 48 or c > 57 { return false } ; i += 1 }
  return true
}

mf_is_signed_int_type := fn(t : str) -> bool {
  return t == "i8" or t == "i16" or t == "i32" or t == "i64" or t == "isize"
}

mf_int_value_matches_type := fn(t : str, v : str) -> bool {
  if v.len == 0 { return false }
  if bytes(v)[0] == 45 {   ## '-'
    if not mf_is_signed_int_type(t) { return false }
    if v.len == 1 { return false }
    return mf_is_digits_from(v, 1)
  }
  return mf_is_digits(v)
}

mf_has_dot := fn(v : str) -> bool {
  mut i : usize = 0
  while i < v.len { if bytes(v)[i] == 46 { return true } ; i += 1 }
  return false
}

mut PROFILE_CONFIG_BAD := false
## Report a malformed profile declaration/override as a located manifest diagnostic. The profile scanner
## intentionally remains a small byte parser, so `field` is the nearest stable manifest anchor
## (`profile_flags` or `profiles`); this gives users a file-relative line instead of the old unlocated
## stderr string while keeping the existing fail-loud status and message text.
mf_config_error := fn(in out a : rt::Arena, msg : str, pkg_al : str, field : str) {
  PROFILE_CONFIG_BAD = true
  mc := cstr(a, pkg_al)
  mtext := read_proc(a, mc, 262144)
  mut off : usize = 0
  if field.len != 0 {
    fi := mf_find_word(mtext, 0, field)
    if fi >= 0 { off = usize(fi) }
  }
  mut line := 1
  mut i : usize = 0
  while i < off and i < mtext.len { if bytes(mtext)[i] == 10 { line = line + 1 } ; i = i + 1 }
  mut db := rt::strbuf(a, msg.len + pkg_al.len + 48)
  k0 := rt::push_str(db, msg)
  k1 := rt::push_str(db, " at line ")
  k2 := rt::push_int(db, i64(line))
  k3 := rt::push_str(db, " in ")
  k4 := rt::push_str(db, pkg_al)
  k5 := rt::push_byte(db, 10)
  w := rt::sys_write(1, 2, unchecked bitcast(usize, db.data), db.len)
}

mf_value_matches_type := fn(t : str, v : str) -> bool {
  if t == "bool" { return v == "true" or v == "false" }
  if t == "str" { return true }
  if mf_is_int_type(t) { return mf_int_value_matches_type(t, v) }
  return mf_has_dot(v)
}

mf_declared_flag := fn(blk : str, flag_name : str) -> bool {
  mut i := 0
  mut done := false
  while not done {
    ni := mf_find_word(blk, i, "name")
    if ni < 0 { done = true }
    else {
      nus := usize(ni)
      if mf_quoted(blk, nus, 4) == flag_name { return true }
      i = nus + 4
    }
  }
  return false
}

mf_reject_bad_overrides := fn(in out a : rt::Arena, blk : str, fblk : str, pkg_al : str) {
  mut i := 0
  mut done := false
  while not done {
    ni := mf_find_word(fblk, i, "name")
    if ni < 0 { done = true }
    else {
      nus := usize(ni)
      nm := mf_quoted(fblk, nus, 4)
      if not mf_declared_flag(blk, nm) { mf_config_error(a, "config: profile flag override names an undeclared profile_flags entry", pkg_al, "profiles") }
      i = nus + 4
    }
  }
}

## The package's `profile_flags` DECLARATIONS (Manifest appendix §3.6 / Tooling §2.6) as a `name=value\n`
## blob — each `FlagDecl(name = "…", type = …, default = <token>)` yields its name + the value RESOLVED
## for the SELECTED profile `sel`: the per-profile override from `profiles.<sel>.flags` if present, else
## the declared default. Empty when no `profile_flags` are declared → `set_build_flags` gets an empty
## blob → the `build.*` path is dormant. The scan pairs each `name` with the NEXT `default` (their
## canonical order within a FlagDecl); `sel` is the CLI-selected / default profile (Tooling §4).
manifest_profile_flags := fn(in out a : rt::Arena, pkg_al : str, sel : str) -> str {
  blk := manifest_list_field(a, pkg_al, "profile_flags")
  plist := manifest_list_field(a, pkg_al, "profiles")
  fblk := manifest_profile_flags_block(a, plist, sel)
  mf_reject_bad_overrides(a, blk, fblk, pkg_al)
  mut out := rt::strbuf(a, blk.len + 64)
  mut done := false
  mut i := 0
  while not done {
    ni := mf_find_word(blk, i, "name")
    if ni < 0 { done = true }
    else {
      nus := usize(ni)
      nm := mf_quoted(blk, nus, 4)
      di := mf_find_word(blk, nus + 4, "default")
      if di < 0 { done = true }
      else {
        dus := usize(di)
        ti := mf_find_word(blk, nus + 4, "type")
        if ti < 0 { mf_config_error(a, "config: profile flag declaration missing type", pkg_al, "profile_flags") }
        typ := mf_token(blk, usize(ti), 4)
        mut dv : str = mf_token(blk, dus, 7)
        if not mf_value_matches_type(typ, dv) { mf_config_error(a, "config: profile flag default does not match declared type", pkg_al, "profile_flags") }
        ## a per-profile override (FlagSet) wins over the declared default for the selected profile.
        ov := profile_flag_override(a, fblk, nm)
        if ov.len != 0 {
          if not mf_value_matches_type(typ, ov) { mf_config_error(a, "config: profile flag override does not match declared type", pkg_al, "profiles") }
          dv = ov
        }
        ks := rt::push_str(out, nm)
        ke := rt::push_byte(out, 61)   ## '='
        kv := rt::push_str(out, dv)
        kn := rt::push_byte(out, 10)   ## newline
        i = dus + 7
      }
    }
  }
  return str_at(out.data, out.len)
}

## The SELECTED build profile (Tooling §2.6/§4), resolved from the CLI first: `--release` =
## `--profile release`; else `--profile <name>`; else the manifest's `default_profile`; else `debug`.
## Scanned over the compiler-argument portion (the `run` caller bounds it at `--`; a `--profile`
## consumes the next compiler argument as its name).
cli_profile := fn(in out a : rt::Arena, cmd : str, n : usize, emp : str) -> str {
  mut k : usize = 2
  while k < n {
    ak := arg_at(cmd, k)
    if ak == "--release" { return "release" }
    if ak == "--profile" and k + 1 < n { return arg_at(cmd, k + 1) }
    if ak == "--target-dir" or ak == "--target" or ak == "-o" { if k + 1 < n { k += 2 } else { k += 1 } } else { k += 1 }
  }
  dp := manifest_field(a, emp, "default_profile")
  if dp.len != 0 { return dp }
  return "debug"
}

## Is ANY library `LinkMode.dynamic` (MOD-9)? Then the whole binary is dynamic (hermetic-static is the
## default; any dynamic lib forfeits hermeticity). Detected by the presence of the literal `dynamic`
## inside the `libs = [ … ]` block — the only place it can occur (a `Lib`'s `link` field value).
manifest_any_dynamic := fn(in out a : rt::Arena, pkg_al : str) -> bool {
  blk := manifest_list_field(a, pkg_al, "libs")
  return str_contains(blk, "dynamic")
}

## The package's `source_dir` (Manifest appendix §3; Modules §1 — modules live by path under it), or
## `"src"` when absent (Tooling §2.6's package-local default). Modules are discovered there.
manifest_source_dir := fn(in out a : rt::Arena, pkg_al : str) -> str {
  v := manifest_field(a, pkg_al, "source_dir")
  if v.len == 0 { return "src" }
  return v
}

## The package's `target_dir` (where build artifacts go — the spec Paths config, Tooling §2.6),
## or "target" when absent (the implementation-chosen default, Rust-style).
manifest_target_dir := fn(in out a : rt::Arena, pkg_al : str) -> str {
  v := manifest_field(a, pkg_al, "target_dir")
  if v.len == 0 { return "target" }
  return v
}

## Whether the selected manifest actually contains a Package value. Zero-Package manifests use the
## synthesized package's root-file stem for the artifact, but keep the normal target_dir unchanged.
manifest_has_package := fn(in out a : rt::Arena, pkg_al : str) -> bool {
  mc := cstr(a, pkg_al)
  mt := read_proc(a, mc, 262144)
  return manifest_package_bounds(mt)
}

## The source binding immediately before the manifest's Package constructor is the artifact base when
## Target.output is omitted (TOOL-11).
manifest_package_binding := fn(in out a : rt::Arena, pkg_al : str) -> str {
  mc := cstr(a, pkg_al)
  mtext := read_proc(a, mc, 262144)
  base := mtext.ptr
  ## The last identifier read, and whether a `:=` followed it; comments may stand between the tokens.
  mut name_s : usize = 0
  mut name_n : usize = 0
  mut bound := false
  mut i : usize = 0
  while i < mtext.len {
    c := bytes(mtext)[i]
    if c == 35 {
      i = manifest_skip_trivia(mtext, i, mtext.len)
    } else if manifest_space(c) {
      i += 1
    } else if amb_idc(c) {
      s := i
      e := manifest_ident_end(mtext, i, mtext.len)
      word := str_at(base + s, e - s)
      q := manifest_skip_trivia(mtext, e, mtext.len)
      if bound and word == "Package" and q < mtext.len and bytes(mtext)[q] == 40 {
        return str_at(base + name_s, name_n)
      }
      name_s = s
      name_n = e - s
      bound = false
      i = e
    } else if c == 58 and name_n != 0 and i + 1 < mtext.len and bytes(mtext)[i + 1] == 61 {
      bound = true
      i += 2
    } else {
      name_n = 0
      bound = false
      if c == 34 { i = manifest_skip_string(mtext, i, mtext.len) } else { i += 1 }
    }
  }
  str_at(base, 0)
}

manifest_plan_explicit_output := fn(in out a : rt::Arena, pkg_al : str) -> str {
  rec := manifest_target_record(a, pkg_al)
  wi := mf_find_word(rec, 0, "output")
  if wi < 0 { return "" }
  return mf_quoted(rec, usize(wi), 6)
}

## The base of an omitted `output` (TOOL-11): the Package binding's name, or the root file's stem when the
## root module holds no Package value.
manifest_artifact_base := fn(in out a : rt::Arena, pkg_al : str) -> str {
  binding := manifest_package_binding(a, pkg_al)
  if binding.len != 0 { return binding }
  file_stem(pkg_al)
}

## The v1 artifact filename derived from the manifest binding, Target.kind and the selected container.
## Explicit output is already validated by manifest_output_reject and is therefore returned verbatim.
manifest_plan_artifact_name := fn(in out a : rt::Arena, pkg_al : str) -> str {
  explicit := manifest_plan_explicit_output(a, pkg_al)
  if explicit.len > 0 { return explicit }
  kind := manifest_target_kind(a, pkg_al)
  if kind == "source" { return "" }
  base := manifest_artifact_base(a, pkg_al)
  container := manifest_target_projection(a, pkg_al, "container")
  if kind == "executable" {
    if container == "pe" { return cat2(a, base, ".exe") }
    if container == "com" { return cat2(a, base, ".com") }
    return base
  }
  if kind == "static_lib" {
    if container == "pe" { return cat2(a, base, ".lib") }
    pref := cat2(a, "lib", base)
    return cat2(a, pref, ".a")
  }
  if kind == "shared_lib" {
    if container == "pe" { return cat2(a, base, ".dll") }
    if container == "macho" { pref0 := cat2(a, "lib", base) ; return cat2(a, pref0, ".dylib") }
    pref1 := cat2(a, "lib", base)
    return cat2(a, pref1, ".so")
  }
  if kind == "object" {
    if container == "pe" { return cat2(a, base, ".obj") }
    return cat2(a, base, ".o")
  }
  base
}

## The test artifact's name: `<base>.test`. It is an executable of its own whatever the package's `kind`
## (Tooling §4.1; TOOL-7), so it takes the base without the kind's affix; a stated `output` is its base.
manifest_test_artifact_name := fn(in out a : rt::Arena, pkg_al : str) -> str {
  explicit := manifest_plan_explicit_output(a, pkg_al)
  if explicit.len > 0 { return cat2(a, explicit, ".test") }
  base := manifest_artifact_base(a, pkg_al)
  cat2(a, base, ".test")
}

## TOOL-13 / Manifest §4 — count the manifest's target records. The layout is a property of the
## manifest, not of the selected invocation, so the count is deliberately read from the targets list
## before choosing the output directory. This scanner is only a path fact; target semantics remain in
## the manifest checker and the future TOOL-18 target resolver.
manifest_target_count := fn(in out a : rt::Arena, pkg_al : str) -> usize {
  blk := manifest_list_field(a, pkg_al, "targets")
  mut n : usize = 0
  mut i : usize = 0
  while i + 7 <= blk.len {
    if bytes(blk)[i] == 84 and bytes(blk)[i + 1] == 97 and bytes(blk)[i + 2] == 114
       and bytes(blk)[i + 3] == 103 and bytes(blk)[i + 4] == 101 and bytes(blk)[i + 5] == 116
       and bytes(blk)[i + 6] == 40 { n += 1 ; i += 7 }
    else { i += 1 }
  }
  if n == 0 { return 1 }
  n
}

## Return the manifest Target.name values in declaration order, one per line. `--target all` uses
## this small data-only view to dispatch the existing named-target path; the manifest checker remains
## authoritative for the full Target schema and for the multi-target name requirements.
manifest_target_names := fn(in out a : rt::Arena, pkg_al : str) -> str {
  blk := manifest_list_field(a, pkg_al, "targets")
  bb := blk.ptr
  mut out := rt::strbuf(a, blk.len + 64)
  mut i : usize = 0
  while i + 7 <= blk.len {
    mut is_target := true
    if bytes(blk)[i] != 84 { is_target = false }
    if bytes(blk)[i + 1] != 97 { is_target = false }
    if bytes(blk)[i + 2] != 114 { is_target = false }
    if bytes(blk)[i + 3] != 103 { is_target = false }
    if bytes(blk)[i + 4] != 101 { is_target = false }
    if bytes(blk)[i + 5] != 116 { is_target = false }
    if bytes(blk)[i + 6] != 40 { is_target = false }
    if is_target {
      mut e := i + 7
      mut depth := 1
      mut in_str := false
      while e < blk.len and depth > 0 {
        c := bytes(blk)[e]
        if c == 34 {
          mut esc := false
          if e > 0 and bytes(blk)[e - 1] == 92 { esc = true }
          if not esc { in_str = not in_str }
        } else if not in_str {
          if c == 40 { depth += 1 }
          if c == 41 { depth -= 1 }
        }
        e += 1
      }
      rec := str_at(bb + i, e - i)
      nwi := mf_find_word(rec, 0, "name")
      if nwi >= 0 {
        nm := mf_quoted(rec, usize(nwi), 4)
        k0 := rt::push_str(out, nm)
        k1 := rt::push_byte(out, 10)
      }
      i = e
    } else {
      i += 1
    }
  }
  str_at(out.data, out.len)
}

## The default target is the first manifest Target. TOOL-13 only needs its name to keep the
## multi-target directory stable; selecting a different target remains a later resolver increment.
manifest_default_target_name := fn(in out a : rt::Arena, pkg_al : str) -> str {
  rec := manifest_target_record(a, pkg_al)
  wi := mf_find_word(rec, 0, "name")
  if wi >= 0 { return mf_quoted(rec, usize(wi), 4) }
  return "default"
}

## Resolve and create the package artifact directory, then return the deterministic artifact path.
## `name` is `manifest_plan_artifact_name`'s, or `manifest_test_artifact_name`'s for the test artifact;
## both retain the same `.s`/`.o` (and, when split emission is enabled, manifest/interface) convention.
## This is intentionally shared by `run`, `test` and manifest-driven `build`, so all package commands
## agree on the TOOL-10 location contract.
manifest_target_artifact := fn(in out a : rt::Arena, pkg_al : str, name : str, profile : str) -> str {
  mut tdir := manifest_target_dir(a, pkg_al)
  if CLI_TARGET_DIR_COUNT == 1 { tdir = str_at(CLI_TARGET_DIR_P, CLI_TARGET_DIR_N) }
  pdir := dir_of(pkg_al)
  mut tpath := tdir
  if CLI_TARGET_DIR_COUNT != 1 and pdir.len != 0 {
    d1 := cat2(a, pdir, "/")
    tpath = cat2(a, d1, tdir)
  }
  ## Create the manifest/CLI-selected base before adding the multi-target component. mkdir(2) is not
  ## recursive; without this step `target/<target-name>` fails when target_dir is cold.
  base_c := cstr(a, tpath)
  base_mkdir := rt::sys_mkdir(83, base_c, 493)
  if manifest_target_count(a, pkg_al) > 1 {
    tname := manifest_default_target_name(a, pkg_al)
    t0 := cat2(a, tpath, "/")
    tpath = cat2(a, t0, tname)
  }
  tdir_c := cstr(a, tpath)
  mkdir_rc := rt::sys_mkdir(83, tdir_c, 493)
  prof0 := cat2(a, tpath, "/")
  profpath := cat2(a, prof0, profile)
  prof_c := cstr(a, profpath)
  mkdir_prof := rt::sys_mkdir(83, prof_c, 493)
  slash := cat2(a, profpath, "/")
  cat2(a, slash, name)
}

## The selected target's `entry` symbol (Manifest appendix §3.1) — the linker symbol
## selected with `ld -e <entry>` for a manifest build; default `_start` when absent (the conventional
## ELF entry, and the byte-identical self-build compatibility path).
manifest_entry := fn(in out a : rt::Arena, pkg_al : str) -> str {
  rec := manifest_target_record(a, pkg_al)
  wi := mf_find_word(rec, 0, "entry")
  if wi < 0 { return "_start" }
  v := mf_quoted(rec, usize(wi), 5)
  if v.len == 0 { return "_start" }
  return v
}

## The directory holding a package's MODULES: `<pkgdir>/<source_dir>` (normalized). The effective
## default is `<pkgdir>/src`; an explicit `.` is rejected by manifest_path_reject before discovery.
pkg_src_dir := fn(in out a : rt::Arena, pkg_al : str, pkgdir : str) -> str {
  srcsub := manifest_source_dir(a, pkg_al)
  if srcsub == "." {
    ## A legacy/explicit package-root source is rejected before this path is used. Keep the branch
    ## defensive for callers that publish a root source without the validation phase.
    if pkgdir.len == 0 { return "." }
    return pkgdir
  }
  ## a bare manifest path (`package.al`, no directory) has an empty `pkgdir` — the source dir is
  ## then just `<source_dir>` relative to the cwd; joining "" + "/" + src would wrongly make it
  ## ABSOLUTE (`/src`).
  if pkgdir.len == 0 { return srcsub }
  d1 := cat2(a, pkgdir, "/")
  raw := cat2(a, d1, srcsub)
  return normalize_path(a, raw)
}

## A module-backed Package must have at least one root source module. Do this after manifest path
## validation but before any target artifact is created: falling back to compiling `package.al` when
## the configured source tree is empty turns a configuration mistake into an `ld` failure about a
## synthetic entry symbol. Keep the supported single-file Package form valid when its root `main` is
## in package.al; it has no module directory to validate.
manifest_source_empty_reject := fn(in out a : rt::Arena, pkg_al : str) -> usize {
  if manifest_has_package(a, pkg_al) == false { return 0 }
  ## An omitted source_dir is the supported single-file Package form: package.al itself is the root
  ## program. Only an explicitly configured source_dir owns this empty-directory contract.
  mc := cstr(a, pkg_al)
  mtext := read_proc(a, mc, 262144)
  if mf_find_word(mtext, 0, "source_dir") < 0 { return 0 }
  rootdir0 := dir_of(pkg_al)
  rootdir := normalize_path(a, rootdir0)
  srcdir := pkg_src_dir(a, pkg_al, rootdir)
  mods := list_al_in_dir(a, srcdir)
  if mods.len != 0 { return 0 }
  if manifest_has_root_main(mtext) { return 0 }
  MANIFEST_CONFIG_BAD = true
  mut b := rt::strbuf(a, rootdir.len + srcdir.len + 160)
  k0 := rt::push_str(b, "config: Package.source_dir contains no Alatyr modules (package root `")
  k1 := rt::push_str(b, rootdir)
  k2 := rt::push_str(b, "`, source_dir `")
  k3 := rt::push_str(b, srcdir)
  k4 := rt::push_str(b, "`)")
  msg := str_at(b.data, b.len)
  manifest_located_error(a, msg, pkg_al, "source_dir")
  return 1
}

## The full newline-joined module list for a PACKAGE rooted at `root_pkg` (a `…/package.al` path),
## INCLUDING transitive `Path` dependencies. BFS over the dep graph (a worklist queue — no recursion,
## which the lean lower's call-ABI handles less robustly), deduping each package directory so cycles
## terminate and a shared dep is compiled once. Dependency modules come FIRST; the ROOT package's own
## modules are appended LAST, so the last-module-is-entry rule keeps the entry in the root package
## (`<root-last-module>__main`). Each package's `package.al` manifest is excluded from its module list
## (it is the manifest, not a module). A dep should NOT define a `main` (it is a library).
pkg_module_paths := fn(in out a : rt::Arena, root_pkg : str) -> str {
  mut acc := rt::strbuf(a, 4194304)
  mut seen := rt::strbuf(a, 131072)
  mut queue := rt::strbuf(a, 131072)
  ## Modules §8 — one `<dep source dir>\t<alias>` row per resolved dependency, handed to the driver so
  ## a dependency's modules are named `<alias>__<module>` (its items live under the ALIAS namespace,
  ## `d::math::answer`, instead of being merged FLATLY into the consuming package's namespace).
  mut droots := rt::strbuf(a, 65536)
  ## MOD-11 — one `<from source>TAB<to source>` row per resolved dependency edge, checked for
  ## acyclicity once the whole graph is known (a cycle can close beside the traversal path).
  mut edges := rt::strbuf(a, 131072)
  rd := dir_of(root_pkg)
  rootdir := normalize_path(a, rd)   ## canonical form, so a dep pointing back at the root dedups
  ## the root dir is "seen" up front so a dep that points back at the root is skipped (and its
  ## modules are added LAST, below, not in the loop). The seen-set is keyed by the package's SOURCE
  ## identity (MOD-10 — the lexically-normalized ABSOLUTE path), never by the relative spelling the
  ## manifest happened to use, so two spellings of one dependency resolve to ONE package.
  rootkey := abs_norm_path(a, rootdir)
  ks := rt::push_str(seen, rootkey)
  ksn := rt::push_byte(seen, 10)
  ## seed the queue with the root's direct deps.
  scan_deps_into_queue(a, root_pkg, rootdir, queue, edges)
  mut qpos : usize = 0
  while qpos < queue.len {
    qbase := unchecked bitcast(usize, queue.data)
    qstr := str_at(queue.data, queue.len)
    mut qe := qpos
    while qe < queue.len and bytes(qstr)[qe] != 10 { qe = qe + 1 }
    ## the row is `<pkg manifest path>\t<alias>`; the TAB splits them (neither field can contain one).
    mut qt := qpos
    while qt < qe and bytes(qstr)[qt] != 9 { qt = qt + 1 }
    deppkg := str_at(qbase + qpos, qt - qpos)
    mut dalias := str_at(qbase + qe, 0)
    if qt < qe { dalias = str_at(qbase + qt + 1, qe - (qt + 1)) }
    qpos = qe + 1
    ddir := dir_of(deppkg)
    ## MOD-10: dedup on the SOURCE identity, while every file this package's modules are read from
    ## keeps `ddir`'s spelling (as relative as the manifest argument was).
    dkey := abs_norm_path(a, ddir)
    if line_in_set(seen, dkey) == false {
      kd := rt::push_str(seen, dkey)
      kdn := rt::push_byte(seen, 10)
      dsrc := pkg_src_dir(a, deppkg, ddir)
      if dalias.len != 0 {
        kr1 := rt::push_str(droots, dsrc)
        kr2 := rt::push_byte(droots, 9)
        kr3 := rt::push_str(droots, dalias)
        kr4 := rt::push_byte(droots, 10)
      }
      mods := list_al_in_dir(a, dsrc)
      scan_deps_into_queue(a, deppkg, ddir, queue, edges)   ## enqueue this dep's transitive deps
      ## the accumulate is LAST on purpose: a bare CALL as the final statement of a nested block used
      ## to be emitted as this (value-returning) fn's RETURN, which aborted the walk here and returned
      ## an empty module list — the defect this slice fixes in `lower.al`. Ending the block on a
      ## BINDING keeps the discovery correct under a pre-fix compiler too (the bootstrap seed).
      ka := rt::push_str(acc, mods)
    }
  }
  ## MOD-11 / Modules §8 — the resolved graph MUST be acyclic. A chain that returns to a package
  ## already on it is a Config diagnostic printing the closing chain of sources, never a silently
  ## deduplicated edge: a package is compiled against its dependencies' FINISHED interfaces, so a
  ## cycle has no valid build order at all, and accepting one makes the artifact depend on traversal
  ## order. `seen` is exactly the node set (every enqueued dependency is visited once) and `edges` the
  ## complete edge set, so the check runs over the whole graph, not one path through it. The
  ## diagnostic is located at the manifest of the cycle's HEAD — a package ON the cycle, hence one
  ## whose own `dependencies` field declares a cycle edge — falling back to the root manifest.
  nodeset := str_at(seen.data, seen.len)
  cyc := graph_cycle_chain(a, nodeset, edges)
  if cyc.len != 0 {
    mut cycman := root_pkg
    if CYCLE_HEAD_N != 0 {
      hd := str_at(CYCLE_HEAD_P, CYCLE_HEAD_N)
      hm := cat2(a, hd, "/package.al")
      if path_exists(a, hm) { cycman = hm }
    }
    dep_config_error(a, "config: the package dependency graph has a cycle", cycman, cyc)
  }
  ## publish the alias table for `driver::push_module_name` (empty for a dependency-free package →
  ## every module keeps its existing name → the self-build's emission is untouched).
  drs := str_at(droots.data, droots.len)
  kdr := driver::set_dep_roots(unchecked bitcast(usize, drs.ptr), drs.len)
  ## the ROOT package's modules LAST (its `main` is the program entry). The modules live under the
  ## root's `source_dir` (`<rootdir>/src`, …) — `pkg_src_dir` resolves it.
  rsrc := pkg_src_dir(a, root_pkg, rootdir)
  rmods := list_al_in_dir(a, rsrc)
  kr := rt::push_str(acc, rmods)
  return str_at(acc.data, acc.len)
}

## The newline-joined source list to compile. `pkg_al` is the already-resolved manifest selected by
## TOOL-14 (explicit or upward-discovered); otherwise the command is a bare file list and its first
## file is moved to the last module position so the synthesized `_start` calls that root's `main`.
pub build_paths := fn(in out a : rt::Arena, cmd : str, fi : usize, n : usize, pkg_al : str) -> str {
  if pkg_al.len > 0 {
    ## the package's `.al` modules + every transitive `Path`-dependency's modules (deps first,
    ## the root package's modules last so the entry stays in the root). package.al is excluded.
    lst := pkg_module_paths(a, pkg_al)
    if lst.len > 0 { return lst }
    ## NO modules at all → a SINGLE-FILE package: compile the manifest itself. Its `Package(…)`
    ## value is inert top-level data; an ordinary `main` in that same file remains the entry module.
    return single_path_list(a, pkg_al)
  }
  return bare_file_paths(a, cmd, fi, n)
}

## The self-hosted compiler's CLI entry. Reads argv from /proc/self/cmdline:
##   <prog> <file.al>... | <prog> <pkg>/package.al   — emit the program's GAS to stdout (fixpoint form)
##   <prog> -o <out> ( <file.al>... | <pkg>/package.al )  — BUILD: write `<out>.s` + `as`/`ld` -> `<out>`
##   <prog> run ( <file.al>... | <pkg>/package.al )      — BUILD to an artifact + fork/exec it, return its code
##   <prog> check ( <file.al>... | <pkg>/package.al )    — TYPE-CHECK only (no emit): exit 0 ok / 1 reject / 9 parse
##   <prog> new <name>                                   — scaffold a package dir <name>/ (package.al + main.al)
##   <prog> test ( <file.al>... | <pkg>/package.al )     — build a @test runner + run it; exit = #failing tests
##   <prog> build [--verbose|-v] <pkg>/package.al        — manifest build: artifact → `<target_dir>/<output>`
## A lone `…/package.al` arg discovers the package's `.al` modules under the manifest's `source_dir`
## (default `src`); else the args are the file list. The entry is the module named `main` (the emitted
## `_start` → `main__main`), falling back to the last module for a single-file build.
## Compiles them (driver::compile_files), then flushes the GAS or self-assembles it (link_exe).
## The Unix wait4 status word → the code `alatyr run` / `alatyr test` reports for the child.
## The status packs the CAUSE of the state change, not just an exit code, so decoding it as a bare
## `WEXITSTATUS` reports a SIGNAL-KILLED child (bits 8..15 are zero there) as a clean `0` — a
## trap-detection hole: `alatyr run test/checked_add_ovf.al` said 0 while the built binary died on
## SIGILL. Decode the three `<sys/wait.h>` cases the way the C macros do, and map the abnormal ones
## to the SHELL convention `128 + signal` (SIGILL 4 → 132, SIGTRAP 5 → 133, SIGFPE 8 → 136,
## SIGSEGV 11 → 139) — exactly the codes `scripts/e2e.sh` and the sweeps already expect from an
## executed trap fixture, so `run` and build+execute now agree.
## `/256 %256`/`%128` avoid the `>>`/`&` bit operators (the lean self-host parser handles `/` and
## `%`, which lower to idivq); `status % 128` is `status & 0x7f`, `status % 256` is `status & 0xff`.
wexit := fn(status : usize) -> usize {
  low := status % 256
  sig := status % 128
  ## WIFSTOPPED — the low byte is 0x7f: the child STOPPED (ptrace/SIGSTOP), it did not exit.
  ## The stop signal is in bits 8..15; report it as an abnormal `128 + signal`, never success.
  if low == 127 { return 128 + ((status / 256) % 256) }
  ## WIFEXITED — the low 7 bits are 0: a normal exit, WEXITSTATUS is bits 8..15.
  if sig == 0 { return (status / 256) % 256 }
  ## WIFSIGNALED — the low 7 bits hold a real signal number (neither 0 nor 0x7f): killed by it.
  return 128 + sig
}

parse_uint_arg := fn(s : str) -> usize {
  mut v : usize = 0
  mut i : usize = 0
  if s.len == 0 { return 0 }
  while i < s.len {
    c := bytes(s)[i]
    if c < 48 or c > 57 { return 0 }
    v = v * 10 + (c - 48)
    i += 1
  }
  return v
}

## TOOL-21 — the top-level help surface is deliberately small and stable: it names every public v1
## command and the `run --` argument boundary, but does not read package input or create artifacts.
## `fd`/`status` let the no-argument path reuse the exact same material while remaining a failing
## invocation-level diagnostic.
##
## Every option listed here is one `run_cli`, `scan_cli_inputs` or the `test` option scan actually
## parses; a flag the dispatcher does not accept is never advertised. `cli_command_help` holds the
## per-command half, so a flag is described in one place per command.
cli_help := fn(in out a : rt::Arena, fd : usize, status : usize) -> usize {
  mut b := rt::strbuf(a, 4096)
  k0 := rt::push_str(b, "Usage: alatyr <command> [options] [<package.al> | <file.al>...]\n\nCommands:\n")
  k1 := rt::push_str(b, "  new      create a package\n")
  k2 := rt::push_str(b, "  build    build a package\n")
  k3 := rt::push_str(b, "  run      build and run a program\n")
  k4 := rt::push_str(b, "  test     build and run package tests\n")
  k5 := rt::push_str(b, "  check    type-check a package\n")
  k6 := rt::push_str(b, "  plan     write a deterministic build plan\n")
  k7 := rt::push_str(b, "  fmt      format package sources\n")
  kh := rt::push_str(b, "  help     show this help (also --help, -h); help <command> for one command\n")
  kv := rt::push_str(b, "  version  show the compiler version (also --version, -V)\n\n")
  ko := rt::push_str(b, "Options of build, run, test, check and plan:\n")
  km := rt::push_str(b, "  --manifest <path>    use this package.al instead of searching upward from .\n")
  kt := rt::push_str(b, "  --target <name>      select a manifest Target (build and plan also take `all`)\n")
  kz := rt::push_str(b, "  -o <path>            build: write the artifact to exactly <path>; check: accepted, writes nothing\n")
  kd := rt::push_str(b, "  --target-dir <dir>   put artifacts under <dir> instead of the manifest's target_dir\n")
  kr := rt::push_str(b, "  --release            select the release profile\n")
  kp := rt::push_str(b, "  --profile <name>     select a named profile (default: debug)\n")
  kc := rt::push_str(b, "  -h, --help           show the command's usage and options\n\n")
  ks := rt::push_str(b, "Source files without a package:\n")
  ke := rt::push_str(b, "  alatyr <file.al>                emit x86_64 assembly to stdout\n")
  kx := rt::push_str(b, "  alatyr -o <exe> <file.al>...    build an executable\n\n")
  ## D5 (`docs/ir.md` §8, owner decision on #786): a dev surface is a CLI verb listed here, never an
  ## environment switch (Codegen §3.1).
  kq := rt::push_str(b, "Developer commands:\n")
  kw := rt::push_str(b, "  wat | aarch64 | riscv64 <file.al>  emit that backend's output to stdout\n")
  ky := rt::push_str(b, "  aarch64-ir <file.al>  emit aarch64 from the shared IR alone; a function it cannot emit is refused; Mach-O for a Machine.Macos package\n")
  k9 := rt::push_str(b, "  ir       report the shared IR builder's answer per function\n")
  ka := rt::push_str(b, "  x86-ir   emit x86_64 selecting from the shared IR each function it builds (the default; this verb spells it out)\n")
  kb := rt::push_str(b, "  x86-legacy  emit x86_64 with the legacy emitter alone, never selecting from the shared IR\n\n")
  k8 := rt::push_str(b, "Run program arguments after `--`: alatyr run <program> -- <args>\n")
  kf := diag_flush(b, fd)
  if kf != 0 { return kf }
  return status
}

## TOOL-21 — the seven public commands of Tooling §4, for the per-command usage surface.
CliVerb := enum { CvNew, CvBuild, CvRun, CvTest, CvCheck, CvPlan, CvFmt }

cli_verb := fn(s : str) -> Option(CliVerb) {
  if s == "new" { return Option(CliVerb).Some(CliVerb.CvNew) }
  if s == "build" { return Option(CliVerb).Some(CliVerb.CvBuild) }
  if s == "run" { return Option(CliVerb).Some(CliVerb.CvRun) }
  if s == "test" { return Option(CliVerb).Some(CliVerb.CvTest) }
  if s == "check" { return Option(CliVerb).Some(CliVerb.CvCheck) }
  if s == "plan" { return Option(CliVerb).Some(CliVerb.CvPlan) }
  if s == "fmt" { return Option(CliVerb).Some(CliVerb.CvFmt) }
  Option(CliVerb).None
}

## `alatyr <command> … --help` (or `-h`): the scan stops at `run`'s `--`, so a program argument
## spelled `--help` still reaches the program.
cli_help_requested := fn(cmd : str, n : usize) -> bool {
  mut i : usize = 2
  while i < n {
    x := arg_at(cmd, i)
    if x == "--" { return false }
    if x == "--help" or x == "-h" { return true }
    i += 1
  }
  false
}

## TOOL-21 — one command's usage, on stdout with success, like `help` itself: it reads no manifest
## and performs no discovery, so it answers from any working directory.
cli_command_help := fn(in out a : rt::Arena, v : CliVerb) -> usize {
  mut b := rt::strbuf(a, 2048)
  usage := match v {
    CvNew => { "Usage: alatyr new <name>\n\nCreate the package directory <name> with a package.al and src/main.al.\n" }
    CvBuild => { "Usage: alatyr build [--release | --profile <name>] [options] [<package.al> | <file.al>...]\n\nBuild the package's artifact into <target_dir>.\n" }
    CvRun => { "Usage: alatyr run [--release | --profile <name>] [options] [<package.al> | <file.al>...] [-- <args>...]\n\nBuild the program and run it; its exit status is the command's.\n" }
    CvTest => { "Usage: alatyr test [-j <n>] [-k] [--release | --profile <name>] [options] [<package.al> | <file.al>...] [<filter>]\n\nBuild and run the @test functions, or only those whose description contains <filter>.\n" }
    CvCheck => { "Usage: alatyr check [--release | --profile <name>] [options] [<package.al> | <file.al>...]\n\nParse and type-check; no artifact is produced.\n" }
    CvPlan => { "Usage: alatyr plan [--release | --profile <name>] [options] [<package.al> | <file.al>...]\n\nWrite the deterministic build plan (plan.tsv) without building.\n" }
    CvFmt => { "Usage: alatyr fmt [<file.al>]\n\nFormat <file.al> to stdout, or every .al file below the current directory in place.\n" }
  }
  k0 := rt::push_str(b, usage)
  pkg_opts := match v {
    CvBuild | CvRun | CvTest | CvCheck | CvPlan => { true }
    CvNew | CvFmt => { false }
  }
  k1 := rt::push_str(b, "\nOptions:\n")
  if pkg_opts {
    k2 := rt::push_str(b, "  --manifest <path>    use this package.al instead of searching upward from .\n")
    k3 := rt::push_str(b, "  --target <name>      select a manifest Target\n")
    k4 := rt::push_str(b, "  --target-dir <dir>   put artifacts under <dir>\n")
    k5 := rt::push_str(b, "  --release            select the release profile\n")
    k6 := rt::push_str(b, "  --profile <name>     select a named profile (default: debug)\n")
  }
  extra := match v {
    CvBuild => { "  -o <path>            write the artifact to exactly <path> (before the file list)\n  --target all         build every Target\n  --plan               also write the build plan\n  -v, --verbose        report the resolved modules and artifact\n  -q, --quiet          omit the build summary\n" }
    CvPlan => { "  --target all         plan every Target\n" }
    CvTest => { "  -j <n>, -j<n>        run up to <n> tests at once (before the package)\n  -k                   accepted: every test runs, whether or not another fails (before the package)\n" }
    CvRun => { "  -- <args>...         pass the remaining arguments to the program\n" }
    CvCheck => { "  -o <path>            accepted as by build; check writes no artifact\n" }
    CvNew | CvFmt => { "" }
  }
  k7 := rt::push_str(b, extra)
  k8 := rt::push_str(b, "  -h, --help           show this usage\n")
  kf := diag_flush(b, 1)
  if kf != 0 { return kf }
  return 0
}

## TOOL-21 — the version line identifies the implementation AND names the specification revision it is
## answerable to. That revision is a TARGET, not conformance (compiler#1000, spec 9438d00 — Overview §6,
## TOOL-21): the line says so, and names where the known deviations are published. `app.version` is
## injected as a compile-time constant for modules owned by this package
## (TOOL-15), and `spec_revision::SPEC_REVISION` is an ordinary source constant pinned to a tagged
## specification release, so this command neither opens package.al nor depends on the current working
## directory at runtime (issue #1000). Both numbers are compile-time constants of the same kind: the two
## axes TOOL-21 names — what the tool is, and what it implements.
cli_version := fn(in out a : rt::Arena, fd : usize) -> usize {
  version : str = app.version
  spec := spec_revision::SPEC_REVISION
  devs := spec_revision::KNOWN_DEVIATIONS
  mut b := rt::strbuf(a, version.len + spec.len + devs.len + 80)
  k0 := rt::push_str(b, "alatyr ")
  k1 := rt::push_str(b, version)
  k2 := rt::push_str(b, ", spec ")
  k3 := rt::push_str(b, spec)
  k5 := rt::push_str(b, " (a target revision, not conformance; known deviations: ")
  k6 := rt::push_str(b, devs)
  k7 := rt::push_str(b, ")")
  k4 := rt::push_byte(b, 10)
  kf := diag_flush(b, fd)
  if kf != 0 { return kf }
  return 0
}

test_jobs_diag := fn(in out a : rt::Arena, msg : str) -> usize {
  mut b := rt::strbuf(a, 128)
  k0 := rt::push_str(b, "Usage: ")
  k1 := rt::push_str(b, msg)
  k2 := rt::push_byte(b, 10)
  kf := diag_flush(b, 2)
  if kf != 0 { return kf }
  return 40
}

## `run`: link an artifact, fork/exec it and return ITS exit code. A package caller supplies a
## deterministic `target_dir` path and keeps every produced file; a manifest-less caller gets a
## per-process `/tmp/.alatyr-run-<pid>` path that is removed on every exit path. `cmd` is the compiler's
## NUL-separated process command line; `[arg_first, arg_last)` is the already-separated PROGRAM argv
## tail after the CLI `--` boundary (Tooling §4 / §6.1). Keeping this boundary here means those values
## never enter `build_paths` or the source parser, while the child receives ordinary OS argv for
## `std::os::args(allocator)` (Stdlib §7 / STD-3).
build_and_run := fn(in out a : rt::Arena, outp : str, keep_artifacts : bool, gbase : usize, glen : usize, paths : str, entry : str, spanbase : usize, cmd : str, arg_first : usize, arg_last : usize) -> usize {
  mut artifact := outp
  if artifact.len == 0 {
    ## Unique temp exe PER PROCESS: parallel manifest-less invocations must not share one fixed path.
    ## The suffix also propagates to link_exe's derived `.s`/`.o` names, all of which are cleaned below.
    pid := rt::sys_getpid(39)
    mut b := rt::strbuf(a, 48)
    k := rt::push_str(b, "/tmp/.alatyr-run-")
    k2 := rt::push_int(b, pid)
    artifact = str_at(b.data, b.len)
  }
  rc := link_exe_split(a, artifact, paths, gbase, glen, spanbase, entry, "", false, "")
  if rc != 0 {
    if keep_artifacts == false { cleanup_temp_artifact(a, artifact, spanbase, paths) }
    return rc
  }
  prog_c := cstr(a, artifact)
  ## argv = [temporary executable, program arguments..., NULL]. The target's `_start` remains
  ## unchanged: the kernel supplies this normal process input, and `std::os::args` reads it from
  ## `/proc/self/cmdline` as specified; no compiler-private entry ABI is introduced.
  argc := arg_last - arg_first
  av := rt::bump(a, (argc + 2) * 8)
  wword(av + 0, prog_c)
  mut ai := arg_first
  mut ak : usize = 1
  while ai < arg_last {
    ac := cstr(a, arg_at(cmd, ai))
    wword(av + ak * 8, ac)
    ai += 1
    ak += 1
  }
  wword(av + ak * 8, 0)
  mut etr : usize = 0
  environ := read_environ(a, etr)
  if etr != 0 { env_truncation_error(); return 21 }
  envp := build_envp(a, environ)
  st := rt::run(a, prog_c, av, envp)
  ## A program that could not be STARTED is not a program that ran and exited non-zero: report the
  ## spawn failure instead of inventing an exit status for it. Either way the temporary artifact is
  ## removed when it is not being kept (TOOL-10): a failed spawn leaves the same litter a successful
  ## one would.
  if st.kind != 0 {
    if keep_artifacts == false { cleanup_temp_artifact(a, artifact, spanbase, paths) }
    spawn_error(a, "program", "the built executable", st)
    return 19
  }
  result := wexit(unchecked bitcast(usize, st.code))
  if keep_artifacts == false { cleanup_temp_artifact(a, artifact, spanbase, paths) }
  return result
}

## Cross-target TOOL-5 link/run. The non-x86 emitters produce freestanding Linux GAS, so the selected
## target triple's binutils must assemble/link it and the matching user-mode QEMU must execute it. A
## missing cross tool is a Tooling failure, never a host-tool fallback or a skipped test.
cross_link_exe := fn(in out a : rt::Arena, out : str, gbase : usize, glen : usize, backend : usize) -> usize {
  ssfx := cat2(a, out, ".s")
  osfx := cat2(a, out, ".o")
  outs_c := cstr(a, ssfx)
  outo_c := cstr(a, osfx)
  out_c := cstr(a, out)
  w := rt::write_file(outs_c, gbase, glen)
  if w != 0 { tool_error("alatyr: cannot write the emitted cross-target assembly"); return 10 }
  mut etr : usize = 0
  environ := read_environ(a, etr)
  if etr != 0 { env_truncation_error(); return 21 }
  envp := build_envp(a, environ)
  mut as_name := "aarch64-unknown-linux-gnu-as"
  mut ld_name := "aarch64-unknown-linux-gnu-ld"
  if backend == 2 { as_name = "riscv64-unknown-linux-gnu-as" ; ld_name = "riscv64-unknown-linux-gnu-ld" }
  as_c := resolve_in_path(a, environ, as_name)
  ld_c := resolve_in_path(a, environ, ld_name)
  if as_c == 0 { tool_error("alatyr: the selected target assembler is not found on PATH"); return 11 }
  if ld_c == 0 { tool_error("alatyr: the selected target linker is not found on PATH"); return 12 }
  dash_o := cstr(a, "-o")
  ra := exec4(a, as_c, outs_c, dash_o, outo_c, envp)
  if ra.kind != 0 { spawn_error(a, "cross-target assembler", as_name, ra); return 19 }
  if ra.code != 0 { tool_error("alatyr: the selected target assembler rejected the emitted assembly"); return 13 }
  rl := exec4(a, ld_c, outo_c, dash_o, out_c, envp)
  if rl.kind != 0 { spawn_error(a, "cross-target linker", ld_name, rl); return 19 }
  if rl.code != 0 { tool_error("alatyr: the selected target linker failed"); return 14 }
  0
}

cross_run_exe := fn(in out a : rt::Arena, out : str, backend : usize) -> usize {
  mut etr : usize = 0
  environ := read_environ(a, etr)
  if etr != 0 { env_truncation_error(); return 21 }
  envp := build_envp(a, environ)
  mut qemu_name := "qemu-aarch64"
  if backend == 2 { qemu_name = "qemu-riscv64" }
  qemu_c := resolve_in_path(a, environ, qemu_name)
  if qemu_c == 0 { tool_error("alatyr: the selected target QEMU is not found on PATH; cross-target test cannot run"); return 19 }
  out_c := cstr(a, out)
  st := exec4(a, qemu_c, out_c, 0, 0, envp)
  if st.kind != 0 { spawn_error(a, "cross-target QEMU", qemu_name, st); return 19 }
  wexit(unchecked bitcast(usize, st.code))
}

build_and_run_cross := fn(in out a : rt::Arena, outp : str, keep_artifacts : bool, gbase : usize, glen : usize, backend : usize) -> usize {
  mut artifact := outp
  if artifact.len == 0 {
    pid := rt::sys_getpid(39)
    mut b := rt::strbuf(a, 64)
    k := rt::push_str(b, "/tmp/.alatyr-cross-test-")
    k2 := rt::push_int(b, pid)
    artifact = str_at(b.data, b.len)
  }
  rc := cross_link_exe(a, artifact, gbase, glen, backend)
  if rc != 0 {
    if keep_artifacts == false { cleanup_temp_artifact(a, artifact, 0, "") }
    return rc
  }
  result := cross_run_exe(a, artifact, backend)
  if keep_artifacts == false { cleanup_temp_artifact(a, artifact, 0, "") }
  result
}

## Validate one target for the command that `--target all` will dispatch. `check` deliberately accepts
## shapes that `build` and `plan` cannot execute, so the all-target parent must run these command-specific
## predicates before any child can publish a plan or artifact. The selector is installed as pointer/length
## facts into the command arena; `drop_selector` retains the unnamed single-target default.
manifest_all_target_preflight := fn(in out a : rt::Arena, pkg_al : str, target : str, drop_selector : bool, mode : usize) -> usize {
  if drop_selector {
    CLI_TARGET_SELECT_COUNT = 0
    CLI_TARGET_SELECT_P = 0
    CLI_TARGET_SELECT_N = 0
  } else {
    CLI_TARGET_SELECT_COUNT = 1
    CLI_TARGET_SELECT_P = unchecked bitcast(usize, target.ptr)
    CLI_TARGET_SELECT_N = target.len
  }
  selected := manifest_target_selection_resolve(a, pkg_al)
  if selected != 0 { return selected }
  manifest_output_reject(a, pkg_al)
  if MANIFEST_CONFIG_BAD { return 1 }
  backend := manifest_target_backend(a, pkg_al)
  arch_rc := manifest_target_arch_reject(a, pkg_al, backend)
  if arch_rc != 0 { return arch_rc }
  command_rc := manifest_target_command_reject(a, pkg_al, backend, mode)
  if command_rc != 0 { return command_rc }
  kind := manifest_target_kind(a, pkg_al)
  if mode == 6 {
    kind_rc := manifest_kind_reject(a, pkg_al, kind, mode)
    if kind_rc != 0 { return kind_rc }
  } else if kind == "invalid" {
    manifest_located_error(a, "config: the target's kind is invalid or unsupported", pkg_al, "kind")
    return 40
  }
  if mode == 12 or (mode == 6 and CLI_BUILD_PLAN) {
    plan_rc := manifest_plan_target_reject(a, pkg_al)
    if plan_rc != 0 { return plan_rc }
  }
  code_size := manifest_target_code_size(a, pkg_al)
  manifest_code_size_reject(a, pkg_al, code_size)
  if code_size >= 3 { return 1 }
  0
}

## TOOL-13/Tooling §4 — run every Target for the reserved `--target all` selection. The normal
## single-target path already owns target validation, target.* publication, compilation, linking and
## plan writing; dispatching one named invocation per manifest record keeps those contracts identical and
## gives each child its own target-specific artifact/plan namespace. The parent preflights every target
## first; `plan` intentionally skips the semantic `check` child because it is output-only. The argv
## rewrite is data-only: target names are passed as argv elements, never interpolated into a shell command.
run_all_manifest_targets := fn(in out a : rt::Arena, pkg_al : str, cmd : str, n : usize, mode : usize) -> usize {
  count := manifest_target_count(a, pkg_al)
  names := manifest_target_names(a, pkg_al)
  mut name_count : usize = 0
  mut ni : usize = 0
  while ni < names.len {
    if bytes(names)[ni] == 10 { name_count += 1 }
    ni += 1
  }
  if count > 1 and name_count != count {
    manifest_located_error(a, "config: every target in a multi-target manifest needs a name", pkg_al, "targets")
    return 1
  }
  if count == 1 and name_count > 1 {
    manifest_located_error(a, "config: the manifest target list could not be resolved", pkg_al, "targets")
    return 1
  }
  exe := self_executable(a)
  if exe.len == 0 {
    tool_error("alatyr: could not locate the running compiler for --target all")
    return 19
  }
  exe_c := cstr(a, exe)
  mut etr : usize = 0
  environ := read_environ(a, etr)
  if etr != 0 { env_truncation_error(); return 21 }
  envp := build_envp(a, environ)
  ## The command-specific preflight above runs for every target before any child can publish output.
  ## Build commands additionally run a check child for every target, closing the partial-output hole
  ## where a later source error would otherwise be discovered after an earlier artifact was produced.
  nb := unchecked bitcast(usize, names.ptr)
  mut pre_start : usize = 0
  mut pre_idx : usize = 0
  while pre_idx < count {
    mut pre_end := pre_start
    while pre_end < names.len and bytes(names)[pre_end] != 10 { pre_end += 1 }
    mut pre_target := str_at(nb + pre_start, pre_end - pre_start)
    mut pre_drop := false
    if count == 1 and name_count == 0 { pre_target = "" ; pre_drop = true }
    if (pre_target.len == 0 and not pre_drop) or pre_target == "all" {
      manifest_located_error(a, "config: Target.name is invalid for --target all", pkg_al, "name")
      return 1
    }
    preflight_rc := manifest_all_target_preflight(a, pkg_al, pre_target, pre_drop, mode)
    if preflight_rc != 0 { return preflight_rc }
    if mode != 12 {
      spc := run_target_check(a, exe_c, cmd, n, pre_target, pre_drop, envp)
      if spc.kind != 0 { spawn_error(a, "target check", "alatyr", spc); return 19 }
      crc := wexit(unchecked bitcast(usize, spc.code))
      if crc != 0 { return crc }
    }
    pre_start = pre_end + 1
    pre_idx += 1
  }
  if count == 1 {
    mut target := ""
    mut drop_selector := true
    if name_count == 1 {
      nb := names.ptr
      mut end : usize = 0
      while end < names.len and bytes(names)[end] != 10 { end += 1 }
      target = str_at(nb, end)
      if target == "all" {
        manifest_located_error(a, "config: Target.name `all` is reserved for --target selection", pkg_al, "targets")
        return 1
      }
      drop_selector = false
    }
    sp := run_target_command(a, exe_c, cmd, n, target, drop_selector, envp)
    if sp.kind != 0 { spawn_error(a, "target build", "alatyr", sp); return 19 }
    return wexit(unchecked bitcast(usize, sp.code))
  }
  mut start : usize = 0
  mut idx : usize = 0
  while idx < count {
    mut end := start
    while end < names.len and bytes(names)[end] != 10 { end += 1 }
    target := str_at(nb + start, end - start)
    if target.len == 0 or target == "all" {
      manifest_located_error(a, "config: Target.name is invalid for --target all", pkg_al, "targets")
      return 1
    }
    sp := run_target_command(a, exe_c, cmd, n, target, false, envp)
    if sp.kind != 0 { spawn_error(a, "target build", "alatyr", sp); return 19 }
    rc := wexit(unchecked bitcast(usize, sp.code))
    if rc != 0 { return rc }
    start = end + 1
    idx += 1
  }
  return 0
}

## `new <name>`: scaffold a package directory `<name>/` containing a manifest `package.al` and the
## default-source directory `<name>/src/` with a runnable `main.al` that prints a deterministic success
## message through the ambient stdlib, so `<prog> build <name>/package.al` / `<prog> run <name>/package.al`
## works immediately. Returns 0 on success, or 30 (mkdir) / 31 (write package.al) / 32 (write main.al).
## String literals carry
## escaped quotes/newlines (`\"`/`\n`)
## — the lexer skips the escaped char, the parser collapses each `\X` to one byte, `as` decodes the
## emitted `.ascii`, so the written files contain real quotes and line breaks.
new_package := fn(in out a : rt::Arena, name : str) -> usize {
  ## mkdir <name> (0755)
  ndir := cstr(a, name)
  md := rt::sys_mkdir(83, ndir, 493)
  if md < 0 {
    ## EEXIST is an actionable invocation error. Check the path after mkdir rather than guessing from
    ## an errno value, so the message stays correct for an existing file or directory and other mkdir
    ## failures keep the established status without inventing a cause.
    if path_exists(a, name) { return new_existing_directory_diag(a, name) }
    return 30
  }
  ## The manifest omits source_dir, so scaffold the spec-default `src` tree rather than a legacy
  ## flat root. A separate mkdir keeps a failed partial scaffold fail-loud.
  srcdir := cat2(a, name, "/src")
  src_c := cstr(a, srcdir)
  sd := rt::sys_mkdir(83, src_c, 493)
  if sd < 0 { return 30 }
  ## <name>/package.al — the manifest (a single Package value), output named after the package.
  pkgrel := cat2(a, name, "/package.al")
  pkg_c := cstr(a, pkgrel)
  mut mb := rt::strbuf(a, 4096)
  h1 := rt::push_str(mb, "app := Package(version = \"0.1.0\", targets = [\n  Target(arch = Arch.x86_64, os = Os.linux, env = Env.gnu, container = Container.elf,\n         entry = \"_start\", output = \"")
  h2 := rt::push_str(mb, name)
  h3 := rt::push_str(mb, "\"),\n])\n")
  wp := rt::write_file(pkg_c, rt::sb_addr(mb), mb.len)
  if wp != 0 { return 31 }
  ## <name>/src/main.al — the entry module. NO `_start` here: the self-host build emits its own.
  mainrel := cat2(a, name, "/src/main.al")
  main_c := cstr(a, mainrel)
  mut cb := rt::strbuf(a, 256)
  j1 := rt::push_str(cb, "main := fn() -> u64 {\n  n := std::io::print(\"Alatyr package ready\\n\")\n  return 0\n}\n")
  wm := rt::write_file(main_c, rt::sb_addr(cb), cb.len)
  if wm != 0 { return 32 }
  return 0
}

## The test runner emits one `.Ltestdesc<N>` label for each selected @test. This marker lets the CLI
## distinguish a successful zero-test runner from a successful run with ordinary test reports without
## changing the driver/lower test artifact or its exit-code contract.
test_gas_has_desc := fn(gas : str) -> bool {
  needle := ".Ltestdesc"
  mut i : usize = 0
  while i + needle.len <= gas.len {
    mut j : usize = 0
    mut same := true
    while j < needle.len {
      if bytes(gas)[i + j] != bytes(needle)[j] { same = false }
      j += 1
    }
    if same { return true }
    i += 1
  }
  return false
}

## Report the successful empty test selection on stdout. The wording is intentionally concise and
## deterministic; non-empty test runs keep the driver's existing per-test reports unchanged.
test_zero_diag := fn() {
  msg := "alatyr test: 0 tests\n"
  w := rt::sys_write(1, 1, unchecked bitcast(usize, msg.ptr), msg.len)
}

## ============================== AMBIENT STDLIB INJECTION (P2) ==============================
## The shipped stdlib lives in the compiler's `lib/` (base/alloc/std), provided AMBIENTLY: a user
## program writes `alloc::vec::push(…)` / `std::io::write(…)` without listing the file. The cli
## locates `lib/`, scans the program (+ transitively the pulled-in stdlib files) for 3-segment
## `alloc::sub::…` / `std::sub::…` references, and PREPENDS the matching `lib/<tier>/<sub>.al` files
## to the compile list. Each lib file's module name is its mangled path (`driver::push_module_name`:
## lib/std/io.al → "std__io"), so a `std::io::write` call's mangled label `std__io__write` matches.
## ONLY a 3-segment path triggers injection (a 2-segment alias like `vec := alloc::vec` does not), and
## the scan SKIPS `##` comments and string literals — so the self-host's own build (whose only
## `alloc::x::y`/`std::x::y` mentions are in prose comments) injects nothing and the fixpoint holds.

## byte is an identifier char (ASCII alnum or `_`).
amb_idc := fn(c : usize) -> bool { return (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95 }

## does the literal `lit` occur at `src[i..]`? (byte compare; false if it would run past the end)
amb_lit_at := fn(src : str, i : usize, n : usize, lit : str) -> bool {
  if i + lit.len > n { return false }
  mut j : usize = 0
  mut ok := true
  while j < lit.len { if bytes(src)[i + j] != bytes(lit)[j] { ok = false } ; j = j + 1 }
  return ok
}

## The word `lit` alone at `src[i..]`: the caller has checked the byte before it, this checks the byte
## after it, so `min` is found in `min(u64, a, b)` and not in `minimum`.
amb_word_at := fn(src : str, i : usize, n : usize, lit : str) -> bool {
  amb_lit_at(src, i, n, lit) and (i + lit.len >= n or amb_idc(bytes(src)[i + lit.len]) == false)
}

## `Slice(…)` with exactly one argument at `src[i..]`: the only shape the prelude's type function
## takes (Stdlib §3.5). An enum's own variant `Slice(base, lo, hi)`, declared or matched, is not it.
amb_slice_type_at := fn(src : str, i : usize, n : usize) -> bool {
  if not amb_lit_at(src, i, n, "Slice(") { return false }
  mut depth : usize = 0
  mut j := i + 5
  while j < n {
    c := bytes(src)[j]
    if c == 40 { depth += 1 }
    if c == 41 {
      depth -= 1
      if depth == 0 { return true }
    }
    if c == 44 and depth == 1 { return false }
    j += 1
  }
  false
}

## ---- Which base-prelude names does a program USE? (#2266, #642, #1244)
##
## The prelude is loaded by reading the program's text, so a word has to be judged before names are
## resolved. A word is a use only where the program itself does not say what it is (Declarations §5,
## §6.1), and the judgement errs one way: a use that is missed leaves the name unbound, a loud refusal and
## what the program got before; a binding that is taken for a use would change a program that ran.
##
##   - A module-level binding, an enum variant or a module file of that name takes the word away from the
##     whole program (`AmbUse.bound`).
##   - Inside one module-level item, any binding of the word (a local, a parameter, a field, a loop, match,
##     `is` or destructuring name) takes it away from that item.
##   - A field access, a named argument, an assignment, an attribute and the tail of a path are no uses.
##     The path names its module's own member (Modules §2). A method call is one only when the program
##     has no field of that name.
##   - A type that only stands in type positions (`s : Slice(u8)`) is a weak use: a package that wrote one
##     and never made such a value ran without the prelude. It asks for the prelude only while the program
##     binds none of the names the prelude declares.
##
## One bit per word; the overflow-policy families (`wrapping_…`) share one.
AMB_OPTION : u64 = 1
AMB_RESULT : u64 = 2
AMB_ARENA : u64 = 4
AMB_ALLOC_ERROR : u64 = 8
AMB_ARENA_OVER : u64 = 16
AMB_ASSERT : u64 = 32
AMB_CMP : u64 = 64
AMB_U128 : u64 = 512
AMB_UINT : u64 = 1024
AMB_SLICE : u64 = 2048
AMB_CHAR : u64 = 4096
AMB_PRINT : u64 = 8192
AMB_POLICY : u64 = 32768
AmbUse := struct { used : u64, weak : u64, bound : u64, methods : u64, fields : u64 }

## The bit of a word, 0 for any other. `min`, `max` and `clamp` are three bits from `AMB_CMP` up, `print`
## and `println` two from `AMB_PRINT` up: they are bound one by one and loaded together.
amb_name_bit := fn(w : str) -> u64 {
  if w == "Option" { return AMB_OPTION }
  if w == "Result" { return AMB_RESULT }
  if w == "Arena" { return AMB_ARENA }
  if w == "AllocError" { return AMB_ALLOC_ERROR }
  if w == "arena_over" { return AMB_ARENA_OVER }
  if w == "assert" { return AMB_ASSERT }
  if w == "min" { return AMB_CMP }
  if w == "max" { return AMB_CMP * 2 }
  if w == "clamp" { return AMB_CMP * 4 }
  if w == "u128" { return AMB_U128 }
  if w == "uint" { return AMB_UINT }
  if w == "Slice" { return AMB_SLICE }
  if w == "char" { return AMB_CHAR }
  if w == "print" { return AMB_PRINT }
  if w == "println" { return AMB_PRINT * 2 }
  n := w.len
  if amb_lit_at(w, 0, n, "wrapping_") or amb_lit_at(w, 0, n, "saturating_") or amb_lit_at(w, 0, n, "checked_") or amb_lit_at(w, 0, n, "overflowing_") { return AMB_POLICY }
  0
}
## `a` without the bits of `b`.
amb_without := fn(a : u64, b : u64) -> u64 { a ^ (a & b) }

## The text of token `i`; empty at the end of the file.
amb_tok := fn(toks : rt::Vec, i : usize, src : str) -> str {
  h := unchecked bitcast(ptr(mut u8), rt::vec_get(toks, i))   ## unchecked-ok: `lexrt`'s token record handle
  str_at(src.ptr + rt::rec_get(h, 1), rt::rec_get(h, 2))
}
## Where token `i` starts.
amb_tok_at := fn(toks : rt::Vec, i : usize) -> usize {
  h := unchecked bitcast(ptr(mut u8), rt::vec_get(toks, i))   ## unchecked-ok: `lexrt`'s token record handle
  rt::rec_get(h, 1)
}
## Does a line end in `src[from..to]`?
amb_line_ends := fn(src : str, from : usize, to : usize) -> bool {
  mut i := from
  while i < to {
    if bytes(src)[i] == 10 { return true }
    i += 1
  }
  false
}

## The token after the bracket that closes the one at token `i`; empty when `i` opens none.
amb_after_args := fn(toks : rt::Vec, nt : usize, i : usize, src : str) -> str {
  if amb_tok(toks, i, src) != "(" { return "" }
  mut depth : usize = 0
  mut j := i
  while j < nt {
    t := amb_tok(toks, j, src)
    if t == "(" { depth += 1 }
    if t == ")" {
      depth -= 1
      if depth == 0 { return amb_tok(toks, j + 1, src) }
    }
    j += 1
  }
  ""
}

## What an occurrence of a word that nothing around it binds says about the prelude.
AmbHow := enum { AmbNoUse, AmbWeak, AmbStrong }
## `prev` and `next` are the tokens beside the word, `after` the one behind its argument list, `lead` says that
## it begins a line, `member` that it stands in a struct's body.
amb_how := fn(bit : u64, src : str, at : usize, prev : str, next : str, after : str, lead : bool, member : bool) -> AmbHow {
  if prev == "::" or prev == "@" or prev == "." { return AmbHow.AmbNoUse }
  if next == "::" {                                            ## a type's variant; else a module's member
    if bit <= AMB_ALLOC_ERROR { return AmbHow.AmbStrong }
    return AmbHow.AmbNoUse
  }
  ## `max = 3` names an argument or stores into a place; `x : u128 = 5` is a type.
  if next == "=" and (lead or prev == "(" or prev == "," or prev == "{" or prev == ";") { return AmbHow.AmbNoUse }
  made := after == "(" or after == "." or after == "::"        ## `Slice(u8)(…)`, `Option(u64).Some(…)`
  if bit == AMB_SLICE {
    if not amb_slice_type_at(src, at, src.len) { return AmbHow.AmbNoUse }
    if made { return AmbHow.AmbStrong }
    return AmbHow.AmbWeak
  }
  ## A package was given a machine word for `uint(N)`, and for a field of type `u128`, wherever it never made
  ## a value of the library's type; with the library's type such a program is refused.
  if bit == AMB_UINT {
    if made { return AmbHow.AmbStrong }
    return AmbHow.AmbNoUse
  }
  if bit == AMB_U128 and member { return AmbHow.AmbNoUse }
  if bit == AMB_CHAR or bit == AMB_PRINT or bit == AMB_PRINT * 2 {
    if next == "(" { return AmbHow.AmbStrong }
    return AmbHow.AmbNoUse
  }
  if bit <= AMB_ALLOC_ERROR and not made and next != "." and not (next == "(" and bit >= AMB_ARENA) { return AmbHow.AmbWeak }
  AmbHow.AmbStrong
}

## Address space one source byte needs in a word scan, at most one token each: the token's 24-byte record
## (`lexrt::lex_rt`) and its cell in the token list. Every scan maps its own region and gives it back, so a
## program's size is no limit here either (#814).
AMB_TOKEN_BYTES : usize = 32

## Add what one source file uses, binds, calls as a method and declares as a field to `u`.
amb_scan_names := fn(src : str, in out u : AmbUse) {
  tcap := src.len + 16
  mut ar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(ar, tcap * AMB_TOKEN_BYTES)
  region := rt::bump(ar, 0)
  cells := rt::strbuf(ar, tcap * 8)
  mut toks := rt::Vec(data = cells.data, len = 0, cap = tcap)
  nt := lexrt::lex_rt(src, 0, toks, ar)
  mut used : u64 = u.used
  mut weak : u64 = u.weak
  mut bound : u64 = u.bound
  mut methods : u64 = u.methods
  mut fields : u64 = u.fields
  mut item_used : u64 = 0          ## in the current module-level item
  mut item_weak : u64 = 0
  mut item_bound : u64 = 0
  mut seg : u64 = 0                ## the words of the current statement or match arm so far
  mut depth : usize = 0            ## brackets of all three kinds
  mut seg_depth : usize = 0
  mut enum_depth : usize = 0       ## the depth of the `enum` body the scan is in, 0 outside
  mut enum_outer : usize = 0
  mut enum_next := false
  mut struct_depth : usize = 0     ## the same for the outermost `struct` body
  mut struct_next := false
  mut pattern := false             ## between `for` and `in`, or after `is`
  mut prev := ""
  mut prev_end : usize = 0
  mut i : usize = 0
  while i < nt {
    t := amb_tok(toks, i, src)
    at := amb_tok_at(toks, i)
    next := amb_tok(toks, i + 1, src)
    c : usize = bytes(t)[0]
    lead := i == 0 or amb_line_ends(src, prev_end, at)
    if lead and depth <= seg_depth and t != "=>" and t != "|" and t != ":=" and t != "when" {
      seg = 0
      seg_depth = depth
    }
    binds := next == ":=" or next == ":"
    if depth == 0 and ((binds and t != ")") or (lead and (c == 40 or c == 64))) {   ## a new item: `f :=`, `(a, b) :=`, `@test`
      used = used | amb_without(item_used, item_bound)
      weak = weak | amb_without(item_weak, item_bound)
      item_used = 0
      item_weak = 0
      item_bound = 0
    }
    if amb_idc(c) {
      if t == "enum" { enum_next = true }
      else if t == "struct" { struct_next = true }
      else if t == "for" or t == "is" { pattern = true }
      else if t == "in" { pattern = false }
      else {
        bit := amb_name_bit(t)
        if bit != 0 {
          seg = seg | bit
          if binds {
            if depth == 0 { bound = bound | bit } else {
              item_bound = item_bound | bit
              fields = fields | bit
            }
          } else if enum_depth != 0 and depth == enum_depth { bound = bound | bit }
          else if pattern { item_bound = item_bound | bit }
          else if prev == "." and next == "(" { methods = methods | bit }
          else {
            how := amb_how(bit, src, at, prev, next, amb_after_args(toks, nt, i + 1, src), lead, struct_depth != 0)
            match how {
              AmbStrong => { item_used = item_used | bit }
              AmbWeak => { item_weak = item_weak | bit }
              AmbNoUse => {}
            }
          }
        }
      }
    }
    else if c == 123 {                              ## `{`
      depth += 1
      if enum_next {
        enum_outer = enum_depth
        enum_depth = depth
        enum_next = false
      }
      if struct_next and struct_depth == 0 { struct_depth = depth }
      struct_next = false
      pattern = false
      seg = 0
      seg_depth = depth
    }
    else if c == 125 {                              ## `}`
      if enum_depth != 0 and depth == enum_depth {
        enum_depth = enum_outer
        enum_outer = 0
      }
      if depth == struct_depth { struct_depth = 0 }
      if depth > 0 { depth -= 1 }
      seg = 0
      seg_depth = depth
    }
    else if c == 40 or c == 91 { depth += 1 }        ## `(` `[`
    else if c == 41 or c == 93 {                    ## `)` `]`
      if depth > 0 { depth -= 1 }
      if t == ")" and next == ":=" {                ## `(a, b) := …` binds every name in the list
        if depth == 0 { bound = bound | seg } else { item_bound = item_bound | seg }
      }
    }
    else if c == 59 { seg = 0 }                     ## `;`
    else if t == "=>" {                             ## what stands before it is a pattern
      item_bound = item_bound | seg
      seg = 0
    }
    prev = t
    prev_end = at + t.len
    i += 1
  }
  used = used | amb_without(item_used, item_bound)
  weak = weak | amb_without(item_weak, item_bound)
  u.used = used
  u.weak = weak
  u.bound = bound
  u.methods = methods
  u.fields = fields
  unmapped := rt::sys_munmap(11, region, ar.cap)
}

## The bit of the module a source file is (`src/Option.al` is the module `Option`), whose members are then
## what `Option::…` names. Only a word followed by `::` can mean it.
amb_module_bit := fn(path : str) -> u64 {
  mut s : usize = 0
  mut i : usize = 0
  while i < path.len {
    if bytes(path)[i] == 47 { s = i + 1 }
    i += 1
  }
  if path.len < s + 3 { return 0 }
  bit := amb_name_bit(str_at(path.ptr + s, path.len - s - 3))
  if bit <= AMB_ALLOC_ERROR { return bit }
  0
}

## Add the name of every module-level declaration of `src` to the line set `names`.
amb_declared := fn(src : str, in out names : rt::StrBuf) {
  tcap := src.len + 16
  mut ar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(ar, tcap * AMB_TOKEN_BYTES)
  region := rt::bump(ar, 0)
  cells := rt::strbuf(ar, tcap * 8)
  mut toks := rt::Vec(data = cells.data, len = 0, cap = tcap)
  nt := lexrt::lex_rt(src, 0, toks, ar)
  mut depth : usize = 0
  mut i : usize = 0
  while i < nt {
    t := amb_tok(toks, i, src)
    if t == "(" or t == "[" or t == "{" { depth += 1 }
    if (t == ")" or t == "]" or t == "}") and depth > 0 { depth -= 1 }
    if depth == 0 and amb_idc(bytes(t)[0]) and amb_tok(toks, i + 1, src) == ":=" {
      k0 := rt::push_str(names, t)
      k1 := rt::push_byte(names, 10)
    }
    i += 1
  }
  unmapped := rt::sys_munmap(11, region, ar.cap)
}
## Does `src` bind a name of the line set `names`: a declaration, local, parameter, listed projection, or a
## name of a `for`, an `is` or a match arm's pattern? A struct's field may hold a function, and `r.sort(n)`
## then calls it; one of a plain type cannot, and counts only with `fields`. Every name between the start of
## an arm and its `=>` counts, also one that binds nothing.
amb_binds_any := fn(src : str, in out names : rt::StrBuf, fields : bool) -> bool {
  tcap := src.len + 16
  mut ar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(ar, tcap * AMB_TOKEN_BYTES)
  region := rt::bump(ar, 0)
  cells := rt::strbuf(ar, tcap * 8)
  mut toks := rt::Vec(data = cells.data, len = 0, cap = tcap)
  nt := lexrt::lex_rt(src, 0, toks, ar)
  mut found := false
  mut depth : usize = 0
  mut struct_depth : usize = 0
  mut struct_next := false
  mut open : usize = 0            ## the last `(`
  mut arm : usize = 0             ## past the last `{`, `}`, `;` or `=>`
  mut pattern := false            ## after `for` or `is`
  mut i : usize = 0
  while i < nt and not found {
    t := amb_tok(toks, i, src)
    next := amb_tok(toks, i + 1, src)
    if t == "struct" { struct_next = true }
    if t == "{" {
      depth += 1
      if struct_next and struct_depth == 0 { struct_depth = depth }
      struct_next = false
    }
    if t == "}" {
      if depth == struct_depth { struct_depth = 0 }
      if depth > 0 { depth -= 1 }
    }
    if t == "(" { open = i }
    if t == "for" or t == "is" { pattern = true }
    if t == "in" or t == "{" { pattern = false }
    if pattern { found = line_in_set(names, t) }
    if t == "=>" { found = amb_any_in(toks, arm, i, src, names) }
    if t == "{" or t == "}" or t == ";" or t == "=>" { arm = i + 1 }
    if not found and amb_idc(bytes(t)[0]) and (next == ":=" or next == ":") {
      if fields or struct_depth == 0 or not amb_plain_type(amb_tok(toks, i + 2, src)) { found = line_in_set(names, t) }
    }
    if t == ")" and next == ":=" and amb_any_in(toks, open + 1, i, src, names) { found = true }
    i += 1
  }
  unmapped := rt::sys_munmap(11, region, ar.cap)
  found
}
## Is `t`, the first token of a field's type, a scalar, a pointer or an array: no function to call?
amb_plain_type := fn(t : str) -> bool {
  t == "[" or t == "ptr" or t == "usize" or t == "isize" or t == "bool" or t == "str" or t == "char"
    or t == "u8" or t == "u16" or t == "u32" or t == "u64" or t == "i8" or t == "i16" or t == "i32" or t == "i64"
}
## Is one of the tokens `[lo, hi)` in the line set `names`?
amb_any_in := fn(toks : rt::Vec, lo : usize, hi : usize, src : str, in out names : rt::StrBuf) -> bool {
  mut j := lo
  while j < hi {
    if line_in_set(names, amb_tok(toks, j, src)) { return true }
    j += 1
  }
  false
}

## Locate the compiler's shipped `lib/` directory by reading `/proc/self/exe` (a kernel symlink to
## the running binary) → its directory → `/../lib` (the dev/install layout `<root>/{target,bin}/exe`
## + `<root>/lib`). Returns 0-len on failure; callers then skip injection (per-file existence is also
## checked, so a wrong guess simply yields no ambient modules). The `..` are collapsed, since a library
## file's path is written into the trap comments of the assembly: the same compiler in `seed/` and in
## `target/` must emit the same text (`scripts/fixpoint.sh` compares them).
pub lib_dir := fn(in out a : rt::Arena) -> str {
  exe_c := cstr(a, "/proc/self/exe")
  mut buf := rt::strbuf(a, 8192)
  r := rt::sys_readlink(89, exe_c, rt::sb_addr(buf), 8000)
  if r <= 0 { return str_at(buf.data, 0) }
  rl := unchecked bitcast(usize, r)
  exe := str_at(buf.data, rl)
  eb := exe.ptr
  mut cut : usize = 0
  mut i : usize = 0
  while i < rl { if bytes(exe)[i] == 47 { cut = i } ; i = i + 1 }   ## last '/'
  mut prev : usize = 0
  i = 0
  while i < cut { if bytes(exe)[i] == 47 { prev = i + 1 } ; i = i + 1 }
  dirbase := str_at(eb + prev, cut - prev)
  mut up := "/../lib"
  if dirbase == "debug" or dirbase == "release" { up = "/../../lib" }
  dir := cat2(a, str_at(eb, cut), up)
  normalize_path(a, dir)
}

## Return the absolute path of this compiler. `--target all` re-enters the existing single-target
## build path once per manifest Target, so the child uses the same self-built compiler and adjacent
## `lib/` tree rather than a PATH-selected or caller-controlled executable.
self_executable := fn(in out a : rt::Arena) -> str {
  exe_c := cstr(a, "/proc/self/exe")
  mut buf := rt::strbuf(a, 8192)
  r := rt::sys_readlink(89, exe_c, rt::sb_addr(buf), 8000)
  if r <= 0 { return str_at(buf.data, 0) }
  return str_at(buf.data, unchecked bitcast(usize, r))
}

## Does the file at `path` exist + open read-only?
path_exists := fn(in out a : rt::Arena, path : str) -> bool {
  pc := cstr(a, path)
  fd := rt::sys_open(2, pc, 0, 0)
  if fd < 0 { return false }
  ufd := unchecked bitcast(usize, fd)
  cc := rt::sys_close(3, ufd)
  return true
}

## Does a source file of the program bind a name that one of the base modules `mods`, a line each, declares at
## its top level? The program's texts are the first `user_end` words of the scan queue `sq`. `fields` counts a
## struct's field as well (`amb_binds_any`).
amb_prelude_name_bound := fn(in out a : rt::Arena, sq : rt::Vec, user_end : usize, libdir : str, mods : str, fields : bool) -> bool {
  mut names := rt::strbuf(a, 65536)
  mut s : usize = 0
  mut i : usize = 0
  while i < mods.len {
    if bytes(mods)[i] == 10 {
      path := cat2(a, cat2(a, libdir, "/base/"), cat2(a, str_at(mods.ptr + s, i - s), ".al"))
      if path_exists(a, path) { amb_declared(read_proc(a, cstr(a, path), 524288), names) }
      s = i + 1
    }
    i += 1
  }
  mut found := false
  mut q : usize = 0
  while q < user_end and not found {
    found = amb_binds_any(str_at(rt::vec_get(sq, q), rt::vec_get(sq, q + 1)), names, fields)
    q += 2
  }
  found
}

## Load the shipped module file `path` once: record it in `result` and queue its text for the scan.
amb_enqueue := fn(in out a : rt::Arena, in out sq : rt::Vec, in out seen : rt::StrBuf, in out result : rt::StrBuf, path : str) {
  if line_in_set(seen, path) or path_exists(a, path) == false { return }
  k0 := rt::push_str(seen, path)
  k1 := rt::push_byte(seen, 10)
  k2 := rt::push_str(result, path)
  k3 := rt::push_byte(result, 10)
  text := read_proc(a, cstr(a, path), 524288)
  k4 := rt::vec_push(sq, unchecked bitcast(usize, text.ptr))   ## unchecked-ok: the queue holds (address, length) words
  k5 := rt::vec_push(sq, text.len)
}

## The newline-joined list of ambient `lib/` module files a program (transitively) references via a
## 3-segment `alloc::<sub>::…` / `std::<sub>::…` / `base::<sub>::…` path (the three lib tiers — `base`
## exposes the base modules that are NOT in the always-prepended prelude closure, e.g. `base::str`,
## `base::char`; a base module also in the prelude is injected once, deduped by `seen`). A scan QUEUE holds the (ptr, len) of every
## source to scan — seeded with the user sources, grown with each pulled-in `lib/` file (transitive
## closure: `std::io` pulls in whatever it uses). The scan is INLINED (no helper) because threading an
## `in out` StrBuf accumulator through a helper clobbers it on copyback in the lean lower; the queue
## is a word-Vec, mutated by `vec_push` (which threads correctly). For each unseen `<tier>/<sub>` ref,
## the `<libdir>/<tier>/<sub>.al` path — if it exists — is added to the result and its source enqueued.
## `##` comments and `"…"` strings are skipped, and only a 3-segment path (not a 2-segment alias like
## `vec := alloc::vec`) triggers — so the self-host's own build (whose stdlib mentions are all in
## comments) injects nothing and the TOOL-1 fixpoint is unaffected. 0-len when nothing is referenced.
## `is_pkg` = a MANIFEST/package build (`build …/package.al`): its modules come from the manifest, so
## a 2-segment `X := alloc::vec` alias must NOT inject `lib/alloc/vec.al` (the self-host `src/` has real
## such aliases — injecting would duplicate + break the TOOL-1 fixpoint). A single-file compile
## (`is_pkg == false`) DOES inject a 2-seg alias's module — that is the ambient-stdlib convenience path.
pub ambient_paths := fn(in out a : rt::Arena, user_paths : str, libdir : str, is_pkg : bool) -> str {
  mut result := rt::strbuf(a, 1048576)
  if libdir.len == 0 { return str_at(result.data, 0) }
  mut seen := rt::strbuf(a, 262144)
  ## scan queue: parallel (ptr, len) words of each source already read into the arena.
  mut sq := rt::vec_cap(a, 4096)
  ## seed with the user sources
  ub := user_paths.ptr
  mut names := AmbUse(used = 0, weak = 0, bound = 0, methods = 0, fields = 0)
  mut up : usize = 0
  while up < user_paths.len {
    mut ue := up
    while ue < user_paths.len and bytes(user_paths)[ue] != 10 { ue = ue + 1 }
    if ue > up {
      upath := str_at(ub + up, ue - up)
      fsrc := read_proc(a, cstr(a, upath), 524288)
      names.bound = names.bound | amb_module_bit(upath)
      amb_scan_names(fsrc, names)
      pp := rt::vec_push(sq, unchecked bitcast(usize, fsrc.ptr))
      pl := rt::vec_push(sq, fsrc.len)
    }
    up = ue + 1
  }
  ## entries seeded so far are USER sources; everything pushed during the drain is an injected LIB
  ## file. A bare `<mod>::` reference (no `alloc`/`std` tier) is scanned ONLY in a LIB file — src/
  ## has bare `rt::`/`ast::`/… everywhere, so scanning USER sources for those would break the
  ## self-host inject-nothing invariant (fixpoint). (Harmless anyway — no `lib/*/rt.al` exists — but
  ## gated for clarity + safety.)
  user_q_end := rt::vec_len(sq)
  ## What the program uses of the base prelude: a word nothing binds, or a method call no field answers.
  uses : u64 = amb_without(names.used, names.bound) | amb_without(names.methods, names.bound | names.fields)
  ## `char(n)` needs `lib/base/char.al`, the brand's checked conversion (Stdlib appendix §3.2); without the module
  ## it became a call of `<module>__char` where a function value is in reach, which the linker refused (#1244).
  ## Every other `char(n)` ran without the module, so a program that binds a name it declares keeps what it
  ## had, and so does one with its own `Option`, which the module's `hex_value` names.
  mut needs_char := false
  if (uses & AMB_CHAR) != 0 and (names.bound & AMB_OPTION) == 0 { needs_char = not amb_prelude_name_bound(a, sq, user_q_end, libdir, "char\n", true) }
  ## `print` in `package.al` needs `std/fmt.al`, as it does in any other module (the scan below).
  if is_pkg and (uses & (AMB_PRINT * 3)) != 0 { amb_enqueue(a, sq, seen, result, cat2(a, libdir, "/std/fmt.al")) }
  ## `@alloc(…)` in USER source (Memory §2.4) needs the base allocator surface even with no
  ## explicit `alloc::`/`std::` reference. The parser desugars it to a bare `alloc_into(a, init)` call
  ## resting on the base prelude closure (assert/result/option/alloc/slice), so a bare `@alloc` must
  ## FORCE that prelude to be injected. Just record the need here (the prelude block below does the
  ## actual injection, exactly once — injecting `base/alloc.al` here too would DUPLICATE it, since the
  ## prelude also lists `alloc`). Dormant for the self-host build (`src/` has no `@alloc`).
  mut needs_alloc := false
  ## A package's base `Result` prelude must not be seeded by a root `std::io`/`std::fmt` reference:
  ## `Result` is a bare-name base type and every user module may construct it independently. Keep a
  ## separate trigger so a package that declares its own `Result` can veto only this contribution;
  ## other prelude needs (for example an explicit std module) remain independent. The declaration
  ## scan is package-wide because declarations resolve across the whole compile and may be forward
  ## referenced. `is_lib == false` keeps injected stdlib declarations from becoming user overrides.
  mut needs_result := false
  mut has_result_decl := false
  ## `needs_derive` — a SINGLE-FILE program that declares a `struct`/`enum` may compare two aggregate
  ## values with a bare `==`/`!=`/`<`/… operator, which the lower routes to `base::derive::eq`/`lt`
  ## (§2.6). Those derives are referenced by NO textual `::` path (the routing synthesizes the call), so
  ## the 3-segment scan misses them — inject `lib/base/derive.al` when a struct/enum decl appears. It is
  ## self-contained (only builtins) and its generic derives + concrete `hash(str)` are DCE'd when
  ## uncalled → a struct program with only SCALAR compares stays byte-identical. Gated on `is_pkg ==
  ## false`: the self-host manifest build never sets it (`src/` makes no bare aggregate compare) → the
  ## TOOL-1 fixpoint is unaffected.
  mut needs_derive := false
  ## `u128` (Types §7 wider-than-native integer; now the TYP-10 `u128 ≡ uint(128)` alias)
  ## is an ambient PRELUDE library type (`lib/base/u128.al` — the generalized `uint(N)` recipe),
  ## referenced by BARE name in a user program — the 3-segment scan misses it. A bare
  ## `u128` (word-boundary) forces the base-prelude block below, which lists
  ## `u128` (bi==8) alongside the base closure (like `Option`/`Result` via `needs_alloc`).
  ## Dormant for the self-host build (`src/` mentions `u128` only in comments) → fixpoint-neutral.
  mut needs_u128 := false
  ## `assert` and `min`/`max`/`clamp`: `lib/base/assert.al` and `lib/base/cmp.al` alone, which rest on no
  ## other module.
  needs_assert := (uses & AMB_ASSERT) != 0
  needs_cmp := (uses & (AMB_CMP * 7)) != 0
  ## A bare `uint(` INSTANTIATION (TYP-10, `uint(192)` / `uint(256)`) pulls the SAME module — it is
  ## where the prelude `uint` type-function lives. `has_uint_decl` vetoes the trigger when the file
  ## declares its OWN `uint := …` type-function (the slice-A/B machinery tests do): injecting then
  ## would duplicate the decl + its generic operators → the loud ambiguity reject.
  mut needs_uint := false
  mut has_uint_decl := false
  ## A bare `Slice(` INSTANTIATION (Stdlib §3.5 / appendix 160 — `Slice` is a LIBRARY pair, a
  ## `struct { ptr, len }` type-function in `lib/base/slice.al`, not a layout primitive) is reached
  ## by BARE name in a user program, exactly like `Option`/`Result`/`u128` — and the
  ## 3-segment `alloc::`/`std::` scan misses it. WITHOUT this trigger a program whose ONLY prelude
  ## need was `Slice` compiled with NO `Slice` declaration in scope, so `field_words` sized a
  ## `v : Slice(u64)` struct field as ONE word: `v.len` read 0 and every later field overlapped —
  ## a SILENT MISCOMPILE that the very same program with any `Option` mention got right.
  ## `has_slice_decl` vetoes the trigger when the file declares its OWN `Slice := …` type-function
  ## (test/generic_struct_field.al, test/struct_lit_agg_field.al do): injecting then would duplicate
  ## the decl. `src/` spells `Slice(` only as an enum variant of three operands, which does not count.
  mut needs_slice := false
  mut has_slice_decl := false
  ## drain the scan queue (it grows as transitive refs are discovered)
  mut qi : usize = 0
  while qi < rt::vec_len(sq) {
    entry_idx := qi
    sptr := rt::vec_get(sq, qi)
    slen := rt::vec_get(sq, qi + 1)
    qi += 2
    is_lib := entry_idx >= user_q_end
    ## a package's last user source is its `package.al` (the caller appends it)
    is_root_file := is_pkg and entry_idx + 2 == user_q_end
    src := str_at(sptr, slen)
    n := slen
    mut i : usize = 0
    while i < n {
      c := bytes(src)[i]
      ## `@alloc(…)` in a USER source → force the base prelude (see `needs_alloc` above). An independent
      ## check (the `@` is not a `##`/`"`/ident lead, so the chain below no-ops on it); only sets a flag.
      if is_lib == false and c == 64 and amb_lit_at(src, i + 1, n, "alloc") { needs_alloc = true }
      ## A bare `Result` reference in any package user source forces the base prelude. It
      ## must not be gated on `is_pkg`: a non-root package module
      ## may construct `Result` even when the package root has no std/alloc reference. A user declaration
      ## is recorded before the post-scan veto, so forward references and the self-host's own Result stay
      ## declaration-owned rather than pulling a duplicate shipped module.
      ## The reference is WORD-BOUNDARY matched on BOTH sides (issue #393 residual item 2). The leading
      ## guard was always there; the trailing one was not, so an identifier that merely BEGINS with the
      ## scanned word fired the trigger. A dead, never-read top-level binding then decided whether an
      ## unrelated program compiled: `assert(1 == 1)` + `min(u64, 42, 77)` is refused as unbound, and the
      ## same file with `Result_marker_unused := 0` prepended builds and runs — the two names it needs
      ## come from the base prelude that the accidental prefix match pulled in. The same hole was in the
      ## `Option` trigger below. Both are closed here; the qualified and applied spellings a real use
      ## writes (`Result(T, E)`, `Result::Ok`, `Result.Err`, `Result :=`) all end at a non-identifier
      ## byte and keep firing. Measured cost before the change, over `package.al` plus every tracked
      ## `src/`, `lib/` and `test/` source (2114 compilation units with a census summary, 12 manifest
      ## reject fixtures that never reach this scan and contain neither word): 885 `Result` and 757
      ## `Option` hits already carried a trailing boundary, and ZERO fired only by prefix match — so no
      ## file in the tree changes the prelude it receives, and the TOOL-1 input set is untouched.
      ## The root module of a package was never read here, and is judged by `names` alone: a word it binds
      ## itself is no reason to load anything.
      if is_lib == false and is_root_file == false and (i == 0 or amb_idc(bytes(src)[i - 1]) == false) {
        if amb_lit_at(src, i, n, "Result :=") { has_result_decl = true }
        if amb_lit_at(src, i, n, "Result") and (i + 6 >= n or amb_idc(bytes(src)[i + 6]) == false) { needs_result = true }
      }
      ## The bare OVERFLOW-POLICY family (`wrapping_`/`saturating_`/`checked_`/`overflowing_`,
      ## Concurrency §6.3, defined for all eight integer types in `lib/base/num.al`) — a program using
      ## them WITHOUT Option/Result must still pull the base prelude that carries num.al. This trigger
      ## carried two faults at once (issue #514):
      ##   * `checked_` was NAMED BY THIS COMMENT and missing from the disjunction, so a program whose
      ##     only prelude need was `checked_*` got no prelude at all and `check: unbound name`. It
      ##     appeared to work only when the source ALSO spelled `Option` (the family's own result type)
      ##     and so tripped the NEIGHBOURING `Option` trigger below — the #393 class, where a program's
      ##     meaning depends on an incidental spelling elsewhere in the file.
      ##   * the whole trigger sat under `is_pkg == false`, so NO bare overflow op resolved in a
      ##     manifest build, for any of the four prefixes. §6.3 makes the family "available EVERYWHERE
      ##     (no grant)" and a package module is a user program, so the gate is dropped here; it stays
      ##     on the `struct`/`enum` trigger below alone. Measured safe for the
      ##     TOOL-1 input set: NO `src/` source carries any of the four prefixes at a TOKEN BOUNDARY —
      ##     every occurrence is inside a `##` comment, inside a string literal, or in the interior of
      ##     a longer identifier (`unchecked_mode`, `rv_unchecked_init_unsigned`), and the comment and
      ##     string skips below plus the `amb_idc` boundary guard already exclude all three. The
      ##     self-host manifest build therefore sets nothing here and the fixpoint GAS is byte-identical.
      ## The prefix match stays open-ended (no trailing boundary check), exactly like the three prefixes
      ## it joins: an identifier such as `checked_total` over-triggers and injects a prelude the program
      ## never calls, which DCE drops, whereas an under-trigger REJECTS A VALID PROGRAM.
      if is_lib == false and is_root_file == false and (i == 0 or amb_idc(bytes(src)[i - 1]) == false) {
        if amb_lit_at(src, i, n, "wrapping_") or amb_lit_at(src, i, n, "saturating_") or amb_lit_at(src, i, n, "checked_") or amb_lit_at(src, i, n, "overflowing_") { needs_alloc = true }
      }
      ## A SINGLE FILE keeps its old triggers for the types and the arena: the bare word, bound or not. A
      ## package asks `names` for them (below), as every program does for `assert`, `min`, `max`, `clamp` and
      ## `char`, which had no trigger at all (#642, #1244).
      if is_lib == false and is_pkg == false and (i == 0 or amb_idc(bytes(src)[i - 1]) == false) {
        if amb_word_at(src, i, n, "Option") or amb_word_at(src, i, n, "Arena") { needs_alloc = true }
        if amb_word_at(src, i, n, "arena_over") or amb_word_at(src, i, n, "AllocError") { needs_alloc = true }
        ## `u128` and a bare `uint(` (TYP-10) live in one module; a local `uint :=` vetoes the second.
        if amb_word_at(src, i, n, "u128") { needs_u128 = true }
        if amb_lit_at(src, i, n, "uint(") { needs_uint = true }
        if amb_lit_at(src, i, n, "uint :=") { has_uint_decl = true }
        ## a bare `Slice(…)` (Stdlib §3.5) → `lib/base/slice.al`; a local `Slice :=` vetoes it.
        if amb_lit_at(src, i, n, "Slice(") { needs_slice = true }
        if amb_lit_at(src, i, n, "Slice :=") { has_slice_decl = true }
      }
      ## The derive trigger keeps its single-file gate: every package declares a `struct` or an `enum`,
      ## the compiler's own first of all, so the word alone does not say that a comparison needs it.
      if is_lib == false and is_pkg == false and (i == 0 or amb_idc(bytes(src)[i - 1]) == false) {
        ## a `struct`/`enum` DECLARATION (word boundary) → the aggregate types that a bare aggregate
        ## comparison can lower to `base::derive::eq`/`lt` — inject `derive` (harmless when uncalled).
        if amb_lit_at(src, i, n, "struct") and (i + 6 >= n or amb_idc(bytes(src)[i + 6]) == false) { needs_derive = true }
        if amb_lit_at(src, i, n, "enum") and (i + 4 >= n or amb_idc(bytes(src)[i + 4]) == false) { needs_derive = true }
      }
      if c == 35 and i + 1 < n and bytes(src)[i + 1] == 35 {
        while i < n and bytes(src)[i] != 10 { i = i + 1 }            ## `##` comment → EOL
      } else if c == 34 {
        i += 1                                                     ## `"…"` string
        while i < n and bytes(src)[i] != 34 {
          if bytes(src)[i] == 92 { i = i + 2 } else { i = i + 1 }
        }
        i += 1
      } else {
        mut boundary := true
        if i > 0 { boundary = amb_idc(bytes(src)[i - 1]) == false }
        mut rl : usize = 0
        if boundary {
          if amb_lit_at(src, i, n, "alloc") { rl = 5 }
          else if amb_lit_at(src, i, n, "std") { rl = 3 }
          else if amb_lit_at(src, i, n, "base") { rl = 4 }
        }
        if rl > 0 {
          p := i + rl
          if p + 1 < n and bytes(src)[p] == 58 and bytes(src)[p + 1] == 58 {       ## root `::`
            s := p + 2
            mut e := s
            while e < n and amb_idc(bytes(src)[e]) { e = e + 1 }
            ## a SECOND `::` after the sub ident → a 3-segment submodule path; a 2-seg alias
            ## (`X := alloc::vec`) injects only in a single-file compile (`is_pkg == false`).
            mut do_inject := false
            if e > s and e + 1 < n and bytes(src)[e] == 58 and bytes(src)[e + 1] == 58 { do_inject = true }
            if e > s and is_pkg == false and do_inject == false { do_inject = true }
            if do_inject {
              ## build `<libdir>/<tier>/<sub>.al` via push (no `if`-valued str bind)
              mut pbuf := rt::strbuf(a, libdir.len + 64)
              k0 := rt::push_str(pbuf, libdir)
              k1 := rt::push_byte(pbuf, 47)
              if rl == 5 { ka := rt::push_str(pbuf, "alloc") } else if rl == 4 { kb := rt::push_str(pbuf, "base") } else { ks := rt::push_str(pbuf, "std") }
              k2 := rt::push_byte(pbuf, 47)
              k3 := rt::push_str(pbuf, str_at(sptr + s, e - s))
              k4 := rt::push_str(pbuf, ".al")
              lib_path := str_at(pbuf.data, pbuf.len)
              if line_in_set(seen, lib_path) == false {
                kp := rt::push_str(seen, lib_path)
                kn := rt::push_byte(seen, 10)
                if path_exists(a, lib_path) {
                  kr := rt::push_str(result, lib_path)
                  krn := rt::push_byte(result, 10)
                  lsrc := read_proc(a, cstr(a, lib_path), 524288)
                  qp := rt::vec_push(sq, unchecked bitcast(usize, lsrc.ptr))
                  ql := rt::vec_push(sq, lsrc.len)
                }
              }
            }
          }
        } else if is_lib and boundary {
          ## BARE module reference inside an injected LIB file — `<mod>::<name>` with NO `alloc`/`std`
          ## tier (e.g. `string.al`'s `strbuf::StrBuf` / `strbuf::strbuf(…)`). Try each tier's
          ## `lib/<tier>/<mod>.al`; `path_exists` filters non-module heads (`Option::`/`Result::`/
          ## `Arch::` → no such file, no injection). This closes the ambient `alloc::string` gap
          ## (String is a thin layer over `strbuf::StrBuf`). NOT run for USER/`src/` sources → the
          ## self-host build (bare `rt::`/`ast::` everywhere, none with a lib file) injects nothing.
          mut me := i
          while me < n and amb_idc(bytes(src)[me]) { me = me + 1 }
          if me > i and me + 1 < n and bytes(src)[me] == 58 and bytes(src)[me + 1] == 58 {
            modname := str_at(sptr + i, me - i)
            for ti in 0..3 {
              mut mbuf := rt::strbuf(a, libdir.len + 64)
              m0 := rt::push_str(mbuf, libdir)
              m1 := rt::push_byte(mbuf, 47)
              if ti == 0 { ma := rt::push_str(mbuf, "alloc") } else { if ti == 1 { ms := rt::push_str(mbuf, "std") } else { mbb := rt::push_str(mbuf, "base") } }
              m2 := rt::push_byte(mbuf, 47)
              m3 := rt::push_str(mbuf, modname)
              m4 := rt::push_str(mbuf, ".al")
              mod_path := str_at(mbuf.data, mbuf.len)
              if line_in_set(seen, mod_path) == false {
                mp := rt::push_str(seen, mod_path)
                mn := rt::push_byte(seen, 10)
                if path_exists(a, mod_path) {
                  mr := rt::push_str(result, mod_path)
                  mrn := rt::push_byte(result, 10)
                  msrc := read_proc(a, cstr(a, mod_path), 524288)
                  mqp := rt::vec_push(sq, unchecked bitcast(usize, msrc.ptr))
                  mql := rt::vec_push(sq, msrc.len)
                }
              }
            }
          }
        } else if boundary and is_lib == false {
          ## BARE-PRELUDE trigger (§5): a bare `print(…)` / `println(…)` call in USER source is the
          ## specified spelling of `std::fmt::print` (Functions §7.1) — the 3-segment scan above only
          ## reaches the qualified `std::fmt::print`. When the bare form is used, inject `std/fmt.al`;
          ## its own `std::io::`/`print_one` refs pull `io` + the base closure transitively. A `print`
          ## PRECEDED by `::` (a qualified `…::print`) is already handled above, so require the ident be
          ## a call (`(` follows). Dormant for the self-host build — `src/` makes no bare `print` call
          ## (only `rt::`/`::print` helpers), so nothing is injected and the TOOL-1 fixpoint is unaffected.
          mut pe := i
          while pe < n and amb_idc(bytes(src)[pe]) { pe = pe + 1 }
          pv := str_at(sptr + i, pe - i)
          if is_root_file == false and (pv == "print" or pv == "println") {
            mut pj := pe
            while pj < n and (bytes(src)[pj] == 32 or bytes(src)[pj] == 9) { pj = pj + 1 }
            if pj < n and bytes(src)[pj] == 40 {                     ## a call — `(` follows
              mut fbuf := rt::strbuf(a, libdir.len + 32)
              f0 := rt::push_str(fbuf, libdir)
              f1 := rt::push_str(fbuf, "/std/fmt.al")
              fmt_path := str_at(fbuf.data, fbuf.len)
              if line_in_set(seen, fmt_path) == false {
                fp := rt::push_str(seen, fmt_path)
                fpn := rt::push_byte(seen, 10)
                if path_exists(a, fmt_path) {
                  fr := rt::push_str(result, fmt_path)
                  frn := rt::push_byte(result, 10)
                  fsrc := read_proc(a, cstr(a, fmt_path), 524288)
                  fqp := rt::vec_push(sq, unchecked bitcast(usize, fsrc.ptr))
                  fql := rt::vec_push(sq, fsrc.len)
                }
              }
            }
          }
          ## BARE-PRELUDE trigger for `exit(code)` — the base process control (`lib/base/process.al`:
          ## `exit(code) -> Never`, a raw `exit_group` syscall). A freestanding program's `_start` calls
          ## it to terminate; it is base-tier (bare name), so the qualified scan misses it — inject
          ## `base/process.al` when a bare `exit(` call appears in USER source. Self-contained (no `::`
          ## deps). Dormant for `src/` (its only `exit(` occurrences are in comments → skipped) → the
          ## TOOL-1 fixpoint is unaffected. An `exit` in `package.al` is the driver's to answer
          ## (`driver::d_manifest_root_process`), with `process.al` alone.
          if pv == "exit" and is_root_file == false {
            mut ej := pe
            while ej < n and (bytes(src)[ej] == 32 or bytes(src)[ej] == 9) { ej = ej + 1 }
            if ej < n and bytes(src)[ej] == 40 {                     ## a call — `(` follows
              mut ebuf := rt::strbuf(a, libdir.len + 32)
              eb0 := rt::push_str(ebuf, libdir)
              eb1 := rt::push_str(ebuf, "/base/process.al")
              proc_path := str_at(ebuf.data, ebuf.len)
              if line_in_set(seen, proc_path) == false {
                epp := rt::push_str(seen, proc_path)
                epn := rt::push_byte(seen, 10)
                if path_exists(a, proc_path) {
                  epr := rt::push_str(result, proc_path)
                  eprn := rt::push_byte(result, 10)
                  esrc := read_proc(a, cstr(a, proc_path), 524288)
                  eqp := rt::vec_push(sq, unchecked bitcast(usize, esrc.ptr))
                  eql := rt::vec_push(sq, esrc.len)
                }
              }
            }
          }
        }
        i += 1
      }
    }
  }
  ## A program that declares its own `Result` does not ask for the prelude by that word. When something
  ## else asks for the closure, the shipped type comes with it all the same: the library's own code is
  ## written against it, and each name resolves from the module that writes it (Modules §3).
  if has_result_decl { needs_result = false }
  if needs_result { needs_alloc = true }
  if is_pkg {
    if (uses & (AMB_OPTION | AMB_RESULT | AMB_ARENA | AMB_ALLOC_ERROR | AMB_ARENA_OVER | AMB_SLICE | AMB_POLICY)) != 0 { needs_alloc = true }
    if (uses & (AMB_U128 | AMB_UINT)) != 0 { needs_u128 = true }
    ## Types that only stand in type positions: not if the program binds a name the prelude declares.
    if not needs_alloc and not needs_u128 and amb_without(names.weak, names.bound) != 0 {
      needs_alloc = not amb_prelude_name_bound(a, sq, user_q_end, libdir, "assert\nresult\noption\nalloc\nslice\ncmp\nnum\nderive\nu128\n", false)
    }
  }
  ## TYP-10: fold the `uint(` trigger into `needs_u128` (same module), vetoed by a local `uint` decl.
  if has_uint_decl { needs_uint = false }
  if needs_uint { needs_u128 = true }
  ## Stdlib §3.5: a bare `Slice(` needs the base closure (bi==4 = `lib/base/slice.al`), which is the
  ## same closure `needs_alloc` pulls — vetoed by a file-local `Slice :=` type-function.
  if has_slice_decl { needs_slice = false }
  if needs_slice { needs_alloc = true }
  ## PRELUDE (base tier) injection. The 3-segment scan above reaches only `std::x::`/`alloc::x::`
  ## paths; the base tier is referenced by BARE names (`Result`, `Option`, `Arena`, `allocate`,
  ## `get`, …), so it is not discoverable by that scan. When ANY std/alloc module was injected,
  ## PREPEND the core base modules it may rest on — the linkable prelude closure
  ## {assert, result, option, alloc}. (The overload-heavy `cmp`/`num` + the comptime-derive
  ## `derive` are deliberately NOT prepended — the lean lower does not yet emit distinct labels
  ## for a module's same-name overloads, so co-compiling `cmp` duplicates `cmp__lt`. A program
  ## needing those pulls them in explicitly for now.) Generic base fns (`allocate`/`get`/`buf_ptr`)
  ## emit only when instantiated, so an io-only program injects the prelude with zero dead calls.
  ## Gated on a non-empty result → the self-host build (no std/alloc refs) injects nothing, so the
  ## TOOL-1 fixpoint is unaffected.
  ## A module that rests on no other (`assert`, `cmp`, `derive`) is injected alone when nothing asks for the
  ## closure: a program that merely compares aggregates, or calls `max`, does not pull the rest.
  ## Self-host: `needs_derive` is is_pkg-gated false and nothing else fires → nothing is injected.
  closure := result.len != 0 or needs_alloc or needs_u128
  if not (closure or needs_derive or needs_assert or needs_cmp or needs_char) { return str_at(result.data, 0) }
  mut pre := rt::strbuf(a, 1048576)
  ## The base closure {assert, result, option, alloc, slice, cmp, num, derive} + the `u128`/`uint(N)`
  ## prelude recipe (Types §7 / TYP-10, `lib/base/u128.al`). bi==8 = `u128`; a program
  ## referencing `u128` by bare name or instantiating a bare `uint(` pulls it here (like
  ## `Option`/`Result` pull the base closure). Each is path-checked, so an absent file is skipped.
  ## Generic base fns emit only when instantiated (DCE), so an unused module is inert.
  mut bi := 0
  while bi < 9 {
    mut nb := rt::strbuf(a, libdir.len + 32)
    kd := rt::push_str(nb, libdir)
    ks := rt::push_str(nb, "/base/")
    if bi == 0 { kn := rt::push_str(nb, "assert") }
    else if bi == 1 { kn := rt::push_str(nb, "result") }
    else if bi == 2 { kn := rt::push_str(nb, "option") }
    else if bi == 3 { kn := rt::push_str(nb, "alloc") }
    ## `slice` — `Slice(T)` (the view type `as_slice`/`index_range` RETURN) + its algorithms
    ## (`len`/`first`/`reduce`/`sort`/…). Referenced by BARE names from `alloc::vec`, so the 3-seg
    ## scan misses it; part of the linkable base closure. No same-name overloads (co-compiles
    ## cleanly); its generic fns emit only when instantiated (an unused `reduce` stays dormant).
    else if bi == 4 { kn := rt::push_str(nb, "slice") }
    ## `cmp`/`num` — `min`/`max`/`clamp` + the library `lt`/`eq`/arithmetic operators. Their operators
    ## are same-name-per-type OVERLOADS (all `cmp__lt`/`num__+` etc.), but the lean lower uses BUILT-IN
    ## operators so none is reached → DEAD-CODE ELIMINATION drops every unused overload before emission
    ## (no duplicate-label collision); `min`/`max`/`clamp` are generic (emit per instantiated type).
    else if bi == 5 { kn := rt::push_str(nb, "cmp") }
    else if bi == 6 { kn := rt::push_str(nb, "num") }
    ## `derive` — the comptime-derive `eq`/`lt`/`hash` (generic over any T, §5.4). Formerly excluded
    ## (its per-type overloads collided on one label); the per-signature overload mangling now emits
    ## distinct labels, and its generic derives emit only when instantiated (DCE), so it co-compiles
    ## cleanly. Needed by `alloc::hashmap` (`hash(key)`/`eq`) and any comptime-derived container.
    else if bi == 7 { kn := rt::push_str(nb, "derive") }
    ## `u128` (Types §7 wider-than-native integer; TYP-10) — the generalized `uint(N)`
    ## recipe (`uint := fn(comptime N : u64) -> type { struct { words : [u64; N/64] } }`, the
    ## `u128 ≡ uint(128)` alias, and the full `@inline` generic-operator set); injected when a
    ## program references `u128` by bare name or instantiates a bare `uint(`.
    else { kn := rt::push_str(nb, "u128") }
    ke := rt::push_str(nb, ".al")
    bpath := str_at(nb.data, nb.len)
    ## Skip a base module already injected explicitly via a `base::<mod>::` reference (the `base`
    ## root, rl==4) — it is already in `result`/`seen`; re-adding it here would DUPLICATE the module.
    mut skip_base := not closure
    if bi == 0 and needs_assert { skip_base = false }
    if bi == 5 and needs_cmp { skip_base = false }
    if bi == 7 and needs_derive { skip_base = false }
    if skip_base == false and path_exists(a, bpath) and line_in_set(seen, bpath) == false {
      kp := rt::push_str(pre, bpath)
      kpn := rt::push_byte(pre, 10)
    }
    bi += 1
  }
  char_path := cat2(a, libdir, "/base/char.al")
  if needs_char and path_exists(a, char_path) and line_in_set(seen, char_path) == false {
    kc := rt::push_str(pre, char_path)
    kcn := rt::push_byte(pre, 10)
  }
  kr := rt::push_str(pre, str_at(result.data, result.len))
  str_at(pre.data, pre.len)
}

## TOOL-6 1c-γ opt-in: is `ALATYR_OSPLIT=1` set? When true, the build hands the compiler a span buffer
## and `link_exe_split` assembles the per-module `.o` split; otherwise (the DEFAULT) the whole build takes
## the proven single-`.s` path (span recording off, one `as`+`ld`), so the fixpoint + every ordinary build
## are byte-for-byte the pre-split behaviour. The split path currently trips a self-host-lower codegen
## fault under some allocation layouts (a transient buffer bleeds into a live StrBuf header → "rt: StrBuf
## overflow"); it stays behind this flag until that root cause is fixed. Scans NUL-separated
## /proc/self/environ with the same byte-index loop `lower::ra_env_init` uses (NO early return inside the
## loop — that mis-lowers to a layout-dependent stack corruption in the lean lower); returns via a flag.
## This probe allocates both the path C-string and the full environment buffer on `a`. The caller owns
## that arena and immediately uses its advanced offset for the optional span buffer and compilation;
## `in` would pass a three-word copy and discard those bumps on return. `in out` is therefore required
## by Functions §2.1–§2.3/§4.1: the probe mutates the caller's place, while its boolean result remains
## only the flag decision. This fixes ownership propagation; it does NOT enable or repair split codegen.
osplit_on := fn(in out a : rt::Arena) -> bool {
  ## read the FULL environ. A large (nix) environ is ~25 KB; the old single 8 KB read MISSED
  ## `ALATYR_OSPLIT=1` whenever it landed past byte 8191 (e.g. run under `env`/gdb/setarch, which
  ## enlarge/reorder environ) → the flag went undetected → the split silently fell back to a single-`.s`
  ## build. `read_proc` loops until EOF and a 256 KB cap covers any realistic environ. (This was NOT the
  ## split codegen fault — it was this env-read truncation; a correct fallback, but the flag was ignored.)
  env := read_proc(a, cstr(a, "/proc/self/environ"), 2097152)
  mut found := false
  mut i : usize = 0
  while i < env.len and (not found) {
    ## match `ALATYR_OSPLIT=1` (A L A T Y R _ O S P L I T = 1 → 15 bytes).
    if i + 15 <= env.len and bytes(env)[i] == 65 and bytes(env)[i + 1] == 76 and bytes(env)[i + 2] == 65 and bytes(env)[i + 3] == 84 and bytes(env)[i + 4] == 89 and bytes(env)[i + 5] == 82 and bytes(env)[i + 6] == 95 and bytes(env)[i + 7] == 79 and bytes(env)[i + 8] == 83 and bytes(env)[i + 9] == 80 and bytes(env)[i + 10] == 76 and bytes(env)[i + 11] == 73 and bytes(env)[i + 12] == 84 and bytes(env)[i + 13] == 61 and bytes(env)[i + 14] == 49 {
      found = true
    }
    if not found {
      while i < env.len and bytes(env)[i] != 0 { i = i + 1 }
      i = i + 1
    }
  }
  found
}

## The process's CURRENT WORKING DIRECTORY, read from the kernel symlink `/proc/self/cwd` (there is
## no `getcwd` in the lean `rt` syscall set, and `/proc/self/exe` is read the same way by `lib_dir`).
## Returns "." when the link cannot be read — the diagnostic then still names a real (relative) place.
cwd_dir := fn(in out a : rt::Arena) -> str {
  cc := cstr(a, "/proc/self/cwd")
  mut buf := rt::strbuf(a, 8192)
  r := rt::sys_readlink(89, cc, rt::sb_addr(buf), 8000)
  if r <= 0 { return "." }
  return str_at(buf.data, unchecked bitcast(usize, r))
}

## TOOL-14 discovery: search package.al from the current directory upward to the filesystem root. The
## returned path is the actual manifest path, so all later package-root-relative readers use the same
## root regardless of the shell directory from which the command was launched.
discover_manifest := fn(in out a : rt::Arena) -> str {
  mut dir := cwd_dir(a)
  mut done := false
  mut found := ""
  while done == false {
    mut cb := rt::strbuf(a, dir.len + 24)
    rt::push_str(cb, dir)
    if dir != "/" { rt::push_byte(cb, 47) }
    rt::push_str(cb, "package.al")
    candidate := str_at(cb.data, cb.len)
    if path_exists(a, candidate) {
      found = candidate
      done = true
    } else {
      parent := parent_dir(dir)
      if parent == dir {
        done = true
      } else {
        dir = parent
      }
    }
  }
  found
}

## A package-aware command was given NO input at all: TOOL-14 requires a Config diagnostic after the
## upward discovery walk finds no package.al. This must not fall through to an empty file list, which
## would emit a lone `_start` wrapper calling a main nothing defines and surface as an ld error about a
## symbol the user never wrote.
no_input_diag := fn(in out a : rt::Arena, what : str) -> usize {
  cw := cwd_dir(a)
  mut b := rt::strbuf(a, 8192)
  k0 := rt::push_str(b, "alatyr: ")
  k1 := rt::push_str(b, what)
  k2 := rt::push_str(b, ": config: no discoverable package.al and no file list (searched upward from ")
  k3 := rt::push_str(b, cw)
  k4 := rt::push_str(b, ")\n")
  kf := diag_flush(b, 2)
  if kf != 0 { return kf }
  return 40
}

## TOOL-14's other invocation-level Config diagnostic. A manifest and a bare file list answer different
## questions about the package root, so accepting both would make source_dir, dependencies and the
## artifact name depend on argument order. Keep the message at the CLI boundary; there is no manifest
## span to locate for a conflict between two invocation forms.
cli_config_diag := fn(in out a : rt::Arena, msg : str) -> usize {
  mut b := rt::strbuf(a, msg.len + 64)
  k0 := rt::push_str(b, "alatyr: config: ")
  k1 := rt::push_str(b, msg)
  k2 := rt::push_byte(b, 10)
  kf := diag_flush(b, 2)
  if kf != 0 { return kf }
  return 40
}

## TOOL-14 — an argument that is neither a command nor a recognized flag must be diagnosed at the
## invocation boundary. It has no source span, so name the argument in the invocation-level Config
## diagnostic and stop before source-path discovery can reinterpret it.
cli_unknown_arg_diag := fn(in out a : rt::Arena, arg : str) -> usize {
  mut b := rt::strbuf(a, arg.len + 96)
  k0 := rt::push_str(b, "alatyr: config: unrecognised command or flag `")
  k1 := rt::push_str(b, arg)
  k2 := rt::push_str(b, "`")
  k3 := rt::push_byte(b, 10)
  kf := diag_flush(b, 2)
  if kf != 0 { return kf }
  return 40
}

## `--target <name>` beside a bare file list, whose synthesized package has no named target.
cli_bare_target_diag := fn(in out a : rt::Arena, name : str) -> usize {
  mut b := rt::strbuf(a, name.len + 160)
  k0 := rt::push_str(b, "--target `")
  k1 := rt::push_str(b, name)
  k2 := rt::push_str(b, "` names no target: a bare file list has one, unnamed, for the host; name targets in a package.al")
  msg := str_at(b.data, b.len)
  cli_config_diag(a, msg)
}

## A verb that emits or formats ONE source file, given another argument after it (TOOL-14): it would read
## the first and say nothing about the rest.
cli_extra_arg_diag := fn(in out a : rt::Arena, verb : str, arg : str) -> usize {
  mut b := rt::strbuf(a, verb.len + arg.len + 64)
  k0 := rt::push_byte(b, 96)
  k1 := rt::push_str(b, verb)
  k2 := rt::push_str(b, "` takes one source file, not also `")
  k3 := rt::push_str(b, arg)
  k4 := rt::push_byte(b, 96)
  msg := str_at(b.data, b.len)
  cli_config_diag(a, msg)
}

## The input facts collected while scanning package-command options. They stay scalar/string facts at
## the run_cli boundary, avoiding a temporary record whose copyback would be fragile in the self-host
## lower. The manifest path is published as pointer/length facts into the command-line arena.
mut CLI_MANIFEST_COUNT := 0
mut CLI_MANIFEST_P := 0
mut CLI_MANIFEST_N := 0
mut CLI_INPUT_COUNT := 0
mut CLI_INPUT_FIRST := 0
mut CLI_TARGET_DIR_COUNT := 0
mut CLI_TARGET_DIR_P := 0
mut CLI_TARGET_DIR_N := 0
mut CLI_OUT_COUNT := 0
mut CLI_OUT_P := 0
mut CLI_OUT_N := 0
mut CLI_TARGET_SELECT_COUNT : usize = 0
mut CLI_TARGET_SELECT_P : usize = 0
mut CLI_TARGET_SELECT_N : usize = 0
mut CLI_TARGET_SELECT_ALL : bool = false
mut CLI_BUILD_PLAN := false
mut CLI_QUIET := false
mut CLI_VERBOSE := false
mut CLI_VENDOR_DIR_COUNT := 0
mut CLI_OPTION_BAD := false
mut CLI_UNKNOWN_OPTION_P := 0
mut CLI_UNKNOWN_OPTION_N := 0

## Scan the source/options portion of a package-aware command. Profiles may be in the leading selector
## position (run_cli already advances over those), but skipping them here too keeps `--manifest` valid
## after a profile. Runtime argv after `run --` is excluded by the caller's `path_n` bound.
scan_cli_inputs := fn(cmd : str, fi : usize, n : usize) {
  CLI_MANIFEST_COUNT = 0
  CLI_MANIFEST_P = 0
  CLI_MANIFEST_N = 0
  CLI_INPUT_COUNT = 0
  CLI_INPUT_FIRST = n
  CLI_TARGET_DIR_COUNT = 0
  CLI_TARGET_DIR_P = 0
  CLI_TARGET_DIR_N = 0
  CLI_OUT_COUNT = 0
  CLI_OUT_P = 0
  CLI_OUT_N = 0
  CLI_TARGET_SELECT_COUNT = 0
  CLI_TARGET_SELECT_P = 0
  CLI_TARGET_SELECT_N = 0
  CLI_TARGET_SELECT_ALL = false
  CLI_BUILD_PLAN = false
  CLI_QUIET = false
  CLI_VERBOSE = false
  CLI_VENDOR_DIR_COUNT = 0
  CLI_OPTION_BAD = false
  CLI_UNKNOWN_OPTION_P = 0
  CLI_UNKNOWN_OPTION_N = 0
  mut i := fi
  while i < n {
    x := arg_at(cmd, i)
    if x == "--manifest" {
      CLI_MANIFEST_COUNT += 1
      if i + 1 < n {
        ma := arg_at(cmd, i + 1)
        CLI_MANIFEST_P = unchecked bitcast(usize, ma.ptr)
        CLI_MANIFEST_N = ma.len
        i += 2
      } else {
        CLI_OPTION_BAD = true
        i += 1
      }
    } else if x == "--target-dir" {
      CLI_TARGET_DIR_COUNT += 1
      if i + 1 < n {
        td := arg_at(cmd, i + 1)
        CLI_TARGET_DIR_P = unchecked bitcast(usize, td.ptr)
        CLI_TARGET_DIR_N = td.len
        i += 2
      } else {
        CLI_OPTION_BAD = true
        i += 1
      }
    } else if x == "-o" and CLI_INPUT_COUNT == 0 {
      ## #1975 — `-o <path>` names the artifact's complete path (Tooling §4, TOOL-10/13). Only in the
      ## option position before the file list: whether options may follow it is not settled by the
      ## spec, so a trailing `-o` stays the unrecognised-flag diagnostic of the `else` arm below.
      CLI_OUT_COUNT += 1
      if i + 1 < n {
        oa := arg_at(cmd, i + 1)
        ## unchecked-ok: the argument's byte base, for the `str_at` view the build reads back.
        CLI_OUT_P = unchecked bitcast(usize, oa.ptr)
        CLI_OUT_N = oa.len
        i += 2
      } else {
        CLI_OPTION_BAD = true
        i += 1
      }
    } else if x == "--target" {
      CLI_TARGET_SELECT_COUNT += 1
      CLI_TARGET_SELECT_ALL = false
      if i + 1 < n {
        ts := arg_at(cmd, i + 1)
        CLI_TARGET_SELECT_P = unchecked bitcast(usize, ts.ptr)
        CLI_TARGET_SELECT_N = ts.len
        if ts == "all" { CLI_TARGET_SELECT_ALL = true }
        i += 2
      } else {
        CLI_OPTION_BAD = true
        i += 1
      }
    } else if x == "--plan" {
      CLI_BUILD_PLAN = true
      i += 1
    } else if x == "--quiet" or x == "-q" {
      CLI_QUIET = true
      i += 1
    } else if x == "--verbose" or x == "-v" {
      CLI_VERBOSE = true
      i += 1
    } else if x == "--vendor-dir" {
      CLI_VENDOR_DIR_COUNT += 1
      if i + 1 < n { i += 2 } else { CLI_OPTION_BAD = true ; i += 1 }
    } else if x == "--release" {
      i += 1
    } else if x == "--profile" {
      if i + 1 < n { i += 2 } else { CLI_OPTION_BAD = true ; i += 1 }
    } else {
      ## A leading dash marks an option position, not a source path. Preserve the first unknown
      ## spelling so the caller can report the exact offending argument before build_paths reads it.
      if x.len > 0 and bytes(x)[0] == 45 {
        if CLI_UNKNOWN_OPTION_N == 0 {
          CLI_UNKNOWN_OPTION_P = unchecked bitcast(usize, x.ptr)
          CLI_UNKNOWN_OPTION_N = x.len
        }
      } else {
        if CLI_INPUT_COUNT == 0 { CLI_INPUT_FIRST = i }
        CLI_INPUT_COUNT += 1
      }
      i += 1
    }
  }
}

## The option grammar the argument walkers below share (Tooling §4): how many arguments the option `x`
## spans — 2 for an option that takes a value, 1 for a flag, 0 for a non-option (a source path). One
## answer, so the walkers that find the inputs cannot disagree about where an option's value ends.
cli_option_span := fn(x : str) -> usize {
  if x == "--plan" or x == "--quiet" or x == "-q" or x == "--verbose" or x == "-v" or x == "--release" { return 1 }
  if x == "--profile" or x == "--manifest" or x == "--target-dir" or x == "--target" or x == "-o" { return 2 }
  0
}

## The index after the option at `i` spanning `w` arguments; a value option with no value left spans one.
cli_option_next := fn(i : usize, w : usize, n : usize) -> usize {
  if i + w <= n { return i + w }
  i + 1
}

## The source list for a manifest-less invocation. The first listed source is the synthesized package's
## root module, and the driver convention makes the LAST module the `_start` wrapper's `main` module,
## so the root is emitted last after any additional listed modules. Option tokens are not source files.
bare_file_paths := fn(in out a : rt::Arena, cmd : str, fi : usize, n : usize) -> str {
  mut first := n
  mut i := fi
  while i < n and first == n {
    x := arg_at(cmd, i)
    w := cli_option_span(x)
    if w != 0 { i = cli_option_next(i, w, n) }
    else { first = i }
  }
  if first == n { return "" }
  mut out := rt::strbuf(a, 1048576)
  i = fi
  while i < n {
    x := arg_at(cmd, i)
    w := cli_option_span(x)
    skip := w != 0
    if skip { i = cli_option_next(i, w, n) }
    else { i += 1 }
    if skip == false {
      if i - 1 != first {
        rt::push_str(out, x)
        rt::push_byte(out, 10)
      }
    }
  }
  root := arg_at(cmd, first)
  rt::push_str(out, root)
  rt::push_byte(out, 10)
  str_at(out.data, out.len)
}

## How many non-option sources the invocation lists. Tooling §4 gives a manifest-less invocation a
## ROOT module — the first listed file — but the root/sibling relation that #516 is about is only
## observable once a SECOND file is listed. This bounded slice therefore applies the root rule to a
## multi-file bare list only; the single-file case is recorded residual scope on #516. Counted here
## the same way `cli_first_input` finds the first one, so the two can never disagree.
cli_input_n := fn(cmd : str, fi : usize, n : usize) -> usize {
  mut c : usize = 0
  mut i := fi
  while i < n {
    x := arg_at(cmd, i)
    w := cli_option_span(x)
    if w != 0 { i = cli_option_next(i, w, n) }
    else { c += 1 ; i += 1 }
  }
  c
}

## Re-read the first non-option source at the artifact boundary. Keeping this as a local span avoids
## relying on a mutable global index after the ambient prelude and dependency scans have advanced the
## caller's arena.
cli_first_input := fn(cmd : str, fi : usize, n : usize) -> str {
  mut i := fi
  while i < n {
    x := arg_at(cmd, i)
    w := cli_option_span(x)
    if w != 0 { i = cli_option_next(i, w, n) }
    else { return x }
  }
  ""
}

## `plan` has no code-generation pass that would otherwise open bare inputs. Validate every listed
## source before writing a plan, so a typo cannot yield a plausible artifact description for a file that
## does not exist. This remains an invocation-level Config diagnostic because a bare file has no
## manifest span to point at.
plan_bare_inputs_reject := fn(in out a : rt::Arena, cmd : str, fi : usize, n : usize) -> usize {
  mut i := fi
  while i < n {
    x := arg_at(cmd, i)
    w := cli_option_span(x)
    if w != 0 { i = cli_option_next(i, w, n) }
    else {
      if path_exists(a, x) == false { return cli_config_diag(a, "the input file does not exist") }
      i += 1
    }
  }
  0
}

single_path_list := fn(in out a : rt::Arena, path : str) -> str {
  mut b := rt::strbuf(a, path.len + 8)
  rt::push_str(b, path)
  rt::push_byte(b, 10)
  str_at(b.data, b.len)
}

## The default artifact for a manifest-less `build`: the synthetic Package root is the first source
## file's directory, and the artifact base is that file's stem (TOOL-11/14). This deliberately stays
## flat `target/` until the independent TOOL-13 profile/target layout lane lands.
bare_target_artifact := fn(in out a : rt::Arena, root_file : str, profile : str) -> str {
  root_dir := dir_of(root_file)
  mut tpath := "target"
  if CLI_TARGET_DIR_COUNT == 1 {
    tpath = str_at(CLI_TARGET_DIR_P, CLI_TARGET_DIR_N)
  } else if root_dir.len == 0 {
    cw := cwd_dir(a)
    if cw == "/" { tpath = "/target" } else { tpath = cat2(a, cw, "/target") }
  } else if root_dir == "/" {
    tpath = "/target"
  } else {
    slash := cat2(a, root_dir, "/")
    tpath = cat2(a, slash, "target")
  }
  tc := cstr(a, tpath)
  md := rt::sys_mkdir(83, tc, 493)
  p0 := cat2(a, tpath, "/")
  profpath := cat2(a, p0, profile)
  pc := cstr(a, profpath)
  mp := rt::sys_mkdir(83, pc, 493)
  stem := file_stem(root_file)
  slash := cat2(a, profpath, "/")
  cat2(a, slash, stem)
}

plan_push_meta := fn(in out b : rt::StrBuf, key : str, value : str) {
  rt::push_str(b, "meta")
  rt::push_byte(b, 9)
  rt::push_str(b, key)
  rt::push_byte(b, 9)
  rt::push_str(b, value)
  rt::push_byte(b, 10)
}

plan_push_artifact := fn(in out b : rt::StrBuf, target_name : str, profile : str, kind : str, path : str, install : str) {
  rt::push_str(b, "artifact")
  rt::push_byte(b, 9)
  rt::push_str(b, target_name)
  rt::push_byte(b, 9)
  rt::push_str(b, profile)
  rt::push_byte(b, 9)
  rt::push_str(b, kind)
  rt::push_byte(b, 9)
  rt::push_str(b, path)
  rt::push_byte(b, 9)
  rt::push_str(b, install)
  rt::push_byte(b, 10)
}

plan_push_dylib := fn(in out b : rt::StrBuf, target_name : str, name : str) {
  rt::push_str(b, "dylib")
  rt::push_byte(b, 9)
  rt::push_str(b, target_name)
  rt::push_byte(b, 9)
  rt::push_str(b, name)
  rt::push_byte(b, 10)
}

## Emit one selected target's deterministic TOOL-20 plan. `plan` deliberately stops before the first
## code-generation call: `build_paths` has already resolved the package graph, while this function only
## derives records and writes plan.tsv. The target directory helper may create the destination folders,
## but no `.s`, `.o`, executable or compiler cache is produced by this command.
write_build_plan := fn(in out a : rt::Arena, pkg_al : str, root_file : str, is_pkg : bool, profile : str) -> usize {
  mut target_name := ""
  mut package_version := ""
  mut kind := "executable"
  mut arch := "x86_64"
  mut os := "linux"
  mut env := "gnu"
  mut container := "elf"
  mut hermetic := "yes"
  mut artifact_name := ""
  mut plan_path := ""
  if is_pkg {
    rec := manifest_target_record(a, pkg_al)
    nwi := mf_find_word(rec, 0, "name")
    if nwi >= 0 { target_name = mf_quoted(rec, usize(nwi), 4) }
    package_version = manifest_field(a, pkg_al, "version")
    kind = manifest_target_kind(a, pkg_al)
    arch = manifest_target_projection(a, pkg_al, "arch")
    os = manifest_target_projection(a, pkg_al, "os")
    env = manifest_target_projection(a, pkg_al, "env")
    container = manifest_target_projection(a, pkg_al, "container")
    if manifest_any_dynamic(a, pkg_al) { hermetic = "no" }
    artifact_name = manifest_plan_artifact_name(a, pkg_al)
    probe := manifest_target_artifact(a, pkg_al, artifact_name, profile)
    pdir := dir_of(probe)
    ps := cat2(a, pdir, "/")
    plan_path = cat2(a, ps, "plan.tsv")
  } else {
    if root_file.len == 0 { return cli_config_diag(a, "the bare file list is empty") }
    artifact_name = file_stem(root_file)
    probe0 := bare_target_artifact(a, root_file, profile)
    pdir0 := dir_of(probe0)
    ps0 := cat2(a, pdir0, "/")
    plan_path = cat2(a, ps0, "plan.tsv")
  }
  mut machine := "Linux"
  if os == "windows" { machine = "Windows" }
  else if os == "macos" { machine = "Darwin" }
  else if os == "freebsd" { machine = "FreeBSD" }
  mut plan := rt::strbuf(a, 524288)
  plan_push_meta(plan, "arch", arch)
  plan_push_meta(plan, "container", container)
  plan_push_meta(plan, "env", env)
  plan_push_meta(plan, "hermetic", hermetic)
  plan_push_meta(plan, "machine", machine)
  plan_push_meta(plan, "os", os)
  plan_push_meta(plan, "package-version", package_version)
  plan_push_meta(plan, "plan-version", "1")
  plan_push_meta(plan, "profile", profile)
  plan_push_meta(plan, "toolchain", "as,ld")
  if kind != "source" {
    mut rel0 := cat2(a, profile, "/")
    if is_pkg and manifest_target_count(a, pkg_al) > 1 {
      target_rel := cat2(a, target_name, "/")
      rel0 = cat2(a, target_rel, rel0)
    }
    rel := cat2(a, rel0, artifact_name)
    mut install := ""
    if kind == "executable" { install = cat2(a, "bin/", artifact_name) }
    else if kind == "static_lib" or kind == "shared_lib" { install = cat2(a, "lib/", artifact_name) }
    plan_push_artifact(plan, target_name, profile, kind, rel, install)
  }
  if is_pkg and kind != "source" {
    dyns := manifest_dynamic_lib_names(a, pkg_al)
    mut dyn_seen := rt::strbuf(a, dyns.len + 16)
    mut i : usize = 0
    while i < dyns.len {
      mut e := i
      while e < dyns.len and bytes(dyns)[e] != 10 { e += 1 }
      if e > i {
        nm := str_at(unchecked bitcast(usize, dyns.ptr) + i, e - i)
        if line_in_set(dyn_seen, nm) == false {
          rt::push_str(dyn_seen, nm)
          rt::push_byte(dyn_seen, 10)
          plan_push_dylib(plan, target_name, nm)
        }
      }
      i = e + 1
    }
  }
  w := rt::write_file(cstr(a, plan_path), rt::sb_addr(plan), plan.len)
  if w != 0 { tool_error("alatyr: cannot write plan.tsv"); return 10 }
  0
}

## Append `extra` to the cmdline blob `cmd` as ONE more NUL-terminated argument field, returning the
## new blob. `/proc/self/cmdline` is "prog\0arg1\0…\0" (a trailing NUL after the last arg), so the
## result is byte-for-byte the blob the kernel would have produced had the user typed `extra` — every
## downstream `arg_at`/`arg_count` reader then sees the argument WITHOUT knowing it was synthesized.
## `rt::push_str` copies by BYTE LENGTH (never stops at a NUL), so the embedded separators survive.
append_arg := fn(in out a : rt::Arena, cmd : str, extra : str) -> str {
  mut b := rt::strbuf(a, cmd.len + extra.len + 8)
  k0 := rt::push_str(b, cmd)
  k1 := rt::push_str(b, extra)
  k2 := rt::push_byte(b, 0)
  return str_at(b.data, b.len)
}

## Did the single `write(2)` behind `rt::sb_flush` put EVERY byte the caller built onto the
## descriptor? THE one comparison for that question, shared by every surface in this file that
## flushes a buffer it built and then returns a status. `rt::sb_flush` returns the raw `write(2)`
## result — the byte count on success, a negative errno on failure — and the bitcast folds a negative
## errno into a huge `usize`, so this SINGLE comparison covers both failures at once: the write that
## FAILED (ENOSPC on a full filesystem, EBADF on a closed descriptor, EPIPE) and the write that was
## SHORT (fewer bytes accepted than offered). Nothing built means nothing can be lost, so a
## zero-length buffer is vacuously complete here; the surfaces for which an empty buffer is itself a
## bug assert that separately, in `emit_dump_status`. 70 = internal error.
flush_status := fn(nwrote : isize, want : usize) -> usize {
  if want == 0 { return 0 }
  if unchecked bitcast(usize, nwrote) != want { return 70 }
  return 0
}

## Invocation diagnostics all write a completed StrBuf to stderr and then return their Config/usage
## status. Keep the fallible flush and its result check in one helper: adding a new CLI diagnostic must
## not create another dropped `rt::sb_flush` decision (idiom gate DROPPED), and a short/failed write is
## still an internal write failure rather than a falsely successful diagnostic.
diag_flush := fn(in out b : rt::StrBuf, fd : usize) -> usize {
  d := rt::sb_flush(b, fd)
  return flush_status(d, b.len)
}

## `new`'s destination collision is an invocation-level Config diagnostic, but its historical mkdir
## status (30) remains part of the CLI contract. The operand is the location because there is no source
## span for a directory that already exists.
new_existing_directory_diag := fn(in out a : rt::Arena, path : str) -> usize {
  mut b := rt::strbuf(a, path.len + 96)
  k0 := rt::push_str(b, "alatyr: config: new destination `")
  k1 := rt::push_str(b, path)
  k2 := rt::push_str(b, "` already exists\n")
  kf := diag_flush(b, 2)
  if kf != 0 { return kf }
  return 30
}

## The exit status of an EMIT-to-stdout surface (`alatyr wat|aarch64|riscv64 <file>`, and `alatyr
## <file>` — the x86 GAS dump). Each of those modes used to `return 0` unconditionally right after
## flushing, so NO failure on the path could be reported through the exit code — not a failed write,
## not a short write, and not an emitter that produced nothing at all. `flush_status` answers the
## write question; on top of it, treat a zero-length buffer as an internal failure, because every one
## of these backends emits at least a module preamble (measured: the x86 dump of an EMPTY `.al` file
## is 93 bytes), so an empty buffer means the emitter produced nothing while reporting success. 70 =
## internal error; an ill-typed program is refused earlier and separately, fail-loud from inside the
## driver's own check (exit 1), before any byte is written.
emit_dump_status := fn(nwrote : isize, want : usize) -> usize {
  if want == 0 { return 70 }
  return flush_status(nwrote, want)
}

## `docs/ir.md` slice 0b — a twin emit verb over a PACKAGE (`alatyr wat|aarch64|riscv64 <pkg>/package.al`)
## takes the very pipeline `-o` takes: the same manifest validation, module and dependency discovery,
## ambient library closure, target and output rejects and build flags. Only the last step differs — the
## program is checked and the twin emits it (`driver::compile_files_twin`) instead of x86 GAS being
## linked. It used to compile the manifest file as if it were the program, so `_start` called a `main`
## no module defined: 138 LINK rows on aarch64/riscv64 and 70 ASSEMBLE rows on wasm (§2.2). 0 = not a
## twin package emit; otherwise 1 + the driver's twin code (0 wasm, 1 aarch64, 2 riscv64).
mut CLI_TWIN_PKG : usize = 0
## `alatyr aarch64-ir` (#2188): the `aarch64` verb with every function from the shared IR (mode 8 with this set).
mut CLI_A64_IR : bool = false
## Write an `aarch64-ir` program: nothing and status 1 when a function was refused (each is already a
## located line on stderr), 70 when the verifier refused a built one (docs/ir.md §5).
cli_a64_ir_status := fn(paths : str, in out a : rt::Arena, pkg : bool) -> usize {
  mut isb := driver::compile_aarch64_ir(paths, a, pkg, pkg and CLI_TARGET_OS == 3)
  if ir::verify_failures() != 0 { return 70 }
  if driver::a64_ir_refused() != 0 { return 1 }
  islen := isb.len
  iw := rt::sb_flush(isb, 1)
  emit_dump_status(iw, islen)
}

## `cmd` without its `i`-th NUL-terminated argument.
cli_drop_arg := fn(in out a : rt::Arena, cmd : str, i : usize) -> str {
  ## `rt::sb_byte` writes a whole word at a time, so the copy needs eight bytes past its last one.
  mut b := rt::strbuf(a, cmd.len + 8)
  mut idx : usize = 0
  mut k : usize = 0
  while k < cmd.len {
    c := bytes(cmd)[k]
    if idx != i { kb := rt::push_byte(b, c) }
    if c == 0 { idx += 1 }
    k += 1
  }
  return str_at(b.data, b.len)
}

pub run_cli := fn(in out a : rt::Arena) -> usize {
  mut cmd := read_cmdline(a)
  mut n := arg_count(cmd)
  ## IR slice 1d (`docs/ir-slice-1.md` §5 item 4): the x86-via-IR verb. `alatyr x86-ir <file.al>`
  ## is the x86 GAS dump and `alatyr x86-ir -o <exe> <file.al>` the x86 build, each with every function
  ## the shared IR builds, verifies and selects emitted by `src/lower/isel.al` instead of the legacy
  ## emitter. Since the slice-9 flip (#980) that is the default x86 surface, and this verb is its
  ## explicit spelling, kept so scripts that name it keep working. A verb, never an environment switch
  ## (owner decision D5, Codegen §3.1): it sets the selection flag and drops itself from the argument
  ## list, so the rest of the invocation is the default surface's own, front half, peephole and link
  ## included.
  mut x86ir := false
  mut x86legacy := false
  if n >= 2 and arg_at(cmd, 1) == "x86-ir" {
    if n < 3 { return cli_config_diag(a, "x86-ir requires a source file, or -o <exe> and a source file") }
    x86ir = true
    lower::set_x86_ir_select()
    cmd = cli_drop_arg(a, cmd, 1)
    n = n - 1
  }
  ## IR slice 9 (`docs/ir.md` §7.4): the OFF side of the flip. The IR selector is the DEFAULT now, so
  ## this verb is what turns it OFF — the surface whose question is "what does the legacy emitter do with
  ## this program". A verb, never an environment switch (owner decision D5, Codegen §3.1), and the
  ## argument shape is `x86-ir`'s own so the two verbs stay interchangeable in a script.
  if n >= 2 and arg_at(cmd, 1) == "x86-legacy" {
    if n < 3 { return cli_config_diag(a, "x86-legacy requires a source file, or -o <exe> and a source file") }
    x86legacy = true
    lower::clear_x86_ir_select()
    cmd = cli_drop_arg(a, cmd, 1)
    n = n - 1
  }
  ## modes: 0 = emit GAS to stdout; 1 = build to `<out>` (`-o`); 2 = build to a temp exe + run it;
  ## 3 = check (type-check only); 4 = new (scaffold a pkg); 5 = test (build a @test runner + run it);
  ## 6 = build (manifest-driven: artifact → `<target_dir>/<output>`, the spec `alatyr build`);
  ## 12 = plan (manifest configuration/resolution only, deterministic plan.tsv); 13 = ir (the shared
  ## IR dev verb, `docs/ir.md` slice 0a)
  mut mode := 0
  mut oi := 0
  mut fi : usize = 1
  mut test_jobs := 1
  if n == 1 { return cli_help(a, 2, 40) }
  ## TOOL-21 — `alatyr help <command>` and `alatyr <command> … --help` answer that command's usage
  ## before any operand is read, so `new --help` creates nothing and `build -h` discovers no manifest.
  if n >= 3 and arg_at(cmd, 1) == "help" {
    topic := arg_at(cmd, 2)
    match cli_verb(topic) {
      Some(hv) => { return cli_command_help(a, hv) }
      None => { return cli_unknown_arg_diag(a, topic) }
    }
  }
  if n >= 3 and cli_help_requested(cmd, n) {
    match cli_verb(arg_at(cmd, 1)) {
      Some(cv) => { return cli_command_help(a, cv) }
      None => { }
    }
  }
  if n >= 2 {
    a1 := arg_at(cmd, 1)
    if a1 == "--help" or a1 == "-h" or a1 == "help" { return cli_help(a, 1, 0) }
    if a1 == "--version" or a1 == "-V" or a1 == "version" { return cli_version(a, 1) }
    if a1 == "run" { mode = 2; fi = 2 }
    if a1 == "check" { mode = 3; fi = 2 }
    if a1 == "new" { mode = 4; fi = 2 }
    if a1 == "test" { mode = 5; fi = 2 }
    if a1 == "build" { mode = 6; fi = 2 }
    if a1 == "plan" { mode = 12; fi = 2 }
    if a1 == "wat" { mode = 7; fi = 2 }
    if a1 == "aarch64" { mode = 8; fi = 2 }
    if a1 == "aarch64-ir" { mode = 8; fi = 2; CLI_A64_IR = true }
    if a1 == "riscv64" { mode = 9; fi = 2 }
    if a1 == "fmt" { mode = 10; fi = 2 }
    if a1 == "selftest-regalloc" { mode = 11; fi = 2 }
    if a1 == "ir" { mode = 13; fi = 2 }
  }
  if n >= 4 {
    if arg_at(cmd, 1) == "-o" { mode = 1; oi = 2; fi = 3 }
  }
  if x86ir and mode != 0 and mode != 1 { return cli_config_diag(a, "x86-ir accepts a source file, or -o <exe> and a source file") }
  if x86legacy and mode != 0 and mode != 1 { return cli_config_diag(a, "x86-legacy accepts a source file, or -o <exe> and a source file") }
  ## TOOL-14 — mode 0 is the legacy direct-source/GAS surface, so retain an existing source path (and
  ## the established `-o` spelling) but do not reinterpret a missing non-source first argument as a
  ## file. A typo such as `biuld package.al` is an unrecognized command, not a source-path failure.
  if n >= 2 and mode == 0 {
    first := arg_at(cmd, 1)
    if first == "-o" { }
    else if first.len > 0 and bytes(first)[0] == 45 { return cli_unknown_arg_diag(a, first) }
    else if ends_with(first, ".al") == false and path_exists(a, first) == false {
      return cli_unknown_arg_diag(a, first)
    }
  }
  ## slice 0b — a twin emit verb over a package manifest continues as `-o` does (see `CLI_TWIN_PKG`).
  if (mode == 7 or mode == 8 or mode == 9) and n >= 3 {
    tpk := arg_at(cmd, fi)
    if ends_with(tpk, "package.al") and path_exists(a, tpk) { CLI_TWIN_PKG = mode - 6 ; mode = 1 }
  }
  if (mode == 7 or mode == 8 or mode == 9 or mode == 10) and n > fi + 1 {
    one_verb := arg_at(cmd, 1)
    extra := arg_at(cmd, fi + 1)
    return cli_extra_arg_diag(a, one_verb, extra)
  }
  if mode == 4 {
    ## scaffold a new package directory — takes a NAME, not a file list; no compilation.
    if n < 3 { return cli_config_diag(a, "new requires a package name operand") }
    nm := arg_at(cmd, 2)
    return new_package(a, nm)
  }
  if mode == 7 {
    ## (WASM→WAT), tracer: emit a WAT module for a SINGLE `.al` file to stdout.
    ## Bind the path to a local FIRST — an inline str-returning call as a str argument drops its
    ## length in the lean lower (the path would arrive 0-len → read_file_into faults).
    if n < 3 { return 40 }
    wpath := arg_at(cmd, fi)
    ## WAT has no Machine variant: publish its no-variant projections before the semantic
    ## pre-pass and the entry-existence check (CG-14 / TOOL-27).
    wtm := cli_non_isa_target_model()
    ## TYPE-CHECK BEFORE EMITTING (I11 correct-or-trap). Without this the three emit-to-stdout
    ## surfaces handed the user code for a program the compiler already knows is ill-typed: the
    ## `-o` build path rejects it with a located `alatyr: check: …` and exit 1, while these three
    ## printed a whole module and exited 0. `driver::check_file_emit` runs the SAME front end +
    ## type-checker the `check` subcommand runs, over the SAME ambient module closure this emit
    ## resolves, prints the same located diagnostic to stderr, and returns its status — so the
    ## surface exits nonzero having emitted NOTHING (the emitter is not even called).
    wsbc := driver::check_file_emit(wpath, a)
    if wsbc != 0 { return wsbc }
    mut wsb := driver::compile_file_wat(wpath, a)
    ## IR slice 1c: a built function the verifier refused is a located internal error, never emitted (docs/ir.md §5).
    if ir::verify_failures() != 0 { return 70 }
    ## the emitted length is read BEFORE the flush and passed to `emit_dump_status`, so the surface's
    ## exit code reflects what actually reached stdout instead of a hardcoded 0.
    wsblen := wsb.len
    d := rt::sb_flush(wsb, 1)
    return emit_dump_status(d, wsblen)
  }
  if mode == 8 {
    ## (aarch64): emit an AArch64 GAS program for a SINGLE `.al` file to stdout.
    ## Bind the path to a local first (inline str-returning call as a str arg drops its length).
    if n < 3 { return 40 }
    apath := arg_at(cmd, fi)
    ## #1578 — publish this verb's machine before sema and lowering read `target.*` (TOOL-18).
    atm := cli_twin_target_model("Arch.aarch64", false)
    ## TYPE-CHECK BEFORE EMITTING (I11 correct-or-trap). Without this the three emit-to-stdout
    ## surfaces handed the user code for a program the compiler already knows is ill-typed: the
    ## `-o` build path rejects it with a located `alatyr: check: …` and exit 1, while these three
    ## printed a whole module and exited 0. `driver::check_file_emit` runs the SAME front end +
    ## type-checker the `check` subcommand runs, over the SAME ambient module closure this emit
    ## resolves, prints the same located diagnostic to stderr, and returns its status — so the
    ## surface exits nonzero having emitted NOTHING (the emitter is not even called).
    asbc := driver::check_file_emit(apath, a)
    if asbc != 0 { return asbc }
    if CLI_A64_IR { return cli_a64_ir_status(apath, a, false) }
    mut asb := driver::compile_file_aarch64(apath, a)
    ## IR slice 1c: a built function the verifier refused is a located internal error, never emitted (docs/ir.md §5).
    if ir::verify_failures() != 0 { return 70 }
    ## the emitted length is read BEFORE the flush and passed to `emit_dump_status`, so the surface's
    ## exit code reflects what actually reached stdout instead of a hardcoded 0.
    asblen := asb.len
    d := rt::sb_flush(asb, 1)
    return emit_dump_status(d, asblen)
  }
  if mode == 9 {
    ## (riscv64): emit a RISC-V64 GAS program for a SINGLE `.al` file to stdout.
    if n < 3 { return 40 }
    rpath := arg_at(cmd, fi)
    ## #1578 — publish this verb's machine before sema and lowering read `target.*` (TOOL-18).
    rtm := cli_twin_target_model("Arch.riscv64", false)
    ## TYPE-CHECK BEFORE EMITTING (I11 correct-or-trap). Without this the three emit-to-stdout
    ## surfaces handed the user code for a program the compiler already knows is ill-typed: the
    ## `-o` build path rejects it with a located `alatyr: check: …` and exit 1, while these three
    ## printed a whole module and exited 0. `driver::check_file_emit` runs the SAME front end +
    ## type-checker the `check` subcommand runs, over the SAME ambient module closure this emit
    ## resolves, prints the same located diagnostic to stderr, and returns its status — so the
    ## surface exits nonzero having emitted NOTHING (the emitter is not even called).
    rsbc := driver::check_file_emit(rpath, a)
    if rsbc != 0 { return rsbc }
    mut rsb := driver::compile_file_riscv64(rpath, a)
    ## IR slice 1c: a built function the verifier refused is a located internal error, never emitted (docs/ir.md §5).
    if ir::verify_failures() != 0 { return 70 }
    ## the emitted length is read BEFORE the flush and passed to `emit_dump_status`, so the surface's
    ## exit code reflects what actually reached stdout instead of a hardcoded 0.
    rsblen := rsb.len
    d := rt::sb_flush(rsb, 1)
    return emit_dump_status(d, rsblen)
  }
  if mode == 10 {
    ## (`alatyr fmt`): with a path, preserve the existing filter-friendly stdout form;
    ## with no path, Tooling §4.3 formats every `.al` below the current package root in place.
    if n < 3 {
      allpaths := list_al_in_tree(a, ".")
      return fmt_package_files(a, allpaths)
    }
    fpath := arg_at(cmd, fi)
    mut fsb := driver::compile_file_fmt(fpath, a)
    ## `fmt` is THE path a user pipes or redirects, and it used to `return 0` right after flushing:
    ## `alatyr fmt <valid file> > /dev/full` reported success having written nothing. The length is
    ## read BEFORE the flush and compared with what the write accepted, so the exit code reflects what
    ## actually reached stdout. `flush_status`, not `emit_dump_status`: a formatted output of ZERO
    ## bytes is LEGITIMATE here — measured, an empty, a blank and a comment-only `.al` file all format
    ## to 0 bytes and exit 0 — so the emit surfaces' "an empty buffer is an internal failure" rule
    ## would reject a correct run. The in-place mode above writes through `rt::write_file`, which
    ## already loops to completion and already reports its own failure (41).
    fsblen := fsb.len
    d := rt::sb_flush(fsb, 1)
    return flush_status(d, fsblen)
  }
  if mode == 13 {
    ## (`docs/ir.md` slice 0a) the shared IR's dev verb: `ir <file.al>` prints the builder's answer for
    ## every function the twins' front half hands it; `ir --modules <file.al>...` does the same over a
    ## raw module list (no ambient closure, no prune, no check — the census's `lib/`/`src/` rows);
    ## `ir --self-test` builds, verifies and prints IR by hand and plants one violation per verifier
    ## rule. Exit status: the self-test's failure count, else the emit-dump status.
    if n < 3 { return cli_config_diag(a, "ir requires a source file, --modules <files>, or --self-test") }
    iv := arg_at(cmd, 2)
    if iv == "--self-test" { return ir::self_test(a) }
    if iv == "--modules" {
      if n < 4 { return cli_config_diag(a, "ir --modules requires at least one source file") }
      mut mlen : usize = 0
      mut mi : usize = 3
      while mi < n { ml := arg_at(cmd, mi); mlen = mlen + ml.len + 1; mi += 1 }
      mut mb := rt::strbuf(a, mlen + 16)
      mi = 3
      while mi < n {
        mp := arg_at(cmd, mi)
        km := rt::push_str(mb, mp)
        kn := rt::push_byte(mb, 10)
        mi += 1
      }
      mpaths := str_at(mb.data, mb.len)
      mut msb := driver::compile_files_ir_raw(mpaths, a)
      msblen := msb.len
      dm := rt::sb_flush(msb, 1)
      ## A built function the IR verifier refused is an internal error (docs/ir.md §5): exit 70.
      if ir::verify_failures() != 0 { return 70 }
      return emit_dump_status(dm, msblen)
    }
    ipath := arg_at(cmd, fi)
    ## The same check-before-emit contract as the three twin emit verbs: an ill-typed program is
    ## refused with its located diagnostic before the builder sees it.
    isbc := driver::check_file_emit(ipath, a)
    if isbc != 0 { return isbc }
    mut isb := driver::compile_file_ir(ipath, a)
    isblen := isb.len
    di := rt::sb_flush(isb, 1)
    if ir::verify_failures() != 0 { return 70 }
    return emit_dump_status(di, isblen)
  }
  if mode == 11 {
    ## (register allocator, COMMIT 1): run the DORMANT linear-scan allocator's self-test
    ## (6 ported unit cases over hand-built instruction streams). Not wired into emission; takes no
    ## file arguments. Exit code = the number of failing cases (0 = all passed).
    return regalloc::selftest(a)
  }
  ## FND-11 manifest limits CEILING: package-aware commands read it from the manifest and pass it to
  ## the front end. Bare file-list commands pass "" (no ceiling).
  ## Tooling §4: test-specific scheduling flags precede the package selector, then run/check/test/build
  ## all accept one leading profile selector before the manifest path. The selected profile remains part
  ## of the build input for every package-aware command.
  if mode == 5 {
    mut scanning_test_opts := true
    while scanning_test_opts and fi < n {
      ta := arg_at(cmd, fi)
      ## `-k` (keep going) asks for what every run does: each test runs whatever the others did (Tooling §4.1).
      if ta == "-k" { fi = fi + 1 }
      else if ta == "-j" {
        if fi + 1 >= n { return test_jobs_diag(a, "missing job count") }
        tv := parse_uint_arg(arg_at(cmd, fi + 1))
        if tv == 0 { return test_jobs_diag(a, "invalid -j: job count must be a positive integer") }
        test_jobs = tv
        fi = fi + 2
      }
      else if ta.len > 2 and str_at(ta.ptr, 2) == "-j" {
        tv2 := parse_uint_arg(str_at(ta.ptr + 2, ta.len - 2))
        if tv2 == 0 { return test_jobs_diag(a, "invalid -j: job count must be a positive integer") }
        test_jobs = tv2
        fi = fi + 1
      }
      else { scanning_test_opts = false }
    }
  }
  if mode == 2 or mode == 3 or mode == 5 or mode == 6 or mode == 12 {
    if fi < n and arg_at(cmd, fi) == "--release" { fi = fi + 1 }
    else if fi < n and arg_at(cmd, fi) == "--profile" { fi = fi + 2 }
  }
  ## `run <source> -- <program-args…>`: only the run command has a program-argv tail. The separator
  ## is found before source-path normalization, so neither it nor anything after it can be mistaken
  ## for a source path. A separator with no source remains an input error rather than silently
  ## changing the established bare-run/package fallback.
  mut path_n := n
  mut run_arg_first := n
  if mode == 2 {
    mut si := fi
    mut separated := false
    while si < n and separated == false {
      if arg_at(cmd, si) == "--" {
        path_n = si
        run_arg_first = si + 1
        separated = true
      }
      si += 1
    }
  }
  ## TOOL-14 ARGUMENT NORMALIZATION — resolve exactly one of: an explicit `--manifest`, the first
  ## upward-discovered package.al, or a bare file list. A file list plus a manifest is ambiguous and an
  ## empty invocation is never allowed to fall through to code generation.
  if mode == 2 or mode == 3 or mode == 5 or mode == 6 or mode == 12 {
    if fi > path_n { return no_input_diag(a, arg_at(cmd, 1)) }
  }
  ## Tooling §4.1: `alatyr test [<substring>]`. The one operand that is not a `.al` path is the description
  ## filter, wherever it stands; it is dropped from the argument list, so no walker below reads it as a
  ## source file, and an option's value is not mistaken for it. A second such operand is a diagnostic. The
  ## filter is forwarded as raw pointer/length facts at the cli→driver boundary.
  mut test_filter_p := 0
  mut test_filter_n := 0
  if mode == 5 {
    mut ti := fi
    while ti < n {
      tx := arg_at(cmd, ti)
      w := cli_option_span(tx)
      if w != 0 { ti = cli_option_next(ti, w, n) }
      else if ends_with(tx, ".al") or (tx.len > 0 and bytes(tx)[0] == 45) { ti += 1 }
      else {
        if test_filter_n != 0 { return cli_unknown_arg_diag(a, tx) }
        ## unchecked-ok: the argument's address, published to the driver as a scalar.
        test_filter_p = unchecked bitcast(usize, tx.ptr)
        test_filter_n = tx.len
        cmd = cli_drop_arg(a, cmd, ti)
        n = n - 1
      }
    }
    path_n = n
  }
  ## Only `run` has a program-argv tail; keep profile parsing on the original argument bound for
  ## other commands.
  mut profile_n := n
  if mode == 2 { profile_n = path_n }
  mut pkg_arg := ""
  mut is_pkg := false
  mut selected_profile := "debug"
  ## `-o` has a long-standing bare file-list surface. Inspect its arguments only when the
  ## invocation can actually select a package; scanning every ordinary `-o <files>` call changes
  ## the direct-file diagnostic contract for nested corpus fixtures. Package-aware verbs always scan
  ## because an empty input invokes upward discovery and their option grammar is shared.
  mut scan_package_inputs := mode != 1
  if mode == 1 {
    mut si := fi
    while si < path_n {
      sx := arg_at(cmd, si)
      if sx == "--manifest" or sx == "--target-dir" or sx == "--target" {
        scan_package_inputs = true
        si = path_n
      } else if ends_with(sx, "package.al") {
        scan_package_inputs = true
        si = path_n
      } else {
        si += 1
      }
    }
  }
  if scan_package_inputs {
    scan_cli_inputs(cmd, fi, path_n)
    if CLI_OPTION_BAD { return cli_config_diag(a, "an option is missing its argument") }
    if CLI_UNKNOWN_OPTION_N != 0 {
      unknown := str_at(CLI_UNKNOWN_OPTION_P, CLI_UNKNOWN_OPTION_N)
      return cli_unknown_arg_diag(a, unknown)
    }
    if CLI_VERBOSE and mode != 6 { return cli_config_diag(a, "--verbose is supported only by `build`") }
    if CLI_BUILD_PLAN and mode != 6 { return cli_config_diag(a, "--plan is supported only by `build`") }
    if CLI_VENDOR_DIR_COUNT > 0 { return cli_config_diag(a, "--vendor-dir is not supported in v1") }
    if CLI_TARGET_DIR_COUNT > 1 { return cli_config_diag(a, "--target-dir was specified more than once") }
    if CLI_OUT_COUNT > 1 { return cli_config_diag(a, "-o was specified more than once") }
    if CLI_OUT_COUNT != 0 and mode != 3 and mode != 6 { return cli_config_diag(a, "-o is supported only by `build` and `check`") }
    if CLI_MANIFEST_COUNT > 1 { return cli_config_diag(a, "--manifest was specified more than once") }
    if CLI_MANIFEST_COUNT == 1 {
      if CLI_INPUT_COUNT != 0 { return cli_config_diag(a, "a file list cannot be combined with --manifest") }
      pkg_arg = str_at(CLI_MANIFEST_P, CLI_MANIFEST_N)
      if pkg_arg.len == 0 { return cli_config_diag(a, "--manifest requires a path") }
      if path_exists(a, pkg_arg) == false { return cli_config_diag(a, "the --manifest path does not exist") }
      is_pkg = true
    } else if CLI_INPUT_COUNT == 1 {
      ## Preserve the established package shorthand `alatyr build package.al`: a lone explicitly
      ## named manifest is a package selector, while two or more `.al` paths remain a manifest-less
      ## file list and never trigger discovery.
      lone := cli_first_input(cmd, fi, path_n)
      if ends_with(lone, "package.al") {
        if path_exists(a, lone) {
          pkg_arg = lone
          is_pkg = true
        } else if mode == 12 {
          return cli_config_diag(a, "the package manifest path does not exist")
        }
      }
    } else if CLI_INPUT_COUNT == 0 {
      pkg_arg = discover_manifest(a)
      if pkg_arg.len == 0 { return no_input_diag(a, arg_at(cmd, 1)) }
      is_pkg = true
    }
  }
  ## Tooling §4 / TOOL-3: a bare file list synthesizes a package with ONE target, unnamed, for the host. No
  ## name can select it, so a named `--target` is a Config diagnostic; `all` is that one target.
  if not is_pkg and CLI_TARGET_SELECT_COUNT != 0 and not CLI_TARGET_SELECT_ALL {
    named := str_at(CLI_TARGET_SELECT_P, CLI_TARGET_SELECT_N)
    return cli_bare_target_diag(a, named)
  }
  if CLI_BUILD_PLAN and not is_pkg { return cli_config_diag(a, "--plan requires a package manifest") }
  selected_profile = cli_profile(a, cmd, profile_n, pkg_arg)
  mut lim_ceiling := ""
  if is_pkg and (mode == 2 or mode == 3 or mode == 5 or mode == 6) {
    lim_ceiling = manifest_limits(a, pkg_arg)
  }
  ## Validate the closed Package/Dependency field sets before module discovery. A rejected manifest
  ## must not cause the resolver to read a path dependency or compile any source on its way to the
  ## same Config verdict.
  if is_pkg {
    manifest_config_reject(a, pkg_arg)
    if MANIFEST_CONFIG_BAD { return 1 }
  }
  mut paths := build_paths(a, cmd, fi, path_n, pkg_arg)
  mut target_backend := 0
  ## Modules §8 / Tooling §2.4 — a dependency DECLARATION the resolver cannot honour (a git source, a
  ## path dependency with no `package.al`, a record naming neither a name nor an alias) is a Config
  ## failure for EVERY command. The scanner already printed the located diagnostic; abort here rather
  ## than build/check a program whose dependency graph differs from the one the manifest declares.
  if DEP_CONFIG_BAD { return 1 }
  if is_pkg {
    manifest_path_reject(a, pkg_arg)
    ## `--target all` is a multi-artifact selection. Defer target-specific publication to the per-target
    ## dispatch below; the ordinary resolver must not interpret the reserved word as a Target.name and
    ## must not publish the first target's machine model for every command.
    if (mode == 1 or CLI_OUT_COUNT != 0) and CLI_TARGET_SELECT_ALL and manifest_target_count(a, pkg_arg) > 1 {
      return cli_config_diag(a, "--target all cannot be combined with -o")
    }
    if (mode == 6 or mode == 12) and CLI_TARGET_SELECT_ALL {
    } else {
      if manifest_target_selection_resolve(a, pkg_arg) != 0 { MANIFEST_CONFIG_BAD = true }
      if MANIFEST_CONFIG_BAD == false { manifest_output_reject(a, pkg_arg) }
      if MANIFEST_CONFIG_BAD == false {
        backend := manifest_target_backend(a, pkg_arg)
        if manifest_target_arch_reject(a, pkg_arg, backend) != 0 { MANIFEST_CONFIG_BAD = true }
        if MANIFEST_CONFIG_BAD == false and manifest_target_command_reject(a, pkg_arg, backend, mode) != 0 { MANIFEST_CONFIG_BAD = true }
        if MANIFEST_CONFIG_BAD == false and mode == 12 {
          pkind := manifest_target_kind(a, pkg_arg)
          if pkind == "invalid" {
            manifest_located_error(a, "config: the target's kind is invalid or unsupported", pkg_arg, "kind")
            MANIFEST_CONFIG_BAD = true
          }
          if MANIFEST_CONFIG_BAD == false and manifest_plan_target_reject(a, pkg_arg) != 0 { MANIFEST_CONFIG_BAD = true }
        }
        if MANIFEST_CONFIG_BAD == false { target_backend = backend }
      }
    }
    if MANIFEST_CONFIG_BAD == false and CLI_BUILD_PLAN and not CLI_TARGET_SELECT_ALL {
      if manifest_plan_target_reject(a, pkg_arg) != 0 { MANIFEST_CONFIG_BAD = true }
    }
    if MANIFEST_CONFIG_BAD { return 1 }
    if manifest_source_empty_reject(a, pkg_arg) != 0 { return 1 }
  }
  if mode == 12 and not is_pkg {
    pbrc := plan_bare_inputs_reject(a, cmd, fi, path_n)
    if pbrc != 0 { return pbrc }
  }
  if is_pkg and (mode == 6 or mode == 12) and CLI_TARGET_SELECT_ALL {
    return run_all_manifest_targets(a, pkg_arg, cmd, n, mode)
  }
  ## TOOL-18 — publish one complete Machine model after target selection and before any semantic or
  ## lowering pass. A bare file list keeps the established host-shaped defaults; a package never
  ## publishes an arch without the projections that belong to the same variant.
  ## Bind the twin's arch to a local first (an inline str-returning call as a str arg drops its length).
  twin_arch := cli_twin_arch(CLI_TWIN_PKG)
  if is_pkg and twin_arch.len != 0 {
    manifest_target_model(a, pkg_arg)
    ## The verb keeps the manifest's Linux env and replaces its arch, so the composed target must still
    ## be a per-arch appendix §1 row; one outside the set is a Config diagnostic (Manifest appendix §3.1).
    ## `Machine.Macos` has no env.
    if CLI_TARGET_OS != 3 and not manifest_linux_env_supported(manifest_arch_code(twin_arch), CLI_TARGET_ENV) {
      mut env_anchor := "env"
      trec := manifest_target_record(a, pkg_arg)
      if manifest_target_field_value(trec, "machine") { env_anchor = "machine" }
      manifest_located_error(a, "config: Machine.Linux has an unsupported Env for this Arch", pkg_arg, env_anchor)
      return 1
    }
    ttm := cli_twin_target_model(twin_arch, true)
  } else if is_pkg {
    manifest_target_model(a, pkg_arg)
    model_arch := CLI_TARGET_ARCH
    model_os := CLI_TARGET_OS
    model_env := CLI_TARGET_ENV
    model_container := CLI_TARGET_CONTAINER
    model_startup := CLI_TARGET_STARTUP
    model_subsystem := CLI_TARGET_SUBSYSTEM
    tsm := driver::set_target_model(model_arch, model_os, model_env, model_container, model_startup, model_subsystem)
  } else {
    tsm0 := driver::set_target_model(0, 0, 0, 0, 0, 0)
  }
  ## TOOL-17 — publish the selected Target.code_size before package parsing/lowering. The default
  ## is x86_64's CodeSize.b64; an explicit unsupported spelling is a located Config error.
  if is_pkg {
    csz := manifest_target_code_size(a, pkg_arg)
    if manifest_code_size_reject(a, pkg_arg, csz) != 0 { return 1 }
    cszset := driver::set_target_code_size(csz)
  } else {
    cszset0 := driver::set_target_code_size(2)
  }
  ## Publish the package source root so the driver can derive nested module paths from arbitrary
  ## `source_dir` values (including package-local nested paths) instead of falling back to a basename.
  ## Non-package/file-list commands clear the context; this prevents a previous in-process compile
  ## from changing the module name of an unrelated direct-file invocation.
  mut module_root := ""
  if is_pkg {
    root_dir0 := dir_of(pkg_arg)
    root_dir := normalize_path(a, root_dir0)
    module_root = pkg_src_dir(a, pkg_arg, root_dir)
  } else {
    ## TOOL-14's synthesized source_dir is the first file's directory. Publish that exact lexical
    ## prefix for every bare-list command so a nested path keeps its module namespace (`sub::child`)
    ## instead of falling back to the basename-only direct-file convention.
    root_file := cli_first_input(cmd, fi, path_n)
    root_dir := dir_of(root_file)
    if root_dir.len != 0 { module_root = root_dir }
    ## TOOL-14's synthesized package also has a ROOT MODULE: the first listed file, which is
    ## EXCLUDED from module-path scanning exactly as a manifest file is, so it is not also a module
    ## by its own stem (Tooling §4, Manifest §3.8 — #516). Publish that one path; the driver gives it
    ## the anonymous root's handling instead of a stem-named sibling module. The artifact base
    ## (TOOL-11) is a separate fact and stays this file's stem — see `bare_target_artifact`.
    ## BOUNDED SLICE: only a list of TWO OR MORE files, which is where the root-vs-sibling relation
    ## #516 reports is observable. A lone bare file keeps its stem-named module for now; see the
    ## residual scope recorded on #516.
    if cli_input_n(cmd, fi, path_n) > 1 {
      brp := unchecked bitcast(usize, root_file.ptr)
      brs := driver::set_bare_root_file(brp, root_file.len)
    }
  }
  ## A package command's root module comes from the manifest, so the bare-list root must be cleared:
  ## the CLI can serve more than one command in a process and a stale span would rename a module.
  if is_pkg { brz := driver::set_bare_root_file(0, 0) }
  ## Which Target's `entry` a located entry diagnostic names (Manifest §3.2).
  stz := driver::set_selected_target(CLI_SELECTED_TARGET_P, CLI_SELECTED_TARGET_N)
  mrp := unchecked bitcast(usize, module_root.ptr)
  mrs := driver::set_module_root(mrp, module_root.len)
  ## spec#192 — a scanned file or directory whose stem is not an identifier makes the package
  ## ill-formed: a Config diagnostic located by its path, before any source is read. Judged after the
  ## module root and the bare root are published, so it reads the same module tree the build does. A
  ## LONE manifest-less file is the root module and excluded from the scan (Tooling §4), so nothing is
  ## scanned and nothing is judged; that it still mangles by its stem is #972's open residual.
  mut stem_judged := true
  if is_pkg == false { stem_judged = cli_input_n(cmd, fi, path_n) > 1 }
  if stem_judged {
    stem_msg := driver::module_stem_refusal(a, paths)
    if stem_msg.len != 0 { return cli_config_diag(a, stem_msg) }
  }
  ## AMBIENT STDLIB: prepend the `lib/` modules the program (transitively) references via a
  ## 3-segment `alloc::…::…` / `std::…::…` path. Lib modules go FIRST so the user's entry module
  ## (named `main`, or the last) stays the entry. Zero ambient refs (the self-host's own build) →
  ## empty → `paths` unchanged → the TOOL-1 fixpoint is unaffected.
  ## bind `lib_dir`'s result to a local before forwarding it — an inline str-returning call as a str
  ## argument drops its length in the lean lower (the `libdir` would arrive 0-len).
  ldir := lib_dir(a)
  mut entry_sym := "_start"
  ## Tooling §2.2/§4 — `check` is also the command for a `Kind.source` target: it validates configuration,
  ## parsing and semantics without requiring an artifact-producing kind. Other package commands still
  ## reject source targets through the same predicate used by `build`, while `check` rejects only kinds
  ## that are invalid configuration for the selected command. This stays AFTER dependency resolution,
  ## so the commands report a bad graph before a bad kind in the same order.
  ## `run` (2) and `test` (5) compile the package too, so they get the same predicate: a `Kind.shared_lib`
  ## or `Kind.source` target cannot produce something to run, and an unrecognized `Kind.…` is a
  ## Config error whatever the verb. `build` (6) runs it at its own site below, where it also needs the
  ## resolved kind to pick the artifact shape.
  if is_pkg and (mode == 2 or mode == 3 or mode == 5) {
    ckp := pkg_arg
    ckind := manifest_target_kind(a, ckp)
    if mode == 3 and ckind == "source" { }
    else {
      ckrc := manifest_kind_reject(a, ckp, ckind, mode)
      if ckrc != 0 { return ckrc }
    }
    ## `check` has no lower/codegen phase, but publish the same selected configuration at its
    ## command boundary before semantic validation. Its target.kind expressions remain metadata-only;
    ## source is allowed here, while unsupported kinds have already returned through the located
    ## Config diagnostic above.
    if mode == 3 { kset := driver::set_target_kind(manifest_target_kind_code(ckind)) }
  }
  if mode == 3 and not is_pkg { kset0 := driver::set_target_kind(0) }
  ## A package's root module is `package.al`, which the module list leaves out and the driver adds
  ## (`driver::d_manifest_path`). What its declarations use must be loaded like any other module's (#2266).
  mut scan_paths := paths
  if is_pkg {
    with_nl := cat2(a, paths, "\n")
    scan_paths = cat2(a, with_nl, pkg_arg)
  }
  apaths := ambient_paths(a, scan_paths, ldir, is_pkg)
  if apaths.len > 0 { paths = cat2(a, apaths, paths) }
  if is_pkg and (mode == 2 or mode == 3 or mode == 12) {
    ## Package `run` and `check` select profiles by the same CLI/default rules as build/test. `run`
    ## needs the resolved facts before lowering; `check` receives the same configuration even though
    ## its current semantic-only path does not fold values. This keeps argument routing and build input
    ## uniform across all four commands (Tooling §4).
    emp := pkg_arg
    if mode == 2 { entry_sym = manifest_entry(a, emp) }
    sel := cli_profile(a, cmd, profile_n, emp)
    mut dbg := "false"
    if sel == "debug" { dbg = "true" }
    pf := manifest_profile_flags(a, emp, sel)
    if PROFILE_CONFIG_BAD { return 1 }
    mut fb := rt::strbuf(a, pf.len + 64)
    kb1 := rt::push_str(fb, "debug=")
    kb2 := rt::push_str(fb, dbg)
    kb3 := rt::push_byte(fb, 10)
    kb4 := rt::push_str(fb, "profile=")
    kb5 := rt::push_str(fb, sel)
    kb6 := rt::push_byte(fb, 10)
    kb7 := rt::push_str(fb, pf)
    fbs := str_at(fb.data, fb.len)
    fbp := unchecked bitcast(usize, fbs.ptr)
    ksb := driver::set_build_flags(fbp, fbs.len)
    if mode == 3 { return driver::check_files(paths, a, lim_ceiling) }
  }
  if is_pkg and mode == 6 { entry_sym = manifest_entry(a, pkg_arg) }
  ## The GAS dump (0) and `-o` (1) of a package compile the default executable shape whatever its Target
  ## says. A Target with its own `entry`, or of a kind other than executable, does not owe a default one.
  mut owes_default_entry := true
  if is_pkg and (mode == 0 or mode == 1) {
    dump_kind := manifest_target_kind(a, pkg_arg)
    dump_entry := manifest_entry(a, pkg_arg)
    owes_default_entry = dump_kind == "executable" and dump_entry == "_start"
  }
  odz := driver::set_owes_default_entry(owes_default_entry)
  if mode == 12 {
    mut root_plan_file := ""
    if not is_pkg { root_plan_file = cli_first_input(cmd, fi, path_n) }
    return write_build_plan(a, pkg_arg, root_plan_file, is_pkg, selected_profile)
  }
  if mode == 3 {
    ## type-check only: lex + parse + sema over the file list; no GAS emitted, no as/ld.
    return driver::check_files(paths, a, lim_ceiling)
  }
  if mode == 5 {
    ## Package tests inherit the selected build profile exactly like `build`: `--release` and
    ## `--profile NAME` are parsed above, then the manifest's profile flags are folded before the
    ## runner is emitted. Bare file-list tests have no manifest and therefore retain empty flags.
    if is_pkg {
      emp := pkg_arg
      sel := cli_profile(a, cmd, profile_n, emp)
      mut dbg := "false"
      if sel == "debug" { dbg = "true" }
	      pf := manifest_profile_flags(a, emp, sel)
	      if PROFILE_CONFIG_BAD { return 1 }
      mut fb := rt::strbuf(a, pf.len + 64)
      kb1 := rt::push_str(fb, "debug=")
      kb2 := rt::push_str(fb, dbg)
      kb3 := rt::push_byte(fb, 10)
      kb4 := rt::push_str(fb, "profile=")
      kb5 := rt::push_str(fb, sel)
      kb6 := rt::push_byte(fb, 10)
      kb7 := rt::push_str(fb, pf)
      fbs := str_at(fb.data, fb.len)
      fbp := unchecked bitcast(usize, fbs.ptr)
      ksb := driver::set_build_flags(fbp, fbs.len)
    }
    ## TOOL-7 — the test artifact supplies the RUNNER's entry, so the PACKAGE's own entry (the manifest
    ## `Target.entry`, default `_start`; a program may also declare the symbol itself) is NOT linked into
    ## it. Publish that entry — the SAME notion `build`/`run` link the executable with (`ld -e <entry>`) —
    ## so the driver can exclude the declaration that emits it. A bare file-list `test` has no manifest and
    ## therefore the default entry. Forwarded as scalar (ptr, len) facts like the filter, and the manifest
    ## path is bound to a local first (the lean lower drops a str arg forwarded from an inline call).
    mut test_entry := "_start"
    if is_pkg {
      tep := pkg_arg
      test_entry = manifest_entry(a, tep)
    }
    kte := driver::set_test_entry(unchecked bitcast(usize, test_entry.ptr), test_entry.len)
    ## test: build a runner that calls every @test fn, then run it; its exit code = failure count.
    kst := driver::set_test_filter(test_filter_p, test_filter_n)
    mut cross_filter_p := test_filter_p
    mut cross_filter_n := test_filter_n
    kcf0 := driver::set_cross_test_filter(cross_filter_p, cross_filter_n)
    kto := driver::set_test_jobs(test_jobs)
    mut cross_test := false
    mut tsb := driver::compile_files_test_with_options(paths, a, lim_ceiling)
    ## The x86 test runner selects from the shared IR too since the slice-9 flip (#980), so a function
    ## the verifier refused is the same located internal error as on the build surface below.
    if lower::x86_ir_select_on() and ir::verify_failures() != 0 { return 70 }
    if target_backend != 0 {
      ## The x86 front end remains the canonical type/limits check. Cross-target backends are
      ## emitters, not a second semantic implementation; reject before assembling anything.
      crc := driver::check_files(paths, a, lim_ceiling)
      if crc != 0 { return crc }
      ## The x86 pass above left the builder on x86_64's C convention; the cross selector has its own rule.
      ir::build::externc::xc_set_sysv(false)
      tsb = driver::compile_files_cross_test(paths, a, target_backend, lim_ceiling)
      cross_test = true
    }
    tgas := str_at(unchecked bitcast(usize, tsb.data), tsb.len)
    has_tests := test_gas_has_desc(tgas)
    mut test_out := ""
    mut keep_test_artifact := false
    if is_pkg {
      tep := pkg_arg
      test_name := manifest_test_artifact_name(a, tep)
      test_out = manifest_target_artifact(a, tep, test_name, selected_profile)
      keep_test_artifact = true
    }
    mut rc : usize = 0
    if cross_test {
      rc = build_and_run_cross(a, test_out, keep_test_artifact, rt::sb_addr(tsb), tsb.len, target_backend)
    } else {
      rc = build_and_run(a, test_out, keep_test_artifact, rt::sb_addr(tsb), tsb.len, paths, "_start", 0, "", 0, 0)
    }
    if rc == 0 and has_tests == false {
      test_zero_diag()
      return 0
    }
    return rc
  }
  ## the ELF entry symbol comes from the manifest's `Target.entry` for a manifest build
  ## (default `_start`), else `_start`. Bind the manifest path to a local first (the lean lower drops a
  ## str arg forwarded from an inline str-returning call).
  mut artifact_kind := "executable"
  if mode == 6 {
    if is_pkg { artifact_kind = manifest_target_kind(a, pkg_arg) }
    ## the same predicate `check` runs (Tooling §2.2/§5): one function, so the two commands cannot
    ## drift into disagreeing about which manifests are buildable.
    if is_pkg { krc := manifest_kind_reject(a, pkg_arg, artifact_kind, mode) ; if krc != 0 { return krc } }
    ## Publish the actual manifest/default artifact kind before the front end reaches lowering.
    ## This is the same resolved value that selects the executable versus object/archive emitter.
    kset := driver::set_target_kind(manifest_target_kind_code(artifact_kind))
    ## Tooling §2.6/§4 — publish the SELECTED profile's `build.<name>` comptime facts to the lower.
    ## The profile is `--release` / `--profile <name>` / the manifest `default_profile` / `debug`.
    ## `build.debug` = (selected == "debug"); `build.profile` = the profile name; each declared
    ## profile flag resolves to its per-profile override (from `profiles.<sel>.flags`) or its declared
    ## default. A blob line per flag (`name=value`), with `debug=` and `profile=` prepended. `src/`'s
    ## own `package.al` declares no `profile_flags` → the custom part is empty and nothing reads a
    ## `build.*` fact → fixpoint-neutral.
    mut emp := pkg_arg
    mut sel := "debug"
    if is_pkg { sel = cli_profile(a, cmd, profile_n, emp) }
    mut dbg := "false"
    if sel == "debug" { dbg = "true" }
    mut pf := ""
    if is_pkg { pf = manifest_profile_flags(a, emp, sel) }
    if PROFILE_CONFIG_BAD { return 1 }
    mut fb := rt::strbuf(a, pf.len + 64)
    kb1 := rt::push_str(fb, "debug=")
    kb2 := rt::push_str(fb, dbg)
    kb3 := rt::push_byte(fb, 10)
    kb4 := rt::push_str(fb, "profile=")
    kb5 := rt::push_str(fb, sel)
    kb6 := rt::push_byte(fb, 10)
    kb7 := rt::push_str(fb, pf)
    fbs := str_at(fb.data, fb.len)
    fbp := unchecked bitcast(usize, fbs.ptr)
    ksb := driver::set_build_flags(fbp, fbs.len)
  }
  ## TOOL-6 1c-γ: for any non-dump (build/run) mode, hand the compiler a span buffer so it records the
  ## per-module GAS spans (and peepholes per-span, rewriting the table to post-peephole offsets). The
  ## build link then splits the single `.s` into per-module `.o`. Mode 0 (GAS dump to stdout) passes 0 →
  ## the whole-buffer peephole, byte-identical output (the fixpoint dump path is untouched). Buffer sized
  ## for word0 + N×(start,len): 262144 B / 16 = 16384 spans >> the module count.
  if CLI_TWIN_PKG != 0 {
    ## slice 0b — the package is resolved, validated and configured exactly as for `-o`; check it, then
    ## let the twin emit it to stdout (the emit verbs' contract: a refused program writes nothing).
    tcrc := driver::check_files(paths, a, lim_ceiling)
    if tcrc != 0 { return tcrc }
    if CLI_A64_IR { return cli_a64_ir_status(paths, a, true) }
    mut tsb := driver::compile_files_twin(paths, a, CLI_TWIN_PKG - 1)
    tsblen := tsb.len
    td := rt::sb_flush(tsb, 1)
    return emit_dump_status(td, tsblen)
  }
  mut spb := 0
  if mode != 0 and osplit_on(a) { spb = rt::bump(a, 262144) }
  mut sb := driver::compile_files_target(paths, a, entry_sym, lim_ceiling, spb, artifact_kind == "object" or artifact_kind == "static_lib" or artifact_kind == "shared_lib")
  ## IR slice 1d: whenever x86 selects from the shared IR (the default since the slice-9 flip, #980, and
  ## `x86-ir`), a built function the verifier refused is a located internal error, never emitted or
  ## linked (docs/ir.md §5). `x86-legacy` never builds IR for x86, so it never counts a refusal.
  if lower::x86_ir_select_on() and ir::verify_failures() != 0 { return 70 }
  ## The driver has already resolved a non-default package entry against the package declaration
  ## graph before emitting GAS. Use that linker symbol (not the manifest path) for the subsequent
  ## assembler/linker step; empty preserves the established `_start` compatibility path.
  if is_pkg {
    resolved_entry := driver::resolved_entry_symbol()
    if resolved_entry.len != 0 { entry_sym = resolved_entry }
  }
  if mode == 0 {
    ## The x86 GAS dump to stdout, and the one flush that is on the FIXPOINT path:
    ## `scripts/fixpoint.sh` captures this stdout into `target/gas_seed.s`, `gas1.s` and `gas2.s` and
    ## then compares line counts and bytes. It used to `return 0` right after flushing, so a
    ## TRUNCATED dump exited 0 and the gate compared two files, one of them short, reporting whatever
    ## that comparison happened to say — a gate reading a lie. Same shape as `wat`/`aarch64`/
    ## `riscv64`: read the length BEFORE the flush and ask `emit_dump_status` whether the write took
    ## it all. `emit_dump_status`, so the zero-length assertion applies too — the x86 dump of even an
    ## EMPTY `.al` file is 93 bytes, so an empty buffer here means the emitter produced nothing.
    ## Every exit code this mode can already reach is preserved: 0 on a complete dump, 1 for a check
    ## reject / an unopenable source / a parse abort / a bad dependency graph. 70 is new and reachable
    ## only through a failed or short write.
    sblen := sb.len
    d := rt::sb_flush(sb, 1)
    return emit_dump_status(d, sblen)
  }
  if mode == 2 {
    mut run_out := ""
    mut keep_run_artifact := false
    ## A `static_lib` or `object` package's `output` is its library. What `run` links to execute the entry is
    ## not that artifact, so it goes to a temporary file as for a bare file list; left under the library's
    ## name, the next `build` handed the executable to `ar`.
    if is_pkg and manifest_target_kind(a, pkg_arg) == "executable" {
      rep := pkg_arg
      run_name := manifest_plan_artifact_name(a, rep)
      run_out = manifest_target_artifact(a, rep, run_name, selected_profile)
      keep_run_artifact = true
    }
    return build_and_run(a, run_out, keep_run_artifact, rt::sb_addr(sb), sb.len, paths, entry_sym, spb, cmd, run_arg_first, n)
  }
  if mode == 6 {
    ## manifest-driven build: artifact at `<pkgdir>/<target_dir>/<output>` (the dir is created;
    ## an already-existing dir is fine — sys_mkdir's EEXIST is ignored). `alatyr build <pkg>`.
    mut mpath := pkg_arg
    mut outp := ""
    if CLI_OUT_COUNT != 0 { outp = str_at(CLI_OUT_P, CLI_OUT_N) }   ## #1975 — the path as named, no affix
    else if is_pkg {
      build_name := manifest_plan_artifact_name(a, mpath)
      outp = manifest_target_artifact(a, mpath, build_name, selected_profile)
    }
    else {
      root_file := cli_first_input(cmd, fi, path_n)
      if root_file.len == 0 { return cli_config_diag(a, "the bare file list is empty") }
      outp = bare_target_artifact(a, root_file, selected_profile)
    }
    ## MOD-9 foreign-library linking: the manifest's `libs` (names + any-dynamic) + `linker_flags`.
    ## Empty for the compiler's own `package.al` → `link_exe` takes its plain raw-`ld` path (neutral).
    mut libnames := ""
    mut anyd := false
    mut lflags := ""
    if is_pkg {
      libnames = manifest_lib_names(a, mpath)
      anyd = manifest_any_dynamic(a, mpath)
      lflags = manifest_linker_flags(a, mpath)
    }
    mut build_rc : usize = 0
    if artifact_kind == "object" or artifact_kind == "static_lib" or artifact_kind == "shared_lib" {
      build_rc = emit_library_artifact(a, artifact_kind, outp, rt::sb_addr(sb), sb.len, libnames, anyd, lflags)
    } else {
      build_rc = link_exe_split(a, outp, paths, rt::sb_addr(sb), sb.len, spb, entry_sym, libnames, anyd, lflags)
    }
    if is_pkg and build_rc == 0 {
      if CLI_VERBOSE { manifest_build_verbose(mpath, selected_profile, outp, paths) }
      else if not CLI_QUIET { manifest_build_summary(a, mpath, selected_profile, outp) }
      if CLI_BUILD_PLAN {
        plan_rc := write_build_plan(a, mpath, "", true, selected_profile)
        if plan_rc != 0 { return plan_rc }
      }
    }
    return build_rc
  }
  out := arg_at(cmd, oi)
  return link_exe_split(a, out, paths, rt::sb_addr(sb), sb.len, spb, "_start", "", false, "")
}

## std::time — wall-clock and monotonic time via `clock_gettime(2)`.
##
## `clock_gettime(clk_id, *timespec)` writes a `{sec, nsec}` pair (two 8-byte words) to the pointer.
## Taking `ptr` of a bare local is not a place, so the timespec buffer is an ARENA slot (its raw
## address IS a place — the established std idiom, mirroring `std::process`'s wait4 status word). The
## clocks are CLOCK_REALTIME (wall clock, subject to NTP steps) and CLOCK_MONOTONIC (never steps
## backward — the one to use for measuring elapsed intervals).

## The operating-system calls of this module, one name per call: a system call on Linux (ABI §5), numbered per
## architecture by `std::sysno`; on macOS, which has no public system-call interface, a `libSystem` function.
## Both answer as the Linux kernel does, `-errno` for a failure.
sys_clock_gettime := @abi(syscall) fn(num : usize, clk : usize, ts : usize) -> isize
c_clock_gettime := @extern("clock_gettime") @abi(c) fn(clk : i32, ts : usize) -> i32
c_errno := @extern("__error") @abi(c) fn() -> ptr(i32)

## A `libSystem` result: itself, or `-errno` when it is `-1`.
or_errno := fn(r : isize) -> isize {
  if r != -1 { return r }
  0 - isize(deref(unchecked c_errno()))
}

## The two clocks, by the platform's own number.
REALTIME : usize = 0
MONOTONIC : usize = 1 when target.os == Os.linux
MONOTONIC : usize = 6 when target.os == Os.macos

## Read the clock `clk` into the `{sec, nsec}` pair of words at `ts`: 0.
os_clock_gettime := fn(clk : usize, ts : usize) -> isize when target.os == Os.linux {
  unchecked sys_clock_gettime(std::sysno::CLOCK_GETTIME, clk, ts)
}
os_clock_gettime := fn(clk : usize, ts : usize) -> isize when target.os == Os.macos {
  or_errno(isize(unchecked c_clock_gettime(i32(clk), ts)))
}

## A point in time as the kernel reports it: whole seconds + nanoseconds within the second (§ posix
## `struct timespec`). Both `i64` so a difference (which can be negative for a REALTIME step) is signed.
pub Timespec := struct { sec : i64, nsec : i64 }

## Read clock `clk` into a `Timespec`. A syscall failure yields `{0, 0}` (the caller treats a zero
## timespec as "unavailable"); on Linux/x86_64 `clock_gettime` for a supported clock does not fail.
read_clock := fn(a : ptr(mut Arena), clk : usize) -> Timespec {
  ## a 2-word (16-byte) arena slot for the {sec, nsec} the kernel writes.
  rs := allocate(deref(a), i64, 2 * size(i64), align(i64))
  mut tidx : usize = 0
  match rs {
    Result::Ok(h) => { tidx = h.idx }
    Result::Err(e) => { return Timespec(sec = 0, nsec = 0) }
  }
  aa := deref(a)
  tbase := get(i64, aa, Handle(i64)(idx = tidx))
  tp := unchecked bitcast(usize, tbase)
  secp := unchecked bitcast(ptr(mut i64), tp)
  nsecp := unchecked bitcast(ptr(mut i64), tp + 8)
  deref(secp) = 0
  deref(nsecp) = 0
  r := os_clock_gettime(clk, tp)
  if r < 0 { return Timespec(sec = 0, nsec = 0) }
  Timespec(sec = deref(secp), nsec = deref(nsecp))
}

## The current MONOTONIC time (CLOCK_MONOTONIC) — never steps backward; use it to measure elapsed
## intervals (`diff_nanos(later, earlier)`).
pub now_monotonic := fn(a : ptr(mut Arena)) -> Timespec { read_clock(a, MONOTONIC) }

## The current WALL-CLOCK time (CLOCK_REALTIME) — seconds since the Unix epoch (1970-01-01 UTC), NTP-
## adjustable (may jump). Use it for timestamps, not for measuring durations.
pub now_realtime := fn(a : ptr(mut Arena)) -> Timespec { read_clock(a, REALTIME) }

## The timespec as a whole count of nanoseconds (`sec * 1e9 + nsec`). Checked arithmetic: a REALTIME
## value (~1.7e18 ns) stays well within i64's ~9.2e18 range.
pub to_nanos := fn(t : Timespec) -> i64 { t.sec * 1000000000 + t.nsec }

## The timespec as a whole count of milliseconds (nanoseconds / 1e6).
pub to_millis := fn(t : Timespec) -> i64 { to_nanos(t) / 1000000 }

## Elapsed nanoseconds from `earlier` to `later` (`later - earlier`); negative if `earlier` is after
## `later` (possible for two REALTIME reads across an NTP step, never for two MONOTONIC reads).
pub diff_nanos := fn(later : Timespec, earlier : Timespec) -> i64 {
  a_ns := to_nanos(later)
  b_ns := to_nanos(earlier)
  a_ns - b_ns
}

## #1981 control (Comptime §3.3, CT-15; Modules §3): CT-15 refuses an UNAPPLIED type-function
## constructor that no slot types. A program's own NON-generic enum is no type function, even when
## a module the program loads (`alloc::hashmap`) declares a generic type of the same name `Entry`: the
## name resolves in the module that writes it. `x := Entry.A` is well-formed and runs to 42.
sys_mmap := @abi(syscall) fn(num : usize, addr : usize, len : usize, prot : usize, flags : usize, fd : usize, off : usize) -> isize

Entry := enum { A, B }

main := fn() -> u64 {
  neg1 : isize = 0 - 1
  r := unchecked sys_mmap(std::sysno::MMAP, 0, 65536, 3, 34, bitcast(usize, neg1), 0)
  bp := unchecked bitcast(ptr(mut bits8), bitcast(usize, r))
  mut ar := arena_over(bp, 65536)
  mut m := alloc::hashmap::new(u64, u64, ptr(ar))
  alloc::hashmap::hashmap_insert(u64, u64, ptr(m), ar, 7, 40).expect("insert")
  x := Entry.A
  match x {
    Entry::A => { 42 }
    Entry::B => { 1 }
  }
}
## expect: run 42

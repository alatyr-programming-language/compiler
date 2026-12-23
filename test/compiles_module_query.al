## Module-level capability queries use order-independent module scope.
takes_str := fn(s : str) -> u64 { 42 }
good := compiles(1)
bad := compiles(takes_str(1))
## expect: reject "codegen: package entry does not resolve to a declaration at line 1 in compiles_module_query"

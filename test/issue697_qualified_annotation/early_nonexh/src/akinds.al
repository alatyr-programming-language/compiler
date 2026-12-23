pub Kind := enum { R, G, B }
pub pick := fn(p : ptr(mut Kind)) -> ptr(mut Kind) { p }
## expect: reject

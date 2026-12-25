## selfhost::fmt_weave — the part of `alatyr fmt` that answers for the SOURCE TEXT of a declaration.
##
## `fmt.al` renders a declaration from the AST, and the AST keeps neither comments nor every spelling.
## This module compares the render with the source it stands for, token by token, and does one of two
## things with the declaration (Tooling §4.3: `fmt` is semantics-preserving and comment-preserving):
##
##   * every code token of the source is in the render, in order: the comments the render lacks are put
##     back where Tooling §4.3.4 places them (`weave`);
##   * otherwise the render says something the source does not, or a comment has no line to stand on:
##     the declaration is written as the author wrote it (`finish`). A formatter that leaves a
##     declaration alone is incomplete; one that drops an arm of a `match` rewrites the program (#1395).
##
## The regions `begin` cuts tile the file, so whatever the parser keeps no declaration for (a `module`
## line) lies in some region, fails that region's comparison, and is written out with it.
##
## While a declaration is being rendered, `fmt.al` also asks here what the comments say about the
## construct it has just laid out on one line (`hint`): a comment inside it makes one line impossible,
## and a comment trailing it suppresses its re-wrapping. A comment can move in that render (TOOL-26: out
## of a construct, to the first output line of its source line), and then it says something else about
## the constructs around it. So the declaration is rendered again, with the comments and the line breaks
## where the last render put them, until a render moves nothing: what `fmt` writes is then what a second
## `fmt` would write (§4.3).
##
## `fmt.al` recovers from the source text what the AST does not keep. It reads a source in which
## every comment is blank (`hide_comments`), so none of its scans can meet one, and it copies source text
## only through `push_src`, which writes the original.
(push_str, push_byte, push_int) := rt
WordKind := lexrt::WordKind

## The word table of the region being formatted. Entry `e` has eight words: the start and end of code
## token `e`; the token whose omission leaves token `e` out too, plus one (0: none); the render offset of
## token `e` plus one (0: the render lacks it); the start and end of comment `e`; whether a line break
## stands before token `e`; and the place of comment `e` (`com_pos`, `com_own`). The last two words start
## as the source has them and follow the render from one round to the next (`relayout`).
mut TAB : usize = 0
mut TAB_CAP : usize = 0
mut NTOK : usize = 0
mut NCOM : usize = 0
## Where the region's render begins in the output buffer, and the renders of it made so far.
mut OUT0 : usize = 0
mut ROUND : usize = 0
## The walk of the render so far (`Walk`), kept from one `hint` to the next.
mut WALK_I : usize = 0
mut WALK_O : usize = 0
## The source text with its comments (`hide_comments`), and its length.
mut SRC : usize = 0
mut SRC_LEN : usize = 0

## A declaration whose comments still move after this many renders is kept as written.
ROUNDS : usize = 8

tab_get := fn(e : usize, f : usize) -> usize { rt::wtab_get(rt::WTab(TAB), rt::wtab_at(e, 8, f)) }
tab_set := fn(e : usize, f : usize, x : usize) { rt::wtab_set(rt::WTab(TAB), rt::wtab_at(e, 8, f), x) }

byte_at := fn(p : ptr(u8), i : usize) -> u8 { bytes(str_at((p + i), 1))[0] }

## A byte of a name or number: a letter, a digit, `_`, or a byte of a multi-byte character.
is_word := fn(b : u8) -> bool {
  (b >= 97 and b <= 122) or (b >= 65 and b <= 90) or (b >= 48 and b <= 57) or b == 95 or b >= 128
}

## The first `\n` in `[from, end)`, or `end`.
line_end := fn(p : ptr(u8), from : usize, end : usize) -> usize {
  mut i := from
  while i < end {
    if byte_at(p, i) == 10 { return i }
    i += 1
  }
  end
}

has_newline := fn(p : ptr(u8), from : usize, end : usize) -> bool { line_end(p, from, end) < end }

## The start of the line that holds offset `at`.
line_start := fn(p : ptr(u8), at : usize) -> usize {
  mut i := at
  while i > 0 {
    if byte_at(p, i - 1) == 10 { return i }
    i -= 1
  }
  0
}

## The first byte in `[from, end)` that is not blank, or `end`.
skip_blank := fn(p : ptr(u8), from : usize, end : usize) -> usize {
  mut i := from
  while i < end {
    if not lexrt::is_space(byte_at(p, i)) { return i }
    i += 1
  }
  end
}

## The first code token at or after `from`, or `end`: blanks and comments are passed over.
tok_start := fn(p : ptr(u8), from : usize, end : usize) -> usize {
  mut i := skip_blank(p, from, end)
  while i < end {
    if byte_at(p, i) != 35 { return i }                                  ## '#'
    i = skip_blank(p, line_end(p, i, end), end)
  }
  end
}

## The end of a quoted literal whose opening quote is at `s`; a `\` escapes the byte after it.
quote_end := fn(p : ptr(u8), s : usize, end : usize) -> usize {
  q := byte_at(p, s)
  mut i := s + 1
  while i < end {
    b := byte_at(p, i)
    if b == q { return i + 1 }
    if b == 92 { i += 1 }
    i += 1
  }
  end
}

## The end of the code token at `s`: a word, a quoted literal, or one byte of punctuation.
tok_end := fn(p : ptr(u8), s : usize, end : usize) -> usize {
  b := byte_at(p, s)
  if b == 34 or b == 39 { return quote_end(p, s, end) }                  ## '"', '\''
  mut i := s + 1
  if is_word(b) {
    while i < end {
      if not is_word(byte_at(p, i)) { return i }
      i += 1
    }
  }
  i
}

## The first comment in `[from, end)` with no code token before it, or `end`.
comment_start := fn(p : ptr(u8), from : usize, end : usize) -> usize {
  i := skip_blank(p, from, end)
  if i < end {
    if byte_at(p, i) == 35 { return i }
  }
  end
}

is_closer := fn(b : u8) -> bool { b == 41 or b == 93 or b == 125 }       ## ')', ']', '}'

## The first byte of source token `i`; 0 past the last one.
src_byte := fn(src : ptr(u8), i : usize) -> u8 {
  if i >= NTOK { return 0 }
  byte_at(src, tab_get(i, 0))
}

src_text := fn(src : ptr(u8), i : usize) -> str {
  if i >= NTOK { return "" }
  s := tab_get(i, 0)
  str_at((src + s), tab_get(i, 1) - s)
}

## Does a line break stand between source token `i` and the one before it?
src_breaks := fn(src : ptr(u8), i : usize) -> bool {
  if i == 0 or i >= NTOK { return true }
  has_newline(src, tab_get(i - 1, 1), tab_get(i, 0))
}

## The source token that closes the bracket opened by token `i`; `NTOK` when there is none. With
## `flat`, also `NTOK` when a `,` stands directly inside the bracket: `(a, b)` is a tuple, not a group.
src_partner := fn(src : ptr(u8), i : usize, flat : bool) -> usize {
  mut depth : usize = 0
  mut k := i
  while k < NTOK {
    b := src_byte(src, k)
    if b == 40 or b == 91 or b == 123 { depth += 1 }
    if is_closer(b) {
      depth -= 1
      if depth == 0 { return k }
    }
    if flat and b == 44 and depth == 1 { return NTOK }
    k += 1
  }
  NTOK
}

## Does a `(` after source token `i` open an argument list rather than group an expression?
is_callee := fn(src : ptr(u8), i : usize) -> bool {
  b := src_byte(src, i)
  if b == 41 or b == 93 { return true }
  if not is_word(b) { return false }
  match lexrt::word_kind(src_text(src, i)) {
    WordKind::Prefix => { false }
    WordKind::Contextual => { src_text(src, i) != "is" }
    WordKind::Keyword => { true }
    WordKind::Plain => { true }
  }
}

## The walk over the source tokens and the render: the next source token, the render offset reached, and
## the first point where the walk went on without knowing (`src_drops_group`), `held_o` plus one (0: there is none).
Walk := struct { i : usize, o : usize, held_i : usize, held_o : usize }

walk_from := fn(i : usize, o : usize) -> Walk { Walk(i = i, o = o, held_i = 0, held_o = 0) }

## Is source token `i` left out because the token that opens its pair was?
left_out := fn(i : usize) -> bool {
  opener := tab_get(i, 2)
  if opener == 0 { return false }
  tab_get(opener - 1, 3) == 0
}

## May the render leave out source token `c.i`, its own next token standing at `o`? A trailing `,`
## before a closing bracket; a `;` where the render breaks the line or closes the block; the parentheses
## of a group the render needs no parentheses for; the braces of `else { if … }`, written `else if`.
src_may_skip := fn(c : Walk, src : ptr(u8), out : ptr(u8), o : usize, oend : usize) -> bool {
  b := src_byte(src, c.i)
  if b == 44 { return is_closer(src_byte(src, c.i + 1)) }
  if b == 59 {
    if o >= oend or c.o == 0 { return true }
    return byte_at(out, o) == 125 or has_newline(out, c.o, o)
  }
  mut close := NTOK
  if b == 40 {
    if not src_breaks(src, c.i) {
      if is_callee(src, c.i - 1) { return false }
    }
    close = src_partner(src, c.i, true)
  }
  if b == 123 and c.i > 0 {
    if src_text(src, c.i - 1) == "else" and src_text(src, c.i + 1) == "if" { close = src_partner(src, c.i, false) }
  }
  if close >= NTOK { return false }
  tab_set(close, 2, c.i + 1)
  true
}

## May the render hold the token at `o` (ending at `oe`), which the source lacks? A `,` before a closing
## bracket, and the separator of two items the source separates by a line break: a `;`, or a `,` that
## ends its line. A `;` may also follow a `}`, which separates two items by itself.
out_may_skip := fn(c : Walk, src : ptr(u8), out : ptr(u8), o : usize, oend : usize) -> bool {
  b := byte_at(out, o)
  if b == 59 {
    if c.i > 0 {
      if src_byte(src, c.i - 1) == 125 { return true }
    }
    return src_breaks(src, c.i)
  }
  if b != 44 { return false }
  n := tok_start(out, o + 1, oend)
  if n >= oend { return true }
  if is_closer(byte_at(out, n)) { return true }
  src_breaks(src, c.i) and has_newline(out, o, n)
}

## Is the source `(` at `c.i` a group the render leaves out, though a `(` stands at `o` as well? Of
## `((a + b) % 8)`, written `(a + b) % 8`, the outer pair goes: what follows a kept pair is the same on
## both sides, and what follows the outer one is not what follows `(a + b)`. A render that ends before
## that says nothing yet: the pair counts as kept, and the walk is held here.
src_drops_group := fn(in out c : Walk, src : ptr(u8), out : ptr(u8), o : usize, oend : usize) -> bool {
  if src_byte(src, c.i) != 40 or src_byte(src, c.i + 1) != 40 { return false }
  if not src_breaks(src, c.i) {
    if is_callee(src, c.i - 1) { return false }
  }
  close := src_partner(src, c.i, true)
  if close >= NTOK { return false }
  mut after := close + 1
  if src_byte(src, after) == 59 { after += 1 }
  n := tok_start(out, out_partner(out, o, oend), oend)
  if n >= oend {
    if c.held_o == 0 {
      c.held_i = c.i
      c.held_o = c.o + 1
    }
    return false
  }
  src_text(src, after) != str_at((out + n), tok_end(out, n, oend) - n)
}

## The offset past the bracket that closes the one the render opens at `o`, or `oend`.
out_partner := fn(out : ptr(u8), o : usize, oend : usize) -> usize {
  mut depth : usize = 0
  mut k := o
  while k < oend {
    b := byte_at(out, k)
    e := tok_end(out, k, oend)
    if b == 40 or b == 91 or b == 123 { depth += 1 }
    if is_closer(b) {
      depth -= 1
      if depth == 0 { return e }
    }
    k = tok_start(out, e, oend)
  }
  oend
}

## Walk from `c` to the end `oend` of the render, recording where each source token stands in it. False
## at the first token one side has and the other must not lack.
walk := fn(in out c : Walk, src : ptr(u8), out : ptr(u8), oend : usize) -> bool {
  loop {
    while c.i < NTOK {
      if not left_out(c.i) { break }
      tab_set(c.i, 3, 0)
      c.i += 1
    }
    o := tok_start(out, c.o, oend)
    if o >= oend { break }
    oe := tok_end(out, o, oend)
    mut same := src_text(src, c.i) == str_at((out + o), oe - o)
    if same {
      if src_drops_group(c, src, out, o, oend) { same = false }
    }
    if same {
      tab_set(c.i, 3, o + 1)
      c.i += 1
      c.o = oe
    } else if src_may_skip(c, src, out, o, oend) {
      tab_set(c.i, 3, 0)
      c.i += 1
    } else if out_may_skip(c, src, out, o, oend) {
      c.o = oe
    } else {
      return false
    }
  }
  true
}

## Is every source token left after `c` one the finished render may leave out?
walk_done := fn(in out c : Walk, src : ptr(u8), out : ptr(u8), oend : usize) -> bool {
  while c.i < NTOK {
    if not left_out(c.i) {
      if not src_may_skip(c, src, out, oend, oend) { return false }
    }
    tab_set(c.i, 3, 0)
    c.i += 1
  }
  true
}

## Cut the next region: `[lo, hi)` holds one declaration with the comments above it, and `hi` is where
## the next declaration starts. Records its tokens and comments, and returns the region's end — its last
## token, with the comment that trails it; what follows belongs to the next region. The region's render
## will start at `out0` in the output buffer.
pub begin := fn(src : ptr(u8), lo : usize, hi : usize, out0 : usize) -> usize {
  mut tb := rt::WTab(TAB)
  mut tc := rt::Words(TAB_CAP)
  rt::wtab_reserve(tb, tc, rt::Words(0), rt::wtab_words(hi - lo + 1, 8))
  TAB = usize(tb)
  TAB_CAP = usize(tc)
  NTOK = 0
  NCOM = 0
  OUT0 = out0
  ROUND = 1
  WALK_I = 0
  WALK_O = 0
  mut end := lo
  mut coms : usize = 0
  mut i := skip_blank(src, lo, hi)
  while i < hi {
    if byte_at(src, i) == 35 {
      e := line_end(src, i, hi)
      tab_set(coms, 4, i)
      tab_set(coms, 5, trim_end(src, i, e))
      own := NTOK == 0 or has_newline(src, end, i)
      com_put(coms, NTOK, own)
      coms += 1
      if not own {
        NCOM = coms
        end = e
      }
      i = e
    } else {
      tab_set(NTOK, 6, usize(NTOK == 0 or has_newline(src, end, i)))
      end = tok_end(src, i, hi)
      tab_set(NTOK, 0, i)
      tab_set(NTOK, 1, end)
      tab_set(NTOK, 2, 0)
      tab_set(NTOK, 3, 0)
      NTOK = NTOK + 1
      NCOM = coms
      i = end
    }
    i = skip_blank(src, i, hi)
  }
  end
}

## The place of comment `k`: the token it stands before (`NTOK`: none), and whether it has a line of its
## own rather than trailing the code before it.
com_pos := fn(k : usize) -> usize { tab_get(k, 7) / 2 }
com_own := fn(k : usize) -> bool { tab_get(k, 7) % 2 == 1 }
com_put := fn(k : usize, pos : usize, own : bool) { tab_set(k, 7, pos * 2 + usize(own)) }

## Does token `i` begin a line?
breaks := fn(i : usize) -> bool { tab_get(i, 6) == 1 }

## `end` moved back over the blanks that end `[s, end)`: no line of the output ends in one (§4.3.1).
trim_end := fn(p : ptr(u8), s : usize, end : usize) -> usize {
  mut e := end
  while e > s {
    if not lexrt::is_space(byte_at(p, e - 1)) { return e }
    e -= 1
  }
  e
}

## What the comments say about the construct rendered on one line at `[mark, sb.len)`.
pub Hint := enum { Nothing, Inside, Trails }

## Where the render of the region starts in the output buffer `data`.
render_start := fn(data : ptr(u8)) -> ptr(u8) { data + OUT0 }

## A comment inside the construct, between its first and its last token, makes one line impossible
## (TOOL-33; a one-line-eligible construct, §4.3.3). A comment that trails the one source line holding
## the whole construct suppresses its re-wrapping (§4.3.4).
pub hint := fn(in out sb : rt::StrBuf, mark : usize, src : ptr(u8)) -> Hint {
  if NCOM == 0 { return Hint.Nothing }
  mut c := walk_from(WALK_I, WALK_O)
  same := walk(c, src, render_start(sb.data), sb.len - OUT0)
  WALK_I = c.i
  WALK_O = c.o
  if c.held_o != 0 {
    WALK_I = c.held_i
    WALK_O = c.held_o - 1
  }
  if not same { return Hint.Nothing }
  mut first := NTOK
  mut last := NTOK
  mut i := c.i
  while i > 0 {
    i -= 1
    at := tab_get(i, 3)
    if at != 0 {
      if at + OUT0 <= mark { break }
      first = i
      if last >= NTOK { last = i }
    }
  }
  if first >= NTOK { return Hint.Nothing }
  k := com_after(first)
  if k >= NCOM { return Hint.Nothing }
  t := com_pos(k)
  if t <= last { return Hint.Inside }
  if com_own(k) { return Hint.Nothing }
  i = first + 1
  while i < t {
    if breaks(i) { return Hint.Nothing }
    i += 1
  }
  Hint.Trails
}

## The first comment that stands after token `i`; `NCOM` when there is none.
com_after := fn(i : usize) -> usize {
  mut lo : usize = 0
  mut hi := NCOM
  while lo < hi {
    mid := (lo + hi) / 2
    if com_pos(mid) > i { hi = mid } else { lo = mid + 1 }
  }
  lo
}

## The first token of the line that holds token `i`.
line_first := fn(i : usize) -> usize {
  mut f := i
  while f > 0 and not breaks(f) { f -= 1 }
  f
}

## The buffer was cut back to `mark`: the walk goes back to the last token before it.
pub rolled_back := fn(mark : usize) {
  if WALK_O + OUT0 <= mark { return }
  mut i := WALK_I
  mut o : usize = 0
  while i > 0 {
    at := tab_get(i - 1, 3)
    if at != 0 and at + OUT0 <= mark {
      o = at - 1 + tab_get(i - 1, 1) - tab_get(i - 1, 0)
      break
    }
    i -= 1
  }
  WALK_I = i
  WALK_O = o
}

push_range := fn(in out sb : rt::StrBuf, p : ptr(u8), from : usize, to : usize) {
  if to > from { push_str(sb, str_at((p + from), to - from)) }
}

push_spaces := fn(in out sb : rt::StrBuf, n : usize) {
  mut i : usize = 0
  while i < n {
    push_byte(sb, 32)
    i += 1
  }
}

push_comment := fn(in out sb : rt::StrBuf, src : ptr(u8), k : usize) { push_range(sb, src, tab_get(k, 4), tab_get(k, 5)) }

## Blank every comment of the source `src[0, n)` in place, so that a scan of it meets code and blanks
## only, and return a copy that still has them. In place, because an AST span may name text outside the
## file (`__defer`) by its distance from `src`. From here on `push_src` writes the text of the copy.
pub hide_comments := fn(src : ptr(u8), n : usize) -> ptr(u8) {
  mut ar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(ar, n + 4096)
  mut sb := rt::strbuf(ar, n + 4096)
  push_range(sb, src, 0, n)
  mut i : usize = 0
  while i < n {
    if byte_at(src, i) == 35 {
      e := line_end(src, i, n)
      blank(src, i, e)
      i = e
    } else if lexrt::is_space(byte_at(src, i)) {
      i += 1
    } else {
      i = tok_end(src, i, n)
    }
  }
  SRC = unchecked bitcast(usize, sb.data)                  ## unchecked-ok: read back only by `push_src`
  SRC_LEN = n
  sb.data
}

## Overwrite the comment `[from, to)` of the source with spaces. The IR builder has no store of one byte
## through a pointer, so each byte goes in with a word, as `rt::sb_byte` writes one: the space is the word's
## low byte and the seven above it are put back. The source is a `StrBuf`, which keeps 8 bytes past its text.
blank := fn(src : ptr(u8), from : usize, to : usize) {
  for i in from..to {
    p : ptr(mut usize) = unchecked bitcast(ptr(mut usize), src + i)   ## unchecked-ok: a word of the source buffer
    w := deref(p)
    deref(p) = w - w % 256 + 32
  }
}

## Write `n` bytes of the source at `at` as the author wrote them, the comments among them included.
## `src` is the blanked source, which alone holds a span outside the file.
pub push_src := fn(in out sb : rt::StrBuf, src : ptr(u8), at : usize, n : usize) {
  if at >= SRC_LEN {
    push_range(sb, src, at, at + n)
    return
  }
  text : ptr(u8) = unchecked bitcast(ptr(u8), SRC)         ## unchecked-ok: `hide_comments` stored a source pointer
  push_range(sb, text, at, at + n)
}

## Does a comment stand in `[from, to)` of the region's source?
pub holds_comment := fn(from : usize, to : usize) -> bool {
  mut k : usize = 0
  while k < NCOM {
    at := tab_get(k, 4)
    if at >= from and at < to { return true }
    k += 1
  }
  false
}

## Write the path in the source `[at, at + n)`: as written when it stands on one line, blanks around a
## `::` included, else its tokens with nothing between them.
pub push_path := fn(in out sb : rt::StrBuf, src : ptr(u8), at : usize, n : usize) {
  end := at + n
  if not has_newline(src, at, end) {
    push_src(sb, src, at, n)
    return
  }
  mut i := tok_start(src, at, end)
  while i < end {
    e := tok_end(src, i, end)
    push_range(sb, src, i, e)
    i = tok_start(src, e, end)
  }
}

## The indent of the line that holds offset `at`.
indent_at := fn(p : ptr(u8), at : usize) -> usize {
  ls := line_start(p, at)
  skip_blank(p, ls, at) - ls
}

## The weaving of the comments into the render: how far the render is copied, the end of the last
## comment the render itself holds, the line break the last trailing comment stands at plus one, and,
## while the comments of an empty block are being written, the indent of its `}` plus one.
Weft := struct { cut : usize, seen : usize, taken : usize, block : usize }

## End an empty block whose comments have been written: its `}` goes on its own line.
close_block := fn(in out w : Weft, in out sb : rt::StrBuf) {
  if w.block == 0 { return }
  push_str(sb, "\n")
  push_spaces(sb, w.block - 1)
  w.block = 0
}

## Write comment `k` into the empty block `{}` whose `}` is at `no`: on its own line one level in, or,
## when it trails the `{`, on the line of the `{`. False when `no` closes no empty block.
weave_block := fn(in out w : Weft, in out sb : rt::StrBuf, src : ptr(u8), out : ptr(u8), k : usize, no : usize) -> bool {
  own := com_own(k)
  if w.block == 0 {
    if no == 0 or byte_at(out, no) != 125 { return false }
    open := trim_end(out, 0, no)
    if open == 0 or open <= w.cut { return false }
    if byte_at(out, open - 1) != 123 { return false }
    push_range(sb, out, w.cut, open)
    w.cut = no
    w.block = indent_at(out, open - 1) + 1
  } else if not own or w.cut != no {
    return false
  }
  if own {
    push_str(sb, "\n")
    push_spaces(sb, w.block + 1)
  } else {
    push_str(sb, " ")
  }
  push_comment(sb, src, k)
  true
}

## The render offset of the first token in `[from, to)` the render holds, plus one; 0 when none.
rendered_at := fn(from : usize, to : usize) -> usize {
  mut i := from
  while i < to {
    if tab_get(i, 3) != 0 { return tab_get(i, 3) }
    i += 1
  }
  0
}

## Put comment `k` in its place (Tooling §4.3.4). A comment on its own line goes above the output line
## that begins with the token after it, at that line's indent, or one level deeper above a closing
## bracket. A trailing comment ends the output line that holds the first token of its source line
## (TOOL-26); one between the links of a member chain laid out link by link ends the line of the link it
## trailed (TOOL-33). False when there is no such line.
weave_comment := fn(in out w : Weft, in out sb : rt::StrBuf, src : ptr(u8), out : ptr(u8), oend : usize, k : usize) -> bool {
  t := com_pos(k)
  mut no := oend
  at := rendered_at(t, NTOK)
  if at != 0 { no = at - 1 }
  ## A stretch the renderer copies from the source brings its comments with it.
  oc := comment_start(out, max_of(w.seen, prev_end(out, no, oend)), oend)
  if oc < no {
    oe := line_end(out, oc, oend)
    if str_at((out + oc), trim_end(out, oc, oe) - oc) == str_at((src + tab_get(k, 4)), tab_get(k, 5) - tab_get(k, 4)) {
      w.seen = oe
      return true
    }
  }
  if com_own(k) {
    if no >= oend { return false }
    ls := line_start(out, no)
    if ls < w.cut or skip_blank(out, ls, no) != no { return weave_block(w, sb, src, out, k, no) }
    close_block(w, sb)
    push_range(sb, out, w.cut, ls)
    w.cut = ls
    mut ind := no - ls
    if is_closer(byte_at(out, no)) { ind += 2 }
    push_spaces(sb, ind)
    push_comment(sb, src, k)
    push_str(sb, "\n")
    return true
  }
  mut first := rendered_at(line_first(t - 1), t)
  if no < oend and byte_at(out, no) == 46 {                               ## '.'
    if skip_blank(out, line_start(out, no), no) == no { first = prev_end(out, no, oend) }
  }
  if first == 0 { return false }
  le := line_end(out, first - 1, oend)
  if no < le { return weave_block(w, sb, src, out, k, no) }
  if le < w.cut or le + 1 == w.taken { return false }
  if line_has_comment(out, first - 1, le) { return false }
  close_block(w, sb)
  push_range(sb, out, w.cut, le)
  w.cut = le
  w.taken = le + 1
  push_str(sb, " ")
  push_comment(sb, src, k)
  true
}

max_of := fn(a : usize, b : usize) -> usize {
  if a > b { return a }
  b
}

## The end of the last render token before `no`, looking only as far back as the comments between them.
prev_end := fn(out : ptr(u8), no : usize, oend : usize) -> usize {
  mut e := no
  if no >= oend { e = oend }
  loop {
    e = trim_end(out, 0, e)
    ls := line_start(out, e)
    c := line_comment(out, ls, e)
    if c >= e { return e }
    e = c
  }
  e
}

## The comment on the line `[ls, le)`, or `le`: a `#` inside a literal starts none.
line_comment := fn(out : ptr(u8), ls : usize, le : usize) -> usize {
  mut i := skip_blank(out, ls, le)
  while i < le {
    if byte_at(out, i) == 35 { return i }
    i = skip_blank(out, tok_end(out, i, le), le)
  }
  le
}

line_has_comment := fn(out : ptr(u8), at : usize, le : usize) -> bool { line_comment(out, line_start(out, at), le) < le }

## Does the render `[from, oend)` hold a comment? Asked once every source comment has its place, from
## the end of the last one the render brought along: any other was put there twice.
comment_left := fn(out : ptr(u8), from : usize, oend : usize) -> bool {
  mut i := skip_blank(out, from, oend)
  while i < oend {
    if byte_at(out, i) == 35 { return true }
    i = skip_blank(out, tok_end(out, i, oend), oend)
  }
  false
}

## Write the render `out[0, oend)` to `sb` with every comment of the region in its place.
weave := fn(in out sb : rt::StrBuf, src : ptr(u8), out : ptr(u8), oend : usize) -> bool {
  mut w := Weft(cut = 0, seen = 0, taken = 0, block = 0)
  mut k : usize = 0
  while k < NCOM {
    if not weave_comment(w, sb, src, out, oend, k) { return false }
    k += 1
  }
  if comment_left(out, w.seen, oend) { return false }
  close_block(w, sb)
  push_range(sb, out, w.cut, oend)
  true
}

## Take the places of the comments and the line breaks from the woven text `[at, end)` of the render
## `out[0, oend)`. True when the round before had them all where they are now.
relayout := fn(woven : ptr(u8), end : usize, out : ptr(u8), oend : usize) -> bool {
  mut still := true
  mut k : usize = 0
  mut t := next_rendered(0)
  mut o : usize = 0
  mut i := skip_blank(woven, 0, end)
  mut from : usize = 0
  while i < end {
    brk := from == 0 or has_newline(woven, from, i)
    if byte_at(woven, i) == 35 {
      if next_rendered(com_pos(k)) != t or com_own(k) != brk { still = false }
      com_put(k, t, brk)
      k += 1
      from = line_end(woven, i, end)
    } else {
      o = tok_start(out, o, oend)
      if t < NTOK and tab_get(t, 3) == o + 1 {
        if breaks(t) != brk { still = false }
        tab_set(t, 6, usize(brk))
        t = next_rendered(t + 1)
      }
      from = tok_end(woven, i, end)
      o = tok_end(out, o, oend)
    }
    i = skip_blank(woven, from, end)
  }
  still
}

## The first token from `i` on that the render holds, or `NTOK`. The others stand on no line.
next_rendered := fn(i : usize) -> usize {
  mut t := i
  while t < NTOK {
    if tab_get(t, 3) != 0 { return t }
    tab_set(t, 6, 0)
    t += 1
  }
  t
}

## The region's render stands at `[OUT0, sb.len)`: give it its comments, or replace it by the source
## text. False, with the render taken back, when a comment moved and the region has to be rendered again.
pub finish := fn(in out sb : rt::StrBuf, src : ptr(u8), lo : usize, end : usize) -> bool {
  out := render_start(sb.data)
  oend := sb.len - OUT0
  mut c := walk_from(0, 0)
  mut i : usize = 0
  while i < NTOK {
    tab_set(i, 2, 0)
    tab_set(i, 3, 0)
    i += 1
  }
  same := walk(c, src, out, oend) and walk_done(c, src, out, oend)
  mut stop := c.i
  if stop >= NTOK { stop = NTOK - 1 }
  if same {
    stop = NTOK
    if NCOM == 0 and not comment_left(out, 0, oend) { return true }
    ## The woven text is built after the render and then moved over it. An append writes a whole word, so
    ## the two stay eight bytes apart.
    push_spaces(sb, 8)
    woven := sb.len
    if weave(sb, src, out, oend) {
      n := sb.len - woven
      if relayout(render_start(sb.data) + oend + 8, n, out, oend) {
        sb.len = OUT0
        push_range(sb, out, oend + 8, oend + 8 + n)
        return true
      }
      if ROUND < ROUNDS {
        ROUND += 1
        sb.len = OUT0
        WALK_I = 0
        WALK_O = 0
        return false
      }
    }
  }
  sb.len = OUT0
  verbatim(sb, src, lo, end)
  kept_note(src, stop)
  true
}

## Say on standard error that a declaration was kept as written, and why: its layout is the author's, not
## the canonical one. `at` is the first source token the render does not follow; `NTOK` when the text was
## rebuilt and a comment found no place in it.
kept_note := fn(src : ptr(u8), at : usize) {
  if NTOK == 0 { return }
  mut ar := rt::Arena(base = 0, off = 0, cap = 0)
  rt::arena_init(ar, 4096)
  mut b := rt::strbuf(ar, 256)
  push_str(b, "alatyr: fmt: the declaration at line ")
  push_int(b, i64(line_no(src, tab_get(0, 0))))
  if at < NTOK {
    push_str(b, " is kept as written: fmt cannot rebuild its text at line ")
    push_int(b, i64(line_no(src, tab_get(at, 0))))
    push_str(b, "\n")
  } else {
    push_str(b, " is kept as written: a comment in it has no place in the formatted text\n")
  }
  rt::sb_flush(b, 2)
}

## The number, from 1, of the line that holds offset `at`.
line_no := fn(p : ptr(u8), at : usize) -> usize {
  mut line : usize = 1
  mut i : usize = 0
  while i < at {
    if byte_at(p, i) == 10 { line += 1 }
    i += 1
  }
  line
}

## Write the source text `[lo, end)` as the author wrote it, from its first line that is not blank.
pub verbatim := fn(in out sb : rt::StrBuf, src : ptr(u8), lo : usize, end : usize) {
  from := skip_blank(src, lo, end)
  to := trim_end(src, from, end)
  if from >= to { return }
  push_range(sb, src, from, to)
  push_str(sb, "\n")
}

## Write the comments of `[lo, end)`, a stretch with no code in it, one per line.
pub comments_only := fn(in out sb : rt::StrBuf, src : ptr(u8), lo : usize, end : usize) {
  mut i := comment_start(src, lo, end)
  while i < end {
    e := line_end(src, i, end)
    push_range(sb, src, i, trim_end(src, i, e))
    push_str(sb, "\n")
    i = comment_start(src, e, end)
  }
}

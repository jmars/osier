/-
midcval — Ssa: the .ssa TEXT as a syntax tree.

SCOPE.  A line-oriented, byte-level parser for the QBE IL text that
`Mid/Qbe/Print.elm` emits.  The PRINTER is the grammar's authority: one
construct per line, tab-indented instructions, `@label` blocks, `\t` + jump as
each block's last line (`printBlock`, Print.elm:247-258).  This parser accepts
exactly that language and REFUSES anything else (`Except String`), so an
unrecognized line is a loud `exit 2`, never a silently skipped one.

STATUS.  Total over its input: the scan is a `while` loop over the input
`ByteArray` (never `String.toList` — the seed is 68 MB, plan §3 risk 3), and
every failure is a `throw` with the line number.  The byte-level scan is sound
for this grammar because every TOKEN is ASCII: the only non-ASCII bytes live
inside `data` string literals, which are skipped whole by line.

WHAT IS PARSED.  The 10 emitted instruction constructors
(Il.elm:200-229: Bin/Cmp/Load/Store/Blit/Call/TailCall/Alloc/Cmt/Unary — the
plan says 9 and omits `Unary`, the conversion family, MEASURED present in the
seed as `extsw`/`extuw`/`sltof`/`dtosi`), the 5 jumps (Il.elm:166-171), the
`function`/`export function` header, and `type`/`data` lines, which are
skipped (they carry no frame fact).  Every mnemonic is checked against the
printer's own tables, so `Print.elm` gaining a mnemonic this file does not know
is a REFUSAL rather than a misparse.
-/

import Std
import Midcval.Abi

namespace Midcval

/-! ## 1. The syntax tree -/

/-- Where a fact was found: the defun, the block, and the instruction's index
inside that block.  Every violation carries one (plan §3 S5). -/
structure Loc where
  func : String
  block : String
  idx : Nat
  deriving Repr, Inhabited, BEq

def Loc.render (l : Loc) : String :=
  s!"{l.func} @{l.block} [{l.idx}]"

inductive Arg
  | con (n : Int)
  | tmp (t : String)
  | sym (s : String)
  deriving Repr, Inhabited, BEq

inductive CallArg
  | val (ty : String) (a : Arg)
  | env (a : Arg)
  | ellipsis
  deriving Repr, Inhabited, BEq

/-- The 10 constructors of `Mid.Qbe.Il.Inst` (Il.elm:200-229).  Ops are kept as
the printed mnemonic; `Ssa.lean` validates each against the printer's tables,
so a mnemonic is a fact of the text, not of an enum that could drift. -/
inductive Inst
  | bin (dst : Option String) (ty : String) (op : String) (a b : Arg)
  | cmp (dst : Option String) (oty : String) (op : String) (a b : Arg)
  | load (dst : Option String) (ty : String) (op : String) (a : Arg)
  | unary (dst : Option String) (ty : String) (op : String) (a : Arg)
  | store (st : String) (v addr : Arg)
  | blit (src dst : Arg) (n : Int)
  | call (dst : Option String) (ret : String) (target : Arg) (args : List CallArg)
  | tcall (ret : String) (target : Arg) (args : List CallArg)
  | alloc (dst : String) (n : Int)
  | cmt (s : String)
  deriving Repr, Inhabited

inductive Jump
  | jmp (l : String)
  | jnz (c : Arg) (t e : String)
  | ret (a : Option Arg)
  | hlt
  | fall
  deriving Repr, Inhabited

structure Block where
  label : String
  body : Array Inst
  jump : Jump
  deriving Repr, Inhabited

structure Func where
  name : String
  exported : Bool
  ret : String
  params : Array (String × String)
  hasEnv : Bool
  blocks : Array Block
  deriving Repr, Inhabited

structure Program where
  funcs : Array Func
  deriving Repr, Inhabited

/-! ## 2. Frame classification

The three shapes `Abi.lean`'s header documents.  `pooled` and `unknown` are
REFUSALS: the validator has no checks defined for them and will not accept a
defun vacuously. -/

inductive FrameKind
  | native     -- `alloc8 (24+8n)`, `add %f, 24`, `%lp = %f - 24`: LINKED, scanned
  | zeroBump   -- `alloc8 (24+8n)`, `add %f, 24`, NO `%lp`: the ZERO-BUMP arm —
               -- the header is allocated but the frame never joins the chain
               -- (Lower.elm:15590-15600: "ZERO-BUMP drops link, live=0 and the
               -- unlink as ONE decision"), so its slots are NEVER scanned
  | frameFree  -- `alloc8 (8n)`, no header at all (PLeaf/PAlloc)
  | none       -- no `%f`
  | pooled     -- `%f = call $q_*frameEnter(...)`: REFUSED
  | unknown    -- anything else: REFUSED
  deriving Repr, Inhabited, BEq

structure Frame where
  kind : FrameKind
  nslots : Nat
  bytes : Nat
  deriving Repr, Inhabited, BEq

/-- The `l`-typed type letter of an assignment or a call's return class.  The
printer writes `=l`/`=w`/`=d`/`=s` for a base type and `=:name` for an
aggregate (`printAbi`, Print.elm:364-372). -/
def isBaseTy (s : String) : Bool := s == "w" || s == "l" || s == "s" || s == "d"

/-- The frame a defun's prologue declares, or an error naming the shape the
validator does not recognize (FAIL CLOSED, plan §1 D3).

THE HEADER IS 24 BYTES AT BOTH WORD WIDTHS (Abi.hdrBytes, MEASURED on both
emits); only the SLOT stride comes from the layout.  The prologue's two marker
constants (`%f = add %f, hdrBytes`, `%lp = sub %f, hdrBytes`) are the header's, so
they do not move with the width either. -/
def classify (l : Layout) (f : Func) : Except String Frame := do
  let body0 := match f.blocks[0]? with
    | some b => b.body
    | none => #[]
  let mut bytes : Option Int := none
  let mut hasAdd := false
  let mut hasLp := false
  let mut pooled := false
  for i in body0 do
    match i with
    | .alloc dst n =>
      if dst == "f" then
        if bytes.isSome then throw "two `%f =l alloc8` in one prologue"
        bytes := some n
    | .bin (some "f") "l" "add" (.tmp "f") (.con n) => if n == hdrBytes then hasAdd := true
    | .bin (some "lp") "l" "sub" (.tmp "f") (.con n) => if n == hdrBytes then hasLp := true
    | .call (some "f") _ (.sym s) _ =>
      if (demangle s).endsWith "frame-enter" then pooled := true
    | _ => pure ()
  if pooled then
    return { kind := .pooled, nslots := 0, bytes := 0 }
  match bytes with
  | none =>
    if hasLp then throw "`%lp` with no `%f =l alloc8`"
    return { kind := .none, nslots := 0, bytes := 0 }
  | some n =>
    if n < 0 then throw "negative frame size"
    let n := n.toNat
    let stride := l.slotStride
    if hasAdd && hasLp then
      if n < hdrBytes || (n - hdrBytes) % stride != 0 then
        throw s!"native frame `alloc8 {n}` is not {hdrBytes} + {stride}*nslots (word width {l.width})"
      return { kind := .native, nslots := (n - hdrBytes) / stride, bytes := n }
    else if hasLp then
      throw "`%lp = %f - 24` with no `%f = add %f, 24`"
    else if hasAdd then
      return { kind := .zeroBump, nslots := (n - hdrBytes) / stride, bytes := n }
    else
      if n % stride != 0 then throw s!"frame-free `alloc8 {n}` is not {stride}*nslots"
      return { kind := .frameFree, nslots := n / stride, bytes := n }

/-! ## 3. The parser

A `while`-driven line scanner over the input `ByteArray`.  The state carries
the parse cursor, the current line's bounds, and the function being built. -/

structure Acc where
  funcs : Array Func := #[]
  name : String := ""
  exported : Bool := false
  ret : String := ""
  params : Array (String × String) := #[]
  hasEnv : Bool := false
  inFunc : Bool := false
  blocks : Array Block := #[]
  label : String := ""
  body : Array Inst := #[]
  jump : Option Jump := none
  deriving Inhabited

structure PSt where
  ba : ByteArray
  pos : Nat
  stop : Nat
  line : Nat
  acc : Acc

abbrev PM := EStateM String PSt

def bail (m : String) : PM α := throw m

/-- Build a String from a byte range.  Total and exact for ASCII, which is what
every token in this grammar is; a non-ASCII byte (a `data` string body, which
this parser never tokenizes) would become a Latin-1 char rather than a
malformed UTF-8 sequence. -/
def mkStr (ba : ByteArray) (a b : Nat) : String :=
  -- Every slice this parser takes starts and ends on an ASCII delimiter, so it
  -- is always valid UTF-8; the fallback is unreachable but total.
  match String.fromUTF8? (ba.extract a b) with
  | some s => s
  | none =>
    Id.run do
      let mut s : String := ""
      let mut i := a
      while i < b do
        s := s.push (Char.ofNat (ba.get! i).toNat)
        i := i + 1
      return s

/-- Bytes that end a token.  `,` `(` `)` are QBE's separators; space and tab
are the printer's. -/
def isDelim (b : UInt8) : Bool :=
  b == 32 || b == 9 || b == 44 || b == 40 || b == 41

def tokenEnd (ba : ByteArray) (p stop : Nat) : Nat :=
  Id.run do
    let mut i := p
    while i < stop && !isDelim (ba.get! i) do
      i := i + 1
    return i

def skipSpAt (ba : ByteArray) (p stop : Nat) : Nat :=
  Id.run do
    let mut i := p
    while i < stop && (ba.get! i == 32 || ba.get! i == 9) do
      i := i + 1
    return i

def lineEnd (ba : ByteArray) (p : Nat) : Nat :=
  Id.run do
    let mut i := p
    while i < ba.size && ba.get! i != 10 do
      i := i + 1
    return i

def skipSp : PM Unit := do
  let s ← get
  set { s with pos := skipSpAt s.ba s.pos s.stop }

def atEnd : PM Bool := do
  let s ← get
  pure (s.pos >= s.stop)

def peekByte : PM (Option UInt8) := do
  let s ← get
  pure (if s.pos < s.stop then some (s.ba.get! s.pos) else none)

/-- Read one token, advancing past it.  A token never crosses a separator. -/
def tok : PM String := do
  skipSp
  let s ← get
  let e := tokenEnd s.ba s.pos s.stop
  if e == s.pos then bail s!"expected a token at byte {s.pos}"
  let t := mkStr s.ba s.pos e
  set { s with pos := e }
  pure t

def expect (c : Char) : PM Unit := do
  skipSp
  let b ← peekByte
  match b with
  | some x =>
    if x.toNat == c.toNat then
      modify fun s => { s with pos := s.pos + 1 }
    else bail s!"expected '{c}', found '{Char.ofNat x.toNat}'"
  | none => bail s!"expected '{c}' at end of line"

/-- Parse a QBE constant: a decimal integer, possibly negative. -/
def parseInt (t : String) : PM Int :=
  match t.toInt? with
  | some n => pure n
  | none => bail s!"not an integer constant: '{t}'"

def parseArg : PM Arg := do
  let t ← tok
  if t.startsWith "%" then
    if t.length < 2 then bail "empty temp name"
    pure (.tmp ((t.drop 1).toString))
  else if t.startsWith "$" then
    if t.length < 2 then bail "empty symbol name"
    pure (.sym ((t.drop 1).toString))
  else if t == "..." then bail "`...` is not an argument"
  else pure (.con (← parseInt t))

/-- `(a, b, ...)` — the call argument list, including the `...` marker and
`env %x` (Print.elm:349-362). -/
def parseArgs : PM (List CallArg) := do
  expect '('
  let mut args : List CallArg := []
  skipSp
  let mut first := true
  let mut done := false
  while !done do
    skipSp
    let b ← peekByte
    match b with
    | none => bail "unterminated argument list"
    | some x =>
      if x.toNat == ')'.toNat then
        modify fun s => { s with pos := s.pos + 1 }
        done := true
      else
        if !first then
          expect ','
          skipSp
        first := false
        -- `...` is a bare token; `env %x` is a keyword + arg; otherwise `ty arg`
        let save ← get
        let t ← tok
        if t == "..." then
          args := args ++ [.ellipsis]
        else if t == "env" then
          let a ← parseArg
          args := args ++ [.env a]
        else
          set save
          let ty ← tok
          let a ← parseArg
          args := args ++ [.val ty a]
  pure args

/-! ### Mnemonic tables (Print.elm's own lists) -/

def binOps : List String :=
  ["add", "sub", "mul", "div", "and", "or", "xor", "shl", "sar", "shr"]

def cmpOps : List String :=
  ["ceq", "cne", "cslt", "csle", "csgt", "csge", "clt", "cle", "cgt", "cge"]

def loadOps : List String :=
  ["loadw", "loadl", "loadd", "loadub", "loaduw", "loaduh", "loadsh", "loadsb"]

def unaryOps : List String := ["extsw", "extuw", "sltof", "dtosi"]

def storeOps : List String := ["storew", "storel", "stored", "storeb", "storeh"]

/-- A comparison mnemonic carries its OPERAND type as the last letter
(Print.elm:295-296: `cmpName op ++ printTy oty`). -/
def cmpOk (m : String) : Bool :=
  if m.length < 4 then false
  else
    let base := (m.dropEnd 1).toString
    let suff := (m.drop (m.length - 1)).toString
    isBaseTy suff && cmpOps.contains base

/-- Read the `=ty` part of an assignment (`=l`, `=w`, `=:val`). -/
def parseAssignTy : PM String := do
  let b ← peekByte
  match b with
  | some x =>
    if x.toNat == ':'.toNat then
      modify fun s => { s with pos := s.pos + 1 }
      let t ← tok
      pure (":" ++ t)
    else
      let c := Char.ofNat x.toNat
      let ts := c.toString
      if isBaseTy ts then
        modify fun s => { s with pos := s.pos + 1 }
        pure ts
      else bail s!"not a base type: '{c}'"
  | none => bail "expected a type after '='"

/-! ### Instructions and jumps -/

inductive Item
  | inst (i : Inst)
  | jump (j : Jump)

/-- The rest of a comment line, verbatim. -/
def restOfLine : PM String := do
  let s ← get
  let t := mkStr s.ba s.pos s.stop
  set { s with pos := s.stop }
  pure t

/-- One indented line: an instruction or a block-final jump. -/
def parseItem : PM Item := do
  skipSp
  let b ← peekByte
  match b with
  | none => bail "empty instruction line"
  | some x =>
    if x.toNat == '#'.toNat then
      modify fun s => { s with pos := s.pos + 1 }
      let c ← restOfLine
      let c := (c.dropWhile (· == ' ')).toString
      if c == "(fallthrough)" then pure (.jump .fall)
      else pure (.inst (.cmt c))
    else if x.toNat == '%'.toNat then
      let dst ← tok
      let dst := (dst.drop 1).toString
      expect '='
      let ty ← parseAssignTy
      skipSp
      let op ← tok
      if binOps.contains op then
        let a ← parseArg
        expect ','
        let b ← parseArg
        pure (.inst (.bin (some dst) ty op a b))
      else if cmpOk op then
        let a ← parseArg
        expect ','
        let b ← parseArg
        pure (.inst (.cmp (some dst) ty op a b))
      else if loadOps.contains op then
        let a ← parseArg
        pure (.inst (.load (some dst) ty op a))
      else if unaryOps.contains op then
        let a ← parseArg
        pure (.inst (.unary (some dst) ty op a))
      else if op == "alloc8" then
        let n ← parseArg
        match n with
        | .con k => pure (.inst (.alloc dst k))
        | _ => bail "alloc8 size is not a constant"
      else if op == "call" then
        let target ← parseArg
        let args ← parseArgs
        pure (.inst (.call (some dst) ty target args))
      else
        bail s!"unknown assignment mnemonic '{op}'"
    else
      let op ← tok
      if storeOps.contains op then
        let v ← parseArg
        expect ','
        let addr ← parseArg
        pure (.inst (.store op v addr))
      else if op == "blit" then
        let src ← parseArg
        expect ','
        let dst ← parseArg
        expect ','
        let n ← parseArg
        match n with
        | .con k => pure (.inst (.blit src dst k))
        | _ => bail "blit size is not a constant"
      else if op == "call" then
        let target ← parseArg
        let args ← parseArgs
        pure (.inst (.call none "" target args))
      else if op == "tcall" then
        let ty ← tok
        let target ← parseArg
        let args ← parseArgs
        pure (.inst (.tcall ty target args))
      else if op == "jmp" then
        let l ← tok
        if !l.startsWith "@" then bail "jmp target is not a label"
        pure (.jump (.jmp ((l.drop 1).toString)))
      else if op == "jnz" then
        let c ← parseArg
        expect ','
        let t ← tok
        expect ','
        let e ← tok
        if !t.startsWith "@" || !e.startsWith "@" then bail "jnz target is not a label"
        pure (.jump (.jnz c ((t.drop 1).toString) ((e.drop 1).toString)))
      else if op == "ret" then
        let b2 ← peekByte
        match b2 with
        | none => pure (.jump (.ret none))
        | some _ => pure (.jump (.ret (some (← parseArg))))
      else if op == "hlt" then
        pure (.jump .hlt)
      else
        bail s!"unknown mnemonic '{op}'"

/-! ### The function accumulator -/

def closeBlock : PM Unit := do
  let s ← get
  match s.acc.jump with
  | none => bail s!"block '@{s.acc.label}' has no jump"
  | some j =>
    let blk : Block := { label := s.acc.label, body := s.acc.body, jump := j }
    set { s with acc := { s.acc with blocks := s.acc.blocks.push blk, body := #[], jump := none } }

/-- Close the current block if one is open.  The `@label` that opens a
function's first block finds no block to close. -/
def closeBlockIfOpen : PM Unit := do
  let s ← get
  if s.acc.jump.isSome || s.acc.body.size > 0 then closeBlock else pure ()

def closeFunc : PM Unit := do
  closeBlockIfOpen
  let s ← get
  let f : Func := { name := s.acc.name, exported := s.acc.exported, ret := s.acc.ret, params := s.acc.params, hasEnv := s.acc.hasEnv, blocks := s.acc.blocks }
  set { s with acc := { s.acc with funcs := s.acc.funcs.push f, inFunc := false, blocks := #[] } }

/-- `function <abi> $name(<params>) {` — with or without the leading `export`
already consumed. -/
def parseFuncHeader (exported : Bool) : PM Unit := do
  let ret ← tok
  if !(isBaseTy ret || ret.startsWith ":") then bail s!"not a return class: '{ret}'"
  let name ← tok
  if !name.startsWith "$" then bail "function name is not a symbol"
  expect '('
  let mut params : Array (String × String) := #[]
  let mut hasEnv := false
  skipSp
  let mut done := false
  let mut first := true
  while !done do
    skipSp
    let b ← peekByte
    match b with
    | none => bail "unterminated parameter list"
    | some x =>
      if x.toNat == ')'.toNat then
        modify fun s => { s with pos := s.pos + 1 }
        done := true
      else
        if !first then
          expect ','
          skipSp
        first := false
        let save ← get
        let t ← tok
        if t == "env" then
          let a ← parseArg
          match a with
          | .tmp _ => hasEnv := true
          | _ => bail "`env` takes a temp"
        else
          set save
          let ty ← tok
          if !(isBaseTy ty || ty.startsWith ":") then bail s!"not a parameter class: '{ty}'"
          let a ← parseArg
          match a with
          | .tmp n => params := params.push (ty, n)
          | _ => bail "a parameter must be a temp"
  skipSp
  expect '{'
  let s ← get
  if s.acc.inFunc then bail "nested function"
  let acc : Acc := { s.acc with inFunc := true, name := (name.drop 1).toString, exported := exported, ret := ret, params := params, hasEnv := hasEnv, blocks := #[], body := #[], jump := none, label := "" }
  set { s with acc := acc }

/-! ### One line -/

def firstWord : PM String := do
  let s ← get
  let e := tokenEnd s.ba s.pos s.stop
  pure (mkStr s.ba s.pos e)

def parseLine : PM Unit := do
  let s ← get
  if s.pos >= s.stop then pure ()
  else
    let b := s.ba.get! s.pos
    if b.toNat == '#'.toNat then
      pure ()
    else if b.toNat == 9 then
      modify fun s => { s with pos := s.pos + 1 }
      let it ← parseItem
      let s ← get
      if !s.acc.inFunc then bail "instruction outside a function"
      match it with
      | .inst i =>
        if s.acc.jump.isSome then bail "instruction after the block's jump"
        set { s with acc := { s.acc with body := s.acc.body.push i } }
      | .jump j =>
        if s.acc.jump.isSome then bail "two jumps in one block"
        set { s with acc := { s.acc with jump := some j } }
    else if b.toNat == '@'.toNat then
      let s ← get
      if !s.acc.inFunc then bail "block label outside a function"
      closeBlockIfOpen
      let l ← tok
      modify fun s => { s with acc := { s.acc with label := (l.drop 1).toString, body := #[], jump := none } }
    else if b.toNat == '}'.toNat then
      let s ← get
      if !s.acc.inFunc then bail "stray '}'"
      closeFunc
    else
      let w ← firstWord
      if w == "function" then
        modify fun s => { s with pos := s.pos + 8 }
        parseFuncHeader false
      else if w == "export" then
        modify fun s => { s with pos := s.pos + 6 }
        skipSp
        let w2 ← firstWord
        if w2 == "function" then
          modify fun s => { s with pos := s.pos + 8 }
          parseFuncHeader true
        else
          set { s with pos := s.stop }
      else if w == "type" || w == "data" then
        -- these carry no frame fact: skip them whole
        set { s with pos := s.stop }
      else
        -- FAIL CLOSED: a top-level line this grammar does not know is a
        -- REFUSAL, not a skip.  Without this, any text file parses as zero
        -- defuns and "PASSes" (MEASURED: `hello\nworld\n` did exactly that).
        bail s!"unrecognized top-level line '{w}'"

/-! ### The driver -/

def parseSsa (src : String) : Except String Program :=
  Id.run do
    let ba := src.toUTF8
    let mut st : PSt := { ba := ba, pos := 0, stop := 0, line := 0, acc := {} }
    let mut err : Option String := none
    while st.pos < ba.size && err.isNone do
      let e := lineEnd ba st.pos
      st := { st with stop := e, line := st.line + 1 }
      match (parseLine.run st) with
      | .ok _ st' => st := { st' with pos := e + 1 }
      | .error msg _ => err := some s!"line {st.line}: {msg}"
    match err with
    | some m => .error m
    | none =>
      if st.acc.inFunc then .error s!"line {st.line}: unterminated function '{st.acc.name}'"
      else .ok { funcs := st.acc.funcs }

end Midcval

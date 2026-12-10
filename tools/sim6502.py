"""A small Apple IIe for testing: NMOS 6502 with cycle counts, main/aux memory
switching (RAMRD, RAMWRT, 80STORE), page flipping, vertical blank, keyboard,
joystick and buttons 0 and 1.

It only has what the runner uses. There is no ROM: the few ROM routines the
game calls are stubs, and anything unexpected raises BadOpcode. ProDOS's MLI is
a stand-in for the calls the best times use (create, open, read, write, set
EOF, close) on files in `files`; QUIT raises BadOpcode ("at bf00").
See testRunner.py.
"""

FRAME = 17030           # cycles in 1/60 s
VISIBLE = 12480         # of which the picture is being drawn


class BadOpcode(Exception):
    pass


# opcode: (mnemonic, mode, cycles, page-cross penalty)
T = {}
def op(m, s):
    for e in s.split():
        c, mode, cy = e.split(":")
        T[int(c, 16)] = (m, mode, int(cy.rstrip("+")), cy.endswith("+"))
for m, b in (("ora",0),("and",0x20),("eor",0x40),("adc",0x60),("lda",0xA0),("cmp",0xC0),("sbc",0xE0)):
    op(m, " ".join(f"{b+o:x}:{x}" for o, x in ((9,"imm:2"),(5,"zp:3"),(0x15,"zpx:4"),(0xD,"abs:4"),(0x1D,"abx:4+"),(0x19,"aby:4+"),(1,"izx:6"),(0x11,"izy:5+"))))
op("sta","85:zp:3 95:zpx:4 8d:abs:4 9d:abx:5 99:aby:5 81:izx:6 91:izy:6")
op("ldx","a2:imm:2 a6:zp:3 b6:zpy:4 ae:abs:4 be:aby:4+")
op("ldy","a0:imm:2 a4:zp:3 b4:zpx:4 ac:abs:4 bc:abx:4+")
op("stx","86:zp:3 96:zpy:4 8e:abs:4"); op("sty","84:zp:3 94:zpx:4 8c:abs:4")
op("cpx","e0:imm:2 e4:zp:3 ec:abs:4"); op("cpy","c0:imm:2 c4:zp:3 cc:abs:4")
op("bit","24:zp:3 2c:abs:4")
for m, b in (("asl",0),("rol",0x20),("lsr",0x40),("ror",0x60),("dec",0xC0),("inc",0xE0)):
    op(m, f"{b+6:x}:zp:5 {b+0x16:x}:zpx:6 {b+0xe:x}:abs:6 {b+0x1e:x}:abx:7" + (f" {b+0xa:x}:acc:2" if b < 0xC0 else ""))
for c, m in ((0x10,"bpl"),(0x30,"bmi"),(0x50,"bvc"),(0x70,"bvs"),(0x90,"bcc"),(0xB0,"bcs"),(0xD0,"bne"),(0xF0,"beq")): T[c]=(m,"rel",2,False)
for c, m, cy in ((0xAA,"tax",2),(0xA8,"tay",2),(0x8A,"txa",2),(0x98,"tya",2),(0xE8,"inx",2),(0xC8,"iny",2),(0xCA,"dex",2),(0x88,"dey",2),(0x18,"clc",2),(0x38,"sec",2),(0x78,"sei",2),(0x48,"pha",3),(0x68,"pla",4),(0x60,"rts",6),(0xEA,"nop",2),(0x9A,"txs",2),(0xBA,"tsx",2),(0x08,"php",3),(0x28,"plp",4)): T[c]=(m,"imp",cy,False)
T[0x20]=("jsr","abs",6,False); T[0x4C]=("jmp","abs",3,False)


class Machine:
    """A IIe with the program loaded at $2000 (as ProDOS loads a system
    file) and the joystick centered."""

    def __init__(s, program, paddle=128):
        s.main = bytearray([0xBB]) * 65536       # not an opcode
        s.aux = bytearray(65536)               # BRK: caught if code wasn't copied
        s.main[0x2000:0x2000 + len(program)] = program
        s.main[0xBF98] = 0xB3                               # MACHID: 128K IIe
        s.main[0xFE1F] = 0x60                               # IDROUTINE: not a IIgs
        s.main[0xFBC0] = 0xE0                               # enhanced IIe
        s.main[0xFB1E:0xFB21] = bytes([0xA0, paddle, 0x60]) # PREAD: ldy #paddle, rts
        s.rd = s.wr = s.st80 = s.page2 = 0
        s.a = s.x = s.y = 0
        s.sp = 0xFF
        s.c = s.z = s.n = s.v = 0
        s.cy = 0                # cycles so far
        s.key = 0               # KBD: set to key | $80 to press one
        s.key_down = 0          # 1 while any key is held
        s.paddle = paddle       # joystick X, 0..255 (255 = not plugged in)
        s.paddle_y = 128        # joystick Y
        s.button0 = s.button1 = 0
        s.strobe = -99999       # cycle the paddle timer was started
        s.files = {}            # ProDOS: name -> bytearray
        s.mli_calls = []        # (command, name or None), each MLI call
        s.write_protected = False
        s.open_files = {}       # reference number -> name
        s.taps = []             # cycles after that, for each read of paddle 0
        s.speaker = []          # cycle of each toggle
        s.flips = []            # (cycle, page shown) for each page switch

    def r(s, a):
        if 0xC000 <= a < 0xC100:
            return s.io(a, False)
        return (s.aux if s.rd and 0x200 <= a < 0xC000 else s.main)[a]

    def w(s, a, v):
        if 0xC000 <= a < 0xC100:
            s.io(a, True)
            return
        assert a < 0xC000, f"write to ROM {a:04x}"
        (s.aux if s.wr and 0x200 <= a < 0xC000 else s.main)[a] = v

    def io(s, a, write):
        if write and a in (0xC000, 0xC001):
            s.st80 = a & 1
        elif write and a in (0xC002, 0xC003):
            s.rd = a & 1
        elif write and a in (0xC004, 0xC005):
            s.wr = a & 1
        elif a == 0xC000:
            return s.key
        elif a == 0xC010:
            s.key &= 0x7F
            return s.key | s.key_down << 7
        elif a == 0xC019:
            return 0x80 if s.cy % FRAME < VISIBLE else 0
        elif a in (0xC054, 0xC055):
            s.page2 = a & 1
            assert not (s.st80 and s.page2), "HISCR with 80STORE on"
            s.flips.append((s.cy, s.page2))
        elif a == 0xC030:
            s.speaker.append(s.cy)
        elif a == 0xC061:
            return s.button0 << 7
        elif a == 0xC062:
            return s.button1 << 7
        elif a == 0xC064:
            s.taps.append(s.cy - s.strobe)
            return 0x80 if s.cy - s.strobe < s.paddle * 11 else 0
        elif a == 0xC065:
            return 0x80 if s.cy - s.strobe < s.paddle_y * 11 else 0
        elif a == 0xC070:
            s.strobe = s.cy
        return 0

    def nz(s, v):
        v &= 255
        s.n = v >> 7
        s.z = v == 0
        return v

    def push(s, v):
        s.main[0x100 + s.sp] = v
        s.sp = (s.sp - 1) & 255

    def pop(s):
        s.sp = (s.sp + 1) & 255
        return s.main[0x100 + s.sp]

    def mli(s):
        """A ProDOS MLI call (JSR $BF00, command, parameters): returns the
        address to carry on at."""
        lo = s.pop()
        ret = (s.pop() << 8 | lo) + 1
        cmd, par = s.main[ret], s.main[ret + 1] | s.main[ret + 2] << 8
        m = s.main
        word = lambda a: m[a] | m[a + 1] << 8
        def name(a):
            a = word(a)
            return bytes(m[a + 1:a + 1 + m[a]]).decode()
        err = 0
        if cmd == 0x65:
            raise BadOpcode("QUIT: opcode bb at bf00")
        elif cmd == 0xC0:                   # create
            n = name(par + 1)
            s.mli_calls.append(("create", n))
            if s.write_protected: err = 0x2B
            elif n in s.files: err = 0x47
            else: s.files[n] = bytearray()
        elif cmd == 0xC8:                   # open
            n = name(par + 1)
            s.mli_calls.append(("open", n))
            if n not in s.files: err = 0x46
            else:
                ref = 1 + len(s.open_files)
                s.open_files[ref] = n
                m[par + 5] = ref
        elif cmd in (0xCA, 0xCB):           # read, write
            n = s.open_files.get(m[par + 1])
            s.mli_calls.append(("read" if cmd == 0xCA else "write", n))
            buf, count = word(par + 2), word(par + 4)
            if n is None: err = 0x43
            elif cmd == 0xCA:
                data = s.files[n][:count]
                m[buf:buf + len(data)] = data
                m[par + 6], m[par + 7] = len(data) & 255, len(data) >> 8
                if not data: err = 0x4C
            elif s.write_protected: err = 0x2B
            else:
                s.files[n][:count] = m[buf:buf + count]
                m[par + 6], m[par + 7] = count & 255, count >> 8
        elif cmd == 0xD0:                   # set EOF
            n = s.open_files.get(m[par + 1])
            s.mli_calls.append(("eof", n))
            size = word(par + 2) | m[par + 4] << 16
            if n is None: err = 0x43
            elif s.write_protected: err = 0x2B
            else: s.files[n] = (s.files[n] + bytearray(size))[:size]
        elif cmd == 0xCC:                   # close
            n = s.open_files.pop(m[par + 1], None)
            s.mli_calls.append(("close", n))
            if n is None: err = 0x43
        else:
            raise BadOpcode(f"MLI call {cmd:02x} at bf00")
        s.a = s.nz(err)
        s.c = err != 0
        s.cy += 2000                        # (a guess: they're slow)
        return ret + 3

    def step(s,pc):
        if pc == 0xBF00 and not s.rd:
            return s.mli()
        o=s.r(pc)
        if o not in T: raise BadOpcode(f"opcode {o:02x} at {pc:04x}, reading {'aux' if s.rd else 'main'}")
        m,mode,cy,pen=T[o]; b1=s.r(pc+1) if mode not in("imp","acc") else 0; n=pc+2; ad=None
        if mode in("imp","acc"): n=pc+1
        elif mode=="imm": ad=pc+1
        elif mode=="zp": ad=b1
        elif mode=="zpx": ad=(b1+s.x)&255
        elif mode=="zpy": ad=(b1+s.y)&255
        elif mode in("abs","abx","aby"):
            base=b1|s.r(pc+2)<<8; n=pc+3; ad=(base+(0 if mode=="abs" else s.x if mode=="abx" else s.y))&0xFFFF
            if pen and (ad^base)&0xFF00: cy+=1
        elif mode=="izx": z=(b1+s.x)&255; ad=s.main[z]|s.main[(z+1)&255]<<8
        elif mode=="izy":
            base=s.main[b1]|s.main[(b1+1)&255]<<8; ad=(base+s.y)&0xFFFF
            if pen and (ad^base)&0xFF00: cy+=1
        if mode=="rel":
            t={"bpl":not s.n,"bmi":s.n,"bvc":not s.v,"bvs":s.v,"bcc":not s.c,"bcs":s.c,"bne":not s.z,"beq":s.z}[m]
            if t:
                d=n+(b1-256 if b1>127 else b1); cy+=1+((d^n)&0xFF00!=0); n=d
            s.cy+=cy; return n
        s.cy+=cy
        if m=="lda": s.a=s.nz(s.r(ad))
        elif m=="ldx": s.x=s.nz(s.r(ad))
        elif m=="ldy": s.y=s.nz(s.r(ad))
        elif m=="sta": s.w(ad,s.a)
        elif m=="stx": s.w(ad,s.x)
        elif m=="sty": s.w(ad,s.y)
        elif m=="ora": s.a=s.nz(s.a|s.r(ad))
        elif m=="and": s.a=s.nz(s.a&s.r(ad))
        elif m=="eor": s.a=s.nz(s.a^s.r(ad))
        elif m in("adc","sbc"):
            v=s.r(ad)^(255 if m=="sbc" else 0); t=s.a+v+int(s.c); s.v=((s.a^t)&(v^t)&128)!=0; s.c=t>255; s.a=s.nz(t)
        elif m in("cmp","cpx","cpy"):
            q={"cmp":s.a,"cpx":s.x,"cpy":s.y}[m]; v=s.r(ad); s.c=q>=v; s.nz(q-v)
        elif m=="bit": v=s.r(ad); s.n=v>>7; s.v=v>>6&1; s.z=(v&s.a)==0
        elif m in("asl","rol","lsr","ror","inc","dec"):
            v=s.a if mode=="acc" else s.r(ad); c=int(s.c)
            if m=="asl": s.c=v>>7; v=v<<1
            elif m=="rol": s.c=v>>7; v=v<<1|c
            elif m=="lsr": s.c=v&1; v>>=1
            elif m=="ror": s.c=v&1; v=v>>1|c<<7
            else: v+=1 if m=="inc" else -1
            v=s.nz(v)
            if mode=="acc": s.a=v
            else: s.w(ad,v)
        elif m=="tax": s.x=s.nz(s.a)
        elif m=="tay": s.y=s.nz(s.a)
        elif m=="txa": s.a=s.nz(s.x)
        elif m=="txs": s.sp=s.x
        elif m=="tsx": s.x=s.nz(s.sp)
        elif m=="tya": s.a=s.nz(s.y)
        elif m=="inx": s.x=s.nz(s.x+1)
        elif m=="iny": s.y=s.nz(s.y+1)
        elif m=="dex": s.x=s.nz(s.x-1)
        elif m=="dey": s.y=s.nz(s.y-1)
        elif m=="clc": s.c=0
        elif m=="sec": s.c=1
        elif m=="pha": s.push(s.a)
        elif m=="pla": s.a=s.nz(s.pop())
        elif m=="php": s.push(s.n<<7|s.v<<6|0x30|int(s.z)<<1|int(s.c))
        elif m=="plp": p=s.pop(); s.n=p>>7; s.v=p>>6&1; s.z=bool(p&2); s.c=bool(p&1)
        elif m=="jmp": n=ad
        elif m=="jsr": s.push((n-1)>>8); s.push((n-1)&255); n=ad
        elif m=="rts": n=(s.pop()|s.pop()<<8)+1
        return n

    def call(s, address):
        """JSR to address from main memory and return the cycles it took."""
        start = s.cy
        s.push(0xFE)            # return to $FF00
        s.push(0xFF)
        pc = address
        while pc != 0xFF00:
            pc = s.step(pc)
        return s.cy - start

    def word(s, a):
        return s.main[a] | s.main[a + 1] << 8

    def set_word(s, a, v):
        s.main[a] = v & 255
        s.main[a + 1] = v >> 8

    def pixels(s, page):
        """Set of (x, y) that are lit on DHGR page 1 or 2."""
        lit = set()
        for y in range(192):
            row = 0x2000 * page + (y & 7) * 0x400 + ((y >> 3) & 7) * 0x80 + (y >> 6) * 0x28
            for column in range(40):
                for bank, memory in enumerate((s.aux, s.main)):
                    v = memory[row + column]
                    if v & 0x7F:
                        x = column * 14 + bank * 7
                        lit.update((x + i, y) for i in range(7) if v >> i & 1)
        return lit

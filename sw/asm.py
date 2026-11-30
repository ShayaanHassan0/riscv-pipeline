#!/usr/bin/env python3
"""Minimal two-pass RV32I assembler (no toolchain needed).

Supports: all RV32I base instructions, common pseudo-instructions
(li, la, mv, not, neg, nop, j, jr, ret, call, beqz, bnez, bltz, bgez, blez,
bgtz, bgt, ble, bgtu, bleu, seqz, snez), labels, and the directives
.equ .word .half .byte .space .align .text .data .globl

Output: a flat memory image starting at address 0 (reset PC = 0) written as
one 32-bit hex word per line, as read by $readmemh.
"""
import re
import sys

REGS = {f"x{i}": i for i in range(32)}
for _i, _n in enumerate(
    "zero ra sp gp tp t0 t1 t2 s0 s1 a0 a1 a2 a3 a4 a5 a6 a7 "
    "s2 s3 s4 s5 s6 s7 s8 s9 s10 s11 t3 t4 t5 t6".split()
):
    REGS[_n] = _i
REGS["fp"] = 8

R_TYPE = {  # name: (funct7, funct3)
    "add": (0x00, 0), "sub": (0x20, 0), "sll": (0x00, 1), "slt": (0x00, 2),
    "sltu": (0x00, 3), "xor": (0x00, 4), "srl": (0x00, 5), "sra": (0x20, 5),
    "or": (0x00, 6), "and": (0x00, 7),
}
I_ALU = {"addi": 0, "slti": 2, "sltiu": 3, "xori": 4, "ori": 6, "andi": 7}
I_SHIFT = {"slli": (0x00, 1), "srli": (0x00, 5), "srai": (0x20, 5)}
LOADS = {"lb": 0, "lh": 1, "lw": 2, "lbu": 4, "lhu": 5}
STORES = {"sb": 0, "sh": 1, "sw": 2}
BRANCHES = {"beq": 0, "bne": 1, "blt": 4, "bge": 5, "bltu": 6, "bgeu": 7}

# branch pseudo-ops: name -> (real op, swap operands, use x0 as second operand)
BR_PSEUDO = {
    "beqz": ("beq", "rs_x0"), "bnez": ("bne", "rs_x0"),
    "bltz": ("blt", "rs_x0"), "bgez": ("bge", "rs_x0"),
    "blez": ("bge", "x0_rs"), "bgtz": ("blt", "x0_rs"),
    "bgt": ("blt", "swap"), "ble": ("bge", "swap"),
    "bgtu": ("bltu", "swap"), "bleu": ("bgeu", "swap"),
}


class AsmError(Exception):
    pass


def enc_r(f7, rs2, rs1, f3, rd, op):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_i(imm, rs1, f3, rd, op):
    return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_s(imm, rs2, rs1, f3, op):
    return ((((imm >> 5) & 0x7F) << 25) | (rs2 << 20) | (rs1 << 15) |
            (f3 << 12) | ((imm & 0x1F) << 7) | op)


def enc_b(imm, rs2, rs1, f3, op):
    imm &= 0x1FFF
    return ((((imm >> 12) & 1) << 31) | (((imm >> 5) & 0x3F) << 25) |
            (rs2 << 20) | (rs1 << 15) | (f3 << 12) |
            (((imm >> 1) & 0xF) << 8) | (((imm >> 11) & 1) << 7) | op)


def enc_u(imm, rd, op):
    return ((imm & 0xFFFFF) << 12) | (rd << 7) | op


def enc_j(imm, rd, op):
    imm &= 0x1FFFFF
    return ((((imm >> 20) & 1) << 31) | (((imm >> 1) & 0x3FF) << 21) |
            (((imm >> 11) & 1) << 20) | (((imm >> 12) & 0xFF) << 12) |
            (rd << 7) | op)


def reg(tok):
    t = tok.strip().lower()
    if t not in REGS:
        raise AsmError(f"unknown register '{tok}'")
    return REGS[t]


def atom(tok, env):
    tok = tok.strip()
    try:
        return int(tok, 0)
    except ValueError:
        pass
    if re.fullmatch(r"-?\d+", tok):
        return int(tok, 10)
    if tok in env:
        return env[tok]
    raise AsmError(f"undefined symbol or bad number '{tok}'")


def ev(expr, env):
    """Evaluate  a + b - 4 ... style expressions (numbers and symbols)."""
    toks = re.findall(r"[+-]|[^+\-\s]+", expr.strip())
    if not toks:
        raise AsmError("empty expression")
    total, sign = 0, 1
    for t in toks:
        if t == "+":
            continue
        if t == "-":
            sign = -sign
            continue
        total += sign * atom(t, env)
        sign = 1
    return total


def split_ops(s):
    return [o.strip() for o in s.split(",")] if s.strip() else []


def mem_operand(tok, env):
    m = re.fullmatch(r"(.*)\(\s*(\w+)\s*\)", tok.strip())
    if not m:
        raise AsmError(f"bad memory operand '{tok}'")
    off = ev(m.group(1), env) if m.group(1).strip() else 0
    return off, reg(m.group(2))


def hi_lo(value):
    """Split a 32-bit value into (hi20, signed lo12) so that (hi << 12) + lo == value."""
    value &= 0xFFFFFFFF
    lo = value & 0xFFF
    if lo >= 0x800:
        lo -= 0x1000
    hi = ((value - lo) >> 12) & 0xFFFFF
    return hi, lo


def check_range(v, lo, hi, what):
    if not (lo <= v <= hi):
        raise AsmError(f"{what} {v} out of range [{lo}, {hi}]")


class Assembler:
    def __init__(self):
        self.labels = {}
        self.consts = {}
        self.items = []   # (addr, size, kind, payload, lineno)
        self.pc = 0

    # ------------------------------------------------------------ pass 1
    def feed(self, text):
        for lineno, raw in enumerate(text.splitlines(), 1):
            try:
                self._line(raw, lineno)
            except AsmError as e:
                raise AsmError(f"line {lineno}: {e}\n    {raw.strip()}") from None

    def _line(self, raw, lineno):
        line = re.split(r"#|//", raw)[0].strip()
        while True:
            m = re.match(r"([A-Za-z_.$][\w.$]*)\s*:\s*(.*)$", line)
            if not m:
                break
            name = m.group(1)
            if name in self.labels:
                raise AsmError(f"duplicate label '{name}'")
            self.labels[name] = self.pc
            line = m.group(2).strip()
        if not line:
            return
        parts = line.split(None, 1)
        mnem = parts[0].lower()
        rest = parts[1] if len(parts) > 1 else ""
        ops = split_ops(rest)

        if mnem.startswith("."):
            self._directive(mnem, ops, rest, lineno)
            return

        size = 4
        if mnem == "li":
            if len(ops) != 2:
                raise AsmError("li needs 2 operands")
            v = ev(ops[1], {**self.consts})
            size = 4 if -2048 <= v <= 2047 else 8
        elif mnem == "la":
            size = 8
        self.items.append((self.pc, size, "insn", (mnem, ops), lineno))
        self.pc += size

    def _directive(self, d, ops, rest, lineno):
        env = {**self.labels, **self.consts}
        if d in (".text", ".data", ".globl", ".global", ".section"):
            return
        if d in (".equ", ".set"):
            self.consts[ops[0]] = ev(ops[1], env)
        elif d == ".word":
            self.items.append((self.pc, 4 * len(ops), "word", ops, lineno))
            self.pc += 4 * len(ops)
        elif d == ".half":
            self.items.append((self.pc, 2 * len(ops), "half", ops, lineno))
            self.pc += 2 * len(ops)
        elif d == ".byte":
            self.items.append((self.pc, len(ops), "byte", ops, lineno))
            self.pc += len(ops)
        elif d in (".space", ".zero"):
            n = ev(ops[0], env)
            self.items.append((self.pc, n, "space", n, lineno))
            self.pc += n
        elif d == ".align":
            a = 1 << ev(ops[0], env)
            pad = (-self.pc) % a
            self.items.append((self.pc, pad, "space", pad, lineno))
            self.pc += pad
        else:
            raise AsmError(f"unknown directive '{d}'")

    # ------------------------------------------------------------ pass 2
    def finish(self):
        env = {**self.consts, **self.labels}
        image = bytearray()
        for addr, size, kind, payload, lineno in self.items:
            assert len(image) == addr, "layout mismatch"
            try:
                if kind == "word":
                    for o in payload:
                        image += (ev(o, env) & 0xFFFFFFFF).to_bytes(4, "little")
                elif kind == "half":
                    for o in payload:
                        image += (ev(o, env) & 0xFFFF).to_bytes(2, "little")
                elif kind == "byte":
                    for o in payload:
                        image += (ev(o, env) & 0xFF).to_bytes(1, "little")
                elif kind == "space":
                    image += bytes(payload)
                else:
                    words = self._encode(payload[0], payload[1], addr, env)
                    assert len(words) * 4 == size, f"size mismatch for {payload}"
                    for w in words:
                        image += (w & 0xFFFFFFFF).to_bytes(4, "little")
            except AsmError as e:
                raise AsmError(f"line {lineno}: {e}") from None
        return bytes(image)

    def _encode(self, m, ops, addr, env):
        def need(n):
            if len(ops) != n:
                raise AsmError(f"'{m}' expects {n} operands, got {len(ops)}")

        # ---- pseudo-instructions
        if m == "nop":
            return [enc_i(0, 0, 0, 0, 0x13)]
        if m == "mv":
            need(2); return [enc_i(0, reg(ops[1]), 0, reg(ops[0]), 0x13)]
        if m == "not":
            need(2); return [enc_i(-1, reg(ops[1]), 4, reg(ops[0]), 0x13)]
        if m == "neg":
            need(2); return [enc_r(0x20, reg(ops[1]), 0, 0, reg(ops[0]), 0x33)]
        if m == "seqz":
            need(2); return [enc_i(1, reg(ops[1]), 3, reg(ops[0]), 0x13)]
        if m == "snez":
            need(2); return [enc_r(0, reg(ops[1]), 0, 3, reg(ops[0]), 0x33)]
        if m == "li":
            need(2)
            rd, v = reg(ops[0]), ev(ops[1], env)
            if -2048 <= v <= 2047:
                return [enc_i(v, 0, 0, rd, 0x13)]
            hi, lo = hi_lo(v)
            return [enc_u(hi, rd, 0x37), enc_i(lo, rd, 0, rd, 0x13)]
        if m == "la":
            need(2)
            rd, v = reg(ops[0]), ev(ops[1], env)
            hi, lo = hi_lo(v)
            return [enc_u(hi, rd, 0x37), enc_i(lo, rd, 0, rd, 0x13)]
        if m == "j":
            need(1); return [enc_j(self._off(ops[0], addr, env, 21), 0, 0x6F)]
        if m == "call":
            need(1); return [enc_j(self._off(ops[0], addr, env, 21), 1, 0x6F)]
        if m == "jr":
            need(1); return [enc_i(0, reg(ops[0]), 0, 0, 0x67)]
        if m == "ret":
            need(0); return [enc_i(0, 1, 0, 0, 0x67)]
        if m in BR_PSEUDO:
            real, form = BR_PSEUDO[m]
            if form == "swap":
                need(3); a, b, t = reg(ops[1]), reg(ops[0]), ops[2]
            elif form == "rs_x0":
                need(2); a, b, t = reg(ops[0]), 0, ops[1]
            else:
                need(2); a, b, t = 0, reg(ops[0]), ops[1]
            return [enc_b(self._off(t, addr, env, 13), b, a, BRANCHES[real], 0x63)]

        # ---- real instructions
        if m in R_TYPE:
            need(3); f7, f3 = R_TYPE[m]
            return [enc_r(f7, reg(ops[2]), reg(ops[1]), f3, reg(ops[0]), 0x33)]
        if m in I_ALU:
            need(3); v = ev(ops[2], env); check_range(v, -2048, 2047, "immediate")
            return [enc_i(v, reg(ops[1]), I_ALU[m], reg(ops[0]), 0x13)]
        if m in I_SHIFT:
            need(3); f7, f3 = I_SHIFT[m]; v = ev(ops[2], env)
            check_range(v, 0, 31, "shift amount")
            return [enc_i((f7 << 5) | v, reg(ops[1]), f3, reg(ops[0]), 0x13)]
        if m in LOADS:
            need(2); off, rs1 = mem_operand(ops[1], env)
            check_range(off, -2048, 2047, "offset")
            return [enc_i(off, rs1, LOADS[m], reg(ops[0]), 0x03)]
        if m in STORES:
            need(2); off, rs1 = mem_operand(ops[1], env)
            check_range(off, -2048, 2047, "offset")
            return [enc_s(off, reg(ops[0]), rs1, STORES[m], 0x23)]
        if m in BRANCHES:
            need(3)
            return [enc_b(self._off(ops[2], addr, env, 13), reg(ops[1]),
                          reg(ops[0]), BRANCHES[m], 0x63)]
        if m == "lui":
            need(2); return [enc_u(ev(ops[1], env), reg(ops[0]), 0x37)]
        if m == "auipc":
            need(2); return [enc_u(ev(ops[1], env), reg(ops[0]), 0x17)]
        if m == "jal":
            if len(ops) == 1:
                return [enc_j(self._off(ops[0], addr, env, 21), 1, 0x6F)]
            need(2)
            return [enc_j(self._off(ops[1], addr, env, 21), reg(ops[0]), 0x6F)]
        if m == "jalr":
            if len(ops) == 1:
                return [enc_i(0, reg(ops[0]), 0, 1, 0x67)]
            if len(ops) == 2:
                off, rs1 = mem_operand(ops[1], env)
                return [enc_i(off, rs1, 0, reg(ops[0]), 0x67)]
            need(3)
            return [enc_i(ev(ops[2], env), reg(ops[1]), 0, reg(ops[0]), 0x67)]
        if m == "ecall":
            return [0x00000073]
        if m == "ebreak":
            return [0x00100073]
        if m == "fence":
            return [0x0000000F]
        raise AsmError(f"unknown instruction '{m}'")

    @staticmethod
    def _off(target, addr, env, bits):
        off = ev(target, env) - addr
        if off % 2:
            raise AsmError("misaligned branch/jump target")
        half = 1 << (bits - 1)
        check_range(off, -half, half - 2, "branch/jump offset")
        return off


def assemble(text):
    a = Assembler()
    a.feed(text)
    return a.finish()


def to_hex_words(image):
    image = image + bytes((-len(image)) % 4)
    return [int.from_bytes(image[i:i + 4], "little") for i in range(0, len(image), 4)]


def main(argv):
    if len(argv) != 3:
        print("usage: asm.py prog.s out.hex", file=sys.stderr)
        return 2
    with open(argv[1]) as f:
        image = assemble(f.read())
    with open(argv[2], "w") as f:
        for w in to_hex_words(image):
            f.write(f"{w:08x}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

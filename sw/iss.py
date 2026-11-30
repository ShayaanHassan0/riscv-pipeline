#!/usr/bin/env python3
"""Golden-reference RV32I instruction-set simulator.

Runs a flat memory image from PC=0 until ECALL/EBREAK and produces the
expected final register file and retired-instruction count that the RTL
testbench compares against.
"""
import sys

MEM_BYTES = 16384 * 4      # must match MEM_WORDS in the RTL
M32 = 0xFFFFFFFF


def sext(v, bits):
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >> (bits - 1) else v


class ISSError(Exception):
    pass


class ISS:
    def __init__(self, image, mem_bytes=MEM_BYTES):
        if len(image) > mem_bytes:
            raise ISSError("program larger than memory")
        self.mem = bytearray(mem_bytes)
        self.mem[:len(image)] = image
        self.x = [0] * 32
        self.pc = 0
        self.instret = 0
        self.halted = False
        # characterisation counters
        self.n_branch = self.n_taken = self.n_jal = self.n_jalr = 0
        self.n_load = self.n_store = 0

    # ---- memory
    def _chk(self, addr, size):
        if addr % size:
            raise ISSError(f"misaligned {size}-byte access at {addr:#x} (pc={self.pc:#x})")
        if not 0 <= addr <= len(self.mem) - size:
            raise ISSError(f"access out of range at {addr:#x} (pc={self.pc:#x})")

    def load(self, addr, size):
        addr &= M32
        self._chk(addr, size)
        return int.from_bytes(self.mem[addr:addr + size], "little")

    def store(self, addr, size, val):
        addr &= M32
        self._chk(addr, size)
        self.mem[addr:addr + size] = (val & ((1 << (8 * size)) - 1)).to_bytes(size, "little")

    # ---- execute one instruction
    def step(self):
        pc = self.pc
        ins = self.load(pc, 4)
        op = ins & 0x7F
        rd = (ins >> 7) & 31
        f3 = (ins >> 12) & 7
        rs1 = (ins >> 15) & 31
        rs2 = (ins >> 20) & 31
        f7 = ins >> 25
        a, b = self.x[rs1], self.x[rs2]
        sa, sb = sext(a, 32), sext(b, 32)
        npc = (pc + 4) & M32
        wr = None

        if op == 0x37:                                   # LUI
            wr = ins & 0xFFFFF000
        elif op == 0x17:                                 # AUIPC
            wr = (pc + (ins & 0xFFFFF000)) & M32
        elif op == 0x6F:                                 # JAL
            imm = sext(((ins >> 31) << 20) | (((ins >> 12) & 0xFF) << 12) |
                       (((ins >> 20) & 1) << 11) | (((ins >> 21) & 0x3FF) << 1), 21)
            wr, npc = (pc + 4) & M32, (pc + imm) & M32
            self.n_jal += 1
        elif op == 0x67:                                 # JALR
            imm = sext(ins >> 20, 12)
            wr, npc = (pc + 4) & M32, ((a + imm) & M32) & ~1
            self.n_jalr += 1
        elif op == 0x63:                                 # BRANCH
            imm = sext(((ins >> 31) << 12) | (((ins >> 7) & 1) << 11) |
                       (((ins >> 25) & 0x3F) << 5) | (((ins >> 8) & 0xF) << 1), 13)
            t = {0: a == b, 1: a != b, 4: sa < sb, 5: sa >= sb, 6: a < b, 7: a >= b}.get(f3)
            if t is None:
                raise ISSError(f"bad branch funct3 at {pc:#x}")
            self.n_branch += 1
            if t:
                self.n_taken += 1
                npc = (pc + imm) & M32
        elif op == 0x03:                                 # LOAD
            addr = (a + sext(ins >> 20, 12)) & M32
            self.n_load += 1
            if f3 == 0:   wr = sext(self.load(addr, 1), 8) & M32
            elif f3 == 1: wr = sext(self.load(addr, 2), 16) & M32
            elif f3 == 2: wr = self.load(addr, 4)
            elif f3 == 4: wr = self.load(addr, 1)
            elif f3 == 5: wr = self.load(addr, 2)
            else: raise ISSError(f"bad load funct3 at {pc:#x}")
        elif op == 0x23:                                 # STORE
            addr = (a + sext(((ins >> 25) << 5) | ((ins >> 7) & 31), 12)) & M32
            self.n_store += 1
            if f3 not in (0, 1, 2):
                raise ISSError(f"bad store funct3 at {pc:#x}")
            self.store(addr, 1 << f3, b)
        elif op == 0x13:                                 # OP-IMM
            imm = sext(ins >> 20, 12)
            sh = (ins >> 20) & 31
            if f3 == 0:   wr = (a + imm) & M32
            elif f3 == 2: wr = int(sa < imm)
            elif f3 == 3: wr = int(a < (imm & M32))
            elif f3 == 4: wr = (a ^ imm) & M32
            elif f3 == 6: wr = (a | imm) & M32
            elif f3 == 7: wr = (a & imm) & M32
            elif f3 == 1: wr = (a << sh) & M32
            elif f3 == 5: wr = ((sa >> sh) & M32) if (ins >> 30) & 1 else (a >> sh)
        elif op == 0x33:                                 # OP
            sh = b & 31
            if f3 == 0:   wr = (a - b) & M32 if f7 == 0x20 else (a + b) & M32
            elif f3 == 1: wr = (a << sh) & M32
            elif f3 == 2: wr = int(sa < sb)
            elif f3 == 3: wr = int(a < b)
            elif f3 == 4: wr = a ^ b
            elif f3 == 5: wr = ((sa >> sh) & M32) if f7 == 0x20 else (a >> sh)
            elif f3 == 6: wr = a | b
            elif f3 == 7: wr = a & b
        elif op == 0x73:                                 # ECALL / EBREAK
            self.halted = True
        elif op == 0x0F:                                 # FENCE
            pass
        else:
            raise ISSError(f"illegal instruction {ins:#010x} at pc={pc:#x}")

        if wr is not None and rd != 0:
            self.x[rd] = wr & M32
        self.pc = npc
        self.instret += 1

    def run(self, max_steps=20_000_000):
        while not self.halted:
            if self.instret >= max_steps:
                raise ISSError("max steps exceeded (infinite loop?)")
            self.step()
        return self


def image_from_hex(path):
    words = [int(l.strip(), 16) for l in open(path) if l.strip()]
    return b"".join(w.to_bytes(4, "little") for w in words)


def write_expect(iss, path):
    with open(path, "w") as f:
        for r in iss.x:
            f.write(f"{r:08x}\n")
        f.write(f"{iss.instret:08x}\n")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("usage: iss.py prog.hex [out.exp]", file=sys.stderr)
        sys.exit(2)
    m = ISS(image_from_hex(sys.argv[1])).run()
    if len(sys.argv) > 2:
        write_expect(m, sys.argv[2])
    print(f"instret={m.instret}")
    for i in range(0, 32, 4):
        print("  ".join(f"x{j:<2}={m.x[j]:08x}" for j in range(i, i + 4)))

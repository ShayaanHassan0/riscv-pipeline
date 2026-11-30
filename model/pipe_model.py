#!/usr/bin/env python3
"""Cycle-level model of the RTL in ../rtl (a line-by-line transcription).

Purpose
  * Executable specification: lets the pipeline / cache / predictor logic be
    checked against the ISS and explored (cache size, memory latency, predictor
    on/off) without an HDL simulator.
  * Mutation testing: `bug=` switches re-introduce classic pipeline bugs so you
    can confirm the test-suite actually catches them.

It is NOT a substitute for the RTL simulation: numbers you quote should come
from the RTL testbench. Treat this as the reference the RTL should agree with
cycle-for-cycle (the STATS line printed by the testbench should match).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "sw"))
from asm import assemble          # noqa: E402
from iss import ISS               # noqa: E402

M32 = 0xFFFFFFFF
ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU, ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR, ALU_AND = range(10)


def s32(v):
    v &= M32
    return v - (1 << 32) if v >> 31 else v


def bits(x, hi, lo):
    return (x >> lo) & ((1 << (hi - lo + 1)) - 1)


def cat(*parts):
    """Verilog concatenation: parts are (value, width), MSB first."""
    out = 0
    for v, w in parts:
        out = (out << w) | (v & ((1 << w) - 1))
    return out


def rep(bit, n):
    return (1 << n) - 1 if bit else 0


# ----------------------------------------------------------------------------
# decoder.sv, transcribed with the same concatenations as the RTL
# ----------------------------------------------------------------------------
def alu_dec(f3, b5, is_reg):
    if f3 == 0: return ALU_SUB if (is_reg and b5) else ALU_ADD
    if f3 == 1: return ALU_SLL
    if f3 == 2: return ALU_SLT
    if f3 == 3: return ALU_SLTU
    if f3 == 4: return ALU_XOR
    if f3 == 5: return ALU_SRA if b5 else ALU_SRL
    if f3 == 6: return ALU_OR
    return ALU_AND


def decode(ins):
    opcode = bits(ins, 6, 0)
    s = bits(ins, 31, 31)
    imm_i = cat((rep(s, 20), 20), (bits(ins, 31, 20), 12))
    imm_s = cat((rep(s, 20), 20), (bits(ins, 31, 25), 7), (bits(ins, 11, 7), 5))
    imm_b = cat((rep(s, 19), 19), (s, 1), (bits(ins, 7, 7), 1), (bits(ins, 30, 25), 6),
                (bits(ins, 11, 8), 4), (0, 1))
    imm_u = cat((bits(ins, 31, 12), 20), (0, 12))
    imm_j = cat((rep(s, 11), 11), (s, 1), (bits(ins, 19, 12), 8), (bits(ins, 20, 20), 1),
                (bits(ins, 30, 21), 10), (0, 1))
    d = dict(rs1=bits(ins, 19, 15), rs2=bits(ins, 24, 20), rd=bits(ins, 11, 7),
             funct3=bits(ins, 14, 12), imm=0, reg_write=0, mem_read=0, mem_write=0,
             alu_a_pc=0, alu_a_zero=0, alu_b_imm=0, alu_op=ALU_ADD, is_branch=0,
             is_jal=0, is_jalr=0, is_ecall=0, uses_rs1=0, uses_rs2=0)
    f3, b5 = d["funct3"], bits(ins, 30, 30)
    if opcode == 0b0110111:
        d.update(imm=imm_u, reg_write=1, alu_a_zero=1, alu_b_imm=1)
    elif opcode == 0b0010111:
        d.update(imm=imm_u, reg_write=1, alu_a_pc=1, alu_b_imm=1)
    elif opcode == 0b1101111:
        d.update(imm=imm_j, reg_write=1, is_jal=1)
    elif opcode == 0b1100111:
        d.update(imm=imm_i, reg_write=1, is_jalr=1, alu_b_imm=1, uses_rs1=1)
    elif opcode == 0b1100011:
        d.update(imm=imm_b, is_branch=1, uses_rs1=1, uses_rs2=1)
    elif opcode == 0b0000011:
        d.update(imm=imm_i, reg_write=1, mem_read=1, alu_b_imm=1, uses_rs1=1)
    elif opcode == 0b0100011:
        d.update(imm=imm_s, mem_write=1, alu_b_imm=1, uses_rs1=1, uses_rs2=1)
    elif opcode == 0b0010011:
        d.update(imm=imm_i, reg_write=1, alu_b_imm=1, uses_rs1=1, alu_op=alu_dec(f3, b5, 0))
    elif opcode == 0b0110011:
        d.update(reg_write=1, uses_rs1=1, uses_rs2=1, alu_op=alu_dec(f3, b5, 1))
    elif opcode == 0b1110011:
        if ins in (0x00000073, 0x00100073):
            d["is_ecall"] = 1
    return d


def alu(a, b, op):
    sh = b & 31
    if op == ALU_ADD:  return (a + b) & M32
    if op == ALU_SUB:  return (a - b) & M32
    if op == ALU_SLL:  return (a << sh) & M32
    if op == ALU_SLT:  return int(s32(a) < s32(b))
    if op == ALU_SLTU: return int(a < b)
    if op == ALU_XOR:  return a ^ b
    if op == ALU_SRL:  return a >> sh
    if op == ALU_SRA:  return (s32(a) >> sh) & M32
    if op == ALU_OR:   return a | b
    if op == ALU_AND:  return a & b
    return 0


# ----------------------------------------------------------------------------
class Model:
    def __init__(self, image, mem_latency=8, mem_words=16384, ic_lines=64, dc_lines=64,
                 bp_mode=1, btb_bits=6, ghr_bits=8, bug=None):
        self.bug = bug or set()
        self.L = mem_latency
        self.AW = (mem_words - 1).bit_length()
        self.mem = [0] * mem_words
        for i in range(0, len(image), 4):
            self.mem[i // 4] = int.from_bytes(image[i:i + 4].ljust(4, b"\0"), "little")

        # ---- main memory
        self.mm = dict(owner=0, lat_addr=0, lat_we=0, lat_wdata=[0] * 4, cnt=0)
        # ---- I-cache
        self.ic_lines = ic_lines
        self.ic_idxw = (ic_lines - 1).bit_length()
        self.ic = dict(state=0, miss_addr=0, acc=0, miss=0)
        self.ic_data = [[0] * 4 for _ in range(ic_lines)]
        self.ic_tag = [0] * ic_lines
        self.ic_valid = [0] * ic_lines
        # ---- D-cache
        self.dc_lines = dc_lines
        self.dc_idxw = (dc_lines - 1).bit_length()
        self.dc = dict(state=0, miss_addr=0, acc=0, miss=0, wb=0)
        self.dc_data = [[0] * 4 for _ in range(dc_lines)]
        self.dc_tag = [0] * dc_lines
        self.dc_valid = [0] * dc_lines
        self.dc_dirty = [0] * dc_lines
        # ---- predictor
        self.bp_mode, self.btb_bits, self.ghr_bits = bp_mode, btb_bits, ghr_bits
        self.btb_valid = [0] * (1 << btb_bits)
        self.btb_uncond = [0] * (1 << btb_bits)
        self.btb_tag = [0] * (1 << btb_bits)
        self.btb_target = [0] * (1 << btb_bits)
        self.pht = [1] * (1 << ghr_bits)
        self.ghr = 0
        # ---- core
        self.regs = [0] * 32
        z = dict(pc=0, halt_seen=0,
                 ifid_valid=0, ifid_pc=0, ifid_instr=0x13, ifid_pred_npc=0, ifid_pred_idx=0,
                 idex_valid=0, idex_pc=0, idex_rs1_val=0, idex_rs2_val=0, idex_imm=0,
                 idex_pred_npc=0, idex_rs1=0, idex_rs2=0, idex_rd=0, idex_reg_write=0,
                 idex_mem_read=0, idex_mem_write=0, idex_alu_a_pc=0, idex_alu_a_zero=0,
                 idex_alu_b_imm=0, idex_alu_op=0, idex_is_branch=0, idex_is_jal=0,
                 idex_is_jalr=0, idex_is_ecall=0, idex_funct3=0, idex_pred_idx=0,
                 exmem_valid=0, exmem_result=0, exmem_store_data=0, exmem_rd=0,
                 exmem_reg_write=0, exmem_mem_read=0, exmem_mem_write=0, exmem_is_ecall=0,
                 exmem_funct3=0,
                 memwb_valid=0, memwb_data=0, memwb_rd=0, memwb_reg_write=0, memwb_is_ecall=0,
                 cycles=0, instret=0, ctrl=0, mispred=0, loaduse=0, ifstall=0, dstall=0)
        self.r = z
        self.trace = []

    # ------------------------------------------------------------------ predictor
    def bp_lookup(self, pc):
        bi = bits(pc, self.btb_bits + 1, 2)
        tag = pc >> (self.btb_bits + 2)
        hit = self.btb_valid[bi] and self.btb_tag[bi] == tag
        idx = bits(pc, self.ghr_bits + 1, 2) ^ self.ghr
        taken = self.bp_mode != 0 and hit and (self.btb_uncond[bi] or (self.pht[idx] >> 1))
        return (self.btb_target[bi] if taken else (pc + 4) & M32), idx

    def bp_update(self, pc, is_cond, taken, target, idx):
        if is_cond:
            if taken:
                if self.pht[idx] != 3: self.pht[idx] += 1
            else:
                if self.pht[idx] != 0: self.pht[idx] -= 1
            self.ghr = ((self.ghr << 1) | int(taken)) & ((1 << self.ghr_bits) - 1)
        if taken:
            bi = bits(pc, self.btb_bits + 1, 2)
            self.btb_valid[bi] = 1
            self.btb_uncond[bi] = int(not is_cond)
            self.btb_tag[bi] = pc >> (self.btb_bits + 2)
            self.btb_target[bi] = target

    # ------------------------------------------------------------------ one clock cycle
    def step(self):
        r = self.r
        N = dict(r)                       # next-state of the core registers
        bug = self.bug

        # ===== main memory (comb)
        mm = self.mm
        busy = mm["owner"] != 0
        fin = busy and mm["cnt"] == 0
        widx = ((bits(mm["lat_addr"], self.AW + 1, 4)) << 2)
        rline = [self.mem[widx + k] for k in range(4)]
        i_done = fin and mm["owner"] == 1
        d_done = fin and mm["owner"] == 2

        # ===== I-cache (comb)
        ic = self.ic
        pc = r["pc"]
        ic_idx = bits(pc, self.ic_idxw + 3, 4)
        ic_tag = pc >> (self.ic_idxw + 4)
        ic_hit = bool(self.ic_valid[ic_idx]) and self.ic_tag[ic_idx] == ic_tag
        if_ready = ic["state"] == 0 and ic_hit
        if_rdata = self.ic_data[ic_idx][bits(pc, 3, 2)]
        i_req = ic["state"] == 1
        i_addr = ic["miss_addr"] & ~0xF & M32

        # ===== predictor lookup (IF)
        pred_npc, pred_idx = self.bp_lookup(pc)

        # ===== ID: decode + register read (with WB bypass)
        d = decode(r["ifid_instr"])
        rf_we = r["memwb_reg_write"] and r["memwb_valid"]

        def rf_read(ra):
            if ra == 0: return 0
            if rf_we and r["memwb_rd"] == ra: return r["memwb_data"]
            return self.regs[ra]
        rf1, rf2 = rf_read(d["rs1"]), rf_read(d["rs2"])

        # ===== hazard unit
        load_use = bool(r["ifid_valid"] and r["idex_mem_read"] and r["idex_rd"] != 0 and
                        ((d["uses_rs1"] and r["idex_rd"] == d["rs1"]) or
                         (d["uses_rs2"] and r["idex_rd"] == d["rs2"])))
        if "no_load_use" in bug:
            load_use = False

        def fwd_sel(src):
            if r["exmem_reg_write"] and r["exmem_rd"] != 0 and r["exmem_rd"] == src: return 1
            if r["memwb_reg_write"] and r["memwb_rd"] != 0 and r["memwb_rd"] == src: return 2
            return 0
        fwd_a, fwd_b = fwd_sel(r["idex_rs1"]), fwd_sel(r["idex_rs2"])
        if "no_wb_fwd" in bug:
            fwd_a = fwd_a if fwd_a != 2 else 0
            fwd_b = fwd_b if fwd_b != 2 else 0

        # ===== EX
        fwd_rs1 = r["exmem_result"] if fwd_a == 1 else r["memwb_data"] if fwd_a == 2 else r["idex_rs1_val"]
        fwd_rs2 = r["exmem_result"] if fwd_b == 1 else r["memwb_data"] if fwd_b == 2 else r["idex_rs2_val"]
        a = 0 if r["idex_alu_a_zero"] else r["idex_pc"] if r["idex_alu_a_pc"] else fwd_rs1
        b = r["idex_imm"] if r["idex_alu_b_imm"] else fwd_rs2
        alu_result = alu(a, b, r["idex_alu_op"])
        f3 = r["idex_funct3"]
        eq, lt, ltu = fwd_rs1 == fwd_rs2, s32(fwd_rs1) < s32(fwd_rs2), fwd_rs1 < fwd_rs2
        br_taken = {0: eq, 1: not eq, 4: lt, 5: not lt, 6: ltu, 7: not ltu}.get(f3, False)
        pc4 = (r["idex_pc"] + 4) & M32
        pc_imm = (r["idex_pc"] + r["idex_imm"]) & M32
        actual_npc, actual_taken = pc4, False
        if r["idex_is_jalr"]:
            actual_npc, actual_taken = alu_result & ~1 & M32, True
        elif r["idex_is_jal"]:
            actual_npc, actual_taken = pc_imm, True
        elif r["idex_is_branch"] and br_taken:
            actual_npc, actual_taken = pc_imm, True
        ex_result = pc4 if (r["idex_is_jal"] or r["idex_is_jalr"]) else alu_result
        mispredict = bool(r["idex_valid"]) and actual_npc != r["idex_pred_npc"]

        # ===== MEM: D-cache comb
        dm_req = bool(r["exmem_valid"] and (r["exmem_mem_read"] or r["exmem_mem_write"]))
        dm_we = bool(r["exmem_mem_write"])
        dm_addr = r["exmem_result"]
        sd, f3m = r["exmem_store_data"], r["exmem_funct3"]
        if (f3m & 3) == 0:
            wstrb, wdata = 1 << (dm_addr & 3), (sd & 0xFF) * 0x01010101
        elif (f3m & 3) == 1:
            wstrb, wdata = (0b1100 if (dm_addr >> 1) & 1 else 0b0011), (sd & 0xFFFF) * 0x10001
        else:
            wstrb, wdata = 0b1111, sd

        dc = self.dc
        dc_idx = bits(dm_addr, self.dc_idxw + 3, 4)
        dc_tag = dm_addr >> (self.dc_idxw + 4)
        dc_word = bits(dm_addr, 3, 2)
        dc_hit = bool(self.dc_valid[dc_idx]) and self.dc_tag[dc_idx] == dc_tag
        dm_ready = dm_req and dc["state"] == 0 and dc_hit
        dm_rdata = self.dc_data[dc_idx][dc_word]
        new_line = list(self.dc_data[dc_idx])
        w = new_line[dc_word]
        for bb in range(4):
            if (wstrb >> bb) & 1:
                w = (w & ~(0xFF << (8 * bb))) | (((wdata >> (8 * bb)) & 0xFF) << (8 * bb))
        new_line[dc_word] = w & M32
        miss_idx = bits(dc["miss_addr"], self.dc_idxw + 3, 4)
        d_req = dc["state"] != 0
        d_we = dc["state"] == 1
        d_addr = ((self.dc_tag[miss_idx] << (self.dc_idxw + 4)) | (miss_idx << 4)) if dc["state"] == 1 \
            else dc["miss_addr"] & ~0xF & M32
        d_wdata = list(self.dc_data[miss_idx])

        shifted = dm_rdata >> (8 * (dm_addr & 3))
        if f3m == 0:   ld = (shifted & 0xFF) | (0xFFFFFF00 if (shifted >> 7) & 1 else 0)
        elif f3m == 1: ld = (shifted & 0xFFFF) | (0xFFFF0000 if (shifted >> 15) & 1 else 0)
        elif f3m == 4: ld = shifted & 0xFF
        elif f3m == 5: ld = shifted & 0xFFFF
        else:          ld = shifted & M32
        mem_value = ld if r["exmem_mem_read"] else r["exmem_result"]

        # ===== pipeline control
        dstall = dm_req and not dm_ready
        ex_fire = bool(r["idex_valid"]) and not dstall
        redirect = ex_fire and mispredict
        ecall_flush = ex_fire and bool(r["idex_is_ecall"])
        flush = redirect or ecall_flush
        front_stop = bool(r["halt_seen"]) or ecall_flush or load_use
        if_fire = if_ready and not dstall and not flush and not load_use and not r["halt_seen"]
        halt = bool(r["memwb_valid"] and r["memwb_is_ecall"])
        bp_upd_valid = ex_fire and bool(r["idex_is_branch"] or r["idex_is_jal"] or r["idex_is_jalr"])

        # ================= sequential updates =================
        # --- regfile write (uses OLD memwb values)
        if rf_we and r["memwb_rd"] != 0:
            self.regs[r["memwb_rd"]] = r["memwb_data"]

        # --- counters
        N["cycles"] += 1
        if r["memwb_valid"]: N["instret"] += 1
        if bp_upd_valid: N["ctrl"] += 1
        if redirect: N["mispred"] += 1
        if load_use and not dstall: N["loaduse"] += 1
        if not if_ready: N["ifstall"] += 1
        if dstall: N["dstall"] += 1

        if dstall:
            if "no_capture" not in bug:
                N["idex_rs1_val"], N["idex_rs2_val"] = fwd_rs1, fwd_rs2
            N["memwb_valid"] = N["memwb_reg_write"] = N["memwb_is_ecall"] = 0
        else:
            N["memwb_valid"] = r["exmem_valid"]
            N["memwb_reg_write"] = r["exmem_reg_write"]
            N["memwb_rd"] = r["exmem_rd"]
            N["memwb_data"] = mem_value
            N["memwb_is_ecall"] = r["exmem_is_ecall"]

            N["exmem_valid"] = r["idex_valid"]
            N["exmem_result"] = ex_result
            N["exmem_store_data"] = fwd_rs2
            N["exmem_rd"] = r["idex_rd"]
            N["exmem_reg_write"] = r["idex_reg_write"]
            N["exmem_mem_read"] = r["idex_mem_read"]
            N["exmem_mem_write"] = r["idex_mem_write"]
            N["exmem_funct3"] = r["idex_funct3"]
            N["exmem_is_ecall"] = r["idex_is_ecall"]

            if flush or load_use or not r["ifid_valid"]:
                for k in ("valid", "reg_write", "mem_read", "mem_write", "is_branch",
                          "is_jal", "is_jalr", "is_ecall"):
                    N["idex_" + k] = 0
            else:
                N.update(idex_valid=1, idex_pc=r["ifid_pc"], idex_rs1_val=rf1, idex_rs2_val=rf2,
                         idex_imm=d["imm"], idex_pred_npc=r["ifid_pred_npc"],
                         idex_pred_idx=r["ifid_pred_idx"], idex_rs1=d["rs1"], idex_rs2=d["rs2"],
                         idex_rd=d["rd"], idex_reg_write=d["reg_write"], idex_mem_read=d["mem_read"],
                         idex_mem_write=d["mem_write"], idex_alu_a_pc=d["alu_a_pc"],
                         idex_alu_a_zero=d["alu_a_zero"], idex_alu_b_imm=d["alu_b_imm"],
                         idex_alu_op=d["alu_op"], idex_is_branch=d["is_branch"],
                         idex_is_jal=d["is_jal"], idex_is_jalr=d["is_jalr"],
                         idex_is_ecall=d["is_ecall"], idex_funct3=d["funct3"])

            if flush or r["halt_seen"]:
                N["ifid_valid"] = 0
            elif load_use:
                pass
            elif if_ready:
                N.update(ifid_valid=1, ifid_pc=pc, ifid_instr=if_rdata,
                         ifid_pred_npc=pred_npc, ifid_pred_idx=pred_idx)
            else:
                N["ifid_valid"] = 0

            if redirect:
                N["pc"] = actual_npc
            elif not front_stop and if_ready:
                N["pc"] = pred_npc
            if ecall_flush:
                N["halt_seen"] = 1

        # --- predictor update (uses pre-update state for the lookup above)
        if bp_upd_valid:
            self.trace.append((r["cycles"], r["idex_pc"], r["idex_pred_npc"], actual_npc,
                               int(redirect), r["idex_pred_idx"]))
            self.bp_update(r["idex_pc"], bool(r["idex_is_branch"]), actual_taken, actual_npc,
                           r["idex_pred_idx"])

        # --- I-cache sequential
        if if_fire: ic["acc"] += 1
        if ic["state"] == 0:
            if not ic_hit:
                ic["state"], ic["miss_addr"] = 1, pc
                ic["miss"] += 1
        else:
            if i_done:
                mi = bits(ic["miss_addr"], self.ic_idxw + 3, 4)
                self.ic_data[mi] = list(rline)
                self.ic_tag[mi] = ic["miss_addr"] >> (self.ic_idxw + 4)
                self.ic_valid[mi] = 1
                ic["state"] = 0

        # --- D-cache sequential
        if dc["state"] == 0:
            if dm_req:
                if dc_hit:
                    dc["acc"] += 1
                    if dm_we:
                        self.dc_data[dc_idx] = new_line
                        self.dc_dirty[dc_idx] = 1
                else:
                    dc["miss_addr"] = dm_addr
                    dc["miss"] += 1
                    dc["state"] = 1 if (self.dc_valid[dc_idx] and self.dc_dirty[dc_idx]) else 2
        elif dc["state"] == 1:
            if d_done:
                dc["wb"] += 1
                dc["state"] = 2
        else:
            if d_done:
                self.dc_data[miss_idx] = list(rline)
                self.dc_tag[miss_idx] = dc["miss_addr"] >> (self.dc_idxw + 4)
                self.dc_valid[miss_idx] = 1
                self.dc_dirty[miss_idx] = 0
                dc["state"] = 0

        # --- main memory sequential
        if not busy:
            if d_req:
                mm.update(owner=2, lat_addr=d_addr, lat_we=int(d_we), lat_wdata=d_wdata, cnt=self.L - 1)
            elif i_req:
                mm.update(owner=1, lat_addr=i_addr, lat_we=0, cnt=self.L - 1)
        else:
            if mm["cnt"] != 0:
                mm["cnt"] -= 1
            else:
                if mm["lat_we"]:
                    for k in range(4):
                        self.mem[widx + k] = mm["lat_wdata"][k]
                mm["owner"] = 0

        self.r = N
        return halt

    def run(self, max_cycles=5_000_000):
        while self.r["cycles"] < max_cycles:
            if self.step():
                return True
        return False

    def stats(self):
        r = self.r
        return dict(cycles=r["cycles"], instret=r["instret"], ctrl=r["ctrl"], mispred=r["mispred"],
                    loaduse=r["loaduse"], ifstall=r["ifstall"], dstall=r["dstall"],
                    ic_acc=self.ic["acc"], ic_miss=self.ic["miss"], dc_acc=self.dc["acc"],
                    dc_miss=self.dc["miss"], dc_wb=self.dc["wb"])


# ----------------------------------------------------------------------------
def run_program(path, **kw):
    img = assemble(open(path).read())
    ref = ISS(img).run()
    m = Model(img, **kw)
    done = m.run()
    errs = []
    if not done:
        errs.append("TIMEOUT")
    else:
        for i in range(1, 32):
            if m.regs[i] != ref.x[i]:
                errs.append(f"x{i}: model {m.regs[i]:08x} iss {ref.x[i]:08x}")
        if m.r["instret"] != ref.instret:
            errs.append(f"instret: model {m.r['instret']} iss {ref.instret}")
    return m, ref, errs


if __name__ == "__main__":
    import glob
    paths = sys.argv[1:] or sorted(glob.glob(os.path.join(HERE, "..", "sw", "tests", "*.s")))
    for p in paths:
        m, ref, errs = run_program(p)
        s = m.stats()
        name = os.path.basename(p)
        print(f"{name:18s} {'PASS' if not errs else 'FAIL'}  cycles={s['cycles']:6d} instret={s['instret']:6d} "
              f"CPI={s['cycles'] / max(1, s['instret']):.2f} mispred={s['mispred']}/{s['ctrl']}")
        for e in errs[:6]:
            print("    ", e)

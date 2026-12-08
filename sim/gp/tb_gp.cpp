// tb_gp.cpp: gp_sim's memories and its harness (Verilator)
//
//   tb_gp --code PROG.bin [--in BLOB] [--out RESULT.json] [--trace FILE] [--iwait P] [--dwait P] [--seed N]
//         [--max CLOCKS] [--dump ADDR:LEN:FILE]
//
// The memory map is the geometry driver's (sim/gp/fw): ROM 0x00000000 (256 KB, the program: fetched, and read as
// data), IN 0x02000000 (BLOB, read-only), RAM 0x40000000-0x41FFFFFF (32 MB, zeroed), MARK 0xE0000000 (a word written
// there: the frame number at a frame's start, | 0x80000000 at its end, 0xFFFFFFFF when done, 0xEEEE0000 | code when
// the world is refused). Any other address stops the run as an error.
// --iwait / --dwait: the chance that a fetch is held a clock / that a load or store is held 1-4 clocks.
// RESULT.json: {"res": {frames, done, clk_mean, clk_max, ins_mean}, "dig": [[n, bytes, fnv] a frame (read from
// 0x41000000, 12 bytes a frame)], "clk": [...], "ins": [...]}; --trace: every instruction as it leaves
// ("pc insn rd value" in hex, then the clock); --dump: LEN bytes of RAM from ADDR written to FILE at the end.
// SPDX-License-Identifier: MIT
#include "Vgp_sim.h"
#include "Vgp_sim__Dpi.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <random>
#include <string>
#include <vector>

static std::vector<uint8_t> rom(0x40000), in, ram(0x2000000);
static uint64_t cyc, ins;
static bool done, bad, drained;
static uint32_t done_pc;
static FILE *trace;
static std::mt19937 rng(1);
static double p_iwait, p_dwait;
struct Frame { uint64_t c0, i0, clk, ins; };
static std::vector<Frame> frames;
static uint64_t f_c0, f_i0;

static uint8_t *at(uint32_t a, bool write)
{
    if (a < rom.size()) return write ? nullptr : &rom[a];
    if (a >= 0x02000000u && a - 0x02000000u < in.size()) return write ? nullptr : &in[a - 0x02000000u];
    if (a >= 0x40000000u && a - 0x40000000u < ram.size()) return &ram[a - 0x40000000u];
    return nullptr;
}
static void fail(const char *what, uint32_t a)
{
    if (!bad) fprintf(stderr, "tb_gp: %s at 0x%08x (clock %llu)\n", what, a, (unsigned long long)cyc);
    bad = done = true;
}

unsigned gp_fetch(unsigned a)
{
    uint8_t *p = a < rom.size() ? &rom[a & ~3u] : nullptr;
    if (!p) return 0;                         // (a wrong-path fetch past the ROM is harmless until it is executed)
    return p[0] | p[1] << 8 | p[2] << 16 | (unsigned)p[3] << 24;
}
unsigned gp_load(unsigned a)
{
    uint8_t *p = at(a & ~3u, false);
    if (!p) { fail("load from an unmapped address", a); return 0; }
    return p[0] | p[1] << 8 | p[2] << 16 | (unsigned)p[3] << 24;
}
void gp_store(unsigned a, unsigned d, unsigned be, unsigned pc)
{
    if ((a & ~3u) == 0xE0000000u) {
        if (d == 0xFFFFFFFFu) { done = true; done_pc = pc; }
        else if ((d >> 16) == 0xEEEEu) { fprintf(stderr, "tb_gp: world refused, code %u\n", d & 0xFFFF); bad = done = true; }
        else if (d & 0x80000000u) frames.push_back({f_c0, f_i0, cyc - f_c0, ins - f_i0});
        else { f_c0 = cyc; f_i0 = ins; }
        return;
    }
    uint8_t *p = at(a & ~3u, true);
    if (!p) { fail("store to an unmapped or read-only address", a); return; }
    for (int i = 0; i < 4; i++) if (be >> i & 1) p[i] = (uint8_t)(d >> 8 * i);
}
unsigned gp_iwait() { return p_iwait > 0 && std::uniform_real_distribution<>(0, 1)(rng) < p_iwait; }
unsigned gp_dwait()
{
    if (p_dwait > 0 && std::uniform_real_distribution<>(0, 1)(rng) < p_dwait) return 1 + rng() % 4;
    return 0;
}
void gp_retire(unsigned pc, unsigned insn, unsigned rd, unsigned val)
{
    ins++;
    if (done && pc == done_pc) drained = true;
    if (trace) fprintf(trace, "%08x %08x %02x %08x %llu\n", pc, insn, rd, rd ? val : 0, (unsigned long long)cyc);
}
void gp_illegal(unsigned pc, unsigned insn)
{
    fprintf(stderr, "tb_gp: illegal or misaligned instruction %08x at 0x%08x (clock %llu)\n", insn, pc,
            (unsigned long long)cyc);
    bad = done = true;
}

static std::vector<uint8_t> slurp(const char *f)
{
    FILE *fp = fopen(f, "rb");
    if (!fp) { perror(f); exit(2); }
    std::vector<uint8_t> v;
    uint8_t b[65536];
    size_t n;
    while ((n = fread(b, 1, sizeof b, fp)) > 0) v.insert(v.end(), b, b + n);
    fclose(fp);
    return v;
}

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    const char *code = nullptr, *blob = nullptr, *out = nullptr, *tr = nullptr, *dump = nullptr;
    uint64_t maxc = 4000000000ull;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto next = [&]() { if (i + 1 >= argc) { fprintf(stderr, "%s: a value needed\n", a.c_str()); exit(2); } return argv[++i]; };
        if (a == "--code") code = next();
        else if (a == "--in") blob = next();
        else if (a == "--out") out = next();
        else if (a == "--trace") tr = next();
        else if (a == "--iwait") p_iwait = atof(next());
        else if (a == "--dwait") p_dwait = atof(next());
        else if (a == "--seed") rng.seed((unsigned)strtoul(next(), nullptr, 0));
        else if (a == "--max") maxc = strtoull(next(), nullptr, 0);
        else if (a == "--dump") dump = next();
        else if (a[0] == '+') continue;
        else { fprintf(stderr, "tb_gp: unknown option %s\n", a.c_str()); return 2; }
    }
    if (!code) { fprintf(stderr, "tb_gp: --code needed\n"); return 2; }
    std::vector<uint8_t> c = slurp(code);
    if (c.size() > rom.size()) { fprintf(stderr, "tb_gp: the program is larger than the ROM\n"); return 2; }
    std::copy(c.begin(), c.end(), rom.begin());
    if (blob) in = slurp(blob);
    if (tr && !(trace = fopen(tr, "w"))) { perror(tr); return 2; }

    Vgp_sim *top = new Vgp_sim;
    top->rst = 1;
    for (int i = 0; i < 4; i++) { top->clk = 0; top->eval(); top->clk = 1; top->eval(); }
    top->rst = 0;
    cyc = 0;
    while (!done && cyc < maxc) {
        top->clk = 0; top->eval();
        top->clk = 1; top->eval();
        cyc++;
    }
    if (!done) { fprintf(stderr, "tb_gp: not done after %llu clocks\n", (unsigned long long)cyc); bad = true; }
    // the done mark is taken in the execute stage: a few clocks more let it and the instructions ahead of it leave
    for (int i = 0; i < 64 && !bad && !drained; i++) { top->clk = 0; top->eval(); top->clk = 1; top->eval(); }
    if (!bad && !drained) { fprintf(stderr, "tb_gp: the done mark's store never left the pipeline\n"); bad = true; }
    if (trace) fclose(trace);
    if (dump) {
        unsigned long da = 0, dl = 0;
        char df[4096];
        if (sscanf(dump, "%li:%li:%4095s", &da, &dl, df) != 3 || da < 0x40000000ul || da - 0x40000000ul + dl > ram.size()) {
            fprintf(stderr, "tb_gp: --dump ADDR:LEN:FILE, within the RAM\n"); return 2;
        }
        FILE *fp = fopen(df, "wb");
        if (!fp) { perror(df); return 2; }
        fwrite(&ram[da - 0x40000000ul], 1, dl, fp);
        fclose(fp);
    }

    uint64_t sc = 0, si = 0, mc = 0;
    for (auto &f : frames) { sc += f.clk; si += f.ins; if (f.clk > mc) mc = f.clk; }
    size_t n = frames.size();
    std::string js = "{\"res\": {\"frames\": " + std::to_string(n) + ", \"done\": " + (done && !bad ? "true" : "false") +
        ", \"clk_mean\": " + std::to_string(n ? (sc + n / 2) / n : 0) + ", \"clk_max\": " + std::to_string(mc) +
        ", \"ins_mean\": " + std::to_string(n ? (si + n / 2) / n : 0) + ", \"clocks\": " + std::to_string(cyc) + "}";
    std::string dg = ", \"dig\": [", ck = ", \"clk\": [", is = ", \"ins\": [";
    for (size_t i = 0; i < n; i++) {
        const uint8_t *o = &ram[0x01000000 + 12 * i];
        uint32_t w[3];
        memcpy(w, o, 12);
        dg += (i ? ", [" : "[") + std::to_string(w[0]) + ", " + std::to_string(w[1]) + ", " + std::to_string(w[2]) + "]";
        ck += (i ? ", " : "") + std::to_string(frames[i].clk);
        is += (i ? ", " : "") + std::to_string(frames[i].ins);
    }
    js += dg + "]" + ck + "]" + is + "]}";
    if (out) { FILE *fp = fopen(out, "w"); fputs(js.c_str(), fp); fputc('\n', fp); fclose(fp); }
    size_t cut = js.find('}');
    printf("%s\n", js.substr(7, cut - 6).c_str());
    delete top;
    return bad ? 1 : 0;
}

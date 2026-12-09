// tb_trixie.cpp: trixie_pocket alone (Verilator), driven as the core will drive it.
//
//   tb_trixie --mode M [--seg 0|1] [--need 0|1] [--world FILE] [--embed-off N] [--clear B] [--scenes FILE]
//             --rows FILE --out DUMP [--map FILE] [--masks M,M,...]
//
// The image: --world's bytes downloaded at ROM-data offset --embed-off (default 0x1000), with 64 bytes of padding
// before and after them, then img_done (no --world: no locator). Then, for each scene (one a line, 64 bytes in hex):
// the clear byte to $0541 (once), the scene to $0500-$053F ($053F last), a wait for $0540 bit 7 (a picture waits),
// the swap (MARIA's read of $8000, or with --seg the 6502's $0544) until the swap count moves, and the front picture
// read through MARIA's window at --rows' addresses (one hex address a line, the picture's bytes in order) into DUMP.
// Prints the processor's status once it has loaded ("status S"), then for each frame "frame K clocks C" (from $053F
// to bit 7). --map FILE: after the frames, for each mask in --masks (with --seg; else once), every address from $3F00
// to $80FF as "mask addr hit byte" (hex).
// SPDX-License-Identifier: MIT
#include "Vtrixie_pocket.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <string>
#include <vector>

static Vtrixie_pocket *t;
static uint64_t cyc;
static void tick(int n = 1)
{
    for (int i = 0; i < n; i++) {
        t->clk = 0; t->eval();
        t->clk = 1; t->eval();
        cyc++;
    }
}
static std::vector<uint8_t> slurp(const char *f)
{
    FILE *fp = fopen(f, "rb");
    if (!fp) { perror(f); exit(2); }
    std::vector<uint8_t> v; uint8_t b[65536]; size_t n;
    while ((n = fread(b, 1, sizeof b, fp)) > 0) v.insert(v.end(), b, b + n);
    fclose(fp);
    return v;
}
static void bus_write(int a, int d)
{
    t->bus_a = a; t->bus_d = d; t->bus_wr = 1; tick();
    t->bus_wr = 0; tick();
}

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    int mode = 3, seg = 0, need = 0, clr = 0;
    uint32_t eoff = 0x1000;
    const char *world = nullptr, *scenes = nullptr, *rows = nullptr, *out = nullptr, *map = nullptr;
    std::vector<int> masks{0xFFF};
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto nx = [&]() { if (i + 1 >= argc) { fprintf(stderr, "%s: a value needed\n", a.c_str()); exit(2); } return argv[++i]; };
        if (a == "--mode") mode = atoi(nx());
        else if (a == "--seg") seg = atoi(nx());
        else if (a == "--need") need = atoi(nx());
        else if (a == "--world") world = nx();
        else if (a == "--embed-off") eoff = strtoul(nx(), nullptr, 0);
        else if (a == "--clear") clr = strtol(nx(), nullptr, 0);
        else if (a == "--scenes") scenes = nx();
        else if (a == "--rows") rows = nx();
        else if (a == "--out") out = nx();
        else if (a == "--map") map = nx();
        else if (a == "--masks") { masks.clear(); char *s = nx(); for (char *p = strtok(s, ","); p; p = strtok(nullptr, ",")) masks.push_back(strtol(p, nullptr, 0)); }
        else if (a[0] == '+') continue;
        else { fprintf(stderr, "tb_trixie: unknown option %s\n", a.c_str()); return 2; }
    }
    if (!rows || !out) { fprintf(stderr, "tb_trixie: --rows and --out needed\n"); return 2; }
    std::vector<uint32_t> addrs;
    { FILE *fp = fopen(rows, "r"); if (!fp) { perror(rows); return 2; } unsigned x; while (fscanf(fp, "%x", &x) == 1) addrs.push_back(x); fclose(fp); }

    t = new Vtrixie_pocket;
    std::vector<uint8_t> w = world ? slurp(world) : std::vector<uint8_t>();
    t->mode = mode; t->seg = seg; t->embed = world != nullptr; t->need = need;
    t->embed_off = eoff; t->rom_size = eoff + (uint32_t)w.size() + 64;
    t->img_done = 0; t->rst = 1; t->bus_wr = 0; t->m_rd = 0; t->m_addr = 0; t->dl_we = 0;
    tick(8);
    t->rst = 0;
    tick(4);
    // the image's bytes: padding, the world, padding (one a clock, as the core's download gives them, roughly)
    uint32_t lo = eoff >= 64 ? eoff - 64 : 0, hi = eoff + (uint32_t)w.size() + 64;
    for (uint32_t o = lo; o < hi; o++) {
        t->dl_we = 1; t->dl_off = o;
        t->dl_data = (o >= eoff && o - eoff < w.size()) ? w[o - eoff] : (uint8_t)(0xA5 ^ o);
        tick(); t->dl_we = 0; tick(3);
    }
    t->img_done = 1;
    uint64_t c0 = cyc;
    while ((t->gp_status & 0xFF) <= 1 && cyc - c0 < 50000000ull) tick(64);
    printf("status %u %u %u\n", t->gp_status & 0xFF, (t->gp_status >> 8) & 0xFF, (t->gp_status >> 16) & 0xFF);
    if ((t->gp_status & 0xFF) != 2) { delete t; return 0; }

    FILE *o = fopen(out, "wb");
    if (!o) { perror(out); return 2; }
    tick(20000);                               // (the reset's clear of the first back picture, 15,360 clocks, reads $0541 as it goes)
    bus_write(0x41, clr);
    if (scenes) {
        FILE *sf = fopen(scenes, "r");
        if (!sf) { perror(scenes); return 2; }
        char line[512]; int k = 0;
        while (fgets(line, sizeof line, sf)) {
            if (strlen(line) < 128) continue;
            uint8_t sc[64];
            for (int i = 0; i < 64; i++) { unsigned v; sscanf(line + 2 * i, "%2x", &v); sc[i] = (uint8_t)v; }
            for (int i = 0; i < 64; i++) bus_write(i, sc[i]);
            uint64_t s0 = cyc;
            while (!(t->status_q & 0x80)) {
                tick(16);
                if (cyc - s0 > 40000000ull) { fprintf(stderr, "tb_trixie: frame %d: no picture after %llu clocks\n", k, (unsigned long long)(cyc - s0)); return 1; }
                if (t->illegal) { fprintf(stderr, "tb_trixie: the processor's illegal instruction\n"); return 1; }
            }
            uint64_t drawn = cyc - s0;
            int fc = t->status_q & 0x3F;
            for (int tries = 0; (t->status_q & 0x3F) == fc; tries++) {
                if (tries > 100000) { fprintf(stderr, "tb_trixie: frame %d: the swap is never taken\n", k); return 1; }
                if (seg) bus_write(0x44, 0);
                else { t->m_addr = 0x8000; t->m_rd = 1; tick(); t->m_rd = 0; tick(); }
                tick(32);
            }
            tick(20000);                           // (the new back picture's clear, out of the way of nothing: the front is read)
            std::vector<uint8_t> pic(addrs.size());
            for (size_t i = 0; i < addrs.size(); i++) { t->m_addr = addrs[i]; tick(); pic[i] = t->m_q; }
            fwrite(pic.data(), 1, pic.size(), o);
            printf("frame %d clocks %llu\n", k++, (unsigned long long)drawn);
        }
        fclose(sf);
    }
    fclose(o);
    if (map) {
        FILE *mf = fopen(map, "w");
        for (int m : masks) {
            if (seg) { bus_write(0x45, m & 0xFF); bus_write(0x46, (m >> 8) & 0xF); }
            for (uint32_t a = 0x3F00; a <= 0x80FF; a++) {
                if (a == 0x8000) continue;         // (a read of $8000 would swap)
                t->m_addr = a; t->eval();
                int hit = t->m_hit;
                tick();
                fprintf(mf, "%03x %04x %d %02x\n", m, a, hit, t->m_q);
            }
        }
        fclose(mf);
    }
    delete t;
    return 0;
}

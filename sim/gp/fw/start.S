# The geometry test program's start: the stack, .bss cleared, run(); then a loop (run() marks the end itself).
# SPDX-License-Identifier: MIT
    .section .text.start
    .global _start
_start:
    li sp, 0x41F00000
    la t0, _bss_start
    la t1, _bss_end
1:  bgeu t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:  call run
3:  j 3b

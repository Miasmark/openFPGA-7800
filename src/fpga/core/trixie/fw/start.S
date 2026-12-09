# The geometry processor's start: the stack at the top of its RAM, .bss cleared, main(). SPDX-License-Identifier: MIT
    .section .text.start
    .global _start
_start:
    li sp, 0x40020000
    la t0, _bss_start
    la t1, _bss_end
1:  bgeu t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:  call main
3:  j 3b

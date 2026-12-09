/* The geometry processor's program: code and read-only data in its ROM at 0; .bss at the top of its RAM, below the
 * stack, which has the rest of the 2 KB (the deepest path, a frame, about 1.1 KB) (tx_mmio.h: the arena, the scratch and the triangles are fixed addresses, outside the linker's view).
 * SPDX-License-Identifier: MIT */
ENTRY(_start)
MEMORY { ROM (rx) : ORIGIN = 0x00000000, LENGTH = 32K  RAM (rw) : ORIGIN = 0x4001F800, LENGTH = 2K }
SECTIONS {
  .text : { *(.text.start) *(.text*) *(.rodata*) *(.srodata*) } > ROM
  .data : { *(.data*) *(.sdata*) } > RAM
  .bss (NOLOAD) : { _bss_start = .; *(.bss*) *(.sbss*) *(COMMON) . = ALIGN(4); _bss_end = .; } > RAM
  ASSERT(SIZEOF(.data) == 0, "initialised data: the ROM image would not hold it")
}

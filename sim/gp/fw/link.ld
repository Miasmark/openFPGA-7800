/* tb_gp's map: the program (code and read-only data) in the ROM at 0; .bss in the RAM (no initialised data: the
 * ROM image is all that is loaded). SPDX-License-Identifier: MIT */
ENTRY(_start)
MEMORY { ROM (rx) : ORIGIN = 0x00000000, LENGTH = 256K  RAM (rw) : ORIGIN = 0x40000000, LENGTH = 1M }
SECTIONS {
  .text : { *(.text.start) *(.text*) *(.rodata*) *(.srodata*) } > ROM
  .data : { *(.data*) *(.sdata*) } > RAM
  .bss (NOLOAD) : { _bss_start = .; *(.bss*) *(.sbss*) *(COMMON) . = ALIGN(4); _bss_end = .; } > RAM
  ASSERT(SIZEOF(.data) == 0, "initialised data: the ROM image would not hold it")
}

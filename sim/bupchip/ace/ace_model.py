"""What bup_capture's ACE mode (bup_ace_scan) must build from an A78 image:
the ARSC block as offsets and the ROM ranges each part of it holds.

  model(file bytes) -> None (not ACE mode) or dict(size, csmp, cins, songs,
                       pieces=[(block offset, ROM offset, length)])

ACE mode: header version (byte 0) >= 4, mapper byte 64 = 5, byte 66 bit 7.
Taken are the first CSMP, the first CINS and the first 32 CMUS tags in the
ROM (file offset 128 on); each moves up to the next multiple of 4 in the
block, the first to 256; the ROM between tags follows its tag unchanged, to
the end of the file. Without a CSMP or a CINS the block is empty (size 0).
"""

def is_ace(d):
    return len(d) > 66 and d[1:6] == b'ATARI' and d[0] >= 4 and d[64] == 5 and d[66] & 0x80


def model(d):
    if not is_ace(d):
        return None
    rom = d[128:]
    tags, smp, ins, nmus = [], False, False, 0
    for k in range(len(rom) - 3):
        t = rom[k:k + 4]
        if t == b'CSMP' and not smp:
            smp = True
        elif t == b'CINS' and not ins:
            ins = True
        elif t == b'CMUS' and nmus < 32:
            nmus += 1
        else:
            continue
        tags.append((k, t))
    if not (smp and ins):
        return dict(size=0, csmp=None, cins=None, songs=[], pieces=[])
    pieces, pos, songs, csmp, cins = [], None, [], None, None
    for i, (k, t) in enumerate(tags):
        pos = 256 if pos is None else (pos + 3) & ~3
        end = tags[i + 1][0] if i + 1 < len(tags) else len(rom)
        pieces.append((pos, k, end - k))
        if t == b'CSMP' and csmp is None:
            csmp = pos
        elif t == b'CINS' and cins is None:
            cins = pos
        elif t == b'CMUS':
            songs.append(pos)
        pos += end - k
    return dict(size=min(pos, 8 << 20), csmp=csmp, cins=cins, songs=songs, pieces=pieces)


def block(d):
    """The block as the firmware reads it (pads and unwritten bytes 0)."""
    m = model(d)
    if not m or not m['size']:
        return b''
    import struct
    b = bytearray(m['size'])
    b[0:140] = b'ARSC' + struct.pack('<II32I', m['csmp'], m['cins'], *(m['songs'] + [0] * (32 - len(m['songs']))))
    rom = d[128:]
    for p, k, n in m['pieces']:
        b[p:p + n] = rom[k:k + n]
    return bytes(b)

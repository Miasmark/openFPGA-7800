#!/usr/bin/env python3
"""A geometry test input (the driver's TXIN blob, sim/gp/fw/driver.c) from a world and its scenes.

  mkin.py WORLD.trx SCENES.hex MODE OUT.in [--every N] [--max M]

SCENES.hex: one scene a line (64 bytes in hex, as a run of the game records them); every Nth (default 1), at most M."""
import struct, sys

a = sys.argv[1:]
every, most = 1, None
if '--every' in a: i = a.index('--every'); every = int(a[i + 1]); del a[i:i + 2]
if '--max' in a: i = a.index('--max'); most = int(a[i + 1]); del a[i:i + 2]
if len(a) != 4: sys.exit(__doc__)
world = open(a[0], 'rb').read()
scenes = [bytes.fromhex(l.strip()) for l in open(a[1]) if l.strip()][::every][:most]
assert all(len(s) == 64 for s in scenes), 'a scene is 64 bytes'
open(a[3], 'wb').write(b'TXIN' + struct.pack('<III', int(a[2]), len(world), len(scenes)) + world +
                       b'\0' * (-len(world) % 4) + b''.join(scenes))
print('%s: %d scenes' % (a[3], len(scenes)))

# Connecting a FujiNet to the Pocket

How to run FujiNet's 7800 menu (CONFIG) on the core and boot games from it,
with the FujiNet running on a computer and a USB serial adapter on the
Pocket's link port or, on a breakout board, in its cartridge slot. Both are
tested on a Pocket (the link port 2026-11-20, the slot 2026-12-24). There
is no FujiNet for the Pocket's cartridge slot to buy yet
([FUJINET_POCKET_DEVICE.md](FUJINET_POCKET_DEVICE.md) specifies one).

What the core does, and its limits, are in the README: *FujiNet over the link
port or cartridge slot* and *New in 2.2.7*.

## 1. What you need

- The core, 2.2.7 or later.
- A computer to run **fujinet-pc**, FujiNet's PC version, built for RS232
  (2).
- A **USB serial adapter with 3.3 V logic** (an FT232H was used; an FT232R,
  CP2102 or CH340 set to 3.3 V should do the same). Not a 5 V adapter, and
  not an RS-232 (±12 V) one.
- A **Game Boy link cable** to cut, two resistors of about 330 ohm, and a
  multimeter to find the wires. Or, for the cartridge slot, a GBA cartridge
  breakout board and the two resistors.
- A copy of **fujinet-firmware** (it carries the built CONFIG) and Python 3,
  to make CONFIG into an `.a78` (4).

## 2. fujinet-pc

FujiNet's firmware repository, fujinet-firmware, builds fujinet-pc. Build its
RS232 version (`./build.sh -p RS232` there; follow that repository's own
instructions for what the build needs). Its RS232 version speaks the
protocol the core uses: FujiBus packets in SLIP frames at 115,200 baud.

Beside the program, in `fnconfig.ini`, turn off its TCP transport and give it
the adapter:

```
[BOIP]
enabled=0

[Serial]
port=/dev/ttyUSB0
baud=115200
```

`port` is the adapter's device: `/dev/ttyUSB0` or `/dev/ttyACM0` on Linux,
`/dev/cu.usbserial-*` on macOS, `COM9` on Windows. Above COM9, Windows needs
the long form: `port=\\.\COM11`.

## 3. Wiring

| Pocket link port | Adapter |
|---|---|
| pin 2, SO (the core's TX) | RX, through ~330 ohm |
| pin 3, SI (the core's RX) | TX, through ~330 ohm |
| pin 6, GND | GND |
| pin 1, VCC | not connected |

Wire colours differ from cable to cable: find each pin with the multimeter.
The adapter is powered by the computer; nothing is drawn from the Pocket.

**Or in the cartridge slot:** see the next part. The core finds the port that
answers; there is nothing to set.

**With the link port, keep the cartridge slot empty, or use a GBA cartridge
in it.** A GB or GBC cartridge switches the slot's rail to 5 V, and the link
port with it.

### Making a cartridge-slot adapter

What works on a Pocket (2026-12-24). It needs:

- A **GBA cartridge breakout board** that brings out pins 5, 31 and 32. The contacts, and any parts
  on the board, face the Pocket's back.
- A **USB serial adapter with 3.3 V logic**: an FT2232H was used (and an FT232H on the link port). Not
  a 5 V one, and not RS-232 (+-12 V).
- **Two resistors:** about 330 ohm for pin 5, 330 ohm to 1 k for pin 31.
- A **multimeter**.

**Wiring:**

| Slot pin | GBA name | Game Boy name | To the adapter |
|---|---|---|---|
| 5 | /CS | /CS | **RX**, through the resistor (the Pocket sends) |
| 31 | /REQ (IRQ) | VIN | **TX**, through the resistor (the Pocket receives) |
| 32 | GND | GND | **GND** |
| 1 | VCC | VCC | nothing: the adapter is powered by USB |

- **Easy mistakes:** pin 30 (/CS2, or /RST) is right beside pin 31, and /CS2 is not /CS.
- **On an FT2232H or FT232H:** TX is the channel's pin 0 and RX its pin 1 (AD0 and AD1; on an
  FT2232H's channel B, BD0 and BD1).

**Check first:**

1. **The voltage switch.** The slot has a switch at one end that a GB or GBC cartridge presses, and
   that puts the slot at 5 V. The adapter must not touch it. If you make your own board or shell, keep
   the corner on that side GBA-shaped, clear for the first 10 mm up from the case's bottom edge
   (measured on a Pocket), with a little more for safety.
2. **Pin numbers.** With the Pocket off, pin 32 has continuity to the Pocket's ground (the link port's
   metal shell). With the core running, pin 1 reads 3.3 V. If it reads 5 V, stop: the switch is
   pressed.

**Power order.** The adapter's TX idles high and would feed an unpowered Pocket through pin 31. Start
the core first and then plug in the adapter's USB; unplug the USB before turning the Pocket off.

**Test it in this order**, with nothing on the link port, using `fn_test.a78`
([FUJINET_TESTING.md](FUJINET_TESTING.md)):

1. **Loopback, no adapter:** one resistor (330 ohm to 1 k) from pin 5 to pin 31. Expect
   `ERR 00 OK`, `REPLY C4 LOOPBACK` and `PORT CART`.
2. **The adapter:** take the loopback resistor off, wire the adapter, start fujinet-pc. Expect
   `REPLY 06 ACK`, `RXLEN 00F0` and `PORT CART`.
3. **CONFIG** (4): browse to a game and boot it.

`NO LINK` in step 2 but not in step 1 means TX and RX are swapped, the ground is missing, or
fujinet-pc is not on the right port.

## 4. CONFIG

CONFIG is FujiNet's (GPL-3.0), so the core does not ship it.
fujinet-firmware carries a built copy. This repository's script wraps it
as an `.a78`; run it from a clone of openFPGA-7800:

```
python3 sim/fujinet/mk_config_a78.py PATH/TO/fujinet-firmware fujinet_config.a78
```

Copy `fujinet_config.a78` to the Pocket's SD card with your other 7800 games.
With *Skip BIOS* on (the default) it runs as it is. To run it through a
7800 BIOS, sign it: add
`--sign PATH/TO/a7800-toolkit/tools/sign7800.py`.

## 5. Using it

1. Start fujinet-pc on the computer.
2. On the Pocket, load `fujinet_config.a78`. CONFIG shows its banner and
   goes to its host slots. fujinet-pc uses the computer's network, so its
   Wi-Fi screen shows a stand-in network.
3. Pick a host, browse to a 7800 game and boot it. The FujiNet sends the
   game, and the core loads it as it would from the SD card. This takes a
   few seconds.

The game's A78 header decides the hardware, as from the SD card:

- **No POKEY music:** the copy's header lacks the POKEY flag. Correct the
  header, or use a copy that has it.
- **No high scores saved:** set *High Score Cart* to On. Scores go to the
  Pocket's `hsc.sav`.
- **Alien Brigade and Crossbow:** set Port 1 to Light Gun in the menu while
  the game loads, or Reset from the menu after.

PLAY GAME LOBBY fails with `?MOUNT ERROR 00` or `?HOST ERROR 00`: FujiNet's
server has no 7800 lobby yet. FujiNet's own 7800 cartridge does the same.

## 6. If it does not answer

CONFIG shows NO LINK, or a request ends with error 1 after 1.5 s:

- **Check the wiring:** RX and TX swapped is the usual mistake. Check the
  ground too.
- **Check fujinet-pc:** is it running, on the right `port`, at 115,200?
- **Check the adapter:** it must be at 3.3 V logic.
- **Narrow it down with the test program:** `sim/fujinet/fn_test.a78`
  (source: `fn_test.asm`). It shows the core's status page and asks the FujiNet for
  its configuration. [FUJINET_TESTING.md](FUJINET_TESTING.md) goes from no
  hardware (a loopback: SO to SI) up to fujinet-pc, with what each step
  should show.

# JOYTEST for MSX

**English** | [Česky](README.cs.md)

A test ROM that shows what the two joystick ports answer to a game: a joystick, a mouse or
nothing. It helps when a game does not react to the gamepad or the mouse.

Every frame, for both ports, it does what games do:
- **mouse read**: the standard MSX mouse protocol (pin 8 high, low, high, low; one nibble after
  each edge) and the X / Y offsets from it;
- **joystick read**: register 14 with pin 8 low and high, the directions and triggers (`UDLRAB`,
  a letter is active).

| Line | Meaning |
|---|---|
| `pin8=0` / `pin8=1` | register 14 with pin 8 low and high (hex), the directions and triggers |
| `mouse read` | the four nibbles of the mouse protocol and the X, Y offsets |
| `seen as` | `MOUSE`, `JOYSTICK / EMPTY` (four F nibbles, X = Y = −1) or `JOYSTICK, PRESSED` |
| `cursor` | the mouse offsets added up as a game does, only in frames seen as a mouse |
| `frames` | frames seen as mouse and as joystick, switches between the two |
| `last` | the last 32 frames: `M` mouse, `J` joystick, `P` joystick pressed |

SPACE clears the counters and the cursor. Reset to leave.

A game that took a joystick for a mouse reads X = Y = −1 every frame: its cursor drifts right and
down. The core's OSD **Mouse** sets which port holds the mouse (Port 2, Port 1, None).

Load `joytest.rom` like a game ROM into slot A (it needs the FW pack like every ROM).

Build: `sh tools/joytest/build.sh` (pasmo from `tools/vdptest`).

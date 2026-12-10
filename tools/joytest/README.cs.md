# JOYTEST pro MSX

[English](README.md) | **Česky**

Testovací ROM, která ukazuje, co oba joystickové porty odpovídají hře: joystick, myš, nebo nic.
Pomůže, když hra nereaguje na gamepad nebo na myš.

Každý snímek u obou portů dělá totéž co hry:
- **čtení myši**: standardní protokol myši MSX (pin 8 nahoru, dolů, nahoru, dolů; po každé hraně
  jeden půlbajt) a z něj posuny X / Y;
- **čtení joysticku**: registr 14 při pinu 8 dole a nahoře, směry a tlačítka (`UDLRAB`, písmeno =
  aktivní).

| Řádek | Význam |
|---|---|
| `pin8=0` / `pin8=1` | registr 14 při pinu 8 dole a nahoře (hex), směry a tlačítka |
| `mouse read` | čtyři půlbajty protokolu myši a posuny X, Y |
| `seen as` | `MOUSE`, `JOYSTICK / EMPTY` (čtyřikrát F, X = Y = −1) nebo `JOYSTICK, PRESSED` |
| `cursor` | posuny myši sečtené jako ve hře, jen ve snímcích, kdy port vypadá jako myš |
| `frames` | snímky jako myš a jako joystick, přepnutí mezi nimi |
| `last` | posledních 32 snímků: `M` myš, `J` joystick, `P` stisknutý joystick |

SPACE vynuluje počítadla a kurzor. Konec resetem.

Hra, která považuje joystick za myš, čte každý snímek X = Y = −1: její kurzor ujíždí doprava dolů.
Který port drží myš, nastavuje v jádře OSD **Mouse** (Port 2, Port 1, None).

`joytest.rom` se nahraje jako ROM hry do slotu A (jako každá ROM potřebuje FW pack).

Překlad: `sh tools/joytest/build.sh` (pasmo z `tools/vdptest`).

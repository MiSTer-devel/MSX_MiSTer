# SM-X WiFi

Select **SM-X WiFi** in one cartridge slot and supply `ESPUNAPI_IO.rom` when building the cartridge firmware pack. The pack generator expects SHA-1 `8ef4c1777db8a913fa4694204228c4af44077ffe`. Obtain the ROM from the [DucaSP ROM repository](https://github.com/ducasp/MSX-Development/tree/master/UNAPI_BIOS_CUSTOM_ESP_V2).

Use a Main_MiSTer build with SM-X mailbox support. The ROM exposes IPv4 TCP/IP UNAPI to MSX applications such as `TELNET.COM` and `MSXDROP.COM`. Main handles DNS, TCP and UDP using MiSTer's Linux network connection. The cartridge leaves the UART available for other peripherals.

## FPGA and Main interface

The core advertises version 1 by answering EXT_BUS command `0x73` with `0x534D`. Main maps physical address `0x1FF00000`, a window also used by other MiSTer cores when they are loaded. Each field occupies the low 32 bits of an aligned 64-bit DDR word.

| Byte offset | Writer | Contents |
| --- | --- | --- |
| `0x0000` | FPGA | `0x534D` in bits 31–16 and the session number in bits 15–0. Zero means inactive. |
| `0x0008` | FPGA | Cumulative TX write position in bits 15–0 and RX read position in bits 31–16. |
| `0x0010` | Main | Echo of the session word after Main initializes its pointers. |
| `0x0018` | Main | Cumulative TX read position in bits 15–0 and RX write position in bits 31–16. |
| `0x1000` | FPGA | TX ring, 2048 entries of one byte per DDR word. |
| `0x5000` | Main | RX ring, 2048 entries of one byte per DDR word. |

Positions wrap at 16 bits. The two sides publish data before advancing their write positions and consume data before advancing their read positions. The FPGA invalidates the session on reset or when the cartridge is removed. Main closes the sockets and discards buffered data when the session changes.

Run the simulation with `rtl/msx/devices/tb/run_smxwifi.sh`.

# CRC Generator and Checker on the Basys 3 (Verilog, Vivado)

Reproduces the main functionality of the **Lattice Semiconductor RD1105 "Cyclic Redundancy Check" reference design**
(parameterised generator + checker) in portable Verilog, with a hands-on switch/button/LED/7-segment interface for the
Digilent Basys 3 (Artix-7 XC7A35T-1CPG236C).

> **Honesty note (what was and was not verified).**
> Verified while preparing this project: the Lattice RD1105 document was read; the RTL was simulated with Icarus Verilog
> (all tests pass, listed in section 6); the RTL elaborates in Yosys and each RTL module synthesises for Xilinx 7-series in Yosys;
> pin assignments were copied from Digilent's official `Basys-3-Master.xdc`.
> **NOT done:** the project has not been opened in Vivado and has **not** been run on a physical Basys 3 board.
> Your first Vivado run and your first board run are therefore the real tests; section 8 lists what to check if something differs.

---------------------------------------------------------------------------------------------------

## 1. Project layout

```
CRC_FPGA_Project/
|-- rtl/                       <- SYNTHESISABLE code only
|   |-- crc_generator.v        parameterised CRC generator (Lattice-style ports)
|   |-- crc_checker.v          parameterised CRC checker   (Lattice-style ports)
|   |-- crc_top.v              Basys 3 top level (switches, buttons, LEDs, display)
|   |-- seven_segment_display.v  4-digit hex display multiplexer
|   |-- debounce.v             synchroniser + debouncer + one-shot pulse
|-- testbench/                 <- SIMULATION ONLY (never add these to synthesis)
|   |-- crc_tb.v               generator/checker self-checking test (tests 1-7)
|   |-- crc_top_tb.v           whole-board test: presses buttons, decodes the 7-segment display
|-- constraints/
|   |-- basys3_master.xdc      official Digilent pins, uncommented, names match crc_top ports
|-- README.md
```

## 2. The reference design and the maths (verified)

Lattice RD1105 (April 2011) describes: parameters `INPUT_DATA_WIDTH` (default 8), `CRC_WIDTH` (16),
`POLYNOMIAL` (0x8005), `INPUT_DATA_TRANSPOSE`, `CRC_TRANSPOSE`, `INPUT_DATA_COMPLEMENT`, `CRC_COMPLEMENT` (all 0);
generator ports `clk, rst, data_ena, input_data, crc`; checker ports `clk, rst, check_ena, data_crc_input, crc_checkout`
(`rst` asynchronous, active high). Our modules use the same names and parameters.

**How RD1105 computes the CRC:** append `CRC_WIDTH` zero bits to the message, then divide by the polynomial using XOR.
For 0xAA the polynomial is the 17-bit value `1 1000 0000 0000 0101` (0x8005 with the implicit x^16 term) and the message becomes
`1010 1010 0000 0000 0000 0000`. The remainder is `0x03FC`. Feeding `AA 03FC` back through gives `0x0000`.

This is a plain MSB-first CRC with **initial value 0, no reflection, no final XOR** (the family usually called CRC-16/UMTS or
CRC-16/BUYPASS). Because the initial value is 0 there is no "all-ones preset" like Ethernet or Modbus use: that is why
*a generic CRC-16 library with different defaults will give a different answer*.

### Dry run of the generator (register form, message 0xAA = 1 0 1 0 1 0 1 0, MSB first)

Rule for every message bit: `fb = (top bit of register) XOR (message bit)`; shift the register left by 1; if `fb = 1`, XOR in `8005`.

| Step | Msg bit | Top bit | fb | Register before | After shift (+XOR 8005 if fb) |
|---|---|---|---|---|---|
| 1 | 1 | 0 | 1 | 0000 | 0000 ^ 8005 = **8005** |
| 2 | 0 | 1 | 1 | 8005 | 000A ^ 8005 = **800F** |
| 3 | 1 | 1 | 0 | 800F | **001E** |
| 4 | 0 | 0 | 0 | 001E | **003C** |
| 5 | 1 | 0 | 1 | 003C | 0078 ^ 8005 = **807D** |
| 6 | 0 | 1 | 1 | 807D | 00FA ^ 8005 = **80FF** |
| 7 | 1 | 1 | 0 | 80FF | **01FE** |
| 8 | 0 | 0 | 0 | 01FE | **03FC**  <- the CRC |

### Dry run of the checker (frame = AA followed by 03FC; register is 03FC after the 8 message bits)

Now the CRC bits `0000 0011 1111 1100` are fed in. Every step has `fb = 0` (the incoming CRC bit equals the top bit
that falls out), so the polynomial is never XORed and the register is simply shifted until it empties:

`03FC -> 07F8 -> 0FF0 -> 1FE0 -> 3FC0 -> 7F80 -> FF00 -> FE00 -> FC00 -> F800 -> F000 -> E000 -> C000 -> 8000 -> 0000 -> 0000 -> 0000`

Final remainder **0000 = valid frame**. If any bit of the frame is flipped, some step has `fb` wrong and the remainder
is non-zero (examples: data bit 3 flipped gives `80A3`, CRC bit 5 flipped gives `80C3`).

**Why the register form equals the Lattice long division:** dividing "message + n zeros" by G(x) is the same as keeping an
n-bit register of the running remainder. Each message bit is "brought down" into the register's top, and the register
shifts left; whenever a 1 falls off the top you subtract (XOR) G. The register form needs no padding and maps to a tiny XOR tree.

### Design choices (the "why")
* **Combinational divide function + registered output**: the whole division is 8 shift/XOR steps, which Vivado turns into a
  small XOR network (a few LUT levels), far below the 10 ns clock period, so no multi-cycle state machine is needed. The output
  register gives a clean `crc_valid`/`check_done` strobe one clock later, like Lattice's `data_ena`/`check_ena` timing diagrams.
* **Checker takes `{data, crc}` in one bus** (Lattice's `data_crc_input`), exactly like a frame arriving at a receiver.
* **Transpose/complement options** are applied before division on the data and after division on the CRC, in the order
  described by RD1105. RD1105 only documents the checker for the default settings; for non-default settings *our* checker first
  undoes the CRC's complement/transpose so a good frame still yields zero (tested with every option on, test 7).
* **Debounce + one-shot**: a button is first synchronised with two flip-flops (avoids metastability), must stay changed for 10 ms
  before it is accepted (kills contact bounce), and a one-clock pulse is generated on the clean rising edge, so one press = one operation.

## 3. Block diagram

```
          100 MHz clk                                       +--> led[15:0]
               |                                            |
 sw[7:0] --------------------------+                        |
                                   v                        |
 btnC --[debounce]--pulse--> +-------------+  crc[15:0]   +-----------+
                             | crc_generator|------------>|           |   rx_data / rx_crc
 sw[15:10] -> error injector |  (8005)      |             |  control  |----> {rx_data,rx_crc}
   flips 1 bit of data or CRC+-------------+              |  registers|            |
                                                          +-----------+            v
 btnU --[debounce]--pulse--------------------------------------------------> +-------------+
                                                                              | crc_checker |-> remainder, valid/error
 btnL/btnR --[debounce]--level (display view select)                          +-------------+
 btnD --[debounce]--level = reset                                                   |
                                                                                    v
                                       disp_value mux ----> seven_segment_display ---> seg[6:0], an[3:0]
```

## 4. Board interface

### Switches (SW0 is the right-most switch)
| Switches | Function |
|---|---|
| `sw[7:0]` | message byte (SW7 = most significant bit). Example AA = SW7, SW5, SW3, SW1 up |
| `sw[9:8]` | unused |
| `sw[13:10]` | bit number to corrupt, 0-15 (binary, SW10 = LSB). For *data* errors only 0-7 are meaningful (it uses the lower 3 bits) |
| `sw[14]` | error target: 0 = corrupt a **data** bit, 1 = corrupt a **CRC** bit |
| `sw[15]` | error enable: 1 = flip the chosen bit when you press CHECK |

### Buttons
| Button | Action |
|---|---|
| **btnC** (centre) | **GENERATE**: latches `sw[7:0]` as the transmitted message, computes the CRC, shows it on the display |
| **btnU** (up) | **SEND + CHECK**: builds the "received" frame (stored message and CRC, with the chosen bit flipped if `sw[15]=1`), runs the checker, shows the remainder. Ignored until a CRC exists |
| **btnL** (left, hold) | display shows the **received CRC** (after any flip) |
| **btnR** (right, hold) | display shows **{received data, transmitted data}** (left two digits, right two digits) |
| **btnD** (down, hold) | **RESET** |

After GENERATE the stored message and CRC do not change when you move the switches; only the error switches matter at the moment
of btnU. This mimics a transmitter that has already sent its frame.

### Display (4 hex digits, left to right = digit 3, 2, 1, 0)
* After **GENERATE**: the 16-bit CRC (e.g. `03FC`).
* After **CHECK**: the checker remainder. `0000` = valid. Anything else = error (e.g. `80A3`).
* While btnL / btnR is held: the views described above.

### LEDs (LD0 is the right-most LED)
| LED | Meaning |
|---|---|
| LD7..LD0 | received data byte (equals the message after GENERATE; shows the flipped bit after a data-error CHECK) |
| LD8 | btnL view active |
| LD9 | btnR view active |
| LD10 | CRC-bit error is armed (`sw15=1, sw14=1`) |
| LD11 | data-bit error is armed (`sw15=1, sw14=0`) |
| LD12 | a check has been performed on the current CRC |
| LD13 | CRC generated and ready |
| LD14 | **ERROR**: checker remainder non-zero |
| LD15 | **VALID**: checker remainder zero |

## 5. Vivado step by step (beginner)

Not yet run by me in Vivado (see the honesty note). Menus below match Vivado 2020.x-2024.x; names can differ slightly.

1. **Start Vivado** (Start menu -> *Xilinx Design Tools -> Vivado*). On the welcome screen click **Create Project**, then **Next**.
2. **Name**: Project name `CRC_FPGA_Project`, choose a location with **no spaces** in the path, keep *Create project subdirectory* ticked, **Next**.
3. **Project Type**: choose **RTL Project**. Leave *Do not specify sources at this time* **unticked**, **Next**.
4. **Add Sources**: click **Add Files**, select the five files in `rtl/`. Leave *Copy sources into project* ticked. Set *Target language* = Verilog. Next to *Simulation sources*, leave it for now. **Next**.
5. **Add Constraints**: click **Add Files**, select `constraints/basys3_master.xdc`, **Next**.
6. **Default Part**: Basys 3 appears under the **Boards** tab only if Digilent board files are installed. If not, use the **Parts** tab and search `xc7a35tcpg236-1`, select it. **Next -> Finish**. You land in the main window.
7. **Add the testbenches**: Flow Navigator (left) -> **Add Sources** -> *Add or create simulation sources* -> **Add Files** -> select `testbench/crc_tb.v` and `testbench/crc_top_tb.v`. In the *Sources* panel they now appear under **Simulation Sources**.
8. **Set the synthesis top**: in the Sources panel, *Design Sources* tab, right-click **crc_top** -> **Set as Top** (it should be shown in bold; Vivado usually finds it automatically).
9. **Run behavioral simulation (generator/checker)**: expand *Simulation Sources -> sim_1*, right-click **crc_tb** -> **Set as Top**. Then Flow Navigator -> **Run Simulation -> Run Behavioral Simulation**. Wait for the waveform window.
   * **Important:** Vivado only runs 1000 ns by default. Click the **Run All** button (the "play" icon with a double arrow) in the toolbar, or type `run all` in the Tcl Console at the bottom. This testbench ends itself with `$finish` after ~149 us of simulated time.
   * If a dialog appears at `$finish` ("Simulation Finished"), click OK.
10. **Verify**: open the **Tcl Console** tab at the bottom. You should see the test log of section 6 ending with `ALL TESTS PASSED (20 checks passed, 0 failed)`. Every line begins `[PASS]`.
11. **Inspect waveforms**: in the *Scope* panel select `crc_tb`, drag `gen_in`, `gen_ena`, `gen_crc`, `chk_in`, `chk_ena`, `chk_out`, `frame_valid`, `frame_error` into the waveform; set the radix of the buses to **Hexadecimal** (right-click -> *Radix -> Hexadecimal*); press **Run All** again or the *Restart* icon if needed. In Test 1 you see `gen_ena` high for one clock and `gen_crc` change to `03FC` on the next rising edge. In Tests 3/4, `chk_out` becomes non-zero and `frame_error` goes high.
12. **(Optional) board-level simulation**: right-click **crc_top_tb** -> Set as Top -> Run Behavioral Simulation -> Run All. It simulates ~83 ms of board time (real-time debounce delays), so it can take a minute or several; the Tcl Console should end with `TOP-LEVEL TEST PASSED (24 checks)`. This is the test of the actual button/LED/7-segment behaviour.
13. **Synthesis**: re-set **crc_top** as top for synthesis (it is independent of the simulation top: the *Design Sources* top stays crc_top; you only changed the *simulation* top). Flow Navigator -> **Run Synthesis -> OK**. Wait for "Synthesis Completed", choose **Open Synthesized Design** if asked or click Cancel. Expect warnings about unused signals; there should be **no errors**.
14. **Implementation**: Flow Navigator -> **Run Implementation -> OK**; wait for completion.
15. **Generate bitstream**: Flow Navigator -> **Generate Bitstream -> OK**. When finished, choose **Open Hardware Manager** (or Flow Navigator -> *Open Hardware Manager*).
16. **Connect the board**: set the Basys 3 power switch (top-left) to **ON**; the board's **JP1** jumper (near the top-left, "programming mode") must be on **JTAG** (or QSPI to program flash); connect the **micro-USB (PROG/UART)** cable to the PC. Wait for the green "DONE"/power LED.
17. **Detect**: in Hardware Manager click **Open target -> Auto Connect**. Under *Hardware* you should see `localhost -> xilinx_tcf -> 0 (xc7a35t_0)`. If not, see Troubleshooting (install Digilent cable drivers / re-plug).
18. **Program**: right-click `xc7a35t_0` -> **Program Device** -> the bitstream file `crc_top.bit` should be pre-filled -> **Program**. The board's DONE LED lights, the 7-segment display shows `0000` and the LEDs are off (except LD10/LD11 if you left `sw[15]` up).

## 6. Simulation results (Icarus Verilog run, same testbench you will run in Vivado)

| Test | Input | Expected | Actual | Result |
|---|---|---|---|---|
| 1 Generate | data `AA` | CRC `03FC` | `03FC` | PASS |
| 2 Check good frame | `AA 03FC` | remainder `0000`, valid=1, error=0 | `0000`, 1, 0 | PASS |
| 3 Data bit 0 flipped | `AB 03FC` | remainder != 0, error=1 | `8017`, error=1 | PASS |
| 4 CRC bit 0 flipped | `AA 03FD` | remainder != 0, error=1 | `8005`, error=1 | PASS |
| 5a | `00` | `0000` (golden model) | `0000` | PASS |
| 5b | `FF` | `0202` | `0202` | PASS |
| 5c | `55` | `01FE` | `01FE` | PASS |
| 5d | `A5` | `03DE` | `03DE` | PASS |
| 5 checker | each of the above + its CRC | `0000` | `0000` | PASS (all 5) |
| 6 Exhaustive | 256 messages x (8 data + 16 CRC single-bit errors) = 6144 errors | 0 missed | 0 missed | PASS |
| 7 Options on | transpose+complement of data and CRC, 256 messages | generator matches independent model, good frames give 0, corrupted frames non-zero | all match | PASS |

The "golden model" in the testbench uses a different algorithm (byte placed in the top of a 16-bit register, then 8 shift/XOR steps), so it is
an independent cross-check of the RTL, and Test 1 uses the number printed in the Lattice document.

Board-level testbench (`crc_top_tb.v`): 24 checks pass (bounce on press and release; an 8 ms button hold triggers GENERATE exactly once; display decoded from the multiplexed segments).

## 7. Hardware testing on the Basys 3

Reminder: these are the values the *simulation* produces; whether the physical board agrees is your test.
Set switches as the hex word shown (SW15 is the left-most). Press each button, release it, then read the display and LEDs.

Start every session with btnD (reset) -> display `0000`.

| # | Test | Switch input (16-bit hex) | Button operation | Expected display | Expected LEDs |
|---|---|---|---|---|---|
| 1 | Generate CRC of AA | `00AA` (SW7,5,3,1 up) | btnC | `03FC` | LD13 on; LD7..0 = 1010 1010; others off |
| 2 | Good frame check | `00AA` (unchanged) | btnU | `0000` | LD15 (VALID) on, LD14 off, LD13 on, LD12 on |
| 3 | Data bit 3 flipped | `8CAA` (SW15, SW11, SW10 up + AA) | btnU | `80A3` | LD14 (ERROR) on, LD15 off, LD11 on, LD7..0 = 1010 0010 (`A2`) |
| 3b | See what arrived | `8CAA` | hold btnR | `A2AA` | LD9 on |
| 4 | CRC bit 5 flipped | `D4AA` (SW15, SW14, SW12, SW10 up + AA) | btnU | `80C3` | LD14 on, LD10 on |
| 4b | See received CRC | `D4AA` | hold btnL | `03DC` | LD8 on |
| 5 | Recover: valid again | `00AA` (error switches down) | btnU | `0000` | LD15 on, LD14 off |
| 6 | New message 55 | `0055` | btnC, then btnU | `01FE`, then `0000` | LD13 on; after btnU LD15 on |
| 7 | Message A5, CRC bit 0 flipped | `00A5` -> btnC (`03DE`); then `C0A5` (SW15, SW14 up, index 0) -> btnU | see left | `8005` | LD14 on, LD10 on |
| 8 | Message FF | `00FF` | btnC, then btnU | `0202`, then `0000` | LD15 on |
| 9 | Message 00, data bit 7 flipped | `0000` -> btnC (`0000`); then `9C00` (SW15, SW12, SW11, SW10 up: index 7) -> btnU | see left | `8A03` | LD14 on, LD11 on, LD7 on only |
| 10 | Check before generate is ignored | after btnD reset | btnU | `0000` | all status LEDs off |

Rule of thumb for the demonstration: **the CRC is `0000` remainder only when nothing was corrupted**. Any single flipped bit
(you can try all 24 positions) gives a non-zero remainder and LD14.

### Troubleshooting
| Symptom | Likely cause | Fix |
|---|---|---|
| Vivado errors "port ... not found / no such port" during implementation | XDC port names differ from `crc_top` ports | Port names must be exactly `clk, sw[15:0], btnC, btnU, btnL, btnR, btnD, led[15:0], seg[6:0], dp, an[3:0]`; keep the XDC from this project |
| "Unconstrained ports" or "no IO standard" warnings | XDC not added or still commented | Confirm `basys3_master.xdc` is listed under *Constraints* and pin lines do not start with `#` |
| Display shows all segments dark | `an` or `seg` not mapped, or wrong top module | Check the 12 display lines in the XDC; confirm crc_top is the synthesis top |
| Digits dim or flicker | Refresh too slow/fast | `refresh_cnt[17:16]` gives ~190 Hz; if you changed it, restore it |
| Digit shapes wrong (e.g. 6 looks like b) | Segment order or polarity | `seg = {g,f,e,d,c,b,a}` active low, `seg[0]` = CA; do not invert |
| Each press does several operations | Debounce not in path, or DEBOUNCE_MS = 0 | Keep `DEBOUNCE_MS = 10` on hardware |
| Button seems ignored | Held < 10 ms or btnU pressed before btnC | Press firmly for a moment; generate first |
| CRC for AA is not 03FC | Wrong polynomial/params, or message switches wrong | Confirm sw[7:0] = 10101010 and parameters in `crc_top.v` are the defaults |
| Hardware Manager shows no device | Cable/driver/power | Power switch ON, JP1 on JTAG, re-plug USB, install Digilent cable drivers (re-run Vivado installer "Install Cable Drivers"), try another USB port |
| Nothing happens after power cycle | The FPGA lost its configuration | JTAG programming is volatile; re-program, or write to QSPI flash (Tools -> *Add Configuration Memory Device*) |

## 8. XDC notes
* Every pin line is taken from the official Digilent file (https://github.com/Digilent/digilent-xdc, `Basys-3-Master.xdc`), with the leading `#` removed,
  only for the 50 pins this design uses (clk 1, switches 16, LEDs 16, segments 7, dp 1, anodes 4, buttons 5).
* `create_clock -period 10.00` declares the 100 MHz clock on pin W5.
* To use another peripheral later, open `Basys-3-Master.xdc` from Digilent, uncomment the lines you need and rename the `get_ports` entries to match your top-level ports. Never change the `PACKAGE_PIN` values.
* `btnR` is used (display view), so all five buttons are constrained.

## 9. CRC theory for the demonstration and viva

1. **What is CRC?** A short check value (here 16 bits) computed from a message by treating the message as a very long binary number and finding the remainder after dividing it by a fixed polynomial, using XOR arithmetic.
2. **Why needed?** Wires, radio links and memories add noise; flipped bits must be detected cheaply. CRC detects all single-bit errors, all double-bit errors within its range, all odd numbers of flipped bits when the polynomial has factor (x+1), and all burst errors up to the CRC length, with almost no hardware.
3. **Modulo-2 division:** like long division, but every "subtract" is an XOR and there are no borrows or carries. At each step if the leading bit is 1 you XOR the polynomial under it; if 0 you just shift.
4. **Why XOR rather than subtraction?** Arithmetic is done over GF(2): coefficients are 0 or 1 and 1+1 = 0, so addition and subtraction are the same operation (XOR). That removes carries (fast in hardware) and makes every step reversible: this is what makes "message + CRC leaves remainder 0".
5. **Generator polynomial:** a binary number such as `1 1000 0000 0000 0101` = x^16 + x^15 + x^2 + 1 (0x8005 with the x^16 term implicit). Its choice decides which errors are detected.
6. **Generator internals:** 16-bit register starting at 0. For each message bit from the MSB: XOR the bit with the register's top bit; shift left; if that XOR was 1, XOR the register with 0x8005. After 8 bits the register is the CRC (dry run in section 2).
7. **Checker:** run the received message and its CRC through the same process. Zero = every bit consistent; non-zero = something changed. Limit: CRC detects but does not correct, and a rare error pattern that is a multiple of the polynomial would go unnoticed.
8. **How Verilog meets the board:** `crc_top` is the only module whose ports are real pins (XDC maps `sw`, `btn*`, `led`, `seg`, `an`, `clk`). Buttons go through `debounce`, the CRC modules work on internal buses, and `seven_segment_display` time-multiplexes the four digits so one 7-bit segment bus can show four digits.
9. **Whole system from input to output:** switches -> btnC -> generator -> CRC register -> display; error switches choose a bit to flip in the stored frame; btnU -> checker -> remainder -> display and VALID/ERROR LEDs.

### Abstract
This project implements a parameterised CRC-16 generator and checker (polynomial 0x8005) in Verilog, modelled on Lattice RD1105, and demonstrates them on a Basys 3 FPGA board. A user enters an 8-bit message on slide switches, generates its 16-bit CRC, displays it in hexadecimal, injects a single-bit error into the data or CRC, and sees the checker flag the corrupted frame on LEDs and the display.

### Objectives
Understand CRC and modulo-2 division; implement synthesisable generator/checker modules; verify against the reference test vector AA -> 03FC; build a practical hardware interface with debounce and display multiplexing; demonstrate error detection.

### Working principle
Section 2 (maths and dry runs) and section 9 items 6-9.

### Hardware requirements
Digilent Basys 3 (Artix-7 XC7A35T-1CPG236C), micro-USB cable, PC.

### Software requirements
Xilinx Vivado (WebPACK/ML Standard edition is enough for this device) with Digilent cable drivers.

### Expected results
Table in section 7 (simulation-derived values; confirm on hardware).

### Applications
Ethernet, USB, SD cards, storage, serial protocols, firmware integrity checks, wireless packets.

### Conclusion
A CRC generator/checker was built from first principles, verified against the published reference value and exhaustively against all single-bit errors in simulation, and packaged with a switch/button/LED/display interface for the Basys 3.

### Possible enhancements
Serial (UART) input of longer messages with a streaming CRC; selectable polynomials (CRC-8, CRC-16-CCITT, CRC-32) with switches; automatic random error injection; multi-byte frames; add initial value/reflection options for standard CRC variants; LFSR-based bit-serial generator to save logic; on-board self-test.

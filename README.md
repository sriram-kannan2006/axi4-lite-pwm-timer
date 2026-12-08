# AXI4-Lite Timer + 4-Channel PWM Controller (Verilog)

A memory-mapped **timer and PWM peripheral** with an **AMBA AXI4-Lite** slave interface, the kind of block found in every Arm Cortex-M / Cortex-A microcontroller and SoC. The CPU programs it through registers to generate periodic interrupts and PWM signals (motor control, LED dimming, servo control).

It is verified with a **self-checking testbench** (AXI4-Lite master BFM plus PWM duty-cycle measurement): **31/31 checks pass**.

---

## Block diagram

```
                +-------------------------------------------------------------+
                |                       axi_pwm_timer                         |
   AXI4-Lite    |  +------------------+    +-------------+                    |
   AW channel ->|  |                  |    |  Register   |    +-----------+   |
   W  channel ->|  | axi_lite_slave_if|<-->|   file      |--->|  timer    |---|--> irq
   B  channel <-|  |  (AW/W in any    |    | CTRL STATUS |    | prescaler |   |
   AR channel ->|  |   order, WSTRB,  |    | PRESC LOAD  |    | 32-bit    |   |
   R  channel <-|  |   OKAY/SLVERR)   |    | PERIOD DUTY |    | down-cnt  |   |
                |  +------------------+    +-------------+    +-----------+   |
                |                                 |          +-------------+  |
                |                                 +--------->| pwm (4 ch)  |--|--> pwm_out[3:0]
                |                                            | shadow regs |  |
                |                                            +-------------+  |
                +-------------------------------------------------------------+
```

## Features
- **AXI4-Lite slave** with all 5 channels (AW, W, B, AR, R)
  - Write address and data can arrive **in any order** (an AXI requirement)
  - **WSTRB** byte-enable support
  - **SLVERR** response for unmapped addresses and writes to read-only registers
- **32-bit timer**: 16-bit prescaler, one-shot and **auto-reload** (periodic) modes
- **Interrupt**: sticky flag with **write-1-to-clear**, plus an interrupt enable
- **4-channel PWM**: shared 16-bit period, independent duty per channel, 0–100%
- **Glitch-free updates**: new period and duty values go into **shadow registers** and take effect only at the next period boundary, as in commercial MCU timers

## Register map

| Offset | Name | Access | Description |
|---|---|---|---|
| 0x00 | CTRL | RW | [0] timer_en, [1] auto_reload, [2] irq_en, [7:4] pwm_ch_en |
| 0x04 | STATUS | R / W1C | [0] timer interrupt flag |
| 0x08 | PRESCALER | RW | timer counts once every (PRESCALER + 1) clocks |
| 0x0C | LOAD | RW | timer start / reload value |
| 0x10 | VALUE | R | current timer count |
| 0x14 | PWM_PERIOD | RW | PWM period in clocks |
| 0x18–0x24 | PWM_DUTY0..3 | RW | high time of each channel in clocks |

## Project structure
```
rtl/axi_lite_slave_if.v   AXI4-Lite slave protocol engine
rtl/timer.v               Prescaled 32-bit down counter
rtl/pwm.v                 4-channel PWM with shadow registers
rtl/axi_pwm_timer.v       Top level: register file + integration
tb/tb_axi_pwm_timer.v     Self-checking testbench
cadence/                  Xcelium run script, file list, Genus synthesis script
docs/                     Waveforms and synthesis report
```

## Verification

| # | Test | Checks |
|---|---|---|
| 1 | Reset values | Registers, outputs and IRQ after reset |
| 2 | Register R/W | Write and read back, OKAY responses |
| 3 | WSTRB | Partial (byte-lane) writes |
| 4 | SLVERR | Invalid address read/write, write to read-only VALUE |
| 5 | Out-of-order AW/W | Data sent 5 cycles before the address |
| 6 | One-shot timer | Exact interrupt latency, stop at 0, W1C clear, no repeat |
| 7 | Auto-reload timer | 4 periodic interrupts serviced by an "ISR" |
| 8 | Prescaler | Count rate = clk / (PRESCALER + 1) |
| 9 | PWM duty | 25 / 50 / 75 / 100 % measured over 10 periods |
| 10 | PWM control | 0 % duty, channel disable, independence |
| 11 | Shadow update | A duty change mid-period is applied cleanly at the next period |

**Result: ALL TESTS PASSED (31 checks)**

![PWM waveform](docs/wave_pwm.png)
![Timer waveform](docs/wave_timer.png)

## Synthesis (Yosys, generic gates)
About **1,800 cells**, including **374 flip-flops**. See `docs/synth_stat.txt`.

## How to run
```bash
iverilog -g2012 -o sim tb/tb_axi_pwm_timer.v rtl/*.v
vvp sim
gtkwave axi_pwm_timer.vcd
```
**Cadence Xcelium / SimVision (college lab):**
```bash
cd cadence
./run_xrun.sh          # batch run, prints PASS/FAIL
./run_xrun.sh gui      # SimVision waveform viewer
```
**Cadence Genus synthesis:** edit the library path in `cadence/genus_synth.tcl`, then run `genus -f genus_synth.tcl`. It writes area, timing, power and gate reports, plus the gate-level netlist, into `cadence/reports/`.

**EDA Playground:** paste the testbench on the left and all `rtl/*.v` files on the right, select Icarus Verilog 12, then click Run.

## Future work
- Input capture and compare modes, dead-time insertion for motor-driver PWM
- Center-aligned (up/down) PWM
- UVM testbench with functional coverage
- Integration with an Arm Cortex-M0 DesignStart system and a bare-metal C driver

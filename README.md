# Balance Beam: issue 4 branch (demo build)

This branch (`syed/issue4-integral`) is the build used for the demo, on the original Nexys 4 (`xc7a100tcsg324-1`, top `BBa`). It builds on the issue 5 work (median filter and stuck ball bump) and adds the items below.

## What changed

* **Integral term is back (issue 4), with anti windup.** sw14 turns it on. It only adds up when the ball is within 3 cm of the target, moving less than 0.5 cm per sample, more than 0.6 cm off (one sensor step), the bump is not running, and the output is not pinned at the clamp. It is cleared past 6 cm, when sw14 goes down, and on BTNC, and capped at 2,000 PWM ticks.
* **Breakaway I mode (sw7).** Raises the cap to 6,000 for a ball stuck by friction, halves the stored push while the ball rolls, and clears it when the ball crosses the target. Off by default.
* **Smoothed position and quieter servo.** Median of 3 pings, then the position moves 1/4 of the way each sample unless the jump is over 1.5 cm. The D term averages the last two changes and ignores changes under 2 mm, and the servo only moves for changes of 2.5 us or more. This stopped the servo buzzing at rest. sw10 up turns it all off to compare.
* **Level trim.** The PID works around 149,250 (the beam's measured level) with a clamp of plus or minus 10,000.
* **Stronger bump.** A ball still for about 0.5 s more than 1.5 cm off gets a 20,000 tilt toward center for about 180 ms.
* **Manual servo and hex echo count (grading tiers 1 and 2).** sw15 up: sw6:1 set the pulse directly from 1.0 ms to about 2.0 ms, and the 7 segment shows the raw echo count in hex.
* **UART test commands** at 9600 baud: `r`/`l` move target, `c` center, `b`/`n` breakaway on/off, `0` to `3` pick Kd, `k` back to switches, `4` to `7` pick Ki, `j` back to switches.
* **Nexys 4 constraints:** `Balance Beam.srcs/constrs_1/new/BBa_Nexys4.xdc` (servo JA1, Echo JB1, Trig JB2) plus `vga_cdc.xdc`. `Lab7_A7.xdc` is for the Nexys A7 only.
* **New:** `scripts/build_nexys4.tcl` (one command build) and `tools/beam_live.py` (live plot over USB).

## Controls

| Control | Does |
|---------|------|
| sw15 up | Manual servo from sw6:1, display shows echo count in hex |
| sw14 up | Integral term on |
| sw13 up | Bump off |
| sw12:11 | Ki x1, x2, x4, x8 |
| sw10 up | Old D term (no smoothing or deadband) |
| sw9:8 | Kd 90, 110, 130, 150 (over 256) |
| sw7 up | Breakaway I mode |
| sw0 up | BTNL / BTNR move the target 1 cm |
| BTNC | Recalibrate (about 9 s) and clear the controller |

For the demo: all switches down except sw14 up, ball in the tube, press BTNC.

LEDs: LD0 I on, LD1 I adding, LD2 I held, LD3 I capped, LD4 bump, LD7 centered.

## Results on the beam

Within 0.1 to 0.3 cm of the target at rest, no servo jitter, 4 to 10 cm overshoot after a push from one end, settles in about 7 s.

## Build

From the repo folder, with Vivado on the path:

```
vivado -mode batch -source scripts/build_nexys4.tcl
```

It opens `Balance Beam.xpr`, switches the part to the Nexys 4, turns on `BBa_Nexys4.xdc` and `vga_cdc.xdc`, turns off `Lab7_A7.xdc`, upgrades the clock wizard IP, and builds. The bitstream lands in `Balance Beam.runs/impl_1/BBa.bit`. Then program it from Hardware Manager.

## Live view

```
pip install pyserial matplotlib
python tools/beam_live.py COM3
```

Or double click `tools/Beam Live View.bat`. Use the board's COM port from Device Manager. Close the UART graph app first, since only one program can open the port.

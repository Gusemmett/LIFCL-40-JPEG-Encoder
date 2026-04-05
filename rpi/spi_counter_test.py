#!/usr/bin/env python3
"""Send 0-63 over SPI, showing each value on FPGA LEDs."""

import spidev
import time

spi = spidev.SpiDev()
spi.open(0, 0)
spi.max_speed_hz = 500000
spi.mode = 0

print("Counting 0-63 on LEDs...")
for i in range(64):
    spi.xfer2([i, 0x00])
    print(f"  {i:3d}  (0b{i:08b})")
    time.sleep(0.1)

print("Done.")
spi.close()

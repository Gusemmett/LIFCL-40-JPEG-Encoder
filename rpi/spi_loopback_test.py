#!/usr/bin/env python3
"""SPI loopback test for LIFCL-40 FPGA.

Sends a byte over SPI, reads the echo back in the same transaction.
The FPGA SPI slave captures the first byte and shifts it back during
the second byte (dummy 0x00).

Wiring (RPI -> FPGA J17 PMOD):
  RPI pin 23 (SCLK)  -> J17 pin 1
  RPI pin 19 (MOSI)  -> J17 pin 2
  RPI pin 21 (MISO)  -> J17 pin 3
  RPI pin 24 (CE0)   -> J17 pin 4
  RPI pin 6  (GND)   -> J17 pin 5
"""

import spidev
import time
import sys

spi = spidev.SpiDev()
spi.open(0, 0)          # bus 0, device 0 (CE0)
spi.max_speed_hz = 500000  # 500 kHz - conservative start
spi.mode = 0             # CPOL=0, CPHA=0

test_bytes = [0xA5, 0x3C, 0xFF, 0x00, 0x55, 0x01, 0x80, 0x42]

print("SPI Loopback Test")
print("=" * 40)

passed = 0
failed = 0

for tx in test_bytes:
    # Send byte + dummy byte to read echo
    result = spi.xfer2([tx, 0x00])
    echo = result[1]

    if echo == tx:
        print(f"  PASS: sent 0x{tx:02X}, got 0x{echo:02X}")
        passed += 1
    else:
        print(f"  FAIL: sent 0x{tx:02X}, got 0x{echo:02X}")
        failed += 1

    time.sleep(0.05)

print("=" * 40)
print(f"Results: {passed} passed, {failed} failed")

spi.close()
sys.exit(0 if failed == 0 else 1)

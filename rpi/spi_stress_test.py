#!/usr/bin/env python3
"""Stress test: write 255 bytes, read them all back."""

import spidev
import time

spi = spidev.SpiDev()
spi.open(0, 0)
spi.max_speed_hz = 500000
spi.mode = 0

CMD_WRITE  = 0x01
CMD_READ   = 0x02
CMD_STATUS = 0x03

# Generate 255 test bytes (0x00 to 0xFE)
test_data = list(range(255))

print(f"Writing {len(test_data)} bytes...")
spi.xfer2([CMD_WRITE, len(test_data)] + test_data)
time.sleep(0.01)

# Check status
result = spi.xfer2([CMD_STATUS, 0x00])
count = result[1]
print(f"STATUS: {count} bytes stored (expected 255)")
time.sleep(0.01)

# Read back
print(f"Reading {len(test_data)} bytes...")
result = spi.xfer2([CMD_READ, len(test_data)] + [0x00] * len(test_data))
read_back = result[2:]

# Compare
errors = 0
for i, (tx, rx) in enumerate(zip(test_data, read_back)):
    if tx != rx:
        print(f"  MISMATCH [{i}]: sent 0x{tx:02X}, got 0x{rx:02X}")
        errors += 1

if errors == 0:
    print(f"PASS: all {len(test_data)} bytes match")
else:
    print(f"FAIL: {errors} mismatches out of {len(test_data)}")

# Status after read
time.sleep(0.01)
result = spi.xfer2([CMD_STATUS, 0x00])
print(f"STATUS after read: {result[1]} bytes (expected 0)")

spi.close()

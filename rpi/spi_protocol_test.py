#!/usr/bin/env python3
"""Test the SPI command protocol: WRITE, READ, STATUS."""

import spidev
import time

spi = spidev.SpiDev()
spi.open(0, 0)
spi.max_speed_hz = 500000
spi.mode = 0

CMD_WRITE  = 0x01
CMD_READ   = 0x02
CMD_STATUS = 0x03

def spi_write(data):
    """Write data bytes to FPGA buffer."""
    spi.xfer2([CMD_WRITE, len(data)] + list(data))

def spi_read(length):
    """Read bytes from FPGA buffer."""
    result = spi.xfer2([CMD_READ, length] + [0x00] * length)
    return result[2:]  # skip cmd and length echo positions

def spi_status():
    """Get number of bytes stored in FPGA buffer."""
    result = spi.xfer2([CMD_STATUS, 0x00])
    return result[1]

print("SPI Protocol Test")
print("=" * 40)

# Test 1: Write 5 bytes
test_data = [0xDE, 0xAD, 0xBE, 0xEF, 0x42]
print(f"WRITE: {[f'0x{b:02X}' for b in test_data]}")
spi_write(test_data)
time.sleep(0.01)

# Test 2: Check status
count = spi_status()
print(f"STATUS: {count} bytes stored (expected {len(test_data)})")
time.sleep(0.01)

# Test 3: Read back
read_back = spi_read(len(test_data))
print(f"READ:  {[f'0x{b:02X}' for b in read_back]}")

# Verify
passed = (read_back == test_data)
print(f"\nRound-trip: {'PASS' if passed else 'FAIL'}")

if not passed:
    for i, (tx, rx) in enumerate(zip(test_data, read_back)):
        status = "ok" if tx == rx else "MISMATCH"
        print(f"  [{i}] sent 0x{tx:02X}, got 0x{rx:02X} {status}")

# Test 4: Status should be 0 after read
time.sleep(0.01)
count = spi_status()
print(f"STATUS after read: {count} bytes (expected 0)")

print("=" * 40)
spi.close()

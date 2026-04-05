#!/usr/bin/env python3
"""Test row-to-block reordering through the FPGA row buffer.

Sends a 16x8 pixel image in row order, reads it back in 8x8 block order.
Each pixel has R = row*16+col, G = R+100, B = R+200 (mod 256).
"""

import spidev
import time

spi = spidev.SpiDev()
spi.open(0, 0)
spi.max_speed_hz = 500000
spi.mode = 0

CMD_WRITE  = 0x01
CMD_READ   = 0x02
CMD_STATUS = 0x03

IMG_W = 16
IMG_H = 8
TOTAL_BYTES = IMG_W * IMG_H * 3  # 384

def spi_write_16bit_len(data):
    """Write with 2-byte length prefix."""
    length = len(data)
    spi.xfer2([CMD_WRITE, (length >> 8) & 0xFF, length & 0xFF] + list(data))

def spi_read_16bit_len(length):
    """Read with 2-byte length prefix. Extra turnaround byte for SPI latency."""
    result = spi.xfer2([CMD_READ, (length >> 8) & 0xFF, length & 0xFF] + [0x00] * (length + 1))
    return result[4:]  # skip cmd + 2 length bytes + 1 turnaround

# Build test image in row order
print(f"Building {IMG_W}x{IMG_H} test image...")
image_bytes = []
for row in range(IMG_H):
    for col in range(IMG_W):
        r = (row * IMG_W + col) & 0xFF
        g = (r + 100) & 0xFF
        b = (r + 200) & 0xFF
        image_bytes.extend([r, g, b])

print(f"Sending {len(image_bytes)} bytes in row order...")
spi_write_16bit_len(image_bytes)

# Wait for buffer to process
time.sleep(0.1)

# Read back in block order
print(f"Reading {TOTAL_BYTES} bytes back (should be block order)...\n")
result = spi_read_16bit_len(TOTAL_BYTES)

# Print and verify blocks
errors = 0
idx = 0
for block in range(IMG_W // 8):
    print(f"=== Block {block} (cols {block*8}-{block*8+7}) ===")
    for pixel_row in range(8):
        row_pixels = []
        for pixel_col in range(8):
            col = block * 8 + pixel_col
            row = pixel_row
            expected_r = (row * IMG_W + col) & 0xFF
            expected_g = (expected_r + 100) & 0xFF
            expected_b = (expected_r + 200) & 0xFF

            got_r = result[idx]
            got_g = result[idx + 1]
            got_b = result[idx + 2]

            ok = (got_r == expected_r and got_g == expected_g and got_b == expected_b)
            if not ok:
                errors += 1

            row_pixels.append(f"({got_r:3d},{got_g:3d},{got_b:3d})")
            idx += 3

        print(f"  row {pixel_row}: {' '.join(row_pixels)}")
    print()

print(f"{'PASS' if errors == 0 else 'FAIL'}: {128 - errors}/128 pixels correct, {errors} errors")
spi.close()

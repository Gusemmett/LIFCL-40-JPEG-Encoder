#!/usr/bin/env python3
"""Send a 1080p image through FPGA, get back YCbCr, compare to software reference."""

import spidev
import time
import sys

spi = spidev.SpiDev()
spi.open(0, 0)
spi.max_speed_hz = 2000000
spi.mode = 0

CMD_WRITE = 0x01
CMD_READ  = 0x02

IMG_W = 1920
IMG_H = 1080
ROWS_PER_CHUNK = 8
CHUNKS = IMG_H // ROWS_PER_CHUNK
CHUNK_PIXELS = IMG_W * ROWS_PER_CHUNK
CHUNK_BYTES = CHUNK_PIXELS * 3

# SPI transfer limit: 4093 bytes (4096 - 3 byte header)
# Use 3072 = 1024 pixels × 3 bytes (clean multiple of 3, under limit)
SPI_PIECE = 3072

def spi_write(data):
    """Write data in pieces, each as a separate WRITE command."""
    for i in range(0, len(data), SPI_PIECE):
        piece = data[i:i + SPI_PIECE]
        length = len(piece)
        spi.xfer2([CMD_WRITE, (length >> 8) & 0xFF, length & 0xFF] + list(piece))

def spi_read(total):
    """Read data in pieces, each as a separate READ command."""
    result = []
    remaining = total
    while remaining > 0:
        n = min(remaining, SPI_PIECE)
        raw = spi.xfer2([CMD_READ, (n >> 8) & 0xFF, n & 0xFF] + [0x00] * (n + 1))
        result.extend(raw[4:])  # skip cmd + 2 len + 1 turnaround
        remaining -= n
    return result

def rgb_to_ycbcr_sw(r, g, b):
    y  = (77 * r + 150 * g + 29 * b + 128) >> 8
    cb = (-43 * r - 85 * g + 128 * b + 32896) >> 8
    cr = (128 * r - 107 * g - 21 * b + 32896) >> 8
    return (min(255, max(0, y)), min(255, max(0, cb)), min(255, max(0, cr)))

# Generate gradient test image
print(f"Generating {IMG_W}x{IMG_H} gradient image...")
image = bytearray(IMG_W * IMG_H * 3)
for row in range(IMG_H):
    for col in range(IMG_W):
        idx = (row * IMG_W + col) * 3
        image[idx]     = col % 256
        image[idx + 1] = row % 256
        image[idx + 2] = (col + row) % 256

total_errors = 0
total_pixels = 0
max_diff = 0

print(f"Processing {CHUNKS} chunks of {ROWS_PER_CHUNK} rows each...")
t_start = time.time()

for chunk in range(CHUNKS):
    row_start = chunk * ROWS_PER_CHUNK
    byte_start = row_start * IMG_W * 3
    chunk_data = list(image[byte_start:byte_start + CHUNK_BYTES])

    spi_write(chunk_data)
    time.sleep(0.02)

    result = spi_read(CHUNK_BYTES)

    # Verify block-ordered YCbCr output
    idx = 0
    for block in range(IMG_W // 8):
        for pr in range(8):
            for pc in range(8):
                col = block * 8 + pc
                src_idx = (pr * IMG_W + col) * 3
                r, g, b = chunk_data[src_idx], chunk_data[src_idx+1], chunk_data[src_idx+2]
                exp_y, exp_cb, exp_cr = rgb_to_ycbcr_sw(r, g, b)

                got_y  = result[idx]
                got_cb = result[idx + 1]
                got_cr = result[idx + 2]

                diff = abs(got_y - exp_y) + abs(got_cb - exp_cb) + abs(got_cr - exp_cr)
                if diff > 0:
                    total_errors += 1
                    max_diff = max(max_diff, diff)
                    if total_errors <= 5:
                        print(f"  ERR chunk{chunk} blk{block}({pc},{pr}): "
                              f"Y={got_y}(exp {exp_y}) Cb={got_cb}(exp {exp_cb}) Cr={got_cr}(exp {exp_cr})")
                total_pixels += 1
                idx += 3

    if (chunk + 1) % 10 == 0 or chunk == 0:
        elapsed = time.time() - t_start
        pct = (chunk + 1) / CHUNKS * 100
        print(f"  Chunk {chunk+1}/{CHUNKS} ({pct:.0f}%, {elapsed:.1f}s)")

elapsed = time.time() - t_start
print(f"\nDone in {elapsed:.1f}s")
print(f"Total pixels: {total_pixels:,}")
print(f"Errors: {total_errors} (max diff: {max_diff})")
print(f"{'PASS' if total_errors == 0 else 'FAIL'}")

spi.close()

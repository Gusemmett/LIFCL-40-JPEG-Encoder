#!/usr/bin/env python3
"""Send a real 1080p image through the FPGA pipeline and save the YCbCr result.

Sends GUM_ON_BEACH_1080.png through the FPGA's row buffer + color converter,
reads back block-ordered YCbCr data, reassembles into a full image, and saves
individual channel images for blog visualization.

Requires: sudo rmmod spidev && sudo modprobe spidev bufsiz=65536
"""

import spidev
import time
import sys
import struct

try:
    from PIL import Image
except ImportError:
    print("Need Pillow: pip3 install Pillow")
    sys.exit(1)

# --- Config ---
IMG_PATH = "GUM_ON_BEACH_1080.png"  # passed as arg or default
OUT_DIR = "."
IMG_W = 1920
IMG_H = 1080
ROWS_PER_CHUNK = 8
CHUNKS = IMG_H // ROWS_PER_CHUNK
CHUNK_PIXELS = IMG_W * ROWS_PER_CHUNK
CHUNK_BYTES = CHUNK_PIXELS * 3
SPI_PIECE = 3072  # must be multiple of 3, under 4096

CMD_WRITE = 0x01
CMD_READ  = 0x02

spi = spidev.SpiDev()
spi.open(0, 0)
spi.max_speed_hz = 2000000
spi.mode = 0

def spi_write(data):
    for i in range(0, len(data), SPI_PIECE):
        piece = data[i:i + SPI_PIECE]
        length = len(piece)
        spi.xfer2([CMD_WRITE, (length >> 8) & 0xFF, length & 0xFF] + list(piece))

def spi_read(total):
    result = []
    remaining = total
    while remaining > 0:
        n = min(remaining, SPI_PIECE)
        raw = spi.xfer2([CMD_READ, (n >> 8) & 0xFF, n & 0xFF] + [0x00] * (n + 1))
        result.extend(raw[4:])
        remaining -= n
    return result

def rgb_to_ycbcr_sw(r, g, b):
    y  = (77 * r + 150 * g + 29 * b + 128) >> 8
    cb = (-43 * r - 85 * g + 128 * b + 32896) >> 8
    cr = (128 * r - 107 * g - 21 * b + 32896) >> 8
    return (min(255, max(0, y)), min(255, max(0, cb)), min(255, max(0, cr)))

# --- Load image ---
if len(sys.argv) > 1:
    IMG_PATH = sys.argv[1]

print(f"Loading {IMG_PATH}...")
img = Image.open(IMG_PATH).convert("RGB")
if img.size != (IMG_W, IMG_H):
    print(f"Resizing from {img.size} to {IMG_W}x{IMG_H}")
    img = img.resize((IMG_W, IMG_H), Image.LANCZOS)

pixels = list(img.getdata())  # list of (R,G,B) tuples

# --- Prepare output arrays ---
y_img  = Image.new("L", (IMG_W, IMG_H))
cb_img = Image.new("L", (IMG_W, IMG_H))
cr_img = Image.new("L", (IMG_W, IMG_H))
ycbcr_img = Image.new("RGB", (IMG_W, IMG_H))

y_data  = [0] * (IMG_W * IMG_H)
cb_data = [0] * (IMG_W * IMG_H)
cr_data = [0] * (IMG_W * IMG_H)

# --- Process through FPGA ---
print(f"Processing {CHUNKS} chunks through FPGA...")
t_start = time.time()
errors = 0

for chunk in range(CHUNKS):
    row_start = chunk * ROWS_PER_CHUNK

    # Build chunk data in row order
    chunk_data = []
    for r in range(ROWS_PER_CHUNK):
        for c in range(IMG_W):
            px = pixels[(row_start + r) * IMG_W + c]
            chunk_data.extend([px[0], px[1], px[2]])

    # Send to FPGA
    spi_write(chunk_data)
    time.sleep(0.02)

    # Read back YCbCr in block order
    result = spi_read(CHUNK_BYTES)

    # Reassemble from block order to raster order
    idx = 0
    for block in range(IMG_W // 8):
        for pr in range(8):
            for pc in range(8):
                col = block * 8 + pc
                row = row_start + pr
                linear = row * IMG_W + col

                y_data[linear]  = result[idx]
                cb_data[linear] = result[idx + 1]
                cr_data[linear] = result[idx + 2]

                # Verify against software
                px = pixels[linear]
                exp = rgb_to_ycbcr_sw(px[0], px[1], px[2])
                if (result[idx], result[idx+1], result[idx+2]) != exp:
                    errors += 1

                idx += 3

    if (chunk + 1) % 10 == 0 or chunk == 0:
        elapsed = time.time() - t_start
        pct = (chunk + 1) / CHUNKS * 100
        print(f"  Chunk {chunk+1}/{CHUNKS} ({pct:.0f}%, {elapsed:.1f}s)")

elapsed = time.time() - t_start
print(f"\nDone in {elapsed:.1f}s")
print(f"Errors: {errors} / {IMG_W * IMG_H}")

# --- Save output images ---
y_img.putdata(y_data)
cb_img.putdata(cb_data)
cr_img.putdata(cr_data)

# Composite YCbCr as false-color RGB for visualization
ycbcr_data = [(y_data[i], cb_data[i], cr_data[i]) for i in range(IMG_W * IMG_H)]
ycbcr_img.putdata(ycbcr_data)

y_img.save(f"{OUT_DIR}/GUM_ON_BEACH_Y.png")
cb_img.save(f"{OUT_DIR}/GUM_ON_BEACH_Cb.png")
cr_img.save(f"{OUT_DIR}/GUM_ON_BEACH_Cr.png")
ycbcr_img.save(f"{OUT_DIR}/GUM_ON_BEACH_YCbCr.png")

print(f"\nSaved:")
print(f"  {OUT_DIR}/GUM_ON_BEACH_Y.png   (luminance)")
print(f"  {OUT_DIR}/GUM_ON_BEACH_Cb.png  (blue chroma)")
print(f"  {OUT_DIR}/GUM_ON_BEACH_Cr.png  (red chroma)")
print(f"  {OUT_DIR}/GUM_ON_BEACH_YCbCr.png (false-color composite)")

spi.close()

#!/usr/bin/env python3
"""Generate reference data for the E2E pipeline testbench.

Reads the top-left 16x8 pixels from the test image (2 blocks of 8x8),
runs them through the hardware-accurate pipeline:
  RGB → YCbCr (BT.601 fixed-point) → DCT (ROM+MAC, >>>10) → Quantize

Outputs:
  e2e_dct_input.hex        — RGB bytes, one per line, 384 bytes
  e2e_dct_ref_{y,cb,cr}.hex — DCT coefficients, 16-bit signed hex
  e2e_quant_ref_{y,cb,cr}.hex — Quantized coefficients, 12-bit signed hex
"""

import math
from pathlib import Path

# Try loading the real image, fall back to synthetic
try:
    from PIL import Image
    img = Image.open(Path(__file__).parent / "../test_images/GUM_ON_BEACH_1080.png")
    img = img.convert("RGB")
    # Crop top-left 16x8
    pixels = []
    for row in range(8):
        for col in range(16):
            r, g, b = img.getpixel((col, row))
            pixels.append((r, g, b))
    print(f"Loaded real image, cropped 16x8 from top-left")
except ImportError:
    # Synthetic: horizontal gradient with color variation
    print("PIL not available, using synthetic image")
    pixels = []
    for row in range(8):
        for col in range(16):
            r = min(255, row * 28 + col * 8)
            g = min(255, row * 20 + col * 4 + 30)
            b = min(255, row * 12 + col * 12 + 60)
            pixels.append((r, g, b))

IMG_WIDTH = 16
NUM_ROWS = 8
NUM_BLOCKS = IMG_WIDTH // 8  # = 2

# ---------------------------------------------------------------
# Write RGB input file (byte per line, hex)
# Row-major order: R0,G0,B0, R1,G1,B1, ...
# ---------------------------------------------------------------
rgb_bytes = []
for r, g, b in pixels:
    rgb_bytes.extend([r, g, b])

with open(Path(__file__).parent / "e2e_dct_input.hex", "w") as f:
    for byte in rgb_bytes:
        f.write(f"{byte:02x}\n")

print(f"Wrote {len(rgb_bytes)} RGB bytes to e2e_dct_input.hex")

# ---------------------------------------------------------------
# Color convert: same as color_convert.v
# ---------------------------------------------------------------
def color_convert(r, g, b):
    y_full  =  77 * r + 150 * g +  29 * b + 128
    cb_full = -43 * r -  85 * g + 128 * b + 32896
    cr_full = 128 * r - 107 * g -  21 * b + 32896

    def clamp(val):
        shifted = val >> 8
        if shifted < 0: return 0
        if shifted > 255: return 255
        return shifted

    return clamp(y_full), clamp(cb_full), clamp(cr_full)

# Convert all pixels
ycbcr = [color_convert(r, g, b) for r, g, b in pixels]

print("\nFirst 8 pixels RGB → YCbCr:")
for i in range(8):
    r, g, b = pixels[i]
    y, cb, cr = ycbcr[i]
    print(f"  ({r:3d},{g:3d},{b:3d}) → Y={y:3d} Cb={cb:3d} Cr={cr:3d}")

# ---------------------------------------------------------------
# Reorder into 8x8 blocks (same as row_buffer.v)
# Block order: block 0 (cols 0-7), block 1 (cols 8-15)
# Within each block: row 0 col 0..7, row 1 col 0..7, ...
# ---------------------------------------------------------------
blocks_y  = [[] for _ in range(NUM_BLOCKS)]
blocks_cb = [[] for _ in range(NUM_BLOCKS)]
blocks_cr = [[] for _ in range(NUM_BLOCKS)]

for blk in range(NUM_BLOCKS):
    for row in range(8):
        for col in range(8):
            pixel_idx = row * IMG_WIDTH + blk * 8 + col
            y, cb, cr = ycbcr[pixel_idx]
            blocks_y[blk].append(y)
            blocks_cb[blk].append(cb)
            blocks_cr[blk].append(cr)

# ---------------------------------------------------------------
# DCT: hardware-accurate ROM+MAC with >>>10
# ---------------------------------------------------------------
def make_rom():
    rom = [0] * 64
    for k in range(8):
        ck = 1.0 / math.sqrt(2) if k == 0 else 1.0
        for n in range(8):
            rom[k*8+n] = int(round((ck/2.0) * math.cos(math.pi*(2*n+1)*k/16.0) * 1024.0))
    return rom

rom = make_rom()

def hw_dct_1d(inp, rom):
    """1D DCT matching hardware: multiply-accumulate then arithmetic right shift by 10."""
    out = [0] * 8
    for k in range(8):
        acc = 0
        for j in range(8):
            acc += inp[j] * rom[k*8+j]
        # Python >> is arithmetic for negative numbers
        out[k] = acc >> 10
    return out

def hw_dct_2d(block_64):
    """Full 2D DCT matching hardware: row pass then column pass."""
    # Level shift
    shifted = [v - 128 for v in block_64]

    # Row pass
    intermediate = [0] * 64
    for r in range(8):
        row_in = shifted[r*8:(r+1)*8]
        row_out = hw_dct_1d(row_in, rom)
        for k in range(8):
            intermediate[r*8+k] = row_out[k]

    # Column pass
    output = [0] * 64
    for c in range(8):
        col_in = [intermediate[r*8+c] for r in range(8)]
        col_out = hw_dct_1d(col_in, rom)
        for k in range(8):
            output[k*8+c] = col_out[k]

    return output

# Compute DCT for each block
dct_y  = []
dct_cb = []
dct_cr = []

for blk in range(NUM_BLOCKS):
    dy  = hw_dct_2d(blocks_y[blk])
    dcb = hw_dct_2d(blocks_cb[blk])
    dcr = hw_dct_2d(blocks_cr[blk])
    dct_y.extend(dy)
    dct_cb.extend(dcb)
    dct_cr.extend(dcr)

    print(f"\nBlock {blk} DCT Y (first row): {dy[:8]}")
    print(f"Block {blk} DCT Cb (first row): {dcb[:8]}")
    print(f"Block {blk} DCT Cr (first row): {dcr[:8]}")

# ---------------------------------------------------------------
# Write reference files — separate file per channel for $readmemh
# ---------------------------------------------------------------
def to_hex16(val):
    """Convert signed int to 16-bit hex (two's complement)."""
    if val < 0:
        val = val + 65536
    return f"{val & 0xFFFF:04x}"

base = Path(__file__).parent
for name, data in [("y", dct_y), ("cb", dct_cb), ("cr", dct_cr)]:
    with open(base / f"e2e_dct_ref_{name}.hex", "w") as f:
        for val in data:
            f.write(f"{to_hex16(val)}\n")

print(f"\nWrote {len(dct_y)} coefficients per channel to e2e_dct_ref_{{y,cb,cr}}.hex")

# ---------------------------------------------------------------
# Quantization: hardware-accurate multiply-by-reciprocal
# ---------------------------------------------------------------
luma_q = [
    16, 11, 10, 16, 24, 40, 51, 61,
    12, 12, 14, 19, 26, 58, 60, 55,
    14, 13, 16, 24, 40, 57, 69, 56,
    14, 17, 22, 29, 51, 87, 80, 62,
    18, 22, 37, 56, 68,109,103, 77,
    24, 35, 55, 64, 81,104,113, 92,
    49, 64, 78, 87,103,121,120,101,
    72, 92, 95, 98,112,100,103, 99,
]
chroma_q = [
    17, 18, 24, 47, 99, 99, 99, 99,
    18, 21, 26, 66, 99, 99, 99, 99,
    24, 26, 56, 99, 99, 99, 99, 99,
    47, 66, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
]

luma_recip   = [round(65536 / q) for q in luma_q]
chroma_recip = [round(65536 / q) for q in chroma_q]

def hw_quantize(coeff, recip):
    a = abs(coeff)
    prod = a * recip
    qabs = (prod + 32768) >> 16
    return -qabs if coeff < 0 else qabs

quant_y  = [hw_quantize(dct_y[i],  luma_recip[i % 64])   for i in range(len(dct_y))]
quant_cb = [hw_quantize(dct_cb[i], chroma_recip[i % 64]) for i in range(len(dct_cb))]
quant_cr = [hw_quantize(dct_cr[i], chroma_recip[i % 64]) for i in range(len(dct_cr))]

for blk in range(NUM_BLOCKS):
    s = blk * 64
    print(f"\nBlock {blk} Quant Y (first row): {quant_y[s:s+8]}")
    print(f"Block {blk} Quant Cb (first row): {quant_cb[s:s+8]}")
    print(f"Block {blk} Quant Cr (first row): {quant_cr[s:s+8]}")

def to_hex12(val):
    """Convert signed int to 12-bit hex (two's complement)."""
    if val < 0:
        val = val + 4096
    return f"{val & 0xFFF:03x}"

for name, data in [("y", quant_y), ("cb", quant_cb), ("cr", quant_cr)]:
    with open(base / f"e2e_quant_ref_{name}.hex", "w") as f:
        for val in data:
            f.write(f"{to_hex12(val)}\n")

print(f"\nWrote {len(quant_y)} quantized coefficients per channel to e2e_quant_ref_{{y,cb,cr}}.hex")

# ---------------------------------------------------------------
# Zigzag reorder
# ---------------------------------------------------------------
zigzag_order = [
     0,  1,  8, 16,  9,  2,  3, 10,
    17, 24, 32, 25, 18, 11,  4,  5,
    12, 19, 26, 33, 40, 48, 41, 34,
    27, 20, 13,  6,  7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36,
    29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46,
    53, 60, 61, 54, 47, 55, 62, 63,
]

def apply_zigzag(block_64):
    return [block_64[zigzag_order[i]] for i in range(64)]

zz_y  = []
zz_cb = []
zz_cr = []

for blk in range(NUM_BLOCKS):
    s = blk * 64
    zz_y.extend(apply_zigzag(quant_y[s:s+64]))
    zz_cb.extend(apply_zigzag(quant_cb[s:s+64]))
    zz_cr.extend(apply_zigzag(quant_cr[s:s+64]))

for blk in range(NUM_BLOCKS):
    s = blk * 64
    print(f"\nBlock {blk} Zigzag Y (first 16): {zz_y[s:s+16]}")
    print(f"Block {blk} Zigzag Cb (first 16): {zz_cb[s:s+16]}")
    print(f"Block {blk} Zigzag Cr (first 16): {zz_cr[s:s+16]}")

for name, data in [("y", zz_y), ("cb", zz_cb), ("cr", zz_cr)]:
    with open(base / f"e2e_zigzag_ref_{name}.hex", "w") as f:
        for val in data:
            f.write(f"{to_hex12(val)}\n")

print(f"\nWrote {len(zz_y)} zigzag coefficients per channel to e2e_zigzag_ref_{{y,cb,cr}}.hex")

# ---------------------------------------------------------------
# DC delta encoding
# ---------------------------------------------------------------
def apply_dc_delta(coeffs):
    """Replace DC (position 0 of each 64-coeff block) with delta from previous."""
    out = list(coeffs)
    prev_dc = 0
    for blk in range(len(coeffs) // 64):
        i = blk * 64
        raw_dc = out[i]
        out[i] = raw_dc - prev_dc
        prev_dc = raw_dc
    return out

dc_y  = apply_dc_delta(zz_y)
dc_cb = apply_dc_delta(zz_cb)
dc_cr = apply_dc_delta(zz_cr)

for blk in range(NUM_BLOCKS):
    s = blk * 64
    print(f"\nBlock {blk} DC-delta Y (first 8): {dc_y[s:s+8]}")
    print(f"Block {blk} DC-delta Cb (first 8): {dc_cb[s:s+8]}")
    print(f"Block {blk} DC-delta Cr (first 8): {dc_cr[s:s+8]}")

for name, data in [("y", dc_y), ("cb", dc_cb), ("cr", dc_cr)]:
    with open(base / f"e2e_dc_delta_ref_{name}.hex", "w") as f:
        for val in data:
            f.write(f"{to_hex12(val)}\n")

print(f"\nWrote {len(dc_y)} DC-delta coefficients per channel to e2e_dc_delta_ref_{{y,cb,cr}}.hex")
print("Done.")

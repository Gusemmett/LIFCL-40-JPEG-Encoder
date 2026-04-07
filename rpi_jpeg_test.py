#!/usr/bin/env python3
"""Test the full JPEG encoder pipeline on the FPGA.

Sends one 1920x8 RGB stripe over SPI, polls for data, drains the output
FIFO, wraps the compressed scan data with JFIF headers, and saves a
valid .jpg file.

Usage: python3 rpi_jpeg_test.py [image_path] [output.jpg]
"""

import struct
import sys
import time
import spidev

# ---------------------------------------------------------------
# SPI setup
# ---------------------------------------------------------------
SPI_BUS = 0
SPI_DEV = 0
SPI_SPEED = 2_000_000

CMD_WRITE  = 0x01
CMD_READ   = 0x02
CMD_STATUS = 0x03
CMD_FLUSH  = 0x04

IMG_WIDTH  = 1920
NUM_ROWS   = 8
READ_CHUNK = 1  # read 1 byte at a time to avoid FIFO underrun zeros


def spi_status(spi):
    """Return status byte. Bit 0 = input ready, bit 1 = data available."""
    resp = spi.xfer2([CMD_STATUS, 0x00])
    return resp[1]


def spi_write(spi, data):
    """Send WRITE command with data bytes (chunked to fit SPI buffer)."""
    length = len(data)
    header = [CMD_WRITE, (length >> 8) & 0xFF, length & 0xFF]
    CHUNK = 4096
    spi.xfer2(header)
    for i in range(0, length, CHUNK):
        spi.xfer2(list(data[i:i + CHUNK]))


def spi_read(spi, n):
    """Send READ command, return n data bytes (skips turnaround)."""
    header = [CMD_READ, (n >> 8) & 0xFF, n & 0xFF, 0x00]
    resp = spi.xfer2(header + [0x00] * n)
    return bytes(resp[4:])


def spi_flush(spi):
    """Send FLUSH command to emit residual bits from Huffman encoder."""
    spi.xfer2([CMD_FLUSH])


def poll_and_drain(spi, max_bytes=8192, timeout_s=5.0):
    """Drain FIFO, flush, then drain the flush byte."""
    output = bytearray()
    t0 = time.time()

    # Drain all complete bytes: poll + read until STATUS == 0x01
    while True:
        st = spi_status(spi)
        if st & 0x02:  # data available
            chunk = spi_read(spi, READ_CHUNK)
            output.extend(chunk)
        elif st == 0x01:  # ready + FIFO empty = pipeline done
            break
        else:
            time.sleep(0.001)  # busy, no data yet
        if time.time() - t0 > timeout_s:
            print("  TIMEOUT draining")
            return output
        if len(output) > max_bytes:
            print(f"  WARNING: exceeded {max_bytes} bytes")
            break

    # Flush residual bits
    spi_flush(spi)
    time.sleep(0.01)  # brief wait for flush byte to reach FIFO

    # Drain the flush byte (if any)
    st = spi_status(spi)
    if st & 0x02:
        chunk = spi_read(spi, 1)
        output.extend(chunk)

    return output


# ---------------------------------------------------------------
# JPEG header generation
# ---------------------------------------------------------------

# Standard JPEG luminance quantization table (zigzag order)
LUMA_QT_ZIGZAG = [
    16, 11, 10, 16, 24, 40, 51, 61,
    12, 12, 14, 19, 26, 58, 60, 55,
    14, 13, 16, 24, 40, 57, 69, 56,
    14, 17, 22, 29, 51, 87, 80, 62,
    18, 22, 37, 56, 68,109,103, 77,
    24, 35, 55, 64, 81,104,113, 92,
    49, 64, 78, 87,103,121,120,101,
    72, 92, 95, 98,112,100,103, 99,
]

CHROMA_QT_ZIGZAG = [
    17, 18, 24, 47, 99, 99, 99, 99,
    18, 21, 26, 66, 99, 99, 99, 99,
    24, 26, 56, 99, 99, 99, 99, 99,
    47, 66, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
]

# Reorder from row-major to zigzag for DQT marker
ZIGZAG_ORDER = [
     0,  1,  8, 16,  9,  2,  3, 10, 17, 24, 32, 25, 18, 11,  4,  5,
    12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13,  6,  7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
]

# Standard Huffman table spec data (bits counts + values)
DC_LUMA_BITS = bytes([0,1,5,1,1,1,1,1,1,0,0,0,0,0,0,0])
DC_LUMA_VALS = bytes([0,1,2,3,4,5,6,7,8,9,10,11])

DC_CHROMA_BITS = bytes([0,3,1,1,1,1,1,1,1,1,1,0,0,0,0,0])
DC_CHROMA_VALS = bytes([0,1,2,3,4,5,6,7,8,9,10,11])

AC_LUMA_BITS = bytes([0,2,1,3,3,2,4,3,5,5,4,4,0,0,1,0x7d])
AC_LUMA_VALS = bytes([
    0x01,0x02,0x03,0x00,0x04,0x11,0x05,0x12,0x21,0x31,0x41,0x06,0x13,0x51,0x61,
    0x07,0x22,0x71,0x14,0x32,0x81,0x91,0xa1,0x08,0x23,0x42,0xb1,0xc1,0x15,0x52,
    0xd1,0xf0,0x24,0x33,0x62,0x72,0x82,0x09,0x0a,0x16,0x17,0x18,0x19,0x1a,0x25,
    0x26,0x27,0x28,0x29,0x2a,0x34,0x35,0x36,0x37,0x38,0x39,0x3a,0x43,0x44,0x45,
    0x46,0x47,0x48,0x49,0x4a,0x53,0x54,0x55,0x56,0x57,0x58,0x59,0x5a,0x63,0x64,
    0x65,0x66,0x67,0x68,0x69,0x6a,0x73,0x74,0x75,0x76,0x77,0x78,0x79,0x7a,0x83,
    0x84,0x85,0x86,0x87,0x88,0x89,0x8a,0x92,0x93,0x94,0x95,0x96,0x97,0x98,0x99,
    0x9a,0xa2,0xa3,0xa4,0xa5,0xa6,0xa7,0xa8,0xa9,0xaa,0xb2,0xb3,0xb4,0xb5,0xb6,
    0xb7,0xb8,0xb9,0xba,0xc2,0xc3,0xc4,0xc5,0xc6,0xc7,0xc8,0xc9,0xca,0xd2,0xd3,
    0xd4,0xd5,0xd6,0xd7,0xd8,0xd9,0xda,0xe1,0xe2,0xe3,0xe4,0xe5,0xe6,0xe7,0xe8,
    0xe9,0xea,0xf1,0xf2,0xf3,0xf4,0xf5,0xf6,0xf7,0xf8,0xf9,0xfa,
])

AC_CHROMA_BITS = bytes([0,2,1,2,4,4,3,4,7,5,4,4,0,1,2,0x77])
AC_CHROMA_VALS = bytes([
    0x00,0x01,0x02,0x03,0x11,0x04,0x05,0x21,0x31,0x06,0x12,0x41,0x51,0x07,0x61,
    0x71,0x13,0x22,0x32,0x81,0x08,0x14,0x42,0x91,0xa1,0xb1,0xc1,0x09,0x23,0x33,
    0x52,0xd1,0x0a,0x15,0x16,0x62,0xf0,0x24,0x25,0x26,0x27,0x28,0x29,
    0x17,0x18,0x19,0x1a,0x2a,0x34,
    0x35,0x36,0x37,0x38,0x39,0x3a,0x43,0x44,0x45,0x46,0x47,0x48,0x49,0x4a,0x53,
    0x54,0x55,0x56,0x57,0x58,0x59,0x5a,0x63,0x64,0x65,0x66,0x67,0x68,0x69,0x6a,
    0x72,0x73,0x74,0x75,0x76,0x77,0x78,0x79,0x7a,0x82,0x83,0x84,0x85,0x86,0x87,
    0x88,0x89,0x8a,0x92,0x93,0x94,0x95,0x96,0x97,0x98,0x99,0x9a,0xa2,0xa3,0xa4,
    0xa5,0xa6,0xa7,0xa8,0xa9,0xaa,0xb2,0xb3,0xb4,0xb5,0xb6,0xb7,0xb8,0xb9,0xba,
    0xc2,0xc3,0xc4,0xc5,0xc6,0xc7,0xc8,0xc9,0xca,0xd2,0xd3,0xd4,0xd5,0xd6,0xd7,
    0xd8,0xd9,0xda,0xe1,0xe2,0xe3,0xe4,0xe5,0xe6,0xe7,0xe8,0xe9,0xea,0xf1,0xf2,
    0xf3,0xf4,0xf5,0xf6,0xf7,0xf8,0xf9,0xfa,
])


def build_jpeg(scan_data, width, height):
    """Wrap raw Huffman scan data with JPEG/JFIF headers to produce a valid .jpg."""
    out = bytearray()

    # SOI
    out += b'\xff\xd8'

    # APP0 (JFIF)
    app0 = b'JFIF\x00'     # identifier
    app0 += b'\x01\x01'     # version 1.1
    app0 += b'\x00'          # pixel aspect ratio
    app0 += b'\x00\x01'     # X density = 1
    app0 += b'\x00\x01'     # Y density = 1
    app0 += b'\x00\x00'     # no thumbnail
    out += b'\xff\xe0' + struct.pack('>H', len(app0) + 2) + app0

    # DQT — luminance (table 0)
    dqt0 = bytes([0x00])  # 8-bit precision, table 0
    dqt0 += bytes([LUMA_QT_ZIGZAG[ZIGZAG_ORDER[i]] for i in range(64)])
    out += b'\xff\xdb' + struct.pack('>H', len(dqt0) + 2) + dqt0

    # DQT — chrominance (table 1)
    dqt1 = bytes([0x01])  # table 1
    dqt1 += bytes([CHROMA_QT_ZIGZAG[ZIGZAG_ORDER[i]] for i in range(64)])
    out += b'\xff\xdb' + struct.pack('>H', len(dqt1) + 2) + dqt1

    # SOF0 (Start of Frame, baseline DCT)
    sof = struct.pack('>BHH', 8, height, width)  # precision, height, width
    sof += bytes([3])  # 3 components
    sof += bytes([1, 0x11, 0])  # Y:  id=1, sampling=1x1, qtable=0
    sof += bytes([2, 0x11, 1])  # Cb: id=2, sampling=1x1, qtable=1
    sof += bytes([3, 0x11, 1])  # Cr: id=3, sampling=1x1, qtable=1
    out += b'\xff\xc0' + struct.pack('>H', len(sof) + 2) + sof

    # DHT — 4 Huffman tables
    for (tc, th, bits, vals) in [
        (0, 0, DC_LUMA_BITS,   DC_LUMA_VALS),    # DC luma
        (0, 1, DC_CHROMA_BITS, DC_CHROMA_VALS),  # DC chroma
        (1, 0, AC_LUMA_BITS,   AC_LUMA_VALS),    # AC luma
        (1, 1, AC_CHROMA_BITS, AC_CHROMA_VALS),  # AC chroma
    ]:
        dht = bytes([(tc << 4) | th]) + bits + vals
        out += b'\xff\xc4' + struct.pack('>H', len(dht) + 2) + dht

    # SOS (Start of Scan)
    sos = bytes([3])  # 3 components
    sos += bytes([1, 0x00])  # Y:  DC table 0, AC table 0
    sos += bytes([2, 0x11])  # Cb: DC table 1, AC table 1
    sos += bytes([3, 0x11])  # Cr: DC table 1, AC table 1
    sos += bytes([0, 63, 0])  # spectral selection 0-63, successive approx 0
    out += b'\xff\xda' + struct.pack('>H', len(sos) + 2) + sos

    # Scan data — need byte stuffing: any 0xFF in data must be followed by 0x00
    for b in scan_data:
        out.append(b)
        if b == 0xFF:
            out.append(0x00)

    # EOI
    out += b'\xff\xd9'

    return bytes(out)


# ---------------------------------------------------------------
# Main
# ---------------------------------------------------------------
def main():
    try:
        from PIL import Image
    except ImportError:
        Image = None

    image_path = sys.argv[1] if len(sys.argv) > 1 else "GUM_ON_BEACH_1080.png"
    output_path = sys.argv[2] if len(sys.argv) > 2 else "fpga_output.jpg"

    # Load image
    if Image:
        try:
            img = Image.open(image_path).convert("RGB")
            print(f"Loaded {image_path}: {img.size[0]}x{img.size[1]}")
        except FileNotFoundError:
            print(f"Image not found: {image_path}")
            img = None
    else:
        img = None

    # Extract first 8 rows
    if img and img.size[0] >= IMG_WIDTH and img.size[1] >= NUM_ROWS:
        rgb_bytes = bytearray()
        for row in range(NUM_ROWS):
            for col in range(IMG_WIDTH):
                r, g, b = img.getpixel((col, row))
                rgb_bytes.extend([r, g, b])
    else:
        print("Using synthetic gradient")
        rgb_bytes = bytearray()
        for row in range(NUM_ROWS):
            for col in range(IMG_WIDTH):
                rgb_bytes.extend([
                    min(255, row * 28 + (col % 256)),
                    min(255, row * 20 + ((col + 85) % 256)),
                    min(255, row * 12 + ((col + 170) % 256)),
                ])

    print(f"Stripe: {IMG_WIDTH}x{NUM_ROWS} = {len(rgb_bytes)} bytes")

    # SPI init
    spi = spidev.SpiDev()
    spi.open(SPI_BUS, SPI_DEV)
    spi.max_speed_hz = SPI_SPEED
    spi.mode = 0

    # 1. STATUS
    print("\n[1] STATUS...")
    st = spi_status(spi)
    print(f"    0x{st:02x} (ready={st & 1}, data={bool(st & 2)})")
    if not (st & 0x01):
        print("    ERROR: not ready")
        spi.close()
        return

    # 2. WRITE
    print(f"\n[2] Writing {len(rgb_bytes)} bytes...")
    t0 = time.time()
    spi_write(spi, rgb_bytes)
    t1 = time.time()
    print(f"    Done in {(t1-t0)*1000:.0f}ms")

    # 3. Poll and drain
    print("\n[3] Polling and draining...")
    t0 = time.time()
    scan_data = poll_and_drain(spi)
    t1 = time.time()
    print(f"    Got {len(scan_data)} bytes in {(t1-t0)*1000:.0f}ms")
    if len(scan_data) > 0:
        print(f"    First 16: {' '.join(f'{b:02x}' for b in scan_data[:16])}")

    print(f"    Scan data: {len(scan_data)} bytes")

    # 4. Build JPEG
    if len(scan_data) > 0:
        jpeg_data = build_jpeg(scan_data, IMG_WIDTH, NUM_ROWS)
        with open(output_path, 'wb') as f:
            f.write(jpeg_data)
        ratio = len(rgb_bytes) / len(scan_data)
        print(f"\n[4] Saved {output_path} ({len(jpeg_data)} bytes)")
        print(f"    Compression: {ratio:.1f}:1 (scan data only)")
    else:
        print("\n[4] ERROR: no scan data received")

    spi.close()
    print("\nDone.")


if __name__ == "__main__":
    main()

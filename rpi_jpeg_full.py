#!/usr/bin/env python3
"""Encode a full 1080p image through the FPGA JPEG pipeline.

Sends all 135 stripes (1920×8 each), drains compressed data after each,
flushes the final bits, wraps with JFIF headers, saves a valid .jpg.

Usage: python3 rpi_jpeg_full.py [image.png] [output.jpg]
"""

import struct
import sys
import time
import spidev

SPI_BUS = 0
SPI_DEV = 0
SPI_SPEED = 2_000_000

CMD_WRITE  = 0x01
CMD_READ   = 0x02
CMD_STATUS = 0x03
CMD_FLUSH  = 0x04
CMD_COUNT  = 0x05

IMG_WIDTH  = 1920
STRIP_ROWS = 8


def spi_status(spi):
    return spi.xfer2([CMD_STATUS, 0x00])[1]

def spi_write(spi, data):
    """Send WRITE command + data as a contiguous SPI transfer.
    Uses writebytes2 which handles large buffers (keeps CS low).
    Requires: modprobe spidev bufsiz=65536."""
    length = len(data)
    header = bytes([CMD_WRITE, (length >> 8) & 0xFF, length & 0xFF])
    spi.writebytes2(header + data)

def spi_get_count(spi):
    """Get exact FIFO byte count via CMD_COUNT."""
    resp = spi.xfer2([CMD_COUNT, 0x00, 0x00])
    return (resp[1] << 8) | resp[2]

def spi_read(spi, n):
    """READ exactly n bytes from FIFO (no underrun)."""
    header = [CMD_READ, (n >> 8) & 0xFF, n & 0xFF, 0x00]
    resp = spi.xfer2(header + [0x00] * n)
    return bytes(resp[4:])

def spi_flush(spi):
    spi.xfer2([CMD_FLUSH])

def drain_fifo(spi, timeout_s=10.0):
    """Drain FIFO using count-based reads (no underrun zeros)."""
    out = bytearray()
    t0 = time.time()
    while True:
        count = spi_get_count(spi)
        if count > 0:
            chunk = spi_read(spi, count)
            out.extend(chunk)
            t0 = time.time()
        else:
            st = spi_status(spi)
            if st == 0x01:  # ready + empty = pipeline done
                break
            if time.time() - t0 > timeout_s:
                print(f"    TIMEOUT draining (got {len(out)} bytes)")
                break
            time.sleep(0.0001)
    return out


# ---------------------------------------------------------------
# JPEG header (same as rpi_jpeg_test.py, with fixed AC chroma table)
# ---------------------------------------------------------------
ZIGZAG_ORDER = [
     0,  1,  8, 16,  9,  2,  3, 10, 17, 24, 32, 25, 18, 11,  4,  5,
    12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13,  6,  7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
]
LQ=[16,11,10,16,24,40,51,61,12,12,14,19,26,58,60,55,14,13,16,24,40,57,69,56,
    14,17,22,29,51,87,80,62,18,22,37,56,68,109,103,77,24,35,55,64,81,104,113,92,
    49,64,78,87,103,121,120,101,72,92,95,98,112,100,103,99]
CQ=[17,18,24,47,99,99,99,99,18,21,26,66,99,99,99,99,24,26,56,99,99,99,99,99,
    47,66,99,99,99,99,99,99]+[99]*32

DC_LUMA_BITS=bytes([0,1,5,1,1,1,1,1,1,0,0,0,0,0,0,0])
DC_LUMA_VALS=bytes(range(12))
DC_CHROMA_BITS=bytes([0,3,1,1,1,1,1,1,1,1,1,0,0,0,0,0])
DC_CHROMA_VALS=bytes(range(12))
AC_LUMA_BITS=bytes([0,2,1,3,3,2,4,3,5,5,4,4,0,0,1,0x7d])
AC_LUMA_VALS=bytes([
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
    0xe9,0xea,0xf1,0xf2,0xf3,0xf4,0xf5,0xf6,0xf7,0xf8,0xf9,0xfa])
AC_CHROMA_BITS=bytes([0,2,1,2,4,4,3,4,7,5,4,4,0,1,2,0x77])
AC_CHROMA_VALS=bytes([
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
    0xf3,0xf4,0xf5,0xf6,0xf7,0xf8,0xf9,0xfa])

def build_jpeg(scan_data, width, height):
    out = bytearray(b'\xff\xd8')
    app0 = b'JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00'
    out += b'\xff\xe0' + struct.pack('>H', len(app0)+2) + app0
    for qt_id, qt in [(0, LQ), (1, CQ)]:
        d = bytes([qt_id]) + bytes([qt[ZIGZAG_ORDER[i]] for i in range(64)])
        out += b'\xff\xdb' + struct.pack('>H', len(d)+2) + d
    sof = struct.pack('>BHH', 8, height, width) + bytes([3, 1,0x11,0, 2,0x11,1, 3,0x11,1])
    out += b'\xff\xc0' + struct.pack('>H', len(sof)+2) + sof
    for tc,th,bits,vals in [(0,0,DC_LUMA_BITS,DC_LUMA_VALS),(0,1,DC_CHROMA_BITS,DC_CHROMA_VALS),
                            (1,0,AC_LUMA_BITS,AC_LUMA_VALS),(1,1,AC_CHROMA_BITS,AC_CHROMA_VALS)]:
        d = bytes([(tc<<4)|th]) + bits + vals
        out += b'\xff\xc4' + struct.pack('>H', len(d)+2) + d
    sos = bytes([3, 1,0x00, 2,0x11, 3,0x11, 0,63,0])
    out += b'\xff\xda' + struct.pack('>H', len(sos)+2) + sos
    for b in scan_data:
        out.append(b)
        if b == 0xFF: out.append(0x00)
    out += b'\xff\xd9'
    return bytes(out)


def main():
    from PIL import Image

    image_path = sys.argv[1] if len(sys.argv) > 1 else "GUM_ON_BEACH_1080.png"
    output_path = sys.argv[2] if len(sys.argv) > 2 else "fpga_full.jpg"

    img = Image.open(image_path).convert("RGB")
    width, height = img.size
    print(f"Image: {width}x{height}")

    num_stripes = height // STRIP_ROWS
    print(f"Stripes: {num_stripes} ({STRIP_ROWS} rows each)")

    # SPI init
    spi = spidev.SpiDev()
    spi.open(SPI_BUS, SPI_DEV)
    spi.max_speed_hz = SPI_SPEED
    spi.mode = 0

    # Check status
    st = spi_status(spi)
    if not (st & 0x01):
        print(f"ERROR: FPGA not ready (status=0x{st:02x})")
        spi.close()
        return

    all_scan_data = bytearray()
    t_start = time.time()

    for stripe in range(num_stripes):
        # Extract 8 rows of RGB (fast: crop + tobytes)
        y_start = stripe * STRIP_ROWS
        strip_img = img.crop((0, y_start, width, y_start + STRIP_ROWS))
        rgb = strip_img.tobytes()

        # WRITE
        spi_write(spi, rgb)

        # Drain compressed bytes (no flush — bitstream is continuous)
        chunk = drain_fifo(spi)
        all_scan_data.extend(chunk)

        # Progress
        elapsed = time.time() - t_start
        if (stripe + 1) % 10 == 0 or stripe == num_stripes - 1:
            print(f"  Stripe {stripe+1}/{num_stripes}: "
                  f"{len(chunk)} bytes this stripe, "
                  f"{len(all_scan_data)} total, "
                  f"{elapsed:.1f}s elapsed")

    # Flush final bits
    spi_flush(spi)
    time.sleep(0.01)
    count = spi_get_count(spi)
    if count > 0:
        chunk = spi_read(spi, count)
        all_scan_data.extend(chunk)

    t_total = time.time() - t_start

    print(f"\nEncoding complete:")
    print(f"  Time: {t_total:.1f}s")
    print(f"  Scan data: {len(all_scan_data)} bytes")
    print(f"  Compression: {width * height * 3 / len(all_scan_data):.1f}:1")

    # Build JPEG
    jpeg = build_jpeg(all_scan_data, width, height)
    with open(output_path, 'wb') as f:
        f.write(jpeg)
    print(f"  Saved: {output_path} ({len(jpeg)} bytes)")

    spi.close()

if __name__ == "__main__":
    main()

# FPGA JPEG Encoder

Hardware JPEG encoder on a Lattice CrossLink-NX LIFCL-40 (LIFCL-40-EVN eval board). A Raspberry Pi sends raw 1920×1080 RGB pixels over SPI, the FPGA compresses them through a full JPEG pipeline, and the Pi reads back a valid JPEG file.

**Full 1920×1080 encode:** 6.2 MB RGB → 321 KB JPEG (19.4:1 compression). Output is pixel-perfect identical to a software JPEG encoder using the same pipeline.

![FPGA-encoded JPEG output](images/fpga_full_fixed.jpg)


## HDL Modules

| Module | Description | Latency |
|--------|-------------|---------|
| `spi_slave` | 3-stage metastability sync on SCLK/CS/MOSI, byte shift register | Async |
| `protocol_handler` | SPI commands: WRITE(0x01), READ(0x02), STATUS(0x03), FLUSH(0x04), COUNT(0x05) | 1 cycle |
| `row_buffer` | Accumulates 8 rows, emits 240 blocks of 8×8 pixels in raster block order | Fill + read |
| `color_convert` | BT.601 RGB→YCbCr, fixed-point (×256), clamped 0–255 | 1 cycle |
| `dct_2d` | 3 parallel `dct_channel` instances (Y, Cb, Cr in lockstep) | 1152 cycles/block |
| `dct_channel` | Row-column decomposition, 64-entry cosine ROM (12-bit, 10 frac bits), register buffers | 1152 cycles |
| `quantizer` | `round(coeff × reciprocal) >> 16`, standard JPEG Q tables | 1 cycle |
| `zigzag` | 64-entry ROM mapping row-major → diagonal scan order | 128 cycles/block |
| `dc_delta` | Subtracts previous block's DC from current, AC passthrough | 1 cycle |
| `huffman_encoder` | Loads 3 channels, encodes Y→Cb→Cr sequentially, 4 Huffman table ROMs, ZRL/EOB | Variable |
| `output_fifo` | 256-byte synchronous FIFO, valid/ready on both sides | 1 cycle |

## Pipeline

![Pipeline Diagram](images/pipeline_diagram.png)

All inter-module interfaces use **valid/ready handshake** for backpressure. Data signals (blue) and valid signals (green) flow forward; ready signals (red) flow backward. The system clock is the internal OSCA oscillator at ~19 MHz.

## SPI Protocol

| Command | Byte | Description |
|---------|------|-------------|
| WRITE | `0x01 LEN_HI LEN_LO data...` | Send pixel data to pipeline |
| READ | `0x02 LEN_HI LEN_LO 0x00 data...` | Read compressed data (1 turnaround byte) |
| STATUS | `0x03 0x00` | Returns flags: bit 0 = input ready, bit 1 = data available |
| FLUSH | `0x04` | Pad Huffman bit buffer with 1s, emit final byte |
| COUNT | `0x05 0x00 0x00` | Returns 2-byte FIFO count (exact bytes available) |

## Building

**Requirements:**
* HDL development, simulation, and programming was done on macos
* Synthesis was done on EC2 instance running Ubuntu 22

### Simulation (Icarus Verilog)

```bash
cd sim

# Unit test a single module
iverilog -o dct_channel_tb -I ../rtl ../rtl/dct_channel.v dct_channel_tb.v && vvp dct_channel_tb

# Full pipeline E2E test (no SPI)
iverilog -o e2e_dct_tb -I ../rtl ../rtl/row_buffer.v ../rtl/color_convert.v \
  ../rtl/dct_channel.v ../rtl/dct_2d.v ../rtl/quantizer.v ../rtl/zigzag.v \
  ../rtl/dc_delta.v ../rtl/huffman_encoder.v e2e_dct_tb.v && vvp e2e_dct_tb

# SPI-level E2E test (includes OSCA stub, SPI slave, protocol handler, FIFO)
iverilog -o e2e_spi_tb -I ../rtl osca_stub.v ../rtl/spi_slave.v \
  ../rtl/protocol_handler.v ../rtl/row_buffer.v ../rtl/color_convert.v \
  ../rtl/dct_channel.v ../rtl/dct_2d.v ../rtl/quantizer.v ../rtl/zigzag.v \
  ../rtl/dc_delta.v ../rtl/huffman_encoder.v ../rtl/output_fifo.v \
  ../rtl/top.v e2e_spi_tb.v && vvp e2e_spi_tb
```

### Synthesis (Lattice Radiant) and programming

To synthesis we use Lattice Radiant. We synthesis the bitstream in a headless manner. This is because I dislike the cumbersome UI of Radiant, and I opted to do all development on mac. 
This does mean that you must have an external Ubuntu 22 based machine to run systhesis on. 

The full cycle:

```bash
# Upload RTL + constraints + build script
scp rtl/*.v constraints/*.pdc build.tcl user@server:~/fpga_project/

# Synthesize (~3 minutes)
ssh user@server 'source radiant_env && cd ~/fpga_project && rm -rf spi_test.rdf impl_1 && radiantc build.tcl'

# Download bitstream
scp user@server:~/fpga_project/impl_1/spi_test_impl_1.bit .

# Program FPGA (SRAM, volatile)
openFPGALoader -b crosslinknx_evn spi_test_impl_1.bit
```

## Hardware Setup

### Board

- **FPGA:** Lattice LIFCL-40-9BG400C (LIFCL-40-EVN eval board)
- **Clock:** Internal OSCA oscillator (~450 MHz ÷ 24 ≈ 19 MHz)
- **Programming:** openFPGALoader via FTDI JTAG (Mini USB J2)

### Raspberry Pi Connection

SPI via PMOD J17 (Bank 7, LVCMOS33):

| Pin | Signal | FPGA Pin |
|-----|--------|----------|
| 1 | SCLK | D10 |
| 2 | MOSI | D9 |
| 3 | MISO | D7 |
| 4 | CS_N | D8 |
| 5 | GND | GND |

SPI buffer setup (run once after boot):
```bash
sudo rmmod spidev && sudo modprobe spidev bufsiz=65536
```

### Running a Full Encode

```bash
python3 rpi/rpi_jpeg_full.py image.png output.jpg
```

The script:
1. Sends each 1920×8 stripe via SPI WRITE
2. Drains compressed data using CMD_COUNT + READ (exact byte counts, no underrun)
3. Sends FLUSH after the last stripe to emit residual bits
4. Wraps scan data with JFIF headers (quantization tables, Huffman tables, SOF/SOS markers)
5. Saves a valid `.jpg` file

## Test Suite

| Testbench | Tests |
|-----------|-------|
| `dct_channel_tb` | Single DCT channel: gradient, flat, checkerboard patterns |
| `dct_2d_tb` | 3-channel DCT with independent patterns per channel |
| `quantizer_tb` | Luma/chroma quantization against Python reference |
| `zigzag_tb` | Zigzag reorder correctness + block cycling |
| `dc_delta_tb` | DC deltas across 3 blocks + AC passthrough |
| `huffman_encoder_tb` | Mixed + all-zero blocks, bit buffer carry |
| `e2e_dct_tb` | Full 7-module pipeline (row buffer → Huffman), real image data |
| `e2e_7stripe_tb` | 7 consecutive stripes, verifies cross-stripe DC delta carry |
| `e2e_spi_tb` | Full SPI-level test: STATUS, WRITE, COUNT, READ, FLUSH |

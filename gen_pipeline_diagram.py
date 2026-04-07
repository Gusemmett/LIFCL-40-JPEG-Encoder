#!/usr/bin/env python3
"""Generate a pipeline block diagram showing all modules and interconnecting signals.
Each signal gets its own arrow line, with direction matching data flow.
Row transitions use cut-off lines (exit right, re-enter left on next row)."""

from PIL import Image, ImageDraw, ImageFont
import math

# ---------------------------------------------------------------
# Layout config
# ---------------------------------------------------------------
# Render at 3x scale for crisp text, then save at high DPI
SCALE = 3

BOX_W = 240 * SCALE
BOX_H = 90 * SCALE
H_GAP = 180 * SCALE
V_GAP = 120 * SCALE
MARGIN = 70 * SCALE
COLS = 3

FONT_PATH = "/System/Library/Fonts/Monaco.ttf"
FONT_MODULE = ImageFont.truetype(FONT_PATH, 16 * SCALE)
FONT_SIGNAL = ImageFont.truetype(FONT_PATH, 9 * SCALE)
FONT_TITLE = ImageFont.truetype(FONT_PATH, 22 * SCALE)

BG_COLOR = "#FFFFFF"
BOX_COLOR = "#000000"
BOX_FILL = "#FFFFFF"
DATA_COLOR = "#2980B9"
READY_COLOR = "#E74C3C"
VALID_COLOR = "#27AE60"
TITLE_COLOR = "#000000"
CUT_COLOR = "#95A5A6"

LINE_W = SCALE


# ---------------------------------------------------------------
# Pipeline definition
# ---------------------------------------------------------------
modules = [
    "spi_slave",
    "protocol_handler",
    "row_buffer",
    "color_convert",
    "dct_2d",
    "quantizer",
    "zigzag",
    "dc_delta",
    "huffman_encoder",
    "output_fifo",
]

# Connections: (from_idx, to_idx, signals_list)
# Each signal: (name, color, direction)  "fwd" or "bwd"
connections = [
    (0, 1, [
        ("rx_byte[7:0]", DATA_COLOR, "fwd"),
        ("rx_valid", VALID_COLOR, "fwd"),
        ("tx_byte[7:0]", DATA_COLOR, "bwd"),
        ("tx_load", VALID_COLOR, "bwd"),
    ]),
    (1, 2, [
        ("in_byte[7:0]", DATA_COLOR, "fwd"),
        ("in_valid", VALID_COLOR, "fwd"),
        ("in_ready", READY_COLOR, "bwd"),
    ]),
    (2, 3, [
        ("out_r[7:0]", DATA_COLOR, "fwd"),
        ("out_g[7:0]", DATA_COLOR, "fwd"),
        ("out_b[7:0]", DATA_COLOR, "fwd"),
        ("out_valid", VALID_COLOR, "fwd"),
        ("out_ready", READY_COLOR, "bwd"),
    ]),
    (3, 4, [
        ("out_y[7:0]", DATA_COLOR, "fwd"),
        ("out_cb[7:0]", DATA_COLOR, "fwd"),
        ("out_cr[7:0]", DATA_COLOR, "fwd"),
        ("out_valid", VALID_COLOR, "fwd"),
        ("out_ready", READY_COLOR, "bwd"),
    ]),
    (4, 5, [
        ("out_y[15:0]", DATA_COLOR, "fwd"),
        ("out_cb[15:0]", DATA_COLOR, "fwd"),
        ("out_cr[15:0]", DATA_COLOR, "fwd"),
        ("out_valid", VALID_COLOR, "fwd"),
        ("out_ready", READY_COLOR, "bwd"),
    ]),
    (5, 6, [
        ("out_y[11:0]", DATA_COLOR, "fwd"),
        ("out_cb[11:0]", DATA_COLOR, "fwd"),
        ("out_cr[11:0]", DATA_COLOR, "fwd"),
        ("out_valid", VALID_COLOR, "fwd"),
        ("out_ready", READY_COLOR, "bwd"),
    ]),
    (6, 7, [
        ("out_y[11:0]", DATA_COLOR, "fwd"),
        ("out_cb[11:0]", DATA_COLOR, "fwd"),
        ("out_cr[11:0]", DATA_COLOR, "fwd"),
        ("out_valid", VALID_COLOR, "fwd"),
        ("out_ready", READY_COLOR, "bwd"),
    ]),
    (7, 8, [
        ("out_y[11:0]", DATA_COLOR, "fwd"),
        ("out_cb[11:0]", DATA_COLOR, "fwd"),
        ("out_cr[11:0]", DATA_COLOR, "fwd"),
        ("out_valid", VALID_COLOR, "fwd"),
        ("out_ready", READY_COLOR, "bwd"),
    ]),
    (8, 9, [
        ("out_byte[7:0]", DATA_COLOR, "fwd"),
        ("out_valid", VALID_COLOR, "fwd"),
        ("wr_ready", READY_COLOR, "bwd"),
    ]),
]


def box_pos(idx):
    row = idx // COLS
    col = idx % COLS
    x = MARGIN + col * (BOX_W + H_GAP)
    y = MARGIN + 60 * SCALE + row * (BOX_H + V_GAP)
    return x, y


def draw_arrowhead(draw, x, y, angle, color, size=6*SCALE):
    for da in [2.5, -2.5]:
        ax = x - size * math.cos(angle + da * 0.3)
        ay = y - size * math.sin(angle + da * 0.3)
        draw.line([(x, y), (int(ax), int(ay))], fill=color, width=LINE_W)


def draw_signal_arrow(draw, x1, y1, x2, y2, color):
    draw.line([(x1, y1), (x2, y2)], fill=color, width=LINE_W)
    angle = math.atan2(y2 - y1, x2 - x1)
    draw_arrowhead(draw, x2, y2, angle, color)


def draw_cut_mark(draw, x, y, direction, color):
    """Draw a small cut mark (two diagonal lines) indicating continuation."""
    s = SCALE
    if direction == "right":
        draw.line([(x - 3*s, y - 4*s), (x + 3*s, y + 4*s)], fill=color, width=s)
        draw.line([(x, y - 4*s), (x + 6*s, y + 4*s)], fill=color, width=s)
    elif direction == "left":
        draw.line([(x + 3*s, y - 4*s), (x - 3*s, y + 4*s)], fill=color, width=s)
        draw.line([(x, y - 4*s), (x - 6*s, y + 4*s)], fill=color, width=s)


def main():
    num_rows = (len(modules) + COLS - 1) // COLS
    canvas_w = MARGIN * 2 + COLS * BOX_W + (COLS - 1) * H_GAP + 160 * SCALE
    canvas_h = MARGIN * 2 + 60 * SCALE + num_rows * (BOX_H + V_GAP) + 10 * SCALE

    img = Image.new("RGB", (canvas_w, canvas_h), BG_COLOR)
    draw = ImageDraw.Draw(img)

    # Title
    draw.text((MARGIN, MARGIN - 15 * SCALE), "JPEG Encoder Pipeline", fill=TITLE_COLOR, font=FONT_TITLE)

    # Draw boxes
    for idx, name in enumerate(modules):
        x, y = box_pos(idx)
        draw.rectangle([x, y, x + BOX_W, y + BOX_H], fill=BOX_FILL, outline=BOX_COLOR, width=2 * SCALE)
        bbox = draw.textbbox((0, 0), name, font=FONT_MODULE)
        tw = bbox[2] - bbox[0]
        th = bbox[3] - bbox[1]
        draw.text((x + (BOX_W - tw) // 2, y + (BOX_H - th) // 2 - 2 * SCALE),
                  name, fill=BOX_COLOR, font=FONT_MODULE)

    # SPI label above first box
    sx, sy = box_pos(0)
    draw.text((sx, sy - 16 * SCALE), "SPI (SCLK, MOSI, MISO, CS_N)", fill=CUT_COLOR, font=FONT_SIGNAL)

    # Draw connections
    for from_idx, to_idx, signals in connections:
        fx, fy = box_pos(from_idx)
        tx, ty = box_pos(to_idx)

        from_row = from_idx // COLS
        to_row = to_idx // COLS
        n = len(signals)

        if from_row == to_row:
            # Same row: horizontal lines between boxes
            gap_x1 = fx + BOX_W
            gap_x2 = tx
            gap_mid = (gap_x1 + gap_x2) // 2
            cy = fy + BOX_H // 2

            sp = 13 * SCALE
            total_h = (n - 1) * sp
            start_y = cy - total_h // 2

            for i, (name, color, direction) in enumerate(signals):
                y = start_y + i * sp
                if direction == "fwd":
                    draw_signal_arrow(draw, gap_x1 + 4*SCALE, y, gap_x2 - 4*SCALE, y, color)
                else:
                    draw_signal_arrow(draw, gap_x2 - 4*SCALE, y, gap_x1 + 4*SCALE, y, color)
                draw.text((gap_mid - 35*SCALE, y - 10*SCALE), name, fill=color, font=FONT_SIGNAL)

        else:
            # Row transition: lines exit right from last box, re-enter left on next row
            # Exit side: right edge of from_box, lines go right with cut marks
            # Entry side: left edge of to_box, lines come from left with cut marks

            exit_x = fx + BOX_W
            entry_x = tx
            stub_len = 100 * SCALE

            cy_exit = fy + BOX_H // 2
            cy_entry = ty + BOX_H // 2

            sp = 13 * SCALE
            total_h = (n - 1) * sp
            exit_start_y = cy_exit - total_h // 2
            entry_start_y = cy_entry - total_h // 2

            for i, (name, color, direction) in enumerate(signals):
                ey = exit_start_y + i * sp
                ny = entry_start_y + i * sp
                pad = 4 * SCALE

                if direction == "fwd":
                    draw.line([(exit_x + pad, ey), (exit_x + stub_len, ey)], fill=color, width=LINE_W)
                    draw_cut_mark(draw, exit_x + stub_len + pad, ey, "right", color)
                    draw_cut_mark(draw, entry_x - stub_len - pad, ny, "left", color)
                    draw_signal_arrow(draw, entry_x - stub_len, ny, entry_x - pad, ny, color)
                else:
                    draw.line([(entry_x - pad, ny), (entry_x - stub_len, ny)], fill=color, width=LINE_W)
                    draw_cut_mark(draw, entry_x - stub_len - pad, ny, "left", color)
                    draw_cut_mark(draw, exit_x + stub_len + pad, ey, "right", color)
                    draw_signal_arrow(draw, exit_x + stub_len, ey, exit_x + pad, ey, color)

                draw.text((exit_x + 20*SCALE, ey - 10*SCALE), name, fill=color, font=FONT_SIGNAL)

    # Legend
    s = SCALE
    ly = canvas_h - 25 * s
    bsz = 8 * s
    sp = 55 * s
    draw.rectangle([MARGIN, ly, MARGIN + bsz, ly + bsz], fill=DATA_COLOR)
    draw.text((MARGIN + bsz + 4*s, ly), "data", fill=DATA_COLOR, font=FONT_SIGNAL)
    draw.rectangle([MARGIN + sp, ly, MARGIN + sp + bsz, ly + bsz], fill=VALID_COLOR)
    draw.text((MARGIN + sp + bsz + 4*s, ly), "valid", fill=VALID_COLOR, font=FONT_SIGNAL)
    draw.rectangle([MARGIN + sp*2, ly, MARGIN + sp*2 + bsz, ly + bsz], fill=READY_COLOR)
    draw.text((MARGIN + sp*2 + bsz + 4*s, ly), "ready (backward)", fill=READY_COLOR, font=FONT_SIGNAL)

    img.save("images/pipeline_diagram.png", dpi=(150 * SCALE, 150 * SCALE))
    print(f"Saved pipeline_diagram.png ({img.size[0]}x{img.size[1]}, {SCALE}x scale)")


if __name__ == "__main__":
    main()

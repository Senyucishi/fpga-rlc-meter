#!/usr/bin/env python3
"""Replay teaching vectors against the production RTL and write Quartus VWF files."""

import os
import re
import shutil
import subprocess
from bisect import bisect_right
from dataclasses import dataclass
from pathlib import Path
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
RTL = HERE.parent.parent / "rtl"
MS = 1_000_000  # All stimulus times are integer ns.
OUTPUTS = {"ledr": 10, **{f"hex{n}": 7 for n in range(5, -1, -1)}}
SEGMENTS = dict(zip("0123456789 -LoHI", (
    0x40, 0x79, 0x24, 0x30, 0x19, 0x12, 0x02, 0x78, 0x00, 0x10,
    0x7F, 0x3F, 0x47, 0x23, 0x09, 0x79,
)))


@dataclass(frozen=True)
class Level:
    value: str
    duration: int


@dataclass(frozen=True)
class Clock:
    cycles: int
    half_period: int


def square_wave(duration, period, start=0, stop=None):
    """Emit complete low/high cycles and clip the last cycle to the window."""
    assert period % 2 == 0
    stop = duration if stop is None else stop
    if start:
        yield Level("0", start)
    half = period // 2
    cycles, remainder = divmod(stop - start, period)
    if cycles:
        yield Clock(cycles, half)
    if remainder:
        yield Level("0", min(half, remainder))
        if remainder > half:
            yield Level("1", remainder - half)
    if stop < duration:
        yield Level("0", duration - stop)


def inputs(duration, switches, **channels):
    return {
        "clock_50": [Clock(duration // 20, 10)],
        "key_n": [Level("0", 100), Level("1", duration - 100)],
        "sw": [Level(value, length * MS) for value, length in switches],
        **{name: list(channels.get(name, [Level("0", duration)]))
           for name in ("fin_r", "fin_c", "fin_l")},
    }


def scenarios():
    duration = 7 * MS
    yield "01_period_count", duration, inputs(
        duration, [("00", 7)], fin_r=square_wave(duration, 8_320, start=5_200_000)
    ), [
        (1 * MS, "    ", ()),
        (5_100_000, "----", (0,)),
        (5_335_000, "----", (0,)),
        (5_340_000, " 100", (0, 3)),
    ]

    duration = 37 * MS
    yield "02_modes_units", duration, inputs(
        duration, [("00", 19), ("01", 7), ("10", 9), ("11", 2)],
        fin_r=square_wave(duration, 661_260),
        fin_c=square_wave(duration, 7_000),
        fin_l=square_wave(duration, 140_500),
    ), [
        (18 * MS, " 472", (0, 4)),
        (19_001_000, "    ", ()),
        (24_050_000, "----", (1,)),
        (25 * MS, " 100", (1, 6)),
        (26_001_000, "    ", ()),
        (32 * MS, "----", (2,)),
        (34 * MS, "1000", (2, 9)),
        (36 * MS, "    ", ()),
    ]

    duration = 59 * MS
    yield "03_range_timeout", duration, inputs(
        duration, [("01", 8), ("10", 48), ("11", 3)],
        fin_c=square_wave(duration, 3_500, stop=8 * MS),
        fin_l=[
            *square_wave(53 * MS, 421_500, start=13_100_000, stop=22 * MS),
            *square_wave(6 * MS, 44_430),
        ],
    ), [
        (6 * MS, "  Lo", (1,)),
        (21 * MS, "  HI", (2,)),
        (51 * MS, "  HI", (2,)),
        (52_300_000, "----", (2,)),
        (54_500_000, "1000", (2, 8)),
        (58 * MS, "    ", ()),
    ]


def vhdl_type(width):
    return "std_logic" if width == 1 else f"std_logic_vector({width - 1} downto 0)"


def stimulus_process(name, blocks):
    lines = ["    process", "    begin"]
    for block in blocks:
        if isinstance(block, Clock):
            lines.extend([
                f"        for cycle in 1 to {block.cycles} loop",
                f"            {name} <= '0'; wait for {block.half_period} ns;",
                f"            {name} <= '1'; wait for {block.half_period} ns;",
                "        end loop;",
            ])
        else:
            literal = f"'{block.value}'" if len(block.value) == 1 else f'"{block.value}"'
            lines.append(f"        {name} <= {literal}; wait for {block.duration} ns;")
    return "\n".join([*lines, "        wait;", "    end process;"])


def simulate(ghdl, work, duration, signals, probes):
    widths = {name: 2 if name == "sw" else 1 for name in signals} | OUTPUTS
    declarations = "\n".join(f"    signal {name} : {vhdl_type(width)};"
                             for name, width in widths.items())
    port_map = ", ".join(f"{name} => {name}" for name in widths)
    stimulus = "\n".join(stimulus_process(name, blocks) for name, blocks in signals.items())
    output_names = ", ".join(OUTPUTS)
    trace = "\n".join(f'        write(row, " " & to_string({name}));' for name in OUTPUTS)
    (work / "tb_vwf.vhd").write_text(f"""library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;

entity tb_vwf is end entity;
architecture test of tb_vwf is
{declarations}
begin
    dut : entity work.rlc_meter port map ({port_map});
{stimulus}
    process ({output_names})
        variable row : line;
    begin
        write(row, integer(now / 1 ns));
{trace}
        writeline(output, row);
    end process;

    process
    begin
        wait for {duration} ns;
        std.env.finish;
    end process;
end architecture;
""", encoding="ascii")
    subprocess.run([ghdl, "-a", "--std=08", "tb_vwf.vhd"], cwd=work, check=True)
    subprocess.run([ghdl, "-e", "--std=08", "tb_vwf"], cwd=work, check=True)
    log = subprocess.check_output([ghdl, "-r", "--std=08", "tb_vwf"], cwd=work, text=True)
    # Keep the settled output vector when several simulation deltas share a timestamp.
    snapshots = {}
    for line in log.splitlines():
        if re.fullmatch(r"\d+(?: [01UXZWLH-]+){7}", line):
            timestamp, *values = line.split()
            assert [len(value) for value in values] == list(OUTPUTS.values())
            snapshots[int(timestamp)] = values
    times = list(snapshots)
    assert times and times[0] == 0 and times == sorted(times)
    for moment, reading, leds in probes:
        mask = sum(1 << bit for bit in leds)
        expected = [f"{mask:010b}", *(f"{SEGMENTS[glyph]:07b}" for glyph in "  " + reading)]
        actual = snapshots[times[bisect_right(times, moment) - 1]]
        assert actual == expected, f"{moment} ns, display {reading!r}, LEDs {leds}: {actual} != {expected}"
    return snapshots


def output_levels(snapshots, duration, channel, bit):
    previous = None
    start = 0
    for moment, values in snapshots.items():
        value = values[channel][bit]
        value = value if value in "01" else "X"
        if value != previous:
            if moment > start:
                yield Level(previous, moment - start)
            previous, start = value, moment
    if duration > start:
        yield Level(previous, duration - start)


def vwf_block(kind, lines, name=None):
    head = kind if name is None else f'{kind}("{name}")'
    return "\n".join([head, "{", *["    " + line for line in lines], "}"])


def render_vwf(title, duration, signals, snapshots):
    declarations, transitions, display = [], [], []
    for name in [*signals, *OUTPUTS]:
        input_node = name in signals
        width = 2 if name == "sw" else 1 if input_node else OUTPUTS[name]
        direction = "INPUT" if input_node else "OUTPUT"
        base = len(display)
        bit_names = [f"{name}[{bit}]" for bit in range(width - 1, -1, -1)] if width > 1 else []
        for index, node in enumerate([name, *bit_names]):
            bus = bool(bit_names) and index == 0
            child = index > 0
            parent = name if child else ""
            declarations.append(vwf_block("SIGNAL", [
                "VALUE_TYPE = NINE_LEVEL_BIT;",
                f"SIGNAL_TYPE = {'BUS' if bus else 'SINGLE_BIT'};",
                f"WIDTH = {width if bus else 1};",
                f"LSB_INDEX = {0 if bus else -1};",
                f"DIRECTION = {direction};",
                f'PARENT = "{parent}";',
            ], node))
            radix = "Hexadecimal" if bus and name.startswith("hex") else "Binary"
            fields = [
                f'CHANNEL = "{node}";', "EXPAND_STATUS = COLLAPSED;", f"RADIX = {radix};",
                f"TREE_INDEX = {base + index};", f"TREE_LEVEL = {int(child)};",
            ]
            if bus:
                children = ", ".join(str(base + i) for i in range(1, width + 1))
                fields.append(f"CHILDREN = {children};")
            elif child:
                fields.append(f"PARENT = {base};")
            display.append(vwf_block("DISPLAY_LINE", fields))

            if bus:
                continue
            if name == "sw":
                blocks = [Level(part.value[index - 1], part.duration) for part in signals[name]]
            elif input_node:
                blocks = signals[name]
            else:
                channel = list(OUTPUTS).index(name)
                blocks = list(output_levels(snapshots, duration, channel, index - 1))

            total = sum(b.duration if isinstance(b, Level) else 2 * b.cycles * b.half_period
                        for b in blocks)
            assert total == duration, (name, total, duration)
            levels = ["REPEAT = 1;"]
            for block in blocks:
                if isinstance(block, Level):
                    levels.append(f"LEVEL {block.value} FOR {block.duration}.0;")
                else:
                    levels.extend(vwf_block("NODE", [
                        f"REPEAT = {block.cycles};",
                        f"LEVEL 0 FOR {block.half_period}.0;",
                        f"LEVEL 1 FOR {block.half_period}.0;",
                    ]).splitlines())
            transitions.append(vwf_block("TRANSITION_LIST", vwf_block("NODE", levels).splitlines(), node))

    header = vwf_block("HEADER", [
        "VERSION = 1;", "TIME_UNIT = ns;", "DATA_OFFSET = 0.0;",
        f"DATA_DURATION = {duration}.0;", "SIMULATION_TIME = 0.0;",
        "GRID_PHASE = 0.0;", "GRID_PERIOD = 1000000.0;", "GRID_DUTY_CYCLE = 50;",
    ])
    time_bar = vwf_block("TIME_BAR", ["TIME = 0;", "MASTER = TRUE;"])
    comment = f"/* {title}: rlc_meter.qpf top-level I/O. Output traces captured with GHDL. */"
    return "\n\n".join([comment, header, *declarations, *transitions, *display, time_bar]) + "\n;\n"


def main():
    ghdl = os.environ.get("GHDL", "ghdl")
    sources = ["rlc_types", "period_capture", "rlc_convert", "rlc_display", "rlc_meter"]
    generated = {}
    with TemporaryDirectory(prefix="rlc-vwf-") as directory:
        work = Path(directory)
        for source in sources:
            shutil.copyfile(RTL / f"{source}.vhd", work / f"{source}.vhd")
        subprocess.run([ghdl, "-a", "--std=08", *(f"{stem}.vhd" for stem in sources)],
                       cwd=work, check=True)
        for title, duration, signals, probes in scenarios():
            snapshots = simulate(ghdl, work, duration, signals, probes)
            generated[title] = render_vwf(title, duration, signals, snapshots)
            print(f"{title}: {len(probes)} checks passed")
    for title, contents in generated.items():
        (HERE / f"{title}.vwf").write_text(contents, encoding="ascii")


if __name__ == "__main__":
    main()

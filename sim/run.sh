#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ghdl_bin=${GHDL:-ghdl}
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT HUP INT TERM
# GHDL's library index may reject non-ASCII absolute source paths.
cp "$root"/rtl/*.vhd "$root/sim/tb_rlc_meter.vhd" "$build_dir"
cd "$build_dir"

"$ghdl_bin" -a --std=08 \
    rlc_types.vhd \
    period_capture.vhd \
    rlc_convert.vhd \
    rlc_display.vhd \
    rlc_meter.vhd \
    tb_rlc_meter.vhd
"$ghdl_bin" -e --std=08 tb_rlc_meter
"$ghdl_bin" -r --std=08 tb_rlc_meter --assert-level=error "$@"

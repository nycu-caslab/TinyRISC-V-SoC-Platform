#!/usr/bin/env bash
set -euo pipefail

tests_dir="$(cd "$(dirname "$0")" && pwd)"
hw_dir="$(dirname "$tests_dir")"
rtl_dir="$hw_dir/srcs/sources_1/imports"
target_prefix="${TARGET_PREFIX:-riscv64-unknown-elf}"
build_dir="$(mktemp -d)"
trap 'rm -rf -- "$build_dir"' EXIT

make -C "$hw_dir/boot" TARGET_PREFIX="$target_prefix" BUILD_DIR="$build_dir/boot"
"$target_prefix-gcc" -march=rv32im_zicsr_zifencei_zicbom -mabi=ilp32 -nostdlib \
    -Wl,-Ttext=0x60000000 -Wl,--no-relax \
    "$tests_dir/cpu_faults.S" -o "$build_dir/cpu_faults.elf"
"$target_prefix-objcopy" -O binary "$build_dir/cpu_faults.elf" "$build_dir/cpu_faults.bin"

# BootROM loads ../../../../boot/boot.hex relative to the simulator's working directory.
sim_dir="$build_dir/sim/a/b/c"
mkdir -p "$sim_dir"
python3 - "$build_dir/cpu_faults.bin" "$sim_dir/cpu_faults.hex" <<'PY'
import pathlib
import struct
import sys

program = pathlib.Path(sys.argv[1]).read_bytes()
words = struct.iter_unpack("<I", program)
pathlib.Path(sys.argv[2]).write_text("".join(f"{word:08x}\n" for (word,) in words))
PY

if ! verilator --binary --timing -j "${VERILATOR_JOBS:-4}" -Wno-fatal \
    -I"$rtl_dir/.." -I"$rtl_dir" --top-module cpu_faults_tb \
    --Mdir "$build_dir/obj" "$rtl_dir"/*.v "$rtl_dir"/BTB.sv "$tests_dir/cpu_faults_tb.sv" \
    >"$build_dir/verilator.log" 2>&1; then
    cat "$build_dir/verilator.log"
    exit 1
fi

cd "$sim_dir"
"$build_dir/obj/Vcpu_faults_tb"

#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-/var/tmp/storium_bench_results}"
BUILD_DIR="/var/tmp/storium_bench_build"

mkdir -p "$OUT_DIR" "$BUILD_DIR"

echo "==> Building release scanner benchmark (dart build cli)..."
dart build cli \
  -t "$ROOT_DIR/benchmarks/scanner_benchmark.dart" \
  -o "$BUILD_DIR/scanner_cli"

SCANNER_BIN="$BUILD_DIR/scanner_cli/bundle/bin/scanner_benchmark"

echo "==> Running 10K benchmark (5 runs)..."
"$SCANNER_BIN" --scale=10k --runs=5 --out="$OUT_DIR/result_10k.json"

echo "==> Running 100K benchmark (5 runs)..."
"$SCANNER_BIN" --scale=100k --runs=5 --out="$OUT_DIR/result_100k.json"

echo "==> Running 1M benchmark (3 runs)..."
"$SCANNER_BIN" --scale=1m --runs=3 --out="$OUT_DIR/result_1m.json"

echo "==> Building release UI frame benchmark (flutter build linux --release)..."
(cd "$ROOT_DIR" && flutter build linux --release -t benchmarks/frame_benchmark.dart)

echo "==> Running 100K UI frame benchmark..."
STORIUM_BENCH_SCALE=100k \
STORIUM_FRAME_OUT="$OUT_DIR/frame_100k.json" \
  "$ROOT_DIR/build/linux/x64/release/bundle/storage_keeper"

echo "==> All benchmarks complete. Results saved in $OUT_DIR"

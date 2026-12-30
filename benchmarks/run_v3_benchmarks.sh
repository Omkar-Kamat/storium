#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-/var/tmp/storium_v3_bench_results}"
BUILD_DIR="/var/tmp/storium_v3_bench_build"

mkdir -p "$OUT_DIR" "$BUILD_DIR"

echo "==> Building release V3 scanner benchmark (dart build cli)..."
dart build cli \
  -t "$ROOT_DIR/benchmarks/v3_scanner_benchmark.dart" \
  -o "$BUILD_DIR/v3_scanner_cli"

SCANNER_BIN="$BUILD_DIR/v3_scanner_cli/bundle/bin/v3_scanner_benchmark"

echo "==> Running V3 10K benchmark (5 runs)..."
"$SCANNER_BIN" --scale=10k --runs=5 --out="$OUT_DIR/v3_result_10k.json"

echo "==> Running V3 100K benchmark (5 runs)..."
"$SCANNER_BIN" --scale=100k --runs=5 --out="$OUT_DIR/v3_result_100k.json"

echo "==> Running V3 1M benchmark (3 runs)..."
"$SCANNER_BIN" --scale=1m --runs=3 --out="$OUT_DIR/v3_result_1m.json"

echo "==> Building release V3 UI frame benchmark (flutter build linux --release)..."
(cd "$ROOT_DIR" && flutter build linux --release -t benchmarks/v3_frame_benchmark.dart)

echo "==> Running V3 100K UI frame benchmark..."
STORIUM_BENCH_SCALE=100k \
STORIUM_FRAME_OUT="$OUT_DIR/v3_frame_100k.json" \
  "$ROOT_DIR/build/linux/x64/release/bundle/storium"

echo "==> Evaluating automated regression gates (PRF-08, PRF-10)..."
(cd "$ROOT_DIR" && dart run benchmarks/regression_gate.dart \
  --baseline=benchmarks/regression_baselines.json \
  --results="$OUT_DIR/v3_result_10k.json,$OUT_DIR/v3_result_100k.json,$OUT_DIR/v3_result_1m.json,$OUT_DIR/v3_frame_100k.json")

echo "==> All V3 benchmarks and regression gates passed. Results saved in $OUT_DIR"

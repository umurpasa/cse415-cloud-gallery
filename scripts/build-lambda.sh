#!/usr/bin/env bash
# Builds lambda/thumbnail/build with Linux wheels for the Lambda runtime.
set -euo pipefail
cd "$(dirname "$0")/../lambda/thumbnail"
rm -rf build && mkdir build
pip install -q --no-compile -r requirements.txt -t build \
  --platform manylinux2014_x86_64 --only-binary=:all: --python-version 3.12
cp handler.py build/
# Same input -> same zip hash, so Terraform only updates the Lambda on real changes
rm -rf build/*.dist-info
find build -exec touch -h -d "2026-01-01 00:00:00" {} +

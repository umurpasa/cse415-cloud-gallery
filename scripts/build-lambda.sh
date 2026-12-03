#!/usr/bin/env bash
# Builds lambda/thumbnail/build with Linux wheels for the Lambda runtime.
set -euo pipefail
cd "$(dirname "$0")/../lambda/thumbnail"
rm -rf build && mkdir build
pip install -q -r requirements.txt -t build \
  --platform manylinux2014_x86_64 --only-binary=:all: --python-version 3.12
cp handler.py build/

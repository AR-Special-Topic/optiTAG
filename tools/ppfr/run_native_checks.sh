#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
experiment="${1:?Pass the local ppfr-experiments root}"
experiment="$(cd "$experiment" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
python3 tools/ppfr/install_models.py "$experiment" --check
python3 "$experiment/handoff/ag4/validation_tools/validate_coreml_native.py" \
  --export-dir "$experiment/export" \
  --golden-dir "$experiment/handoff/ag4/synthetic_golden_vectors"
python3 tools/ppfr/swift_goldens.py "$experiment" "$tmp/goldens.json"
xcrun swiftc -o "$tmp/ppfr-checks" Tests/PPFRContractChecks.swift \
  optiTAG/BLE/BLEProtocolv2.swift \
  optiTAG/Recognition/PPFR/{PPFRTransfer,PPFRModel,SlerpFace}.swift
"$tmp/ppfr-checks" "$tmp/goldens.json"

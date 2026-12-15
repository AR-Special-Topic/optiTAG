#!/bin/zsh
set -eu
cd "${0:A:h:h}"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
TASK_COREML_DIR=$(mktemp -d /tmp/optitag-coreml-checks.XXXXXX)
trap 'rm -rf "$TASK_COREML_DIR"' EXIT
for model in det_500m w600k_mbf; do
    xcrun coremlcompiler compile "buffalo_s(converted)/$model.mlpackage" "$TASK_COREML_DIR" --platform macOS --deployment-target 15.0
done
swiftc -module-cache-path "$TASK_COREML_DIR/cache" optiTAG/Recognition/CoreMLFaceModels.swift Tests/CoreMLFaceModelChecks.swift -o "$TASK_COREML_DIR/checks"
"$TASK_COREML_DIR/checks" "$TASK_COREML_DIR"

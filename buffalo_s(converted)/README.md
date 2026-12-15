# Local Core ML buffalo_s models

Supply these locally converted packages before building:

- `det_500m.mlpackage`: Float32 `input` [1, 3, 640, 640], nine SCRFD score/box/five-landmark outputs.
- `w600k_mbf.mlpackage`: Float32 `input` [1, 3, 112, 112], one [1, 512] embedding output.

Xcode compiles these into bundled `.mlmodelc` assets. Package binaries are excluded from Git. `SHA256SUMS` records the model definitions and weights used during integration; verify with `shasum -a 256 -c SHA256SUMS` from this directory.

The app supplies RGB NCHW input, normalized by (pixel - 127.5) / 128 for detection and (pixel - 127.5) / 127.5 for recognition. Recognition output is L2 normalized by the app. The detector supplies the five landmarks used for alignment; the separate `2d106det.mlpackage` is not required or bundled.

Core ML is selectable on the benchmark page and uses `.all` compute units. Production enrollment and BLE recognition continue using ONNX until numerical compatibility is verified with real face images. Run `zsh Tests/run-coreml-checks.sh` from the repository root for a CPU model smoke check on macOS.

<p align="center">
  <img src="screenshots/overview.png" alt="LutKit package illustration" width="180">
</p>

# LutKit

LutKit reads, samples and writes CUBE color lookup tables in Dart. It exposes the same RGB sampling API for independent channel curves and three-dimensional color grids.

## Supported features

- UTF-8 CUBE data with titles, comments and per-channel input domains.
- Expansion of 1D curves into red-fastest RGB grids.
- Trilinear sampling and immutable Float32 storage.
- Asynchronous decoding, JSON serialization and export as a 3D CUBE.

## Getting started

```sh
dart pub add lutkit
```

Run this complete example with the Dart VM.

```dart
import 'dart:convert';

import 'package:lutkit/lutkit.dart';

/// Reverses the blue channel and exports the resulting RGB cube.
void main() {
  final ColorLookupTable lut = CubeColorLookupCodec.decode(utf8.encode('TITLE "Reverse blue"\nLUT_1D_SIZE 2\n0 0 1\n1 1 0'));
  print(lut.sample(0.5, 0.25, 0.75));
  print(utf8.decode(CubeColorLookupCodec.encode(lut)));
}
```

The [CUBE technical reference](docs/CUBE.md) describes the supported keywords, the data layout, the export format and the limits.

## Example

Run the [example](example/lutkit_example.dart) from a local checkout.

```sh
dart pub get
dart run example/lutkit_example.dart
```

See the [contributing guidelines](CONTRIBUTING.md) for development setup and checks.

---

Built for **[Focale](https://focale-editor.app)**, an advanced local image editor. Discover what these packages make possible in a real creative workflow.

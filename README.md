<p align="center">
  <img src="screenshots/overview.png" alt="LutKit package illustration" width="180">
</p>

# LutKit

LutKit reads, samples and writes CUBE color lookup tables in Dart. It is meant for image and video applications that apply looks or calibration tables exported by color grading tools.

One-dimensional curves and three-dimensional grids share the same API. LutKit expands 1D files into a grid, so a renderer only needs trilinear sampling. It is written in pure Dart and runs in Flutter applications, on the server and on the web.

## Supported features

- Adobe CUBE files with titles, comments, per-channel domains and DaVinci Resolve input ranges.
- 1D curves expanded into RGB grids, kept exactly up to 64 entries.
- Trilinear sampling over immutable 32-bit float storage, with values outside 0–1 preserved for HDR tables.
- Background decoding of large files, JSON storage and export as a 3D CUBE file.

## Installation

Add LutKit to a Dart project:

```sh
dart pub add lutkit
```

For a Flutter project, use `flutter pub add lutkit` instead.

## Usage

This complete program decodes a table that reverses the blue channel, samples a color and prints the table as a 3D CUBE file:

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

Sampling takes and returns RGB components in the table's own color space. Converting colors into that space, and handling alpha, is up to your application. For large files, `CubeColorLookupCodec.decodeAsync` parses in a background isolate.

## More documentation

- [CUBE technical reference](docs/CUBE.md): supported keywords, data layout, domains, export and storage formats, limits and unsupported data.
- [API reference](https://pub.dev/documentation/lutkit/latest/)

## Example and development

The [example](example/lutkit_example.dart) contains the program above. Run it from a local checkout:

```sh
dart pub get
dart run example/lutkit_example.dart
```

See the [contributing guidelines](CONTRIBUTING.md) for development setup and checks.

---

Built for **[Focale](https://focale-editor.app)**, an advanced local image editor. Discover what these packages make possible in a real creative workflow.

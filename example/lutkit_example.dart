import 'dart:convert';

import 'package:lutkit/lutkit.dart';

/// Reverses the blue channel and exports the resulting RGB cube.
void main() {
  final ColorLookupTable lut = CubeColorLookupCodec.decode(utf8.encode('TITLE "Reverse blue"\nLUT_1D_SIZE 2\n0 0 1\n1 1 0'));
  print(lut.sample(0.5, 0.25, 0.75));
  print(utf8.decode(CubeColorLookupCodec.encode(lut)));
}

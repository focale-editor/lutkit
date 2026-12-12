import 'dart:convert';
import 'dart:typed_data';

import 'package:checks/checks.dart';
import 'package:lutkit/lutkit.dart';
import 'package:test/test.dart';

/// Exercises CUBE decoding, encoding, sampling and validation.
void main() {
  group('CUBE decoding', () {
    test('preserves a three-dimensional identity cube and its domain', () {
      final ColorLookupTable table = CubeColorLookupCodec.decode(
        _cube('''
TITLE "Identity"
LUT_3D_SIZE 2
DOMAIN_MIN -1 -2 -3
DOMAIN_MAX 1 2 3
0 0 0
1 0 0
0 1 0
1 1 0
0 0 1
1 0 1
0 1 1
1 1 1
'''),
        fallbackName: 'identity.cube',
      );

      check(table.name).equals('Identity');
      check(table.size).equals(2);
      check(table.domainMinimum).deepEquals([-1, -2, -3]);
      check(table.domainMaximum).deepEquals([1, 2, 3]);
      final (double, double, double) sample = table.sample(0, 0, 0);
      check(sample.$1).isCloseTo(0.5, 1e-9);
      check(sample.$2).isCloseTo(0.5, 1e-9);
      check(sample.$3).isCloseTo(0.5, 1e-9);
    });

    test('expands a one-dimensional table into independent channel curves', () {
      final ColorLookupTable table = CubeColorLookupCodec.decode(
        _cube('''
LUT_1D_SIZE 2
1 0 0.25
0 1 0.75
'''),
        fallbackName: 'curves.cube',
      );

      final (double, double, double) sample = table.sample(0.25, 0.5, 1);
      check(sample.$1).isCloseTo(0.75, 1e-9);
      check(sample.$2).isCloseTo(0.5, 1e-9);
      check(sample.$3).isCloseTo(0.75, 1e-9);
    });

    test('moves sizeable text parsing to a sendable background result', () async {
      final StringBuffer source = StringBuffer();
      for (int index = 0; index < CubeColorLookupCodec.isolateThresholdBytes ~/ 10; index++) {
        source.writeln('# padding');
      }
      source.write('''
LUT_3D_SIZE 2
0 0 0
1 0 0
0 1 0
1 1 0
0 0 1
1 0 1
0 1 1
1 1 1
''');

      final ColorLookupTable table = await CubeColorLookupCodec.decodeAsync(
        _cube(source.toString()),
        fallbackName: 'background.cube',
      );

      check(table.size).equals(2);
      check(table.sample(0.25, 0.5, 0.75).$1).isCloseTo(0.25, 1e-9);
    });

    test('rejects truncated and oversized tables', () {
      check(
        () => CubeColorLookupCodec.decode(
          _cube('LUT_3D_SIZE 2\n0 0 0'),
          fallbackName: 'truncated.cube',
        ),
      ).throws<CubeColorLookupFormatException>();
      check(
        () => CubeColorLookupCodec.decode(
          _cube('LUT_3D_SIZE 65'),
          fallbackName: 'large.cube',
        ),
      ).throws<CubeColorLookupFormatException>();
    });
  });

  test('rejects repeated declarations, overflowing domains and oversized async input', () async {
    for (final String directive in ['LUT_1D_SIZE 2', 'LUT_3D_SIZE 2', 'DOMAIN_MIN -1e308 0 0\nDOMAIN_MAX 1e308 1 1']) {
      expect(() => CubeColorLookupCodec.decode(_cube('LUT_1D_SIZE 2\n$directive\n0 0 0\n1 1 1')), throwsFormatException);
    }
    await expectLater(CubeColorLookupCodec.decodeAsync(Uint8List(CubeColorLookupCodec.maximumEncodedBytes + 1)), throwsFormatException);
    expect(ColorLookupTable.fromJson({'size': 1 << 30, 'values': []}), isNull);
  });

  test('3D encoding preserves domain, title, and RGB order', () {
    final ColorLookupTable input = CubeColorLookupCodec.decode(_cube('TITLE "Ink #1" # retained\nLUT_1D_SIZE 2\nDOMAIN_MIN -1 0 0\n0 0 1\n1 1 0'));
    final ColorLookupTable output = CubeColorLookupCodec.decode(CubeColorLookupCodec.encode(input));
    expect(output, input);
    expect(output.sample(0, 0.25, 0.75), (0.5, 0.25, 0.25));
    expect(output.sample(-2, 2, 0), (0, 1, 1));
    expect(() => output.values[0] = 4, throwsUnsupportedError);
  });

  test('non-finite samples, reversed domains and malformed text fail', () {
    for (final String source in ['NaN 1 1\n', '1e80 0 1\n', 'DOMAIN_MAX 1 -1 1\n1 1 1\n']) {
      expect(() => CubeColorLookupCodec.decode(_cube('LUT_1D_SIZE 2\n0 0 0\n$source')), throwsFormatException);
    }
    expect(() => CubeColorLookupCodec.decode(Uint8List.fromList([0xff])), throwsFormatException);
  });

  test('input range directives set the domain of every channel', () {
    final ColorLookupTable table = CubeColorLookupCodec.decode(_cube('LUT_3D_INPUT_RANGE 0 2\nLUT_3D_SIZE 2\n${List.filled(8, '0 0 0').join('\n')}'));
    expect(table.domainMinimum, [0, 0, 0]);
    expect(table.domainMaximum, [2, 2, 2]);
    expect(() => CubeColorLookupCodec.decode(_cube('LUT_1D_INPUT_RANGE 0\nLUT_1D_SIZE 2\n0 0 0\n1 1 1')), throwsFormatException);
  });

  test('long one-dimensional curves are resampled onto the largest grid', () {
    const int size = 1024;
    final String rows = [for (int index = 0; index < size; index++) '${index / (size - 1)} ${1 - index / (size - 1)} 0.5'].join('\n');
    final ColorLookupTable table = CubeColorLookupCodec.decode(_cube('LUT_1D_SIZE $size\n$rows'));
    expect(table.size, ColorLookupTable.maximumSize);
    final ColorLookupTable short = CubeColorLookupCodec.decode(_cube('LUT_1D_SIZE 7\n${[for (int index = 0; index < 7; index++) '0.$index 0.$index 0.$index'].join('\n')}'));
    expect(
      short.values.sublist(0, 21),
      Float32List.fromList([
        for (int index = 0; index < 7; index++) ...[index / 10, 0, 0],
      ]),
    );
    final (double red, double green, double blue) = table.sample(0.3, 0.3, 0.9);
    expect(red, closeTo(0.3, 1e-4));
    expect(green, closeTo(0.7, 1e-4));
    expect(blue, closeTo(0.5, 1e-6));
  });
}

/// Encodes a readable CUBE fixture as immutable test input bytes.
Uint8List _cube(String source) => Uint8List.fromList(utf8.encode(source));

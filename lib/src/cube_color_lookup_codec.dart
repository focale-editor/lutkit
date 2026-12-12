import 'dart:convert';
import 'dart:typed_data';

import 'package:lutkit/src/background.dart' if (dart.library.io) 'package:lutkit/src/background_native.dart';
import 'package:lutkit/src/color_lookup_table.dart';

/// Reports an invalid or unsupported Adobe CUBE lookup file.
final class CubeColorLookupFormatException extends FormatException {
  /// Creates a lookup parsing failure with a user-facing [message].
  const CubeColorLookupFormatException(super.message, [super.source]);
}

/// Decodes bounded one-dimensional and three-dimensional `.cube` lookup files.
abstract final class CubeColorLookupCodec {
  /// Largest encoded CUBE source accepted from an untrusted file.
  static const int maximumEncodedBytes = 32 * 1024 * 1024;

  /// Input size above which text parsing leaves the user-interface isolate.
  static const int isolateThresholdBytes = 256 * 1024;

  /// Largest accepted number of entries in a one-dimensional table.
  ///
  /// Larger tables than [ColorLookupTable.maximumSize] are resampled linearly
  /// onto a grid of that size.
  static const int maximumOneDimensionalSize = 65536;

  /// Writes the resolved table as a three-dimensional UTF-8 CUBE file.
  ///
  /// One-dimensional inputs have already been expanded. The export contains
  /// neither the original comments nor vendor directives.
  static Uint8List encode(ColorLookupTable table) {
    final String title = table.name.replaceAll(RegExp(r'["\r\n]'), ' ').trim();
    if (title.length > 65528) {
      throw const CubeColorLookupFormatException('Title exceeds the CUBE line limit.');
    }
    final StringBuffer output = StringBuffer()
      ..writeln('TITLE "$title"')
      ..writeln('LUT_3D_SIZE ${table.size}')
      ..writeln('DOMAIN_MIN ${table.domainMinimum.join(' ')}')
      ..writeln('DOMAIN_MAX ${table.domainMaximum.join(' ')}');
    final Float32List values = table.values;
    for (int sample = 0; sample < values.length; sample += 3) {
      output.writeln('${values[sample]} ${values[sample + 1]} ${values[sample + 2]}');
    }
    return utf8.encode(output.toString());
  }

  /// Parses [bytes] and resolves them into a portable three-dimensional cube.
  static ColorLookupTable decode(
    Uint8List bytes, {
    String fallbackName = 'Untitled',
  }) => _toTable(_decode(bytes, fallbackName: fallbackName));

  /// Parses [bytes] away from the user-interface isolate when it is sizeable.
  static Future<ColorLookupTable> decodeAsync(
    Uint8List bytes, {
    String fallbackName = 'Untitled',
  }) async {
    // Reject oversized input before the isolate boundary can copy its buffer.
    _checkLength(bytes);
    final _DecodedColorLookup decoded = bytes.lengthInBytes >= isolateThresholdBytes
        ? await runBackgroundTask(
            () => _decode(bytes, fallbackName: fallbackName),
          )
        : _decode(bytes, fallbackName: fallbackName);
    return _toTable(decoded);
  }

  /// Checks the transport limit before decoding or sending an isolate message.
  static void _checkLength(Uint8List bytes) {
    if (bytes.lengthInBytes > maximumEncodedBytes) {
      throw const CubeColorLookupFormatException(
        'The lookup file exceeds the supported byte limit.',
      );
    }
  }

  /// Parses and validates the textual structure without constructing the final table.
  static _DecodedColorLookup _decode(
    Uint8List bytes, {
    required String fallbackName,
  }) {
    _checkLength(bytes);
    final String source;
    try {
      source = utf8.decode(bytes, allowMalformed: false).replaceFirst('\uFEFF', '');
    } on FormatException {
      throw const CubeColorLookupFormatException(
        'The lookup file is not valid UTF-8 text.',
      );
    }

    String name = fallbackName;
    int? cubeSize;
    int? oneDimensionalSize;
    List<double> domainMinimum = const [0, 0, 0];
    List<double> domainMaximum = const [1, 1, 1];
    final List<double> samples = [];
    int lineIndex = -1;
    for (final String raw in LineSplitter.split(source)) {
      lineIndex++;
      final String line = _withoutComment(raw).trim();
      if (line.isEmpty) {
        continue;
      }
      if (line.length > 65536) {
        throw CubeColorLookupFormatException('Line ${lineIndex + 1} exceeds 65536 characters.');
      }
      final List<String> fields = line.split(RegExp(r'\s+'));
      final String directive = fields.first.toUpperCase();
      switch (directive) {
        case 'TITLE':
          name = _title(line.substring(fields.first.length), fallbackName);
        case 'LUT_3D_SIZE':
          if (cubeSize != null) {
            throw CubeColorLookupFormatException('Duplicate size declaration on line ${lineIndex + 1}.');
          }
          cubeSize = _size(fields, lineIndex);
        case 'LUT_1D_SIZE':
          if (oneDimensionalSize != null) {
            throw CubeColorLookupFormatException('Duplicate size declaration on line ${lineIndex + 1}.');
          }
          oneDimensionalSize = _size(fields, lineIndex, maximum: maximumOneDimensionalSize);
        case 'LUT_1D_INPUT_RANGE' || 'LUT_3D_INPUT_RANGE':
          final (double minimum, double maximum) = _range(fields, lineIndex);
          domainMinimum = [minimum, minimum, minimum];
          domainMaximum = [maximum, maximum, maximum];
        case 'DOMAIN_MIN':
          domainMinimum = _triplet(fields, lineIndex);
        case 'DOMAIN_MAX':
          domainMaximum = _triplet(fields, lineIndex);
        default:
          final List<double>? sample = _sample(fields);
          if (sample == null) {
            if (_looksLikeDirective(directive) && double.tryParse(fields.first) == null) {
              continue;
            }
            throw CubeColorLookupFormatException(
              'Invalid lookup sample on line ${lineIndex + 1}.',
            );
          }
          if (samples.length >= _maximumSampleComponents) {
            throw const CubeColorLookupFormatException('Too many RGB samples.');
          }
          samples.addAll(sample);
      }
    }

    if (cubeSize != null && oneDimensionalSize != null) {
      throw const CubeColorLookupFormatException(
        'A lookup file cannot declare both LUT_1D_SIZE and LUT_3D_SIZE.',
      );
    }
    if (cubeSize case final int size) {
      return _threeDimensional(
        name: name,
        size: size,
        samples: samples,
        domainMinimum: domainMinimum,
        domainMaximum: domainMaximum,
      );
    }
    if (oneDimensionalSize case final int size) {
      return _oneDimensional(
        name: name,
        size: size,
        samples: samples,
        domainMinimum: domainMinimum,
        domainMaximum: domainMaximum,
      );
    }
    throw const CubeColorLookupFormatException(
      'The lookup file does not declare a table size.',
    );
  }

  /// Creates the immutable domain value and normalizes validation failures.
  static ColorLookupTable _toTable(_DecodedColorLookup decoded) {
    try {
      return ColorLookupTable(
        name: decoded.name,
        size: decoded.size,
        values: decoded.values,
        domainMinimum: decoded.domainMinimum,
        domainMaximum: decoded.domainMaximum,
      );
    } on ArgumentError catch (error) {
      throw CubeColorLookupFormatException(error.message.toString());
    }
  }

  /// Removes a CUBE comment without treating quoted title text as a comment.
  static String _withoutComment(String line) {
    bool quoted = false;
    for (int index = 0; index < line.length; index++) {
      if (line.codeUnitAt(index) == 0x22) {
        quoted = !quoted;
      } else if (!quoted && line.codeUnitAt(index) == 0x23) {
        return line.substring(0, index);
      }
    }
    return line;
  }

  /// Reads a quoted or bare title, falling back when it is empty.
  static String _title(String source, String fallback) {
    final String trimmed = source.trim();
    if (trimmed.length >= 2 && trimmed.startsWith('"') && trimmed.endsWith('"')) {
      final String title = trimmed.substring(1, trimmed.length - 1).trim();
      return title.isEmpty ? fallback : title;
    }
    return trimmed.isEmpty ? fallback : trimmed;
  }

  /// Reads and bounds one LUT size directive.
  static int _size(List<String> fields, int lineIndex, {int maximum = ColorLookupTable.maximumSize}) {
    final int? size = fields.length == 2 ? int.tryParse(fields[1]) : null;
    if (size == null || size < ColorLookupTable.minimumSize || size > maximum) {
      throw CubeColorLookupFormatException(
        'Unsupported lookup size on line ${lineIndex + 1}.',
      );
    }
    return size;
  }

  /// Reads one finite RGB directive triplet.
  static List<double> _triplet(List<String> fields, int lineIndex) {
    final List<double>? values = _sample(fields.skip(1).toList());
    if (values == null) {
      throw CubeColorLookupFormatException(
        'Invalid lookup domain on line ${lineIndex + 1}.',
      );
    }
    return values;
  }

  /// Reads the shared minimum and maximum of an input range directive.
  static (double, double) _range(List<String> fields, int lineIndex) {
    final double? minimum = fields.length == 3 ? double.tryParse(fields[1]) : null;
    final double? maximum = fields.length == 3 ? double.tryParse(fields[2]) : null;
    if (minimum == null || maximum == null || !minimum.isFinite || !maximum.isFinite) {
      throw CubeColorLookupFormatException(
        'Invalid lookup input range on line ${lineIndex + 1}.',
      );
    }
    return (minimum, maximum);
  }

  /// Reads exactly three finite numbers.
  static List<double>? _sample(List<String> fields) {
    if (fields.length != 3) {
      return null;
    }
    final List<double> values = [];
    for (final String field in fields) {
      final double? value = double.tryParse(field);
      if (value == null || !value.isFinite) {
        return null;
      }
      values.add(value);
    }
    return values;
  }

  /// Whether an unknown token is an ignorable metadata directive.
  static bool _looksLikeDirective(String value) => RegExp(r'^[A-Z][A-Z0-9_]*$').hasMatch(value);

  /// Validates a native three-dimensional sample list.
  static _DecodedColorLookup _threeDimensional({
    required String name,
    required int size,
    required List<double> samples,
    required List<double> domainMinimum,
    required List<double> domainMaximum,
  }) {
    final int expected = size * size * size * 3;
    if (samples.length != expected) {
      throw CubeColorLookupFormatException(
        'The table declares $size³ samples but contains ${samples.length ~/ 3}.',
      );
    }
    return _DecodedColorLookup(
      name: name,
      size: size,
      values: Float32List.fromList(samples),
      domainMinimum: domainMinimum,
      domainMaximum: domainMaximum,
    );
  }

  /// Expands three independent one-dimensional curves into one RGB cube.
  static _DecodedColorLookup _oneDimensional({
    required String name,
    required int size,
    required List<double> samples,
    required List<double> domainMinimum,
    required List<double> domainMaximum,
  }) {
    if (samples.length != size * 3) {
      throw CubeColorLookupFormatException(
        'The table declares $size samples but contains ${samples.length ~/ 3}.',
      );
    }
    final int edge = size < ColorLookupTable.maximumSize ? size : ColorLookupTable.maximumSize;
    // Each channel curve is sampled once per grid coordinate.
    final List<Float64List> curves = [
      for (int channel = 0; channel < 3; channel++) Float64List.fromList([for (int grid = 0; grid < edge; grid++) _curveAt(samples, size, channel, grid * (size - 1) / (edge - 1))]),
    ];
    final Float32List cube = Float32List(edge * edge * edge * 3);
    int destination = 0;
    for (int blue = 0; blue < edge; blue++) {
      for (int green = 0; green < edge; green++) {
        for (int red = 0; red < edge; red++) {
          cube[destination++] = curves[0][red];
          cube[destination++] = curves[1][green];
          cube[destination++] = curves[2][blue];
        }
      }
    }
    return _DecodedColorLookup(
      name: name,
      size: edge,
      values: cube,
      domainMinimum: domainMinimum,
      domainMaximum: domainMaximum,
    );
  }
}

/// Largest number of sample components a single file may contain.
const int _maximumSampleComponents = ColorLookupTable.maximumSize * ColorLookupTable.maximumSize * ColorLookupTable.maximumSize * 3;

/// Linearly samples [channel] of a one-dimensional table at entry [position].
///
/// An integral [position] returns the stored entry exactly.
double _curveAt(List<double> samples, int size, int channel, double position) {
  final int lower = position.floor().clamp(0, size - 1);
  final int upper = lower + 1 < size ? lower + 1 : lower;
  final double amount = position - lower;
  final double start = samples[lower * 3 + channel];
  return start + (samples[upper * 3 + channel] - start) * amount;
}

/// Sendable CUBE payload returned by background text parsing.
final class _DecodedColorLookup {
  /// User-facing table name.
  final String name;

  /// Number of samples on every cube axis.
  final int size;

  /// Float32 RGB triples in red-fastest cube order.
  final Float32List values;

  /// Minimum represented input for every channel.
  final List<double> domainMinimum;

  /// Maximum represented input for every channel.
  final List<double> domainMaximum;

  /// Creates a parsed lookup payload ready for domain validation.
  const _DecodedColorLookup({
    required this.name,
    required this.size,
    required this.values,
    required this.domainMinimum,
    required this.domainMaximum,
  });
}

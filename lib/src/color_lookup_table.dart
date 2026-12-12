import 'dart:math' as math;
import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// A portable RGB color lookup cube with red-fastest storage.
@immutable
final class ColorLookupTable with Equatable {
  /// Smallest supported number of samples along one axis.
  static const int minimumSize = 2;

  /// Largest accepted axis size, bounding persistence and GPU texture memory.
  static const int maximumSize = 64;

  /// User-visible name retained from the imported table.
  final String name;

  /// Number of samples along each of the red, green, and blue axes.
  final int size;

  /// RGB triples in blue-major, green-middle, red-fastest order.
  final Float32List values;

  /// Lowest input value represented along each source channel.
  final List<double> domainMinimum;

  /// Highest input value represented along each source channel.
  final List<double> domainMaximum;

  /// Compact content identity, suitable for cache keys.
  late final String effectSignature;

  /// Creates a validated immutable lookup table.
  ColorLookupTable({
    required this.name,
    required this.size,
    required List<double> values,
    List<double> domainMinimum = const [0, 0, 0],
    List<double> domainMaximum = const [1, 1, 1],
  }) : values = Float32List.fromList(values).asUnmodifiableView(),
       domainMinimum = List<double>.unmodifiable(domainMinimum),
       domainMaximum = List<double>.unmodifiable(domainMaximum) {
    if (size < minimumSize || size > maximumSize) {
      throw RangeError.range(
        size,
        minimumSize,
        maximumSize,
        'size',
      );
    }
    final int expected = size * size * size * 3;
    if (this.values.length != expected || this.values.any((value) => !value.isFinite)) {
      throw ArgumentError.value(
        values.length,
        'values',
        'A $size³ RGB table needs $expected finite components',
      );
    }
    if (this.domainMinimum.length != 3 ||
        this.domainMaximum.length != 3 ||
        this.domainMinimum.any((value) => !value.isFinite) ||
        this.domainMaximum.any((value) => !value.isFinite) ||
        Iterable<int>.generate(3).any(
          (channel) => this.domainMaximum[channel] <= this.domainMinimum[channel] || !(this.domainMaximum[channel] - this.domainMinimum[channel]).isFinite,
        )) {
      throw ArgumentError(
        'Color lookup domains need three finite, increasing channel ranges',
      );
    }
    effectSignature = _buildEffectSignature(
      size,
      this.values,
      this.domainMinimum,
      this.domainMaximum,
    );
  }

  /// Interpolates adjacent samples in one grid cell.
  static double _mix(double start, double end, double amount) => start + (end - start) * amount;

  /// Samples the table with trilinear interpolation.
  (double, double, double) sample(double red, double green, double blue) {
    final double scaledRed = _normalize(red, 0) * (size - 1);
    final double scaledGreen = _normalize(green, 1) * (size - 1);
    final double scaledBlue = _normalize(blue, 2) * (size - 1);
    final int lowerRed = scaledRed.floor();
    final int lowerGreen = scaledGreen.floor();
    final int lowerBlue = scaledBlue.floor();
    // Offsets of the cell's eight corners in [values], and how far in it lies.
    final int redStep = (math.min(lowerRed + 1, size - 1) - lowerRed) * 3;
    final int greenStep = (math.min(lowerGreen + 1, size - 1) - lowerGreen) * size * 3;
    final int blueStep = (math.min(lowerBlue + 1, size - 1) - lowerBlue) * size * size * 3;
    final int origin = ((lowerBlue * size + lowerGreen) * size + lowerRed) * 3;
    final double redAmount = scaledRed - lowerRed;
    final double greenAmount = scaledGreen - lowerGreen;
    final double blueAmount = scaledBlue - lowerBlue;

    /// Interpolates [channel] across the eight surrounding lattice points.
    double component(int channel) {
      final int corner = origin + channel;
      final double x00 = _mix(values[corner], values[corner + redStep], redAmount);
      final double x10 = _mix(values[corner + greenStep], values[corner + greenStep + redStep], redAmount);
      final double x01 = _mix(values[corner + blueStep], values[corner + blueStep + redStep], redAmount);
      final double x11 = _mix(values[corner + blueStep + greenStep], values[corner + blueStep + greenStep + redStep], redAmount);
      return _mix(_mix(x00, x10, greenAmount), _mix(x01, x11, greenAmount), blueAmount);
    }

    return (component(0), component(1), component(2));
  }

  /// Serializes the resolved cube into project-compatible values.
  Map<String, Object?> toJson() => {
    'name': name,
    'size': size,
    'values': values,
    if (domainMinimum.any((value) => value != 0)) 'domainMinimum': domainMinimum,
    if (domainMaximum.any((value) => value != 1)) 'domainMaximum': domainMaximum,
  };

  /// Restores a validated table, or returns `null` for malformed data.
  static ColorLookupTable? fromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    final Object? rawSize = json['size'];
    final Object? rawValues = json['values'];
    if (rawSize is! int || rawSize < minimumSize || rawSize > maximumSize || rawValues is! List || rawValues.length != rawSize * rawSize * rawSize * 3) {
      return null;
    }
    try {
      return ColorLookupTable(
        name: json['name'] is String ? json['name']! as String : 'Color Lookup',
        size: rawSize,
        values: [
          for (final Object? value in rawValues)
            if (value is num) value.toDouble() else double.nan,
        ],
        domainMinimum: _triplet(json['domainMinimum'], const [0, 0, 0]),
        domainMaximum: _triplet(json['domainMaximum'], const [1, 1, 1]),
      );
    } on ArgumentError {
      return null;
    }
  }

  /// Reads one persisted channel triplet or returns [fallback].
  static List<double> _triplet(Object? value, List<double> fallback) {
    if (value is! List || value.length != 3 || value.any((entry) => entry is! num)) {
      return fallback;
    }
    return [for (final Object? entry in value) (entry! as num).toDouble()];
  }

  /// Maps one input channel through the table's declared domain.
  double _normalize(double value, int channel) => ((value - domainMinimum[channel]) / (domainMaximum[channel] - domainMinimum[channel])).clamp(0.0, 1.0);

  /// Hashes exact table values once instead of serializing them every frame.
  static String _buildEffectSignature(
    int size,
    List<double> values,
    List<double> domainMinimum,
    List<double> domainMaximum,
  ) {
    int first = 0x811C9DC5 ^ size;
    int second = 0x9E3779B9 ^ (size << 16);
    int index = 0;

    /// Folds [samples] into both running hashes, in order.
    void add(List<double> samples) {
      for (final double value in samples) {
        final int sample = value.hashCode ^ index++;
        first = ((first ^ sample) * 0x01000193) & 0xFFFFFFFF;
        second = ((second ^ (sample + 0x6D)) * 0x85EBCA6B) & 0xFFFFFFFF;
      }
    }

    add(domainMinimum);
    add(domainMaximum);
    add(values);
    return '${first.toRadixString(16).padLeft(8, '0')}'
        '${second.toRadixString(16).padLeft(8, '0')}';
  }

  @override
  List<Object?> get props => [
    name,
    size,
    values,
    domainMinimum,
    domainMaximum,
  ];
}

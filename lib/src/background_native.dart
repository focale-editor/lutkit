import 'dart:isolate';

/// Parses large inputs on a worker isolate.
Future<T> runBackgroundTask<T>(T Function() parse) => Isolate.run(parse);

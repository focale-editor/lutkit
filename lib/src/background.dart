/// Lets the browser handle pending events before a synchronous parse.
Future<T> runBackgroundTask<T>(T Function() parse) => Future<T>(parse);

/// Only the web has EventSource; elsewhere the stream is read with dio.
Stream<(String, String)> openEventSource(Uri url, List<String> types) =>
    Stream.error(UnsupportedError('EventSource is only available on the web'));

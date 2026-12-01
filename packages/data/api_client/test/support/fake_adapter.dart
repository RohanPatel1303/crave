import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

final class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions options) respond;
  final requests = <RequestOptions>[];

  /// The headers of each request as sent.
  ///
  /// Unlike [requests], these are copied on each send: a 401 retry sends the
  /// same `RequestOptions` again, so its headers change after the first send.
  final sentHeaders = <Map<String, Object?>>[];

  /// The body of each request as sent, or null when it had none.
  final bodies = <String?>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    sentHeaders.add(Map.of(options.headers));
    bodies.add(
      requestStream == null
          ? null
          : utf8.decode(await requestStream.expand((chunk) => chunk).toList()),
    );
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

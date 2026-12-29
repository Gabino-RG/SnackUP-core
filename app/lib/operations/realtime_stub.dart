class OperationsRealtime {
  OperationsRealtime({
    required Uri baseUri,
    required String businessId,
    required Future<String> Function() token,
    required void Function() changed,
    void Function()? catalogChanged,
    required void Function(bool) connected,
  });
  OperationsRealtime.admin({
    required Uri baseUri,
    required Future<String> Function() token,
    required void Function() changed,
    required void Function(bool) connected,
  });
  void start() {}
  void close() {}
}

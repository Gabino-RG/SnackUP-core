(Stream<void>, void Function()) connect(String key) =>
    (const Stream<void>.empty(), () {});

bool pending(String key) => false;

void setPending(String key, bool value) {}

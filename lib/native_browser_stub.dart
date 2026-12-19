bool get nativeSupported => false;
String? readNativeSession() => null;
void writeNativeSession(String token) => throw UnsupportedError('Windows only');
void clearNativeSession() {}
Future<Map<String,String>> nativeBrowserSignIn(Uri origin) async => throw UnsupportedError('Windows only');

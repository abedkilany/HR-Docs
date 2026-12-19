import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:url_launcher/url_launcher.dart';
import 'session_vault.dart';

bool get nativeSupported => Platform.isWindows;
final _vault=WindowsSessionVault(target:'AliBabaHR/V050/DEV/StaffSession/v1');
String? readNativeSession()=>nativeSupported?_vault.read():null;
void writeNativeSession(String token)=>_vault.write(token);
void clearNativeSession(){if(nativeSupported)_vault.clear();}
String _random(){final rng=Random.secure();return base64UrlEncode(List<int>.generate(32,(_)=>rng.nextInt(256))).replaceAll('=','');}
Future<Map<String,String>> nativeBrowserSignIn(Uri origin) async {
  if(!nativeSupported)throw UnsupportedError('Windows only');
  final verifier=_random(),state=_random();
  final challenge=base64UrlEncode(sha256.convert(utf8.encode(verifier)).bytes).replaceAll('=','');
  final server=await HttpServer.bind(InternetAddress.loopbackIPv4,0,shared:false);
  final result=Completer<Map<String,String>>();
  final subscription=server.listen((req) async {
    final q=req.uri.queryParameters;
    final ticket=q['ticket'];
    final valid=!result.isCompleted&&req.method=='GET'&&req.uri.path=='/callback'&&req.headers.value(HttpHeaders.hostHeader)=='127.0.0.1:${server.port}'&&q['state']==state&&ticket!=null&&ticket.length<=2048&&RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$').hasMatch(ticket);
    req.response.statusCode=valid?200:400;
    req.response.headers.set('Cache-Control','no-store');
    req.response.headers.set('Referrer-Policy','no-referrer');
    req.response.headers.set('Content-Security-Policy',"default-src 'none'; frame-ancestors 'none'");
    req.response.headers.contentType=ContentType.html;
    req.response.write(valid?'<!doctype html><meta charset="utf-8"><h1>Return to Ali Baba HR / عد إلى التطبيق</h1><p>The app will confirm sign-in.</p>':'Invalid callback.');
    try{await req.response.close();}catch(_){/* connection closed */}
    if (valid && !result.isCompleted) {
      result.complete({'state': state, 'verifier': verifier, 'ticket': ticket});
    }
  },onError:(Object e){if(!result.isCompleted)result.completeError(StateError('LOGIN_CALLBACK_FAILED'));});
  try{
    final url=origin.replace(path:'/native/start',queryParameters:{'state':state,'challenge':challenge,'port':'${server.port}'});
    if(!await launchUrl(url,mode:LaunchMode.externalApplication))throw StateError('LOGIN_OPEN_FAILED');
    return await result.future.timeout(const Duration(minutes:10));
  }finally{await subscription.cancel();await server.close(force:true);}
}

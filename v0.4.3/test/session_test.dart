import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ali_baba_recruitment/google.dart';
import 'package:ali_baba_recruitment/session_vault.dart';
import 'package:ali_baba_recruitment/store.dart';
import 'package:ali_baba_recruitment/model.dart';

const config={'installed':{'client_id':'test.apps.googleusercontent.com','client_secret':'dummy'}};
const otherConfig={'installed':{'client_id':'other.apps.googleusercontent.com','client_secret':'dummy'}};
String saved([String refresh='offline-test'])=>jsonEncode({'client':'test.apps.googleusercontent.com','refresh':refresh});
class MemoryVault implements SessionVault {
  MemoryVault([this.value]);
  String? value;
  bool rejectWrite=false,rejectClear=false;
  @override String? read()=>value;
  @override void write(String v){if(rejectWrite)throw StateError('vault unavailable');value=v;}
  @override void clear(){if(rejectClear)throw StateError('vault unavailable');value=null;}
}
Map<String,dynamic> tokens([String access='access-test'])=>{'access_token':access,'expires_in':3600};
GoogleSession restore(MemoryVault v,TokenExchange exchange)=>GoogleSession(vault:v,exchange:exchange)..configure(config,restoreExisting:true)..restore();
Future<bool> fakeBrowser(Uri auth) async {
  final redirect=Uri.parse(auth.queryParameters['redirect_uri']!).replace(queryParameters:{'state':auth.queryParameters['state']!,'code':'test-code'});
  final c=HttpClient();
  try{final req=await c.getUrl(redirect);final response=await req.close();await response.drain<void>();return response.statusCode==200;}finally{c.close(force:true);}
}
class FakeGoogle extends GoogleSession {
  FakeGoogle(SessionVault v,TokenExchange exchange):super(vault:v,exchange:exchange);
  int sourceReads=0,journalReads=0;
  @override Future<Map<String,dynamic>> accountIdentity() async=>{'displayName':'Test HR','emailAddress':'hr@example.invalid','permissionId':'test-account','me':true};
  @override Future<dynamic> applications()async{await token();sourceReads++;return {'values':[['Timestamp','Which department','Full Name','Phone Number','Email Address']]};}
  @override Future<dynamic> journal()async{await token();journalReads++;return {'values':[journalHeaders]};}
}
void main(){
  test('Interactive login saves refresh only and restart renews without browser',()async{
    final vault=MemoryVault();int browser=0;
    final g=GoogleSession(vault:vault,openBrowser:(uri){browser++;return fakeBrowser(uri);},exchange:(f)async{
      expect(f['grant_type'],'authorization_code');expect(f['code'],'test-code');expect(f['code_verifier'],isNotEmpty);return {...tokens(),'refresh_token':'offline-test'};
    })..configure(config);
    await g.signIn();expect(browser,1);expect(vault.value,saved());expect(g.connected,true);
    final next=restore(vault,(f)async{expect(f['grant_type'],'refresh_token');expect(f['refresh_token'],'offline-test');return tokens('renewed');});
    expect(await next.token(),'renewed');expect(vault.value,saved());expect(browser,1);
  });
  test('Startup restores session and automatically loads Google datasets',()async{
    final dir=Directory.systemTemp.createTempSync('hr-session-test');
    final v=MemoryVault(saved());final g=FakeGoogle(v,(f)async=>tokens());
    final store=WorkspaceStore(session:g,directory:dir);
    try{store.storage.writeConfig(jsonEncode(config));await store.initialize();expect(store.ready,true);expect(store.loaded,true);expect(g.sourceReads,1);expect(g.journalReads,1);}finally{store.dispose();dir.deleteSync(recursive:true);}
  });
  test('Concurrent callers share a single refresh; rotated token is persisted',()async{
    final v=MemoryVault(saved());final response=Completer<Map<String,dynamic>>();int calls=0;
    final g=restore(v,(f){calls++;return response.future;});final one=g.token(),two=g.token();
    response.complete({...tokens(),'refresh_token':'rotated'});expect(await one,'access-test');expect(await two,'access-test');expect(calls,1);expect(v.value,saved('rotated'));
  });
  test('Offline or temporary Google error preserves refresh token for retry',()async{
    final v=MemoryVault(saved());int calls=0;final g=restore(v,(f)async{calls++;if(calls==1)throw const SocketException('offline');if(calls==2)throw const GoogleAuthorizationError(503,'temporarily_unavailable');return tokens();});
    await expectLater(g.token(),throwsA(isA<SocketException>()));expect(g.connected,true);expect(v.value,saved());await expectLater(g.token(),throwsA(isA<GoogleAuthorizationError>()));expect(v.value,saved());expect(await g.token(),'access-test');
  });
  test('Revoked or expired refresh token requires new login and clears saved token',()async{
    final v=MemoryVault(saved());final g=restore(v,(f)async=>throw const GoogleAuthorizationError(400,'invalid_grant'));
    await expectLater(g.token(),throwsA(isA<GoogleAuthorizationError>()));expect(v.value,isNull);expect(g.connected,false);
  });
  test('Disconnect removes credential and prevents automatic restoration',()async{
    final v=MemoryVault(saved());final g=restore(v,(f)async=>tokens());await g.token();g.disconnect();expect(g.connected,false);expect(v.value,isNull);expect(restore(v,(f)async=>tokens()).connected,false);
  });
  test('Credential deletion failure is reported, not falsely shown as logout',(){
    final v=MemoryVault(saved());final g=restore(v,(f)async=>tokens());v.rejectClear=true;expect(g.disconnect,throwsStateError);expect(g.connected,true);expect(v.value,saved());
  });
  test('Changing OAuth client removes saved token; mismatched stored token rejected',(){
    final v=MemoryVault(saved());final g=restore(v,(f)async=>tokens());g.configure(otherConfig);expect(v.value,isNull);expect(g.connected,false);
    v.value=saved();expect(g.restore,throwsStateError);expect(v.value,isNull);expect(g.connected,false);
  });
  test('Vault write failure gives warning and no plaintext fallback',()async{
    final v=MemoryVault(saved())..rejectWrite=true;final g=restore(v,(f)async=>{...tokens(),'refresh_token':'rotated'});
    expect(await g.token(),'access-test');expect(g.sessionWarning,isNotEmpty);expect(v.value,saved());
  });
  test('Real Windows Credential Manager round trip with isolated test target',(){
    final target='AliBabaRecruitment/Test/$pid/${randomToken(8)}';
    final library=Platform.environment['ALI_BABA_VAULT_TEST_DLL'];
    if(library==null||!File(library).existsSync()){
      throw StateError('Build the native vault with Build_Windows.ps1 before running this test.');
    }
    final v=WindowsSessionVault(target:target,libraryPath:library);
    final second=WindowsSessionVault(target:target,libraryPath:library);
    try{
      expect(v.read(),isNull);
      v.clear(); // Missing credential is an idempotent clear, not a failure.
      v.write(saved());
      expect(second.read(),saved());
      v.write(saved('rotated'));
      expect(second.read(),saved('rotated'));
      expect(()=>v.write(''),throwsStateError);
      expect(second.read(),saved('rotated'));
      v.clear();
      expect(second.read(),isNull);
      v.clear();
    }finally{v.clear();}
  },skip:!Platform.isWindows);
}

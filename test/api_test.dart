import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ali_baba_hr_platform/api.dart';
void main(){
  test('Uses only the isolated D1 API with encoded filters',() async {
    final api=HrApi(web:true,location:Uri.parse('$devOrigin/hr/'),client:MockClient((r) async {
      expect(r.url.host,Uri.parse(devOrigin).host);
      if(r.url.path=='/api/v1/me')return http.Response('{"status":"PASS","role":"owner"}',200);
      expect(r.url.path,'/api/v1/operations/applications');
      expect(r.url.queryParameters,{'q':'Ali & محمد','page':'2','archive':'active'});
      return http.Response(jsonEncode({'status':'PASS','items':[],'page':2,'has_more':false,'training_alerts':0}),200);
    }));
    expect(await api.me(),'owner');
    expect(items(await api.applications({'q':'Ali & محمد','archive':'active'},2)),isEmpty);
    api.close();
  });
  test('Refuses old origin and unconfigured Windows',() async {
    final client=MockClient((r)async=>throw StateError('No request expected'));
    for(final api in [HrApi(web:true,location:Uri.parse('https://ali-baba-recruitment.alibabasupermarket13.workers.dev'),client:client),HrApi(web:false,location:Uri.parse(devOrigin),client:client)]){expect(api.available,isFalse);await expectLater(api.me(),throwsA(isA<ApiError>()));}
  });
  test('Expired session not mistaken for a successful response',()async{
    final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r)async=>http.Response('{"status":"UNAUTHORIZED"}',401)));
    await expectLater(api.me(),throwsA(isA<ApiError>().having((e)=>e.status,'status',401)));api.close();
  });
  test('Rejects unknown roles',()async{
    final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r)async=>http.Response('{"status":"PASS","role":"admin"}',200)));
    await expectLater(api.me(),throwsA(isA<ApiError>()));api.close();
  });
  test('Lifecycle uses revision, stable request key and exact matching id',() async {
    const id='12345678-1234-1234-1234-123456789abc';
    final key=newRequestKey();
    expect(key, matches(RegExp(r'^[a-f0-9-]{36}$')));
    var calls=0;
    final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r)async{
      calls++;expect(r.method,'POST');expect(r.url.path,'/api/v1/application/change');
      expect(r.bodyFields,{'id':id,'revision':'2','request_key':key,'action':'edit','notes':'علي & test'});
      return http.Response(jsonEncode({'status':'PASS','id':id}),200);
    }));
    for(var i=0;i<2;i++){await api.change({'id':id,'revision':2},'edit',{'notes':'علي & test'},key);}
    expect(calls,2);api.close();
  });
  test('Lifecycle conflicts and mismatched receipts fail',()async{
    for(final response in [http.Response('{"status":"FAIL","error":"CONFLICT_RELOAD"}',409),http.Response('{"status":"PASS","id":"other"}',200)]){
      final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r)async=>response));
      await expectLater(api.change({'id':'id','revision':1},'archive',{},newRequestKey()),throwsA(isA<ApiError>()));api.close();
    }
  });
  test('Action availability follows roles, archive and training',(){
    expect(allowedActions({'status':'new'},{'archived':true},'hr'),isEmpty);
    expect(allowedActions({'status':'new'},{'archived':true},'owner'),['restore']);
    expect(allowedStatuses({'status':'new'},'hr'),isNot(contains('approved')));
    expect(allowedStatuses({'status':'new'},'owner'),contains('approved'));
    expect(allowedActions({'status':'approved'},{'archived':false},'hr'),contains('train'));
    expect(allowedActions({'status':'approved','training_start':'2026-12-01'},{'archived':false,'days':16},'hr'),contains('archive'));
    expect(allowedActions({'status':'approved','training_start':'2026-12-01'},{'archived':false},'hr'),isNot(contains('train')));
  });
  test('Windows shares the DEV API and transmits its bearer without redirects',() async {
    final token=List.filled(43,'x').join();
    final api=HrApi(web:false,native:true,nativeToken:token,client:MockClient((r)async{
      expect(r.url.origin,devOrigin);expect(r.headers['authorization'],'Bearer $token');expect(r.followRedirects,isFalse);
      return http.Response('{"status":"PASS","role":"hr"}',200);
    }));
    expect(await api.me(),'hr');api.close();
  });
  test('Private attachment bytes must match declared type and size',() async {
    final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r)async{
      expect(r.url.path,'/api/v1/attachment/content');expect(r.url.queryParameters,{'id':'app','file':'file','kind':'staff'});
      return http.Response.bytes([1,2,3],200,headers:{'content-type':'image/png'});
    }));
    final f={'id':'file','kind':'staff','mime_type':'image/png','size_bytes':3};
    expect(await api.attachment('app',f),[1,2,3]);
    await expectLater(api.attachment('app',{...f,'size_bytes':4}),throwsA(isA<ApiError>()));api.close();
  });
  test('Manual creation and removal require a confirmed JSON receipt',() async {
    final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r)async{
      if(r.url.path=='/api/v1/application/create'){
        expect(r.bodyFields['request_key'],'same-key');expect(r.bodyFields['job_id'],'job');
        return http.Response('{"status":"PASS"}',200);
      }
      expect(r.url.path,'/api/v1/attachment/remove');expect(r.url.queryParameters['id'],'app');
      expect(r.bodyFields,{'file':'file','confirm':'yes'});
      return http.Response('{"status":"FAIL","error":"CONFLICT_RELOAD"}',409);
    }));
    await api.createApplication({'job_id':'job','full_name':'Synthetic','phone':'123','email':''},'same-key');
    await expectLater(api.removeAttachment('app','file'),throwsA(isA<ApiError>().having((e)=>e.code,'code','CONFLICT_RELOAD')));api.close();
  });
  test('Multipart replacement carries stable request key and exact scope',() async {
    var calls=0;
    final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r)async{
      calls++;expect(r.url.path,'/api/v1/attachment/upload');expect(r.url.queryParameters,{'id':'app','replace':'old'});
      expect(r.headers['content-type'],startsWith('multipart/form-data;'));
      expect(r.body,contains('same-key'));expect(r.body,contains('synthetic.pdf'));
      return http.Response('{"status":"PASS"}',200);
    }));
    final bytes=Uint8List.fromList(ascii.encode('%PDF-test'));
    await api.uploadAttachment('app','same-key','synthetic.pdf',bytes,replace:'old');
    await expectLater(api.uploadAttachment('app','same-key','bad.exe',bytes),throwsA(isA<ApiError>()));
    expect(calls,1);api.close();
  });
  test('Non-JSON and unconfirmed responses never report success',() async {
    final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r)async=>http.Response('<html>login</html>',200)));
    await expectLater(api.removeAttachment('app','file'),throwsA(isA<ApiError>()));api.close();
  });
}

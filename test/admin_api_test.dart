import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ali_baba_hr_platform/api.dart';
void main(){
  test('Admin read uses isolated API with encoded version identity',() async {
    final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r)async{
      expect(r.url.path,'/api/v1/admin/form-version');
      expect(r.url.queryParameters,{'id':'form','version':'v1','lang':'ar'});
      return http.Response.bytes(utf8.encode(jsonEncode({'status':'PASS','schema':{'title_ar':'عنوان'}})),200,headers:{'content-type':'application/json; charset=utf-8'});
    }));
    expect((await api.adminRead('form-version',{'id':'form','version':'v1','lang':'ar'}))['schema'],{'title_ar':'عنوان'});api.close();
  });
  test('Admin write preserves form revision and rejects conflict',()async{
    final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r)async{
      expect(r.method,'POST');expect(r.url.path,'/api/v1/admin/form-change');expect(r.bodyFields,{'id':'form','revision':'2','action':'publish','confirm':'yes'});
      return http.Response('{"status":"FAIL","error":"CONFLICT_RELOAD"}',409);
    }));
    await expectLater(api.adminWrite('form-change',{'id':'form','revision':'2','action':'publish','confirm':'yes'}),throwsA(isA<ApiError>().having((e)=>e.status,'status',409)));api.close();
  });
  test('Portal CV reads bytes only for the selected receipt and checks MIME and length',() async {
    const id='12345678-1234-1234-1234-123456789abc';
    var calls=0;
    final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r)async{
      calls++;expect(r.url.path,'/api/v1/admin/cv');expect(r.url.queryParameters,{'id':id});
      return http.Response.bytes([1,2,3],200,headers:{'content-type':'image/png'});
    }));
    final file={'id':id,'filename':'cv.png','mime_type':'image/png','size_bytes':3};
    expect(await api.portalCv(id,file),[1,2,3]);
    await expectLater(api.portalCv(id,{...file,'id':'other'}),throwsA(isA<ApiError>()));
    await expectLater(api.portalCv(id,{...file,'size_bytes':4}),throwsA(isA<ApiError>()));
    await expectLater(api.portalCv(id,{...file,'mime_type':'application/pdf'}),throwsA(isA<ApiError>()));
    expect(calls,3);api.close();
  });
}

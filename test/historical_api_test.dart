import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ali_baba_hr_platform/api.dart';
void main(){
  test('Historical review uses dedicated read-only endpoints and encoded search',() async {
    final id=List.filled(64,'a').join();
    final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r) async {
      expect(r.method,'GET');
      if(r.url.path=='/api/v1/history/records'){
        expect(r.url.queryParameters,{'q':'Ali & محمد','page':'2'});
        return http.Response(jsonEncode({'status':'PASS','ready':false,'items':[],'page':2,'has_more':false,'mode':'REVIEW_ONLY'}),200);
      }
      expect(r.url.path,'/api/v1/history/record');expect(r.url.queryParameters,{'id':id});
      return http.Response(jsonEncode({'status':'PASS','mode':'REVIEW_ONLY','record':{'id':id,'source':'legacy:form','original_status':null}}),200);
    }));
    expect((await api.historicalRecords('Ali & محمد',2))['ready'],false);
    expect((await api.historicalRecord(id))['record']['source'],'legacy:form');api.close();
  });
  test('Historical access denial fails rather than returning an empty result',()async{
    final api=HrApi(web:true,location:Uri.parse(devOrigin),client:MockClient((r)async=>http.Response('{"status":"FAIL"}',403)));
    await expectLater(api.historicalRecords('',1),throwsA(isA<ApiError>().having((e)=>e.status,'status',403)));api.close();
  });
}

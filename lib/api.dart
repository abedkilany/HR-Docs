import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'native_browser.dart';

const devOrigin = 'https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev';
typedef Json = Map<String, dynamic>;
class ApiError implements Exception {
  const ApiError(this.code, [this.status]);
  final String code;
  final int? status;
  @override String toString() => '$code${status == null ? '' : ' ($status)'}';
}
class HrApi {
  HrApi({http.Client? client, Uri? location, bool? web, bool? native, String? nativeToken})
    : _client = client ?? http.Client(), _location = location ?? Uri.base, _web = web ?? kIsWeb, _native=native ?? (web==null && nativeSupported), _token=nativeToken;
  final bool _native;
  String? _token;
  bool get isNative=>!_web&&_native;
  bool get hasSession=>_web||_token!=null;
  bool _validToken(Object? t)=>t is String&&RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(t);
  void restoreNative() {
    if (!isNative) {
      return;
    }
    try {
      final t = readNativeSession();
      if (_validToken(t)) {
        _token = t;
      } else if (t != null) {
        clearNativeSession();
      }
    } catch (_) {
      _token = null;
    }
  }
  Future<void> signInNative() async {
    if(!isNative)throw const ApiError('WINDOWS_ONLY');
    final body=await nativeBrowserSignIn(Uri.parse(devOrigin));
    final response=await _send('POST','/api/v1/native/exchange',body:body,auth:false);
    if(response.statusCode!=200)throw ApiError('NATIVE_SIGN_IN_FAILED',response.statusCode);
    final value=jsonDecode(utf8.decode(response.bodyBytes));
    if(value is! Json||value['status']!='PASS'||!_validToken(value['token']))throw const ApiError('INVALID_SESSION');
    _token=value['token'] as String;
    try{await me();writeNativeSession(_token!);}catch(_){try{await logout();}catch(_){}rethrow;}
  }
  void _forgetNative(){if(isNative){_token=null;clearNativeSession();}}
  Future<http.Response> _send(String method,String path,{Map<String,String>? query,Map<String,String>? body,bool auth=true,String accept='application/json',int maxBytes=2*1024*1024}) async {
    final request=http.Request(method,endpoint(path,query));
    request.headers['Accept']=accept;
    if(isNative){request.followRedirects=false;if(auth){if(!_validToken(_token))throw const ApiError('SIGN_IN_REQUIRED',401);request.headers['Authorization']='Bearer $_token';}}
    if(body!=null)request.bodyFields=body;
    final response=await _client.send(request).timeout(const Duration(seconds:30));
    if(response.statusCode==401&&isNative&&auth){try{_forgetNative();}catch(_){}}
    if(response.contentLength!=null&&response.contentLength!>maxBytes){await response.stream.listen((_){}).cancel();throw const ApiError('RESPONSE_TOO_LARGE');}
    final data=BytesBuilder(copy:false);
    await for(final part in response.stream.timeout(const Duration(seconds:30))){if(data.length+part.length>maxBytes)throw const ApiError('RESPONSE_TOO_LARGE');data.add(part);}
    return http.Response.bytes(data.takeBytes(),response.statusCode,headers:response.headers);
  }
  final http.Client _client;
  final Uri _location;
  final bool _web;
  bool get available => isNative || _web && _location.scheme == 'https' && _location.host == Uri.parse(devOrigin).host && _location.port == 443;
  Uri endpoint(String path, [Map<String, String>? query]) {
    if (!available) throw const ApiError('HOSTED_WEB_ONLY');
    return Uri.parse(devOrigin).replace(path: path, queryParameters: query);
  }
  Future<Json> _get(String path, [Map<String, String>? query]) async {
    final response = await _send('GET',path,query:query);
    if (response.statusCode != 200) {
      var code = response.statusCode == 401 ? 'SIGN_IN_REQUIRED' : 'REQUEST_FAILED';
      try {
        final body = jsonDecode(utf8.decode(response.bodyBytes));
        final serverCode = body is Json ? body['error'] : null;
        if (serverCode is String && RegExp(r'^[A-Z0-9_]{1,64}$').hasMatch(serverCode)) code = serverCode;
      } catch (_) {}
      throw ApiError(code, response.statusCode);
    }
    final value = jsonDecode(utf8.decode(response.bodyBytes));
    if (value is! Json || value['status'] != 'PASS') throw const ApiError('INVALID_RESPONSE');
    return value;
  }
  Future<String> me() async {
    final r = await _get('/api/v1/me');
    if (!['owner','hr'].contains(r['role'])) throw const ApiError('INVALID_ROLE');
    return r['role'] as String;
  }
  Future<Json> applications(Map<String,String> filters, int page) => _get('/api/v1/operations/applications', {...filters,'page':'$page'});
  Future<Json> departments() => _get('/api/v1/departments');
  Future<Json> jobs() => _get('/api/v1/jobs');
  Future<Json> application(String id) => _get('/api/v1/application', {'id':id});
  Future<Json> historicalRecords(String query,int page) => _get('/api/v1/history/records', {'q':query,'page':'$page'});
  Future<Json> historicalRecord(String id) => _get('/api/v1/history/record', {'id':id});
  Future<Json> historicalExcel() => _get('/api/v1/history/excel');
  Future<Json> restoreHistorical(List<Json> records) async {
    if(records.isEmpty||records.length>20)throw const ApiError('INVALID_RESTORE_SELECTION');
    final r=await _send('POST','/api/v1/history/restore',body:{'items':jsonEncode(records)});
    final v=jsonDecode(utf8.decode(r.bodyBytes));
    if(r.statusCode!=200)throw ApiError(v is Json&&v['error'] is String?v['error'] as String:'RESTORE_FAILED',r.statusCode);
    if(v is! Json||v['status']!='PASS'||v['restored'] is! List||(v['restored'] as List).length!=records.length)throw const ApiError('RESTORE_NOT_CONFIRMED');
    return v;
  }
  Future<Json> audit(int page) => _get('/api/v1/audit', {'page':'$page'});
  Future<void> change(Json application, String action, Map<String,String> fields, String requestKey) async {
    final id=application['id']; final revision=application['revision'];
    if(id is! String || revision is! int || revision<1 || !['edit','status','interview','evaluate','train','archive','restore'].contains(action)) {
      throw const ApiError('INVALID_COMMAND');
    }
    final response=await _send('POST','/api/v1/application/change',body:{...fields,'id':id,'revision':'$revision','action':action,'request_key':requestKey});
    final value=jsonDecode(utf8.decode(response.bodyBytes));
    if(response.statusCode!=200)throw ApiError(value is Json && value['error'] is String?value['error'] as String:'UNCONFIRMED_WRITE',response.statusCode);
    if(value is! Json || value['status']!='PASS' || value['id']!=id)throw const ApiError('UNCONFIRMED_WRITE');
  }
  Future<void> logout() async {
    // Existing server-side POST validates same-origin and revokes session.
    if(isNative){
      try{if(_token==null)return;final r=await _send('POST','/staff/logout');if(r.statusCode!=204)throw const ApiError('LOGOUT_NOT_CONFIRMED');
      try{await me();}on ApiError catch(e){if(e.status==401)return;rethrow;}throw const ApiError('LOGOUT_NOT_CONFIRMED');}finally{_forgetNative();}
    }
    await _client.post(endpoint('/staff/logout')).timeout(const Duration(seconds:25));
    try { await me(); } on ApiError catch(e) { if(e.status == 401) return; rethrow; }
    throw const ApiError('LOGOUT_NOT_CONFIRMED');
  }
  Future<List<Json>> attachments(String id) async=>items(await _get('/api/v1/attachments',{'id':id}));
  Future<Uint8List> attachment(String id,Json file) async {
    final mime=file['mime_type'],size=file['size_bytes'];
    if(!['application/pdf','image/jpeg','image/png'].contains(mime)||size is! int||size<1||size>10*1024*1024||!['staff','portal'].contains(file['kind'])||file['id'] is! String)throw const ApiError('INVALID_ATTACHMENT');
    final r=await _send('GET','/api/v1/attachment/content',query:{'id':id,'kind':file['kind'] as String,'file':file['id'] as String},accept:mime as String,maxBytes:10*1024*1024);
    if(r.statusCode!=200||r.headers['content-type']?.split(';').first!=mime||r.bodyBytes.length!=size)throw ApiError('ATTACHMENT_UNAVAILABLE',r.statusCode);
    return r.bodyBytes;
  }
  Future<Uint8List> portalCv(String id,Json file) async {
    final mime=file['mime_type'],size=file['size_bytes'];
    if(file['id']!=id||!['application/pdf','image/jpeg','image/png'].contains(mime)||size is! int||size<1||size>10*1024*1024)throw const ApiError('INVALID_ATTACHMENT');
    final r=await _send('GET','/api/v1/admin/cv',query:{'id':id},accept:mime as String,maxBytes:10*1024*1024);
    if(r.statusCode!=200||r.headers['content-type']?.split(';').first!=mime||r.bodyBytes.length!=size)throw ApiError('ATTACHMENT_UNAVAILABLE',r.statusCode);
    return r.bodyBytes;
  }
  Future<void> _confirmed(http.Response r) async {
    final Object? value;
    try {value=jsonDecode(utf8.decode(r.bodyBytes));} catch (_) {throw ApiError('UNCONFIRMED_WRITE',r.statusCode);}
    if(r.statusCode!=200||value is! Json||value['status']!='PASS') {
      throw ApiError(value is Json && value['error'] is String?value['error'] as String:'UNCONFIRMED_WRITE',r.statusCode);
    }
  }
  Future<void> createApplication(Map<String,String> fields,String key) async {
    await _confirmed(await _send('POST','/api/v1/application/create',body:{...fields,'request_key':key}));
  }
  Future<void> removeAttachment(String id,String file) async {
    await _confirmed(await _send('POST','/api/v1/attachment/remove',query:{'id':id},body:{'file':file,'confirm':'yes'}));
  }
  Future<void> uploadAttachment(String id,String key,String filename,Uint8List bytes,{String? replace}) async {
    if(bytes.isEmpty||bytes.length>10*1024*1024||filename.isEmpty||filename.length>180||!RegExp(r'\.(pdf|jpe?g|png)$',caseSensitive:false).hasMatch(filename)) {
      throw const ApiError('INVALID_ATTACHMENT');
    }
    final req=http.MultipartRequest('POST',endpoint('/api/v1/attachment/upload',{'id':id,if(replace!=null)'replace':replace}));
    req.headers['Accept']='application/json';
    if(isNative){
      if(!_validToken(_token))throw const ApiError('SIGN_IN_REQUIRED',401);
      req.headers['Authorization']='Bearer $_token';req.followRedirects=false;
    }
    req.fields['request_key']=key;
    req.files.add(http.MultipartFile.fromBytes('file',bytes,filename:filename));
    final r=await _client.send(req).timeout(const Duration(seconds:60));
    if(r.statusCode==401&&isNative){try{_forgetNative();}catch(_){}}
    final result=BytesBuilder(copy:false);
    await for(final part in r.stream.timeout(const Duration(seconds:30))){
      if(result.length+part.length>65536)throw const ApiError('RESPONSE_TOO_LARGE');
      result.add(part);
    }
    await _confirmed(http.Response.bytes(result.takeBytes(),r.statusCode,headers:r.headers));
  }
  Future<Json> adminRead(String command,[Map<String,String>? query]) => _get('/api/v1/admin/$command',query);
  Future<void> adminWrite(String command,Map<String,String> fields) async {await _confirmed(await _send('POST','/api/v1/admin/$command',body:fields));}
  void close() => _client.close();
}
List<Json> items(Json r) {
  final v=r['items'];
  if(v is! List || v.any((e)=>e is! Json)) throw const ApiError('INVALID_ITEMS');
  return v.cast<Json>();
}

String newRequestKey(){
  final random=Random.secure();
  final bytes=List<int>.generate(16,(_)=>random.nextInt(256));
  bytes[6]=(bytes[6]&15)|64; bytes[8]=(bytes[8]&63)|128;
  final hex=bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
  return '${hex.substring(0,8)}-${hex.substring(8,12)}-${hex.substring(12,16)}-${hex.substring(16,20)}-${hex.substring(20)}';
}
List<String> allowedActions(Json a,Json life,String role){
  if(!['owner','hr'].contains(role))return [];
  if(life['archived']==true)return role=='owner'?['restore']:[];
  final training=a['training_start']!=null && a['training_start']!='';
  final status=a['status']; final terminal=['approved','rejected'].contains(status);
  return ['edit',if(!training && (!terminal||role=='owner'))'status',if(!training&&!terminal)'interview','evaluate',if(status=='approved'&&!training)'train',if(status=='rejected'||(life['days'] is num && (life['days'] as num)>15))'archive'];
}
List<String> allowedStatuses(Json a,String role){
  if(a['training_start']!=null && a['training_start']!='')return [];
  final status=a['status'];
  if(['approved','rejected'].contains(status))return role=='owner'?['review']:[];
  return ['review','hold','approved','rejected'].where((s)=>s!=status&&(s!='approved'||role=='owner')).toList();
}

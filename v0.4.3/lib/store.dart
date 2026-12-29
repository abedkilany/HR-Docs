import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'google.dart';
import 'model.dart';
import 'workspace_storage.dart';

class WorkspaceStore extends ChangeNotifier {
  WorkspaceStore({GoogleSession? session, Object? directory, WorkspaceStorage? storage}):google=session??GoogleSession(),storage=storage??WorkspaceStorage(directory:directory);
  final GoogleSession google; final WorkspaceStorage storage;
  Map<String,List<String>> departments={for(final e in defaultDepartments.entries)e.key:List<String>.from(e.value)};
  Set<String> activeDepartments=defaultDepartments.keys.toSet();
  bool ar=false,ready=false,loaded=false,busy=false,connecting=false,legacyExists=false; String error='';
  Map<String,Record> records={}; Map<String,String> revisions={};
  List<Record> pending=[],conflicts=[],audit=[]; Record? actor;
  Timer? timer, _syncDebounce, _retryTimer; bool _disposed=false, _again=false; int _rateLimitFailures=0;
  @override void notifyListeners(){if(!_disposed)super.notifyListeners();}
  Future<void> initialize() async {try{storage.initialize();final config=storage.readConfig();if(config!=null){google.configure(jsonDecode(config) as Map<String,dynamic>,restoreExisting:true);}legacyExists=storage.legacyExists;final raw=storage.readState();if(raw!=null){final v=jsonDecode(raw) as Map;ar=v['language']=='ar';pending=(v['pending'] as List).map((r)=>copyRecord(r as Map)).toList();conflicts=(v['conflicts'] as List).map((r)=>copyRecord(r as Map)).toList();legacyExists=legacyExists||v['legacyExists']==true;}else if(legacyExists){try{ar=(jsonDecode(storage.readLegacy()!) as Map)['language']=='ar';}catch(_){}}ready=true;try{await google.restoreSession();}catch(e){error=s(e);}timer=Timer.periodic(const Duration(minutes:1),(_){if(google.connected){unawaited(sync());}else{notifyListeners();}});}catch(e){error='Unable to load local settings/recovery: $e';}notifyListeners();if(ready&&google.connected)await sync();}
  void persist(){storage.writeState(jsonEncode({'pending':pending,'conflicts':conflicts,'language':ar?'ar':'en','legacyExists':legacyExists}));}
  void language(){final old=ar;ar=!ar;try{persist();}catch(e){ar=old;error=s(e);}notifyListeners();}
  Future<void> configure(String raw) async {if(busy||connecting||pending.isNotEmpty)throw StateError('Finish pending saves before changing account configuration.');google.configure(jsonDecode(raw) as Map<String,dynamic>);storage.writeConfig(raw);loaded=false;records={};revisions={};audit=[];actor=null;error='';notifyListeners();}
  Future<void> connect() async {if(connecting||busy)return;if(google.connected){await sync();return;}if(kIsWeb&&(pending.isNotEmpty||conflicts.isNotEmpty)){connecting=true;notifyListeners();try{await google.restoreSession();error=google.connected?'':'Open the app in another tab, sign in with the same account, then return here and press Connect. Keep this page open.';}catch(e){error=s(e);}finally{connecting=false;notifyListeners();}if(google.connected)await sync();return;}connecting=true;error='';notifyListeners();try{await google.signIn();}catch(e){error=s(e);}finally{connecting=false;notifyListeners();}if(google.connected)await sync();}
  Future<void> disconnect() async {if(busy||connecting)return;if(kIsWeb&&(pending.isNotEmpty||conflicts.isNotEmpty)){error='Finish pending saves and conflicts before disconnecting.';notifyListeners();return;}connecting=true;notifyListeners();try{await google.disconnectSession();loaded=false;records={};revisions={};audit=[];actor=null;error='';}catch(e){error=s(e);}finally{connecting=false;notifyListeners();}}
  bool get readOnly=>kIsWeb&&(!loaded||!google.connected);
  bool isPending(String id)=>pending.any((e)=>e['applicant']==id);
  Map<String,List<String>> departmentChoices(String current)=>{for(final e in departments.entries)if(activeDepartments.contains(e.key)||e.key==current)e.key:e.value};
  void _setDepartments(Record? catalog){departments={for(final e in defaultDepartments.entries)e.key:List<String>.from(e.value)};activeDepartments=departments.keys.toSet();final items=catalog?['departmentCatalog'];if(items is Map){for(final e in items.entries){if(e.value is Map){final v=e.value as Map;departments[s(e.key)]=[s(v['en']),s(v['ar']).isEmpty?s(v['en']):s(v['ar'])];if(v['active']==false){activeDepartments.remove(s(e.key));}else{activeDepartments.add(s(e.key));}}}}}
  void saveDepartment(String id,String en,String ar,{bool active=true}){if(!loaded||readOnly)throw StateError('Connect and synchronize first.');if(busy)throw StateError('Synchronization in progress.');final prior=records[departmentCatalogId];final next=copyRecord(prior??{'id':departmentCatalogId,'en':'Department catalog','ar':'قائمة الأقسام','source':'system','departmentCatalog':{}});final catalog=Map<String,dynamic>.from(next['departmentCatalog'] is Map?next['departmentCatalog'] as Map:{});catalog[id]={'en':en.trim(),'ar':ar.trim().isEmpty?en.trim():ar.trim(),'active':active};next['departmentCatalog']=catalog;_setDepartments(next);notifyListeners();_enqueue(next,revisions[departmentCatalogId]??'');}
  bool hasConflict(String id)=>conflicts.any((e)=>e['applicant']==id);
  Map<String,Record> get visible=>{...records,for(final e in pending)if(!purged(records[s(e['applicant'])]??{})&&(!trashed(records[s(e['applicant'])]??{})||((revisions[s(e['applicant'])]??'')==s(e['parent'])&&validLifecycleTransition(records[s(e['applicant'])],copyRecord(e['record'] as Map)))))s(e['applicant']):copyRecord(e['record'] as Map)}..removeWhere((_,p)=>purged(p));
  void enqueue(Record record,String parent){final prior=records[s(record['id'])];if(trashed(record)||purged(record)||(prior!=null&&(trashed(prior)||purged(prior))))throw StateError('Deleted applications cannot be edited.');_enqueue(record,parent);}
  void changeTrash(String id,String parent,String action,{DateTime? now}){final p=records[id];if(!google.connected||p==null||(revisions[id]??'')!=parent)throw StateError('The record changed. Refresh and try again.');if(action=='expire')throw StateError('Expiry is handled by synchronization.');_enqueue(trashChange(p,action,now??DateTime.now()),parent);}
  Record _event(Record record,Record? before,String parent,{bool automatic=false}){final id=uuid();return {'id':id,'applicant':s(record['id']),'parent':parent,'record':withAudit(record,before,actor,automatic:automatic,eventId:id)};}
  void _scheduleSync([Duration delay=const Duration(milliseconds:700)]){if(_disposed||!ready||!google.connected||_retryTimer?.isActive==true)return;_syncDebounce?.cancel();_syncDebounce=Timer(delay,(){_syncDebounce=null;unawaited(sync());});}
  void _scheduleRateLimitRetry(){_rateLimitFailures=(_rateLimitFailures+1).clamp(1,5).toInt();final seconds=(5*(1<<(_rateLimitFailures-1))).clamp(5,60).toInt();_retryTimer?.cancel();_retryTimer=Timer(Duration(seconds:seconds),(){_retryTimer=null;_again=false;if(!_disposed&&google.connected)unawaited(sync());});}
  void _enqueue(Record record,String parent){if(readOnly)throw StateError('Connect and synchronize before editing.');if(!loaded||(kIsWeb&&!google.connected))throw StateError('Connect and synchronize first.');final id=s(record['id']);if(isPending(id))throw StateError('This record has an unconfirmed save; retry synchronization.');if(hasConflict(id))throw StateError('Resolve the saved conflict in Settings first.');final e=_event(record,records[id],parent);pending.add(e);try{persist();}catch(_){pending.removeLast();rethrow;}notifyListeners();_scheduleSync();}
  void resolve(Record e,bool keep){if(readOnly)throw StateError('Connect and synchronize before editing.');if(busy)throw StateError('Synchronization in progress.');if(!loaded)throw StateError('Connect and synchronize first.');final old=List<Record>.of(conflicts);final oldP=List<Record>.of(pending);if(!conflicts.any((x)=>x['id']==e['id']))return;final id=s(e['applicant']);if(isPending(id))throw StateError('Save already pending.');final local=copyRecord(e['record'] as Map),remote=records[id];if(keep&&(trashed(local)||purged(local)||local['trashAction']!=null||(remote!=null&&(trashed(remote)||purged(remote)))))throw StateError('Keep Google, then perform the deletion or restoration again from the current record.');conflicts.removeWhere((x)=>x['id']==e['id']);if(keep){pending.add(_event(local,remote,revisions[id]??''));}try{persist();}catch(_){conflicts=old;pending=oldP;rethrow;}notifyListeners();if(keep)_scheduleSync();}
  Future<Ledger> _journal() async=>replay((await google.journal())['values'] as List);
  Future<void> sync() async {if(!ready||!google.connected)return;if(_retryTimer?.isActive==true){_again=true;return;}if(busy){_again=true;return;}_syncDebounce?.cancel();_syncDebounce=null;_retryTimer?.cancel();_retryTimer=null;busy=true;error='';notifyListeners();try{
    // Both platforms share the same journal replay and confirmed write path.
    final List<Record> source; Ledger ledger;
    if(kIsWeb){
      final snapshot=await google.readSnapshot();
      source=mapSource((snapshot['applications'] as Map)['values'] as List);
      ledger=replay((snapshot['journal'] as Map)['values'] as List);
      actor=copyRecord(snapshot['user'] as Map);
    }else{
      actor??=await google.accountIdentity();
      source=mapSource((await google.applications())['values'] as List);
      ledger=await _journal();
    }
      _setDepartments(ledger.departmentCatalog);records=compose(source,ledger);revisions=Map.of(ledger.revisions);audit=List.of(ledger.audit);loaded=true;notifyListeners();
    for(final e in List<Record>.of(pending)){
      final id=s(e['id']),app=s(e['applicant']);bool conflict=false;
      if(kIsWeb){final a=(e['record'] as Map)['auditV1'];if(a is! Map||a['actorId']!=actor?['permissionId']||a['actorEmail']!=actor?['emailAddress'])throw StateError('Pending changes belong to another Google account. Save a private recovery copy.');}
      if(!ledger.seen.contains(id)){
        if((ledger.revisions[app]??'')!=s(e['parent'])||!validLifecycleTransition(ledger.records[app],copyRecord(e['record'] as Map))){conflict=true;}else{final result=await google.appendEvent(e);ledger=await _journal();if(result['conflict']==true&&!ledger.accepted.contains(id)){conflict=true;}}
      }
      if(!conflict&&!ledger.accepted.contains(id)){if(ledger.rejected.contains(id)){conflict=true;}else{throw StateError('Google save not confirmed. Retrying with original event ID.');}}
      final before=List<Record>.of(pending),beforeConflicts=List<Record>.of(conflicts);if(conflict&&!conflicts.any((c)=>c['id']==id))conflicts.add(e);pending.removeWhere((x)=>x['id']==id);try{persist();}catch(_){pending=before;conflicts=beforeConflicts;rethrow;}records=compose(source,ledger);revisions=Map.of(ledger.revisions);audit=List.of(ledger.audit);notifyListeners();
    }
    records=compose(source,ledger);revisions=Map.of(ledger.revisions);audit=List.of(ledger.audit);loaded=true;
    // Archive only confirmed training dates. Never rewrite existing pending/conflicting records.
    final auto=<Record>[];for(final p in records.values){final id=s(p['id']);if(isPending(id)||hasConflict(id))continue;final now=DateTime.now();Record? r;if(trashDue(p,now)){r=trashChange(p,'expire',now);}else if(autoDue(p,today())){r=copyRecord(p);archive(r,automatic:true);}if(r!=null)auto.add(_event(r,p,revisions[id]??'',automatic:true));}
    if(auto.isNotEmpty){pending.addAll(auto);try{persist();}catch(_){pending.removeWhere((x)=>auto.any((a)=>a['id']==x['id']));rethrow;}_again=true;}_rateLimitFailures=0;_retryTimer?.cancel();_retryTimer=null;
  }catch(e){error=s(e);_again=false;if(RegExp(r'\b429\b').hasMatch(error))_scheduleRateLimitRetry();if(!google.connected){loaded=false;records={};revisions={};audit=[];actor=null;}}finally{busy=false;notifyListeners();if(_again){_again=false;if(error.isEmpty)_scheduleSync();}}}
  @override void dispose(){_disposed=true;timer?.cancel();_syncDebounce?.cancel();_retryTimer?.cancel();super.dispose();}
}

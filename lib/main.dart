import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'api.dart';
import 'historical_panel.dart';
import 'admin_panel.dart';
import 'brand.dart';
import 'edit_dialog.dart';
import 'attachment_panel.dart';
import 'create_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs=SharedPreferencesAsync();
  bool ar=false;
  try {ar=await prefs.getString('ali_baba_hr_v050_language')=='ar';} catch (_) { /* Language only; no data is persisted. */ }
  final api=HrApi();api.restoreNative();
  runApp(HrApp(api:api,initialArabic:ar,saveLanguage:(v)=>prefs.setString('ali_baba_hr_v050_language',v?'ar':'en')));
}
class HrApp extends StatefulWidget {
  const HrApp({super.key,required this.api,this.initialArabic=false,this.saveLanguage});
  final HrApi api;
  final bool initialArabic;
  final Future<void> Function(bool)? saveLanguage;
  @override State<HrApp> createState()=>_HrAppState();
}
class _HrAppState extends State<HrApp> {
  late bool ar=widget.initialArabic;
  Future<void> language() async {
    final v=!ar;
    try {await widget.saveLanguage?.call(v);} catch (_) {if(mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content:Text('Language preference could not be saved.')));}
    if(mounted)setState(()=>ar=v);
  }
  @override Widget build(BuildContext context)=>MaterialApp(debugShowCheckedModeBanner:false,title:'Ali Baba Recruitment',locale:Locale(ar?'ar':'en'),supportedLocales:const [Locale('en'),Locale('ar')],localizationsDelegates:GlobalMaterialLocalizations.delegates,theme:aliBabaTheme(ar),home:Workspace(api:widget.api,ar:ar,onLanguage:language));
}
const nav={
 'overview':('Overview','نظرة عامة',Icons.dashboard_outlined),
 'applicants':('Applicants','المتقدمون',Icons.people_outline),
 'interviews':('Interviews','المقابلات',Icons.calendar_month_outlined),
 'waiting':('Waiting list','لائحة الانتظار',Icons.pause_circle_outline),
 'approved':('Approved','المقبولون',Icons.check_circle_outline),
 'rejected':('Rejected','المرفوضون',Icons.cancel_outlined),
 'training':('Training','التدريب',Icons.school_outlined),
 'archive':('Archive','الأرشيف',Icons.archive_outlined),
 'catalog':('Departments & jobs','الأقسام والوظائف',Icons.business_outlined),
 'forms':('Forms','النماذج',Icons.description_outlined),
 'accounts':('Staff accounts','حسابات الموظفين',Icons.manage_accounts_outlined),
 'inbox':('Portal inbox','صندوق طلبات البوابة',Icons.inbox_outlined),
 'historical':('Historical records','السجلات التاريخية',Icons.inventory_2_outlined),
 'audit':('Audit log','سجل العمليات',Icons.history),
 'settings':('Settings','الإعدادات',Icons.settings_outlined),
};
const adminPages=['catalog','forms','accounts','inbox'];
const ownerPages=['catalog','forms','accounts','audit','historical'];
String str(Object? x)=>x?.toString()??'';
class Workspace extends StatefulWidget {
  const Workspace({super.key,required this.api,required this.ar,required this.onLanguage});
  final HrApi api;final bool ar;final VoidCallback onLanguage;
  @override State<Workspace> createState()=>_WorkspaceState();
}
class _WorkspaceState extends State<Workspace> {
  HrApi get api=>widget.api;
  String t(String en,String ar)=>widget.ar?ar:en;
  String title(String k)=>widget.ar?nav[k]!.$2:nav[k]!.$1;
  String page='overview',role='',error='',dep='',job='',status='';
  String training='',archive='active';
  bool busy=false,more=false;
  int number=1,alerts=0,generation=0;
  List<Json> rows=[],deps=[],jobs=[];
  Json? detail;
  Timer? guard;
  final search=TextEditingController();
  @override void initState(){super.initState();if(api.available){if(api.hasSession)unawaited(load(catalog:true));guard=Timer.periodic(const Duration(seconds:60),(_)=>unawaited(checkSession()));}}
  @override void dispose(){guard?.cancel();search.dispose();api.close();super.dispose();}
  void clear(){role='';rows=[];deps=[];jobs=[];detail=null;alerts=0;more=false;}
  Future<void> checkSession() async {
    if(busy||role.isEmpty)return;
    final ticket=generation;
    try {final r=await api.me();if(mounted&&ticket==generation&&r!=role){setState((){clear();error='SESSION_CHANGED';});}}
    catch(_){if(mounted&&ticket==generation){setState((){clear();error='SESSION_UNAVAILABLE';});}}
  }
  Map<String,String> filters()=>{
    if(search.text.trim().isNotEmpty)'q':search.text.trim(),
    if(dep.isNotEmpty)'department':dep,if(job.isNotEmpty)'job':job,
    if(status.isNotEmpty)'status':status,if(training.isNotEmpty)'training':training,'archive':archive,
  };
  Future<void> load({bool catalog=false}) async {
    if(!api.available)return;
    final ticket=++generation;
    setState((){busy=true;error='';detail=null;rows=[];more=false;});
    try {
      final r=await api.me();
      if(!mounted||ticket!=generation)return;
      final fresh=catalog||r!=role;
      final d=fresh?items(await api.departments()):deps;
      final j=fresh?items(await api.jobs()):jobs;
      final isAudit=page=='audit'&&r=='owner';
      final reply=await api.applications(filters(),isAudit?1:number);
      final data=isAudit?await api.audit(number):reply;
      if(!mounted||ticket!=generation)return;
      setState((){role=r;deps=d;jobs=j;rows=items(data);alerts=(reply['training_alerts'] as num?)?.toInt()??0;more=data['has_more']==true;if(ownerPages.contains(page)&&r!='owner')page='overview';});
    } catch(e) {
      if(mounted&&ticket==generation)setState((){clear();error=e is ApiError?e.code:'NETWORK_OR_RESPONSE_ERROR';});
    } finally {if(mounted&&ticket==generation)setState(()=>busy=false);}
  }
  void go(String k,{bool alert=false}){
    setState((){page=k;search.clear();dep='';job='';status=switch(k){'interviews'=>'interview','waiting'=>'hold','approved'=>'approved','rejected'=>'rejected',_=>''};training=alert?'alerts':k=='training'?'in_training':'';archive=k=='archive'?'archived':'active';number=1;detail=null;});
    if(api.available&&role.isNotEmpty&&!adminPages.contains(k)&&k!='historical')unawaited(load(catalog:true));
  }
  Future<void> open(Json row) async {
    if(busy||role.isEmpty)return;
    final ticket=++generation;
    setState(()=>busy=true);
    try {final d=await api.application(str(row['id']));if(d['application'] is! Json||d['lifecycle'] is! Json||d['history'] is! List||(d['application'] as Json)['id']!=row['id'])throw const ApiError('INVALID_DETAIL');if(mounted&&ticket==generation)setState(()=>detail=d);}
    catch(e){if(mounted&&ticket==generation)setState((){clear();error=e is ApiError?e.code:'NETWORK_OR_RESPONSE_ERROR';});}
    finally{if(mounted&&ticket==generation)setState(()=>busy=false);}
  }
  Future<void> logout() async {
    ++generation;setState((){clear();busy=true;error='';});
    try {await api.logout();} catch(_){if(mounted)setState(()=>error='LOGOUT_NOT_CONFIRMED');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> signIn() async {
    if(api.isNative){
      setState((){busy=true;error='';});
      try{await api.signInNative();if(mounted)await load(catalog:true);}catch(_){if(mounted)setState(()=>error='NATIVE_SIGN_IN_FAILED');}finally{if(mounted)setState(()=>busy=false);}
      return;
    }
    try {if(!await launchUrl(api.endpoint('/staff'),webOnlyWindowName:'_self'))throw const ApiError('LOGIN_OPEN_FAILED');}
    catch(_){if(mounted)setState(()=>error='LOGIN_OPEN_FAILED');}
  }
  String state(String k)=>widget.ar?const {'new':'جديد','review':'مراجعة','hold':'انتظار','interview':'مقابلة','approved':'مقبول','rejected':'مرفوض'}[k]??k:const {'new':'New','review':'Review','hold':'Waiting','interview':'Interview','approved':'Approved','rejected':'Rejected'}[k]??k;
  String trainingName(String k)=>widget.ar?const {'Not started':'لم يبدأ','In training':'قيد التدريب','Finished training':'انتهى التدريب','Exceeded 30 days':'تجاوز 30 يوماً'}[k]??k:k;
  String jobTitle(Json row){if(widget.ar){if(str(row['title_ar']).isNotEmpty)return str(row['title_ar']);final matches=jobs.where((j)=>row['job_id']!=null?j['id']==row['job_id']:j['title_en']==row['title_en']).toList();if(matches.length==1&&str(matches.single['title_ar']).isNotEmpty)return str(matches.single['title_ar']);}return str(row['title_en']);}
  Widget card(Widget child)=>Card(margin:EdgeInsets.zero,child:Padding(padding:const EdgeInsets.all(20),child:child));
  Widget chip(String v,{Color color=muted})=>Container(padding:const EdgeInsets.symmetric(horizontal:8,vertical:5),decoration:BoxDecoration(color:color.withValues(alpha:.10),borderRadius:BorderRadius.circular(5)),child:Text(v,style:TextStyle(color:color,fontWeight:FontWeight.w600,fontSize:12)));
  Widget navigation()=>Container(width:238,color:Colors.white,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Padding(padding:const EdgeInsetsDirectional.fromSTEB(29,28,29,0),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Image.asset('assets/logo.png',width:155,height:48,fit:BoxFit.contain),const SizedBox(height:10),Text(t('Recruitment management','نظام إدارة التوظيف'),style:const TextStyle(fontSize:11,fontWeight:FontWeight.w600,color:muted))])),
    const SizedBox(height:28),Padding(padding:const EdgeInsets.symmetric(horizontal:29),child:Text(t('WORKSPACE','مساحة العمل'),style:const TextStyle(fontSize:11,fontWeight:FontWeight.w700,color:muted))),const SizedBox(height:8),
    Expanded(child:ListView(padding:const EdgeInsets.symmetric(horizontal:17),children:[for(final e in nav.entries)if(!ownerPages.contains(e.key)||role=='owner')Padding(padding:const EdgeInsets.only(bottom:3),child:Material(color:page==e.key?const Color(0xfffff0f0):Colors.white,borderRadius:BorderRadius.circular(9),child:InkWell(borderRadius:BorderRadius.circular(9),onTap:busy?null:()=>go(e.key),child:Container(height:41,padding:const EdgeInsets.symmetric(horizontal:12),child:Row(children:[Icon(e.value.$3,size:20,color:page==e.key?red:muted),const SizedBox(width:12),Expanded(child:Text(title(e.key),overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:14,fontWeight:FontWeight.w600,color:page==e.key?const Color(0xffc71425):const Color(0xff555f6d)))),if(page==e.key)Container(width:3,height:28,decoration:BoxDecoration(color:red,borderRadius:BorderRadius.circular(3)))])))))])),
    Padding(padding:const EdgeInsets.fromLTRB(17,12,17,25),child:Container(padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:const Color(0xfff7f8fa),border:Border.all(color:line),borderRadius:BorderRadius.circular(10)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text(kIsWeb?'Web · 0.5.0 DEV':'Windows · 0.5.0 DEV',style:TextStyle(fontWeight:FontWeight.bold,fontSize:13)),const SizedBox(height:5),Text(role.isEmpty?t('Disconnected','غير متصل'):t('API connected','متصل بالمنصة'),style:const TextStyle(color:muted,fontSize:12))]))) ]));
  Widget topBar()=>Container(height:76,decoration:const BoxDecoration(color:Colors.white,border:Border(bottom:BorderSide(color:line))),padding:const EdgeInsets.symmetric(horizontal:24),child:Row(children:[Expanded(child:Text(detail!=null?t('Applicant profile','ملف المتقدم'):title(page),style:const TextStyle(fontWeight:FontWeight.w600,color:ink))),if(role.isNotEmpty)Badge(isLabelVisible:alerts>0,label:Text('$alerts'),child:IconButton(tooltip:t('Training alerts','تنبيهات التدريب'),onPressed:busy?null:()=>go('training',alert:true),icon:const Icon(Icons.notifications_none))),const SizedBox(width:10),OutlinedButton(onPressed:widget.onLanguage,child:Text(widget.ar?'English':'العربية')),const SizedBox(width:10),const CircleAvatar(radius:17,backgroundColor:Color(0xfffbe8e9),foregroundColor:Color(0xffb91624),child:Text('HR',style:TextStyle(fontSize:11,fontWeight:FontWeight.bold)))]));
  Widget heading(String h,String sub)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(t('HR WORKSPACE','مساحة عمل الموارد البشرية'),style:const TextStyle(color:Colors.blueGrey,fontSize:11,fontWeight:FontWeight.w700)),const SizedBox(height:6),Text(h,style:const TextStyle(fontSize:30,fontWeight:FontWeight.w700,color:ink)),const SizedBox(height:5),Text(sub,style:const TextStyle(color:Colors.blueGrey))]);
  Widget drop(String label,String value,Map<String,String> options,ValueChanged<String?> change)=>SizedBox(width:190,child:DropdownButtonFormField<String>(key:ValueKey('$label:$value'),initialValue:options.containsKey(value)?value:'',isExpanded:true,decoration:InputDecoration(labelText:label),items:[for(final e in options.entries)DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))],onChanged:busy?null:change));
  Widget filterPanel()=>Wrap(spacing:12,runSpacing:12,crossAxisAlignment:WrapCrossAlignment.center,children:[SizedBox(width:260,child:TextField(controller:search,maxLength:160,decoration:InputDecoration(counterText:'',prefixIcon:const Icon(Icons.search),hintText:t('Search name, phone, email','بحث بالاسم أو الهاتف أو البريد')),onSubmitted:(_){if(!busy){number=1;unawaited(load());}})),drop(t('Department','القسم'),dep,{'':t('All','الكل'),for(final d in deps)str(d['id']):str(d[widget.ar?'name_ar':'name_en'])},(v)=>setState((){dep=v??'';job='';})),drop(t('Job','الوظيفة'),job,{'':t('All','الكل'),for(final j in jobs)if(dep.isEmpty||j['department_id']==dep)str(j['id']):str(j[widget.ar?'title_ar':'title_en'])},(v)=>setState(()=>job=v??'')),drop(t('Status','الحالة'),status,{'':t('All','الكل'),for(final x in ['new','review','hold','interview','approved','rejected'])x:state(x)},(v)=>setState(()=>status=v??'')),drop(t('Training','التدريب'),training,{'':t('All','الكل'),'not_started':trainingName('Not started'),'in_training':trainingName('In training'),'finished':trainingName('Finished training'),'exceeded':trainingName('Exceeded 30 days'),'alerts':t('Alerts','تنبيهات')},(v)=>setState(()=>training=v??'')),drop(t('Archive','الأرشيف'),archive,{'active':t('Active','نشط'),'archived':t('Archived','مؤرشف'),'all':t('All','الكل')},(v)=>setState(()=>archive=v??'active')),FilledButton(onPressed:busy?null:(){number=1;unawaited(load());},child:Text(t('Apply filters','تطبيق الفلاتر'))),OutlinedButton(onPressed:busy?null:()=>go(page),child:Text(t('Reset','إعادة تعيين')))]);
  Widget table()=>SingleChildScrollView(scrollDirection:Axis.horizontal,child:DataTable(columns:[for(final x in page=='audit'?[t('Action','العملية'),t('Actor','المستخدم'),t('Entity','الكيان'),t('UTC time','وقت UTC')]:[t('Applicant','المتقدم'),t('Job','الوظيفة'),t('Phone','الهاتف'),t('Status','الحالة'),t('Training','التدريب'),t('Source','المصدر')])DataColumn(label:Text(x))],rows:[for(final r in rows)DataRow(cells:page=='audit'?[DataCell(Text(str(r['action']))),DataCell(Text(str(r['actor']))),DataCell(Text(str(r['entity_type']))),DataCell(Text(DateTime.fromMillisecondsSinceEpoch((r['occurred_at_ms'] as num).toInt(),isUtc:true).toIso8601String()))]:[DataCell(TextButton(onPressed:busy?null:()=>open(r),child:Text(str(r['full_name'])))),DataCell(Text(jobTitle(r))),DataCell(Text(str(r['phone']))),DataCell(chip(state(str(r['status'])),color:statusColor(str(r['status'])))),DataCell(Text(trainingName(str(r['training'])))),DataCell(Text(r['source']=='portal'?t('Portal','البوابة'):str(r['source'])))]) ]));
  Future<void> createApplication() async {
    if(busy||role.isEmpty)return;
    final enabled=jobs.where((j)=>(j['enabled']==1||j['enabled']==true)&&(j['department_enabled']==1||j['department_enabled']==true)).toList();
    if(enabled.isEmpty){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t('No enabled jobs available','لا توجد وظائف مفعلة'))));return;}
    setState(()=>busy=true);
    bool? created;
    try{created=await showDialog<bool>(context:context,barrierDismissible:false,builder:(_)=>CreateApplicationDialog(api:api,jobs:enabled,ar:widget.ar));}
    finally{if(mounted)setState(()=>busy=false);}
    if(!mounted)return;
    go('applicants');
    if(created==true)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t('Application created','تم إنشاء الطلب'))));
  }
  Widget listing()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[heading(title(page),t('Server-side results','نتائج الخادم')),const SizedBox(height:20),if(page=='applicants')Align(alignment:AlignmentDirectional.centerStart,child:FilledButton.icon(onPressed:busy?null:createApplication,icon:const Icon(Icons.add),label:Text(t('New application','طلب جديد')))),if(page=='applicants')const SizedBox(height:12),if(page!='audit')card(filterPanel()),const SizedBox(height:14),card(Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[if(rows.isEmpty)Padding(padding:const EdgeInsets.all(24),child:Text(t('No matching records','لا توجد نتائج مطابقة')))else table(),const SizedBox(height:12),Row(mainAxisAlignment:MainAxisAlignment.center,children:[IconButton(onPressed:number>1&&!busy?(){number--;unawaited(load());}:null,icon:const Icon(Icons.chevron_left)),Text(t('Page $number','صفحة $number')),IconButton(onPressed:more&&!busy?(){number++;unawaited(load());}:null,icon:const Icon(Icons.chevron_right))])]))]);
  String actionLabel(String a)=>switch(a){'edit'=>t('Edit details','تعديل المعلومات'),'status'=>t('Change status','تغيير الحالة'),'interview'=>t('Interview','مقابلة'),'evaluate'=>t('Evaluation','التقييم'),'train'=>t('Convert to trainee','تحويل إلى متدرب'),'archive'=>t('Archive','أرشفة'),_=>t('Restore','استعادة')};
  Future<void> editAction(String action) async {
    if(busy||detail==null||role.isEmpty)return;
    final a=Map<String,dynamic>.from(detail!['application'] as Json);
    setState(()=>busy=true);
    bool? changed;
    try {changed=await showDialog<bool>(context:context,barrierDismissible:false,builder:(_)=>EditDialog(api:api,application:a,action:action,role:role,ar:widget.ar,statusLabel:state));}
    finally {if(mounted)setState(()=>busy=false);}
    if(!mounted)return;
    // Refresh the list and counters after every close, including an uncertain write.
    await load();
    if(!mounted||role.isEmpty)return;
    if(changed==true)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t('Change saved','تم حفظ التعديل'))));
    if(!['archive','restore'].contains(action))await open(a);
  }
  Future<void> originalAnswers(String id) async {try{final r=await api.adminRead('source',{'id':id});if(!mounted)return;await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:Text(t('Original portal answers','إجابات البوابة الأصلية')),content:SizedBox(width:550,child:SingleChildScrollView(child:receiptView(r['receipt'] as Json,widget.ar))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:Text(t('Close','إغلاق')))]));}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(str(e))));}}
  Widget profile(){final a=detail!['application'] as Json;final life=detail!['lifecycle'] as Json;return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[Align(alignment:AlignmentDirectional.centerStart,child:TextButton.icon(onPressed:()=>setState(()=>detail=null),icon:const Icon(Icons.arrow_back),label:Text(t('Back','رجوع')))),heading(str(a['full_name']),jobTitle(a)),const SizedBox(height:20),Wrap(spacing:8,runSpacing:8,children:[if(a['portal_submission_id']!=null)OutlinedButton(onPressed:busy?null:()=>originalAnswers(str(a['id'])),child:Text(t('Original answers','الإجابات الأصلية'))),for(final action in allowedActions(a,life,role))OutlinedButton(onPressed:busy?null:()=>editAction(action),child:Text(actionLabel(action)))]),const SizedBox(height:16),card(Column(children:[for(final e in {t('Phone','الهاتف'):a['phone'],t('Email','البريد'):a['email'],t('Status','الحالة'):state(str(a['status'])),t('Notes','الملاحظات'):a['notes'],t('Interview (Beirut)','المقابلة (بيروت)'):a['interview_local'],t('Training','التدريب'):trainingName(str(life['training'])),t('Training start','بدء التدريب'):a['training_start'],t('Evaluation','التقييم'):a['evaluation'],t('Rating','العلامة'):a['rating']}.entries)ListTile(title:Text(e.key),subtitle:SelectableText(str(e.value).isEmpty?'—':str(e.value))) ])),const SizedBox(height:16),card(AttachmentPanel(key:ValueKey(str(a['id'])),api:api,id:str(a['id']),ar:widget.ar,canWrite:life['archived']!=true&&['owner','hr'].contains(role))),const SizedBox(height:16),card(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(t('Recent history','السجل الأخير'),style:Theme.of(context).textTheme.titleLarge),for(final h in (detail!['history'] as List))ListTile(title:Text(str(h['action'])),subtitle:Text('${str(h['from_status'])} → ${str(h['to_status'])}'))]))]);}
  Widget overview()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[heading(title('overview'),t('Ali Baba recruitment platform','منصة علي بابا للتوظيف')),const SizedBox(height:20),Wrap(spacing:16,runSpacing:16,children:[SizedBox(width:260,child:card(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(t('Applications on current page','طلبات الصفحة الحالية')),Text('${rows.length}',style:const TextStyle(fontSize:34,fontWeight:FontWeight.bold)),TextButton(onPressed:()=>go('applicants'),child:Text(t('Open applications','فتح الطلبات')))]))),SizedBox(width:260,child:card(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(t('Training alerts','تنبيهات التدريب')),Text('$alerts',style:const TextStyle(fontSize:34,fontWeight:FontWeight.bold,color:red)),TextButton(onPressed:()=>go('training',alert:true),child:Text(t('Open alerts','عرض التنبيهات')))])))]),const SizedBox(height:20),card(Text(t('Development environment. Synthetic data only. Windows and Web share the isolated API.','بيئة تطوير. بيانات تجريبية فقط. يستخدم ويندوز والويب الواجهة البرمجية المعزولة نفسها.')))]);
  Widget settings()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[heading(title('settings'),t('D1 is the authoritative store','D1 هو مصدر البيانات المعتمد')),const SizedBox(height:20),card(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(t('Development server','خادم التطوير')),const SelectableText(devOrigin),const SizedBox(height:8),Text('${t('Role','الصلاحية')}: $role'),const SizedBox(height:12),Wrap(spacing:12,children:[OutlinedButton(onPressed:busy?null:()=>load(catalog:true),child:Text(t('Refresh','تحديث'))),FilledButton(onPressed:busy?null:logout,child:Text(t('Sign out','تسجيل الخروج')))])]))]);
  Widget disconnected()=>card(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[heading(t('Connect to Ali Baba HR','الاتصال بمنصة علي بابا'),!api.available?t('Open this build on Windows or the isolated Web host.','افتح التطبيق في ويندوز أو على نطاق الويب التجريبي.'):t('Sign in with your authorized staff account.','سجل الدخول بحساب الموظف المصرح له.')),const SizedBox(height:18),if(api.available)Wrap(spacing:12,children:[FilledButton(onPressed:busy?null:signIn,child:Text(t('Sign in with Google','تسجيل الدخول بواسطة Google'))),OutlinedButton(onPressed:busy?null:()=>load(catalog:true),child:Text(t('Retry','إعادة المحاولة')))])]));
  @override Widget build(BuildContext context)=>LayoutBuilder(builder:(context,c){final narrow=c.maxWidth<800;return Scaffold(drawer:narrow?Drawer(child:navigation()):null,body:Row(children:[if(!narrow)...[navigation(),const VerticalDivider(width:1)],Expanded(child:Column(children:[if(narrow)Builder(builder:(context)=>Align(alignment:AlignmentDirectional.centerStart,child:IconButton(onPressed:()=>Scaffold.of(context).openDrawer(),icon:const Icon(Icons.menu)))),topBar(),SizedBox(height:2,child:busy?const LinearProgressIndicator(minHeight:2):null),Expanded(child:SingleChildScrollView(padding:EdgeInsets.all(narrow?16:34),child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1482),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[if(error.isNotEmpty)Padding(padding:const EdgeInsets.only(bottom:14),child:card(Text(error,style:const TextStyle(color:red)))),if(busy&&detail==null)const Center(child:Padding(padding:EdgeInsets.all(24),child:CircularProgressIndicator()))else if(role.isEmpty)disconnected()else if(detail!=null)profile()else if(adminPages.contains(page))AdminPanel(key:ValueKey(page),api:api,page:page,ar:widget.ar)else if(page=='historical'&&role=='owner')HistoricalPanel(key:const ValueKey('historical'),api:api,ar:widget.ar)else if(page=='settings')settings()else if(page=='overview')overview()else listing()]))))) ]))]));});
}

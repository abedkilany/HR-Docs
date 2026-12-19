import 'package:flutter/material.dart';
import 'api.dart';
import 'attachment_panel.dart';
import 'form_preview.dart';

String _s(Object? x)=>x?.toString()??'';
List<Json> _list(Object? x)=>x is List?x.cast<Json>():<Json>[];
bool _on(Object? x)=>x==1||x==true;
class AdminPanel extends StatefulWidget {
  const AdminPanel({super.key,required this.api,required this.page,required this.ar});
  final HrApi api;
  final String page;
  final bool ar;
  @override State<AdminPanel> createState()=>_AdminPanelState();
}
class _AdminPanelState extends State<AdminPanel>{
  Json? data;
  String selected='',error='';
  bool busy=true;
  HrApi get api=>widget.api;
  String t(String en,String ar)=>widget.ar?ar:en;
  @override void initState(){super.initState();load();}
  Future<void> load() async {
    if(!mounted)return;
    setState((){busy=true;error='';data=null;});
    try{
      final Json v;
      if(widget.page=='catalog'){
        v={'departments':items(await api.departments()),'jobs':items(await api.jobs())};
      }else if(widget.page=='forms'&&selected.isNotEmpty){v=await api.adminRead('form-detail',{'id':selected});}
      else if(widget.page=='inbox'&&selected.isNotEmpty){v=await api.adminRead('receipt',{'id':selected});}
      else{v=await api.adminRead(widget.page);}
      if(mounted)setState(()=>data=v);
    }catch(e){if(mounted)setState(()=>error=_s(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> select(String id) async {selected=id;await load();}
  Future<void> write(String command,Map<String,String> fields) async {
    if(busy)return;
    setState((){busy=true;error='';});
    String? failure;
    try{await api.adminWrite(command,fields);}catch(e){failure=_s(e);}
    if(!mounted)return;
    await load();
    if(!mounted)return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(failure==null?t('Saved','تم الحفظ'):t('Not confirmed. Check refreshed records: $failure','العملية غير مؤكدة. تحقق من البيانات: $failure'))));
  }
  Future<bool> confirm(String title) async => await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(title),content:Text(t('This changes server records. Continue?','ستتغير بيانات الخادم. متابعة؟')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:Text(t('Cancel','إلغاء'))),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(t('Confirm','تأكيد')))]))==true;
  Future<void> confirmed(String title,String command,Map<String,String> fields) async {if(await confirm(title)&&mounted)await write(command,fields);}
  Future<void> edit(String title,String command,Map<String,String> base,Map<String,String> values,{Map<String,Map<String,String>> choices=const {},Set<String> optional=const {},Map<String,String> labels=const {}}) async {
    final result=await showDialog<Map<String,String>>(context:context,barrierDismissible:false,builder:(_)=>_FieldsDialog(title:title,ar:widget.ar,values:values,choices:choices,optional:optional,labels:labels));
    if(result!=null&&mounted)await write(command,{...base,...result});
  }
  Widget button(String en,String ar,VoidCallback action)=>OutlinedButton(onPressed:busy?null:action,child:Text(t(en,ar)));
  Widget section(String en,String ar)=>Padding(padding:const EdgeInsets.only(top:20,bottom:8),child:Text(t(en,ar),style:Theme.of(context).textTheme.titleLarge));
  Widget row(String title,String subtitle,List<Widget> actions)=>Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title,style:Theme.of(context).textTheme.titleMedium),Text(subtitle),const SizedBox(height:6),Wrap(spacing:8,runSpacing:6,children:actions)])));
  Map<String,String> get names=>{'name_ar':t('Arabic name','الاسم العربي'),'name_en':t('English name','الاسم الإنجليزي'),'enabled':t('Status','الحالة'),'code':t('Stable code (snake_case)','الرمز الثابت'),'department_id':t('Department','القسم'),'title_ar':t('Arabic title','العنوان العربي'),'title_en':t('English title','العنوان الإنجليزي')};
  Map<String,String> get enabled=>{'1':t('Enabled','مفعّل'),'0':t('Disabled','معطّل')};
  List<Widget> catalog(Json d){final deps=_list(d['departments']),jobs=_list(d['jobs']);final depChoices={for(final x in deps)if(_on(x['enabled']))_s(x['id']):_s(x[widget.ar?'name_ar':'name_en'])};return [
    section('Departments','الأقسام'),button('New department','قسم جديد',()=>edit(t('New department','قسم جديد'),'catalog-create',{'kind':'department','request_key':newRequestKey()},{'code':'','name_ar':'','name_en':''},labels:names)),
    for(final x in deps)row(_s(x[widget.ar?'name_ar':'name_en']), '${_s(x['code'])} · ${enabled[_s(x['enabled'])]??enabled[_on(x['enabled'])?'1':'0']}',[button('Edit','تعديل',()=>edit(t('Edit department','تعديل القسم'),'catalog-change',{'kind':'department','id':_s(x['id']),'revision':_s(x['revision'])},{'name_ar':_s(x['name_ar']),'name_en':_s(x['name_en']),'enabled':_on(x['enabled'])?'1':'0'},choices:{'enabled':enabled},labels:names))]),
    section('Jobs','الوظائف'),if(depChoices.isNotEmpty)button('New job','وظيفة جديدة',()=>edit(t('New job','وظيفة جديدة'),'catalog-create',{'kind':'job','request_key':newRequestKey()},{'department_id':depChoices.keys.first,'title_ar':'','title_en':''},choices:{'department_id':depChoices},labels:names)),
    for(final x in jobs)row(_s(x[widget.ar?'title_ar':'title_en']), '${deps.where((y)=>y['id']==x['department_id']).map((y)=>_s(y[widget.ar?'name_ar':'name_en'])).join()} · ${enabled[_on(x['enabled'])?'1':'0']}',[button('Edit','تعديل',()=>edit(t('Edit job','تعديل الوظيفة'),'catalog-change',{'kind':'job','id':_s(x['id']),'revision':_s(x['revision'])},{'name_ar':_s(x['title_ar']),'name_en':_s(x['title_en']),'enabled':_on(x['enabled'])?'1':'0'},choices:{'enabled':enabled},labels:names))]),
  ];}
  List<Widget> accounts(Json d)=>[
    button('Allow HR account','السماح بحساب HR',()=>edit(t('Allow HR account (no email sent)','السماح بحساب (دون إرسال بريد)'),'account-invite',{}, {'email':''},labels:{'email':t('Google email','بريد Google')})),
    for(final x in items(d))row(_s(x['email_normalized']), '${_s(x['role'])} · ${x['enrolled']!=true?t('Pending','بانتظار التسجيل'):_on(x['enabled'])?t('Active','نشط'):t('Disabled','معطّل')}',[if(x['role']=='hr')button(x['enrolled']!=true?'Cancel invitation':_on(x['enabled'])?'Disable':'Enable',x['enrolled']!=true?'إلغاء الدعوة':_on(x['enabled'])?'تعطيل':'تفعيل',()=>confirmed(t('Change account access','تغيير صلاحية الحساب'),'account-access',{'id':_s(x['id']),'revision':_s(x['revision']),'action':x['enrolled']!=true?'cancel':_on(x['enabled'])?'disable':'enable'}))]),
  ];
  Map<String,String> draftBase(Json d,String action)=>{'id':_s(d['id']),'revision':_s(d['revision']),'action':action};
  Future<void> question(Json d,Json? q) async {
    final options=_list(q?['options']);
    await edit(t('Question','السؤال'),'form-change',{...draftBase(d,q==null?'add':'edit_question'),if(q!=null)'qid':_s(q['id'])},{if(q==null)'key':'','label_ar':_s(q?['label_ar']),'label_en':_s(q?['label_en']),'type':_s(q?['type']??'text'),'required':q?['required']==true?'1':'0','options_ar':options.map((x)=>_s(x['label_ar'])).join('\n'),'options_en':options.map((x)=>_s(x['label_en'])).join('\n')},choices:{'type':{for(final x in ['text','textarea','number','date','select','radio','checkbox'])x:x},'required':{'0':t('No','لا'),'1':t('Yes','نعم')}},optional:{'key','options_ar','options_en'},labels:{'key':t('Stable key (optional)','مفتاح ثابت (اختياري)'),'label_ar':t('Arabic question','السؤال بالعربية'),'label_en':t('English question','السؤال بالإنجليزية'),'type':t('Type','النوع'),'required':t('Required','إلزامي'),'options_ar':t('Arabic options, one per line','الخيارات العربية، كل خيار بسطر'),'options_en':t('English options, same order','الخيارات الإنجليزية بنفس الترتيب')});
  }
  Future<void> organize(Json d,Json q,List<Json> earlier) async {
    final sec=q['section'] is Json?q['section'] as Json:<String,dynamic>{},cond=q['condition'] is Json?q['condition'] as Json:<String,dynamic>{};
    await edit(t('Section and condition','القسم والشرط'),'form-change',{...draftBase(d,'organize'),'qid':_s(q['id'])},{'section_ar':_s(sec['ar']),'section_en':_s(sec['en']),'source_id':_s(cond['source_id']),'condition_op':_s(cond['op']??'eq'),'condition_value':_s(cond['value'])},choices:{'source_id':{'':t('Always','دائماً'),for(final x in earlier)if(['number','radio','select'].contains(x['type']))_s(x['id']):_s(x[widget.ar?'label_ar':'label_en'])},'condition_op':{'eq':t('Equals','يساوي'),'gt':t('Greater','أكبر'),'lt':t('Less','أقل')}},optional:{'section_ar','section_en','source_id','condition_value'},labels:{'section_ar':t('Arabic section','القسم العربي'),'section_en':t('English section','القسم الإنجليزي'),'source_id':t('Show if','إظهار إذا'),'condition_op':t('Operator','المقارنة'),'condition_value':t('Number or exact English option','رقم أو الخيار الإنجليزي حرفياً')});
  }
  Future<void> preview(Json schema) async {await showDialog<void>(context:context,builder:(_)=>FormPreview(schema:schema,ar:widget.ar));}
  Future<void> version(Json d,Json v) async {try{final r=await api.adminRead('form-version',{'id':_s(d['id']),'version':_s(v['id']),'lang':widget.ar?'ar':'en'});if(mounted)await preview(r['schema'] as Json);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(_s(e))));}}
  List<Widget> forms(Json d){if(selected.isEmpty){final jobs={for(final j in _list(d['jobs']))_s(j['id']):_s(j['title_en'])};return [if(jobs.isNotEmpty)button('New form','نموذج جديد',()=>edit(t('Create form','إنشاء نموذج'),'form-create',{}, {'job_id':jobs.keys.first,'title_ar':'','title_en':''},choices:{'job_id':jobs},labels:{...names,'job_id':t('Job','الوظيفة')})),for(final x in items(d))row(_s(x[widget.ar?'title_ar':'title_en']),'${_s(x['job'])} · r${x['revision']}',[button('Open','فتح',()=>select(_s(x['id'])))])];}
    final draft=d['draft'] as Json,qs=_list(d['questions']);return [button('Back to forms','العودة للنماذج',()=>select('')),section(_s(draft['title_en']),_s(draft['title_ar'])),Text('r${draft['revision']}'),Wrap(spacing:8,runSpacing:8,children:[button('Edit details','تعديل التفاصيل',()=>edit(t('Form details','تفاصيل النموذج'),'form-change',draftBase(draft,'details'),{for(final k in ['title_ar','title_en','description_ar','description_en'])k:_s(draft[k])},optional:{'description_ar','description_en'},labels:{...names,'description_ar':t('Arabic description','الوصف العربي'),'description_en':t('English description','الوصف الإنجليزي')})),button('Interactive preview','معاينة تفاعلية',()=>preview({...draft,'questions':qs})),if(d['advanced']==true)button('Publish version','نشر نسخة',()=>confirmed(t('Publish immutable version','نشر نسخة ثابتة'),'form-change',{...draftBase(draft,'publish'),'confirm':'yes'})),if(d['active_version_id']!=null)button('Unpublish','إلغاء النشر',()=>confirmed(t('Unpublish form','إلغاء نشر النموذج'),'form-change',{...draftBase(draft,'unpublish'),'confirm':'yes'}))]),section('Questions','الأسئلة'),button('Add question','إضافة سؤال',()=>question(draft,null)),for(var i=0;i<qs.length;i++)row('${i+1}. ${_s(qs[i][widget.ar?'label_ar':'label_en'])}', '${qs[i]['type']} · ${qs[i]['key']}',[button('Edit','تعديل',()=>question(draft,qs[i])),if(d['advanced']==true)button('Section / condition','قسم / شرط',()=>organize(draft,qs[i],qs.take(i).toList())),if(i>0)button('Up','أعلى',()=>write('form-change',{...draftBase(draft,'up'),'qid':_s(qs[i]['id'])})),if(i+1<qs.length)button('Down','أسفل',()=>write('form-change',{...draftBase(draft,'down'),'qid':_s(qs[i]['id'])})),button('Remove','إزالة',()=>confirmed(t('Remove question','إزالة السؤال'),'form-change',{...draftBase(draft,'remove'),'qid':_s(qs[i]['id']),'confirm':'yes'}))]),section('Published versions','النسخ المنشورة'),for(final v in _list(d['versions']))row('${t('Version','النسخة')} ${v['version_no']}',v['id']==d['active_version_id']?t('Active','نشطة'):t('Historical','سابقة'),[button('View','عرض',()=>version(draft,v))])];}
  List<Widget> inbox(Json d){if(selected.isEmpty)return [for(final x in items(d))row(_s(x['full_name']),'${x['test_mode']==1?'TEST':'PUBLIC'} · ${x['application_id']==null?t('Not converted','غير محوّل'):t('Converted','محوّل')}',[button('Open','فتح',()=>select(_s(x['id'])))])];final r=d['receipt'] as Json;return [button('Back to inbox','العودة للصندوق',()=>select('')),receiptView(r,widget.ar),if(r['cv'] is Json)button('Preview original CV','معاينة السيرة الذاتية',()=>showDialog<void>(context:context,builder:(_)=>AttachmentViewer(api:api,id:selected,file:r['cv'] as Json,ar:widget.ar,portalReceipt:true))),if(r['can_convert']==true)button('Convert to application','تحويل إلى طلب',()=>confirmed(t('Convert portal submission','تحويل طلب البوابة'),'portal-convert',{'id':selected,'confirm':'yes'}))];}
  @override Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[Align(alignment:AlignmentDirectional.centerEnd,child:button('Refresh','تحديث',load)),if(busy)const Center(child:CircularProgressIndicator())else if(error.isNotEmpty)Text(error)else if(data!=null)...(switch(widget.page){'catalog'=>catalog(data!),'accounts'=>accounts(data!),'forms'=>forms(data!),_=>inbox(data!)})]);
}
Widget receiptView(Json r,bool ar)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(_s(r['full_name']),style:const TextStyle(fontWeight:FontWeight.bold,fontSize:20)),SelectableText('${_s(r['phone'])} | ${_s(r['email'])}'),Text('${ar?'النسخة':'Version'} ${r['version_no']} · ${r['test_mode']==1?'TEST':'PUBLIC'}'),for(final a in _list(r['answers']))ListTile(title:Text(_s(a[ar?'label_ar':'label_en'])),subtitle:SelectableText(a['value'] is List?(a['value'] as List).join(', '):_s(a['value']))) ]);
class _FieldsDialog extends StatefulWidget {
  const _FieldsDialog({required this.title,required this.ar,required this.values,required this.choices,required this.optional,required this.labels});
  final String title;final bool ar;final Map<String,String> values,labels;final Map<String,Map<String,String>> choices;final Set<String> optional;
  @override State<_FieldsDialog> createState()=>_FieldsDialogState();
}
class _FieldsDialogState extends State<_FieldsDialog>{
  final form=GlobalKey<FormState>();late final values=Map<String,String>.from(widget.values);
  @override Widget build(BuildContext context)=>AlertDialog(title:Text(widget.title),content:SizedBox(width:520,child:Form(key:form,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[for(final e in widget.values.entries)Padding(padding:const EdgeInsets.only(bottom:12),child:widget.choices.containsKey(e.key)?DropdownButtonFormField<String>(isExpanded:true,initialValue:widget.choices[e.key]!.containsKey(values[e.key])?values[e.key]:null,decoration:InputDecoration(labelText:widget.labels[e.key]??e.key),items:[for(final c in widget.choices[e.key]!.entries)DropdownMenuItem(value:c.key,child:Text(c.value,overflow:TextOverflow.ellipsis))],onChanged:(v)=>values[e.key]=v??'',validator:(v)=>v==null&&!widget.optional.contains(e.key)?(widget.ar?'إلزامي':'Required'):null):TextFormField(initialValue:e.value,decoration:InputDecoration(labelText:widget.labels[e.key]??e.key),maxLines:e.key.startsWith('description')||e.key.startsWith('options')?3:1,onChanged:(v)=>values[e.key]=v,validator:(v)=>!widget.optional.contains(e.key)&&(v??'').trim().isEmpty?(widget.ar?'إلزامي':'Required'):null))])))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:Text(widget.ar?'إلغاء':'Cancel')),FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(context,values);},child:Text(widget.ar?'حفظ':'Save'))]);
}

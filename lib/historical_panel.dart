import 'package:flutter/material.dart';
import 'api.dart';

/// Owner-only review. No operational actions, attachment download or data writes.
class HistoricalPanel extends StatefulWidget {
  const HistoricalPanel({super.key, required this.api, required this.ar});
  final HrApi api;
  final bool ar;
  @override State<HistoricalPanel> createState() => _HistoricalPanelState();
}

class _RestoreDialog extends StatefulWidget {
  const _RestoreDialog({required this.records,required this.jobs,required this.ar});
  final List<Json> records,jobs;
  final bool ar;
  @override State<_RestoreDialog> createState()=>_RestoreDialogState();
}
class _RestoreDialogState extends State<_RestoreDialog> {
  late final List<String> _jobIds=List.filled(widget.records.length,widget.jobs.first['id'] as String);
  late final List<TextEditingController> _phones=[for(final r in widget.records)TextEditingController(text:r['phone'] is String?r['phone'] as String:'')];
  String t(String en,String ar)=>widget.ar?ar:en;
  @override void dispose(){for(final c in _phones)c.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(title:Text(t('Return records to Applicants','إعادة السجلات إلى المتقدمون')),content:SizedBox(width:650,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(t('Choose an active real job for each record and correct invalid phone numbers. Originals stay unchanged.','اختر مسمى فعلياً ومفعّلاً لكل سجل وصحح أرقام الهاتف غير الصالحة. تبقى السجلات الأصلية كما هي.')),
    for(var i=0;i<widget.records.length;i++)Card(child:Padding(padding:const EdgeInsets.all(8),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text('${widget.records[i]['full_name']??'—'} · ${widget.records[i]['original_job']??'—'}'),
      DropdownButtonFormField<String>(initialValue:_jobIds[i],isExpanded:true,decoration:InputDecoration(labelText:t('Job','المسمى الوظيفي')),items:[for(final j in widget.jobs)DropdownMenuItem(value:j['id'] as String,child:Text(widget.ar?'${j['title_ar']}':'${j['title_en']}',overflow:TextOverflow.ellipsis))],onChanged:(v){if(v!=null)setState(()=>_jobIds[i]=v);}),
      TextField(controller:_phones[i],keyboardType:TextInputType.phone,maxLength:40,decoration:InputDecoration(labelText:t('Phone','رقم الهاتف'),counterText:'')),
    ]))),
  ]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:Text(t('Cancel','إلغاء'))),FilledButton(onPressed:(){final phones=_phones.map((x)=>x.text.trim()).toList();if(phones.any((x)=>!RegExp(r'^[+0-9 ()-]+$').hasMatch(x)||x.replaceAll(RegExp(r'\D'),'').length<3))return;Navigator.pop(context,[for(var i=0;i<widget.records.length;i)<String,dynamic>{'id':widget.records[i]['id'],'job_id':_jobIds[i],'phone':phones[i]}]);},child:Text(t('Return selected','إعادة المحدد')))]);
}
class _HistoricalPanelState extends State<HistoricalPanel> {
  final _search = TextEditingController();
  List<Json> _rows = [];
  List<Json> _excelRows = [];
  final Map<String,Json> _selectedRows = {};
  Json? _detail;
  String _query = '', _error = '', _mode = 'REVIEW_ONLY';
  int _page = 1, _generation = 0;
  bool _busy = true, _ready = false, _more = false, _showExcel = false;
  String t(String en, String ar) => widget.ar ? ar : en;
  String value(Object? v) => v == null || v == '' ? '—' : v.toString();
  String date(Object? v) => v is int && v.abs() <= 8640000000000000 ? DateTime.fromMillisecondsSinceEpoch(v, isUtc:true).toIso8601String() : '—';
  String disposition(Object? v) => switch(v) {
    'active' => t('Active in P07 DEV', 'مفعّل في P07 على DEV'),
    'activation_proposed' => t('Activation proposed — not active', 'مقترح للتفعيل — غير نشط'),
    'historical_only' => t('Historical only', 'تاريخي فقط'),
    _ => value(v),
  };
  String exceptionReason(Object? v) => switch(v) {
    'invalid_required_contact' => t('Required contact fields are invalid; source values preserved.','بيانات الاتصال المطلوبة غير صالحة؛ احتُفظ بقيم المصدر كما هي.'),
    'unsupported_status' => t('Legacy status is not supported for activation.','حالة المصدر غير مدعومة للتفعيل.'),
    _ => value(v),
  };
  @override void initState() { super.initState(); _load(); }
  @override void dispose() { _generation++; _search.dispose(); super.dispose(); }
  Future<void> _load() async {
    final ticket = ++_generation;
    setState(() { _busy = true; _error = ''; _detail = null; _rows = []; _ready = false; _more = false; });
    try {
      final r = await widget.api.historicalRecords(_query, _page);
      final rows = items(r);
      if (!['REVIEW_ONLY','P07_OPERATIONAL'].contains(r['mode']) || r['ready'] is! bool || r['page'] != _page || r['has_more'] is! bool || rows.any((e) => e['id'] is! String)) throw const ApiError('INVALID_HISTORY_RESPONSE');
      if (!mounted || ticket != _generation) return;
      setState(() { _rows = rows; _mode = r['mode'] as String; _ready = r['ready'] == true; _more = r['has_more'] == true; });
    } catch(e) {
      if (mounted && ticket == _generation) setState(() => _error = e is ApiError ? e.code : 'HISTORY_UNAVAILABLE');
    } finally { if (mounted && ticket == _generation) setState(() => _busy = false); }
  }
  Future<void> _open(String id) async {
    final ticket = ++_generation;
    setState(() { _busy = true; _error = ''; _detail = null; });
    try {
      final r = await widget.api.historicalRecord(id);
      final d = r['record'];
      if (!['REVIEW_ONLY','P07_OPERATIONAL'].contains(r['mode']) || d is! Json || d['id'] != id) throw const ApiError('INVALID_HISTORY_RESPONSE');
      if (mounted && ticket == _generation) setState(() => _detail = d);
    } catch(e) {
      if (mounted && ticket == _generation) setState(() { _rows = []; _ready = false; _error = e is ApiError ? e.code : 'HISTORY_UNAVAILABLE'; });
    } finally { if (mounted && ticket == _generation) setState(() => _busy = false); }
  }
  Future<void> _loadExcel() async {
    final ticket = ++_generation;
    setState(() { _busy = true; _error = ''; _detail = null; _ready = false; });
    try {
      final r = await widget.api.historicalExcel();
      final rows = items(r);
      if (r['mode'] != 'REVIEW_ONLY' || r['ready'] != true || r['count'] != 41 || rows.length != 41 || rows.any((e) => e['review_id'] is! String || e['row'] is! int || e['legacy_row'] is! List || e['candidates'] is! List)) throw const ApiError('INVALID_EXCEL_REVIEW_RESPONSE');
      if (!mounted || ticket != _generation) return;
      setState(() { _excelRows = rows; _ready = true; });
    } catch(e) {
      if (mounted && ticket == _generation) setState(() => _error = e is ApiError ? e.code : 'HISTORY_UNAVAILABLE');
    } finally { if (mounted && ticket == _generation) setState(() => _busy = false); }
  }
  Future<void> _restoreSelected() async {
    try {
      final jobs=items(await widget.api.jobs()).where((j)=>(j['enabled']==1||j['enabled']==true)&&(j['department_enabled']==1||j['department_enabled']==true)&&j['id'] is String).toList();
      final depts=items(await widget.api.departments()),codes={for(final d in depts)if(d['id'] is String)d['id']:d['code']};
      jobs.removeWhere((j)=>codes[j['department_id']] is String&&(codes[j['department_id']] as String).startsWith('test_'));
      if(jobs.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t('Add an enabled real job before restoring.','أضف مسمى وظيفياً فعلياً ومفعّلاً قبل الإعادة.'))));return;}
      final selected=_selectedRows.values.toList();
      final result=await showDialog<List<Json>>(context:context,barrierDismissible:false,builder:(_)=>_RestoreDialog(records:selected,jobs:jobs,ar:widget.ar));
      if(result==null||result.isEmpty||!mounted)return;
      final response=await widget.api.restoreHistorical(result),restored=response['restored'] as List;
      final count=restored.whereType<Json>().where((x)=>x['already_restored']!=true).length;
      setState(()=>_selectedRows.clear());
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t('Returned $count record(s) to Applicants.','تمت إعادة $count سجل إلى المتقدمون.'))));
      await _load();
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e is ApiError?e.code:'RESTORE_FAILED')));}
  }
  void _apply() { _query = _search.text.trim(); _page = 1; _load(); }
  String family(Json r) { final f=r['family'];return f is Json?value(f[widget.ar?'ar':'en']):'—'; }
  Widget _excelView(Json x) {
    final cells=x['legacy_row'] as List, candidates=x['candidates'] as List;
    return Card(child:ExpansionTile(title:Text('${t('Excel row','سطر Excel')} ${x['row']}'),subtitle:Text(value(x['reason'])),children:[
      for(var i=0;i<cells.length;i++) ListTile(dense:true,title:Text('${t('Original cell','الخلية الأصلية')} ${i+1}'),subtitle:SelectableText(value(cells[i]))),
      if(candidates.isEmpty) ListTile(title:Text(t('No candidate record','لا يوجد سجل مرشح'))),
      for(final c in candidates.whereType<Json>()) ListTile(title:Text('${t('Candidate','مرشح')} · ${value(c['match'])}'),subtitle:Text(c['record'] is Json?'${value((c['record'] as Json)['full_name'])} · ${value((c['record'] as Json)['phone'])} · ${value((c['record'] as Json)['original_job'])}':'${value(c['id'])} · ${t('record unavailable','السجل غير متاح')}')),
    ]));
  }
  Widget _detailView(Json d) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children:[
    Align(alignment: AlignmentDirectional.centerStart, child: TextButton(onPressed:()=>setState(()=>_detail=null), child:Text(t('Back','رجوع')))),
    for(final e in <String,Object?>{
      t('Applicant','المتقدم'):d['full_name'], t('Job family classification','تصنيف العائلة الوظيفية'):family(d), t('Source','المصدر'):d['source'], t('Original job label','المسمى/التسمية الأصلية'):d['original_job'], t('Original status','الحالة الأصلية'):d['original_status'],
      t(_mode == 'P07_OPERATIONAL' ? 'Active status' : 'Proposed status (not active)',_mode == 'P07_OPERATIONAL' ? 'الحالة المفعّلة' : 'الحالة المقترحة (غير نشطة)'):_mode == 'P07_OPERATIONAL' ? d['status'] : d['proposed_status'], t('Review disposition','قرار المراجعة'):disposition(d['disposition']),
      t('Created (reviewed UTC)','الإنشاء (UTC مراجع)'):date(d['created_at_ms']), t('Updated (reviewed UTC)','التحديث (UTC مراجع)'):date(d['updated_at_ms']),
      if (_mode == 'P07_OPERATIONAL' && d['disposition'] == 'historical_only') t('Historical exception','استثناء تاريخي'):exceptionReason(d['exception_reason']),
      t('Phone proposal','الهاتف المقترح'):d['phone'], t('Email proposal','البريد المقترح'):d['email'], t('Notes proposal','الملاحظات المقترحة'):d['notes'], t('Rating proposal','العلامة المقترحة'):d['rating'],
      t('Verified attachments','المرفقات المتحققة'):d['attachments'], t('Pending attachment links','روابط المرفقات قيد التحقق'):d['pending_attachments'],
    }.entries) ListTile(title:Text(e.key),subtitle:SelectableText(value(e.value))),
  ]);
  @override Widget build(BuildContext context) => Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(t('P07 applications and Excel review','طلبات P07 ومراجعة Excel'),style:Theme.of(context).textTheme.headlineMedium),
    const SizedBox(height:8),Text(_mode == 'P07_OPERATIONAL' ? t('Owner view of activated DEV records. The original label and status are preserved under the approved family classification. Ten records remain historical because five statuses are unsupported and five required phone values are invalid. Excel cases remain review-only; no individual job titles are invented.','عرض المالك للسجلات المفعّلة على DEV. نحافظ على التسمية والحالة الأصلية ضمن تصنيف العائلة المعتمد. تبقى عشرة سجلات تاريخية: خمس حالات غير مدعومة وخمسة أرقام هاتف غير صالحة. حالات Excel للمراجعة فقط ولا نختلق مسميات وظيفية فردية.') : t('Owner review only. Source job labels are preserved under the approved family categories. Excel cases remain historical; no forced links or operational edits are available here.','للمراجعة من المالك فقط. نحافظ على التسميات الأصلية ضمن التصنيفات المعتمدة. تبقى حالات Excel تاريخية دون ربط قسري أو تعديل تشغيلي.')),
    const SizedBox(height:10),Wrap(spacing:8,children:[OutlinedButton(onPressed:_busy?null:(){setState(()=>_showExcel=false);_page=1;_load();},child:Text(t('Applications (474)','الطلبات (474)')),),OutlinedButton(onPressed:_busy?null:(){setState(()=>_showExcel=true);_loadExcel();},child:Text(t('Excel review (41)','مراجعة Excel (41)')))]),
    const SizedBox(height:16),
    if(_busy) const Center(child:CircularProgressIndicator()) else ...[
      if(_error.isNotEmpty) ...[Text(_error),Align(alignment:AlignmentDirectional.centerStart,child:OutlinedButton(onPressed:_showExcel?_loadExcel:_load,child:Text(t('Retry','إعادة المحاولة'))))]
      else if(!_ready) ...[Text(t('Historical review dataset is not prepared.','بيانات المراجعة التاريخية غير مجهزة.')),Align(alignment:AlignmentDirectional.centerStart,child:OutlinedButton(onPressed:_showExcel?_loadExcel:_load,child:Text(t('Refresh','تحديث'))))]
      else if(_detail!=null) _detailView(_detail!)
      else if(_showExcel) ...[
        Text(t('Read-only Excel cases. Candidate details are for review; this screen does not link or change records.','حالات Excel للقراءة فقط. بيانات المرشحين للمراجعة ولا تربط هذه الشاشة السجلات أو تغيّرها.')),
        for(final r in _excelRows) _excelView(r),
      ]
      else ...[
        Wrap(spacing:12,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[SizedBox(width:260,child:TextField(controller:_search,maxLength:160,decoration:InputDecoration(labelText:t('Search name','بحث بالاسم'),counterText:''),onSubmitted:(_)=>_apply())),FilledButton(onPressed:_apply,child:Text(t('Search','بحث')))]),
        if(_mode=='P07_OPERATIONAL') ...[const SizedBox(height:8),Wrap(spacing:8,runSpacing:4,crossAxisAlignment:WrapCrossAlignment.center,children:[Text(t('${_selectedRows.length} selected (max 20)','المحدد ${_selectedRows.length} (حد أقصى 20)')),FilledButton.icon(onPressed:_selectedRows.isEmpty||_selectedRows.length>20?null:_restoreSelected,icon:const Icon(Icons.undo),label:Text(t('Return to Applicants','إعادة إلى المتقدمون'))),if(_selectedRows.isNotEmpty)TextButton(onPressed:()=>setState(_selectedRows.clear),child:Text(t('Clear','مسح')))]),Text(t('The original P07 record stays unchanged; the returned copy is added to Applicants and audited.','يبقى سجل P07 الأصلي كما هو؛ تضاف نسخة إلى المتقدمون وتُسجل العملية في سجل التدقيق.'))],
        const SizedBox(height:12),
        if(_rows.isEmpty) Text(t('No matching records','لا توجد سجلات مطابقة')) else SingleChildScrollView(scrollDirection:Axis.horizontal,child:DataTable(columns:[for(final h in [t('Applicant','المتقدم'),t('Family category','تصنيف العائلة'),t('Source','المصدر'),t('Original status','الحالة الأصلية'),t('P07 status','حالة P07'),t('Verified files','ملفات متحققة'),t('Pending links','روابط معلقة')])DataColumn(label:Text(h))],rows:[for(final r in _rows)DataRow(selected:_selectedRows.containsKey(r['id']),onSelectChanged:_mode=='P07_OPERATIONAL'&&r['restored_application_id']==null?(v){setState((){final id=r['id'] as String;if(v==true&&_selectedRows.length<20)_selectedRows[id]=r;else if(v!=true)_selectedRows.remove(id);});}:null,cells:[DataCell(TextButton(onPressed:()=>_open(r['id'] as String),child:Text(value(r['full_name'])))),DataCell(Text(family(r))),DataCell(Text(value(r['source']))),DataCell(Text(value(r['original_status']))),DataCell(Text(value(r['status']??r['disposition']))),DataCell(Text(value(r['attachments']))),DataCell(Text(value(r['pending_attachments'])))])])),
        Row(mainAxisAlignment:MainAxisAlignment.center,children:[IconButton(onPressed:_page>1?(){_page--;_load();}:null,icon:const Icon(Icons.chevron_left)),Text(t('Page $_page','صفحة $_page')),IconButton(onPressed:_more?(){_page++;_load();}:null,icon:const Icon(Icons.chevron_right))]),
      ],
    ],
  ]);
}

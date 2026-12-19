import 'package:flutter/material.dart';
import 'api.dart';

class EditDialog extends StatefulWidget {
  const EditDialog({super.key,required this.api,required this.application,required this.action,required this.role,required this.ar,required this.statusLabel});
  final HrApi api;
  final Json application;
  final String action,role;
  final bool ar;
  final String Function(String) statusLabel;
  @override State<EditDialog> createState()=>_EditDialogState();
}
class _EditDialogState extends State<EditDialog>{
  final controllers=<String,TextEditingController>{};
  final key=GlobalKey<FormState>();
  final requestKey=newRequestKey();
  Map<String,String>? sent;
  bool busy=false,definitive=false;
  String error='',status='';
  String t(String en,String ar)=>widget.ar?ar:en;
  String get action=>widget.action;
  @override void initState(){super.initState();
    final a=widget.application;
    final names=switch(action){'edit'=>['full_name','phone','email','notes'],'evaluate'=>['rating','evaluation'],'interview'=>['interview'],'train'=>['training_start'],_ => <String>[]};
    for(final n in names){controllers[n]=TextEditingController(text:(a[n=='interview'?'interview_local':n]??'').toString());}
    if(action=='status')status=allowedStatuses(a,widget.role).first;
  }
  @override void dispose(){for(final c in controllers.values){c.dispose();}super.dispose();}
  String get title=>switch(action){'edit'=>t('Edit contact and notes','تعديل المعلومات والملاحظات'),'status'=>t('Change status','تغيير الحالة'),'interview'=>t('Schedule interview','تحديد مقابلة'),'evaluate'=>t('Evaluate applicant','تقييم المتقدم'),'train'=>t('Convert to trainee','تحويل إلى متدرب'),'archive'=>t('Archive application','أرشفة الطلب'),_=>t('Restore application','استعادة الطلب')};
  Future<void> date(String field) async {
    final c=controllers[field]!;
    final initial=DateTime.tryParse(c.text)??DateTime.now();
    final day=await showDatePicker(context:context,initialDate:initial,firstDate:DateTime(1900),lastDate:DateTime(2100,12,31));
    if(day==null||!mounted)return;
    final d='${day.year.toString().padLeft(4,'0')}-${day.month.toString().padLeft(2,'0')}-${day.day.toString().padLeft(2,'0')}';
    if(field=='interview'){
      final time=await showTimePicker(context:context,initialTime:TimeOfDay.fromDateTime(initial));
      if(time==null||!mounted)return;
      c.text='${d}T${time.hour.toString().padLeft(2,'0')}:${time.minute.toString().padLeft(2,'0')}';
    }else{c.text=d;}
  }
  Widget field(String n,String label,int max,{bool isRequired=true,bool multiline=false,bool dateField=false})=>Padding(padding:const EdgeInsets.only(bottom:12),child:TextFormField(controller:controllers[n],enabled:!busy&&sent==null,readOnly:dateField,onTap:dateField?()=>date(n):null,maxLength:max,maxLines:multiline?3:1,keyboardType:n=='rating'?TextInputType.number:n=='phone'?TextInputType.phone:n=='email'?TextInputType.emailAddress:TextInputType.text,decoration:InputDecoration(labelText:label,suffixIcon:dateField?const Icon(Icons.calendar_today):null),validator:(v){final x=v?.trim()??'';if(isRequired&&x.isEmpty)return t('Required','حقل مطلوب');if(n=='rating'&&(!RegExp(r'^\d{1,3}$').hasMatch(x)||(int.tryParse(x)??101)>100))return t('Enter 0–100','أدخل رقماً من 0 إلى 100');return null;}));
  Future<void> submit() async {
    if(busy||definitive)return;
    if(sent==null){if(!(key.currentState?.validate()??false))return;sent={for(final e in controllers.entries)e.key:e.value.text.trim(),if(action=='status')'status':status};}
    setState((){busy=true;error='';});
    try{await widget.api.change(widget.application,action,sent!,requestKey);if(mounted)Navigator.of(context).pop(true);}
    catch(e){if(!mounted)return;setState((){busy=false;final code=e is ApiError?e.status:null;definitive=code!=null&&[400,401,403,404,409,413,415].contains(code);error=definitive?t('Request rejected. Close and reload before editing again. (${e is ApiError?e.code:code})','رُفض الطلب. أغلق النافذة وحدّث البيانات قبل التعديل مجدداً. (${e is ApiError?e.code:code})'):t('Result not confirmed. Retry the same request or close to refresh.','لم تتأكد نتيجة الحفظ. أعد المحاولة بنفس الطلب أو أغلق لتحديث البيانات.');});}
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:!busy,child:AlertDialog(title:Text(title),content:SizedBox(width:460,child:SingleChildScrollView(child:Form(key:key,child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    if(action=='edit')...[field('full_name',t('Full name','الاسم الكامل'),160),field('phone',t('Phone','الهاتف'),40),field('email',t('Email','البريد الإلكتروني'),254,isRequired:false),field('notes',t('Notes','الملاحظات'),400,isRequired:false,multiline:true)],
    if(action=='status')DropdownButtonFormField<String>(initialValue:status,items:[for(final s in allowedStatuses(widget.application,widget.role))DropdownMenuItem(value:s,child:Text(widget.statusLabel(s)))],onChanged:busy||sent!=null?null:(v)=>setState(()=>status=v!),decoration:InputDecoration(labelText:t('Status','الحالة'))),
    if(action=='interview')field('interview',t('Interview — Beirut local time','المقابلة — توقيت بيروت'),16,dateField:true),
    if(action=='train')field('training_start',t('Training start — Beirut date','بدء التدريب — تاريخ بيروت'),10,dateField:true),
    if(action=='evaluate')...[field('rating',t('Rating (0–100)','العلامة (0–100)'),3),field('evaluation',t('Evaluation','التقييم'),400,isRequired:false,multiline:true)],
    if(['archive','restore'].contains(action))Text(t('Confirm this change to the application.','تأكيد تغيير حالة أرشفة هذا الطلب.')),
    if(error.isNotEmpty)Padding(padding:const EdgeInsets.only(top:10),child:Text(error,style:TextStyle(color:Theme.of(context).colorScheme.error))),
    if(busy)const LinearProgressIndicator(),
  ])))),actions:[TextButton(onPressed:busy?null:()=>Navigator.of(context).pop(false),child:Text(t('Close','إغلاق'))),FilledButton(onPressed:busy||definitive?null:submit,child:Text(sent!=null?t('Retry same request','إعادة نفس الطلب'):t('Save','حفظ')))]));
}

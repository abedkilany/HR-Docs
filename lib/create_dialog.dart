import 'package:flutter/material.dart';
import 'api.dart';

class CreateApplicationDialog extends StatefulWidget {
  const CreateApplicationDialog({super.key,required this.api,required this.jobs,required this.ar});
  final HrApi api;final List<Json> jobs;final bool ar;
  @override State<CreateApplicationDialog> createState()=>_CreateApplicationDialogState();
}
class _CreateApplicationDialogState extends State<CreateApplicationDialog>{
  final form=GlobalKey<FormState>();
  final name=TextEditingController(),phone=TextEditingController(),email=TextEditingController();
  final key=newRequestKey();
  String? job;String error='';bool busy=false,attempted=false;
  String t(String en,String ar)=>widget.ar?ar:en;
  @override void dispose(){name.dispose();phone.dispose();email.dispose();super.dispose();}
  Future<void> submit() async {
    if(!form.currentState!.validate()||job==null)return;
    setState((){busy=true;attempted=true;error='';});
    try {
      await widget.api.createApplication({'job_id':job!,'full_name':name.text.trim(),'phone':phone.text.trim(),'email':email.text.trim()},key);
      if(mounted)Navigator.pop(context,true);
    } catch(e){if(mounted)setState(()=>error=e is ApiError?e.code:'UNCONFIRMED_WRITE');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:!busy,child:AlertDialog(
    title:Text(t('New application','طلب توظيف جديد')),
    content:SizedBox(width:440,child:SingleChildScrollView(child:Form(key:form,child:Column(mainAxisSize:MainAxisSize.min,children:[
      DropdownButtonFormField<String>(initialValue:job,isExpanded:true,decoration:InputDecoration(labelText:t('Job','الوظيفة')),items:[for(final j in widget.jobs)DropdownMenuItem(value:j['id'] as String,child:Text('${widget.ar?j['title_ar']:j['title_en']}',overflow:TextOverflow.ellipsis))],onChanged:attempted?null:(v)=>setState(()=>job=v),validator:(v)=>v==null?t('Select a job','اختر الوظيفة'):null),
      TextFormField(controller:name,readOnly:attempted,maxLength:160,decoration:InputDecoration(labelText:t('Full name','الاسم الكامل')),validator:(v)=>v==null||v.trim().isEmpty?t('Required','مطلوب'):null),
      TextFormField(controller:phone,readOnly:attempted,maxLength:40,keyboardType:TextInputType.phone,decoration:InputDecoration(labelText:t('Phone','الهاتف')),validator:(v)=>v==null||!RegExp(r'^[+0-9 ()-]+$').hasMatch(v.trim())||v.replaceAll(RegExp(r'\D'),'').length<3?t('Invalid phone','رقم غير صالح'):null),
      TextFormField(controller:email,readOnly:attempted,maxLength:254,keyboardType:TextInputType.emailAddress,decoration:InputDecoration(labelText:t('Email (optional)','البريد الإلكتروني (اختياري)')),validator:(v)=>v!=null&&v.trim().isNotEmpty&&!RegExp(r'^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$').hasMatch(v.trim())?t('Invalid email','بريد غير صالح'):null),
      if(busy)const LinearProgressIndicator(),if(error.isNotEmpty)Text('$error — ${t('Retry with the same request or close and check the list before creating again.','أعد المحاولة بنفس الطلب أو أغلق وتحقق من القائمة قبل إنشاء طلب آخر.')}')
    ])))),
    actions:[TextButton(onPressed:busy?null:()=>Navigator.pop(context,false),child:Text(t('Close','إغلاق'))),FilledButton(onPressed:busy?null:submit,child:Text(attempted?t('Retry','إعادة المحاولة'):t('Create','إنشاء')))]));
}

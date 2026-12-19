import 'package:flutter/material.dart';
import 'api.dart';

// Preview state is local only: no API, persistence or real submissions.
List<Json> visiblePreviewQuestions(List<Json> questions, Map<String,Object?> answers) {
  final visible=<Json>[], prior=<String,Object?>{};
  for(final q in questions){
    final c=q['condition'];
    if(c is Json){
      final v=prior[c['source_id']], target=c['value'];
      bool show=false;
      if(v!=null&&v!=''){
        if(target is num){
          final n=num.tryParse(v.toString());
          if(n!=null&&n.isFinite){show=switch(c['op']){'eq'=>n==target,'gt'=>n>target,'lt'=>n<target,_=>false};}
        }else{show=c['op']=='eq'&&v==target;}
      }
      if(!show)continue;
    }
    visible.add(q);prior[q['id'] as String]=answers[q['id']];
  }
  return visible;
}
class FormPreview extends StatefulWidget {
  const FormPreview({super.key,required this.schema,required this.ar});
  final Json schema;final bool ar;
  @override State<FormPreview> createState()=>_FormPreviewState();
}
class _FormPreviewState extends State<FormPreview>{
  late bool ar=widget.ar;
  final answers=<String,Object?>{};
  final controllers=<String,TextEditingController>{};
  bool checked=false;
  String t(String en,String arabic)=>ar?arabic:en;
  String label(Json q)=>'${q[ar?'label_ar':'label_en']??''}';
  List<Json> get questions=>(widget.schema['questions'] as List? ?? []).cast<Json>();
  void change(String id,Object? value){setState((){answers[id]=value;checked=false;});}
  @override void dispose(){for(final c in controllers.values){c.dispose();}super.dispose();}
  String? problem(Json q){
    final value=answers[q['id']];
    if(value==null||value is String&&value.trim().isEmpty||value is List&&value.isEmpty){return q['required']==true?t('Required','إلزامي'):null;}
    if(q['type']=='number'){final n=num.tryParse(value.toString().trim());if(!RegExp(r'^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?$',caseSensitive:false).hasMatch(value.toString().trim())||n==null||!n.isFinite)return t('Enter a valid number','أدخل رقماً صالحاً');}
    return null;
  }
  Widget field(Json q){
    final id=q['id'] as String,type=q['type'],opts=(q['options'] as List? ?? []).cast<Json>();
    final value=answers[id];
    if(type=='select')return DropdownButton<String>(isExpanded:true,value:value is String&&opts.any((o)=>o['label_en']==value)?value:null,hint:Text(t('Select','اختر')),items:[DropdownMenuItem(value:'',child:Text(t('No selection','بدون اختيار'))),for(final o in opts)DropdownMenuItem(value:o['label_en'] as String,child:Text(label(o),overflow:TextOverflow.ellipsis))],onChanged:(v)=>change(id,v));
    if(type=='radio')return Column(children:[for(final o in opts)ListTile(contentPadding:EdgeInsets.zero,leading:Icon(value==o['label_en']?Icons.radio_button_checked:Icons.radio_button_off),title:Text(label(o)),onTap:()=>change(id,o['label_en']))]);
    if(type=='checkbox'){final chosen=value is List?value.cast<String>():<String>[];return Column(children:[for(final o in opts)CheckboxListTile(contentPadding:EdgeInsets.zero,title:Text(label(o)),value:chosen.contains(o['label_en']),onChanged:(v){final option=o['label_en'] as String;change(id,v==true?[...chosen,option]:chosen.where((x)=>x!=option).toList());})]);}
    if(type=='date')return Wrap(spacing:8,children:[OutlinedButton.icon(icon:const Icon(Icons.calendar_today),label:Text(value?.toString()??t('Choose date','اختر التاريخ')),onPressed:()async{final date=await showDatePicker(context:context,firstDate:DateTime(1900),lastDate:DateTime(2100),initialDate:DateTime.tryParse(value?.toString()??'')??DateTime.now());if(date!=null&&mounted)change(id,date.toIso8601String().substring(0,10));}),if(value!=null)TextButton(onPressed:()=>change(id,null),child:Text(t('Clear','مسح')))]);
    return TextField(controller:controllers.putIfAbsent(id,()=>TextEditingController(text:value?.toString()??'')),keyboardType:type=='number'?const TextInputType.numberWithOptions(decimal:true,signed:true):type=='textarea'?TextInputType.multiline:TextInputType.text,maxLength:type=='textarea'?2400:500,maxLines:type=='textarea'?3:1,onChanged:(v)=>change(id,v));
  }
  @override Widget build(BuildContext context){
    final visible=visiblePreviewQuestions(questions,answers);
    final valid=visible.every((q)=>problem(q)==null);
    final content=<Widget>[];String? last;
    for(final q in visible){
      final section=q['section'];final title=section is Json?'${section[ar?'ar':'en']??''}':'';
      if(title!=last&&title.isNotEmpty)content.add(Padding(padding:const EdgeInsets.only(top:16,bottom:8),child:Text(title,style:Theme.of(context).textTheme.titleLarge)));
      last=title;
      content.add(Padding(key:ValueKey(q['id']),padding:const EdgeInsets.symmetric(vertical:8),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[Text('${label(q)}${q['required']==true?' *':''}'),field(q),if(checked&&problem(q)!=null)Text(problem(q)!,style:TextStyle(color:Theme.of(context).colorScheme.error))])));
    }
    return Directionality(textDirection:ar?TextDirection.rtl:TextDirection.ltr,child:AlertDialog(title:Text('${widget.schema[ar?'title_ar':'title_en']??''}'),content:SizedBox(width:550,child:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[Text(t('Preview only — no data is saved or submitted.','معاينة فقط — لا يتم حفظ أو إرسال البيانات.')),Align(alignment:AlignmentDirectional.centerEnd,child:TextButton(onPressed:()=>setState(()=>ar=!ar),child:Text(ar?'English':'العربية'))),Text('${widget.schema[ar?'description_ar':'description_en']??''}'),...content,if(checked)Text(valid?t('Visible answers are valid. Nothing was sent.','الإجابات الظاهرة صالحة. لم يُرسل شيء.'):t('Complete the highlighted fields.','أكمل الحقول المحددة.'))]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:Text(t('Close','إغلاق'))),FilledButton(onPressed:()=>setState(()=>checked=true),child:Text(t('Check answers','تحقق من الإجابات')))]));
  }
}

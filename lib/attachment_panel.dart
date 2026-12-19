import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:file_selector/file_selector.dart';
import 'api.dart';
import 'save_file.dart';

class AttachmentPanel extends StatefulWidget {
  const AttachmentPanel({super.key,required this.api,required this.id,required this.ar,required this.canWrite});
  final HrApi api;final String id;final bool ar;final bool canWrite;
  @override State<AttachmentPanel> createState()=>_AttachmentPanelState();
}
class _AttachmentPanelState extends State<AttachmentPanel>{
  late Future<List<Json>> files=widget.api.attachments(widget.id);
  String t(String en,String ar)=>widget.ar?ar:en;
  bool busy=false;
  void refresh()=>setState(()=>files=widget.api.attachments(widget.id));
  Future<void> upload({String? replace}) async {
    setState(()=>busy=true);
    try {
      final file=await openFile(acceptedTypeGroups:const [XTypeGroup(label:'PDF / JPEG / PNG',extensions:['pdf','jpg','jpeg','png'],mimeTypes:['application/pdf','image/jpeg','image/png'])]);
      if(file==null||!mounted)return;
      final size=await file.length();
      if(size<1||size>10*1024*1024)throw const ApiError('INVALID_ATTACHMENT');
      final bytes=await file.readAsBytes();
      if(!mounted)return;
      await showDialog<void>(context:context,barrierDismissible:false,builder:(_)=>UploadDialog(api:widget.api,id:widget.id,filename:file.name,bytes:bytes,replace:replace,ar:widget.ar));
    } catch (_) {
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t('Select a valid PDF, JPEG or PNG up to 10 MiB','اختر ملف PDF أو JPEG أو PNG بحجم لا يتجاوز 10 ميغابايت'))));
    } finally {if(mounted){setState(()=>busy=false);refresh();}}
  }
  Future<void> remove(Json f) async {
    setState(()=>busy=true);
    try {
      final confirm=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text(t('Remove attachment?','إزالة المرفق؟')),content:Text(t('The file will be retired, not permanently deleted from storage.','سيُزال المرفق من الطلب دون حذف الملف نهائياً من التخزين.')),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:Text(t('Cancel','إلغاء'))),FilledButton(onPressed:()=>Navigator.pop(c,true),child:Text(t('Remove','إزالة')))]));
      if(confirm!=true||!mounted)return;
      await widget.api.removeAttachment(widget.id,f['id'] as String);
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t('Attachment removed','تمت إزالة المرفق'))));
    } catch (_) {
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t('Removal not confirmed. Refresh before retrying.','لم تتأكد الإزالة. حدّث القائمة قبل إعادة المحاولة.'))));
    } finally {if(mounted){setState(()=>busy=false);refresh();}}
  }
  @override Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Wrap(spacing:8,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[Text(t('Private attachments','المرفقات الخاصة'),style:Theme.of(context).textTheme.titleLarge),if(widget.canWrite)OutlinedButton.icon(onPressed:busy?null:()=>upload(),icon:const Icon(Icons.upload_file),label:Text(t('Add file','إضافة ملف'))),IconButton(tooltip:t('Refresh','تحديث'),onPressed:busy?null:refresh,icon:const Icon(Icons.refresh))]),
    if(busy)const LinearProgressIndicator(),
    FutureBuilder<List<Json>>(future:files,builder:(context,snapshot){
      if(snapshot.connectionState!=ConnectionState.done)return const Center(child:LinearProgressIndicator());
      if(snapshot.hasError)return Text(t('Attachments unavailable. Retry.','تعذر تحميل المرفقات. أعد المحاولة.'));
      final rows=snapshot.data??[];
      if(rows.isEmpty)return Text(t('No attachments','لا توجد مرفقات'));
      return Column(children:[for(final f in rows)ListTile(leading:Icon(f['mime_type']=='application/pdf'?Icons.picture_as_pdf_outlined:Icons.image_outlined),title:Text('${f['filename']}'),subtitle:Text(f['kind']=='portal'?t('Original applicant CV — read only','السيرة الذاتية الأصلية — للقراءة فقط'):t('Staff attachment','مرفق الموظف')),trailing:widget.canWrite&&f['kind']=='staff'?PopupMenuButton<String>(enabled:!busy,onSelected:(action){if(action=='replace'){upload(replace:f['id'] as String);}else if(action=='remove'){remove(f);}},itemBuilder:(_)=>[PopupMenuItem(value:'replace',child:Text(t('Replace','استبدال'))),PopupMenuItem(value:'remove',child:Text(t('Remove','إزالة')))]):const Icon(Icons.visibility_outlined),onTap:busy?null:()=>showDialog<void>(context:context,builder:(_)=>AttachmentViewer(api:widget.api,id:widget.id,file:f,ar:widget.ar)))]);
    })
  ]);
}
class UploadDialog extends StatefulWidget {
  const UploadDialog({super.key,required this.api,required this.id,required this.filename,required this.bytes,required this.ar,this.replace});
  final HrApi api;final String id,filename;final Uint8List bytes;final String? replace;final bool ar;
  @override State<UploadDialog> createState()=>_UploadDialogState();
}
class _UploadDialogState extends State<UploadDialog>{
  final key=newRequestKey();bool busy=false;String error='';
  String t(String en,String ar)=>widget.ar?ar:en;
  Future<void> submit() async {
    setState((){busy=true;error='';});
    try {
      await widget.api.uploadAttachment(widget.id,key,widget.filename,widget.bytes,replace:widget.replace);
      if(mounted)Navigator.pop(context);
    } catch(e){if(mounted)setState(()=>error=e is ApiError?e.code:'UNCONFIRMED_WRITE');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:!busy,child:AlertDialog(title:Text(widget.replace==null?t('Add attachment','إضافة مرفق'):t('Replace attachment','استبدال المرفق')),content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(widget.filename),if(widget.replace!=null)Text(t('The old file remains until the replacement is verified.','يبقى الملف القديم حتى التحقق من البديل.')),if(busy)const LinearProgressIndicator(),if(error.isNotEmpty)Text('$error — ${t('Retry here using the same file and request key.','أعد المحاولة هنا باستخدام الملف ومفتاح الطلب نفسيهما.')}')]),actions:[TextButton(onPressed:busy?null:()=>Navigator.pop(context),child:Text(t('Close','إغلاق'))),FilledButton(onPressed:busy?null:submit,child:Text(error.isEmpty?t('Upload','رفع'):t('Retry','إعادة المحاولة')))]));
}
class AttachmentViewer extends StatefulWidget{
  const AttachmentViewer({super.key,required this.api,required this.id,required this.file,required this.ar,this.portalReceipt=false});
  final HrApi api;final String id;final Json file;final bool ar,portalReceipt;
  @override State<AttachmentViewer> createState()=>_AttachmentViewerState();
}
class _AttachmentViewerState extends State<AttachmentViewer>{
  late final Future<Uint8List> data=widget.portalReceipt?widget.api.portalCv(widget.id,widget.file):widget.api.attachment(widget.id,widget.file);
  bool saving=false;
  String t(String en,String ar)=>widget.ar?ar:en;
  Future<void> download(Uint8List bytes) async {
    setState(()=>saving=true);
    try{await saveBytes('${widget.file['filename']}',bytes,mimeType:'${widget.file['mime_type']}');}catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t('Download failed','تعذر التحميل'))));}finally{if(mounted)setState(()=>saving=false);}
  }
  @override Widget build(BuildContext context)=>Dialog(child:SizedBox(width:960,height:740,child:FutureBuilder<Uint8List>(future:data,builder:(context,s){
    final bytes=s.data;
    return Column(children:[Padding(padding:const EdgeInsets.all(12),child:Row(children:[Expanded(child:Text('${widget.file['filename']}',overflow:TextOverflow.ellipsis)),if(bytes!=null)IconButton(tooltip:t('Download','تحميل'),onPressed:saving?null:()=>download(bytes),icon:const Icon(Icons.download)),IconButton(onPressed:()=>Navigator.pop(context),icon:const Icon(Icons.close))])),const Divider(height:1),Expanded(child:s.hasError?Center(child:Text(t('Private file unavailable','الملف الخاص غير متاح'))):bytes==null?const Center(child:CircularProgressIndicator()):widget.file['mime_type']=='application/pdf'?PdfViewer.data(bytes,sourceName:'${widget.file['id']}'):InteractiveViewer(child:Center(child:Image.memory(bytes,errorBuilder:(_,__,___)=>Text(t('Invalid image','صورة غير صالحة'))))))]);
  })));
}

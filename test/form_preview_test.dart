import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ali_baba_hr_platform/api.dart';
import 'package:ali_baba_hr_platform/form_preview.dart';

void main(){
  final questions=<Json>[
    {'id':'experience','type':'number','label_en':'Experience','label_ar':'الخبرة','required':true},
    {'id':'choice','type':'select','label_en':'Department','label_ar':'القسم','condition':{'source_id':'experience','op':'gt','value':2},'options':[{'label_en':'Sales','label_ar':'المبيعات'}]},
    {'id':'detail','type':'text','label_en':'Details','label_ar':'التفاصيل','condition':{'source_id':'choice','op':'eq','value':'Sales'},'required':true},
  ];
  test('Conditional visibility follows earlier visible answers only',(){
    List<String> ids(Map<String,Object?> answers)=>visiblePreviewQuestions(questions,answers).map((q)=>q['id'] as String).toList();
    expect(ids({'experience':'2','choice':'Sales'}),['experience']);
    expect(ids({'experience':'3','choice':'Sales'}),['experience','choice','detail']);
    expect(ids({'experience':'NaN','choice':'Sales'}),['experience']);
    expect(ids({'experience':'3','choice':'Other'}),['experience','choice']);
  });
  testWidgets('Interactive preview validates visible answers and switches language', (tester) async {
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:FormPreview(schema:{'title_en':'Example','title_ar':'مثال','questions':questions},ar:false))));
    expect(find.text('Department'),findsNothing);
    await tester.tap(find.text('Check answers'));await tester.pump();
    expect(find.text('Required'),findsOneWidget);
    await tester.enterText(find.byType(TextField).first,'3');await tester.pump();
    expect(find.text('Department'),findsOneWidget);
    await tester.tap(find.text('العربية'));await tester.pump();
    expect(find.text('القسم'),findsOneWidget);
  });
}

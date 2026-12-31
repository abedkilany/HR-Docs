// ignore_for_file: invalid_use_of_protected_member
part of 'form_builder_page.dart';

extension _FormBuilderSections on _FormBuilderPageState {
  void addSection() {
    final section = <String, dynamic>{
      'id': uuid(),
      'title_en': 'New section',
      'title_ar': 'قسم جديد',
      'description_en': '',
      'description_ar': '',
    };
    setState(() {
      sections.add(section);
      draft['sections'] = sections;
    });
    changed();
  }

  Future<void> renameSection(int index) async {
    final section = sections[index];
    final en = TextEditingController(text: s(section['title_en']));
    final arTitle = TextEditingController(text: s(section['title_ar']));
    final names = await showDialog<Record>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('Rename section', 'إعادة تسمية القسم')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: en,
              decoration: InputDecoration(
                labelText: t('English title', 'العنوان بالإنجليزية'),
              ),
            ),
            TextField(
              controller: arTitle,
              decoration: InputDecoration(
                labelText: t('Arabic title', 'العنوان بالعربية'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, {
              'en': en.text.trim(),
              'ar': arTitle.text.trim(),
            }),
            child: Text(t('Save', 'حفظ')),
          ),
        ],
      ),
    );
    if (names == null) return;
    setState(() {
      section['title_en'] = s(names['en']);
      section['title_ar'] = s(names['ar']);
    });
    changed();
  }

  void duplicateSection(int index) {
    final source = sections[index];
    final newSectionId = uuid();
    final originals = questions
        .where(
          (q) =>
              q['section_id'] == source['id'] ||
              (index == 0 && q['section_id'] == null),
        )
        .toList();
    final questionIds = {for (final q in originals) q['id']: uuid()};
    final optionIds = <String, String>{};
    for (final q in originals) {
      for (final option in (q['options'] as List?) ?? const []) {
        optionIds[s(option['id'])] = uuid();
      }
    }
    final duplicate = copyRecord(source)..['id'] = newSectionId;
    duplicate['title_en'] = '${s(source['title_en'])} (Copy)';
    duplicate['title_ar'] = '${s(source['title_ar'])} (نسخة)';
    duplicate['transitions'] = [
      for (final route in (source['transitions'] as List?) ?? const [])
        {
          ...Map<String, dynamic>.from(route as Map),
          'question_id':
              questionIds[route['question_id']] ?? route['question_id'],
          'equals': optionIds[s(route['equals'])] ?? route['equals'],
        },
    ];
    final clonedQuestions = originals.map((question) {
      final copy = copyRecord(question);
      copy['id'] = questionIds[question['id']];
      copy['section_id'] = newSectionId;
      if (copy['field_key'] != null && copy['field_key'] != 'custom')
        copy['field_key'] = 'custom';
      copy['options'] = [
        for (final option in (question['options'] as List?) ?? const [])
          {
            ...Map<String, dynamic>.from(option as Map),
            'id': optionIds[s(option['id'])],
          },
      ];
      if (copy['condition'] is Map) {
        final rule = Map<String, dynamic>.from(copy['condition'] as Map);
        rule['question_id'] =
            questionIds[rule['question_id']] ?? rule['question_id'];
        rule['equals'] = optionIds[s(rule['equals'])] ?? rule['equals'];
        copy['condition'] = rule;
      }
      if (copy['conditions'] is List) {
        copy['conditions'] = (copy['conditions'] as List).map((raw) {
          final rule = Map<String, dynamic>.from(raw as Map);
          rule['question_id'] =
              questionIds[rule['question_id']] ?? rule['question_id'];
          rule['equals'] = optionIds[s(rule['equals'])] ?? rule['equals'];
          return rule;
        }).toList();
      }
      return copy;
    }).toList();
    setState(() {
      sections.insert(index + 1, duplicate);
      if (clonedQuestions.isNotEmpty) {
        final lastOriginal = questions.lastIndexWhere(
          (q) =>
              q['section_id'] == source['id'] ||
              (index == 0 && q['section_id'] == null),
        );
        questions.insertAll(lastOriginal + 1, clonedQuestions);
      }
      draft['sections'] = sections;
      draft['questions'] = questions;
    });
    changed();
  }

  void removeSection(int index) {
    final id = sections[index]['id'];
    setState(() {
      sections.removeAt(index);
      for (final section in sections) {
        ((section['transitions'] as List?) ?? <Record>[]).removeWhere(
          (rule) => rule['target_section_id'] == id,
        );
      }
      for (final q in questions)
        if (q['section_id'] == id) q.remove('section_id');
      draft['sections'] = sections;
    });
    changed();
  }
}

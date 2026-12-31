// ignore_for_file: invalid_use_of_protected_member
part of 'form_builder_page.dart';

extension _FormBuilderQuestionData on _FormBuilderPageState {
  Record newQuestion() => {
    'id': uuid(),
    'type': 'text',
    'label_en': '',
    'label_ar': '',
    'description': '',
    'required': true,
    'field_key': 'custom',
    if (selectedSection != '__all__' &&
        selectedSection != '__shared__' &&
        sections.any((section) => s(section['id']) == selectedSection))
      'section_id': selectedSection,
    if (selectedSection == '__shared__' &&
        sections.any((section) => section['kind'] == 'shared'))
      'section_id': s(
        sections.firstWhere((section) => section['kind'] == 'shared')['id'],
      ),
    if (selectedJobOptionId != null && jobSelector != null) ...{
      'conditions': [
        {'question_id': jobSelector!['id'], 'equals': selectedJobOptionId},
      ],
      'condition_operator': 'all',
    },
  };

  void addQuestion() {
    setState(() {
      final question = newQuestion();
      questions.add(question);
      selected = questions.length - 1;
      if (MediaQuery.sizeOf(context).width < 760) mobileQuestionList = false;
    });
    changed();
  }

  void addMappedQuestion(String key) {
    if (key != 'custom' && questions.any((item) => item['field_key'] == key)) {
      setState(
        () => error = t(
          'This mapped field is already in the form.',
          'هذا الحقل موجود بالفعل في النموذج.',
        ),
      );
      return;
    }
    setState(() {
      questions.add(newQuestion());
      selected = questions.length - 1;
      if (MediaQuery.sizeOf(context).width < 760) mobileQuestionList = false;
    });
    applyFieldLibrary(current!, key);
  }

  void duplicateQuestion(int index) {
    final copy = copyRecord(questions[index]);
    copy['id'] = uuid();
    if (s(copy['field_key']).isNotEmpty && copy['field_key'] != 'custom') {
      copy['field_key'] = 'custom';
    }
    copy['options'] = ((copy['options'] as List?) ?? const []).map((o) {
      final item = Map<String, dynamic>.from(o as Map);
      item['id'] = uuid();
      return item;
    }).toList();
    setState(() {
      questions.insert(index + 1, copy);
      selected = index + 1;
    });
    changed();
  }

  void removeQuestion(int index) {
    final removed = questions[index];
    setState(() {
      questions.removeAt(index);
      for (final section in sections) {
        ((section['transitions'] as List?) ?? <Record>[]).removeWhere(
          (rule) => rule['question_id'] == removed['id'],
        );
      }
      selected = questions.isEmpty
          ? -1
          : (index >= questions.length ? questions.length - 1 : index);
      for (final item in questions) {
        if (item['condition'] is Map &&
            item['condition']['question_id'] == removed['id'])
          item.remove('condition');
        ((item['conditions'] as List?) ?? <Record>[]).removeWhere(
          (rule) => rule['question_id'] == removed['id'],
        );
      }
    });
    changed();
  }

  void setField(Record target, String key, dynamic value) {
    target[key] = value;
    changed();
  }

  void applyFieldLibrary(Record q, String key) {
    const labels = <String, List<String>>{
      'full_name': ['Full name', 'الاسم الكامل'],
      'arabic_name': ['Name in Arabic', 'الاسم بالعربية'],
      'birth_date': ['Date of birth', 'تاريخ الميلاد'],
      'position': ['Position requested', 'الوظيفة المطلوبة'],
      'education': ['Education level', 'المستوى التعليمي'],
      'department': ['Department', 'القسم'],
      'phone': ['Phone number', 'رقم الهاتف'],
      'email': ['Email address', 'البريد الإلكتروني'],
      'residence': ['Residence', 'مكان السكن'],
      'experience': ['Relevant experience', 'الخبرة'],
      'employment_status': ['Employment status', 'الوضع الوظيفي'],
      'expected_salary': ['Expected salary', 'الراتب المتوقع'],
      'cv': ['Resume / CV', 'السيرة الذاتية'],
      'documents': ['Supporting documents', 'المستندات الداعمة'],
    };
    const types = <String, String>{
      'full_name': 'text',
      'arabic_name': 'text',
      'birth_date': 'date',
      'position': 'text',
      'education': 'select',
      'department': 'select',
      'phone': 'phone',
      'email': 'email',
      'residence': 'text',
      'experience': 'long_text',
      'employment_status': 'select',
      'expected_salary': 'number',
      'cv': 'attachment',
      'documents': 'attachments',
    };
    q['field_key'] = key;
    if (key != 'custom') {
      final text = labels[key]!;
      if (s(q['label_en']).trim().isEmpty) q['label_en'] = text[0];
      if (s(q['label_ar']).trim().isEmpty) q['label_ar'] = text[1];
      final type = types[key]!;
      if (q['type'] != type) {
        q['type'] = type;
        if (!['choice', 'multi_choice', 'select', 'yes_no'].contains(type))
          removeInvalidConditions(s(q['id']));
      }
      if (key == 'department') {
        q['options'] = [
          for (final entry in departments.entries)
            {'id': uuid(), 'en': entry.value[0], 'ar': entry.value[1]},
        ];
        removeInvalidConditions(
          s(q['id']),
          validOptions: (q['options'] as List)
              .map((item) => s(item['id']))
              .toSet(),
        );
      } else if (key == 'employment_status') {
        q['options'] = [
          {'id': uuid(), 'en': 'Employed', 'ar': 'يعمل حاليا'},
          {'id': uuid(), 'en': 'Unemployed', 'ar': 'لا يعمل حاليا'},
          {'id': uuid(), 'en': 'Student', 'ar': 'طالب'},
        ];
        removeInvalidConditions(
          s(q['id']),
          validOptions: (q['options'] as List)
              .map((item) => s(item['id']))
              .toSet(),
        );
      } else if (type == 'select' && q['options'] == null)
        q['options'] = <Record>[];
      else if (type != 'select')
        q.remove('options');
    }
    changed();
  }

  void removeInvalidConditions(String sourceId, {Set<String>? validOptions}) {
    for (final section in sections) {
      ((section['transitions'] as List?) ?? <Record>[]).removeWhere(
        (rule) =>
            rule['question_id'] == sourceId &&
            (validOptions == null || !validOptions.contains(s(rule['equals']))),
      );
    }
    for (final child in questions) {
      final condition = child['condition'];
      if (condition is Map &&
          condition['question_id'] == sourceId &&
          (validOptions == null ||
              !validOptions.contains(s(condition['equals']))))
        child.remove('condition');
      final rules = (child['conditions'] as List?) ?? <Record>[];
      rules.removeWhere(
        (rule) =>
            rule['question_id'] == sourceId &&
            (validOptions == null || !validOptions.contains(s(rule['equals']))),
      );
    }
  }
}

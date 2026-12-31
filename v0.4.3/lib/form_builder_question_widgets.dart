// ignore_for_file: invalid_use_of_protected_member
part of 'form_builder_page.dart';

extension _FormBuilderQuestionWidgets on _FormBuilderPageState {
  Widget field(
    String label,
    TextEditingController controller, {
    int lines = 1,
    ValueChanged<String>? onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      maxLines: lines,
      decoration: InputDecoration(labelText: label),
      onChanged: (_) {
        onChanged?.call(controller.text);
        changed();
      },
    ),
  );

  Widget imagePreview(String value, {double height = 150}) {
    final url = value.trim();
    if (url.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.network(
          url,
          height: height,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      ),
    );
  }

  Future<void> uploadImage(Record target, String key) async {
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Images',
            extensions: ['png', 'jpg', 'jpeg', 'webp'],
          ),
        ],
      );
      if (file == null) return;
      setState(() {
        uploadingImage = true;
        error = '';
      });
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
        throw StateError(
          t(
            'Choose an image up to 5 MiB.',
            'اختر صورة بحجم لا يتجاوز 5 ميغابايت.',
          ),
        );
      }
      final name = file.name.toLowerCase();
      final mime = name.endsWith('.png')
          ? 'image/png'
          : name.endsWith('.webp')
          ? 'image/webp'
          : 'image/jpeg';
      final result = await widget.api.post('staff/assets', {
        'file': {
          'id': uuid(),
          'name': file.name,
          'mime': mime,
          'data': base64Encode(bytes),
        },
      });
      final asset = result['asset'] as Map;
      imageInputErrors.remove('$key-${target['id']}');
      final url = widget.api.uri('public/assets/${s(asset['id'])}').toString();
      target[key] = url;
      final controller = imageControllers['$key-${target['id']}'];
      if (controller != null) {
        controller.value = TextEditingValue(
          text: url,
          selection: TextSelection.collapsed(offset: url.length),
        );
      }
      changed();
    } catch (e) {
      if (mounted) setState(() => error = s(e));
    } finally {
      if (mounted) setState(() => uploadingImage = false);
    }
  }

  Widget imageUrlField(Record target, String key, String label) {
    final fieldKey = '$key-${target['id']}';
    final imageError =
        imageInputErrors[fieldKey] ??
        (validImageUrl(s(target[key]).trim())
            ? null
            : t(
                'Use a complete HTTPS image URL or upload a file.',
                'استخدم رابط صورة HTTPS كاملاً أو ارفع صورة من الجهاز.',
              ));
    final controller = imageControllers.putIfAbsent(
      fieldKey,
      () => TextEditingController(text: s(target[key])),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            key: ValueKey('image-$fieldKey'),
            controller: controller,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: label,
              helperText: imageError ?? ' ',
              helperStyle: TextStyle(
                color: imageError == null
                    ? Theme.of(context).colorScheme.onSurfaceVariant
                    : Theme.of(context).colorScheme.error,
              ),
            ),
            onChanged: (value) {
              final candidate = value.trim();
              if (!validImageUrl(candidate)) {
                setState(
                  () => imageInputErrors[fieldKey] = t(
                    'Use a complete HTTPS image URL or upload a file.',
                    'استخدم رابط صورة HTTPS كاملاً أو ارفع صورة من الجهاز.',
                  ),
                );
                return;
              }
              imageInputErrors.remove(fieldKey);
              if (candidate.isEmpty) {
                target.remove(key);
                changed();
              } else {
                setField(target, key, candidate);
              }
            },
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: uploadingImage ? null : () => uploadImage(target, key),
              icon: uploadingImage
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.upload_file_outlined),
              label: Text(
                uploadingImage
                    ? t('Uploading image…', 'جارٍ رفع الصورة…')
                    : t('Upload from device', 'رفع من الجهاز'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget optionsEditor(Record q) {
    final options = ((q['options'] as List?) ?? const []).cast<Record>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < options.length; i++)
          Card(
            color: const Color(0xfffafbfc),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                children: [
                  Row(
                    children: [
                      Text(
                        '${t('Option', 'خيار')} ${i + 1}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: t('Remove option', 'حذف الخيار'),
                        onPressed: () {
                          setState(() {
                            options.removeAt(i);
                            removeInvalidConditions(
                              s(q['id']),
                              validOptions: options
                                  .map((item) => s(item['id']))
                                  .toSet(),
                            );
                          });
                          changed();
                        },
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  if (draft['language'] != 'ar')
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextFormField(
                        initialValue: s(options[i]['en']),
                        decoration: InputDecoration(
                          labelText: t(
                            'Option label in English',
                            'عنوان الخيار بالإنجليزية',
                          ),
                        ),
                        onChanged: (v) {
                          options[i]['en'] = v;
                          changed();
                        },
                      ),
                    ),
                  if (draft['language'] != 'en')
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextFormField(
                        initialValue: s(options[i]['ar']),
                        decoration: InputDecoration(
                          labelText: t('Option in Arabic', 'الخيار بالعربية'),
                        ),
                        onChanged: (v) {
                          options[i]['ar'] = v;
                          changed();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        OutlinedButton.icon(
          onPressed: () {
            setState(() => options.add({'id': uuid(), 'en': '', 'ar': ''}));
            q['options'] = options;
            changed();
          },
          icon: const Icon(Icons.add),
          label: Text(t('Add option', 'إضافة خيار')),
        ),
      ],
    );
  }

  Widget questionEditor([Record? editingQuestion]) {
    final q = editingQuestion ?? current;
    if (q == null)
      return Center(
        child: Text(t('Add a question to begin.', 'أضف سؤالاً للبدء.')),
      );
    final questionIndex = indexOfQuestion(q);
    final language = s(draft['language']);
    final conditionCandidates = questions
        .take(questionIndex)
        .where(
          (item) => [
            'choice',
            'multi_choice',
            'select',
            'yes_no',
          ].contains(item['type']),
        )
        .toList();
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  t('Question settings', 'إعدادات السؤال'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: t('Duplicate', 'نسخ'),
                onPressed: () => duplicateQuestion(questionIndex),
                icon: const Icon(Icons.copy_outlined),
              ),
              IconButton(
                tooltip: t('Delete', 'حذف'),
                onPressed: () => removeQuestion(questionIndex),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (language != 'ar')
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextFormField(
                initialValue: s(q['label_en']),
                decoration: InputDecoration(
                  labelText: t(
                    'Question title in English',
                    'عنوان السؤال بالإنجليزية',
                  ),
                ),
                onChanged: (v) => setField(q, 'label_en', v),
              ),
            ),
          if (language != 'en')
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextFormField(
                initialValue: s(q['label_ar']),
                decoration: InputDecoration(
                  labelText: t('Question in Arabic', 'السؤال بالعربية'),
                ),
                onChanged: (v) => setField(q, 'label_ar', v),
              ),
            ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextFormField(
              initialValue: s(q['description']),
              maxLines: 2,
              decoration: InputDecoration(
                labelText: t(
                  'Description or instructions in English',
                  'الوصف أو التعليمات بالإنجليزية',
                ),
              ),
              onChanged: (v) => setField(q, 'description', v),
            ),
          ),
          imageUrlField(q, 'image_url', t('Question image', 'صورة السؤال')),
          if (s(q['image_url']).isNotEmpty)
            imagePreview(s(q['image_url']), height: 120),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: s(q['type']),
            decoration: InputDecoration(
              labelText: t('Answer type', 'نوع الإجابة'),
            ),
            items: [
              for (final entry in <String, String>{
                'text': t('Short text', 'نص قصير'),
                'long_text': t('Long text', 'نص طويل'),
                'number': t('Number', 'رقم'),
                'phone': t('Phone', 'هاتف'),
                'email': t('Email', 'بريد إلكتروني'),
                'date': t('Date', 'تاريخ'),
                'time': t('Time', 'وقت'),
                'choice': t('Single choice', 'اختيار واحد'),
                'multi_choice': t('Multiple choices', 'اختيارات متعددة'),
                'select': t('Dropdown', 'قائمة منسدلة'),
                'yes_no': t('Yes or no', 'نعم أو لا'),
                'rating': t('Rating scale', 'مقياس تقييم'),
                'attachment': t('File or image', 'ملف أو صورة'),
                'attachments': t('Multiple attachments', 'عدة مرفقات'),
              }.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: (type) {
              if (type == null) return;
              setState(() {
                if (![
                  'choice',
                  'multi_choice',
                  'select',
                  'yes_no',
                ].contains(type))
                  removeInvalidConditions(s(q['id']));
                q['type'] = type;
                if (type == 'yes_no')
                  q['options'] = [
                    {'id': uuid(), 'en': 'Yes', 'ar': 'نعم'},
                    {'id': uuid(), 'en': 'No', 'ar': 'لا'},
                  ];
                else if (!['choice', 'multi_choice', 'select'].contains(type))
                  q.remove('options');
                else
                  q.putIfAbsent('options', () => <Record>[]);
              });
              changed();
            },
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(t('Advanced settings', 'إعدادات متقدمة')),
            children: [
              DropdownButtonFormField<String>(
                initialValue: s(q['field_key']).isEmpty
                    ? 'custom'
                    : s(q['field_key']),
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: t('Applicant field', 'حقل المتقدم'),
                ),
                items: [
                  for (final entry in <String, String>{
                    'custom': t('Custom answer', 'إجابة مخصصة'),
                    'full_name': t('Full name', 'الاسم الكامل'),
                    'arabic_name': t('Name in Arabic', 'الاسم بالعربية'),
                    'birth_date': t('Date of birth', 'تاريخ الميلاد'),
                    'position': t('Position requested', 'الوظيفة المطلوبة'),
                    'education': t('Education level', 'المستوى التعليمي'),
                    'department': t('Department', 'القسم'),
                    'phone': t('Phone number', 'رقم الهاتف'),
                    'email': t('Email address', 'البريد الإلكتروني'),
                    'residence': t('Residence', 'مكان السكن'),
                    'experience': t('Experience', 'الخبرة'),
                    'employment_status': t(
                      'Employment status',
                      'الوضع الوظيفي',
                    ),
                    'expected_salary': t('Expected salary', 'الراتب المتوقع'),
                    'cv': t('Resume / CV', 'السيرة الذاتية'),
                    'documents': t('Other documents', 'مستندات أخرى'),
                  }.entries)
                    DropdownMenuItem(
                      value: entry.key,
                      child: Text(entry.value),
                    ),
                ],
                onChanged: (value) {
                  if (value != null)
                    setState(() => applyFieldLibrary(q, value));
                },
              ),
              if (sections.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue:
                      sections.any((item) => item['id'] == q['section_id'])
                      ? s(q['section_id'])
                      : null,
                  decoration: InputDecoration(labelText: t('Section', 'القسم')),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('—')),
                    for (final section in sections)
                      DropdownMenuItem(
                        value: s(section['id']),
                        child: Text(
                          s(
                            section[language == 'ar' ? 'title_ar' : 'title_en'],
                          ),
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null || value.isEmpty)
                      q.remove('section_id');
                    else
                      q['section_id'] = value;
                    changed();
                  },
                ),
            ],
          ),
          if (q['type'] == 'number' || q['type'] == 'rating')
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    initialValue: s(q['min']),
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: t('Minimum', 'الحد الأدنى'),
                    ),
                    onChanged: (v) => setField(q, 'min', int.tryParse(v)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    initialValue: s(q['max']),
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: t('Maximum', 'الحد الأعلى'),
                    ),
                    onChanged: (v) => setField(q, 'max', int.tryParse(v)),
                  ),
                ),
              ],
            ),
          if (['choice', 'multi_choice', 'select'].contains(q['type'])) ...[
            const SizedBox(height: 12),
            Text(
              t('Answer options', 'خيارات الإجابة'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            optionsEditor(q),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(t('Required', 'إلزامي')),
            value: q['required'] == true,
            onChanged: (v) {
              setState(() => q['required'] = v);
              changed();
            },
          ),
          if (conditionCandidates.isNotEmpty)
            DropdownButtonFormField<String>(
              initialValue:
                  conditionCandidates.any(
                    (item) =>
                        item['id'] == (q['condition'] as Map?)?['question_id'],
                  )
                  ? s((q['condition'] as Map?)?['question_id'])
                  : '',
              decoration: InputDecoration(
                labelText: t(
                  'Show when an earlier answer matches',
                  'إظهار عند مطابقة إجابة سابقة',
                ),
              ),
              items: [
                DropdownMenuItem(
                  value: '',
                  child: Text(t('Always show', 'إظهار دائماً')),
                ),
                for (final item in conditionCandidates)
                  DropdownMenuItem(
                    value: s(item['id']),
                    child: Text(
                      s(item[language == 'ar' ? 'label_ar' : 'label_en']),
                    ),
                  ),
              ],
              onChanged: (id) {
                setState(() {
                  if (id == null || id.isEmpty)
                    q.remove('condition');
                  else {
                    final source = conditionCandidates.firstWhere(
                      (item) => item['id'] == id,
                    );
                    final sourceOptions =
                        ((source['options'] as List?) ?? const [])
                            .cast<Record>();
                    q['condition'] = {
                      'question_id': id,
                      'equals': sourceOptions.isEmpty
                          ? ''
                          : sourceOptions.first['id'],
                    };
                  }
                });
                changed();
              },
            ),
          if (q['condition'] is Map)
            DropdownButtonFormField<String>(
              initialValue: s((q['condition'] as Map)['equals']),
              decoration: InputDecoration(
                labelText: t('Matching answer', 'الإجابة المطابقة'),
              ),
              items: [
                for (final option
                    in ((conditionCandidates.firstWhere(
                              (item) =>
                                  item['id'] ==
                                  (q['condition'] as Map)['question_id'],
                            )['options']
                            as List?) ??
                        const []))
                  DropdownMenuItem(
                    value: s(option['id']),
                    child: Text(s(option[language == 'ar' ? 'ar' : 'en'])),
                  ),
              ],
              onChanged: (value) {
                if (value != null) {
                  (q['condition'] as Map)['equals'] = value;
                  changed();
                }
              },
            ),
          if (conditionCandidates.isNotEmpty) ...[
            for (final rule
                in ((q['conditions'] as List?) ?? const []).cast<Record>())
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue:
                          conditionCandidates.any(
                            (item) => item['id'] == rule['question_id'],
                          )
                          ? s(rule['question_id'])
                          : null,
                      decoration: InputDecoration(
                        labelText: t('And / Or question', 'سؤال إضافي'),
                      ),
                      items: [
                        for (final item in conditionCandidates)
                          if (item['id'] != q['condition']?['question_id'])
                            DropdownMenuItem(
                              value: s(item['id']),
                              child: Text(
                                s(
                                  item[language == 'ar'
                                      ? 'label_ar'
                                      : 'label_en'],
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        final source = conditionCandidates.firstWhere(
                          (item) => item['id'] == value,
                        );
                        final options =
                            ((source['options'] as List?) ?? const [])
                                .cast<Record>();
                        setState(
                          () => rule
                            ..['question_id'] = value
                            ..['equals'] = options.first['id'],
                        );
                        changed();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: s(rule['equals']),
                      decoration: InputDecoration(
                        labelText: t('Matches', 'تطابق'),
                      ),
                      items: [
                        for (final item
                            in conditionCandidates.firstWhere(
                                  (item) => item['id'] == rule['question_id'],
                                )['options']
                                as List)
                          DropdownMenuItem(
                            value: s(item['id']),
                            child: Text(
                              s(item[language == 'ar' ? 'ar' : 'en']),
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => rule['equals'] = value);
                          changed();
                        }
                      },
                    ),
                  ),
                  IconButton(
                    tooltip: t('Remove condition', 'حذف الشرط'),
                    onPressed: () {
                      setState(
                        () => ((q['conditions'] as List?) ?? []).remove(rule),
                      );
                      changed();
                    },
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            if (((q['conditions'] as List?) ?? const []).length < 7)
              OutlinedButton.icon(
                onPressed: () {
                  final used = <String>{
                    if (q['condition'] is Map)
                      s((q['condition'] as Map)['question_id']),
                    ...((q['conditions'] as List?) ?? const []).map(
                      (item) => s(item['question_id']),
                    ),
                  };
                  final candidates = conditionCandidates
                      .where((item) => !used.contains(s(item['id'])))
                      .toList();
                  if (candidates.isEmpty) return;
                  final source = candidates.first,
                      options = ((source['options'] as List?) ?? const [])
                          .cast<Record>();
                  if (options.isEmpty) return;
                  setState(() {
                    final rules = ((q['conditions'] as List?) ?? <Record>[]);
                    rules.add({
                      'question_id': source['id'],
                      'equals': options.first['id'],
                    });
                    q['conditions'] = rules;
                    q['condition_operator'] = 'all';
                  });
                  changed();
                },
                icon: const Icon(Icons.add),
                label: Text(t('Add another condition', 'إضافة شرط آخر')),
              ),
            if (((q['conditions'] as List?) ?? const []).isNotEmpty)
              DropdownButtonFormField<String>(
                initialValue: s(q['condition_operator']).isEmpty
                    ? 'all'
                    : s(q['condition_operator']),
                decoration: InputDecoration(
                  labelText: t('Condition group', 'منطق الشروط'),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'all',
                    child: Text(t('All conditions', 'كل الشروط')),
                  ),
                  DropdownMenuItem(
                    value: 'any',
                    child: Text(t('Any condition', 'أي شرط')),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => q['condition_operator'] = value);
                    changed();
                  }
                },
              ),
          ],
        ],
      ),
    );
  }
}

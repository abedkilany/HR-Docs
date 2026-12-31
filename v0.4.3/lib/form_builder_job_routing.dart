// ignore_for_file: invalid_use_of_protected_member
part of 'form_builder_page.dart';

extension _FormBuilderJobRouting on _FormBuilderPageState {
  Record? get jobSelector => questions.cast<Record?>().firstWhere(
    (question) =>
        question != null &&
        ['department', 'position'].contains(s(question['field_key'])) &&
        ['choice', 'select'].contains(s(question['type'])),
    orElse: () => null,
  );

  Future<void> addJob() async {
    final selector = jobSelector;
    if (selector == null) {
      setState(
        () => error = t(
          'Add a single-choice Department or Position question before adding jobs.',
          'أضف سؤال اختيار واحد للقسم أو الوظيفة قبل إضافة الوظائف.',
        ),
      );
      return;
    }
    final names = await showDialog<Record>(
      context: context,
      builder: (dialogContext) {
        final en = TextEditingController();
        final arTitle = TextEditingController();
        return AlertDialog(
          title: Text(t('Add job', 'إضافة وظيفة')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (draft['language'] != 'ar')
                  TextField(
                    controller: en,
                    decoration: InputDecoration(
                      labelText: t(
                        'Job name in English',
                        'اسم الوظيفة بالإنجليزية',
                      ),
                    ),
                  ),
                if (draft['language'] != 'en')
                  TextField(
                    controller: arTitle,
                    decoration: InputDecoration(
                      labelText: t(
                        'Job name in Arabic',
                        'اسم الوظيفة بالعربية',
                      ),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('Cancel', 'إلغاء')),
            ),
            FilledButton(
              onPressed: () {
                final english = en.text.trim(), arabic = arTitle.text.trim();
                if ((draft['language'] != 'ar' && english.isEmpty) ||
                    (draft['language'] != 'en' && arabic.isEmpty))
                  return;
                Navigator.pop(dialogContext, {
                  'en': english.isEmpty ? arabic : english,
                  'ar': arabic.isEmpty ? english : arabic,
                });
              },
              child: Text(t('Add job', 'إضافة وظيفة')),
            ),
          ],
        );
      },
    );
    if (names == null || !mounted) return;
    final english = s(names['en']), arabic = s(names['ar']);
    final options = ((selector['options'] as List?) ?? <Record>[])
        .cast<Record>();
    if (options.any(
      (option) =>
          s(option['en']).toLowerCase() == english.toLowerCase() ||
          s(option['ar']) == arabic,
    )) {
      setState(
        () => error = t(
          'This job already exists in the selector.',
          'هذه الوظيفة موجودة بالفعل في قائمة الاختيار.',
        ),
      );
      return;
    }
    final optionId = uuid();
    var sourceSectionId = s(selector['section_id']);
    if (sections.isEmpty) {
      sourceSectionId = uuid();
      final shared = <String, dynamic>{
        'id': sourceSectionId,
        'kind': 'shared',
        'title_en': 'Shared information',
        'title_ar': 'المعلومات المشتركة',
        'description_en': '',
        'description_ar': '',
      };
      for (final question in questions) {
        if (s(question['section_id']).isEmpty) {
          question['section_id'] = sourceSectionId;
        }
      }
      selector['section_id'] = sourceSectionId;
      sections.add(shared);
      draft['sections'] = sections;
    }
    final sourceIndex =
        sourceSectionId.isEmpty && selector['section_id'] == null
        ? 0
        : sections.indexWhere((section) => s(section['id']) == sourceSectionId);
    if (sourceIndex < 0) {
      setState(
        () => error = t(
          'The job selector is not attached to a section. Add its section in advanced settings first.',
          'سؤال اختيار الوظيفة غير مرتبط بقسم. أضف قسمه من الإعدادات المتقدمة أولاً.',
        ),
      );
      return;
    }
    final source = sections[sourceIndex];
    if (sourceSectionId.isEmpty) sourceSectionId = s(source['id']);
    final sourceRoutes = ((source['transitions'] as List?) ?? <Record>[])
        .cast<Record>();
    var roleSection = sections
        .where((section) => section['kind'] == 'job_group')
        .firstOrNull;
    if (roleSection == null) {
      final existingTargets = sourceRoutes
          .where((route) => route['question_id'] == selector['id'])
          .map((route) => s(route['target_section_id']))
          .toSet();
      final latestExistingRole = sections
          .asMap()
          .entries
          .where((entry) => existingTargets.contains(s(entry.value['id'])))
          .fold<int>(
            sourceIndex,
            (latest, entry) => entry.key > latest ? entry.key : latest,
          );
      final commonTarget = sections
          .asMap()
          .entries
          .where(
            (entry) =>
                entry.key > latestExistingRole &&
                entry.value['kind'] != 'job_group',
          )
          .firstOrNull;
      final roleSectionId = uuid();
      roleSection = <String, dynamic>{
        'id': roleSectionId,
        'kind': 'job_group',
        'title_en': t('Job-specific questions', 'أسئلة الوظائف'),
        'title_ar': t('أسئلة الوظائف', 'أسئلة الوظائف'),
        'description_en': '',
        'description_ar': '',
        'transitions': <Record>[],
        if (commonTarget == null) 'terminal': true,
      };
      sections.insert(commonTarget?.key ?? sections.length, roleSection);
    }
    final roleSectionId = s(roleSection['id']);
    // Every routing rule stays on the section containing the selector question.
    // The target group has no transition that refers backward to that question.
    ((roleSection['transitions'] as List?) ?? <Record>[]).clear();
    setState(() {
      options.add({'id': optionId, 'en': english, 'ar': arabic});
      selector['options'] = options;
      sourceRoutes.add({
        'question_id': selector['id'],
        'equals': optionId,
        'target_section_id': roleSectionId,
      });
      source['transitions'] = sourceRoutes;
      draft['sections'] = sections;
      draft['questions'] = questions;
      selectedSection = roleSectionId;
      selectedJobOptionId = optionId;
      selected = -1;
    });
    changed();
  }

  Future<void> renameJob(Record route) async {
    final selector = jobSelector;
    if (selector == null) return;
    final option = ((selector['options'] as List?) ?? const [])
        .cast<Record>()
        .where((item) => item['id'] == route['equals'])
        .firstOrNull;
    if (option == null) return;
    final en = TextEditingController(text: s(option['en']));
    final arTitle = TextEditingController(text: s(option['ar']));
    final result = await showDialog<Record>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('Rename job', 'تعديل اسم الوظيفة')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (draft['language'] != 'ar')
                TextField(
                  controller: en,
                  decoration: InputDecoration(
                    labelText: t(
                      'Job name in English',
                      'اسم الوظيفة بالإنجليزية',
                    ),
                  ),
                ),
              if (draft['language'] != 'en')
                TextField(
                  controller: arTitle,
                  decoration: InputDecoration(
                    labelText: t('Job name in Arabic', 'اسم الوظيفة بالعربية'),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () {
              final english = en.text.trim(), arabic = arTitle.text.trim();
              if ((draft['language'] != 'ar' && english.isEmpty) ||
                  (draft['language'] != 'en' && arabic.isEmpty))
                return;
              Navigator.pop(dialogContext, {
                'en': english.isEmpty ? arabic : english,
                'ar': arabic.isEmpty ? english : arabic,
              });
            },
            child: Text(t('Save', 'حفظ')),
          ),
        ],
      ),
    );
    if (result == null) return;
    final english = s(result['en']), arabic = s(result['ar']);
    final duplicate = ((selector['options'] as List?) ?? const [])
        .cast<Record>()
        .any(
          (item) =>
              item['id'] != option['id'] &&
              (s(item['en']).toLowerCase() == english.toLowerCase() ||
                  s(item['ar']) == arabic),
        );
    if (duplicate) {
      setState(
        () =>
            error = t('This job already exists.', 'هذه الوظيفة موجودة بالفعل.'),
      );
      return;
    }
    setState(() {
      option['en'] = english;
      option['ar'] = arabic;
    });
    changed();
  }

  List<Record> roleRules(Record question, String selectorId) => <Record>[
    if (question['condition'] is Map)
      Map<String, dynamic>.from(question['condition'] as Map),
    ...((question['conditions'] as List?) ?? const []).whereType<Map>().map(
      (rule) => Map<String, dynamic>.from(rule),
    ),
  ].where((rule) => rule['question_id'] == selectorId).toList();

  void scopeQuestionToJob(Record question, String selectorId, String optionId) {
    final rule = {'question_id': selectorId, 'equals': optionId};
    if (question['condition'] == null) {
      question['condition'] = rule;
    } else {
      final rules = ((question['conditions'] as List?) ?? <Record>[])
          .cast<Record>();
      rules.removeWhere((item) => item['question_id'] == selectorId);
      rules.add(rule);
      question['conditions'] = rules;
      question['condition_operator'] = 'all';
    }
  }

  Future<void> duplicateJob(Record route) async {
    final selector = jobSelector;
    final entry = jobRoutes
        .where((item) => identical(item.route, route))
        .firstOrNull;
    if (selector == null || entry == null) return;
    final section = entry.section;
    final oldOptionId = s(route['equals']);
    final originalOption = entry.option;
    final incomingForSection = jobRoutes
        .where((item) => item.section['id'] == section['id'])
        .toList();
    if (section['kind'] != 'job_group' && incomingForSection.length == 1) {
      setState(() {
        section['kind'] = 'job_group';
        section['title_en'] = 'Job-specific questions';
        section['title_ar'] = 'أسئلة الوظائف';
        for (final question in questions.where(
          (q) => q['section_id'] == section['id'],
        )) {
          if (roleRules(question, s(selector['id'])).isEmpty) {
            scopeQuestionToJob(question, s(selector['id']), oldOptionId);
          }
        }
      });
    }
    final originals = questions
        .where(
          (question) =>
              question['section_id'] == section['id'] &&
              roleRules(
                question,
                s(selector['id']),
              ).any((rule) => rule['equals'] == oldOptionId),
        )
        .toList();
    final questionIds = {
      for (final question in originals) question['id']: uuid(),
    };
    final optionIds = <String, String>{};
    for (final question in originals) {
      for (final option in (question['options'] as List?) ?? const []) {
        optionIds[s(option['id'])] = uuid();
      }
    }
    final newOptionId = uuid();
    final newEn = '${s(originalOption['en'])}${t(' (Copy)', ' (نسخة)')}';
    final newAr = '${s(originalOption['ar'])}${t(' (نسخة)', ' (Copy)')}';
    final copies = originals.map((question) {
      final copy = copyRecord(question)..['id'] = questionIds[question['id']];
      if (copy['field_key'] != null && copy['field_key'] != 'custom') {
        copy['field_key'] = 'custom';
      }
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
        if (rule['question_id'] == selector['id'] &&
            rule['equals'] == oldOptionId) {
          rule['equals'] = newOptionId;
        } else {
          rule['equals'] = optionIds[s(rule['equals'])] ?? rule['equals'];
        }
        copy['condition'] = rule;
      }
      if (copy['conditions'] is List) {
        copy['conditions'] = (copy['conditions'] as List).map((raw) {
          final rule = Map<String, dynamic>.from(raw as Map);
          final originalQuestionId = rule['question_id'];
          rule['question_id'] =
              questionIds[originalQuestionId] ?? originalQuestionId;
          if (originalQuestionId == selector['id'] &&
              rule['equals'] == oldOptionId) {
            rule['equals'] = newOptionId;
          } else {
            rule['equals'] = optionIds[s(rule['equals'])] ?? rule['equals'];
          }
          return rule;
        }).toList();
      }
      return copy;
    }).toList();
    setState(() {
      final options = ((selector['options'] as List?) ?? <Record>[])
          .cast<Record>();
      options.add({'id': newOptionId, 'en': newEn, 'ar': newAr});
      selector['options'] = options;
      final routes = ((entry.source['transitions'] as List?) ?? <Record>[])
          .cast<Record>();
      routes.add({
        'question_id': selector['id'],
        'equals': newOptionId,
        'target_section_id': section['id'],
      });
      entry.source['transitions'] = routes;
      final last = questions.lastIndexWhere(
        (q) => q['section_id'] == section['id'],
      );
      questions.insertAll(last + 1, copies);
      selectedSection = s(section['id']);
      selectedJobOptionId = newOptionId;
      selected = copies.isEmpty ? -1 : questions.indexOf(copies.first);
      draft['questions'] = questions;
      draft['sections'] = sections;
    });
    changed();
  }

  Future<void> removeJob(Record route) async {
    final entry = jobRoutes
        .where((item) => identical(item.route, route))
        .firstOrNull;
    final selector = jobSelector;
    if (entry == null || selector == null) return;
    final section = entry.section;
    final optionId = s(route['equals']);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('Remove this job?', 'حذف هذه الوظيفة؟')),
        content: Text(
          t(
            'This removes the job and its routes from the unsaved draft. Existing applications and published versions remain unchanged.',
            'سيحذف هذا الخيار الوظيفة ومساراتها من المسودة غير المحفوظة. الطلبات الحالية والإصدارات المنشورة لن تتغير.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(t('Remove job', 'حذف الوظيفة')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final sameTarget = jobRoutes
        .where(
          (item) =>
              item.section['id'] == section['id'] &&
              item.route['equals'] != optionId,
        )
        .toList();
    final scopedQuestions = questions
        .where(
          (question) =>
              question['section_id'] == section['id'] &&
              roleRules(
                question,
                s(selector['id']),
              ).any((rule) => rule['equals'] == optionId),
        )
        .toList();
    setState(() {
      ((entry.source['transitions'] as List?) ?? <Record>[]).removeWhere(
        (item) =>
            item['question_id'] == selector['id'] && item['equals'] == optionId,
      );
      ((selector['options'] as List?) ?? <Record>[]).removeWhere(
        (item) => item['id'] == optionId,
      );
      questions.removeWhere((question) => scopedQuestions.contains(question));
      if (sameTarget.isEmpty && section['kind'] == 'job_group') {
        final otherIncoming = sections.any(
          (source) => ((source['transitions'] as List?) ?? const []).any(
            (item) => item['target_section_id'] == section['id'],
          ),
        );
        if (!otherIncoming) {
          questions.removeWhere(
            (question) => question['section_id'] == section['id'],
          );
          sections.remove(section);
        }
      } else if (sameTarget.isEmpty && section['kind'] != 'job_group') {
        questions.removeWhere(
          (question) => question['section_id'] == section['id'],
        );
        sections.remove(section);
      }
      if (selectedJobOptionId == optionId) {
        final next = jobRoutes
            .where((item) => item.route['equals'] != optionId)
            .firstOrNull;
        selectedJobOptionId = next == null ? null : s(next.option['id']);
        selectedSection = next == null ? '__shared__' : s(next.section['id']);
        selected = -1;
      }
      draft['questions'] = questions;
      draft['sections'] = sections;
    });
    changed();
  }

  Future<void> moveSection(int index, int delta) async {
    final destination = index + delta;
    if (destination < 0 || destination >= sections.length) return;
    final reordered = List<Record>.of(sections);
    final moving = reordered.removeAt(index);
    reordered.insert(destination, moving);
    final nextOrder = {
      for (var i = 0; i < reordered.length; i++) reordered[i]['id']: i,
    };
    var invalidRoutes = 0;
    for (var i = 0; i < reordered.length; i++) {
      for (final route in (reordered[i]['transitions'] as List?) ?? const []) {
        if ((nextOrder[route['target_section_id']] ?? -1) <= i) invalidRoutes++;
      }
    }
    if (invalidRoutes > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            t(
              'Some routes cannot follow the new order',
              'بعض المسارات لا تتوافق مع الترتيب الجديد',
            ),
          ),
          content: Text(
            t(
              '$invalidRoutes conditional route(s) would point backwards. Continue and remove those routes?',
              'سيشير $invalidRoutes من المسارات الشرطية إلى قسم سابق. هل تريد المتابعة وحذف هذه المسارات؟',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('Cancel', 'إلغاء')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('Continue', 'متابعة')),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    setState(() {
      sections
        ..clear()
        ..addAll(reordered);
      for (var i = 0; i < sections.length; i++) {
        ((sections[i]['transitions'] as List?) ?? <Record>[]).removeWhere(
          (rule) => (nextOrder[rule['target_section_id']] ?? -1) <= i,
        );
      }
      draft['sections'] = sections;
    });
    changed();
  }

  List<Record> routeQuestions(int sectionIndex) => questions.where((q) {
    final inSection =
        q['section_id'] == sections[sectionIndex]['id'] ||
        (sectionIndex == 0 && q['section_id'] == null);
    return inSection &&
        ['choice', 'multi_choice', 'select', 'yes_no'].contains(q['type']) &&
        ((q['options'] as List?)?.isNotEmpty ?? false);
  }).toList();

  Widget transitionEditor(int sectionIndex) {
    final section = sections[sectionIndex];
    final routes = (section['transitions'] as List?) ?? <Record>[];
    final candidates = routeQuestions(sectionIndex);
    final targets = sections.skip(sectionIndex + 1).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          t(
            'Continue to a section based on an answer',
            'توجيه إلى قسم حسب الإجابة',
          ),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (var r = 0; r < routes.length; r++) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 190,
                child: DropdownButtonFormField<String>(
                  key: ValueKey(
                    'route-q-${section['id']}-$r-${routes[r]['question_id']}',
                  ),
                  initialValue:
                      candidates.any((q) => q['id'] == routes[r]['question_id'])
                      ? s(routes[r]['question_id'])
                      : null,
                  decoration: InputDecoration(
                    labelText: t('Question', 'السؤال'),
                  ),
                  items: [
                    for (final q in candidates)
                      DropdownMenuItem(
                        value: s(q['id']),
                        child: Text(
                          s(q[ar ? 'label_ar' : 'label_en']),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    final q = candidates.firstWhere(
                      (item) => item['id'] == value,
                    );
                    setState(() {
                      routes[r]['question_id'] = value;
                      routes[r]['equals'] =
                          ((q['options'] as List).first as Map)['id'];
                    });
                    changed();
                  },
                ),
              ),
              SizedBox(
                width: 170,
                child: DropdownButtonFormField<String>(
                  key: ValueKey(
                    'route-option-${section['id']}-$r-${routes[r]['question_id']}-${routes[r]['equals']}',
                  ),
                  initialValue:
                      (candidates
                                      .where(
                                        (q) =>
                                            q['id'] == routes[r]['question_id'],
                                      )
                                      .firstOrNull?['options']
                                  as List?)
                              ?.any((o) => o['id'] == routes[r]['equals']) ==
                          true
                      ? s(routes[r]['equals'])
                      : null,
                  decoration: InputDecoration(
                    labelText: t('Answer', 'الإجابة'),
                  ),
                  items: [
                    for (final q in candidates.where(
                      (q) => q['id'] == routes[r]['question_id'],
                    ))
                      for (final o in (q['options'] as List).cast<Record>())
                        DropdownMenuItem(
                          value: s(o['id']),
                          child: Text(
                            s(o[ar ? 'ar' : 'en']),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => routes[r]['equals'] = value);
                      changed();
                    }
                  },
                ),
              ),
              SizedBox(
                width: 170,
                child: DropdownButtonFormField<String>(
                  key: ValueKey(
                    'route-target-${section['id']}-$r-${routes[r]['target_section_id']}',
                  ),
                  initialValue:
                      targets.any(
                        (item) => item['id'] == routes[r]['target_section_id'],
                      )
                      ? s(routes[r]['target_section_id'])
                      : null,
                  decoration: InputDecoration(
                    labelText: t('Go to section', 'انتقل إلى قسم'),
                  ),
                  items: [
                    for (final target in targets)
                      DropdownMenuItem(
                        value: s(target['id']),
                        child: Text(
                          s(target[ar ? 'title_ar' : 'title_en']),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => routes[r]['target_section_id'] = value);
                      changed();
                    }
                  },
                ),
              ),
              IconButton(
                tooltip: t('Remove route', 'حذف المسار'),
                onPressed: () {
                  setState(() => routes.removeAt(r));
                  changed();
                },
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ],
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: candidates.isEmpty || targets.isEmpty
                ? null
                : () {
                    final q = candidates.first;
                    final option = (q['options'] as List).first as Map;
                    setState(() {
                      routes.add({
                        'question_id': q['id'],
                        'equals': option['id'],
                        'target_section_id': targets.first['id'],
                      });
                      section['transitions'] = routes;
                    });
                    changed();
                  },
            icon: const Icon(Icons.alt_route),
            label: Text(t('Add conditional route', 'إضافة مسار شرطي')),
          ),
        ),
      ],
    );
  }
}

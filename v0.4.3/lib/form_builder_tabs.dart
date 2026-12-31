// ignore_for_file: invalid_use_of_protected_member
part of 'form_builder_page.dart';

extension _FormBuilderTabs on _FormBuilderPageState {
  Widget preview() {
    final selector = jobSelector;
    final options = ((selector?['options'] as List?) ?? const [])
        .cast<Record>();
    final selectedOption =
        options.any((option) => option['id'] == previewSelectedJobOptionId)
        ? previewSelectedJobOptionId
        : null;
    final previewAnswers = selector != null && selectedOption != null
        ? <String, dynamic>{s(selector['id']): selectedOption}
        : <String, dynamic>{};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (selector != null && options.isNotEmpty)
                  SizedBox(
                    width: 260,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey('preview-job-$previewRevision'),
                      isExpanded: true,
                      initialValue: selectedOption,
                      decoration: InputDecoration(
                        labelText: t('Preview job', 'وظيفة المعاينة'),
                      ),
                      items: [
                        for (final option in options)
                          DropdownMenuItem(
                            value: s(option['id']),
                            child: Text(s(option[ar ? 'ar' : 'en'])),
                          ),
                      ],
                      onChanged: (value) => setState(() {
                        previewSelectedJobOptionId = value;
                        previewRevision++;
                      }),
                    ),
                  ),
                IconButton(
                  tooltip: t('Desktop preview', 'معاينة الكمبيوتر'),
                  onPressed: () => setState(() => mobilePreview = false),
                  color: mobilePreview ? null : const Color(0xffE71E24),
                  icon: const Icon(Icons.desktop_windows_outlined),
                ),
                IconButton(
                  tooltip: t('Phone preview', 'معاينة الهاتف'),
                  onPressed: () => setState(() => mobilePreview = true),
                  color: mobilePreview ? const Color(0xffE71E24) : null,
                  icon: const Icon(Icons.phone_iphone_outlined),
                ),
                OutlinedButton.icon(
                  onPressed: () => setState(() {
                    previewSelectedJobOptionId =
                        jobRoutes.firstOrNull?.option['id'] as String?;
                    previewRevision++;
                  }),
                  icon: const Icon(Icons.restart_alt),
                  label: Text(t('Start over', 'من البداية')),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: mobilePreview ? 390 : 1000),
              child: PublicFormPage(
                key: ValueKey('preview-${s(draft['id'])}-$previewRevision'),
                formId: s(draft['id']),
                previewForm: draft,
                initialPreviewAnswers: previewAnswers,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget questionsAndJobsTab() {
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 760;
    final groups = jobRoutes;
    final sidebar = Card(
      margin: const EdgeInsets.all(10),
      child: ListView(
        padding: const EdgeInsets.all(8),
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: s(draft['language']),
              decoration: InputDecoration(
                labelText: t('Form language', 'لغة النموذج'),
              ),
              items: [
                DropdownMenuItem(
                  value: 'both',
                  child: Text(t('Arabic and English', 'العربية والإنجليزية')),
                ),
                const DropdownMenuItem(value: 'ar', child: Text('العربية')),
                const DropdownMenuItem(value: 'en', child: Text('English')),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => draft['language'] = value);
                changed();
              },
            ),
          ),
          ListTile(
            selected: selectedSection == '__shared__',
            leading: const Icon(Icons.people_outline),
            title: Text(
              t('Shared information', 'المعلومات المشتركة'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Chip(label: Text('${sectionCount('__shared__')}')),
            onTap: () => setState(() {
              selectedSection = '__shared__';
              selectedJobOptionId = null;
              final items = visibleQuestions;
              selected = items.isEmpty ? -1 : indexOfQuestion(items.first);
            }),
          ),
          for (var i = 0; i < groups.length; i++)
            ListTile(
              selected: selectedJobOptionId == s(groups[i].option['id']),
              leading: const Icon(Icons.work_outline),
              title: Text(
                s(groups[i].option[ar ? 'ar' : 'en']),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Chip(
                    label: Text(
                      '${sectionCount(s(groups[i].section['id']), jobOptionId: s(groups[i].option['id']))}',
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: t('Job actions', 'إجراءات الوظيفة'),
                    onSelected: (action) {
                      if (action == 'rename') renameJob(groups[i].route);
                      if (action == 'duplicate') duplicateJob(groups[i].route);
                      if (action == 'remove') removeJob(groups[i].route);
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'rename',
                        child: Text(t('Rename', 'إعادة التسمية')),
                      ),
                      PopupMenuItem(
                        value: 'duplicate',
                        child: Text(t('Duplicate', 'إنشاء نسخة')),
                      ),
                      PopupMenuItem(
                        value: 'remove',
                        child: Text(t('Remove', 'حذف')),
                      ),
                    ],
                  ),
                ],
              ),
              onTap: () => setState(() {
                selectedSection = s(groups[i].section['id']);
                selectedJobOptionId = s(groups[i].option['id']);
                final items = visibleQuestions;
                selected = items.isEmpty ? -1 : indexOfQuestion(items.first);
              }),
            ),
          ListTile(
            selected: selectedSection == '__final__',
            leading: const Icon(Icons.attach_file_outlined),
            title: Text(
              t('Salary and attachments', 'الراتب والمرفقات'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Chip(label: Text('${sectionCount('__final__')}')),
            onTap: () => setState(() {
              selectedSection = '__final__';
              selectedJobOptionId = null;
              final items = visibleQuestions;
              selected = items.isEmpty ? -1 : indexOfQuestion(items.first);
            }),
          ),
          const Divider(),
          TextButton.icon(
            onPressed: addJob,
            icon: const Icon(Icons.add_business_outlined),
            label: Text(t('Add job', 'إضافة وظيفة')),
          ),
          TextButton.icon(
            onPressed: addSection,
            icon: const Icon(Icons.add),
            label: Text(t('Add page or section', 'إضافة صفحة أو قسم')),
          ),
          ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 8),
            title: Text(t('Sections and routes', 'الأقسام والمسارات')),
            children: [
              for (var index = 0; index < sections.length; index++)
                ExpansionTile(
                  key: ValueKey('builder-section-${sections[index]['id']}'),
                  title: Text(
                    sectionTitle(sections[index]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${sectionCount(s(sections[index]['id']))} ${t('questions', 'أسئلة')}',
                  ),
                  leading: const Icon(Icons.view_agenda_outlined),
                  childrenPadding: const EdgeInsetsDirectional.only(
                    start: 12,
                    end: 12,
                    bottom: 8,
                  ),
                  children: [
                    Row(
                      children: [
                        IconButton(
                          tooltip: t('Move up', 'تحريك للأعلى'),
                          onPressed: index == 0
                              ? null
                              : () => moveSection(index, -1),
                          icon: const Icon(Icons.arrow_upward),
                        ),
                        IconButton(
                          tooltip: t('Move down', 'تحريك للأسفل'),
                          onPressed: index == sections.length - 1
                              ? null
                              : () => moveSection(index, 1),
                          icon: const Icon(Icons.arrow_downward),
                        ),
                        if (sections[index]['kind'] != 'job_group')
                          PopupMenuButton<String>(
                            tooltip: t('Section actions', 'إجراءات القسم'),
                            onSelected: (action) {
                              if (action == 'rename') renameSection(index);
                              if (action == 'duplicate')
                                duplicateSection(index);
                              if (action == 'remove') removeSection(index);
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: 'rename',
                                child: Text(t('Rename', 'إعادة التسمية')),
                              ),
                              PopupMenuItem(
                                value: 'duplicate',
                                child: Text(t('Duplicate', 'إنشاء نسخة')),
                              ),
                              PopupMenuItem(
                                value: 'remove',
                                child: Text(t('Remove', 'حذف')),
                              ),
                            ],
                          ),
                      ],
                    ),
                    transitionEditor(index),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
    final questionsPane = ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Text(
          selectedSection == '__shared__'
              ? t('Shared information', 'المعلومات المشتركة')
              : selectedSection == '__final__'
              ? t('Salary and attachments', 'الراتب والمرفقات')
              : groups
                    .where(
                      (item) =>
                          s(item.section['id']) == selectedSection &&
                          s(item.option['id']) == selectedJobOptionId,
                    )
                    .isEmpty
              ? t('Questions', 'الأسئلة')
              : s(
                  groups
                      .firstWhere(
                        (item) =>
                            s(item.section['id']) == selectedSection &&
                            s(item.option['id']) == selectedJobOptionId,
                      )
                      .option[ar ? 'ar' : 'en'],
                ),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 10),
        TextField(
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: t('Search this section', 'ابحث في هذا القسم'),
          ),
          onChanged: (value) => setState(() => sectionSearch = value),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: addQuestion,
              icon: const Icon(Icons.add),
              label: Text(t('Add question', 'إضافة سؤال')),
            ),
            PopupMenuButton<String>(
              tooltip: t('Question library', 'مكتبة الأسئلة'),
              onSelected: addMappedQuestion,
              itemBuilder: (_) => [
                for (final field in <String, String>{
                  'full_name': t('Full name', 'الاسم الكامل'),
                  'arabic_name': t('Name in Arabic', 'الاسم بالعربية'),
                  'birth_date': t('Date of birth', 'تاريخ الميلاد'),
                  'position': t('Position requested', 'الوظيفة المطلوبة'),
                  'education': t('Education level', 'المستوى التعليمي'),
                  'department': t('Department', 'القسم'),
                  'phone': t('Phone number', 'رقم الهاتف'),
                  'email': t('Email address', 'البريد الإلكتروني'),
                  'residence': t('Residence', 'مكان السكن'),
                  'experience': t('Relevant experience', 'الخبرة'),
                  'employment_status': t('Employment status', 'الوضع الوظيفي'),
                  'expected_salary': t('Expected salary', 'الراتب المتوقع'),
                  'cv': t('Resume / CV', 'السيرة الذاتية'),
                  'documents': t('Supporting documents', 'المستندات الداعمة'),
                }.entries)
                  PopupMenuItem(value: field.key, child: Text(field.value)),
              ],
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xffdce0e5)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.library_add_outlined),
                    const SizedBox(width: 8),
                    Text(t('Question library', 'مكتبة الأسئلة')),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final question in visibleQuestions)
          Card(
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              key: PageStorageKey('builder-question-${question['id']}'),
              initiallyExpanded: current?['id'] == question['id'],
              leading: const Icon(Icons.drag_indicator),
              title: Text(
                s(question[ar ? 'label_ar' : 'label_en']).isEmpty
                    ? t('Untitled question', 'سؤال بلا عنوان')
                    : s(question[ar ? 'label_ar' : 'label_en']),
              ),
              subtitle: Text(s(question['type'])),
              onExpansionChanged: (expanded) {
                if (expanded)
                  setState(() => selected = indexOfQuestion(question));
              },
              children: [questionEditor(question)],
            ),
          ),
        if (visibleQuestions.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              t(
                'No questions in this group yet.',
                'لا توجد أسئلة في هذه المجموعة بعد.',
              ),
            ),
          ),
      ],
    );
    if (compact) {
      return Column(
        children: [
          SizedBox(height: 220, child: sidebar),
          Expanded(child: questionsPane),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: width >= 1150 ? 300 : 245, child: sidebar),
        Expanded(child: questionsPane),
      ],
    );
  }
}

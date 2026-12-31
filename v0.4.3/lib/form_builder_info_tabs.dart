// ignore_for_file: invalid_use_of_protected_member
part of 'form_builder_page.dart';

extension _FormBuilderInfoTabs on _FormBuilderPageState {
  Widget formInformationTab() => Align(
    alignment: Alignment.topCenter,
    child: ListView(
      padding: const EdgeInsets.all(22),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  t('Form information', 'معلومات النموذج'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 14),
                if (draft['language'] != 'ar')
                  field(
                    t('Form title in English', 'عنوان النموذج بالإنجليزية'),
                    titleEn,
                    onChanged: (v) => draft['title_en'] = v,
                  ),
                if (draft['language'] != 'en')
                  field(
                    t('Form title in Arabic', 'عنوان النموذج بالعربية'),
                    titleAr,
                    onChanged: (v) => draft['title_ar'] = v,
                  ),
                imageUrlField(
                  draft,
                  'image_url',
                  t('Header image', 'صورة رأس النموذج'),
                ),
                if (draft['language'] != 'ar')
                  field(
                    t('Introduction in English', 'المقدمة بالإنجليزية'),
                    descriptionEn,
                    lines: 3,
                    onChanged: (v) => draft['description_en'] = v,
                  ),
                if (draft['language'] != 'en')
                  field(
                    t('Introduction in Arabic', 'المقدمة بالعربية'),
                    descriptionAr,
                    lines: 3,
                    onChanged: (v) => draft['description_ar'] = v,
                  ),
                if (draft['language'] != 'ar')
                  field(
                    t(
                      'Privacy notice in English',
                      'إشعار الخصوصية بالإنجليزية',
                    ),
                    privacyEn,
                    lines: 4,
                    onChanged: (v) => draft['privacy_en'] = v,
                  ),
                if (draft['language'] != 'en')
                  field(
                    t('Privacy notice in Arabic', 'إشعار الخصوصية بالعربية'),
                    privacyAr,
                    lines: 4,
                    onChanged: (v) => draft['privacy_ar'] = v,
                  ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    t('Application deadline', 'آخر موعد لاستقبال الطلبات'),
                  ),
                  subtitle: Text(
                    s(draft['expires_at']).isEmpty
                        ? t('No deadline', 'بدون موعد نهائي')
                        : s(draft['expires_at']).split('T').first,
                  ),
                  trailing: IconButton(
                    tooltip: t('Set deadline', 'تحديد الموعد'),
                    icon: const Icon(Icons.event_outlined),
                    onPressed: () async {
                      final today = DateTime.now();
                      final initial =
                          DateTime.tryParse(s(draft['expires_at'])) ?? today;
                      final value = await showDatePicker(
                        context: context,
                        initialDate: initial.isBefore(today) ? today : initial,
                        firstDate: DateTime(today.year, today.month, today.day),
                        lastDate: DateTime(today.year + 5),
                      );
                      if (value != null)
                        setState(() {
                          draft['expires_at'] =
                              '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}T23:59:59.000Z';
                          changed();
                        });
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget publishAndShareTab() => Align(
    alignment: Alignment.topCenter,
    child: ListView(
      padding: const EdgeInsets.all(22),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  t('Form status', 'حالة النموذج'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                Text(
                  activeNow
                      ? (localChanges
                            ? t(
                                'Published · unpublished edits',
                                'منشور · توجد تعديلات غير منشورة',
                              )
                            : t(
                                'Published and accepting applications',
                                'منشور ويستقبل الطلبات',
                              ))
                      : (hasPublishedNow
                            ? t('Stopped', 'متوقف')
                            : t('Draft', 'مسودة')),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: saving ? null : saveDraft,
                      icon: const Icon(Icons.save_outlined),
                      label: Text(
                        saving
                            ? t('Saving…', 'جارٍ الحفظ…')
                            : t('Save draft', 'حفظ المسودة'),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: !saved || saving || publishing
                          ? null
                          : publishOrResume,
                      icon: Icon(
                        activeNow ? Icons.refresh : Icons.publish_outlined,
                      ),
                      label: Text(
                        activeNow && !localChanges
                            ? t('Resume receiving', 'استئناف الاستقبال')
                            : (hasPublishedNow
                                  ? t('Republish', 'إعادة النشر')
                                  : t('Publish', 'نشر')),
                      ),
                    ),
                    if (activeNow)
                      OutlinedButton.icon(
                        onPressed: publishing
                            ? null
                            : () async {
                                setState(() => publishing = true);
                                try {
                                  await widget.api.post(
                                    'staff/forms/${draft['id']}/activation',
                                    {'active': false},
                                  );
                                  if (mounted)
                                    setState(() => activeNow = false);
                                } catch (e) {
                                  if (mounted)
                                    setState(
                                      () => error = friendlySaveError(e),
                                    );
                                } finally {
                                  if (mounted)
                                    setState(() => publishing = false);
                                }
                              },
                        icon: const Icon(Icons.pause_circle_outline),
                        label: Text(t('Stop receiving', 'إيقاف الاستقبال')),
                      ),
                    OutlinedButton.icon(
                      onPressed: showSharing,
                      icon: const Icon(Icons.qr_code_2),
                      label: Text(t('Share and QR', 'مشاركة وQR')),
                    ),
                    OutlinedButton.icon(
                      onPressed: showVersions,
                      icon: const Icon(Icons.history),
                      label: Text(t('Versions', 'الإصدارات')),
                    ),
                  ],
                ),
                if (!saved)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      t(
                        'Unsaved edits. Save manually before publishing.',
                        'تعديلات غير محفوظة. احفظها يدوياً قبل النشر.',
                      ),
                      style: const TextStyle(color: Color(0xffbd1520)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

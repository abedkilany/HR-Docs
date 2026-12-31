// ignore_for_file: invalid_use_of_protected_member
part of 'form_builder_page.dart';

extension _FormBuilderPublishShare on _FormBuilderPageState {
  Future<void> publishOrResume() async {
    if (!saved) {
      setState(
        () => error = t(
          'Save the draft manually before publishing.',
          'احفظ المسودة يدوياً قبل النشر.',
        ),
      );
      return;
    }
    setState(() {
      publishing = true;
      error = '';
    });
    try {
      if (hasPublishedNow &&
          !localChanges &&
          (!widget.hasUnpublishedChanges || republished)) {
        await widget.api.post('staff/forms/${draft['id']}/activation', {
          'active': true,
        });
      } else {
        await widget.api.post('staff/forms/${draft['id']}/publish', {
          'active': true,
        });
      }
      if (mounted)
        setState(() {
          saved = true;
          activeNow = true;
          hasPublishedNow = true;
          localChanges = false;
          republished = true;
        });
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t(
                'The form is now accepting applications.',
                'النموذج يستقبل الطلبات الآن.',
              ),
            ),
          ),
        );
    } catch (e) {
      if (mounted) setState(() => error = friendlySaveError(e));
    } finally {
      if (mounted) setState(() => publishing = false);
    }
  }

  Uri get publicFormLink =>
      (recruitmentFormsPublicOrigin.isNotEmpty
              ? Uri.parse(recruitmentFormsPublicOrigin)
              : Uri.base)
          .replace(
            queryParameters: {
              ...Uri.base.queryParameters,
              'apply': s(draft['id']),
            },
          );

  Future<void> showSharing() async {
    if (!hasPublishedNow) {
      setState(
        () => error = t(
          'Save and publish the form before sharing its link.',
          'احفظ النموذج وانشره قبل مشاركة رابطه.',
        ),
      );
      return;
    }
    final link = publicFormLink;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(t('Share recruitment form', 'مشاركة نموذج التوظيف')),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              QrImageView(
                data: link.toString(),
                version: QrVersions.auto,
                size: 210,
              ),
              const SizedBox(height: 10),
              SelectableText(link.toString(), textAlign: TextAlign.center),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: link.toString()));
              if (dialogContext.mounted) Navigator.pop(dialogContext);
            },
            icon: const Icon(Icons.copy_outlined),
            label: Text(t('Copy link', 'نسخ الرابط')),
          ),
          if (widget.downloadPoster != null)
            TextButton.icon(
              onPressed: () => widget.downloadPoster!(draft, link),
              icon: const Icon(Icons.download_outlined),
              label: Text(t('Download PDF', 'تنزيل PDF')),
            ),
          TextButton.icon(
            onPressed: () => launchUrl(
              Uri.https('wa.me', '/', {
                'text': '${s(draft['title_en'])}\\n$link',
              }),
              mode: LaunchMode.externalApplication,
            ),
            icon: const Icon(Icons.share_outlined),
            label: Text(t('Share', 'مشاركة')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(t('Close', 'إغلاق')),
          ),
        ],
      ),
    );
  }

  Future<void> showVersions() async {
    if (!hasPublishedNow) {
      setState(
        () => error = t(
          'This form has no published versions yet.',
          'لا توجد إصدارات منشورة لهذا النموذج بعد.',
        ),
      );
      return;
    }
    try {
      final response = await widget.api.get(
        'staff/forms/${draft['id']}/versions',
      );
      final items = ((response['items'] as List?) ?? const []).cast<Record>();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(t('Published versions', 'الإصدارات المنشورة')),
          content: SizedBox(
            width: 480,
            height: 380,
            child: items.isEmpty
                ? Text(t('No published versions.', 'لا توجد إصدارات منشورة.'))
                : ListView(
                    children: [
                      for (final item in items)
                        ListTile(
                          leading: Icon(
                            item['active'] == true
                                ? Icons.public
                                : Icons.history,
                          ),
                          title: Text(
                            '${s(item['published_at']).split('T').first} · ${item['active'] == true ? t('Current', 'الحالي') : t('Previous', 'سابق')}',
                          ),
                          subtitle: SelectableText(s(item['version_id'])),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(t('Close', 'إغلاق')),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) setState(() => error = friendlySaveError(e));
    }
  }
}

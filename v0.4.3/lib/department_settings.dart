import 'package:flutter/material.dart';
import 'model.dart';
import 'store.dart';

class DepartmentSettings extends StatefulWidget {
  const DepartmentSettings({super.key, required this.store, required this.ar});
  final WorkspaceStore store;
  final bool ar;
  @override
  State<DepartmentSettings> createState() => _DepartmentSettingsState();
}

class _DepartmentSettingsState extends State<DepartmentSettings> {
  String t(String en, String ar) => widget.ar ? ar : en;
  Future<void> edit(String? id) async {
    final old = id == null ? null : widget.store.departments[id];
    final en = TextEditingController(text: old?[0] ?? ''), ar = TextEditingController(text: old?[1] ?? '');
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: Text(id == null ? t('Add department', 'إضافة قسم') : t('Rename department', 'إعادة تسمية القسم')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: en, decoration: InputDecoration(labelText: t('English name', 'الاسم بالإنجليزية'))),
        TextField(controller: ar, decoration: InputDecoration(labelText: t('Arabic name', 'الاسم بالعربية'))),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: Text(t('Cancel', 'إلغاء'))),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(t('Save', 'حفظ')))],
    ));
    if (ok == true && en.text.trim().isNotEmpty) {
      final key = id ?? 'custom-${uuid().substring(0, 8)}';
      try { widget.store.saveDepartment(key, en.text, ar.text); }
      catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s(e)))); }
    }
    en.dispose(); ar.dispose();
  }

  @override
  Widget build(BuildContext context) => Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(20), child: Column(
    crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t('Departments', 'الأقسام'), style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 6),
      Text(t('Add, rename or deactivate departments. Existing applicant records keep their department.', 'أضف الأقسام أو أعد تسميتها أو عطّلها. تبقى أقسام سجلات المتقدمين محفوظة.')),
      const SizedBox(height: 10),
      for (final e in widget.store.departments.entries) ListTile(contentPadding: EdgeInsets.zero,
        title: Text(e.value[widget.ar ? 1 : 0]), subtitle: Text(e.key),
        trailing: Wrap(children: [
          IconButton(tooltip: t('Rename', 'إعادة تسمية'), onPressed: widget.store.readOnly || widget.store.busy ? null : () => edit(e.key), icon: const Icon(Icons.edit_outlined)),
          Switch(value: widget.store.activeDepartments.contains(e.key), onChanged: widget.store.readOnly || widget.store.busy ? null : (v) {
            widget.store.saveDepartment(e.key, e.value[0], e.value[1], active: v);
          }),
        ])),
      FilledButton.icon(onPressed: widget.store.readOnly || widget.store.busy ? null : () => edit(null), icon: const Icon(Icons.add), label: Text(t('Add department', 'إضافة قسم'))),
    ],
  )));
}

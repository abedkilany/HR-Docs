import 'package:flutter_test/flutter_test.dart';
import 'package:ali_baba_recruitment/model.dart';

void main() {
  test(
    'applicant mappings use field keys after question rename and reorder',
    () {
      const phone = 'phone-question', email = 'email-question';
      final form = {
        'questions': [
          {
            'id': email,
            'field_key': 'email',
            'label_en': 'Renamed email',
            'label_ar': 'تسمية جديدة',
            'type': 'text',
          },
          {
            'id': phone,
            'field_key': 'phone',
            'label_en': 'Contact',
            'label_ar': 'تواصل',
            'type': 'text',
          },
        ],
      };
      final answers = {
        phone: '+961 70 000000',
        email: 'synthetic@example.test',
      };
      expect(
        formFieldAnswer(form, answers, 'phone', arabic: true),
        '+961 70 000000',
      );
      expect(
        formFieldAnswer(form, answers, 'email', arabic: false),
        'synthetic@example.test',
      );
      expect(formFieldAnswer(form, answers, 'full_name', arabic: false), '');
    },
  );
  test('choice and Drive file answers use stable field keys', () {
    const choice = 'department-question', attachment = 'cv-question';
    final form = {
      'questions': [
        {
          'id': choice,
          'field_key': 'department',
          'type': 'select',
          'options': [
            {'id': 'other', 'en': 'Other', 'ar': 'أخرى'},
          ],
        },
        {'id': attachment, 'field_key': 'cv', 'type': 'attachment'},
      ],
    };
    expect(
      formFieldAnswer(form, {choice: 'other'}, 'department', arabic: true),
      'أخرى',
    );
    expect(
      formFieldAnswer(
        form,
        {
          attachment: {'id': 'drive-stable'},
        },
        'cv',
        arabic: false,
      ),
      'https://drive.google.com/file/d/drive-stable/view',
    );
  });
}

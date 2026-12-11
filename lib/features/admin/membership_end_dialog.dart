import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';

/// نافذة الرفض (قبل الاعتماد) أو الحذف (بعده). نوعان:
/// - اعتذار لعدم توفر مكان: رسالة اعتذار (اختيارية)، يُحفظ في "المؤرشفون"، بلا سبب ولا منع.
/// - مخالفة: رفض/إنهاء عضوية، مع سبب (اختياري الإرسال) ومنع إعادة التسجيل.
/// خطوتان: الخيارات ثم «استمرار» ← معاينة الرسالة كما ستصل (قابلة للتعديل) أو
/// «لن يُرسل إليه شيء»، ثم التنفيذ. [target] يحدد صاحب الرسالة للمعاينة:
/// {'student_id': …} أو {'teacher_id': …} أو {'user_id': …}.
/// تُرجع الحقول التي تُضاف إلى الطلب — أو null عند الإلغاء.
class MembershipEndDialog {
  static Future<Map<String, dynamic>?> show(
    BuildContext context, {
    required bool isDelete,
    required Map<String, dynamic> target,
    String? name,
    bool reasonRequired = false,
  }) {
    return showDialog<Map<String, dynamic>>(
      context: context,
      // اللمس خارج النافذة (لإخفاء لوحة المفاتيح) كان يغلقها ويضيع ما كُتب
      barrierDismissible: false,
      builder: (_) => _MembershipEndDialog(
        isDelete: isDelete,
        target: target,
        name: name,
        reasonRequired: reasonRequired,
      ),
    );
  }
}

class _MembershipEndDialog extends StatefulWidget {
  final bool isDelete;
  final Map<String, dynamic> target;
  final String? name;
  final bool reasonRequired;

  const _MembershipEndDialog({
    required this.isDelete,
    required this.target,
    required this.name,
    required this.reasonRequired,
  });

  @override
  State<_MembershipEndDialog> createState() => _MembershipEndDialogState();
}

class _MembershipEndDialogState extends State<_MembershipEndDialog> {
  final _reason = TextEditingController();
  bool _capacity = false; // false = مخالفة
  bool _notify = true; // للاعتذار: إرسال رسالة الاعتذار إليه
  bool _sendReason = false;
  bool _block = false;
  bool _showRequired = false;

  // الخطوة الثانية: معاينة الرسالة
  Map<String, dynamic>? _fields; // != null ← نحن في المعاينة
  final _message = TextEditingController();
  String _original = ''; // النص الافتراضي من السيرفر
  String _msgTitle = '';
  bool _hasEmail = true;
  bool _loadingPreview = false;
  String? _previewError;

  @override
  void dispose() {
    _reason.dispose();
    _message.dispose();
    super.dispose();
  }

  /// «استمرار»: يتحقق من الخيارات ثم ينتقل للمعاينة
  void _continue() {
    final r = _reason.text.trim();
    Map<String, dynamic> fields;
    if (_capacity) {
      fields = {
        'end_kind': 'capacity',
        'notify': _notify,
        'reason': r, // ملاحظة داخلية اختيارية
        'send_reason': false,
        'block': false,
      };
    } else {
      // المخالفة: السبب مطلوب في الحذف، أو إن اختير إرساله
      if ((widget.reasonRequired || _sendReason) && r.isEmpty) {
        setState(() => _showRequired = true);
        return;
      }
      fields = {
        'end_kind': 'violation',
        'notify': true,
        'reason': r,
        'send_reason': r.isNotEmpty && _sendReason,
        'block': _block,
      };
    }
    FocusScope.of(context).unfocus();
    setState(() => _fields = fields);
    if (fields['notify'] == true) _loadPreview();
  }

  Future<void> _loadPreview() async {
    setState(() {
      _loadingPreview = true;
      _previewError = null;
    });
    try {
      final dio = await ApiClient.getInstance();
      final res = await dio.post('/admin/end_message_preview.php', data: {
        ...widget.target,
        ..._fields!,
      });
      final body = res.data;
      if (body is Map && body['ok'] == true && body['data'] is Map) {
        final d = body['data'] as Map;
        _original = d['text']?.toString() ?? '';
        _msgTitle = d['title']?.toString() ?? '';
        _hasEmail = d['has_email'] != false;
        _message.text = _original;
      } else {
        _previewError = (body is Map ? body['message']?.toString() : null) ??
            'تعذّر تحميل نص الرسالة';
      }
    } catch (_) {
      _previewError = 'تعذّر تحميل نص الرسالة. تحقق من الاتصال.';
    }
    if (mounted) setState(() => _loadingPreview = false);
  }

  void _execute() {
    final fields = Map<String, dynamic>.from(_fields!);
    if (fields['notify'] == true) {
      final text = _message.text.trim();
      if (text.isEmpty) return;
      // يُرسل النص فقط إن عُدّل — وإلا يبقى النص الافتراضي (أقصر في الإشعار)
      if (text != _original.trim()) fields['message'] = text;
    }
    Navigator.pop(context, fields);
  }

  Widget _kindTile(bool capacity, String title, String subtitle) {
    final selected = _capacity == capacity;
    final primary = Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: () => setState(() {
        _capacity = capacity;
        _showRequired = false;
      }),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? primary : const Color(0xFFD1D5DB),
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: selected ? primary : Colors.grey,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(subtitle,
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF6B7280))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _reasonField({required String label}) {
    return TextField(
      controller: _reason,
      minLines: 1,
      maxLines: 3,
      maxLength: 255,
      keyboardType: TextInputType.text,
      textInputAction: TextInputAction.done, // زر "تم" يغلق لوحة المفاتيح
      onSubmitted: (_) => FocusScope.of(context).unfocus(),
      onChanged: (_) => setState(() => _showRequired = false),
      decoration: InputDecoration(
        labelText: label,
        hintText: _capacity ? null : 'مثال: تقديم بيانات غير صحيحة',
        border: const OutlineInputBorder(),
        errorText: _showRequired ? 'اكتب السبب' : null,
      ),
    );
  }

  Widget _previewStep() {
    final f = _fields!;
    if (f['notify'] != true) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text(
          'لن يُرسل إليه شيء: لا رسالة ولا إشعار ولا بريد.',
          style: TextStyle(fontSize: 14, height: 1.6),
        ),
      );
    }
    if (_loadingPreview) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_previewError != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_previewError!, style: const TextStyle(color: Colors.red)),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _loadPreview,
            icon: const Icon(Icons.refresh),
            label: const Text('إعادة المحاولة'),
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _hasEmail
              ? 'تصله رسالة في التطبيق وإشعار وبريد إلكتروني بهذا النص. يمكنك تعديله:'
              : 'تصله رسالة في التطبيق وإشعار بهذا النص (لا بريد مسجّل). يمكنك تعديله:',
          style: const TextStyle(fontSize: 13, height: 1.5, color: Color(0xFF4B5563)),
        ),
        const SizedBox(height: 8),
        if (_msgTitle.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('العنوان: $_msgTitle',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        TextField(
          controller: _message,
          minLines: 6,
          maxLines: 14,
          maxLength: 3000,
          keyboardType: TextInputType.multiline,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            errorText: _message.text.trim().isEmpty ? 'اكتب نص الرسالة' : null,
          ),
        ),
        if (_message.text.trim() != _original.trim())
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => setState(() => _message.text = _original),
              icon: const Icon(Icons.undo, size: 18),
              label: const Text('استعادة النص الأصلي'),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final who = (widget.name ?? '').trim();
    final title = widget.isDelete ? 'حذف' : 'رفض';

    if (_fields != null) {
      final sending = _fields!['notify'] == true;
      final canRun = !sending ||
          (!_loadingPreview &&
              _previewError == null &&
              _message.text.trim().isNotEmpty);
      return AlertDialog(
        title: Row(
          children: [
            // رجوع للخيارات
            IconButton(
              onPressed: () => setState(() => _fields = null),
              icon: const Icon(Icons.arrow_back),
              tooltip: 'رجوع',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(sending
                  ? 'الرسالة التي ستُرسل'
                  : (who.isEmpty ? title : '$title: $who')),
            ),
          ],
        ),
        content: GestureDetector(
          onTap: () => FocusScope.of(context).unfocus(),
          behavior: HitTestBehavior.translucent,
          child: SingleChildScrollView(child: _previewStep()),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: canRun ? _execute : null,
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('استمرار'),
          ),
        ],
      );
    }

    final children = <Widget>[
      _kindTile(true, 'اعتذار لعدم توفر مكان',
          'يُحفظ في "المؤرشفون" ويمكن استرجاعه'),
      _kindTile(false, widget.isDelete ? 'إنهاء عضوية لمخالفة' : 'رفض لمخالفة',
          'يُحفظ في "المرفوضون"، مع سبب ومنع اختياريين'),
      const SizedBox(height: 4),
    ];

    if (_capacity) {
      children.addAll([
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _notify,
          onChanged: (v) => setState(() => _notify = v ?? false),
          title: const Text('إرسال رسالة الاعتذار إليه'),
          subtitle: const Text(
            'إشعار وبريد: «نعتذر عن عدم قبول طلب تسجيلك لاكتمال العدد…». '
            'ألغِ الاختيار إن كنت راسلته بنفسك.',
            style: TextStyle(fontSize: 12),
          ),
        ),
        const SizedBox(height: 4),
        _reasonField(label: 'ملاحظة داخلية (اختياري)'),
      ]);
    } else {
      children.addAll([
        const Text(
          'سيصله إشعار وبريد إلكتروني بالرفض أو إنهاء العضوية، مع بريد المقرأة للاستفسار.',
          style: TextStyle(fontSize: 13, height: 1.5, color: Color(0xFF4B5563)),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _block,
          onChanged: (v) => setState(() => _block = v ?? false),
          title: const Text('منعه من التسجيل مجددًا بهذا البريد'),
          subtitle: const Text('يُرفع المنع تلقائيًا إن استرجعته',
              style: TextStyle(fontSize: 12)),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _sendReason,
          onChanged: (v) => setState(() {
            _sendReason = v ?? false;
            _showRequired = false;
          }),
          title: const Text('إرسال السبب إليه'),
          subtitle: const Text(
            'يُضاف إلى الإشعار والبريد. إن لم يُختر يبقى السبب في "المحذوفون" فقط',
            style: TextStyle(fontSize: 12),
          ),
        ),
        const SizedBox(height: 4),
        _reasonField(
          label: _sendReason
              ? 'السبب (سيُرسل إليه)'
              : widget.reasonRequired
                  ? 'السبب'
                  : 'السبب (اختياري)',
        ),
      ]);
    }

    return AlertDialog(
      title: Text(who.isEmpty ? title : '$title: $who'),
      content: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.translucent,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        TextButton(
          onPressed: _continue,
          style: TextButton.styleFrom(foregroundColor: Colors.red),
          child: const Text('استمرار'),
        ),
      ],
    );
  }
}

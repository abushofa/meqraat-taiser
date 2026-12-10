import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';
import '../../core/services/biometric_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _loading = true;
  String? _error;
  String _role = '';
  bool _reminders = true;
  bool _saving = false;

  // للمقرئ: تنبيهات الجلسة لكل طالب على حدة
  List<Map<String, dynamic>> _students = [];
  bool _studentsError = false;
  final Set<int> _savingStudents = {};

  // الدخول بالبصمة (على هذا الجهاز)
  String _email = '';
  String? _bioLabel;
  bool _bioEnabled = false;
  bool _bioSaving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final dio = await ApiClient.getInstance();
      final response = await dio.get('/profile.php');
      final body = response.data;
      if (body is! Map || body['ok'] != true) throw Exception();
      final user = body['data']?['user'] as Map?;
      if (!mounted) return;
      setState(() {
        _role = user?['role']?.toString() ?? '';
        _reminders = user?['session_reminders'] != false;
        _email = user?['email']?.toString() ?? '';
      });
      await _loadBiometric();
      if (_role == 'teacher') await _loadStudents();
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'تعذر تحميل الإعدادات');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setReminders(bool enabled) async {
    if (_saving) return;
    final previous = _reminders;
    setState(() {
      _saving = true;
      _reminders = enabled;
    });

    try {
      final dio = await ApiClient.getInstance();
      final response = await dio.post(
        '/notifications/reminder_setting.php',
        data: {'enabled': enabled},
      );
      final body = response.data;
      if (body is! Map || body['ok'] != true) throw Exception();
    } catch (_) {
      if (!mounted) return;
      setState(() => _reminders = previous);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر حفظ الإعداد، حاول مرة أخرى')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _loadBiometric() async {
    if (!BiometricService.roles.contains(_role) || _email.isEmpty) return;
    final label = await BiometricService.availableLabel();
    final enabled = await BiometricService.enabledEmail() == _email;
    if (!mounted) return;
    setState(() {
      _bioLabel = label;
      _bioEnabled = enabled;
    });
  }

  Future<void> _setBiometric(bool enabled) async {
    if (_bioSaving) return;
    setState(() => _bioSaving = true);
    try {
      if (!enabled) {
        await BiometricService.disable();
        await BiometricService.markDeclined(_email);
        if (mounted) setState(() => _bioEnabled = false);
        return;
      }
      final password = await _askPassword();
      if (password == null || password.isEmpty) return;
      final ok = await BiometricService.enable(_email, password);
      if (!mounted) return;
      setState(() => _bioEnabled = ok);
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('لم يتم التفعيل، حاول مرة أخرى')),
        );
      }
    } finally {
      if (mounted) setState(() => _bioSaving = false);
    }
  }

  /// كلمة المرور تُحفظ مع البصمة؛ إن كانت خاطئة يُطلب كتابتها عند أول دخول بالبصمة
  Future<String?> _askPassword() async {
    final other = await BiometricService.enabledEmail();
    if (!mounted) return null;
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('تفعيل الدخول ب${_bioLabel ?? 'البصمة'}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (other != null && other != _email)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'البصمة مفعّلة حاليًا لحساب ${BiometricService.maskEmail(other)}، '
                  'وستنتقل إلى هذا الحساب.',
                  style: const TextStyle(fontSize: 13, height: 1.5),
                ),
              ),
            TextField(
              controller: controller,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'كلمة المرور الحالية',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (v) => Navigator.of(ctx).pop(v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('متابعة'),
          ),
        ],
      ),
    );
    // بعد انتهاء حركة إغلاق النافذة
    Future.delayed(const Duration(milliseconds: 400), controller.dispose);
    return result;
  }

  Widget _buildBiometricSection() {
    final label = _bioLabel!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsetsDirectional.only(start: 4, bottom: 8),
            child: Text(
              'الأمان',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: Colors.grey,
              ),
            ),
          ),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: Colors.grey.shade200),
            ),
            child: SwitchListTile(
              secondary: Icon(
                label.contains('الوجه') ? Icons.face : Icons.fingerprint,
              ),
              title: Text(
                'الدخول ب$label',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text('بدل كتابة كلمة المرور، على هذا الجهاز'),
              value: _bioEnabled,
              onChanged: _bioSaving ? null : _setBiometric,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _loadStudents() async {
    try {
      final dio = await ApiClient.getInstance();
      final response = await dio.get('/notifications/student_mutes.php');
      final body = response.data;
      if (body is! Map || body['ok'] != true) throw Exception();
      final list = (body['data']?['students'] as List?) ?? [];
      if (!mounted) return;
      setState(() {
        _students = list
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _studentsError = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _studentsError = true);
    }
  }

  Future<void> _setStudentEnabled(int index, bool enabled) async {
    final student = _students[index];
    final id = (student['student_user_id'] as num?)?.toInt() ?? 0;
    if (id <= 0 || _savingStudents.contains(id)) return;
    setState(() {
      _savingStudents.add(id);
      student['enabled'] = enabled;
    });
    try {
      final dio = await ApiClient.getInstance();
      final response = await dio.post(
        '/notifications/student_mutes.php',
        data: {'student_user_id': id, 'enabled': enabled},
      );
      final body = response.data;
      if (body is! Map || body['ok'] != true) throw Exception();
    } catch (_) {
      if (!mounted) return;
      setState(() => student['enabled'] = !enabled);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر حفظ الإعداد، حاول مرة أخرى')),
      );
    } finally {
      if (mounted) setState(() => _savingStudents.remove(id));
    }
  }

  Widget _buildStudentsSection() {
    final Widget content;
    if (_studentsError) {
      content = ListTile(
        title: const Text('تعذر تحميل قائمة الطلاب'),
        trailing: TextButton(
          onPressed: _loadStudents,
          child: const Text('إعادة المحاولة'),
        ),
      );
    } else if (_students.isEmpty) {
      content = const ListTile(title: Text('لا يوجد طلاب معتمدون مرتبطون بك'));
    } else {
      content = Column(
        children: [
          for (var i = 0; i < _students.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            SwitchListTile(
              title: Text(_students[i]['name']?.toString() ?? ''),
              subtitle: (_students[i]['period']?.toString() ?? '').isEmpty
                  ? null
                  : Text('جلسة ${_students[i]['period']}'),
              value: _students[i]['enabled'] != false,
              // عند إيقاف التذكير العام لا معنى لإعداد كل طالب
              onChanged: _savingStudents.contains(
                          (_students[i]['student_user_id'] as num?)?.toInt())
                  ? null
                  : (v) => _setStudentEnabled(i, v),
            ),
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsetsDirectional.only(start: 4, bottom: 4),
          child: Text(
            'تنبيهات الطلاب',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: Colors.grey,
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsetsDirectional.only(start: 4, bottom: 8),
          child: Text(
            'يصلك تنبيه عند حلول وقت الجلسة وعند دخول كل طالب. '
            'أوقف التنبيه عن طالب معيّن فلا يصلك إشعار دخوله ولا يُذكر في تذكير وقت الجلسة. '
            'تنبيهات الطالب نفسه لا تتأثر.',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ),
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.grey.shade200),
          ),
          clipBehavior: Clip.antiAlias,
          child: content,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات'), centerTitle: true),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: _load,
                        child: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_bioLabel != null) _buildBiometricSection(),
                    // المقرئ: لا مفتاح عام، بل مفتاح لكل طالب
                    if (_role == 'teacher')
                      _buildStudentsSection()
                    else ...[
                      const Padding(
                        padding:
                            EdgeInsetsDirectional.only(start: 4, bottom: 8),
                        child: Text(
                          'التنبيهات',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                      ),
                      Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(color: Colors.grey.shade200),
                        ),
                        child: SwitchListTile(
                          secondary: const Icon(Icons.notifications_outlined),
                          title: const Text(
                            'تذكير مواعيد الجلسات',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: const Text('تنبيه عند حلول وقت جلستك'),
                          value: _reminders,
                          onChanged: _saving ? null : _setReminders,
                        ),
                      ),
                    ],
                  ],
                ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';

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
      });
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
              onChanged: !_reminders ||
                      _savingStudents.contains(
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
        const SizedBox(height: 24),
        const Padding(
          padding: EdgeInsetsDirectional.only(start: 4, bottom: 4),
          child: Text(
            'تنبيهات كل طالب',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: Colors.grey,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
          child: Text(
            _reminders
                ? 'أوقف التنبيه عن طالب معيّن: لا يصلك إشعار دخوله، ولا يُذكر في تذكير وقت الجلسة'
                : 'فعّل «تذكير مواعيد الجلسات» أعلاه للتحكم في تنبيهات كل طالب',
            style: const TextStyle(fontSize: 12, color: Colors.grey),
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
                    const Padding(
                      padding: EdgeInsetsDirectional.only(start: 4, bottom: 8),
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
                        subtitle: Text(
                          _role == 'teacher'
                              ? 'تنبيه عند حلول وقت الجلسة وعند دخول كل طالب'
                              : 'تنبيه عند حلول وقت جلستك',
                        ),
                        value: _reminders,
                        onChanged: _saving ? null : _setReminders,
                      ),
                    ),
                    if (_role == 'teacher') _buildStudentsSection(),
                  ],
                ),
    );
  }
}

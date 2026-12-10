import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';
import '../../core/notifications/notification_navigation_service.dart';
import '../../core/services/app_settings_service.dart';
import '../../core/ui/app_snackbar.dart';
import '../auth/login_screen.dart';
import '../about/about_screen.dart';
import '../about/help_screen.dart';
import '../profile/profile_screen.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import '../../core/storage/session_storage.dart';

import 'admin_dashboard_screen.dart';
import 'admin_messages_screen.dart';
import 'admin_accounts_tab_screen.dart';
import 'admin_monitoring_tab_screen.dart';
import '../../core/utils/update_checker.dart';

class AdminHomeShell extends StatefulWidget {
  const AdminHomeShell({super.key});

  @override
  State<AdminHomeShell> createState() => _AdminHomeShellState();
}

class _AdminHomeShellState extends State<AdminHomeShell> {
  int _currentIndex = 0;
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _accountsKey = GlobalKey<AdminAccountsTabScreenState>();

  // حالة درور الإعدادات
  bool _evEnabled = false;
  bool _spEnabled = false;
  bool _evOriginal = false;
  bool _spOriginal = false;
  int _maxSessionDays = 3;
  int _maxSessionDaysOriginal = 3;
  bool _schoolFullEnabled = true;
  bool _schoolFullEnabledOriginal = true;
  int _schoolFullWaitMonths = 2;
  int _schoolFullWaitMonthsOriginal = 2;
  bool _teacherRegEnabled = false;
  bool _teacherRegEnabledOriginal = false;
  bool _studentRegEnabled = true;
  bool _studentRegEnabledOriginal = true;
  int _studentReminderBefore = 5;
  int _studentReminderBeforeOriginal = 5;
  bool _drawerLoading = false;
  // حفظ فوري لكل إعداد (الأرقام بعد توقف الضغط)
  final Map<String, Timer> _saveTimers = {};

  late final List<Widget> _pages = [
    const AdminDashboardScreen(),
    AdminAccountsTabScreen(key: _accountsKey),
    const AdminMonitoringTabScreen(),
    const AdminMessagesScreen(),
  ];

  final List<String> _titles = const [
    'لوحة المشرف',
    'الحسابات',
    'المتابعة',
    'التواصل',
  ];

  @override
  void initState() {
    super.initState();
    NotificationNavigationService.adminTabToOpen.addListener(_onTabRequested);
    Future.delayed(const Duration(seconds: 2), () => UpdateChecker.check());
  }

  @override
  void dispose() {
    NotificationNavigationService.adminTabToOpen.removeListener(
      _onTabRequested,
    );
    for (final t in _saveTimers.values) {
      t.cancel();
    }
    super.dispose();
  }

  // مخطط التحويل: الفهرس القديم (0-8) → (tabIndex, subIndex)
  // 0:dashboard→(0,-), 1:requests→(1,0), 2:assignments→(1,1),
  // 3:manage→(1,2), 4:messages→(3,-), 5:sessions→(2,0),
  // 6:reports→(2,1), 7:directory→(1,3), 8:deleted→(1,4)
  void _onTabRequested() {
    final tab = NotificationNavigationService.adminTabToOpen.value;
    if (tab == null) return;

    const legacyMap = {
      0: (0, -1),
      1: (1, 0),
      2: (1, 1),
      3: (1, 2),
      4: (3, -1),
      5: (2, 0),
      6: (2, 1),
      7: (1, 3),
      8: (1, 4),
    };

    final mapped = legacyMap[tab] ?? (0, -1);
    if (mounted) {
      setState(() => _currentIndex = mapped.$1);
      if (mapped.$2 >= 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _accountsKey.currentState?.jumpToTab(mapped.$2);
        });
      }
    }
    NotificationNavigationService.clearAdminTab();
  }

  Future<void> _logout() async {
    try {
      final dio = await ApiClient.getInstance();
      await dio.post(
        '/logout.php',
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      try {
        await FirebaseMessaging.instance.deleteToken();
      } catch (_) {}
    } catch (_) {}

    await SessionStorage.clear();

    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  void _onMenuSelected(String value) {
    if (value == 'logout') {
      _logout();
    } else if (value == 'help') {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const HelpScreen()),
      );
    } else if (value == 'about') {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AboutScreen()),
      );
    }
  }

  Future<void> _openSettingsDrawer() async {
    setState(() => _drawerLoading = true);
    try {
      final dio = await ApiClient.getInstance();
      final res = await dio.get('/app_settings.php');
      final body = res.data;
      if (body is Map && body['ok'] == true) {
        final data = body['data'] as Map? ?? {};
        setState(() {
          _evEnabled = data['email_verification_enabled'] == true;
          _spEnabled = data['strong_password_enabled'] == true;
          _maxSessionDays = (data['max_session_days'] as num?)?.toInt() ?? 3;
          _schoolFullEnabled = data['school_full_enabled'] == true;
          _schoolFullWaitMonths =
              (data['school_full_wait_months'] as num?)?.toInt() ?? 2;
          _teacherRegEnabled = data['teacher_registration_enabled'] == true;
          _studentRegEnabled = data['student_registration_enabled'] != false;
          _studentReminderBefore =
              (data['reminder_student_before_minutes'] as num?)?.toInt() ?? 5;
          _evOriginal = _evEnabled;
          _spOriginal = _spEnabled;
          _maxSessionDaysOriginal = _maxSessionDays;
          _schoolFullEnabledOriginal = _schoolFullEnabled;
          _schoolFullWaitMonthsOriginal = _schoolFullWaitMonths;
          _teacherRegEnabledOriginal = _teacherRegEnabled;
          _studentRegEnabledOriginal = _studentRegEnabled;
          _studentReminderBeforeOriginal = _studentReminderBefore;
        });
      }
    } catch (_) {}
    setState(() => _drawerLoading = false);
    _scaffoldKey.currentState?.openDrawer();
  }

  void _setBool(
    String key,
    bool v,
    void Function(bool) set,
    bool Function() saved,
    void Function(bool) setSaved,
  ) {
    setState(() => set(v));
    _autoSave(key, v, onSaved: () => setSaved(v), revert: () => set(saved()));
  }

  void _stepInt(
    String key,
    int delta,
    int Function() get,
    void Function(int) set,
    int Function() saved,
    void Function(int) setSaved,
  ) {
    setState(() => set(get() + delta));
    final v = get();
    _autoSave(
      key,
      v,
      debounce: true,
      onSaved: () => setSaved(v),
      revert: () => set(saved()),
    );
  }

  /// يحفظ إعدادًا واحدًا على السيرفر؛ عند الفشل يعود المفتاح لآخر قيمة محفوظة.
  void _autoSave(
    String key,
    Object value, {
    required VoidCallback onSaved,
    required VoidCallback revert,
    bool debounce = false,
  }) {
    _saveTimers.remove(key)?.cancel();
    Future<void> send() async {
      try {
        final dio = await ApiClient.getInstance();
        final res = await dio.post('/admin/settings.php', data: {key: value});
        final body = res.data;
        if (body is! Map || body['ok'] != true) throw Exception();
        onSaved();
        AppSettingsService.reset();
        if (mounted) AppSnackBar.success(context, 'تم الحفظ');
      } catch (e) {
        if (!mounted) return;
        setState(revert);
        final msg = e is DioException && e.response?.data is Map
            ? e.response!.data['message']?.toString()
            : null;
        AppSnackBar.error(context, 'لم يُحفظ: ${msg ?? 'فشل الاتصال'}');
      }
    }

    if (debounce) {
      _saveTimers[key] = Timer(const Duration(milliseconds: 700), send);
    } else {
      send();
    }
  }

  Widget _buildSettingsDrawer() {
    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  const Icon(Icons.settings_outlined, color: Colors.teal),
                  const SizedBox(width: 8),
                  const Text(
                    'الإعدادات',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => _scaffoldKey.currentState?.closeDrawer(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (_drawerLoading)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        children: [
                          SwitchListTile(
                            value: _evEnabled,
                            onChanged: (v) => _setBool(
                              'email_verification_enabled',
                              v,
                              (x) => _evEnabled = x,
                              () => _evOriginal,
                              (x) => _evOriginal = x,
                            ),
                            title: const Text('التحقق من البريد الإلكتروني'),
                            subtitle: const Text(
                              'إرسال كود تحقق عند التسجيل',
                              style: TextStyle(fontSize: 12),
                            ),
                            secondary: const Icon(
                              Icons.mark_email_read_outlined,
                              color: Colors.teal,
                            ),
                            activeThumbColor: Colors.teal,
                          ),
                          const Divider(height: 1),
                          SwitchListTile(
                            value: _spEnabled,
                            onChanged: (v) => _setBool(
                              'strong_password_enabled',
                              v,
                              (x) => _spEnabled = x,
                              () => _spOriginal,
                              (x) => _spOriginal = x,
                            ),
                            title: const Text('كلمة المرور القوية'),
                            subtitle: const Text(
                              '8 أحرف + حرف كبير + رقم',
                              style: TextStyle(fontSize: 12),
                            ),
                            secondary: const Icon(
                              Icons.lock_outlined,
                              color: Colors.teal,
                            ),
                            activeThumbColor: Colors.teal,
                          ),
                          const Divider(height: 1),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.calendar_month_outlined,
                                  color: Colors.teal,
                                ),
                                const SizedBox(width: 12),
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('أيام الجلسات الأسبوعية'),
                                      Text(
                                        'الحد الأقصى لأيام الطالب (1–5)',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.grey,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.remove_circle_outline),
                                  color: _maxSessionDays > 1
                                      ? Colors.teal
                                      : Colors.grey,
                                  onPressed: _maxSessionDays > 1
                                      ? () => _stepInt(
                                          'max_session_days',
                                          -1,
                                          () => _maxSessionDays,
                                          (x) => _maxSessionDays = x,
                                          () => _maxSessionDaysOriginal,
                                          (x) => _maxSessionDaysOriginal = x,
                                        )
                                      : null,
                                ),
                                Text(
                                  '$_maxSessionDays',
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.add_circle_outline),
                                  color: _maxSessionDays < 5
                                      ? Colors.teal
                                      : Colors.grey,
                                  onPressed: _maxSessionDays < 5
                                      ? () => _stepInt(
                                          'max_session_days',
                                          1,
                                          () => _maxSessionDays,
                                          (x) => _maxSessionDays = x,
                                          () => _maxSessionDaysOriginal,
                                          (x) => _maxSessionDaysOriginal = x,
                                        )
                                      : null,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        children: [
                          SwitchListTile(
                            value: _schoolFullEnabled,
                            onChanged: (v) => _setBool(
                              'school_full_enabled',
                              v,
                              (x) => _schoolFullEnabled = x,
                              () => _schoolFullEnabledOriginal,
                              (x) => _schoolFullEnabledOriginal = x,
                            ),
                            title: const Text('تنبيه امتلاء المقرأة'),
                            subtitle: const Text(
                              'إظهار تنبيه بامتلاء المقرأة عند بدء تسجيل طالب جديد',
                              style: TextStyle(fontSize: 12),
                            ),
                            secondary: const Icon(
                              Icons.hourglass_top,
                              color: Colors.teal,
                            ),
                            activeThumbColor: Colors.teal,
                          ),
                          const Divider(height: 1),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.calendar_today_outlined,
                                  color: Colors.teal,
                                ),
                                const SizedBox(width: 12),
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('مدة الانتظار (بالأشهر)'),
                                      Text(
                                        'تُستخدم لوضع الطالب مباشرة في قائمة الانتظار (1–12)',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.grey,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.remove_circle_outline),
                                  color:
                                      _schoolFullEnabled &&
                                          _schoolFullWaitMonths > 1
                                      ? Colors.teal
                                      : Colors.grey,
                                  onPressed:
                                      _schoolFullEnabled &&
                                          _schoolFullWaitMonths > 1
                                      ? () => _stepInt(
                                          'school_full_wait_months',
                                          -1,
                                          () => _schoolFullWaitMonths,
                                          (x) => _schoolFullWaitMonths = x,
                                          () => _schoolFullWaitMonthsOriginal,
                                          (x) =>
                                              _schoolFullWaitMonthsOriginal = x,
                                        )
                                      : null,
                                ),
                                Text(
                                  '$_schoolFullWaitMonths',
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.add_circle_outline),
                                  color:
                                      _schoolFullEnabled &&
                                          _schoolFullWaitMonths < 12
                                      ? Colors.teal
                                      : Colors.grey,
                                  onPressed:
                                      _schoolFullEnabled &&
                                          _schoolFullWaitMonths < 12
                                      ? () => _stepInt(
                                          'school_full_wait_months',
                                          1,
                                          () => _schoolFullWaitMonths,
                                          (x) => _schoolFullWaitMonths = x,
                                          () => _schoolFullWaitMonthsOriginal,
                                          (x) =>
                                              _schoolFullWaitMonthsOriginal = x,
                                        )
                                      : null,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.alarm_outlined,
                              color: Colors.teal,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('تذكير الطالب قبل الجلسة'),
                                  Text(
                                    _studentReminderBefore == 0
                                        ? 'عند بدء الجلسة (0–15 دقيقة)'
                                        : 'بالدقائق قبل بدء الجلسة (0–15)',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.remove_circle_outline),
                              color: _studentReminderBefore > 0
                                  ? Colors.teal
                                  : Colors.grey,
                              onPressed: _studentReminderBefore > 0
                                  ? () => _stepInt(
                                      'reminder_student_before_minutes',
                                      -1,
                                      () => _studentReminderBefore,
                                      (x) => _studentReminderBefore = x,
                                      () => _studentReminderBeforeOriginal,
                                      (x) => _studentReminderBeforeOriginal = x,
                                    )
                                  : null,
                            ),
                            Text(
                              '$_studentReminderBefore',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.add_circle_outline),
                              color: _studentReminderBefore < 15
                                  ? Colors.teal
                                  : Colors.grey,
                              onPressed: _studentReminderBefore < 15
                                  ? () => _stepInt(
                                      'reminder_student_before_minutes',
                                      1,
                                      () => _studentReminderBefore,
                                      (x) => _studentReminderBefore = x,
                                      () => _studentReminderBeforeOriginal,
                                      (x) => _studentReminderBeforeOriginal = x,
                                    )
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SwitchListTile(
                        value: _studentRegEnabled,
                        onChanged: (v) => _setBool(
                          'student_registration_enabled',
                          v,
                          (x) => _studentRegEnabled = x,
                          () => _studentRegEnabledOriginal,
                          (x) => _studentRegEnabledOriginal = x,
                        ),
                        title: const Text('تسجيل الطلاب'),
                        subtitle: const Text(
                          'عند الإيقاف تظهر رسالة: المقرأة ممتلئة الآن',
                          style: TextStyle(fontSize: 12),
                        ),
                        secondary: const Icon(
                          Icons.school_outlined,
                          color: Colors.teal,
                        ),
                        activeThumbColor: Colors.teal,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Card(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SwitchListTile(
                        value: _teacherRegEnabled,
                        onChanged: (v) => _setBool(
                          'teacher_registration_enabled',
                          v,
                          (x) => _teacherRegEnabled = x,
                          () => _teacherRegEnabledOriginal,
                          (x) => _teacherRegEnabledOriginal = x,
                        ),
                        title: const Text('تسجيل المُقرئين'),
                        subtitle: const Text(
                          'السماح بإرسال طلبات تسجيل مُقرئين جدد',
                          style: TextStyle(fontSize: 12),
                        ),
                        secondary: const Icon(
                          Icons.record_voice_over_outlined,
                          color: Colors.teal,
                        ),
                        activeThumbColor: Colors.teal,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Text(
                        'تُحفظ التغييرات تلقائيًا عند تغيير أي إعداد.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ),
                    OutlinedButton(
                      onPressed: () => _scaffoldKey.currentState?.closeDrawer(),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(double.infinity, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('عودة'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      drawer: _buildSettingsDrawer(),
      drawerEnableOpenDragGesture: false,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: IconButton(
          icon: const Icon(Icons.settings_outlined),
          tooltip: 'الإعدادات',
          onPressed: _openSettingsDrawer,
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_titles[_currentIndex]),
            const SizedBox(width: 10),
            GestureDetector(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ProfileScreen()),
              ),
              child: const CircleAvatar(
                radius: 17,
                backgroundColor: Color(0xFF0F766E),
                child: Icon(Icons.person, size: 20, color: Colors.white),
              ),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          PopupMenuButton<String>(
            tooltip: 'المزيد',
            onSelected: _onMenuSelected,
            offset: const Offset(0, 48),
            itemBuilder: (context) => const [
              PopupMenuItem<String>(
                value: 'help',
                child: Row(
                  children: [
                    Icon(Icons.help_outline),
                    SizedBox(width: 10),
                    Text('مساعدة'),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'about',
                child: Row(
                  children: [
                    Icon(Icons.info_outline),
                    SizedBox(width: 10),
                    Text('حول التطبيق'),
                  ],
                ),
              ),
              PopupMenuDivider(),
              PopupMenuItem<String>(
                value: 'logout',
                child: Row(
                  children: [
                    Icon(Icons.logout, color: Colors.red),
                    SizedBox(width: 10),
                    Text('تسجيل الخروج'),
                  ],
                ),
              ),
            ],
            child: const Padding(
              padding: EdgeInsetsDirectional.only(end: 12),
              child: Icon(Icons.more_vert),
            ),
          ),
        ],
      ),
      body: IndexedStack(index: _currentIndex, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (index) => setState(() => _currentIndex = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'الرئيسية',
          ),
          NavigationDestination(
            icon: Icon(Icons.manage_accounts_outlined),
            selectedIcon: Icon(Icons.manage_accounts),
            label: 'الحسابات',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart),
            label: 'المتابعة',
          ),
          NavigationDestination(
            icon: Icon(Icons.mail_outline),
            selectedIcon: Icon(Icons.mail),
            label: 'التواصل',
          ),
        ],
      ),
    );
  }
}

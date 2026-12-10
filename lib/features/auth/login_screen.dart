import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';

import '../../core/network/api_client.dart';
import '../../core/services/app_settings_service.dart';
import '../../core/widgets/app_dialogs.dart';
import '../student/student_home_shell.dart';
import '../teacher/teacher_home_shell.dart';
import '../admin/admin_home_shell.dart';
import 'student_register_screen.dart';
import 'teacher_register_screen.dart';
import 'verify_email_screen.dart';
import '../../core/storage/session_storage.dart';
import '../../core/notifications/push_notification_service.dart';
import '../../core/utils/device_info_helper.dart';
import '../../core/utils/update_checker.dart';
import '../../core/utils/battery_optimization_helper.dart';
import '../../core/services/biometric_service.dart';
import '../profile/account_security_screens.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with TickerProviderStateMixin {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _loading = false;
  bool _checkingSchoolFull = false;
  String? _error;
  String? _success;

  // الدخول بالبصمة
  String? _bioLabel; // «بصمة الوجه» / «بصمة الإصبع» / «البصمة»، null = غير متاح
  String? _bioEmail; // البريد المفعّلة له البصمة على هذا الجهاز
  bool _viaBiometric = false; // الدخول الجاري بدأ من البصمة لا من الكتابة
  late final Future<void> _staleCleared;
  // نافذة البصمة تلقائيًا عند أول فتح للتطبيق فقط (لا بعد تسجيل الخروج)
  static bool _autoPromptDone = false;

  late final AnimationController _introController;
  late final Animation<double> _fadeAnim;
  late final Animation<double> _scaleAnim;
  late final Animation<Offset> _slideAnim;

  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnim;

  @override
  void initState() {
    super.initState();

    _introController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    );

    _fadeAnim = CurvedAnimation(
      parent: _introController,
      curve: Curves.easeOut,
    );

    _scaleAnim = Tween<double>(begin: 0.72, end: 1.0).animate(
      CurvedAnimation(parent: _introController, curve: Curves.easeOutBack),
    );

    _slideAnim = Tween<Offset>(begin: const Offset(0, 0.08), end: Offset.zero)
        .animate(
          CurvedAnimation(parent: _introController, curve: Curves.easeOutCubic),
        );

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );

    _pulseAnim = Tween<double>(begin: 1.0, end: 1.045).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    Future.delayed(const Duration(milliseconds: 120), () async {
      if (!mounted) return;
      await _introController.forward();
      if (!mounted) return;
      _pulseController.repeat(reverse: true);
    });

    // إذا كانت هناك جلسة سابقة لم تُغلق بشكل صحيح، امسح الـ token من السيرفر
    // حتى لا يُمنع المستخدم من الدخول على جهاز آخر لاحقاً
    _staleCleared = _clearStaleSession();
    _initBiometric();

    // قبل أن يملأ أحد نموذج الدخول أو التسجيل بنسخة قديمة
    Future.delayed(const Duration(seconds: 1), () => UpdateChecker.check());
  }

  Future<void> _clearStaleSession() async {
    final wasLoggedIn = await SessionStorage.isLoggedIn();
    if (!wasLoggedIn) return;
    await SessionStorage.clear();
    try {
      final dio = await ApiClient.getInstance();
      await dio.post(
        '/logout.php',
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
    } catch (_) {}
  }

  Future<void> _initBiometric() async {
    final label = await BiometricService.availableLabel();
    final email = label == null ? null : await BiometricService.enabledEmail();
    if (!mounted) return;
    setState(() {
      _bioLabel = label;
      _bioEmail = email;
    });
    if (email == null) return;
    if (_emailController.text.isEmpty) _emailController.text = email;
    if (!_autoPromptDone) {
      _autoPromptDone = true;
      // بعد ظهور الصفحة، حتى لا تغطي النافذة حركة الشعار
      await Future.delayed(const Duration(milliseconds: 700));
      if (mounted && !_loading) _biometricLogin();
    }
  }

  Future<void> _biometricLogin() async {
    if (_loading) return;
    final creds = await BiometricService.unlock();
    if (creds == null || !mounted) return;
    _emailController.text = creds.email;
    _passwordController.text = creds.password;
    _viaBiometric = true;
    await _login();
  }

  Future<void> _openForgotPassword() async {
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ForgotPasswordScreen(
          initialEmail: _emailController.text.trim(),
        ),
      ),
    );
    if (message == null || !mounted) return;
    _passwordController.clear();
    setState(() {
      _success = message;
      _error = null;
    });
  }

  /// دخول بكتابة كلمة المرور (الزر أو Enter)
  void _manualLogin() {
    _viaBiometric = false;
    _login();
  }

  /// بعد دخول ناجح بكلمة المرور: عرض تفعيل البصمة مرة واحدة، أو تحديث المحفوظ
  Future<void> _afterPasswordLogin(
    String email,
    String password,
    String? role,
  ) async {
    if (_viaBiometric) return;
    if (!await BiometricService.shouldOffer(email, role)) {
      await BiometricService.refreshPassword(email, password);
      return;
    }
    if (!mounted) return;
    final label = _bioLabel ?? 'البصمة';
    // مفعّلة لحساب آخر على هذا الجهاز؟ التفعيل هنا ينقلها
    final other = await BiometricService.enabledEmail();
    if (!mounted) return;
    final moveNote = other != null && other != email
        ? '\n\nالبصمة مفعّلة حاليًا لحساب ${BiometricService.maskEmail(other)}، '
            'وستنتقل إلى هذا الحساب.'
        : '';
    // «ليس الآن» يعيد السؤال في الدخول القادم؛ «لا تسألني مجددًا» يوقفه (يبقى التفعيل من الإعدادات)
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          label.contains('الوجه') ? Icons.face : Icons.fingerprint,
          color: Colors.teal,
          size: 40,
        ),
        title: Text('الدخول ب$label'),
        content: Text(
          'هل تريد الدخول في المرات القادمة ب$label بدل كتابة كلمة المرور؟\n\n'
          'تُحفظ بيانات الدخول مشفّرة على هذا الجهاز فقط، ويمكنك إيقاف ذلك من الإعدادات.'
          '$moveNote',
          style: const TextStyle(height: 1.6),
        ),
        actionsOverflowDirection: VerticalDirection.up,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('never'),
            child: const Text('لا تسألني مجددًا'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('later'),
            child: const Text('ليس الآن'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('enable'),
            child: const Text('تفعيل'),
          ),
        ],
      ),
    );
    if (choice == 'enable') {
      await BiometricService.enable(email, password);
    } else if (choice == 'never') {
      await BiometricService.markDeclined(email);
    }
  }

  Future<void> _login({bool force = false}) async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      setState(() {
        _error = 'أدخل البريد الإلكتروني وكلمة المرور';
        _success = null;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      _success = null;
    });

    // لا يسبق الدخولُ الجديد خروجَ الجلسة القديمة (وإلا يمسح logout الرمز الجديد)
    await _staleCleared;

    final deviceName = await DeviceInfoHelper.getDeviceName();
    final deviceId = await DeviceInfoHelper.getDeviceId();

    try {
      final dio = await ApiClient.getInstance();

      final response = await dio.post(
        '/login.php',
        data: {
          'email': email,
          'password': password,
          'device_name': deviceName,
          'device_id': deviceId,
          if (force) 'force': true,
        },
      );

      final data = response.data;

      if (data is Map && data['ok'] == true) {
        final user = data['data']?['user'];
        final role = user?['role'];
        await SessionStorage.setLoggedIn(true);
        PushNotificationService.registerTokenAfterLogin();

        if (!mounted) return;

        await BatteryOptimizationHelper.checkAndPrompt(context);
        if (!mounted) return;

        await _afterPasswordLogin(email, password, role?.toString());
        if (!mounted) return;

        if (role == 'student') {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const StudentHomeShell()),
          );
        } else if (role == 'teacher') {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const TeacherHomeShell()),
          );
        } else if (role == 'admin') {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const AdminHomeShell()),
          );
        } else {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => RoleHomeScreen(role: role?.toString() ?? ''),
            ),
          );
        }

        // إشعار فُتح به التطبيق قبل الدخول ← افتح مكانه بعد ظهور الصفحة الرئيسية
        final r = role?.toString();
        Future.delayed(
          const Duration(milliseconds: 500),
          () => PushNotificationService.applyPendingAfterLogin(r),
        );
      } else {
        setState(() {
          _error =
              (data is Map ? data['message'] : null)?.toString() ??
              'فشل تسجيل الدخول';
        });
      }
    } on DioException catch (e) {
      String message = 'فشل الاتصال بالخادم';

      // مسجّل على جهاز آخر
      if (e.response?.statusCode == 409 &&
          e.response?.data is Map &&
          e.response!.data['error']?['already_logged_in'] == true) {
        final otherDevice =
            e.response!.data['error']?['device_name']?.toString() ??
            'جهاز غير معروف';
        if (mounted) {
          setState(() => _loading = false);
          _showAlreadyLoggedInDialog(otherDevice);
        }
        return;
      }

      // الحساب لم يُكمل التحقق من البريد الإلكتروني بعد
      if (e.response?.statusCode == 403 &&
          e.response?.data is Map &&
          e.response!.data['error']?['needs_verification'] == true) {
        final errorData = e.response!.data['error'] as Map;
        final userId = errorData['user_id'] as int? ?? 0;
        final verifyEmail = errorData['email']?.toString() ?? email;
        final verifyName = errorData['name']?.toString() ?? '';
        if (mounted) {
          setState(() => _loading = false);
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => VerifyEmailScreen(
                userId: userId,
                email: verifyEmail,
                name: verifyName,
              ),
            ),
          );
        }
        return;
      }

      if (e.response?.statusCode == 401 && _viaBiometric) {
        // غالبًا تغيّرت كلمة المرور: أوقف البصمة واطلب الكتابة مرة واحدة
        await BiometricService.disable();
        _passwordController.clear();
        _viaBiometric = false;
        if (mounted) setState(() => _bioEmail = null);
        message =
            'تعذّر الدخول بالبصمة، ربما تغيّرت كلمة المرور. '
            'أدخلها مرة واحدة ليُعرض عليك تفعيل البصمة من جديد.';
      } else if (e.response?.statusCode == 401) {
        message = 'بيانات الدخول غير صحيحة';
      } else if (e.response?.data is Map) {
        message = e.response?.data['message']?.toString() ?? message;
      } else if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout) {
        message = 'انتهت مهلة الاتصال، حاول مرة أخرى';
      } else if (e.type == DioExceptionType.connectionError) {
        message = 'تحقق من الاتصال بالإنترنت';
      } else if (e.type == DioExceptionType.badCertificate) {
        message = 'تعذر التحقق من أمان الاتصال';
      } else if (e.type == DioExceptionType.cancel) {
        message = 'تم إلغاء الطلب';
      }

      if (mounted) {
        setState(() {
          _error = message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'حدث خطأ غير متوقع';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  void _showAlreadyLoggedInDialog(String otherDevice) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('أنت مسجّل الدخول بالفعل'),
        content: Text(
          'تم تسجيل دخولك مسبقاً على:\n\n$otherDevice\n\nهل تريد تسجيل الخروج منه والدخول من هذا الجهاز؟',
          style: const TextStyle(height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _login(force: true);
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.teal),
            child: const Text(
              'ادخل من هنا',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  String _waitMonthsText(int months) {
    final String word;
    if (months == 1) {
      word = 'شهر';
    } else if (months == 2) {
      word = 'شهران';
    } else if (months <= 10) {
      word = '$months أشهر';
    } else {
      word = '$months شهر';
    }
    return '$word أو يزيد';
  }

  /// [test]: ضغطة مطوّلة — تفتح النموذج والتسجيل متوقف؛ السيرفر يقبل فقط بريد التجربة
  /// (settings.registration_test_emails)، وغيره يُرفض برسالة الامتلاء نفسها.
  Future<void> _goToStudentRegister({bool test = false}) async {
    // تسجيل جديد: إشعار الحساب السابق (رفض/حذف/تذكير) لم يعد يخصه
    PushNotificationService.pending.value = null;
    setState(() => _checkingSchoolFull = true);
    await AppSettingsService.load();
    if (!mounted) return;
    setState(() => _checkingSchoolFull = false);

    if (!test && !AppSettingsService.studentRegistrationEnabled) {
      await AppDialogs.showInfo(
        context: context,
        title: 'التسجيل كطالب',
        message: 'المقرأة ممتلئة الآن وسيفتح باب التسجيل عند توفر أماكن شاغرة.',
        icon: Icons.hourglass_top,
        iconColor: Colors.orange,
      );
      return;
    }

    if (!test && AppSettingsService.schoolFullEnabled) {
      final months = AppSettingsService.schoolFullWaitMonths;
      final continueAnyway = await AppDialogs.showConfirm(
        context: context,
        title: 'تنبيه',
        message:
            'المقرأة الآن ممتلئة بالكامل، ومدة الانتظار قد تصل إلى ${_waitMonthsText(months)}.',
        confirmText: 'استمرار',
        cancelText: 'توقف',
        icon: Icons.hourglass_top,
        iconColor: Colors.orange,
        cancelIsPrimary: true,
      );
      if (!mounted || !continueAnyway) return;
    }

    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const StudentRegisterScreen()),
    );

    if (!mounted) return;

    if (result != null && result.trim().isNotEmpty) {
      setState(() {
        _success = result;
        _error = null;
      });
    }
  }

  Future<void> _goToTeacherRegister({bool test = false}) async {
    // تسجيل جديد: إشعار الحساب السابق (رفض/حذف/تذكير) لم يعد يخصه
    PushNotificationService.pending.value = null;
    setState(() => _checkingSchoolFull = true);
    await AppSettingsService.load();
    if (!mounted) return;
    setState(() => _checkingSchoolFull = false);

    if (!test && !AppSettingsService.teacherRegistrationEnabled) {
      await AppDialogs.showInfo(
        context: context,
        title: 'التسجيل كمُقرئ',
        message: 'استقبال طلبات التسجيل كمُقرئ متوقف حاليًا.',
      );
      return;
    }

    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const TeacherRegisterScreen()),
    );

    if (!mounted) return;

    if (result != null && result.trim().isNotEmpty) {
      setState(() {
        _success = result;
        _error = null;
      });
    }
  }

  /// ضغطة مطوّلة 3 ثوانٍ على زر التسجيل ← فتح النموذج للتجربة (اهتزاز خفيف عند التفعيل)
  Widget _testPress(VoidCallback onTest, Widget child) {
    return RawGestureDetector(
      gestures: {
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              () => LongPressGestureRecognizer(
                duration: const Duration(seconds: 3),
              ),
              (r) => r.onLongPress = () {
                if (_loading || _checkingSchoolFull) return;
                HapticFeedback.mediumImpact();
                onTest();
              },
            ),
      },
      child: child,
    );
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _introController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isSmall = MediaQuery.of(context).size.width < 390;
    final logoOuter = isSmall ? 92.0 : 104.0;
    final logoInner = isSmall ? 66.0 : 74.0;

    return Scaffold(
      appBar: AppBar(title: const Text('تسجيل الدخول'), centerTitle: true),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: FadeTransition(
                  opacity: _fadeAnim,
                  child: SlideTransition(
                    position: _slideAnim,
                    child: Column(
                      children: [
                        const SizedBox(height: 6),

                        AnimatedBuilder(
                          animation: Listenable.merge([
                            _introController,
                            _pulseController,
                          ]),
                          builder: (context, child) {
                            return Transform.scale(
                              scale: _scaleAnim.value * _pulseAnim.value,
                              child: child,
                            );
                          },
                          child: Container(
                            width: logoOuter,
                            height: logoOuter,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFFF1F5F9),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(
                                    0xFF0F766E,
                                  ).withValues(alpha: 0.10),
                                  blurRadius: 18,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                              border: Border.all(
                                color: const Color(
                                  0xFF0F766E,
                                ).withValues(alpha: 0.08),
                              ),
                            ),
                            child: Center(
                              child: Image.asset(
                                'assets/images/logo.png',
                                width: logoInner,
                                height: logoInner,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 18),

                        Text(
                          'مقرأة التيسير الإلكترونية',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: isSmall ? 20 : 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),

                        const SizedBox(height: 8),

                        const Text(
                          'سجل الدخول للمتابعة',
                          style: TextStyle(
                            color: Color(0xFF374151),
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                          textAlign: TextAlign.center,
                        ),

                        const SizedBox(height: 24),

                        // إشعار ضغطه المستخدم والتطبيق مغلق: يُعرض هنا حتى لا يضيع
                        ValueListenableBuilder<PendingNotification?>(
                          valueListenable: PushNotificationService.pending,
                          builder: (context, p, _) {
                            if (p == null || p.isStale) {
                              return const SizedBox.shrink();
                            }
                            return Container(
                              width: double.infinity,
                              margin: const EdgeInsets.only(bottom: 16),
                              padding: const EdgeInsets.fromLTRB(12, 10, 4, 12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF7E6),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: const Color(0xFFF5C26B),
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Padding(
                                    padding: EdgeInsets.only(top: 2),
                                    child: Icon(
                                      Icons.notifications_active,
                                      color: Color(0xFFB7791F),
                                      size: 22,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          p.title,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 15,
                                          ),
                                        ),
                                        if (p.body.isNotEmpty) ...[
                                          const SizedBox(height: 4),
                                          Text(
                                            p.body,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              height: 1.5,
                                            ),
                                          ),
                                        ],
                                        if (p.data['type'] !=
                                            'account_end') ...[
                                          const SizedBox(height: 6),
                                          const Text(
                                            'سجّل الدخول لفتحه',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: Color(0xFF6B7280),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'إخفاء',
                                    icon: const Icon(Icons.close, size: 18),
                                    onPressed: () =>
                                        PushNotificationService.pending.value =
                                            null,
                                  ),
                                ],
                              ),
                            );
                          },
                        ),

                        TextField(
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(
                            labelText: 'البريد الإلكتروني',
                            border: OutlineInputBorder(),
                          ),
                        ),

                        const SizedBox(height: 12),

                        TextField(
                          controller: _passwordController,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'كلمة المرور',
                            border: OutlineInputBorder(),
                          ),
                          onSubmitted: (_) {
                            if (!_loading) {
                              _manualLogin();
                            }
                          },
                        ),

                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: TextButton(
                            onPressed: _loading ? null : _openForgotPassword,
                            child: const Text('نسيت كلمة المرور؟'),
                          ),
                        ),

                        const SizedBox(height: 4),

                        if (_error != null)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: Colors.red.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.red.shade200),
                            ),
                            child: Text(
                              _error!,
                              style: TextStyle(color: Colors.red.shade700),
                            ),
                          ),

                        if (_success != null)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: Colors.green.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.green.shade200),
                            ),
                            child: Text(
                              _success!,
                              style: TextStyle(color: Colors.green.shade700),
                            ),
                          ),

                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: (_loading || _checkingSchoolFull)
                                ? null
                                : _manualLogin,
                            child: _loading
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Text('دخول'),
                          ),
                        ),

                        if (_bioLabel != null && _bioEmail != null) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: (_loading || _checkingSchoolFull)
                                  ? null
                                  : _biometricLogin,
                              icon: Icon(
                                _bioLabel!.contains('الوجه')
                                    ? Icons.face
                                    : Icons.fingerprint,
                              ),
                              // البصمة لحساب واحد على الجهاز: يظهر أيّ حساب ستفتح
                              label: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('الدخول ب$_bioLabel'),
                                  Text(
                                    BiometricService.maskEmail(_bioEmail!),
                                    textDirection: TextDirection.ltr,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF6B7280),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],

                        const SizedBox(height: 18),
                        const Divider(),
                        const SizedBox(height: 8),

                        const Text(
                          'ليس لديك حساب؟',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),

                        const SizedBox(height: 12),

                        SizedBox(
                          width: double.infinity,
                          // للتجربة والتسجيل متوقف (بريد التجربة فقط): ضغطة 3 ثوانٍ
                          child: _testPress(
                            () => _goToStudentRegister(test: true),
                            OutlinedButton.icon(
                              onPressed: (_loading || _checkingSchoolFull)
                                  ? null
                                  : _goToStudentRegister,
                              icon: _checkingSchoolFull
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.school_outlined),
                              label: const Text('تسجيل طالب جديد'),
                            ),
                          ),
                        ),

                        const SizedBox(height: 10),

                        SizedBox(
                          width: double.infinity,
                          child: _testPress(
                            () => _goToTeacherRegister(test: true),
                            OutlinedButton.icon(
                              onPressed: (_loading || _checkingSchoolFull)
                                  ? null
                                  : _goToTeacherRegister,
                              icon: const Icon(
                                Icons.record_voice_over_outlined,
                              ),
                              label: const Text('التسجيل كمُقرئ'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class RoleHomeScreen extends StatelessWidget {
  final String role;

  const RoleHomeScreen({super.key, required this.role});

  @override
  Widget build(BuildContext context) {
    String title = 'غير معروف';

    if (role == 'student') {
      title = 'لوحة الطالب';
    } else if (role == 'teacher') {
      title = 'لوحة المُقرئ';
    } else if (role == 'admin') {
      title = 'لوحة المشرف';
    }

    return Scaffold(
      appBar: AppBar(title: Text(title), centerTitle: true),
      body: Center(
        child: Text(
          'تم تسجيل الدخول بنجاح\nالدور: $role',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20),
        ),
      ),
    );
  }
}

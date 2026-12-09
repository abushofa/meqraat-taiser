import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../core/network/api_client.dart';
import '../../core/services/app_settings_service.dart';
import '../../core/services/biometric_service.dart';
import '../../core/ui/app_snackbar.dart';

// تغيير كلمة المرور، تغيير البريد، نسيت كلمة المرور
// السيرفر يطلب كلمة المرور الحالية دائمًا؛ مع البصمة يقرؤها التطبيق من الخزنة بعدها.

String _serverMessage(Object e, [String fallback = 'فشل الاتصال بالخادم']) {
  if (e is DioException && e.response?.data is Map) {
    return e.response!.data['message']?.toString() ?? fallback;
  }
  return fallback;
}

bool _errorFlag(Object e, String key) =>
    e is DioException &&
    e.response?.data is Map &&
    e.response!.data['error'] is Map &&
    e.response!.data['error'][key] == true;

/// نفس قواعد التسجيل
String? _validateNewPassword(String? v) {
  if (v == null || v.isEmpty) return 'أدخل كلمة المرور الجديدة';
  if (AppSettingsService.strongPasswordEnabled) {
    if (v.length < 8) return 'كلمة المرور يجب أن تكون 8 أحرف على الأقل';
    if (!v.contains(RegExp(r'[A-Z]'))) return 'أضف حرفاً كبيراً (A-Z)';
    if (!v.contains(RegExp(r'[a-z]'))) return 'أضف حرفاً صغيراً (a-z)';
    if (!v.contains(RegExp(r'[0-9]'))) return 'أضف رقماً (0-9)';
  } else if (v.length < 6) {
    return 'كلمة المرور يجب أن تكون 6 أحرف على الأقل';
  }
  return null;
}

InputDecoration _deco(String label, {String? helper}) => InputDecoration(
      labelText: label,
      helperText: helper,
      helperMaxLines: 3,
      border: const OutlineInputBorder(),
    );

Widget _submitButton({
  required bool busy,
  required VoidCallback onPressed,
  required String label,
}) {
  return SizedBox(
    width: double.infinity,
    child: ElevatedButton(
      onPressed: busy ? null : onPressed,
      child: busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(label),
    ),
  );
}

/// إن كانت البصمة مفعّلة لهذا البريد: نافذة البصمة ← كلمة المرور المحفوظة.
/// null = غير مفعّلة أو أُلغيت.
Future<String?> _passwordFromBiometric(String email, String reason) async {
  final creds = await BiometricService.unlock(reason: reason);
  if (creds == null || creds.email != email) return null;
  return creds.password;
}

/* ============================================================
   تغيير كلمة المرور
   ============================================================ */

class ChangePasswordScreen extends StatefulWidget {
  final String email;
  const ChangePasswordScreen({super.key, required this.email});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();

  bool _bio = false; // البصمة بدل كلمة المرور الحالية
  String _bioLabel = 'البصمة';
  bool _busy = false;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    await AppSettingsService.load();
    final enabled = await BiometricService.enabledEmail() == widget.email;
    final label = enabled ? await BiometricService.availableLabel() : null;
    if (!mounted) return;
    setState(() {
      _bio = enabled && label != null;
      _bioLabel = label ?? 'البصمة';
      _ready = true;
    });
  }

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    String? current;
    if (_bio) {
      current = await _passwordFromBiometric(
        widget.email,
        'أكّد ب$_bioLabel لتغيير كلمة المرور',
      );
      if (current == null) return; // أُلغيت
    } else {
      current = _current.text;
    }

    setState(() => _busy = true);
    try {
      final dio = await ApiClient.getInstance();
      await dio.post('/account/change_password.php', data: {
        'current_password': current,
        'new_password': _new.text,
      });
      await BiometricService.refreshPassword(widget.email, _new.text);
      if (!mounted) return;
      AppSnackBar.success(context, 'تم تغيير كلمة المرور');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      if (_bio && _errorFlag(e, 'wrong_current')) {
        // المحفوظ مع البصمة قديم (غُيّرت من جهاز آخر؟)
        setState(() => _bio = false);
        AppSnackBar.error(
          context,
          'كلمة المرور المحفوظة مع البصمة قديمة، أدخل كلمة المرور الحالية',
        );
      } else {
        AppSnackBar.error(context, _serverMessage(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('تغيير كلمة المرور'), centerTitle: true),
      body: !_ready
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (_bio)
                    Card(
                      elevation: 0,
                      color: Colors.teal.shade50,
                      child: ListTile(
                        leading: Icon(
                          _bioLabel.contains('الوجه')
                              ? Icons.face
                              : Icons.fingerprint,
                          color: Colors.teal,
                        ),
                        title: Text('سيُطلب التأكيد ب$_bioLabel'),
                        subtitle: const Text('بدل كتابة كلمة المرور الحالية'),
                      ),
                    )
                  else
                    TextFormField(
                      controller: _current,
                      obscureText: true,
                      decoration: _deco('كلمة المرور الحالية'),
                      validator: (v) => (v == null || v.isEmpty)
                          ? 'أدخل كلمة المرور الحالية'
                          : null,
                    ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _new,
                    obscureText: true,
                    decoration: _deco('كلمة المرور الجديدة'),
                    validator: _validateNewPassword,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _confirm,
                    obscureText: true,
                    decoration: _deco('تأكيد كلمة المرور الجديدة'),
                    validator: (v) =>
                        v != _new.text ? 'كلمتا المرور غير متطابقتين' : null,
                  ),
                  const SizedBox(height: 24),
                  _submitButton(
                    busy: _busy,
                    onPressed: _submit,
                    label: 'تغيير كلمة المرور',
                  ),
                ],
              ),
            ),
    );
  }
}

/* ============================================================
   تغيير البريد الإلكتروني
   ============================================================ */

class ChangeEmailScreen extends StatefulWidget {
  final String email;
  const ChangeEmailScreen({super.key, required this.email});

  @override
  State<ChangeEmailScreen> createState() => _ChangeEmailScreenState();
}

class _ChangeEmailScreenState extends State<ChangeEmailScreen> {
  final _formKey = GlobalKey<FormState>();
  final _newEmail = TextEditingController();
  final _current = TextEditingController();
  final _code = TextEditingController();

  bool _bio = false;
  String _bioLabel = 'البصمة';
  bool _ready = false;
  bool _busy = false;
  bool _codeStep = false;
  String _sentTo = '';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final enabled = await BiometricService.enabledEmail() == widget.email;
    final label = enabled ? await BiometricService.availableLabel() : null;
    if (!mounted) return;
    setState(() {
      _bio = enabled && label != null;
      _bioLabel = label ?? 'البصمة';
      _ready = true;
    });
  }

  @override
  void dispose() {
    _newEmail.dispose();
    _current.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _request() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    String? current;
    if (_bio) {
      current = await _passwordFromBiometric(
        widget.email,
        'أكّد ب$_bioLabel لتغيير البريد الإلكتروني',
      );
      if (current == null) return;
    } else {
      current = _current.text;
    }

    setState(() => _busy = true);
    try {
      final dio = await ApiClient.getInstance();
      final res = await dio.post('/account/email_change.php', data: {
        'action': 'request',
        'new_email': _newEmail.text.trim(),
        'current_password': current,
      });
      if (!mounted) return;
      setState(() {
        _codeStep = true;
        _sentTo = res.data['data']?['new_email']?.toString() ??
            _newEmail.text.trim();
        _code.clear();
      });
    } catch (e) {
      if (!mounted) return;
      if (_bio && _errorFlag(e, 'wrong_current')) {
        setState(() => _bio = false);
        AppSnackBar.error(
          context,
          'كلمة المرور المحفوظة مع البصمة قديمة، أدخل كلمة المرور الحالية',
        );
      } else {
        AppSnackBar.error(context, _serverMessage(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (code.length != 6) {
      AppSnackBar.error(context, 'الكود 6 أرقام');
      return;
    }
    setState(() => _busy = true);
    try {
      final dio = await ApiClient.getInstance();
      final res = await dio.post('/account/email_change.php', data: {
        'action': 'verify',
        'code': code,
      });
      final newEmail = res.data['data']?['email']?.toString() ?? _sentTo;
      await BiometricService.updateEmail(widget.email, newEmail);
      if (!mounted) return;
      AppSnackBar.success(context, 'تم تغيير البريد الإلكتروني');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.error(context, _serverMessage(e));
      if (_errorFlag(e, 'restart')) setState(() => _codeStep = false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    setState(() => _busy = true);
    try {
      final dio = await ApiClient.getInstance();
      await dio.post('/account/email_change.php', data: {'action': 'resend'});
      if (!mounted) return;
      AppSnackBar.success(context, 'أرسلنا كودًا جديدًا');
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.error(context, _serverMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('تغيير البريد الإلكتروني'),
        centerTitle: true,
      ),
      body: !_ready
          ? const Center(child: CircularProgressIndicator())
          : _codeStep
              ? _buildCodeStep()
              : _buildRequestStep(),
    );
  }

  Widget _buildRequestStep() {
    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'بريدك الحالي: ${widget.email}',
            style: const TextStyle(color: Colors.grey),
          ),
          const SizedBox(height: 6),
          const Text(
            'سنرسل كود تحقق إلى البريد الجديد، ويبقى بريدك الحالي معتمدًا حتى تُدخل الكود. '
            'بعد التغيير تصل رسالة إلى بريدك الحالي يمكن منها التراجع.',
            style: TextStyle(fontSize: 13, height: 1.6),
          ),
          const SizedBox(height: 20),
          TextFormField(
            controller: _newEmail,
            keyboardType: TextInputType.emailAddress,
            decoration: _deco('البريد الإلكتروني الجديد'),
            validator: (v) {
              final t = (v ?? '').trim();
              if (t.isEmpty) return 'أدخل البريد الجديد';
              if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(t)) {
                return 'البريد غير صحيح';
              }
              if (t.toLowerCase() == widget.email.toLowerCase()) {
                return 'هذا هو بريدك الحالي';
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          if (_bio)
            Text(
              'سيُطلب التأكيد ب$_bioLabel',
              style: const TextStyle(color: Colors.teal),
            )
          else
            TextFormField(
              controller: _current,
              obscureText: true,
              decoration: _deco('كلمة المرور الحالية'),
              validator: (v) =>
                  (v == null || v.isEmpty) ? 'أدخل كلمة المرور الحالية' : null,
            ),
          const SizedBox(height: 24),
          _submitButton(busy: _busy, onPressed: _request, label: 'إرسال الكود'),
        ],
      ),
    );
  }

  Widget _buildCodeStep() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'أدخل الكود المرسل إلى:\n$_sentTo',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, height: 1.6),
        ),
        const SizedBox(height: 6),
        const Text(
          'تحقق من مجلد الرسائل غير المرغوب فيها إن لم يصل. الكود صالح 15 دقيقة.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, color: Colors.grey),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _code,
          keyboardType: TextInputType.number,
          maxLength: 6,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 22, letterSpacing: 6),
          decoration: _deco('كود التحقق'),
          onSubmitted: (_) => _busy ? null : _verify(),
        ),
        const SizedBox(height: 12),
        _submitButton(busy: _busy, onPressed: _verify, label: 'تأكيد'),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TextButton(
              onPressed: _busy ? null : _resend,
              child: const Text('إعادة إرسال الكود'),
            ),
            TextButton(
              onPressed:
                  _busy ? null : () => setState(() => _codeStep = false),
              child: const Text('تعديل البريد'),
            ),
          ],
        ),
      ],
    );
  }
}

/* ============================================================
   نسيت كلمة المرور (من صفحة الدخول)
   ============================================================ */

class ForgotPasswordScreen extends StatefulWidget {
  final String initialEmail;
  const ForgotPasswordScreen({super.key, this.initialEmail = ''});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.initialEmail);
  final _code = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();

  bool _busy = false;
  bool _codeStep = false;

  @override
  void initState() {
    super.initState();
    AppSettingsService.load();
  }

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _request() async {
    final email = _email.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      AppSnackBar.error(context, 'أدخل بريدًا صحيحًا');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      final dio = await ApiClient.getInstance();
      final res = await dio.post('/account/password_reset.php', data: {
        'action': 'request',
        'email': email,
      });
      if (!mounted) return;
      AppSnackBar.info(
        context,
        res.data['message']?.toString() ?? 'أرسلنا الكود',
      );
      setState(() => _codeStep = true);
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.error(context, _serverMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    if (!_formKey.currentState!.validate()) return;
    final email = _email.text.trim();
    setState(() => _busy = true);
    try {
      final dio = await ApiClient.getInstance();
      final res = await dio.post('/account/password_reset.php', data: {
        'action': 'reset',
        'email': email,
        'code': _code.text.trim(),
        'new_password': _new.text,
      });
      // إن كانت البصمة مفعّلة لهذا البريد على هذا الجهاز تبقى صالحة
      await BiometricService.refreshPassword(email, _new.text);
      if (!mounted) return;
      Navigator.of(context).pop(
        res.data['message']?.toString() ??
            'تم تعيين كلمة المرور الجديدة، سجّل الدخول بها.',
      );
    } catch (e) {
      if (!mounted) return;
      AppSnackBar.error(context, _serverMessage(e));
      if (_errorFlag(e, 'restart')) setState(() => _codeStep = false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('نسيت كلمة المرور'), centerTitle: true),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            TextFormField(
              controller: _email,
              enabled: !_codeStep,
              keyboardType: TextInputType.emailAddress,
              decoration: _deco('البريد الإلكتروني'),
            ),
            const SizedBox(height: 16),
            if (!_codeStep)
              _submitButton(busy: _busy, onPressed: _request, label: 'إرسال الكود')
            else ...[
              const Text(
                'أدخل الكود المرسل إلى بريدك (تحقق من الرسائل غير المرغوب فيها)، ثم كلمة المرور الجديدة.',
                style: TextStyle(fontSize: 13, height: 1.6),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _code,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: _deco('كود التحقق'),
                validator: (v) =>
                    (v ?? '').trim().length != 6 ? 'الكود 6 أرقام' : null,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _new,
                obscureText: true,
                decoration: _deco('كلمة المرور الجديدة'),
                validator: _validateNewPassword,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _confirm,
                obscureText: true,
                decoration: _deco('تأكيد كلمة المرور الجديدة'),
                validator: (v) =>
                    v != _new.text ? 'كلمتا المرور غير متطابقتين' : null,
              ),
              const SizedBox(height: 24),
              _submitButton(
                busy: _busy,
                onPressed: _reset,
                label: 'تعيين كلمة المرور',
              ),
              TextButton(
                onPressed: _busy ? null : _request,
                child: const Text('إعادة إرسال الكود'),
              ),
              TextButton(
                onPressed:
                    _busy ? null : () => setState(() => _codeStep = false),
                child: const Text('تعديل البريد'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:local_auth_darwin/local_auth_darwin.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// الدخول بالبصمة (الوجه أو الإصبع حسب الجهاز).
///
/// الفكرة: بعد دخول ناجح بكلمة المرور تُحفظ بيانات الدخول مشفّرة في خزنة
/// الجهاز (Keychain / Keystore)، ولا تُقرأ إلا بعد نجاح البصمة، ثم يتم الدخول
/// العادي عبر login.php. البصمة نفسها لا تغادر الجهاز ولا يراها التطبيق.
///
/// علامة التفعيل في SharedPreferences (تُحذف بحذف التطبيق)، أما Keychain في iOS
/// فيبقى بعد الحذف — لذلك لا نعتبر البصمة مفعّلة إلا بوجود الاثنين معًا.
class BiometricService {
  BiometricService._();

  static final _auth = LocalAuthentication();
  static const _secure = FlutterSecureStorage();

  static const _kEmail = 'bio_email';
  static const _kPassword = 'bio_password';
  static const _kEnabledEmail = 'bio_enabled_email';
  // «لا تسألني مجددًا» (المفتاح القديم bio_declined_email كان يُحفظ مع «ليس الآن» فيُهمل)
  static const _kDeclinedEmail = 'bio_never_ask_email';

  /// الأدوار التي يُعرض عليها الدخول بالبصمة
  static const roles = {'student', 'teacher'};

  /// اسم الوسيلة المتاحة على هذا الجهاز، أو null إن لم تتوفر بصمة مسجّلة.
  static Future<String?> availableLabel() async {
    try {
      if (!await _auth.isDeviceSupported()) return null;
      if (!await _auth.canCheckBiometrics) return null;
      final types = await _auth.getAvailableBiometrics();
      if (types.isEmpty) return null;
      if (Platform.isIOS) {
        if (types.contains(BiometricType.face)) return 'بصمة الوجه';
        if (types.contains(BiometricType.fingerprint)) return 'بصمة الإصبع';
      }
      return 'البصمة';
    } catch (_) {
      return null;
    }
  }

  /// ab***@gmail.com — لإظهار الحساب المرتبط بالبصمة دون كشف البريد كاملًا
  static String maskEmail(String email) {
    final at = email.indexOf('@');
    if (at <= 0) return email;
    final local = email.substring(0, at);
    return '${local.substring(0, local.length < 2 ? local.length : 2)}***${email.substring(at)}';
  }

  /// البريد المفعّلة له البصمة على هذا الجهاز، أو null.
  static Future<String?> enabledEmail() async {
    final prefs = await SharedPreferences.getInstance();
    final email = prefs.getString(_kEnabledEmail);
    if (email == null) return null;
    try {
      final stored = await _secure.read(key: _kEmail);
      final pass = await _secure.read(key: _kPassword);
      if (stored == email && pass != null && pass.isNotEmpty) return email;
    } catch (_) {}
    return null;
  }

  /// هل نعرض على هذا المستخدم تفعيل البصمة بعد دخوله بكلمة المرور؟
  static Future<bool> shouldOffer(String email, String? role) async {
    if (!roles.contains(role)) return false;
    if (await availableLabel() == null) return false;
    if (await enabledEmail() == email) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kDeclinedEmail) != email;
  }

  static Future<void> markDeclined(String email) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDeclinedEmail, email);
  }

  /// يطلب البصمة أولًا (تأكيدًا أنها تعمل) ثم يحفظ بيانات الدخول.
  static Future<bool> enable(String email, String password) async {
    if (!await authenticate('أكّد بصمتك لتفعيل الدخول بها')) return false;
    try {
      await _secure.write(key: _kEmail, value: email);
      await _secure.write(key: _kPassword, value: password);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kEnabledEmail, email);
      await prefs.remove(_kDeclinedEmail);
      return true;
    } catch (_) {
      await disable();
      return false;
    }
  }

  /// بعد دخول ناجح بكلمة المرور: إن تغيّرت كلمة المرور حدّث المحفوظ.
  static Future<void> refreshPassword(String email, String password) async {
    if (await enabledEmail() != email) return;
    try {
      await _secure.write(key: _kPassword, value: password);
    } catch (_) {}
  }

  /// بعد تغيير البريد: البصمة تبقى مفعّلة للبريد الجديد
  static Future<void> updateEmail(String oldEmail, String newEmail) async {
    if (await enabledEmail() != oldEmail) return;
    try {
      await _secure.write(key: _kEmail, value: newEmail);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kEnabledEmail, newEmail);
    } catch (_) {
      await disable();
    }
  }

  static Future<void> disable() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kEnabledEmail);
    try {
      await _secure.delete(key: _kEmail);
      await _secure.delete(key: _kPassword);
    } catch (_) {}
  }

  /// البصمة ← بيانات الدخول المحفوظة. null عند الإلغاء أو الفشل.
  static Future<({String email, String password})?> unlock({
    String reason = 'سجّل دخولك إلى مقرأة التيسير',
  }) async {
    final email = await enabledEmail();
    if (email == null) return null;
    if (!await authenticate(reason)) return null;
    try {
      final pass = await _secure.read(key: _kPassword);
      if (pass == null || pass.isEmpty) return null;
      return (email: email, password: pass);
    } catch (_) {
      return null;
    }
  }

  /// نافذة البصمة من النظام. بصمة فقط (بلا رمز قفل الجهاز).
  static Future<bool> authenticate(String reason) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: true,
        persistAcrossBackgrounding: true,
        authMessages: const [
          AndroidAuthMessages(
            signInTitle: 'الدخول بالبصمة',
            signInHint: 'المس مستشعر البصمة أو انظر إلى الكاميرا',
            cancelButton: 'إلغاء',
          ),
          IOSAuthMessages(
            cancelButton: 'إلغاء',
            localizedFallbackTitle: '',
          ),
        ],
      );
    } catch (_) {
      return false;
    }
  }
}

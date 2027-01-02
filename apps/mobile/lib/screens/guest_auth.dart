import 'package:flutter/material.dart';

import '../api_client.dart';
import '../feature_flags.dart';
import '../language.dart';
import '../theme.dart';
import '../widgets/widgets.dart';

Future<bool> guestLoginPrompt(BuildContext context) async {
  return await showDialog<bool>(
        context: context,
        builder: (c) => Dialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xFFEDE2DF)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.topCenter,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 30, 20, 18),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(c.tr('請登錄以繼續', 'Please login to continue'),
                          style: Theme.of(c)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      Text(
                          c.tr('立即登入以獲取 Coupon 獎勵！',
                              'Login now to get Coupon rewards!'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: CgColors.textSecondary, fontSize: 13.5)),
                      const SizedBox(height: 16),
                      Row(children: [
                        Expanded(
                            child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(64, 46),
                                  shape: const StadiumBorder(),
                                ),
                                onPressed: () => Navigator.pop(c, false),
                                child: Text(c.tr('取消', 'Cancel')))),
                        const SizedBox(width: 12),
                        Expanded(
                            child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: CgColors.primary,
                                  foregroundColor: Colors.white,
                                  minimumSize: const Size(64, 46),
                                  shape: const StadiumBorder(),
                                ),
                                onPressed: () => Navigator.pop(c, true),
                                child: Text(c.tr('登錄', 'Login'),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700)))),
                      ]),
                    ]),
                  ),
                  Positioned(
                      top: -46,
                      child: Image.asset('assets/images/img_cornor_cat.png',
                          cacheHeight: 180,
                          height: 60)),
                ]),
          ),
        ),
      ) ??
      false;
}

enum _Step { chooser, login, register, verify, forgot, reset }

class AuthScreen extends StatefulWidget {
  const AuthScreen(
      {super.key,
      required this.api,
      required this.onAuthed,
      this.vendor = false});
  final ApiClient api;
  final VoidCallback onAuthed;
  final bool vendor;
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  late _Step step = widget.vendor ? _Step.login : _Step.chooser;
  final email = TextEditingController(),
      password = TextEditingController(),
      name = TextEditingController(),
      confirmation = TextEditingController(),
      code = TextEditingController();
  bool busy = false, remember = true, obscure = true;
  String? error;

  @override
  void dispose() {
    for (final controller in [email, password, name, confirmation, code]) {
      controller.dispose();
    }
    super.dispose();
  }

  void go(_Step next) {
    FocusScope.of(context).unfocus();
    password.clear();
    confirmation.clear();
    code.clear();
    setState(() {
      step = next;
      error = null;
      obscure = true;
    });
  }

  bool get first => step == (widget.vendor ? _Step.login : _Step.chooser);
  void back() {
    go(switch (step) {
      _Step.login => _Step.chooser,
      _Step.verify => _Step.register,
      _Step.reset => _Step.forgot,
      _ => _Step.login,
    });
  }

  Future<void> submit() async {
    if (busy) return;
    if ((step == _Step.register || step == _Step.reset) &&
        password.text != confirmation.text) {
      setState(
          () => error = context.tr('兩次輸入的密碼不一致', 'Passwords do not match'));
      return;
    }
    if (email.text.trim().isEmpty ||
        ([_Step.login, _Step.register, _Step.reset].contains(step) &&
            password.text.isEmpty) ||
        (step == _Step.register && name.text.trim().isEmpty) ||
        ([_Step.verify, _Step.reset].contains(step) && code.text.length != 6)) {
      setState(() =>
          error = context.tr('請填妥所需資料', 'Please complete the required fields'));
      return;
    }
    final api = widget.api, address = email.text.trim();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      switch (step) {
        case _Step.chooser:
          return;
        case _Step.register:
          await api.register(address, password.text, name.text.trim(),
              widget.vendor ? 'vendor' : 'customer');
          if (mounted) go(_Step.verify);
        case _Step.forgot:
          await api.post('/password/forgot', body: {'email': address});
          if (mounted) go(_Step.reset);
        case _Step.reset:
          await api.post('/password/reset', body: {
            'email': address,
            'code': code.text,
            'new_password': password.text
          });
          if (mounted) go(_Step.login);
        case _Step.verify:
        case _Step.login:
          final result = step == _Step.verify
              ? await api.verifyOtp(address, code.text, 'register')
              : await api.post('/login',
                  body: {'email': address, 'password': password.text});
          if (!mounted) return;
          if (widget.vendor &&
              !['vendor', 'admin', 'merchant-admin'].contains(result['role'])) {
            setState(() => error =
                context.tr('請使用企業帳戶登錄', 'Please use a business account'));
            return;
          }
          await api.saveToken(result['access_token'] as String,
              persist: remember);
          if (mounted) widget.onAuthed();
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => error =
            context.tr('無法連線，請重試', 'Unable to connect. Please try again.'));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _enterTrial() async {
    if (busy) return;
    final api = widget.api;
    final role = widget.vendor ? 'vendor' : 'customer';
    final attempt = api.beginTrialRoleRequest();
    final route = ModalRoute.of(context);
    bool isCurrent() =>
        mounted && route?.isCurrent != false && widget.api == api;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final token = await api.requestTrialRole(role);
      // A late reply from a dismissed screen must not replace the active role.
      if (!isCurrent()) return;
      final committed = await api.commitTrialRole(token,
          attempt: attempt, isCurrent: isCurrent);
      if (committed && isCurrent()) widget.onAuthed();
    } on ApiException catch (e) {
      if (mounted) {
        setState(
          () => error = e.status == 401
              ? context.tr(
                  '請重新載入此頁，再選擇身份。',
                  'Reload this page, then choose an identity again.',
                )
              : context.tr(
                  '未能切換身份，請重試。',
                  'Could not switch identity. Try again.',
                ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error = context.tr(
            '未能切換身份，請重試。',
            'Could not switch identity. Try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (publicTrial) {
      final t = context.tr;
      final isVendor = widget.vendor;
      return Scaffold(
        backgroundColor: isVendor ? CgColors.vendorPage : CgColors.pageBg,
        appBar: AppBar(
          flexibleSpace: isVendor
              ? null
              : Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFFD93440), Color(0xFFB3222D)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                ),
          backgroundColor: isVendor ? CgColors.vendorGold : CgColors.primary,
          foregroundColor: isVendor ? CgColors.vendorInk : Colors.white,
          title: Text(
            t('選擇身份', 'Choose an identity'),
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: isVendor
                        ? CgColors.vendorBorder
                        : const Color(0xFFEDE2DF),
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x0D000000),
                      blurRadius: 16,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: isVendor
                            ? CgColors.statusPendingBg
                            : const Color(0xFFFFF0EE),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Icon(
                        isVendor
                            ? Icons.storefront_rounded
                            : Icons.person_rounded,
                        size: 30,
                        color:
                            isVendor ? CgColors.vendorLink : CgColors.primary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      isVendor
                          ? t('以商戶身份繼續', 'Continue as a merchant')
                          : t('以顧客身份繼續', 'Continue as a customer'),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      t('付款不會扣款', 'Payments do not charge you.'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: CgColors.textSecondary,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor:
                              isVendor ? CgColors.vendorGold : CgColors.primary,
                          foregroundColor:
                              isVendor ? CgColors.vendorInk : Colors.white,
                          shape: const StadiumBorder(),
                        ),
                        onPressed: busy ? null : _enterTrial,
                        child: Text(
                          busy
                              ? t('處理中…', 'Please wait…')
                              : t('繼續', 'Continue'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    final t = context.tr;
    final accent = widget.vendor ? CgColors.vendorGold : CgColors.primary;
    final borderTint =
        widget.vendor ? CgColors.vendorBorder : const Color(0xFFEDE2DF);
    final title = switch (step) {
      _Step.chooser => t('請註冊或登入。', 'Please sign up or log in.'),
      _Step.login => t('歡迎回來', 'Welcome back'),
      _Step.register => t('創建帳戶', 'Create account'),
      _Step.verify => t('驗證電郵', 'Verify email'),
      _Step.forgot => t('忘記密碼？', 'Forgot password?'),
      _Step.reset => t('重設密碼', 'Reset password'),
    };
    Widget field(TextEditingController controller, String label,
            {TextInputType? type, bool secret = false}) =>
        Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
                controller: controller,
                enabled: !busy,
                keyboardType: type,
                obscureText: secret && obscure,
                autocorrect: !secret,
                decoration: InputDecoration(
                    labelText: label,
                    filled: true,
                    fillColor: const Color(0xFFFCFAFA),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: borderTint),
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: borderTint),
                    ),
                    suffixIcon: secret && controller == password
                        ? IconButton(
                            tooltip: t('顯示或隱藏密碼', 'Show or hide password'),
                            icon: Icon(obscure
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined),
                            onPressed: () => setState(() => obscure = !obscure))
                        : null)));
    return PopScope(
      canPop: first && !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !busy && !first) back();
      },
      child: Scaffold(
        backgroundColor:
            widget.vendor ? CgColors.vendorPage : CgColors.pageBg,
        appBar: AppBar(
            flexibleSpace: widget.vendor
                ? null
                : Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0xFFD93440), Color(0xFFB3222D)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                  ),
            backgroundColor: accent,
            foregroundColor: widget.vendor ? CgColors.vendorInk : Colors.white,
            title: CgBrandWordmark(
              tone: widget.vendor
                  ? CgBrandTone.onMerchantGold
                  : CgBrandTone.onCrimson,
              fontSize: 17.5,
              showHkBadge: true,
            ),
            leading: BackButton(
                onPressed: busy
                    ? null
                    : () {
                        if (first) {
                          Navigator.maybePop(context);
                        } else {
                          back();
                        }
                      })),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 22),
                    decoration: BoxDecoration(
                      gradient: widget.vendor
                          ? const LinearGradient(
                              colors: [Color(0xFFFFCA4B), Color(0xFFFFB025)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            )
                          : const LinearGradient(
                              colors: [Color(0xFFD93440), Color(0xFFB3222D)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x18000000),
                          blurRadius: 16,
                          offset: Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 84,
                          height: 84,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(
                                color: const Color(0xFFF7D47A), width: 2.5),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x22000000),
                                blurRadius: 12,
                                offset: Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Image.asset(
                              'assets/images/img_logo_cropped.png',
                              cacheWidth: 180,
                              fit: BoxFit.contain),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style:
                              Theme.of(context).textTheme.titleLarge?.copyWith(
                                    color: widget.vendor
                                        ? CgColors.vendorInk
                                        : Colors.white,
                                    fontWeight: FontWeight.w800,
                                  ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: borderTint),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (step == _Step.chooser) ...[
                          SizedBox(
                            height: 50,
                            child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: accent,
                                  foregroundColor: widget.vendor
                                      ? CgColors.vendorInk
                                      : Colors.white,
                                  shape: const StadiumBorder(),
                                ),
                                onPressed: () => go(_Step.login),
                                child: Text(
                                    t('使用電子郵件帳戶繼續',
                                        'Continue with Email account'),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 15))),
                          ),
                        ] else ...[
                          if (step == _Step.register)
                            field(name, t('用戶名', 'Username')),
                          if (step == _Step.forgot)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text(
                                t('輸入電子郵件以取得重設密碼的驗證碼。',
                                    'Enter your email to request a password reset code.'),
                                style: const TextStyle(
                                    color: CgColors.textSecondary),
                              ),
                            ),
                          if ([_Step.login, _Step.register, _Step.forgot]
                              .contains(step))
                            field(email, t('電子郵件', 'Email'),
                                type: TextInputType.emailAddress),
                          if ([_Step.verify, _Step.reset].contains(step))
                            field(code, t('驗證碼', 'Verification code'),
                                type: TextInputType.number),
                          if ([_Step.login, _Step.register, _Step.reset]
                              .contains(step))
                            field(password, t('密碼', 'Password'), secret: true),
                          if ([_Step.register, _Step.reset].contains(step))
                            field(confirmation, t('確認密碼', 'Confirm password'),
                                secret: true),
                          if (step == _Step.login)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Checkbox(
                                        value: remember,
                                        onChanged: busy
                                            ? null
                                            : (v) =>
                                                setState(() => remember = v!)),
                                    Text(t('記住我', 'Remember me')),
                                    TextButton(
                                        onPressed: busy
                                            ? null
                                            : () => go(_Step.forgot),
                                        child: Text(
                                            t('忘記密碼？', 'Forgot password?'))),
                                  ]),
                            ),
                          if (error != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Semantics(
                                  liveRegion: true,
                                  child: Text(error!,
                                      style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error,
                                          fontWeight: FontWeight.w600))),
                            ),
                          SizedBox(
                            height: 50,
                            child: FilledButton(
                                style: FilledButton.styleFrom(
                                    backgroundColor: accent,
                                    foregroundColor: widget.vendor
                                        ? CgColors.vendorInk
                                        : Colors.white,
                                    shape: const StadiumBorder()),
                                onPressed: busy ? null : submit,
                                child: Text(
                                    step == _Step.login
                                        ? t('登錄', 'Login')
                                        : step == _Step.register
                                            ? t('確定', 'Confirm')
                                            : t('繼續', 'Continue'),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 15))),
                          ),
                          if (step == _Step.login) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              height: 48,
                              child: OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    shape: const StadiumBorder(),
                                  ),
                                  onPressed:
                                      busy ? null : () => go(_Step.register),
                                  child: Text(t('創建帳戶', 'Create account'),
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700))),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ]),
          ),
        ),
      ),
    );
  }
}

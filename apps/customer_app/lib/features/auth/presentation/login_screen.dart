import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../application/auth_controller.dart';

/// Phone -> OTP -> (name, for new users). [redirectTo] is where to go afterwards.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.redirectTo});
  final String? redirectTo;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

enum _Step { phone, otp, name }

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _phone = TextEditingController();
  final _otp = TextEditingController();
  final _name = TextEditingController();
  _Step _step = _Step.phone;
  bool _busy = false;
  String? _error;
  int _resendIn = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _phone.dispose();
    _otp.dispose();
    _name.dispose();
    super.dispose();
  }

  bool get _phoneValid => RegExp(r'^[6-9]\d{9}$').hasMatch(_phone.text);

  void _startResendTimer() {
    _timer?.cancel();
    setState(() => _resendIn = 30);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _resendIn--);
      if (_resendIn <= 0) t.cancel();
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendOtp() => _run(() async {
        final res = await ref.read(authControllerProvider.notifier).requestOtp(_phone.text);
        if (!mounted) return;
        setState(() => _step = _Step.otp);
        _startResendTimer();
        if (res.debugOtp != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Dev mode OTP: ${res.debugOtp}'), duration: const Duration(seconds: 8)),
          );
        }
      });

  Future<void> _verify() => _run(() async {
        final needsName = await ref.read(authControllerProvider.notifier).verifyOtp(_phone.text, _otp.text);
        if (!mounted) return;
        needsName ? setState(() => _step = _Step.name) : _finish();
      });

  Future<void> _saveName() => _run(() async {
        await ref.read(authControllerProvider.notifier).updateName(_name.text.trim());
        if (mounted) _finish();
      });

  void _finish() => context.go(widget.redirectTo ?? '/');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: _step == _Step.otp
            ? BackButton(onPressed: () => setState(() => _step = _Step.phone))
            : (_step == _Step.phone ? const CloseButton() : const SizedBox.shrink()),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          children: [
            Center(child: Image.asset('assets/images/logo_icon.png', height: 84)),
            const SizedBox(height: 24),
            ...switch (_step) {
              _Step.phone => _phoneStep(),
              _Step.otp => _otpStep(),
              _Step.name => _nameStep(),
            },
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _phoneStep() => [
        const Text('Login or sign up', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('We\'ll send a 6-digit OTP to your mobile number.', style: TextStyle(color: AppColors.textMuted)),
        const SizedBox(height: 24),
        TextField(
          controller: _phone,
          autofocus: true,
          keyboardType: TextInputType.phone,
          maxLength: 10,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            prefixText: '+91  ',
            labelText: 'Mobile number',
            counterText: '',
          ),
        ),
        const SizedBox(height: 20),
        _PrimaryButton(label: 'Send OTP', busy: _busy, onPressed: _phoneValid ? _sendOtp : null),
      ];

  List<Widget> _otpStep() => [
        const Text('Enter OTP', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text('Sent to +91 ${_phone.text}', style: const TextStyle(color: AppColors.textMuted)),
        const SizedBox(height: 24),
        TextField(
          controller: _otp,
          autofocus: true,
          keyboardType: TextInputType.number,
          maxLength: 6,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 24, letterSpacing: 12, fontWeight: FontWeight.w700),
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          autofillHints: const [AutofillHints.oneTimeCode],
          onChanged: (v) {
            setState(() {});
            if (v.length == 6 && !_busy) _verify();
          },
          decoration: const InputDecoration(counterText: '', hintText: '••••••'),
        ),
        const SizedBox(height: 20),
        _PrimaryButton(label: 'Verify', busy: _busy, onPressed: _otp.text.length == 6 ? _verify : null),
        const SizedBox(height: 8),
        Center(
          child: TextButton(
            onPressed: _resendIn > 0 || _busy ? null : _sendOtp,
            child: Text(_resendIn > 0 ? 'Resend OTP in ${_resendIn}s' : 'Resend OTP'),
          ),
        ),
      ];

  List<Widget> _nameStep() => [
        const Text('Welcome to Anapurna!', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('What should we call you?', style: TextStyle(color: AppColors.textMuted)),
        const SizedBox(height: 24),
        TextField(
          controller: _name,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Your name'),
        ),
        const SizedBox(height: 20),
        _PrimaryButton(
          label: 'Continue',
          busy: _busy,
          onPressed: _name.text.trim().length >= 2 ? _saveName : null,
        ),
      ];
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({required this.label, required this.busy, required this.onPressed});
  final String label;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 52,
        child: FilledButton(
          onPressed: busy ? null : onPressed,
          child: busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
              : Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ),
      );
}

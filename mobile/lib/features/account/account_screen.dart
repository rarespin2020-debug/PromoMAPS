import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/auth_session.dart';
import '../../core/providers.dart';

enum _AuthMethod { password, otp }

class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen({super.key});

  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _challengeAnswer = TextEditingController();

  _AuthMethod _method = _AuthMethod.password;
  bool _isCreateAccount = false;
  bool _obscurePassword = true;
  bool _agreedToTerms = false;
  bool _needsEmailVerification = false;
  bool _codeSent = false;
  String? _localOtpPreview;
  bool _busy = false;

  late String _challengePrompt;
  late int _challengeExpected;

  @override
  void initState() {
    super.initState();
    _regenerateChallenge();
  }

  void _regenerateChallenge() {
    final rng = Random.secure();
    final kind = rng.nextInt(3);
    if (kind == 0) {
      final a = 6 + rng.nextInt(14);
      final b = 4 + rng.nextInt(12);
      _challengePrompt = 'Human check: What is $a + $b?';
      _challengeExpected = a + b;
    } else if (kind == 1) {
      final a = 14 + rng.nextInt(12);
      final b = 3 + rng.nextInt(10);
      _challengePrompt = 'Human check: What is $a − $b?';
      _challengeExpected = a - b;
    } else {
      final a = 3 + rng.nextInt(6);
      final b = 2 + rng.nextInt(6);
      _challengePrompt = 'Human check: What is $a × $b?';
      _challengeExpected = a * b;
    }
    _challengeAnswer.clear();
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    _name.dispose();
    _code.dispose();
    _challengeAnswer.dispose();
    super.dispose();
  }

  void _popIfPossible() {
    if (!mounted) return;
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  void _refreshAuthProviders() {
    ref.read(authRevisionProvider.notifier).state++;
    ref.invalidate(savedPromotionsProvider);
    ref.invalidate(savedWatchlistProvider);
    ref.invalidate(adminStatusProvider);
  }

  Future<void> _submitPasswordAuth() async {
    final service = ref.read(authSessionServiceProvider);
    if (_isCreateAccount) {
      if (_name.text.trim().length < 2) {
        _showMessage('Enter your full name (at least 2 characters).');
        return;
      }
      if (!AuthSessionService.evaluatePassword(_password.text).isValid) {
        _showMessage(
          'Password needs 10+ chars, uppercase, lowercase, number, and symbol.',
        );
        return;
      }
      if (_password.text != _confirmPassword.text) {
        _showMessage('Passwords do not match.');
        return;
      }
      final parsedAnswer = int.tryParse(_challengeAnswer.text.trim());
      if (parsedAnswer != _challengeExpected) {
        setState(_regenerateChallenge);
        _showMessage('Incorrect human verification answer. Try the new question.');
        return;
      }
      if (!_agreedToTerms) {
        _showMessage('Confirm the Terms & personal account checkbox first.');
        return;
      }
    }

    setState(() => _busy = true);
    try {
      if (_isCreateAccount) {
        await service.createAccount(
          email: _email.text,
          password: _password.text,
          displayName: _name.text,
        );
        _showMessage('Account created and signed in.');
      } else {
        await service.signInWithPassword(
          email: _email.text,
          password: _password.text,
        );
        _showMessage('Signed in successfully.');
      }
      _password.clear();
      _confirmPassword.clear();
      _challengeAnswer.clear();
      if (mounted) setState(() => _needsEmailVerification = false);
      _refreshAuthProviders();
      _popIfPossible();
    } on AuthActionMessage catch (err) {
      if (err.requiresEmailVerification && mounted) {
        setState(() {
          _needsEmailVerification = true;
          _isCreateAccount = false;
          _password.clear();
          _confirmPassword.clear();
        });
      }
      _showMessage(err.message);
    } on Exception {
      _showMessage(
        '[AUTH-002] Sign-in failed. Check your email, password, and connection.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resendVerification() async {
    setState(() => _busy = true);
    try {
      await ref.read(authSessionServiceProvider).resendVerificationEmail();
      _showMessage('Verification email resent. Check your Inbox and Spam.');
    } on AuthActionMessage catch (err) {
      _showMessage(err.message);
    } on Exception {
      _showMessage('Could not resend verification email. Try again later.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgotPassword() async {
    final email = _email.text.trim();
    if (!email.contains('@') || !email.contains('.')) {
      _showMessage('Enter your email address above first, then tap Forgot password.');
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(authSessionServiceProvider)
          .sendPasswordResetEmail(email: email);
      _showMessage(
        'If an account exists for $email, a password reset link has been sent.',
      );
    } on AuthActionMessage catch (err) {
      _showMessage(err.message);
    } on Exception {
      _showMessage('Could not send password reset email. Try again later.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode() async {
    final service = ref.read(authSessionServiceProvider);
    setState(() => _busy = true);
    try {
      final previewCode = await service.sendOtp(email: _email.text);
      if (!mounted) return;
      setState(() {
        _codeSent = true;
        _localOtpPreview = previewCode;
      });
      _showMessage(
        previewCode != null
            ? 'Local verification code generated: $previewCode'
            : 'Check your email for the sign-in code.',
      );
    } on AuthActionMessage catch (err) {
      _showMessage(err.message);
    } on Exception {
      _showMessage('[AUTH-002] Could not send an email sign-in code.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyCode() async {
    final service = ref.read(authSessionServiceProvider);
    setState(() => _busy = true);
    try {
      await service.verifyOtp(email: _email.text, code: _code.text);
      _code.clear();
      _refreshAuthProviders();
      if (!mounted) return;
      setState(() {
        _codeSent = false;
        _localOtpPreview = null;
      });
      _showMessage('Signed in with verification code.');
      _popIfPossible();
    } on AuthActionMessage catch (err) {
      _showMessage(err.message);
    } on Exception {
      _showMessage('[AUTH-003] Invalid or expired sign-in code.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editDisplayName(AppUser user) async {
    final controller = TextEditingController(text: user.displayName ?? '');
    final updated = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit display name'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'Display name',
            hintText: 'e.g. Andrei Popescu',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (updated == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(authSessionServiceProvider).updateDisplayName(updated);
      _refreshAuthProviders();
      _showMessage('Profile updated.');
    } on Exception {
      _showMessage('[AUTH-006] Could not update profile name.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);
    try {
      await ref.read(authSessionServiceProvider).signOut();
      if (mounted) {
        setState(() {
          _isCreateAccount = false;
          _codeSent = false;
          _localOtpPreview = null;
          _needsEmailVerification = false;
        });
      }
      _refreshAuthProviders();
      _showMessage('Signed out.');
    } on Exception {
      _showMessage('[AUTH-004] Sign-out could not complete.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete account and all data?'),
        content: const Text(
          'This immediately deletes your saved offers, watchlists, saved stores, '
          'and account. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete account'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(authSessionServiceProvider).deleteAccount();
      ref.invalidate(consentProvider);
      _refreshAuthProviders();
      _showMessage('Account and all personal data deleted.');
      _popIfPossible();
    } on AuthActionMessage catch (err) {
      _showMessage(err.message);
    } on Exception {
      _showMessage('[AUTH-005] Could not delete the account and its data.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportMyData() async {
    setState(() => _busy = true);
    try {
      final result = await ref.read(authSessionServiceProvider).exportUserData();
      final pretty = const JsonEncoder.withIndent('  ').convert(result);
      File? exportFile;
      try {
        final dir = await getTemporaryDirectory()
            .timeout(const Duration(milliseconds: 500));
        final file = File('${dir.path}/promoro-data-export.json');
        await file.writeAsString('$pretty\n');
        exportFile = file;
      } on Object {
        exportFile = null;
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Your PromoMAPS data export (JSON)'),
          content: SizedBox(
            width: 420,
            height: 280,
            child: SingleChildScrollView(
              child: SelectableText(
                pretty,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: pretty));
                Navigator.pop(context);
                _showMessage('Copied JSON export to clipboard.');
              },
              child: const Text('Copy JSON'),
            ),
            if (exportFile != null)
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  SharePlus.instance.share(
                    ShareParams(
                      files: [XFile(exportFile!.path)],
                      subject: 'PromoMAPS Personal Data Export',
                    ),
                  );
                },
                icon: const Icon(Icons.download_outlined),
                label: const Text('Download / Share'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } on AuthActionMessage catch (err) {
      _showMessage(err.message);
    } on Exception {
      _showMessage('[PRIV-001] Could not export your account data.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _ruleChip(String label, bool satisfied) {
    final scheme = Theme.of(context).colorScheme;
    return Chip(
      avatar: Icon(
        satisfied ? Icons.check_circle : Icons.radio_button_unchecked,
        size: 16,
        color: satisfied ? Colors.green.shade700 : scheme.onSurfaceVariant,
      ),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      visualDensity: VisualDensity.compact,
      backgroundColor:
          satisfied ? Colors.green.withValues(alpha: 0.12) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final userAsync = ref.watch(appUserProvider);
    final user = userAsync.valueOrNull;
    if (user != null && !user.isAnonymous) {
      final theme = Theme.of(context);
      return Scaffold(
        appBar: AppBar(title: const Text('Account')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Icon(Icons.account_circle_outlined, size: 56),
            const SizedBox(height: 12),
            Text(
              user.displayName ?? user.email ?? 'Signed in',
              style: theme.textTheme.titleLarge,
            ),
            if (user.email != null) ...[
              const SizedBox(height: 4),
              Text(user.email!, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Chip(
                avatar: Icon(
                  user.isCloudAuth || user.isRemote
                      ? Icons.verified_user_outlined
                      : Icons.smartphone,
                  size: 16,
                ),
                label: Text(
                  user.isRemote
                      ? 'Cloud account (Supabase)'
                      : user.isCloudAuth
                          ? 'Cloud account (Verified)'
                          : 'Local device account (Offline ready)',
                ),
              ),
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _editDisplayName(user),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Edit display name'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _busy ? null : _exportMyData,
              icon: const Icon(Icons.download_outlined),
              label: const Text('Export my data (JSON)'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _busy ? null : _signOut,
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _busy ? null : _deleteAccount,
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete account and all data'),
            ),
          ],
        ),
      );
    }

    final service = ref.read(authSessionServiceProvider);
    final isLocalMode = service.isLocalMode;
    final isFirebaseCloud = service.isFirebaseCloudMode;
    final pwStatus = AuthSessionService.evaluatePassword(_password.text);

    return Scaffold(
      appBar: AppBar(title: Text(_isCreateAccount ? 'Create account' : 'Sign in')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Create a verified account or sign in to save offers, keep '
            'watchlists, export your data, and report inaccurate prices.',
          ),
          const SizedBox(height: 12),
          if (!isFirebaseCloud) ...[
            SegmentedButton<_AuthMethod>(
              segments: const [
                ButtonSegment(
                  value: _AuthMethod.password,
                  icon: Icon(Icons.lock_outline),
                  label: Text('Password'),
                ),
                ButtonSegment(
                  value: _AuthMethod.otp,
                  icon: Icon(Icons.pin_outlined),
                  label: Text('Email code'),
                ),
              ],
              selected: {_method},
              onSelectionChanged: _busy
                  ? null
                  : (selection) => setState(() => _method = selection.first),
            ),
            const SizedBox(height: 16),
          ],
          if (_method == _AuthMethod.password || isFirebaseCloud) ...[
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Sign in')),
                ButtonSegment(value: true, label: Text('Create account')),
              ],
              selected: {_isCreateAccount},
              onSelectionChanged: _busy
                  ? null
                  : (selection) => setState(() {
                        _isCreateAccount = selection.first;
                        if (_isCreateAccount) _regenerateChallenge();
                      }),
            ),
            const SizedBox(height: 14),
            if (_isCreateAccount) ...[
              TextField(
                controller: _name,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Full name',
                  prefixIcon: Icon(Icons.person_outline),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'Email address',
                helperText: _isCreateAccount
                    ? 'Real email required (temporary emails are blocked).'
                    : null,
                prefixIcon: const Icon(Icons.email_outlined),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: _obscurePassword,
              textInputAction: _isCreateAccount
                  ? TextInputAction.next
                  : TextInputAction.done,
              onChanged: _isCreateAccount ? (_) => setState(() {}) : null,
              onSubmitted: _isCreateAccount
                  ? null
                  : (_) => _busy ? null : _submitPasswordAuth(),
              decoration: InputDecoration(
                labelText: _isCreateAccount
                    ? 'Strong password (min 10 characters)'
                    : 'Password',
                prefixIcon: const Icon(Icons.lock_outline),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
            ),
            if (_isCreateAccount) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _ruleChip('10+ chars', pwStatus.hasMinLength),
                  _ruleChip('Uppercase', pwStatus.hasUppercase),
                  _ruleChip('Lowercase', pwStatus.hasLowercase),
                  _ruleChip('Number', pwStatus.hasDigit),
                  _ruleChip('Symbol', pwStatus.hasSpecial),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _confirmPassword,
                obscureText: _obscurePassword,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Confirm password',
                  prefixIcon: Icon(Icons.lock_reset_outlined),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _challengePrompt,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          IconButton(
                            tooltip: 'New verification question',
                            onPressed: _busy
                                ? null
                                : () => setState(_regenerateChallenge),
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _challengeAnswer,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          labelText: 'Your answer (number)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _agreedToTerms,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _agreedToTerms = v ?? false),
                title: const Text(
                  'I am at least 16 years old, agree to the Privacy Policy & Terms, and confirm this is a real personal account.',
                  style: TextStyle(fontSize: 13),
                ),
              ),
            ],
            const SizedBox(height: 14),
            FilledButton(
              onPressed: _busy ? null : _submitPasswordAuth,
              child: Text(
                _busy
                    ? 'Please wait…'
                    : (_isCreateAccount
                        ? (isFirebaseCloud
                            ? 'Create account & send verification email'
                            : 'Create account')
                        : 'Sign in'),
              ),
            ),
            if (!_isCreateAccount && isFirebaseCloud) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy ? null : _forgotPassword,
                child: const Text('Forgot password?'),
              ),
            ],
            if (_needsEmailVerification && isFirebaseCloud) ...[
              const SizedBox(height: 8),
              Card(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Email verification required before signing in. Check your Inbox or Spam folder.',
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _resendVerification,
                        icon: const Icon(Icons.mark_email_unread_outlined),
                        label: const Text('Resend verification email'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (isFirebaseCloud) ...[
              const SizedBox(height: 12),
              Text(
                'Online verified account: the same login works on the PromoMAPS website and mobile app.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ] else if (isLocalMode) ...[
              const SizedBox(height: 12),
              Text(
                'Running in offline-ready local account mode: credentials are '
                'hashed (PBKDF2-SHA256) and saved securely on this device.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ] else ...[
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Email address',
                prefixIcon: Icon(Icons.email_outlined),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            if (_codeSent) ...[
              if (_localOtpPreview != null)
                Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: ListTile(
                    leading: const Icon(Icons.verified_user_outlined),
                    title: Text('Verification code: $_localOtpPreview'),
                    subtitle: const Text(
                      'Local mode preview — tap to fill code automatically.',
                    ),
                    onTap: () => _code.text = _localOtpPreview!,
                  ),
                ),
              TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '6-digit verification code',
                  prefixIcon: Icon(Icons.pin_outlined),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
            ],
            FilledButton(
              onPressed: _busy ? null : (_codeSent ? _verifyCode : _sendCode),
              child: Text(
                _codeSent ? 'Verify and sign in' : 'Send verification code',
              ),
            ),
            if (_codeSent) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy ? null : _sendCode,
                child: const Text('Resend code'),
              ),
            ],
          ],
          const SizedBox(height: 16),
          TextButton(
            onPressed: () => context.push('/legal'),
            child: const Text('Privacy Policy & Terms'),
          ),
        ],
      ),
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

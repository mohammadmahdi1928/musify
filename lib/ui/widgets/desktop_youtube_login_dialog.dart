import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../services/stream/youtube_desktop_auth_service.dart';

Future<String?> showDesktopYouTubeLoginDialog(BuildContext context) {
  return showDialog<String>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => const _DesktopYouTubeLoginDialog(),
  );
}

class _DesktopYouTubeLoginDialog extends StatefulWidget {
  const _DesktopYouTubeLoginDialog();

  @override
  State<_DesktopYouTubeLoginDialog> createState() =>
      _DesktopYouTubeLoginDialogState();
}

class _DesktopYouTubeLoginDialogState
    extends State<_DesktopYouTubeLoginDialog> {
  final _authService = YouTubeDesktopAuthService();
  final _cookieCtrl = TextEditingController();
  bool _signingIn = false;
  String? _errorMessage;

  @override
  void dispose() {
    _authService.dispose();
    _cookieCtrl.dispose();
    super.dispose();
  }

  Future<void> _startBrowserSignIn() async {
    if (_signingIn) return;
    setState(() {
      _signingIn = true;
      _errorMessage = null;
    });
    try {
      final cookies = await _authService.signInWithDesktopBrowser();
      if (!mounted) return;
      Navigator.of(context).pop(cookies);
    } on YouTubeDesktopAuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _signingIn = false;
        _errorMessage = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _signingIn = false;
        _errorMessage = e.toString();
      });
    }
  }

  void _submitManualCookies() {
    final l10n = context.l10n;
    final normalized =
        YouTubeDesktopAuthService.normalizeManualCookieInput(_cookieCtrl.text);
    if (normalized == null) {
      setState(() {
        _errorMessage = l10n.t(
          'Invalid cookies. Make sure the Cookie header from music.youtube.com includes SAPISID or __Secure-3PAPISID.',
          'کوکی نامعتبر است. مطمئن شوید هدر Cookie از music.youtube.com شامل SAPISID یا __Secure-3PAPISID باشد.',
        );
      });
      return;
    }
    Navigator.of(context).pop(normalized);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final palette = context.musifyPalette;

    return Dialog(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 16,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: palette.borderSubtle),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.play_circle_filled_rounded,
                    color: scheme.primary,
                    size: 26,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l10n.t(
                        'Sign in to YouTube Music',
                        'ورود به یوتیوب موزیک',
                      ),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.t('Close', 'بستن'),
                    onPressed: () {
                      _authService.cancel();
                      Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                l10n.t(
                  'Musify will open a clean Chrome/Edge sign-in window. Once you sign in to Google and YouTube Music loads, your session connects automatically.',
                  'موزیفای یک پنجره جدید Chrome/Edge باز می‌کند. پس از ورود به حساب گوگل و باز شدن YouTube Music، اتصال به صورت خودکار انجام می‌شود.',
                ),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _signingIn ? null : _startBrowserSignIn,
                  icon: _signingIn
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.open_in_browser_rounded),
                  label: Text(
                    _signingIn
                        ? l10n.t(
                            'Waiting for sign-in in browser...',
                            'در انتظار ورود در مرورگر...',
                          )
                        : l10n.t(
                            'Sign in with Chrome / Edge',
                            'ورود با مرورگر Chrome / Edge',
                          ),
                  ),
                ),
              ),
              if (_signingIn) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: () {
                      _authService.cancel();
                      setState(() => _signingIn = false);
                    },
                    child: Text(l10n.cancel),
                  ),
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: scheme.error.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onErrorContainer,
                        ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Theme(
                data: Theme.of(context)
                    .copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(top: 8),
                  title: Text(
                    l10n.t(
                      'Google blocked browser sign-in? Paste cookies manually',
                      'گوگل اجازه ورود در مرورگر نداد؟ وارد کردن دستی کوکی',
                    ),
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                  children: [
                    Text(
                      l10n.t(
                        'Open music.youtube.com in your normal browser -> Press F12 -> Network tab -> Click any request -> Copy the "Cookie" header and paste it below:',
                        'در مرورگر عادی خود وارد music.youtube.com شوید -> کلید F12 -> تب Network -> یکی از درخواست‌ها را باز کنید -> مقدار هدر Cookie را کپی و اینجا وارد کنید:',
                      ),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _cookieCtrl,
                      maxLines: 3,
                      minLines: 2,
                      decoration: InputDecoration(
                        hintText: 'SAPISID=...; __Secure-3PAPISID=...;',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: FilledButton.tonal(
                        onPressed: _submitManualCookies,
                        child: Text(
                          l10n.t('Connect with Cookies', 'اتصال با کوکی'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

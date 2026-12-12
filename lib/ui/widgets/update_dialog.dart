import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n/app_strings.dart';
import '../../services/update/app_update_service.dart';

Future<void> showUpdateAvailableDialog(
  BuildContext context,
  AppUpdateInfo info,
) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: !info.isForced,
    builder: (ctx) {
      final l10n = ctx.l10n;
      final scheme = Theme.of(ctx).colorScheme;
      return PopScope(
        canPop: !info.isForced,
        child: AlertDialog(
          icon: Icon(
            Icons.system_update_rounded,
            size: 32,
            color: scheme.primary,
          ),
          title: Text(
            l10n.t('Update Available', 'نسخه جدید منتشر شد'),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380, maxHeight: 320),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'v${info.currentVersion}  →  v${info.latestVersion}',
                      textDirection: TextDirection.ltr,
                      style: Theme.of(ctx).textTheme.labelLarge?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  if (info.releaseNotes.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      l10n.t("What's new", 'تغییرات این نسخه'),
                      style: Theme.of(ctx).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      info.releaseNotes,
                      style: Theme.of(ctx).textTheme.bodyMedium,
                    ),
                  ] else ...[
                    const SizedBox(height: 12),
                    Text(
                      l10n.t(
                        'A newer version of Musify is ready to download with improvements and bug fixes.',
                        'نسخه جدیدتر موزیفای همراه با بهبودها و رفع باگ‌ها آماده دانلود است.',
                      ),
                      style: Theme.of(ctx).textTheme.bodyMedium,
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            if (!info.isForced)
              TextButton(
                onPressed: () async {
                  await AppUpdateService.instance.dismissForNow(info.tagName);
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: Text(l10n.t('Later', 'بعداً')),
              ),
            FilledButton.icon(
              onPressed: () async {
                final uri = Uri.parse(info.downloadUrl);
                final ok = await launchUrl(
                  uri,
                  mode: LaunchMode.externalApplication,
                );
                if (!ok) {
                  await launchUrl(
                    Uri.parse(info.releasePageUrl),
                    mode: LaunchMode.externalApplication,
                  );
                }
                if (!info.isForced && ctx.mounted) {
                  Navigator.of(ctx).pop();
                }
              },
              icon: const Icon(Icons.download_rounded, size: 18),
              label: Text(l10n.t('Download Update', 'دانلود آپدیت')),
            ),
          ],
        ),
      );
    },
  );
}

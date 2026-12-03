import 'package:flutter/material.dart';

import '../api_client.dart';
import '../language.dart';
import '../theme.dart';

/// Persistent controller for switching identities in the isolated trial.
/// It stays outside the navigator while the old route tree is disposed.
class TrialBanner extends StatefulWidget {
  const TrialBanner({super.key, required this.api, required this.onRoleChanged,
    required this.onRoleChanging, required this.onRoleChangeFailed, this.messengerKey});
  final ApiClient api;
  final ValueChanged<String> onRoleChanged;
  final Future<void> Function() onRoleChanging;
  final VoidCallback onRoleChangeFailed;
  final GlobalKey<ScaffoldMessengerState>? messengerKey;

  @override
  State<TrialBanner> createState() => TrialBannerState();
}

class TrialBannerState extends State<TrialBanner> {
  bool _busy = false;

  Future<void> select(String role) async {
    if (_busy || (role != 'customer' && role != 'vendor')) return;
    setState(() => _busy = true);
    final api = widget.api;
    final attempt = api.beginTrialRoleRequest();
    var changing = false;
    try {
      final token = await api.requestTrialRole(role);
      final committed = await api.commitTrialRole(
        token,
        attempt: attempt,
        isCurrent: () => mounted && widget.api == api,
        beforeActivate: () {
          changing = true;
          return widget.onRoleChanging();
        },
      );
      if (!mounted) return;
      if (committed) {
        widget.onRoleChanged(role);
      } else if (changing) {
        widget.onRoleChangeFailed();
      }
    } catch (_) {
      if (mounted) {
        if (changing) widget.onRoleChangeFailed();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final messenger = widget.messengerKey?.currentState ??
              ScaffoldMessenger.maybeOf(context);
          messenger?.showSnackBar(SnackBar(content: Text(context.tr(
              '切換失敗，請重試', 'Could not switch identity. Try again.'))));
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> open(BuildContext context) async {
    if (_busy) return;
    final role = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final t = dialogContext.tr;
        Widget roleOption({
          required String value,
          required IconData icon,
          required String title,
          required String subtitle,
          required Color accent,
          required Color tint,
        }) {
          return Material(
            color: tint,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: accent.withValues(alpha: 0.32)),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => Navigator.of(dialogContext).pop(value),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(icon, color: Colors.white, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: CgColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: CgColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 20, color: accent),
                  ],
                ),
              ),
            ),
          );
        }

        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
          contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
          title: Text(
            t('切換身份', 'Switch identity'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  roleOption(
                    value: 'customer',
                    icon: Icons.person_outline_rounded,
                    title: t('顧客', 'Customer'),
                    subtitle: t('瀏覽香港商圈優惠、領券與卡包', 'Browse deals, claim & wallet'),
                    accent: CgColors.primary,
                    tint: const Color(0xFFFFF5F4),
                  ),
                  const SizedBox(height: 10),
                  roleOption(
                    value: 'vendor',
                    icon: Icons.storefront_outlined,
                    title: t('商戶', 'Merchant'),
                    subtitle: t('掃碼核銷、發券與查看經營報表', 'Scan vouchers & view reports'),
                    accent: const Color(0xFFB7791F),
                    tint: const Color(0xFFFFFBF2),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(t('取消', 'Cancel')),
            ),
          ],
        );
      },
    );
    if (role != null && mounted) await select(role);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

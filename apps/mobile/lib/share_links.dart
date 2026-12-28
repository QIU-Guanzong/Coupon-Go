import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'language.dart';
import 'widgets/widgets.dart';

final _couponRoute = RegExp(r'^/coupon/([1-9][0-9]{0,9})(?:-([a-f0-9]{24}))?$');
final _packageRoute = RegExp(r'^/package/([1-9][0-9]{0,9})(?:-([a-f0-9]{24}))?$');
final _shopRoute = RegExp(r'^/shop/([1-9][0-9]{0,9})(?:-([a-f0-9]{24}))?$');
final _giftRoute = RegExp(r'^/gift/([A-Za-z0-9_-]{32}\.[a-f0-9]{64})$');

({int id, String? key})? sharedCouponRoute(String route) {
  final match = _couponRoute.firstMatch(route);
  final id = int.tryParse(match?.group(1) ?? '');
  return id != null && id <= 2147483647 ? (id: id, key: match?.group(2)) : null;
}

({int id, String? key})? sharedPackageRoute(String route) {
  final match = _packageRoute.firstMatch(route);
  final id = int.tryParse(match?.group(1) ?? '');
  return id != null && id <= 2147483647 ? (id: id, key: match?.group(2)) : null;
}

({int id, String? key})? sharedShopLinkRoute(String route) {
  final match = _shopRoute.firstMatch(route);
  final id = int.tryParse(match?.group(1) ?? '');
  return id != null && id <= 2147483647 ? (id: id, key: match?.group(2)) : null;
}

int? sharedShopRoute(String route) => sharedShopLinkRoute(route)?.id;

String? couponGiftToken(String route) => _giftRoute.firstMatch(route)?.group(1);

bool get customerShareAvailable => customerShareUri('coupon', '1') != null;

String? customerShareTokenUrl;

String? publicPortalLinkFrom(Uri current) {
  if (!const {'http', 'https'}.contains(current.scheme) ||
      current.host.isEmpty ||
      current.userInfo.isNotEmpty) {
    return null;
  }
  final path = current.path.endsWith('/index.html')
      ? current.resolve('.').path
      : current.path.endsWith('/')
          ? current.path
          : '${current.path}/';
  return Uri.parse(current.origin).replace(path: path).toString();
}

String publicPortalLink(
    {String fallback = 'https://gavin.astock.top/coupongo/'}) {
  const configured = String.fromEnvironment('PUBLIC_WEB_URL');
  final current = kIsWeb ? Uri.base : Uri.tryParse(configured);
  return (current == null ? null : publicPortalLinkFrom(current)) ?? fallback;
}

Uri? customerShareUri(String kind, String id) {
  const configured = String.fromEnvironment('PUBLIC_WEB_URL');
  final current = kIsWeb ? Uri.base : Uri.tryParse(configured);
  return current == null ? null : customerShareUriFrom(current, kind, id);
}

Uri? customerShareUriFrom(Uri current, String kind, String id) {
  final route = '/$kind/$id';
  if ((sharedCouponRoute(route) == null &&
          sharedPackageRoute(route) == null &&
          sharedShopRoute(route) == null &&
          couponGiftToken(route) == null) ||
      !const {'http', 'https'}.contains(current.scheme) ||
      current.host.isEmpty ||
      current.userInfo.isNotEmpty) {
    return null;
  }
  final path = current.path.endsWith('/index.html')
      ? current.resolve('.').path
      : current.path.endsWith('/')
          ? current.path
          : '${current.path}/';
  return Uri.parse(current.origin).replace(path: path, fragment: route);
}

Future<void> showCustomerShare(
  BuildContext context, {
  required String title,
  required Uri uri,
  String? message,
  String? sharePitch,
  String? badgeLabel,
}) {
  final pitch = (sharePitch ?? '').trim();
  final combinedText = pitch.isNotEmpty ? '$pitch\n$uri' : uri.toString();
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (pitch.isNotEmpty) ...[
              Container(
                key: const ValueKey('share-pitch-card'),
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFAF7F2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE8DFD3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (badgeLabel != null && badgeLabel.trim().isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFC82832),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          badgeLabel.trim(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(
                      pitch,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: Color(0xFF1C1715),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (message != null) ...[Text(message), const SizedBox(height: 10)],
            SelectableText(
              uri.toString(),
              style: const TextStyle(fontSize: 12, color: Color(0xFF5D534B)),
            ),
          ],
        ),
      ),
      actionsAlignment: MainAxisAlignment.end,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(context.tr('關閉', 'Close')),
        ),
        TextButton.icon(
          onPressed: () async {
            try {
              await Clipboard.setData(ClipboardData(text: uri.toString()));
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
                showCgToast(context, context.tr('已複製連結', 'Link copied'));
              }
            } catch (_) {
              if (context.mounted) {
                showCgToast(context,
                    context.tr('請選取並複製連結', 'Select the link to copy it'));
              }
            }
          },
          icon: const Icon(Icons.link, size: 17),
          label: Text(context.tr('複製連結', 'Copy link')),
        ),
        if (pitch.isNotEmpty) ...[
          TextButton.icon(
            key: const ValueKey('share-copy-pitch'),
            onPressed: () async {
              final copiedMsg = context.tr(
                '已複製推介文案及連結',
                'Invite & link copied',
              );
              try {
                await Clipboard.setData(ClipboardData(text: combinedText));
                if (dialogContext.mounted) {
                  Navigator.of(dialogContext).pop();
                }
                if (context.mounted) showCgToast(context, copiedMsg);
              } catch (_) {
                if (context.mounted) {
                  showCgToast(
                    context,
                    context.tr('請選取並複製連結', 'Select the link to copy it'),
                  );
                }
              }
            },
            icon: const Icon(Icons.copy_all_rounded, size: 17),
            label: Text(context.tr('複製推介文案', 'Copy invite')),
          ),
          FilledButton.icon(
            key: const ValueKey('share-whatsapp-btn'),
            onPressed: () async {
              final fallbackMsg = context.tr(
                '已複製推介文案，請貼到 WhatsApp 傳送。',
                'Invite copied for WhatsApp.',
              );
              final waUri = Uri.parse(
                'https://wa.me/?text=${Uri.encodeComponent(combinedText)}',
              );
              final opened = await launchUrl(
                waUri,
                mode: LaunchMode.externalApplication,
              ).catchError((_) => false);
              if (!opened) {
                await Clipboard.setData(ClipboardData(text: combinedText));
                if (dialogContext.mounted) {
                  Navigator.of(dialogContext).pop();
                }
                if (context.mounted) showCgToast(context, fallbackMsg);
              }
            },
            icon: const Icon(Icons.send_rounded, size: 16),
            label: Text(context.tr('WhatsApp 傳送', 'WhatsApp')),
          ),
        ],
        if (!kIsWeb)
          Builder(
              builder: (buttonContext) => FilledButton.icon(
                    onPressed: () async {
                      final box =
                          buttonContext.findRenderObject() as RenderBox?;
                      try {
                        await SharePlus.instance.share(ShareParams(
                          text: combinedText,
                          sharePositionOrigin: box == null
                              ? null
                              : box.localToGlobal(Offset.zero) & box.size,
                        ));
                      } catch (_) {
                        if (context.mounted) {
                          showCgToast(
                              context,
                              context.tr(
                                  '請複製連結分享', 'Copy the link to share it'));
                        }
                      }
                    },
                    icon: const Icon(Icons.share_outlined),
                    label: Text(context.tr('分享', 'Share')),
                  )),
      ],
    ),
  );
}

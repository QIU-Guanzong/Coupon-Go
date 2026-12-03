import 'package:flutter/material.dart';

import '../api_client.dart';
import '../discovery_location.dart';
import '../language.dart';
import '../models.dart';
import '../qbot_offers.dart';
import '../widgets/widgets.dart';
import '../widgets/shop_discovery_card.dart';
import 'bargain.dart';
import 'customer.dart';
import 'packages.dart';
import '../theme.dart';

/// Present simple model formatting without modifying the stored chat history.
/// Unmatched markup is kept as ordinary text; no HTML or links are executed.
TextSpan formatQBotAnswer(String raw) {
  final text = raw.replaceAllMapped(
    RegExp(r'^([ \t]*)[-*] (?=\S)', multiLine: true),
    (match) => '${match[1]}• ',
  );
  final spans = <InlineSpan>[];
  var offset = 0;
  for (final match in RegExp(r'\*\*([^\n]+?)\*\*').allMatches(text)) {
    if (match.start > offset) {
      spans.add(TextSpan(text: text.substring(offset, match.start)));
    }
    spans.add(TextSpan(
        text: match[1], style: const TextStyle(fontWeight: FontWeight.bold)));
    offset = match.end;
  }
  if (offset < text.length) spans.add(TextSpan(text: text.substring(offset)));
  return TextSpan(children: spans);
}

typedef _PackageComparison = ({
  int people,
  String budget,
  String preference,
  bool perPerson
});
const _packagePreferences = {
  'hotpot': ('火鍋', 'Hot pot'),
  'sushi': ('壽司', 'Sushi'),
  'dim_sum': ('點心', 'Dim sum'),
  'coffee': ('咖啡', 'Coffee'),
  'vegetarian': ('素食', 'Vegetarian'),
  'cantonese': ('粵菜', 'Cantonese'),
  'seafood': ('海鮮', 'Seafood'),
  'sichuan': ('川菜', 'Sichuan'),
};

class _PackageComparisonDialog extends StatefulWidget {
  const _PackageComparisonDialog(
      {this.budgetOnly = false,
      this.initialBudget = '',
      this.perPerson = false});

  final bool budgetOnly, perPerson;
  final String initialBudget;

  @override
  State<_PackageComparisonDialog> createState() =>
      _PackageComparisonDialogState();
}

class _PackageComparisonDialogState extends State<_PackageComparisonDialog> {
  final _form = GlobalKey<FormState>();
  final _people = TextEditingController(text: '2');
  late final _budget = TextEditingController(text: widget.initialBudget);
  bool _submitted = false;
  String _preference = '';
  late bool _perPerson = widget.perPerson;

  @override
  void dispose() {
    _people.dispose();
    _budget.dispose();
    super.dispose();
  }

  void _submit() {
    if (_submitted || !_form.currentState!.validate()) return;
    _submitted = true;
    Navigator.pop<_PackageComparison>(context, (
      people: int.parse(_people.text.trim()),
      budget: _budget.text.trim(),
      preference: _preference,
      perPerson: _perPerson,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(widget.budgetOnly
          ? t('調整預算', 'Adjust budget')
          : t('比較套餐', 'Compare packages')),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!widget.budgetOnly) ...[
              TextFormField(
                key: const ValueKey('qbot-compare-people'),
                controller: _people,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: t('用餐人數', 'Party size')),
                validator: (value) =>
                    RegExp(r'^[1-9][0-9]?$').hasMatch(value?.trim() ?? '')
                        ? null
                        : t('請輸入 1 至 99 人。', 'Enter 1 to 99 people.'),
              ),
              const SizedBox(height: 12),
            ] else ...[
              DropdownButtonFormField<bool>(
                initialValue: _perPerson,
                decoration:
                    InputDecoration(labelText: t('預算方式', 'Budget type')),
                items: [
                  DropdownMenuItem(
                      value: false, child: Text(t('整份預算', 'Total budget'))),
                  DropdownMenuItem(
                      value: true, child: Text(t('每人預算', 'Per-person budget'))),
                ],
                onChanged: (value) =>
                    setState(() => _perPerson = value ?? false),
              ),
              const SizedBox(height: 12),
            ],
            TextFormField(
              key: const ValueKey('qbot-compare-budget'),
              controller: _budget,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: widget.budgetOnly
                    ? t(r'金額（HK$，可留空）', r'Amount (HK$, optional)')
                    : t(r'整份預算（HK$，可留空）', r'Total budget (HK$, optional)'),
                prefixText: r'HK$ ',
              ),
              validator: (value) {
                final budget = value?.trim() ?? '';
                if (budget.isEmpty ||
                    RegExp(r'^[0-9]{1,8}(?:\.[0-9]{1,2})?$').hasMatch(budget)) {
                  return null;
                }
                return t('請輸入港元金額，最多兩位小數。',
                    'Enter an HK dollar amount with up to two decimals.');
              },
              onFieldSubmitted: (_) => _submit(),
            ),
            if (!widget.budgetOnly) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const ValueKey('qbot-compare-preference'),
                initialValue: _preference,
                isExpanded: true,
                decoration:
                    InputDecoration(labelText: t('口味偏好', 'Cuisine preference')),
                onChanged: (value) => setState(() => _preference = value ?? ''),
                items: [
                  DropdownMenuItem(
                      value: '', child: Text(t('不限口味', 'Any cuisine'))),
                  for (final entry in _packagePreferences.entries)
                    DropdownMenuItem(
                        value: entry.key,
                        child: Text(t(entry.value.$1, entry.value.$2))),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          key: const ValueKey('qbot-compare-submit'),
          onPressed: _submit,
          child: Text(t('查詢套餐', 'Find packages')),
        ),
      ],
    );
  }
}

/// Q仔 uses the Coupon GO server for catalog-grounded answers.
class QBotScreen extends StatefulWidget {
  const QBotScreen({super.key, required this.api});
  final ApiClient api;

  @override
  State<QBotScreen> createState() => _QBotScreenState();
}

class _QBotScreenState extends State<QBotScreen> {
  final _ctrl = TextEditingController();
  final _scroll = ScrollController();
  final _messages = <(String, String, String?, List<QBotOffer>, List<Shop>)>[];
  Map<String, dynamic>? _shoppingContext;
  bool _locating = false;
  bool _failedLocal = false;
  String? _failedPreference;
  ({double lat, double lng})? _location;
  ({double lat, double lng})? _devicePosition;
  ({double lat, double lng})? _activePosition;
  ({
    String kind,
    String question,
    bool needsLocation,
    bool empty
  })? _latestLookup;
  String? _failedLookupQuestion;
  static final _nearbyMention = RegExp(
      r'附近|周邊|周边|就近|離我最近|\b(?:nearby|near me|around me|closest)\b',
      caseSensitive: false);
  QBotOffer? _openingOffer;
  bool _sending = false;
  bool _failed = false;
  bool _rateLimited = false;
  bool _invalidInput = false;
  bool _askingPermission = false;
  bool _editingComparison = false;
  bool _allowedCatalogForThisVisit = false;
  bool _failedComparison = false;
  bool _allowedForThisVisit = false;
  int _conversation = 0;

  @override
  void dispose() {
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        final end = _scroll.position.maxScrollExtent;
        if (MediaQuery.disableAnimationsOf(context)) {
          _scroll.jumpTo(end);
        } else {
          _scroll.animateTo(end,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic);
        }
      }
    });
  }

  Future<void> _openComparison({bool budgetOnly = false}) async {
    if (_editingComparison || _askingPermission || _sending) return;
    final generation = _conversation;
    _editingComparison = true;
    final state = _shoppingContext;
    final each = state?['per_person'];
    final comparison = await showDialog<_PackageComparison>(
      context: context,
      builder: (_) => _PackageComparisonDialog(
        budgetOnly: budgetOnly,
        initialBudget: budgetOnly
            ? '${each ?? state?['total'] ?? state?['pending_budget'] ?? ''}'
            : '',
        perPerson: budgetOnly && each != null,
      ),
    );
    _editingComparison = false;
    if (!mounted || comparison == null || generation != _conversation) return;
    final total = comparison.budget;
    final amount = 'HK\$$total';
    if (budgetOnly) {
      final t = context.tr;
      final question = total.isEmpty
          ? t('不限預算', 'Any budget')
          : comparison.perPerson
              ? t('每人預算 $amount', 'Per person $amount')
              : t('總預算 $amount', 'Total budget $amount');
      await _ask(question, localLookup: true, position: _activePosition);
      return;
    }
    final question = context.tr(
      '比較${comparison.people}人套餐${total.isEmpty ? '' : '，總預算$amount'}',
      'Compare packages for ${comparison.people}${total.isEmpty ? '' : ', total budget $amount'}',
    );
    final selected = _packagePreferences[comparison.preference];
    final description = selected == null
        ? question
        : '$question · ${context.tr('偏好 ${selected.$1}', 'I prefer ${selected.$2}')}';
    await _ask(description,
        catalogComparison: true,
        preference: selected == null ? null : comparison.preference,
        position: _activePosition);
  }

  Future<void> _chooseArea(
      {String? followUp, bool locationUnavailable = false}) async {
    final generation = _conversation;
    final lookup = _latestLookup;
    final pendingQuestion = followUp ??
        (lookup?.kind == 'nearby' || lookup?.needsLocation == true
            ? lookup?.question
            : null);
    final area = await showModalBottomSheet<(String, String)>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (sheet) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: ListView(
          shrinkWrap: true,
          children: [
            Text(sheet.tr('選擇地區', 'Choose a district'),
                style: Theme.of(sheet).textTheme.titleLarge),
            if (locationUnavailable) ...[
              const SizedBox(height: 4),
              Text(sheet.tr('未能取得位置。選一個地區繼續搜尋。',
                  'Location is unavailable. Choose a district to keep searching.')),
            ],
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final area in const [
                ('中環', 'Central'),
                ('灣仔', 'Wan Chai'),
                ('銅鑼灣', 'Causeway Bay'),
                ('尖沙咀', 'Tsim Sha Tsui'),
                ('旺角', 'Mong Kok'),
                ('觀塘', 'Kwun Tong'),
                ('沙田', 'Sha Tin'),
                ('荃灣', 'Tsuen Wan'),
                ('香港島', 'Hong Kong Island'),
                ('九龍', 'Kowloon'),
                ('新界', 'New Territories'),
              ])
                ActionChip(
                    backgroundColor: const Color(0xFFFFF6F5),
                    side: const BorderSide(color: Color(0xFFEFDAD7)),
                    label: Text(sheet.tr(area.$1, area.$2)),
                    onPressed: () => Navigator.pop(sheet, area)),
            ]),
          ],
        ),
      ),
    );
    if (!mounted || area == null || generation != _conversation) return;
    final t = context.tr;
    final name = t(area.$1, area.$2);
    final question = pendingQuestion != null
        ? '$pendingQuestion · $name'
        : _shoppingContext?['package'] == true
            ? name
            : t('${area.$1}有咩優惠？', 'Offers in ${area.$2}?');
    await _ask(question, localLookup: true, lookupQuestion: pendingQuestion);
  }

  Future<void> _useLocation({String? followUp}) async {
    if (_locating || _sending || _askingPermission) return;
    final generation = _conversation;
    final lookup = _latestLookup;
    final pendingQuestion =
        followUp ?? (lookup?.needsLocation == true ? lookup?.question : null);
    setState(() => _locating = true);
    try {
      final position = await findDiscoveryPosition();
      if (!mounted || generation != _conversation) return;
      if (position != null) {
        _devicePosition = position;
        await _ask(
            pendingQuestion ??
                context.tr('我附近有咩優惠？', 'What offers are near me?'),
            localLookup: true,
            position: position);
        return;
      }
    } catch (_) {
      // Choosing a district is also available when the OS location fails.
    } finally {
      if (mounted) setState(() => _locating = false);
    }
    if (mounted && generation == _conversation) {
      _devicePosition = null;
      await _chooseArea(followUp: pendingQuestion, locationUnavailable: true);
    }
  }

  Future<bool> _confirmSharing({required bool catalogComparison}) async {
    if (catalogComparison
        ? _allowedCatalogForThisVisit
        : _allowedForThisVisit) {
      return true;
    }
    if (_askingPermission) return false;
    _askingPermission = true;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(dialog.tr('使用 Q仔', 'Use Q仔')),
        content: Text(catalogComparison
            ? dialog.tr(
                'Q仔會用本次對話的地區、人數、預算和口味查詢 Coupon GO 套餐，不會把對話傳送給外部模型。',
                'Q仔 checks the Coupon GO catalogue using the district, party size, budget and cuisine from this conversation. This lookup does not send your chat to external models.',
              )
            : dialog.tr(
                '自由問答可能會把你的問題及最近最多 6 則對話傳送給 DeepSeek、Google Gemini 或 OpenAI。地區和固定格式的套餐比較直接查詢 Coupon GO 目錄。請勿輸入密碼、驗證碼、兌換碼或其他個人資料。',
                'Free-form questions and up to 6 recent messages may be sent to DeepSeek, Google Gemini or OpenAI. District searches and fixed-format package comparisons check the Coupon GO catalog directly. Do not enter passwords, verification codes, redemption codes or other personal information.',
              )),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(dialog.tr('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.tr('同意並送出', 'Agree and send')),
          ),
        ],
      ),
    );
    _askingPermission = false;
    if (!mounted || accepted != true) return false;
    if (catalogComparison) {
      _allowedCatalogForThisVisit = true;
    } else {
      _allowedForThisVisit = true;
    }
    return true;
  }

  Future<void> _ask(String input,
      {bool retry = false,
      bool catalogComparison = false,
      bool localLookup = false,
      String? preference,
      String? lookupQuestion,
      ({double lat, double lng})? position}) async {
    final q = input.trim();
    final searchPosition = position ??
        (!localLookup && !catalogComparison && _nearbyMention.hasMatch(q)
            ? _devicePosition
            : null);
    final useCatalog = localLookup || searchPosition != null;
    if (_editingComparison ||
        _sending ||
        q.isEmpty ||
        (!useCatalog &&
            !await _confirmSharing(catalogComparison: catalogComparison))) {
      return;
    }
    if (!mounted || _sending) return;
    final id = _conversation;
    final history = _messages.take(_messages.length - (retry ? 1 : 0)).toList();
    final previous = history.skip(history.length > 6 ? history.length - 6 : 0);
    final english = LanguageScope.of(context).english;
    setState(() {
      if (!retry) _messages.add(('user', q, null, const [], const []));
      _location = searchPosition;
      _latestLookup = null;
      _sending = true;
      _failed = false;
      _rateLimited = false;
      _invalidInput = false;
      // A suggested question should not erase a different draft in the composer.
      if (!catalogComparison && !retry && _ctrl.text.trim() == q) _ctrl.clear();
    });
    _scrollDown();
    try {
      final data = await widget.api.post('/qbot/chat', body: {
        'message': q,
        'language': english ? 'en' : 'zh-Hant',
        if (catalogComparison) 'comparison_form': true,
        if (!catalogComparison && !useCatalog && _allowedForThisVisit)
          'allow_provider_fallback': true,
        if (_shoppingContext != null) 'shopping_context': _shoppingContext,
        if (preference != null) 'preference': preference,
        if (searchPosition != null)
          'location': {'lat': searchPosition.lat, 'lng': searchPosition.lng},
        'history': [
          if (!catalogComparison && !useCatalog)
            for (final m in previous)
              {
                'role': m.$1,
                'text': m.$2.characters.take(1100).toString(),
              },
        ],
      }).timeout(const Duration(seconds: 35));
      if (!mounted || id != _conversation) return;
      final answer = data['answer'];
      if (answer is! String || answer.trim().isEmpty) {
        throw const FormatException('missing answer');
      }
      setState(() {
        final offers = QBotOffer.parse(data['offers']);
        final places = [
          if (data['places'] case final List places)
            for (final row in places.whereType<Map<String, dynamic>>().take(6))
              if (row['shop_id'] is int && row['shop_name'] is String)
                Shop.fromJson(row),
        ];
        final kind = data['result_kind'];
        final needsLocation = data['needs_location'] == true;
        if (kind == 'package' || kind == 'nearby' || needsLocation) {
          _latestLookup = (
            kind: kind is String ? kind : 'nearby',
            question: lookupQuestion ?? q,
            needsLocation: needsLocation,
            empty: offers.isEmpty && places.isEmpty,
          );
        }
        if (data['shopping_context'] case final Map<String, dynamic> options) {
          _shoppingContext = options;
          if (!needsLocation) {
            _activePosition =
                options['district'] == null ? searchPosition : null;
          }
        }
        _messages.add((
          'assistant',
          answer,
          data['points_balance'] is int ? '${data['points_balance']}' : null,
          offers,
          places,
        ));
      });
    } catch (error) {
      if (mounted && id == _conversation) {
        setState(() {
          _failed = true;
          _failedComparison = catalogComparison;
          _failedLocal = useCatalog;
          _failedPreference = preference;
          _failedLookupQuestion = lookupQuestion;
          _rateLimited = error is ApiException && error.status == 429;
          _invalidInput = error is ApiException && error.status == 422;
          if (_invalidInput) {
            if (!catalogComparison && _ctrl.text.isEmpty) _ctrl.text = q;
            if (_messages.isNotEmpty && _messages.last.$1 == 'user') {
              _messages.removeLast();
            }
          }
        });
      }
    } finally {
      if (mounted && id == _conversation) {
        final following =
            !_scroll.hasClients || _scroll.position.extentAfter < 80;
        setState(() => _sending = false);
        if (following) _scrollDown();
      }
    }
  }

  Future<void> _openOffer(QBotOffer offer) async {
    if (_openingOffer != null) return;
    final generation = _conversation;
    final session = widget.api.sessionRevision;
    setState(() => _openingOffer = offer);
    try {
      final Widget page;
      switch (offer.kind) {
        case QBotOfferKind.coupon:
          final data = await widget.api.couponDetails(offer.id);
          final raw = data['coupon'];
          if (raw is! Map<String, dynamic> || raw['id'] != offer.id) {
            throw const FormatException('invalid coupon');
          }
          page = CouponDetailScreen(
            api: widget.api,
            coupon: Coupon.fromJson(raw),
            initialDetail: data,
            detailSession: session,
          );
        case QBotOfferKind.package:
          page = PackageDetailScreen(api: widget.api, packageId: offer.id);
        case QBotOfferKind.bargain:
          final rows = await widget.api.bargainCampaigns();
          final raw = rows
              .whereType<Map<String, dynamic>>()
              .where((row) => row['id'] == offer.id)
              .firstOrNull;
          if (raw == null || raw['status'] != 'active') {
            throw const FormatException('unavailable campaign');
          }
          final campaign = BargainCampaign.fromJson(raw);
          if (campaign.isSoldOut ||
              !(campaign.expiresAt?.isAfter(DateTime.now()) ?? false)) {
            throw const FormatException('unavailable campaign');
          }
          page = BargainCampaignScreen(api: widget.api, campaign: campaign);
      }
      if (!mounted ||
          generation != _conversation ||
          session != widget.api.sessionRevision) {
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    } catch (_) {
      if (mounted && generation == _conversation) {
        showCgToast(context,
            context.tr('暫時未能開啟，請重試。', 'Could not open this offer. Try again.'));
      }
    } finally {
      if (mounted && generation == _conversation) {
        setState(() => _openingOffer = null);
      }
    }
  }

  Widget _offerTile(QBotOffer offer) {
    final (label, icon, accent, bg) = switch (offer.kind) {
      QBotOfferKind.coupon => (
          context.tr('優惠券', 'Coupon'),
          Icons.confirmation_number_outlined,
          CgColors.primary,
          const Color(0xFFFFF1F1),
        ),
      QBotOfferKind.package => (
          context.tr('套餐', 'Package'),
          Icons.restaurant_menu_rounded,
          const Color(0xFF995400),
          const Color(0xFFFFF6E5),
        ),
      QBotOfferKind.bargain => (
          context.tr('砍價', 'Bargain'),
          Icons.bolt_rounded,
          const Color(0xFF7B1FA2),
          const Color(0xFFF6EFFB),
        ),
    };
    final price = offer.price;
    final each = offer.perPerson;
    final cost = price == null
        ? null
        : price == 0 && offer.kind == QBotOfferKind.coupon
            ? context.tr('免費領取', 'Free to claim')
            : each == null
                ? formatHkd(price)
                : context.tr('${formatHkd(price)} · 人均約 ${formatHkd(each)}',
                    '${formatHkd(price)} · about ${formatHkd(each)} per person');
    return Card(
      margin: const EdgeInsets.only(top: 8),
      elevation: 0,
      color: const Color(0xFFFFFCFB),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFEDE0DD)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        key: ValueKey('qbot-offer-${offer.kind.name}-${offer.id}'),
        enabled: _openingOffer == null,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        leading: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: accent, size: 19),
        ),
        title: Text(
          offer.name,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            '$label · ${offer.shop}${cost == null ? '' : '\n$cost'}',
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.35,
              color: CgColors.textSecondary,
            ),
          ),
        ),
        trailing: identical(_openingOffer, offer)
            ? const SizedBox.square(
                dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: bg,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.chevron_right, size: 18, color: accent),
              ),
        onTap: () => _openOffer(offer),
      ),
    );
  }

  /// Displays active shopping context without using Card or ActionChip so test
  /// widget-type counts remain exact.
  Widget _activeContextStrip() {
    final ctx = _shoppingContext;
    if (ctx == null) return const SizedBox.shrink();
    final t = context.tr;
    final tags = <(IconData, String, VoidCallback?)>[];
    if (ctx['district'] case final String d when d.trim().isNotEmpty) {
      tags.add((Icons.place_outlined, d, _sending ? null : _chooseArea));
    }
    if (ctx['people'] case final num p when p > 0) {
      tags.add((
        Icons.people_outline_rounded,
        t('${p.toInt()} 位', 'Party of ${p.toInt()}'),
        _sending ? null : _openComparison,
      ));
    }
    final perP = ctx['per_person'];
    final tot = ctx['total'];
    if (perP != null && '$perP'.trim().isNotEmpty) {
      tags.add((
        Icons.payments_outlined,
        t('人均 HK\$$perP', 'HK\$$perP/pp'),
        _sending ? null : () => _openComparison(budgetOnly: true),
      ));
    } else if (tot != null && '$tot'.trim().isNotEmpty) {
      tags.add((
        Icons.payments_outlined,
        t('預算 HK\$$tot', 'Budget HK\$$tot'),
        _sending ? null : () => _openComparison(budgetOnly: true),
      ));
    }
    if (tags.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8F6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF2DDDA)),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (icon, label, onTap) in tags)
            InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFEBD3CF)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 13, color: CgColors.primary),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: CgColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    return Scaffold(
      backgroundColor: const Color(0xFFF9F6F5),
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 28,
              height: 28,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFF7D47A), width: 1.4),
              ),
              child: Image.asset(
                'assets/images/img_logo_cropped.png',
                fit: BoxFit.contain,
                excludeFromSemantics: true,
                errorBuilder: (_, __, ___) => const Icon(
                    Icons.pets_rounded, size: 15, color: CgColors.primary),
              ),
            ),
            const SizedBox(width: 8),
            const Text('Q仔', style: TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          IconButton(
              tooltip: t('清除對話', 'Clear chat'),
              icon: const Icon(Icons.delete_outline),
              color: Colors.white,
              disabledColor: Colors.white54,
              onPressed: _messages.isEmpty
                  ? null
                  : () => setState(() {
                        _conversation++;
                        _messages.clear();
                        _openingOffer = null;
                        _sending = false;
                        _failed = false;
                        _failedComparison = false;
                        _failedLocal = false;
                        _failedPreference = null;
                        _location = null;
                        _devicePosition = null;
                        _shoppingContext = null;
                        _latestLookup = null;
                        _activePosition = null;
                        _failedLookupQuestion = null;
                        _rateLimited = false;
                        _invalidInput = false;
                      })),
        ],
      ),
      body: SafeArea(
          child: Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 880),
                  child: Column(children: [
                    Expanded(
                        child: ListView(
                            controller: _scroll,
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                            children: [
                          if (_messages.isEmpty) ...[
                            Container(
                              margin: const EdgeInsets.only(bottom: 14),
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFFFFFDFC),
                                    Color(0xFFFFF3F0)
                                  ],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                borderRadius: BorderRadius.circular(18),
                                border:
                                    Border.all(color: const Color(0xFFF2DAD6)),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                            t('附近有咩優惠？',
                                                'Where would you like to go?'),
                                            style: Theme.of(context)
                                                .textTheme
                                                .headlineSmall
                                                ?.copyWith(
                                                    fontSize: 22,
                                                    fontWeight:
                                                        FontWeight.w800)),
                                        const SizedBox(height: 6),
                                        Text(
                                          t('試下問「旺角有咩火鍋優惠？」',
                                              'Try “Coffee deals near Mong Kok”.'),
                                          style: const TextStyle(
                                              color: CgColors.textSecondary,
                                              fontSize: 13.5),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Image.asset(
                                    'assets/images/qbot_peeking.png',
                                    height: 58,
                                    fit: BoxFit.contain,
                                    excludeFromSemantics: true,
                                    errorBuilder: (_, __, ___) =>
                                        const SizedBox.shrink(),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              ActionChip(
                                backgroundColor: Colors.white,
                                side:
                                    const BorderSide(color: Color(0xFFEADAD7)),
                                avatar: const Icon(Icons.my_location,
                                    size: 16, color: CgColors.primary),
                                label: Text(_locating
                                    ? t('定位中…', 'Locating…')
                                    : t('使用我的位置', 'Use my location')),
                                tooltip: t('以約略位置查 Coupon GO 附近商戶',
                                    'Find Coupon GO shops using approximate location'),
                                onPressed:
                                    _sending || _locating ? null : _useLocation,
                              ),
                              ActionChip(
                                backgroundColor: Colors.white,
                                side:
                                    const BorderSide(color: Color(0xFFEADAD7)),
                                avatar: const Icon(Icons.place_outlined,
                                    size: 16, color: CgColors.primary),
                                label: Text(t('選擇地區', 'Choose a district')),
                                onPressed:
                                    _sending || _locating ? null : _chooseArea,
                              ),
                              ActionChip(
                                key: const ValueKey('qbot-compare-packages'),
                                backgroundColor: const Color(0xFFFFF3F1),
                                side:
                                    const BorderSide(color: Color(0xFFF0CBC6)),
                                avatar: const Icon(Icons.compare_arrows_rounded,
                                    size: 16, color: CgColors.primary),
                                label: Text(t('比較套餐', 'Compare packages')),
                                onPressed: _sending ? null : _openComparison,
                              ),
                              ActionChip(
                                key: const ValueKey('qbot-flash-deals'),
                                backgroundColor: Colors.white,
                                side:
                                    const BorderSide(color: Color(0xFFEADAD7)),
                                avatar: const Icon(Icons.bolt_outlined,
                                    size: 16, color: Color(0xFFD97706)),
                                label: Text(t('限時秒殺', 'Flash deals')),
                                onPressed: _sending
                                    ? null
                                    : () => _ask(t('限時秒殺', 'Flash deals'),
                                        localLookup: true),
                              ),
                              if (_messages.isEmpty)
                                for (final question in [
                                  t('有咩優惠', 'What offers are available?'),
                                  if (widget.api.isLoggedIn)
                                    t('我有幾多積分', 'How many points do I have?')
                                  else
                                    t('點樣領取優惠券', 'How do I claim a coupon?'),
                                  t('點樣用券', 'How do I use a coupon?'),
                                ])
                                  ActionChip(
                                    backgroundColor: Colors.white,
                                    side: const BorderSide(
                                        color: Color(0xFFEADAD7)),
                                    label: Text(question),
                                    onPressed: () => _ask(question),
                                  ),
                            ],
                          ),
                          _activeContextStrip(),
                          if (_messages.isNotEmpty) const SizedBox(height: 6),
                          for (final m in _messages)
                            Align(
                                alignment: m.$1 == 'user'
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                child: Container(
                                  margin:
                                      const EdgeInsets.symmetric(vertical: 6),
                                  padding: const EdgeInsets.all(13),
                                  constraints: BoxConstraints(
                                      maxWidth:
                                          (MediaQuery.sizeOf(context).width *
                                                  .84)
                                              .clamp(0.0, 560.0)
                                              .toDouble()),
                                  decoration: BoxDecoration(
                                    gradient: m.$1 == 'user'
                                        ? const LinearGradient(
                                            colors: [
                                              Color(0xFFD63228),
                                              Color(0xFFB81D24)
                                            ],
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                          )
                                        : null,
                                    color: m.$1 == 'user' ? null : Colors.white,
                                    borderRadius: BorderRadius.only(
                                      topLeft: const Radius.circular(16),
                                      topRight: const Radius.circular(16),
                                      bottomLeft: Radius.circular(
                                          m.$1 == 'user' ? 16 : 5),
                                      bottomRight: Radius.circular(
                                          m.$1 == 'user' ? 5 : 16),
                                    ),
                                    border: m.$1 == 'user'
                                        ? null
                                        : Border.all(
                                            color: const Color(0xFFEDE2DF)),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black
                                            .withValues(alpha: 0.04),
                                        blurRadius: 8,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (m.$1 == 'user')
                                          SelectableText(m.$2,
                                              style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 14.5,
                                                  height: 1.4))
                                        else
                                          SelectableText.rich(
                                              formatQBotAnswer(m.$2),
                                              style: const TextStyle(
                                                  color: CgColors.textPrimary,
                                                  fontSize: 14.5,
                                                  height: 1.45)),
                                        if (m.$3 != null)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 8),
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 9,
                                                      vertical: 4),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFFFF8E1),
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                              child: Text(
                                                t('你的積分：${m.$3}',
                                                    'Your points: ${m.$3}'),
                                                style: const TextStyle(
                                                  color: Color(0xFF8A5300),
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ),
                                        for (final offer in m.$4)
                                          _offerTile(offer),
                                        for (final shop in m.$5)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 8),
                                            child: ShopDiscoveryCard(
                                              key: ValueKey(
                                                  'qbot-shop-${shop.nearbyKey}'),
                                              shop: shop,
                                              apiBaseUrl: widget.api.baseUrl,
                                              onOpen: () =>
                                                  Navigator.of(context).push(
                                                MaterialPageRoute<void>(
                                                    builder: (page) => ShopDetailScreen(
                                                        api: widget.api,
                                                        shop: shop,
                                                        onOpenCoupon: (coupon) => Navigator
                                                                .of(page)
                                                            .push(MaterialPageRoute<
                                                                    void>(
                                                                builder: (_) =>
                                                                    CouponDetailScreen(
                                                                        api: widget
                                                                            .api,
                                                                        coupon:
                                                                            coupon))))),
                                              ),
                                            ),
                                          ),
                                      ]),
                                )),
                          if (_latestLookup case final lookup?
                              when lookup.needsLocation || lookup.empty)
                            Wrap(spacing: 8, children: [
                              if (lookup.needsLocation)
                                TextButton.icon(
                                  onPressed: _locating
                                      ? null
                                      : () => _useLocation(
                                          followUp: lookup.question),
                                  icon: const Icon(Icons.my_location),
                                  label: Text(t('用我的位置搜尋', 'Search near me')),
                                ),
                              TextButton(
                                onPressed: _locating
                                    ? null
                                    : () => _chooseArea(
                                        followUp: lookup.kind == 'nearby' ||
                                                lookup.needsLocation
                                            ? lookup.question
                                            : null),
                                child: Text(t('改選地區', 'Pick a district')),
                              ),
                              if (lookup.kind == 'package' &&
                                  !lookup.needsLocation)
                                TextButton.icon(
                                  onPressed: () =>
                                      _openComparison(budgetOnly: true),
                                  icon: const Icon(Icons.tune),
                                  label: Text(t('調整預算', 'Adjust budget')),
                                ),
                            ]),
                          if (_latestLookup case final lookup?
                              when lookup.kind == 'nearby' &&
                                  !lookup.needsLocation &&
                                  !lookup.empty)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: _openComparison,
                                icon: const Icon(Icons.restaurant_menu),
                                label: Text(_activePosition != null
                                    ? t('比較附近套餐', 'Compare nearby packages')
                                    : t('比較這區套餐',
                                        'Compare packages in this district')),
                              ),
                            ),
                          if (_sending)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Semantics(
                                  liveRegion: true,
                                  child: Row(
                                    children: [
                                      const SizedBox.square(
                                        dimension: 14,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(t('Q仔正在回覆…', 'Q仔 is answering…'),
                                          style: const TextStyle(
                                              color: CgColors.textSecondary,
                                              fontSize: 13)),
                                    ],
                                  )),
                            ),
                          if (_failed)
                            Column(children: [
                              Semantics(
                                liveRegion: true,
                                child: Text(_invalidInput
                                    ? t('問題無法處理，請修改後再送出。',
                                        'Could not process this question. Edit it and send again.')
                                    : _rateLimited
                                        ? t('提問太頻密，請稍後再試。',
                                            'Too many requests. Try again shortly.')
                                        : t('暫時未能回答，請稍後再試。',
                                            'Could not answer just now. Try again shortly.')),
                              ),
                              if (!_invalidInput)
                                TextButton(
                                    onPressed: () => _ask(_messages.last.$2,
                                        retry: true,
                                        catalogComparison: _failedComparison,
                                        localLookup: _failedLocal,
                                        preference: _failedPreference,
                                        lookupQuestion: _failedLookupQuestion,
                                        position: _location),
                                    child: Text(t('重試', 'Retry'))),
                            ]),
                        ])),
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: const Border(
                            top: BorderSide(color: Color(0xFFEDE2DF))),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.04),
                            blurRadius: 8,
                            offset: const Offset(0, -2),
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      child: Row(children: [
                        Expanded(
                            child: TextField(
                                controller: _ctrl,
                                maxLength: 1000,
                                textInputAction: TextInputAction.send,
                                decoration: InputDecoration(
                                  hintText: t('問 Q仔…', 'Ask Q仔…'),
                                  counterText: '',
                                  isDense: true,
                                  filled: true,
                                  fillColor: const Color(0xFFF8F4F3),
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 11),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(24),
                                    borderSide: const BorderSide(
                                        color: Color(0xFFE8DAD7)),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(24),
                                    borderSide: const BorderSide(
                                        color: Color(0xFFE8DAD7)),
                                  ),
                                ),
                                onSubmitted: _ask)),
                        const SizedBox(width: 8),
                        ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _ctrl,
                            builder: (context, value, _) {
                              final canSend =
                                  !_sending && value.text.trim().isNotEmpty;
                              return IconButton(
                                key: const ValueKey('qbot-send'),
                                tooltip: t('送出', 'Send'),
                                style: IconButton.styleFrom(
                                  backgroundColor: canSend
                                      ? CgColors.primary
                                      : const Color(0xFFEDE5E3),
                                  foregroundColor: canSend
                                      ? Colors.white
                                      : CgColors.textSecondary,
                                  minimumSize: const Size(42, 42),
                                ),
                                onPressed:
                                    canSend ? () => _ask(value.text) : null,
                                icon: const Icon(Icons.send_rounded, size: 19),
                              );
                            }),
                      ]),
                    ),
                  ])))),
    );
  }
}

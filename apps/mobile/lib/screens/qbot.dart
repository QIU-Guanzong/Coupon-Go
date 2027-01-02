import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, HapticFeedback;
import 'package:share_plus/share_plus.dart';

import '../api_client.dart';
import '../discovery_location.dart';
import '../feature_flags.dart';
import '../language.dart';
import '../models.dart';
import '../offer_decision.dart';
import '../qbot_offers.dart';
import '../share_links.dart';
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
  'bbq': ('燒肉', 'BBQ'),
  'western': ('西餐牛扒', 'Steak & Western'),
  'buffet': ('放題自助餐', 'Buffet'),
  'dessert': ('甜品糖水', 'Dessert'),
  'coffee': ('咖啡', 'Coffee'),
  'cantonese': ('粵菜', 'Cantonese'),
  'seafood': ('海鮮', 'Seafood'),
  'japanese': ('日式', 'Japanese'),
  'korean': ('韓式', 'Korean'),
  'thai': ('泰式', 'Thai'),
  'sichuan': ('川菜', 'Sichuan'),
  'vegetarian': ('素食', 'Vegetarian'),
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

class _QBotSessionSnapshot {
  _QBotSessionSnapshot({
    required this.apiIdentity,
    required this.sessionRevision,
    required this.messages,
    required this.shoppingContext,
    required this.latestFollowUps,
    required this.allowedCatalog,
    required this.allowedFreeform,
  });

  final int apiIdentity;
  final int sessionRevision;
  final List<(String, String, String?, List<QBotOffer>, List<Shop>)> messages;
  final Map<String, dynamic>? shoppingContext;
  final List<String> latestFollowUps;
  final bool allowedCatalog;
  final bool allowedFreeform;
}

/// Q仔 uses the Coupon GO server for catalog-grounded answers.
class QBotScreen extends StatefulWidget {
  const QBotScreen({
    super.key,
    required this.api,
    this.initialPrompt,
    this.initialLocalLookup = false,
    this.initialContextLabel,
    this.initialPosition,
    this.persistSession = false,
  });

  final ApiClient api;
  final String? initialPrompt;
  final bool initialLocalLookup;
  final String? initialContextLabel;
  final ({double lat, double lng})? initialPosition;
  final bool persistSession;

  @override
  State<QBotScreen> createState() => _QBotScreenState();
}

class _QBotScreenState extends State<QBotScreen> {
  static _QBotSessionSnapshot? _cachedSession;

  final _ctrl = TextEditingController();
  final _scroll = ScrollController();
  final _messages = <(String, String, String?, List<QBotOffer>, List<Shop>)>[];
  final _messageActionRoutes = <int, String>{};
  Map<String, dynamic>? _shoppingContext;
  bool _locating = false;
  List<String> _latestFollowUps = const [];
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
  Set<MealFilter> _mealFilters = {};
  String? _relaxOne;
  String? _ctxDistrict;
  int? _ctxPeople;
  String? _ctxBudget;
  String? _ctxCuisine;
  String? _ctxSlot;

  static const _plannerDistricts = [
    ('銅鑼灣', 'Causeway Bay'),
    ('中環', 'Central'),
    ('尖沙咀', 'Tsim Sha Tsui'),
    ('旺角', 'Mong Kok'),
    ('灣仔', 'Wan Chai'),
    ('觀塘', 'Kwun Tong'),
  ];

  static const _plannerSlots = <String, (String, String)>{
    'lunch': ('午市', 'Lunch'),
    'tea': ('下午茶', 'Tea time'),
    'dinner': ('晚市', 'Dinner'),
    'late_night': ('宵夜', 'Late night'),
  };

  static String? _normalizeSlotKey(Object? raw) {
    if (raw is! String) return null;
    final v = raw.trim().toLowerCase();
    return switch (v) {
      'lunch' || '午市' || '午餐' => 'lunch',
      'tea' || '下午茶' || 'tea time' => 'tea',
      'dinner' || '晚市' || '晚餐' => 'dinner',
      'late_night' || '宵夜' || 'late night' => 'late_night',
      _ => null,
    };
  }

  void _syncMixerFromContext(Map<String, dynamic>? ctx) {
    if (ctx == null) return;
    final d = ctx['district'];
    _ctxDistrict = d is String && d.trim().isNotEmpty ? d.trim() : null;
    final p = ctx['people'];
    _ctxPeople = p is num && p > 0 ? p.toInt() : null;
    final perP = ctx['per_person'];
    if (perP != null && '$perP'.trim().isNotEmpty) {
      final numVal = double.tryParse('$perP');
      _ctxBudget = numVal != null && numVal == numVal.roundToDouble()
          ? '${numVal.round()}'
          : '$perP';
    } else if (ctx['total'] == null) {
      _ctxBudget = null;
    }
    final likes = ctx['likes'];
    if (likes is List && likes.isNotEmpty && likes.first is String) {
      final firstLike = likes.first as String;
      if (_packagePreferences.containsKey(firstLike)) {
        _ctxCuisine = firstLike;
      }
    } else if (likes is List && likes.isEmpty) {
      _ctxCuisine = null;
    }
    _ctxSlot = _normalizeSlotKey(ctx['slot']);
    _mealFilters = {
      if (ctx['today'] == true) MealFilter.today,
      if (ctx['walk_in'] == true) MealFilter.walkIn,
      if (ctx['no_service'] == true) MealFilter.noService,
    };
  }

  void _saveSessionSnapshot() {
    if (!widget.persistSession) return;
    if (_messages.isEmpty && _shoppingContext == null) {
      _cachedSession = null;
      return;
    }
    _cachedSession = _QBotSessionSnapshot(
      apiIdentity: identityHashCode(widget.api),
      sessionRevision: widget.api.sessionRevision,
      messages: List.of(_messages),
      shoppingContext: _shoppingContext == null
          ? null
          : Map<String, dynamic>.of(_shoppingContext!),
      latestFollowUps: List.of(_latestFollowUps),
      allowedCatalog: _allowedCatalogForThisVisit,
      allowedFreeform: _allowedForThisVisit,
    );
  }

  @override
  void initState() {
    super.initState();
    if (widget.persistSession) {
      final snap = _cachedSession;
      if (snap != null &&
          snap.apiIdentity == identityHashCode(widget.api) &&
          snap.sessionRevision == widget.api.sessionRevision) {
        _messages.addAll(snap.messages);
        _shoppingContext = snap.shoppingContext == null
            ? null
            : Map<String, dynamic>.of(snap.shoppingContext!);
        _latestFollowUps = List.of(snap.latestFollowUps);
        _allowedCatalogForThisVisit = snap.allowedCatalog;
        _allowedForThisVisit = snap.allowedFreeform;
        _syncMixerFromContext(_shoppingContext);
      } else {
        _cachedSession = null;
      }
    }
    final prompt = widget.initialPrompt?.trim();
    if (prompt != null && prompt.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_ask(
          prompt,
          localLookup: widget.initialLocalLookup,
          position: widget.initialPosition,
        ));
      });
    }
  }

  List<QBotOffer> get _latestOffers {
    final seen = <String>{};
    final collected = <QBotOffer>[];
    for (final m in _messages.reversed) {
      for (final o in m.$4) {
        final key = '${o.kind}:${o.id}:${o.name}';
        if (seen.add(key)) {
          collected.add(o);
          if (collected.length >= 6) return collected;
        }
      }
    }
    return collected;
  }

  Future<void> _runPlannerQuery() async {
    if (_sending) return;
    final t = context.tr;
    final slotPair = _ctxSlot != null ? _plannerSlots[_ctxSlot!] : null;
    final parts = <String>[
      if (_mealFilters.isNotEmpty) t('比較套餐', 'Compare packages'),
      for (final field in _mealFilters) t(field.zh, field.en),
      if (_ctxDistrict != null) _ctxDistrict!,
      if (slotPair != null) t(slotPair.$1, slotPair.$2),
      if (_ctxPeople != null) t('$_ctxPeople 位', '$_ctxPeople people'),
      if (_ctxBudget != null)
        t('每人預算 HK\$$_ctxBudget', 'per person HK\$$_ctxBudget'),
      if (_ctxCuisine != null && _packagePreferences.containsKey(_ctxCuisine))
        t(_packagePreferences[_ctxCuisine]!.$1,
            _packagePreferences[_ctxCuisine]!.$2),
    ];
    if (parts.isEmpty) return;
    _shoppingContext = {
      'today': _mealFilters.contains(MealFilter.today),
      'walk_in': _mealFilters.contains(MealFilter.walkIn),
      'no_service': _mealFilters.contains(MealFilter.noService),
      if (_ctxDistrict != null) 'district': _ctxDistrict,
      if (_ctxPeople != null) 'people': _ctxPeople,
      if (_ctxBudget != null) 'per_person': _ctxBudget,
      if (_ctxCuisine != null) 'likes': [_ctxCuisine],
      if (_ctxSlot != null) 'slot': _ctxSlot,
      if (_mealFilters.isNotEmpty ||
          _ctxPeople != null ||
          _ctxBudget != null ||
          _ctxCuisine != null ||
          (_ctxSlot != null && _ctxDistrict == null))
        'package': true,
    };
    final query = t('${parts.join(" · ")} 有咩精選優惠？',
        'Deals for ${parts.join(" · ")}?');
    await _ask(
      query,
      localLookup: true,
      preference: _ctxCuisine,
      lookupQuestion: query,
    );
  }

  Future<void> _pickPlannerOption<T>({
    required String title,
    required List<(T?, String, String)> options,
    required T? current,
    required void Function(T?) onSelected,
  }) async {
    if (_sending) return;
    final picked = await showModalBottomSheet<({bool clear, T? value})>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (value, zh, en) in options)
                    InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => Navigator.pop(
                        sheet,
                        (clear: value == null, value: value),
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 13, vertical: 8),
                        decoration: BoxDecoration(
                          color: current == value
                              ? CgColors.primary.withValues(alpha: 0.1)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: current == value
                                ? CgColors.primary
                                : CgColors.warmBorder,
                          ),
                        ),
                        child: Text(
                          sheet.tr(zh, en),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: current == value
                                ? FontWeight.w700
                                : FontWeight.w600,
                            color: current == value
                                ? CgColors.primary
                                : CgColors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || picked == null) return;
    setState(() => onSelected(picked.clear ? null : picked.value));
    if (!picked.clear) {
      await _runPlannerQuery();
    }
  }

  Widget _plannerCapsule({
    required Key capsuleKey,
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      key: capsuleKey,
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? CgColors.primary : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: active ? CgColors.primary : const Color(0xFFEBD7D3),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 14, color: active ? Colors.white : CgColors.primary),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: active ? Colors.white : CgColors.textPrimary,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 14,
              color: active ? Colors.white70 : CgColors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  void _relaxAndSearch() {
    final previous = _shoppingContext;
    final key = _relaxOne;
    if (previous == null || key == null) return;
    final next = Map<String, dynamic>.of(previous);
    final field = _relaxField;
    if (field != null) {
      next[key] = false;
    } else if (key == 'refundable') {
      next['refundable'] = false;
    } else if (key == 'people') {
      next['people'] = null;
    } else if (key == 'per_person') {
      final current = double.tryParse('${previous[key]}');
      if (current == null) return;
      next[key] = (current + 50).toStringAsFixed(2);
    } else {
      return;
    }
    setState(() {
      _shoppingContext = next;
      if (field != null) _mealFilters = {..._mealFilters}..remove(field);
      if (key == 'people') _ctxPeople = null;
      if (key == 'per_person') _ctxBudget = next[key].toString();
    });
    _ask(
      key == 'people'
          ? context.tr('不限人數再比較套餐', 'Any party size packages')
          : context.tr('再比較套餐', 'More options for packages'),
      localLookup: true,
      position: _activePosition,
    );
  }

  void _clearSingleContextField(String fieldKey) {
    if (_sending || _shoppingContext == null) return;
    HapticFeedback.selectionClick();
    final next = Map<String, dynamic>.of(_shoppingContext!);
    String followQuery = context.tr('再比較套餐', 'More options for packages');
    switch (fieldKey) {
      case 'district':
        next['district'] = null;
        _ctxDistrict = null;
        followQuery = context.tr('不限地區再比較套餐', 'Any area packages');
      case 'slot':
        next['slot'] = null;
        _ctxSlot = null;
        followQuery = context.tr('隨時再比較套餐', 'Anytime packages');
      case 'people':
        next['people'] = null;
        _ctxPeople = null;
        followQuery = context.tr('不限人數再比較套餐', 'Any party size packages');
      case 'budget':
        next['per_person'] = null;
        next['total'] = null;
        _ctxBudget = null;
        followQuery = context.tr('不限預算再比較套餐', 'Any budget packages');
      case 'likes':
        next['likes'] = const <String>[];
        _ctxCuisine = null;
        followQuery = context.tr('不限口味再比較套餐', 'Any cuisine packages');
      case 'walk_in':
        next['walk_in'] = false;
        _mealFilters = {..._mealFilters}..remove(MealFilter.walkIn);
        followQuery = context.tr('可預約再比較套餐', 'Allow booking packages');
      case 'no_service':
        next['no_service'] = false;
        _mealFilters = {..._mealFilters}..remove(MealFilter.noService);
        followQuery = context.tr('可加一再比較套餐', 'Service fee ok packages');
      case 'today':
        next['today'] = false;
        _mealFilters = {..._mealFilters}..remove(MealFilter.today);
        followQuery = context.tr('不限今日再比較套餐', 'Any day packages');
      case 'refundable':
        next['refundable'] = false;
        followQuery = context.tr('不限隨時退再比較套餐', 'Any refund policy packages');
    }
    setState(() => _shoppingContext = next);
    unawaited(_ask(followQuery, localLookup: true, position: _activePosition));
  }

  MealFilter? get _relaxField => switch (_relaxOne) {
    'today' => MealFilter.today, 'walk_in' => MealFilter.walkIn,
    'no_service' => MealFilter.noService, _ => null,
  };

  String _relaxButtonLabel(BuildContext context) {
    if (_relaxField != null) {
      return context.tr('放寬${_relaxField!.zh}', 'Remove ${_relaxField!.en}');
    }
    return switch (_relaxOne) {
      'refundable' => context.tr('放寬隨時退', 'Allow non-refundable'),
      'people' => context.tr('放寬人數限制', 'Flexible party size'),
      _ => context.tr('放寬 +\$50', '+HK\$50'),
    };
  }

  Widget _plannerCapsulesBar() {
    final t = context.tr;
    final canRelax = _latestLookup?.empty == true && _shoppingContext != null &&
        (_relaxField != null ||
            _relaxOne == 'per_person' ||
            _relaxOne == 'refundable' ||
            _relaxOne == 'people');
    final hasAny = canRelax || _mealFilters.isNotEmpty || _ctxDistrict != null ||
        _ctxPeople != null ||
        _ctxBudget != null ||
        _ctxCuisine != null ||
        _ctxSlot != null;
    final activeCount = [
      _ctxDistrict,
      _ctxPeople,
      _ctxBudget,
      _ctxCuisine,
      _ctxSlot,
    ].where((v) => v != null).length + _mealFilters.length;
    return Container(
      key: const ValueKey('qbot-intent-mixer'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      decoration: const BoxDecoration(
        color: CgColors.warmSurface,
        border: Border(bottom: BorderSide(color: CgColors.warmBorder)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Container(
                  margin: const EdgeInsets.only(right: 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF4E6),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: CgColors.brassGold.withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.tune_rounded,
                          size: 13, color: Color(0xFF7D4900)),
                      const SizedBox(width: 4),
                      Text(
                        t('調音台', 'Mixer'),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF6B3E00),
                        ),
                      ),
                    ],
                  ),
                ),
                _plannerCapsule(
                  capsuleKey: const ValueKey('qbot-pill-district'),
                  icon: Icons.place_outlined,
                  label: _ctxDistrict ?? t('地區', 'Area'),
                  active: _ctxDistrict != null,
                  onTap: _sending
                      ? null
                      : () => _pickPlannerOption<String>(
                            title: t('選擇常逛商圈', 'Choose district'),
                            current: _ctxDistrict,
                            options: [
                              (null, '不限地區', 'Any area'),
                              for (final d in _plannerDistricts)
                                (d.$1, d.$1, d.$2),
                            ],
                            onSelected: (v) => _ctxDistrict = v,
                          ),
                ),
                const SizedBox(width: 6),
                _plannerCapsule(
                  capsuleKey: const ValueKey('qbot-pill-people'),
                  icon: Icons.people_outline_rounded,
                  label: _ctxPeople != null
                      ? t('$_ctxPeople 位', '${_ctxPeople}p')
                      : t('人數', 'Party'),
                  active: _ctxPeople != null,
                  onTap: _sending
                      ? null
                      : () => _pickPlannerOption<int>(
                            title: t('用餐人數', 'Party size'),
                            current: _ctxPeople,
                            options: [
                              (null, '不限', 'Any'),
                              (1, '1 位獨享', '1 person'),
                              (2, '2 位雙人', '2 people'),
                              (4, '4 位聚會', '4 people'),
                              (6, '6 位以上', '6+ people'),
                            ],
                            onSelected: (v) => _ctxPeople = v,
                          ),
                ),
                const SizedBox(width: 6),
                _plannerCapsule(
                  capsuleKey: const ValueKey('qbot-pill-budget'),
                  icon: Icons.payments_outlined,
                  label: _ctxBudget != null
                      ? '≤HK\$$_ctxBudget'
                      : t('預算', 'Budget'),
                  active: _ctxBudget != null,
                  onTap: _sending
                      ? null
                      : () => _pickPlannerOption<String>(
                            title: t('人均預算上限', 'Per-person budget'),
                            current: _ctxBudget,
                            options: [
                              (null, '不限預算', 'Any budget'),
                              ('100', 'HK\$100 內', 'Under HK\$100'),
                              ('200', 'HK\$200 內', 'Under HK\$200'),
                              ('350', 'HK\$350 內', 'Under HK\$350'),
                              ('500', 'HK\$500 內', 'Under HK\$500'),
                            ],
                            onSelected: (v) => _ctxBudget = v,
                          ),
                ),
                const SizedBox(width: 6),
                _plannerCapsule(
                  capsuleKey: const ValueKey('qbot-pill-cuisine'),
                  icon: Icons.restaurant_outlined,
                  label: _ctxCuisine != null &&
                          _packagePreferences.containsKey(_ctxCuisine)
                      ? t(_packagePreferences[_ctxCuisine]!.$1,
                          _packagePreferences[_ctxCuisine]!.$2)
                      : t('口味', 'Cuisine'),
                  active: _ctxCuisine != null,
                  onTap: _sending
                      ? null
                      : () => _pickPlannerOption<String>(
                            title: t('菜式口味', 'Cuisine preference'),
                            current: _ctxCuisine,
                            options: [
                              (null, '不限口味', 'Any cuisine'),
                              for (final entry in _packagePreferences.entries)
                                (entry.key, entry.value.$1, entry.value.$2),
                            ],
                            onSelected: (v) => _ctxCuisine = v,
                          ),
                ),
                const SizedBox(width: 6),
                _plannerCapsule(
                  capsuleKey: const ValueKey('qbot-pill-slot'),
                  icon: Icons.schedule_rounded,
                  label: _ctxSlot != null && _plannerSlots.containsKey(_ctxSlot)
                      ? t(_plannerSlots[_ctxSlot]!.$1,
                          _plannerSlots[_ctxSlot]!.$2)
                      : t('時段', 'Time'),
                  active: _ctxSlot != null,
                  onTap: _sending
                      ? null
                      : () => _pickPlannerOption<String>(
                            title: t('用餐時段', 'Dining time'),
                            current: _ctxSlot,
                            options: [
                              (null, '隨時', 'Anytime'),
                              for (final entry in _plannerSlots.entries)
                                (entry.key, entry.value.$1, entry.value.$2),
                            ],
                            onSelected: (v) => _ctxSlot = v,
                          ),
                ),
                MealFilterChips(_mealFilters, (f) {
                  setState(() => _mealFilters = toggleMealFilter(_mealFilters, f));
                  unawaited(_runPlannerQuery());
                }, withBudget: false),
                if (hasAny) ...[
                  const SizedBox(width: 8),
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _sending
                        ? null
                        : () => setState(() {
                              _ctxDistrict = null;
                              _ctxPeople = null;
                              _ctxBudget = null;
                              _ctxCuisine = null;
                              _ctxSlot = null;
                              _mealFilters = {};
                            }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 6),
                      child: Text(
                        t('重設', 'Reset'),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: CgColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (hasAny) ...[
            const SizedBox(height: 6),
            Container(
              key: const ValueKey('qbot-mixer-summary'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: CgColors.warmBorder),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    activeCount == 0 ? t('暫無符合條件的套餐', 'No matching packages')
                        : t('已選 $activeCount 項條件', '$activeCount filters selected'),
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600,
                        color: CgColors.textSecondary),
                  ),
                  if (canRelax)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        key: const ValueKey('offer-relax-one'),
                        onTap: _sending ? null : _relaxAndSearch,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF4DC),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            _relaxButtonLabel(context),
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF7D4900),
                            ),
                          ),
                        ),
                      ),
                    ),
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: _sending ? null : _runPlannerQuery,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFECEA),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        t('按此重算', 'Apply'),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: CgColors.primary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openDiningPollSheet([List<QBotOffer>? initialOffers]) async {
    final offers =
        (initialOffers != null && initialOffers.length >= 2)
            ? initialOffers
            : _latestOffers;
    if (offers.length < 2) {
      showCgToast(
          context,
          context.tr('請先請 Q仔推薦最少 2 個選項，再生成約飯投票卡',
              'Ask Q仔 for at least 2 options first.'));
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _DiningPollSheet(offers: offers),
    );
  }

  @override
  void dispose() {
    _saveSessionSnapshot();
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
    if (!retry) {
      HapticFeedback.lightImpact();
    }
    final id = _conversation;
    final history = _messages.take(_messages.length - (retry ? 1 : 0)).toList();
    final previous = history.skip(history.length > 6 ? history.length - 6 : 0);
    final english = LanguageScope.of(context).english;
    setState(() {
      if (!retry) _messages.add(('user', q, null, const [], const []));
      _location = searchPosition;
      _latestLookup = null;
      _latestFollowUps = const [];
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
        _relaxOne = data['relax_one'] as String?;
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
          _syncMixerFromContext(options);
          if (!needsLocation) {
            _activePosition =
                options['district'] == null ? searchPosition : null;
          }
        }
        final msgIdx = _messages.length;
        _messages.add((
          'assistant',
          answer,
          data['points_balance'] is int ? '${data['points_balance']}' : null,
          offers,
          places,
        ));
        final actionRoute = data['action_route'];
        if (actionRoute is String &&
            const {
              '/stamps',
              '/points-mall',
              '/bargain',
              '/bargains',
              '/wallet',
              '/orders',
              '/orders/refunds',
              '/packages',
              '/nearby',
              '/notifications',
              '/login',
              '/cashback',
            }.contains(actionRoute) &&
            (actionRoute != '/cashback' || cashbackEnabled)) {
          _messageActionRoutes[msgIdx] = actionRoute;
        }
        _latestFollowUps = (data['follow_ups'] as List? ?? const [])
            .whereType<String>()
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .take(3)
            .toList();
        _saveSessionSnapshot();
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

  Widget _decisionBadge(String text, {required Color fg, required Color bg, Color? border}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: border == null ? null : Border.all(color: border, width: 0.8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: fg,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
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
          const Color(0xFFC83E1E),
          const Color(0xFFFFF2EC),
        ),
    };
    final price = offer.price;
    final each = offer.perPerson;
    final feeNote = offer.feesConfirmed == false
        ? context.tr(' · 附加費待確認', ' · Fees to confirm')
        : '';
    final cost = price == null
        ? null
        : price == 0 && offer.kind == QBotOfferKind.coupon
            ? context.tr('免費領取', 'Free to claim')
            : each == null
                ? (offer.kind == QBotOfferKind.bargain
                    ? context.tr('底價 ${formatHkd(price)}', 'Floor ${formatHkd(price)}')
                    : formatHkd(price))
                : context.tr('${formatHkd(price)} · 人均約 ${formatHkd(each)}$feeNote',
                    '${formatHkd(price)} · about ${formatHkd(each)} per person$feeNote');
    final badges = <Widget>[
      if (offer.savingPct != null && offer.savingPct! >= 5)
        _decisionBadge(
          context.tr('慳 ${offer.savingPct!.round()}%',
              'Save ${offer.savingPct!.round()}%'),
          fg: CgColors.primary,
          bg: const Color(0xFFFFECEA),
          border: const Color(0xFFF3C3BE),
        ),
      if (offer.needBooking == false)
        _decisionBadge(
          context.tr('免預約', 'Walk-in'),
          fg: const Color(0xFF1E6B43),
          bg: const Color(0xFFEAF7F0),
        ),
      if (offer.refundPolicy == 'anytime')
        _decisionBadge(
          context.tr('隨時退', 'Refundable'),
          fg: const Color(0xFF7D4900),
          bg: const Color(0xFFFFF4E0),
        ),
      if (offer.stockLeft != null && offer.stockLeft! <= 5)
        _decisionBadge(
          context.tr('僅餘 ${offer.stockLeft} 份', '${offer.stockLeft} left'),
          fg: const Color(0xFF9A3412),
          bg: const Color(0xFFFFF1E6),
        ),
    ];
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
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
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
          padding: const EdgeInsets.only(top: 3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$label · ${offer.shop}',
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.35,
                  color: CgColors.textSecondary,
                ),
              ),
              if (cost != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          cost,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: accent,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (offer.originalPrice != null &&
                          price != null &&
                          offer.originalPrice! > price) ...[
                        const SizedBox(width: 6),
                        Text(
                          formatHkd(offer.originalPrice!),
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: CgColors.textSecondary,
                            decoration: TextDecoration.lineThrough,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              if (badges.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: badges,
                  ),
                ),
            ],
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
    final tags = <(String, IconData, String, VoidCallback?)>[];
    if (ctx['district'] case final String d when d.trim().isNotEmpty) {
      tags.add(('district', Icons.place_outlined, d, _sending ? null : _chooseArea));
    }
    final normSlot = _normalizeSlotKey(ctx['slot']);
    if (normSlot != null && _plannerSlots.containsKey(normSlot)) {
      final pair = _plannerSlots[normSlot]!;
      tags.add(('slot', Icons.schedule_rounded, t(pair.$1, pair.$2), null));
    }
    if (ctx['people'] case final num p when p > 0) {
      tags.add((
        'people',
        Icons.people_outline_rounded,
        t('${p.toInt()} 位', 'Party of ${p.toInt()}'),
        _sending ? null : _openComparison,
      ));
    }
    final perP = ctx['per_person'];
    final tot = ctx['total'];
    if (perP != null && '$perP'.trim().isNotEmpty) {
      tags.add((
        'budget',
        Icons.payments_outlined,
        t('人均 HK\$$perP', 'HK\$$perP/pp'),
        _sending ? null : () => _openComparison(budgetOnly: true),
      ));
    } else if (tot != null && '$tot'.trim().isNotEmpty) {
      tags.add((
        'budget',
        Icons.payments_outlined,
        t('預算 HK\$$tot', 'Budget HK\$$tot'),
        _sending ? null : () => _openComparison(budgetOnly: true),
      ));
    }
    if (ctx['likes'] case final List likes when likes.isNotEmpty) {
      final cKey = '${likes.first}';
      if (_packagePreferences.containsKey(cKey)) {
        final pair = _packagePreferences[cKey]!;
        tags.add(('likes', Icons.restaurant_outlined, t(pair.$1, pair.$2), null));
      }
    }
    if (ctx['walk_in'] == true) {
      tags.add(('walk_in', Icons.event_available_rounded, t('免預約', 'Walk-in'), null));
    }
    if (ctx['no_service'] == true) {
      tags.add(('no_service', Icons.money_off_csred_outlined, t('免加一', 'No 10% fee'), null));
    }
    if (ctx['today'] == true) {
      tags.add(('today', Icons.today_rounded, t('今日可用', 'Today'), null));
    }
    if (ctx['refundable'] == true) {
      tags.add(('refundable', Icons.verified_outlined, t('隨時退', 'Refundable'), null));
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
          for (final (fieldKey, icon, label, onTap) in tags)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFEBD3CF)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(10),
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
                  const SizedBox(width: 4),
                  InkWell(
                    key: ValueKey('qbot-clear-ctx-$fieldKey'),
                    borderRadius: BorderRadius.circular(10),
                    onTap: _sending ? null : () => _clearSingleContextField(fieldKey),
                    child: const Padding(
                      padding: EdgeInsets.all(1),
                      child: Icon(Icons.close_rounded, size: 13, color: CgColors.textSecondary),
                    ),
                  ),
                ],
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
                cacheWidth: 96,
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
          if (_latestOffers.length >= 2)
            IconButton(
              key: const ValueKey('qbot-dining-poll'),
              tooltip: t('約飯 PK 投票卡', 'WhatsApp dining poll'),
              icon: const Icon(Icons.how_to_vote_outlined),
              color: Colors.white,
              onPressed: () => _openDiningPollSheet(),
            ),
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
                        _messageActionRoutes.clear();
                        _latestFollowUps = const [];
                        _openingOffer = null;
                        _ctxDistrict = null;
                        _ctxPeople = null;
                        _ctxBudget = null;
                        _ctxCuisine = null;
                        _ctxSlot = null;
                        _mealFilters = {};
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
                        if (widget.persistSession) _cachedSession = null;
                      })),
        ],
      ),
      body: SafeArea(
          bottom: false,
          child: Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 880),
                  child: Column(children: [
                    _plannerCapsulesBar(),
                    if (widget.initialContextLabel != null &&
                        widget.initialContextLabel!.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Container(
                          key: const ValueKey('qbot-context-origin-banner'),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF8EE),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                                color: const Color(0xFFEAD4A8)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.auto_awesome_mosaic_rounded,
                                  size: 15, color: Color(0xFF8A5300)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  t('圍繞「${widget.initialContextLabel}」智能比價與推薦',
                                      'Comparing deals around "${widget.initialContextLabel}"'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF7D4900),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    Expanded(
                        child: ListView.builder(
                            key: const ValueKey('qbot-chat-list'),
                            controller: _scroll,
                            cacheExtent: 640,
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                            itemCount: _messages.length + 2,
                            itemBuilder: (context, itemIndex) {
                              if (itemIndex == 0) {
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  mainAxisSize: MainAxisSize.min,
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
                                          t('試下問「推薦銅鑼灣晚餐」或「旺角2人火鍋套餐」',
                                              'Try “Causeway Bay dinner” or “Mong Kok hotpot for 2”.'),
                                          style: const TextStyle(
                                              color: CgColors.textSecondary,
                                              fontSize: 13.5),
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: [
                                            for (final (zhPrompt, enPrompt) in const [
                                              ('推薦銅鑼灣晚餐', 'Causeway Bay dinner'),
                                              ('尖沙咀午市推介', 'Tsim Sha Tsui lunch'),
                                            ])
                                              Material(
                                                color: const Color(0xFFFFF4F2),
                                                shape: const StadiumBorder(
                                                  side: BorderSide(
                                                      color: Color(0xFFF2D0CA)),
                                                ),
                                                clipBehavior: Clip.antiAlias,
                                                child: InkWell(
                                                  onTap: _sending
                                                      ? null
                                                      : () => _ask(
                                                          t(zhPrompt, enPrompt),
                                                          localLookup: true),
                                                  child: Padding(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 10,
                                                        vertical: 5),
                                                    child: Text(
                                                      t(zhPrompt, enPrompt),
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: CgColors.primary,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Image.asset(
                                    'assets/images/qbot_peeking.png',
                                    cacheHeight: 174,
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
                                  ],
                                );
                              }
                              if (itemIndex <= _messages.length) {
                                final idx = itemIndex - 1;
                                final m = _messages[idx];
                                return RepaintBoundary(
                                  child: Align(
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
                                        if (m.$1 != 'user' &&
                                            m.$2.trim().isNotEmpty)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 8),
                                            child: InkWell(
                                              key: ValueKey(
                                                  'qbot-copy-reply-$idx'),
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              onTap: () {
                                                final buf = StringBuffer(
                                                    m.$2.trim());
                                                if (m.$4.isNotEmpty) {
                                                  buf.writeln();
                                                  for (final o in m.$4) {
                                                    final details = [
                                                      if (o.shop.isNotEmpty)
                                                        o.shop,
                                                      if (o.price != null)
                                                        'HK\$${o.price!.toStringAsFixed(2)}',
                                                    ].join(' · ');
                                                    buf.writeln(details.isEmpty
                                                        ? '• ${o.name}'
                                                        : '• ${o.name} ($details)');
                                                  }
                                                }
                                                Clipboard.setData(ClipboardData(
                                                    text:
                                                        buf.toString().trim()));
                                                showCgToast(
                                                  context,
                                                  t('已複製 Q仔 推薦內容',
                                                      'Copied QBot recommendation'),
                                                );
                                              },
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 9,
                                                        vertical: 4),
                                                decoration: BoxDecoration(
                                                  color:
                                                      const Color(0xFFFAF6F5),
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                  border: Border.all(
                                                      color: const Color(
                                                          0xFFEDE2DF)),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    const Icon(
                                                      Icons.copy_rounded,
                                                      size: 12,
                                                      color: CgColors
                                                          .textSecondary,
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      t('複製建議', 'Copy'),
                                                      style: const TextStyle(
                                                        fontSize: 11.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: CgColors
                                                            .textSecondary,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        if (m.$1 != 'user' &&
                                            _messageActionRoutes[idx] != null)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 8),
                                            child: InkWell(
                                              key: ValueKey(
                                                  'qbot-deep-action-$idx'),
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              onTap: () {
                                                HapticFeedback.selectionClick();
                                                final rawRoute =
                                                    _messageActionRoutes[idx]!;
                                                final targetRoute =
                                                    rawRoute == '/bargains'
                                                        ? '/bargain'
                                                        : rawRoute;
                                                Navigator.of(context)
                                                    .pushNamed(targetRoute);
                                              },
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 11,
                                                        vertical: 7),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFFFF1EE),
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                  border: Border.all(
                                                      color: const Color(
                                                          0xFFF2C8C2)),
                                                ),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      switch (
                                                          _messageActionRoutes[
                                                              idx]) {
                                                        '/stamps' =>
                                                          Icons.loyalty_rounded,
                                                        '/points-mall' => Icons
                                                            .redeem_rounded,
                                                        '/wallet' => Icons
                                                            .account_balance_wallet_outlined,
                                                        '/orders' => Icons
                                                            .receipt_long_outlined,
                                                        '/orders/refunds' => Icons
                                                            .assignment_return_outlined,
                                                        '/packages' => Icons
                                                            .restaurant_menu_rounded,
                                                        '/nearby' => Icons
                                                            .map_outlined,
                                                        '/notifications' => Icons
                                                            .notifications_active_outlined,
                                                        '/cashback' => Icons
                                                            .payments_outlined,
                                                        '/login' => Icons
                                                            .login_rounded,
                                                        _ => Icons.bolt_rounded,
                                                      },
                                                      size: 15,
                                                      color: CgColors.primary,
                                                    ),
                                                    const SizedBox(width: 6),
                                                    Flexible(
                                                      child: Text(
                                                        switch (
                                                            _messageActionRoutes[
                                                                idx]) {
                                                          '/stamps' => t(
                                                              '前往印花卡專區',
                                                              'Open Stamp Cards'),
                                                          '/points-mall' => t(
                                                              '打開 Q Point 商城',
                                                              'Open Q Point Mall'),
                                                          '/wallet' => t(
                                                              '打開 Q Wallet 卡包',
                                                              'Open Q Wallet'),
                                                          '/orders' => t(
                                                              '查看我的訂單',
                                                              'Open My Orders'),
                                                          '/orders/refunds' => t(
                                                              '查看退款處理進度',
                                                              'Check Refund Status'),
                                                          '/packages' => t(
                                                              '瀏覽超值套餐專區',
                                                              'Browse Packages'),
                                                          '/nearby' => t(
                                                              '查看附近好店地圖',
                                                              'Explore Nearby Shops'),
                                                          '/notifications' => t(
                                                              '打開通知中心',
                                                              'Open Notifications'),
                                                          '/cashback' => t(
                                                              '查看堂食返現進度',
                                                              'Open Cashback'),
                                                          '/login' => t(
                                                              '登入查看個人記錄',
                                                              'Sign in to Account'),
                                                          _ => t('前往砍價專區',
                                                              'Open Bargain Zone'),
                                                        },
                                                        maxLines: 1,
                                                        overflow:
                                                            TextOverflow.ellipsis,
                                                        style: const TextStyle(
                                                          fontSize: 12.5,
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          color:
                                                              CgColors.primary,
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 4),
                                                    const Icon(
                                                      Icons
                                                          .arrow_forward_rounded,
                                                      size: 14,
                                                      color: CgColors.primary,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        if (m.$1 != 'user' && m.$4.length >= 2)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 10),
                                            child: InkWell(
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              onTap: () =>
                                                  _openDiningPollSheet(m.$4),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 11,
                                                        vertical: 8),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFFFF8EE),
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                  border: Border.all(
                                                      color: const Color(
                                                          0xFFEBD29A)),
                                                ),
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    const Icon(
                                                      Icons.how_to_vote_outlined,
                                                      size: 16,
                                                      color: Color(0xFF9A640A),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    Text(
                                                      t('生成 WhatsApp 約飯 PK 投票卡',
                                                          'Create WhatsApp dining poll'),
                                                      style: const TextStyle(
                                                        fontSize: 12.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color:
                                                            Color(0xFF8A5300),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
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
                                ),
                              ),
                                );
                              }
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: [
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
                          if (!_sending && _latestFollowUps.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 6, bottom: 4),
                              child: Wrap(
                                spacing: 7,
                                runSpacing: 7,
                                children: [
                                  for (var i = 0; i < _latestFollowUps.length; i++)
                                    Material(
                                      color: const Color(0xFFFFFBF4),
                                      shape: const StadiumBorder(
                                        side: BorderSide(
                                          color: Color(0xFFE7D3C5),
                                        ),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: InkWell(
                                        key: ValueKey('qbot-followup-$i'),
                                        onTap: () => _ask(
                                          _latestFollowUps[i],
                                          localLookup: true,
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 11,
                                            vertical: 6,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(
                                                Icons.subdirectory_arrow_right_rounded,
                                                size: 13.5,
                                                color: CgColors.primary,
                                              ),
                                              const SizedBox(width: 4),
                                              Flexible(
                                                child: Text(
                                                  _latestFollowUps[i],
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                    color: CgColors.editorialInk,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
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
                                ],
                              );
                            })),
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
                      child: SafeArea(
                        top: false,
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
                    ),
                  ])))),
    );
  }
}

class _DiningPollSheet extends StatefulWidget {
  const _DiningPollSheet({required this.offers});
  final List<QBotOffer> offers;

  @override
  State<_DiningPollSheet> createState() => _DiningPollSheetState();
}

class _DiningPollSheetState extends State<_DiningPollSheet> {
  late final Set<int> _selectedIndices = {
    0,
    if (widget.offers.length > 1) 1,
  };
  final Map<int, int> _votes = {};
  String _meetupSlot = '今晚 19:00';

  static const _meetupOptions = [
    ('今晚 19:00', 'Tonight 19:00'),
    ('明日 12:30 午市', 'Tomorrow 12:30 Lunch'),
    ('週五 19:30', 'Friday 19:30'),
  ];

  String _formatOfferLine(int rank, QBotOffer o) {
    final priceLabel = o.price != null
        ? 'HK\$${o.price!.toStringAsFixed(2)}'
        : (o.perPerson != null
            ? '人均 HK\$${o.perPerson!.toStringAsFixed(2)}'
            : '');
    final details = [
      if (o.shop.isNotEmpty) o.shop,
      if (priceLabel.isNotEmpty) priceLabel,
      if (o.savingPct != null && o.savingPct! >= 5)
        context.tr('慳${o.savingPct!.round()}%', '${o.savingPct!.round()}% off'),
      if (o.needBooking == false) context.tr('免預約', 'Walk-in'),
    ].join(' · ');
    return details.isNotEmpty
        ? '$rank️⃣ ${o.name}（$details）'
        : '$rank️⃣ ${o.name}';
  }

  String? _buildPollText() {
    final chosen = _selectedIndices.toList()..sort();
    if (chosen.length < 2) {
      showCgToast(
          context, context.tr('請最少揀選 2 間心水餐廳', 'Pick at least 2 options'));
      return null;
    }
    final t = context.tr;
    final buffer = StringBuffer()
      ..writeln(t('🍽️ 【Coupon GO! 約飯 PK 投票】$_meetupSlot',
          '🍽️ [Coupon GO! Dining Poll] $_meetupSlot'))
      ..writeln(t('唔洗再諗食咩，揀定直接領券出發：',
          'Pick a spot and claim the deal together:'));
    for (var i = 0; i < chosen.length; i++) {
      buffer.writeln(_formatOfferLine(i + 1, widget.offers[chosen[i]]));
    }
    buffer
      ..writeln(t('👉 回覆 1 / 2${chosen.length > 2 ? ' / 3' : ''} 即投票！',
          '👉 Reply 1 / 2${chosen.length > 2 ? ' / 3' : ''} to vote!'))
      ..write(publicPortalLink());
    return buffer.toString();
  }

  Future<void> _copyPoll() async {
    final text = _buildPollText();
    if (text == null) return;
    HapticFeedback.lightImpact();
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    Navigator.of(context).pop();
    showCgToast(
      context,
      context.tr('已複製 WhatsApp 約飯 PK 投票卡，貼到群組即投！',
          'WhatsApp dining poll copied! Paste into your group chat.'),
    );
  }

  Future<void> _sharePoll() async {
    final text = _buildPollText();
    if (text == null) return;
    HapticFeedback.lightImpact();
    final box = context.findRenderObject() as RenderBox?;
    try {
      await SharePlus.instance.share(ShareParams(
        text: text,
        sharePositionOrigin:
            box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      await _copyPoll();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final totalVotes = _votes.values.fold<int>(0, (sum, v) => sum + v);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            18, 6, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.how_to_vote_rounded,
                      color: CgColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t('約飯 PK 投票卡', 'WhatsApp Dining PK Poll'),
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                  Text(
                    t('揀 2–3 間', 'Pick 2–3'),
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: CgColors.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (zh, en) in _meetupOptions)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => setState(() => _meetupSlot = zh),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 11, vertical: 6),
                            decoration: BoxDecoration(
                              color: _meetupSlot == zh
                                  ? CgColors.primary.withValues(alpha: 0.1)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: _meetupSlot == zh
                                    ? CgColors.primary
                                    : CgColors.warmBorder,
                              ),
                            ),
                            child: Text(
                              t(zh, en),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: _meetupSlot == zh
                                    ? CgColors.primary
                                    : CgColors.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < widget.offers.length; i++) ...[
                Builder(builder: (context) {
                  final o = widget.offers[i];
                  final picked = _selectedIndices.contains(i);
                  final count = _votes[i] ?? 0;
                  final share = totalVotes > 0 ? count / totalVotes : 0.0;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: picked ? const Color(0xFFFFF8F6) : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: picked ? CgColors.primary : CgColors.warmBorder,
                      ),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            InkWell(
                              onTap: () => setState(() {
                                if (picked) {
                                  _selectedIndices.remove(i);
                                } else if (_selectedIndices.length < 3) {
                                  _selectedIndices.add(i);
                                } else {
                                  showCgToast(
                                      context,
                                      t('最多同時對比 3 間餐廳',
                                          'Compare up to 3 options'));
                                }
                              }),
                              child: Icon(
                                picked
                                    ? Icons.check_box_rounded
                                    : Icons.check_box_outline_blank_rounded,
                                color: picked
                                    ? CgColors.primary
                                    : CgColors.textSecondary,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    o.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  if (o.shop.isNotEmpty ||
                                      o.price != null ||
                                      o.perPerson != null)
                                    Text(
                                      [
                                        if (o.shop.isNotEmpty) o.shop,
                                        if (o.price != null)
                                          'HK\$${o.price!.toStringAsFixed(2)}'
                                        else if (o.perPerson != null)
                                          '人均 HK\$${o.perPerson!.toStringAsFixed(2)}',
                                      ].join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: CgColors.textSecondary,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () => setState(() {
                                _selectedIndices.add(i);
                                _votes[i] = count + 1;
                              }),
                              child: Text(
                                count > 0 ? '+1 ($count)' : t('投一票', 'Vote'),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700, fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                        if (totalVotes > 0) ...[
                          const SizedBox(height: 6),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: share,
                              minHeight: 5,
                              backgroundColor: const Color(0xFFF3ECEA),
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                  CgColors.primary),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                }),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const ValueKey('qbot-share-poll'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(120, 48),
                        foregroundColor: CgColors.primary,
                        side: const BorderSide(color: CgColors.primary),
                      ),
                      onPressed: _sharePoll,
                      icon: const Icon(Icons.ios_share_rounded, size: 18),
                      label: Text(t('一鍵分享', 'Share')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      key: const ValueKey('qbot-copy-poll'),
                      style: ElevatedButton.styleFrom(
                          minimumSize: const Size(160, 48)),
                      onPressed: _copyPoll,
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: Text(t('複製 WhatsApp 投票邀請',
                          'Copy WhatsApp poll invite')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

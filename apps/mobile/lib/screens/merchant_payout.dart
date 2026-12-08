import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api_client.dart';
import '../language.dart';
import '../theme.dart';
import '../widgets/merchant_layout.dart';

/// Test-mode Connect payout. A durable client request id is saved before
/// sending, and server-side unresolved operations are loaded on every visit.
class MerchantPayoutScreen extends StatelessWidget {
  const MerchantPayoutScreen(
      {super.key,
      required this.api,
      required this.shopId,
      required this.shopName});
  final ApiClient api;
  final int shopId;
  final String shopName;
  @override
  Widget build(BuildContext context) => _MerchantPayoutScreenBody(
      key: ValueKey((api, shopId)),
      api: api,
      shopId: shopId,
      shopName: shopName);
}

class _MerchantPayoutScreenBody extends StatefulWidget {
  const _MerchantPayoutScreenBody(
      {super.key,
      required this.api,
      required this.shopId,
      required this.shopName});
  final ApiClient api;
  final int shopId;
  final String shopName;
  @override
  State<_MerchantPayoutScreenBody> createState() =>
      _MerchantPayoutScreenState();
}

class _MerchantPayoutScreenState extends State<_MerchantPayoutScreenBody> {
  final _amount = TextEditingController();
  Map<String, dynamic>? _balance;
  Map<String, dynamic>? _localRequest;
  List<Map<String, dynamic>> _active = [];
  String? _key;
  String? _message;
  String? _error;
  bool _loading = true;
  bool _busy = false;
  bool _invalidSavedRequest = false;
  int _generation = 0;
  late int _sessionRevision;

  bool _isCurrent(int revision) =>
      mounted && revision == widget.api.sessionRevision;

  void _sessionChanged() {
    if (!mounted || _sessionRevision == widget.api.sessionRevision) return;
    _sessionRevision = widget.api.sessionRevision;
    _generation++;
    setState(() {
      _balance = null;
      _localRequest = null;
      _invalidSavedRequest = false;
      _active = [];
      _key = null;
      _message = null;
      _loading = false;
      _busy = false;
      _error = '登入狀態已變更，請刷新後再操作。';
    });
  }

  @override
  void initState() {
    super.initState();
    _sessionRevision = widget.api.sessionRevision;
    widget.api.addListener(_sessionChanged);
    _load();
  }

  @override
  void dispose() {
    widget.api.removeListener(_sessionChanged);
    _amount.dispose();
    super.dispose();
  }

  String _errorText(Object e) => e is ApiException ? e.message : '連線失敗，請稍後重試';

  Future<void> _load() async {
    final revision = widget.api.sessionRevision;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final values = await Future.wait([
        widget.api.get('/me'),
        widget.api.merchantConnectBalance(widget.shopId),
        widget.api.activeMerchantPayouts(widget.shopId),
      ]);
      if (!_isCurrent(revision) || generation != _generation) return;
      final userId = values[0]['id'];
      if (userId is! int) throw const FormatException('Missing user');
      final key =
          'merchant_payout:${widget.api.baseUrl}:$userId:${widget.shopId}';
      final prefs = await SharedPreferences.getInstance();
      if (!_isCurrent(revision) || generation != _generation) return;
      final saved = prefs.getString(key);
      Map<String, dynamic>? local;
      var invalid = false;
      if (saved != null) {
        try {
          final decoded = jsonDecode(saved);
          if (decoded is! Map ||
              decoded['request_id'] is! String ||
              decoded['amount'] is! String ||
              !RegExp(r'^[A-Za-z0-9_-]{16,64}$')
                  .hasMatch(decoded['request_id'] as String) ||
              !_validAmount(decoded['amount'] as String)) {
            throw const FormatException();
          }
          local = Map<String, dynamic>.from(decoded);
        } catch (_) {
          invalid = true;
        }
      }
      final raw = values[2]['payouts'];
      if (raw is! List || raw.any((item) => item is! Map)) {
        throw const FormatException('Missing payout list');
      }
      if (!_isCurrent(revision) || generation != _generation) return;
      setState(() {
        _key = key;
        _balance = values[1];
        _active = raw.map((v) => Map<String, dynamic>.from(v as Map)).toList();
        _localRequest = local;
        _invalidSavedRequest = invalid;
        _loading = false;
      });
    } catch (e) {
      if (_isCurrent(revision) && generation == _generation) {
        setState(() {
          _loading = false;
          _error = _errorText(e);
        });
      }
    }
  }

  BigInt? _cents(String value) {
    if (!RegExp(r'^\d{1,10}(?:\.\d{1,2})?$').hasMatch(value)) return null;
    final parts = value.split('.');
    return BigInt.parse(parts[0]) * BigInt.from(100) +
        BigInt.parse(parts.length == 2 ? parts[1].padRight(2, '0') : '0');
  }

  bool _validAmount(String value) =>
      (_cents(value) ?? BigInt.zero) > BigInt.zero;

  bool get _localCanRetry {
    final local = _localRequest;
    if (local == null) return false;
    if (_active.isEmpty) return true;
    final amount = _active.length == 1 ? _active.first['amount'] : null;
    return _active.length == 1 &&
        _active.first['request_id'] == local['request_id'] &&
        amount is num &&
        amount.isFinite &&
        _cents(amount.toStringAsFixed(2)) == _cents(local['amount'] as String);
  }

  Future<void> _send(Map<String, dynamic> operation) async {
    if (_busy || _key == null) return;
    final revision = widget.api.sessionRevision;
    final key = _key!;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final result = await widget.api.createMerchantPayout(widget.shopId,
          operation['amount'] as String, operation['request_id'] as String);
      if (!_isCurrent(revision)) return;
      final status = result['status'];
      if (status == 'paid_out' || status == 'failed') {
        final prefs = await SharedPreferences.getInstance();
        if (!_isCurrent(revision)) return;
        if (!await prefs.remove(key)) {
          throw const FormatException('Could not update local request');
        }
      }
      if (!mounted || !_isCurrent(revision)) return;
      final t = context.tr;
      setState(() {
        if (status == 'paid_out' || status == 'failed') _localRequest = null;
        _message = switch (status) {
          'paid_out' =>
            t('核對已完成，沒有轉移款項。', 'Verification complete. No funds were moved.'),
          'failed' =>
            t('未能完成提款核對，請重試。', 'Verification could not complete. Try again.'),
          'submitted' || 'processing' => t('核對處理中，請稍後刷新狀態。',
              'Verification in progress. Refresh the status shortly.'),
          _ => t('結果待核對，請勿另建請求。',
              'Verification pending. Do not start another request.'),
        };
      });
      await _load();
    } catch (e) {
      if (_isCurrent(revision)) {
        setState(() {
          _error = '${_errorText(e)}。請保留原請求並核對狀態。';
        });
      }
    } finally {
      if (_isCurrent(revision)) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _create() async {
    if (_busy ||
        _key == null ||
        _invalidSavedRequest ||
        _localRequest != null ||
        _active.isNotEmpty) {
      return;
    }
    final revision = widget.api.sessionRevision;
    final amount = _amount.text.trim();
    if (!_validAmount(amount)) {
      setState(() {
        _error = '請輸入大於零、最多兩位小數的金額';
      });
      return;
    }
    final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title:
                    Text(context.tr('確認提款核對', 'Confirm payout verification')),
                content: Text(context.tr(
                  '${widget.shopName}：確認核對 HK\$$amount？不會轉移款項。',
                  '${widget.shopName}: verify HK\$$amount? No funds will be moved.',
                )),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(context.tr('取消', 'Cancel'))),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(context.tr('確認提交', 'Confirm request')))
                ]));
    if (confirm != true ||
        !_isCurrent(revision) ||
        _busy ||
        _localRequest != null ||
        _active.isNotEmpty) {
      return;
    }
    setState(() {
      _busy = true;
    });
    try {
      final latest = await widget.api.activeMerchantPayouts(widget.shopId);
      if (!_isCurrent(revision)) return;
      final payouts = latest['payouts'];
      if (payouts is! List || payouts.any((row) => row is! Map)) {
        throw const FormatException('Missing payout list');
      }
      if (payouts.isNotEmpty) {
        setState(() {
          _active =
              payouts.map((v) => Map<String, dynamic>.from(v as Map)).toList();
          _busy = false;
          _message = '已有未完成提款，請先核對。';
        });
        return;
      }
      final random = Random.secure();
      final id = List.generate(
              16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
          .join();
      final op = {'request_id': id, 'amount': amount};
      final prefs = await SharedPreferences.getInstance();
      if (!_isCurrent(revision) || _key == null) return;
      final key = _key!;
      if (!await prefs.setString(key, jsonEncode(op))) {
        throw const FormatException('Save failed');
      }
      if (!_isCurrent(revision)) return;
      setState(() {
        _localRequest = op;
        _busy = false;
      });
      await _send(op);
    } catch (e) {
      if (_isCurrent(revision)) {
        setState(() {
          _error = e is ApiException ? e.message : '無法確認或保存提款請求，請稍後重試';
          _busy = false;
        });
      }
    }
  }

  Future<void> _restore(Map<String, dynamic> row) async {
    if (_busy || _key == null || _localRequest != null || _active.length != 1) {
      return;
    }
    final revision = widget.api.sessionRevision;
    if (!_canRestore(row)) return;
    final id = row['request_id'] as String;
    final value = (row['amount'] as num).toStringAsFixed(2);
    setState(() {
      _busy = true;
    });
    try {
      final op = {'request_id': id, 'amount': value};
      final prefs = await SharedPreferences.getInstance();
      if (!_isCurrent(revision) || _key == null) return;
      final key = _key!;
      if (!await prefs.setString(key, jsonEncode(op))) {
        throw const FormatException('Save failed');
      }
      if (_isCurrent(revision)) {
        setState(() {
          _localRequest = op;
        });
      }
    } catch (_) {
      if (_isCurrent(revision)) {
        setState(() {
          _error = '無法保存提款請求，請稍後重試';
        });
      }
    } finally {
      if (_isCurrent(revision)) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  bool _canRestore(Map<String, dynamic> row) {
    final id = row['request_id'];
    final amount = row['amount'];
    return id is String &&
        RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(id) &&
        amount is num &&
        amount.isFinite &&
        _validAmount(amount.toStringAsFixed(2));
  }

  Widget _receipt(BuildContext context) {
    final missing =
        _active.any((r) => (r['request_id'] ?? '').toString().trim().isEmpty);
    final recoverable = !_invalidSavedRequest &&
        (_localRequest != null
            ? _localCanRetry
            : _active.length == 1 && _canRestore(_active.single));
    final ids = {
      for (final row in [..._active, if (_localRequest != null) _localRequest!])
        if (row['request_id'] is String &&
            (row['request_id'] as String).trim().isNotEmpty)
          row['request_id'] as String
    };
    return Container(
        color: CgColors.vendorInk,
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          MerchantStatusPill(
              active: recoverable,
              label: missing
                  ? context.tr('舊單缺號', 'Missing request number')
                  : recoverable
                      ? context.tr('可恢復原請求', 'Original request available')
                      : context.tr('有衝突需核對', 'Conflicting request details')),
          for (final id in ids)
            TextButton.icon(
                key: id == ids.first
                    ? const ValueKey('payout-copy-request-id')
                    : ValueKey('payout-copy-request-id-$id'),
                style:
                    TextButton.styleFrom(foregroundColor: CgColors.vendorGold),
                onPressed: () => Clipboard.setData(ClipboardData(text: id)),
                icon: const Icon(Icons.copy, size: 16),
                label: Text(id)),
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final mode = _balance?['connect_mode'];
    final ready = _balance?['account_ready'] == true &&
        _balance?['connect_configured'] == true &&
        (mode == 'simulated' || mode == 'stripe_test');
    final available = _balance?['available'];
    return Scaffold(
        backgroundColor: CgColors.vendorPage,
        appBar: AppBar(
          title: Text(
            context.tr('提款核對', 'Payout verification'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        body: Center(
            child: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: CgTheme.formMaxWidth),
                child: ListView(
                    padding: const EdgeInsets.all(CgTheme.pageInset),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF33291E), Color(0xFF1E1913)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: const Color(0xFF5A482A)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: const Color(0x2EFFB025),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                        color: const Color(0x66E2C491)),
                                  ),
                                  child: const Icon(
                                    Icons.account_balance_wallet_outlined,
                                    color: CgColors.vendorGold,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    widget.shopName,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w800,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: CgTheme.space8),
                            Text(
                              context.tr('此流程不會轉移款項。款項狀態以實際流水為準。',
                                  'This process does not move funds. Check the ledger for the actual status.'),
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.82),
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_loading) ...[
                        const SizedBox(height: CgTheme.space12),
                        const LinearProgressIndicator(),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: CgTheme.space12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: CgColors.statusAttentionBg,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                  liveRegion: true,
                                  child: Text(_error!,
                                      style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error))),
                              TextButton(
                                  onPressed: _busy ? null : _load,
                                  child: Text(
                                      context.tr('刷新狀態', 'Refresh status'))),
                            ],
                          ),
                        ),
                      ],
                      if (_message != null) ...[
                        const SizedBox(height: CgTheme.space12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: CgColors.noticeBg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFEFDEC0)),
                          ),
                          child: Semantics(
                              liveRegion: true, child: Text(_message!)),
                        ),
                      ],
                        if (_invalidSavedRequest ||
                            _active.isNotEmpty ||
                            _localRequest != null)
                          _receipt(context),
                      if (!_loading && _error == null && _balance != null) ...[
                        const SizedBox(height: CgTheme.space16),
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFFFFF8E5), Color(0xFFFFEFC2)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFEAD29A)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  switch (mode) {
                                    'simulated' || 'stripe_test' => context.tr(
                                        '核對渠道已連接',
                                        'Verification channel connected'),
                                    'unavailable' => context.tr('未連接收款渠道',
                                        'No payout channel connected'),
                                    _ => context.tr(
                                        '收款狀態待確認', 'Payout status unconfirmed'),
                                  },
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: CgColors.vendorInk,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              MerchantAmountRow(
                                label: context.tr(
                                    '已接入流水可提取', 'Available in the ledger'),
                                value: available is num
                                    ? 'HK\$${available.toStringAsFixed(2)}'
                                    : '—',
                                emphasized: true,
                              ),
                            ],
                          ),
                        ),
                        if (_invalidSavedRequest)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(context.tr('本機提款記錄無法讀取，請聯絡平台核對。',
                                'Could not read the saved payout request. Contact support to verify it.')),
                          ),
                        if (_localRequest != null) ...[
                          const SizedBox(height: CgTheme.space12),
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: CgColors.vendorBorder),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(context.tr(
                                    '本機保留 HK\$${_localRequest!['amount']} 的提款請求；若上次未送達，重試將提交該請求。',
                                    'A request for HK\$${_localRequest!['amount']} is saved. Retrying submits the same request if it was not received.')),
                                const SizedBox(height: CgTheme.space8),
                                OutlinedButton(
                                    onPressed:
                                        _busy || !_localCanRetry || !ready
                                            ? null
                                            : () => _send(_localRequest!),
                                    child: Text(context.tr('用同一請求核對或重試',
                                        'Check or retry this request'))),
                              ],
                            ),
                          ),
                        ],
                        if (_active.isNotEmpty) ...[
                          const SizedBox(height: CgTheme.space16),
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border:
                                  Border.all(color: CgColors.vendorBorder),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  context.tr('待完成提款', 'Pending payout'),
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 6),
                                for (final row in _active)
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(context.tr('金額', 'Amount')),
                                    trailing: MerchantAmountValue(
                                      value: row['amount'] is num
                                          ? 'HK\$${(row['amount'] as num).toStringAsFixed(2)}'
                                          : context.tr(
                                              '待確認', 'Pending confirmation'),
                                    ),
                                    subtitle: Align(
                                      alignment:
                                          AlignmentDirectional.centerStart,
                                      child: Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: MerchantStatusPill(
                                          label: _payoutStatus(
                                              context, row['status']),
                                          active: false,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                        if (_active.length == 1 &&
                            _localRequest == null &&
                            !_invalidSavedRequest &&
                            _canRestore(_active.first))
                          Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _restore(_active.first),
                                  child: Text(context.tr(
                                      '恢復原提款請求', 'Resume payout request')))),
                        if (_active.any((row) => (row['request_id'] ?? '')
                            .toString()
                            .trim()
                            .isEmpty))
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(context.tr('舊提款缺少請求編號，請聯絡平台核對。',
                                'The previous payout has no request number. Contact support to verify it.')),
                          ),
                        if (_active.isEmpty &&
                            _localRequest == null &&
                            !_invalidSavedRequest) ...[
                          const SizedBox(height: CgTheme.space16),
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border:
                                  Border.all(color: CgColors.vendorBorder),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TextField(
                                    controller: _amount,
                                    keyboardType: const TextInputType
                                        .numberWithOptions(decimal: true),
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor: CgColors.vendorPage,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: const BorderSide(
                                            color: CgColors.vendorBorder),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: const BorderSide(
                                            color: CgColors.vendorBorder),
                                      ),
                                      labelText: context.tr(
                                          '提款金額（HK\$）', 'Payout amount (HK\$)'),
                                    )),
                                const SizedBox(height: CgTheme.space12),
                                MerchantPrimaryAction(
                                    onPressed: ready && !_busy ? _create : null,
                                    label: context.tr('提交提款核對',
                                        'Submit payout verification')),
                                if (!ready) ...[
                                  const SizedBox(height: CgTheme.space8),
                                  Text(context.tr('收款帳戶尚未就緒，暫不能提款。',
                                      'Payouts are unavailable until your receiving account is ready.')),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: CgTheme.space12),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                              onPressed: _busy ? null : _load,
                              icon: const Icon(Icons.refresh, size: 17),
                              label:
                                  Text(context.tr('刷新狀態', 'Refresh status'))),
                        ),
                      ],
                    ]))));
  }
}

String _payoutStatus(BuildContext context, Object? status) => switch (status) {
      'processing' || 'submitted' => context.tr('處理中', 'Processing'),
      'payout_unknown' => context.tr('結果待核對，請勿重複提款',
          'Result under review. Do not submit a second payout.'),
      _ => context.tr('狀態待確認，請聯絡平台', 'Contact support to verify the status.'),
    };

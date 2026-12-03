import 'package:flutter/material.dart';
import '../api_client.dart';
import '../models.dart';

class WithdrawalReviewScreen extends StatefulWidget {
  const WithdrawalReviewScreen({super.key, required this.api});
  final ApiClient api;
  @override
  State<WithdrawalReviewScreen> createState() => _WithdrawalReviewState();
}

class _WithdrawalReviewState extends State<WithdrawalReviewScreen> {
  static const stages = {
    'pending': '待審核',
    'approved': '待付款',
    'failed': '失敗',
    'paid': '已付款'
  };
  String stage = 'pending';
  List<dynamic> rows = [];
  int? next;
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({bool more = false}) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.api.get('/admin/withdrawals', query: {
        'status': stage,
        if (more && next != null) 'before': '$next',
      });
      if (!mounted) return;
      setState(() {
        rows = [if (more) ...rows, ...result['withdrawals']];
        next = result['next'];
      });
    } catch (e) {
      if (mounted) {
        setState(() => error = e is ApiException ? e.message : '載入失敗');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> review(int id, String target) async {
    final title =
        {'approved': '批准申請', 'paid': '登記已付款', 'failed': '解除提現預留'}[target]!;
    String detail = '';
    final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) => AlertDialog(
                  title: Text('$title · #$id'),
                  content: target == 'approved'
                      ? const Text('核對收款資料後，將此單移至待付款。')
                      : TextField(
                          autofocus: true,
                          maxLength: 200,
                          decoration: InputDecoration(
                              labelText: target == 'paid'
                                  ? '已完成轉賬的付款參考編號'
                                  : '失敗原因（顧客可見）'),
                          onChanged: (v) => update(() => detail = v.trim())),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: target == 'approved' || detail.isNotEmpty
                            ? () => Navigator.pop(ctx, true)
                            : null,
                        child: Text(title)),
                  ],
                )));
    if (accepted != true || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.post('/admin/withdrawals/$id',
          body: {'status': target, 'detail': detail});
      if (mounted) await load();
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiException ? e.message : '提交失敗，請重新整理';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFFF6F7F9),
        appBar: AppBar(
          flexibleSpace: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFF2B241C), Color(0xFF1A1611)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
          ),
          foregroundColor: Colors.white,
          title: const Text(
            '提現審核',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          actions: [
            IconButton(
                onPressed: busy ? null : load,
                tooltip: '重新整理',
                icon: const Icon(Icons.refresh)),
          ],
        ),
        body: Center(
            child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: ListView(padding: const EdgeInsets.all(16), children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE5DED0)),
                    ),
                    child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: stages.entries
                            .map((e) {
                              final selected = stage == e.key;
                              return ChoiceChip(
                                label: Text(e.value),
                                selected: selected,
                                showCheckmark: false,
                                selectedColor: const Color(0xFF2B241C),
                                backgroundColor: const Color(0xFFFAF7F1),
                                shape: StadiumBorder(
                                  side: BorderSide(
                                    color: selected
                                        ? const Color(0xFF2B241C)
                                        : const Color(0xFFE5DED0),
                                  ),
                                ),
                                labelStyle: TextStyle(
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: selected
                                      ? const Color(0xFFFFD56B)
                                      : const Color(0xFF30200A),
                                ),
                                onSelected: busy
                                    ? null
                                    : (_) {
                                        setState(() {
                                          stage = e.key;
                                          rows = [];
                                          next = null;
                                        });
                                        load();
                                      },
                              );
                            })
                            .toList()),
                  ),
                  const SizedBox(height: 12),
                  if (busy) const LinearProgressIndicator(),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    ),
                  if (!busy && error == null && rows.isEmpty)
                    Container(
                      margin: const EdgeInsets.symmetric(vertical: 16),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 32),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE5DED0)),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '暫無${stages[stage]}提現',
                        style: const TextStyle(color: Color(0xFF737373)),
                      ),
                    ),
                  for (final row in rows)
                    Builder(builder: (context) {
                      final w = CashbackWithdrawal.fromJson(row);
                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFE5DED0)),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x0826221B),
                              blurRadius: 10,
                              offset: Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFF4DC),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '${stages[stage]}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF7A5200),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '#${w.id}　HK\$${w.amount.toStringAsFixed(2)}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(
                                          fontWeight: FontWeight.w800,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures()
                                          ],
                                        ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            SelectableText(
                              '${w.accountName} · ${w.methodText} · ${row['account_ref']}',
                              style: const TextStyle(
                                fontSize: 13.5,
                                color: Color(0xFF4A4A4A),
                              ),
                            ),
                            if (w.failureReason != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                w.failureReason!,
                                style: const TextStyle(
                                  color: Color(0xFFB3261E),
                                  fontSize: 13,
                                ),
                              ),
                            ],
                            for (final event
                                in w.events.where((e) => e['status'] == 'paid'))
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  '付款參考編號 ${event['detail']}',
                                  style: const TextStyle(
                                    color: Color(0xFF157347),
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 12),
                            Wrap(spacing: 8, runSpacing: 8, children: [
                              if (stage == 'pending')
                                FilledButton(
                                    onPressed: busy
                                        ? null
                                        : () => review(w.id, 'approved'),
                                    child: const Text('批准申請')),
                              if (stage == 'approved')
                                FilledButton(
                                    onPressed: busy
                                        ? null
                                        : () => review(w.id, 'paid'),
                                    child: const Text('登記已付款')),
                              if (stage == 'pending' ||
                                  stage == 'approved' ||
                                  (stage == 'failed' && !w.holdReleased))
                                OutlinedButton(
                                    onPressed: busy
                                        ? null
                                        : () => review(w.id, 'failed'),
                                    child: Text(stage == 'failed'
                                        ? '核對舊單退款'
                                        : '記錄失敗')),
                            ]),
                          ],
                        ),
                      );
                    }),
                  if (next != null)
                    TextButton(
                        onPressed: busy ? null : () => load(more: true),
                        child: const Text('更多申請')),
                ]))),
      );
}

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api_client.dart';
import '../language.dart';
import '../theme.dart';
import '../widgets/merchant_layout.dart';

const _trialMode = bool.fromEnvironment('PUBLIC_TRIAL');

const _kHkDistrictKeywords = <String>[
  '中環',
  '上環',
  '西環',
  '堅尼地城',
  '西營盤',
  '灣仔',
  '銅鑼灣',
  '天后',
  '北角',
  '鰂魚涌',
  '太古',
  '柴灣',
  '香港仔',
  '尖沙咀',
  '佐敦',
  '油麻地',
  '旺角',
  '太子',
  '深水埗',
  '長沙灣',
  '荔枝角',
  '紅磡',
  '土瓜灣',
  '九龍城',
  '黃大仙',
  '九龍灣',
  '觀塘',
  '沙田',
  '大圍',
  '馬鞍山',
  '大埔',
  '粉嶺',
  '上水',
  '荃灣',
  '葵芳',
  '青衣',
  '屯門',
  '元朗',
  '天水圍',
  '將軍澳',
  '東涌',
];

class HkMerchantCardDraft {
  const HkMerchantCardDraft({
    this.shopName = '',
    this.contactName = '',
    this.phone = '',
    this.address = '',
    this.brNumber = '',
    this.detectedDistrict = '',
  });

  final String shopName;
  final String contactName;
  final String phone;
  final String address;
  final String brNumber;
  final String detectedDistrict;
}

String detectHkDistrictFromText(String raw) {
  for (final kw in _kHkDistrictKeywords) {
    if (raw.contains(kw)) return kw;
  }
  return '';
}

bool isValidHkPhoneInput(String raw) {
  var digits = raw.replaceAll(RegExp(r'\D'), '');
  if (digits.startsWith('852') && digits.length == 11) {
    digits = digits.substring(3);
  }
  return RegExp(r'^[2-9]\d{7}$').hasMatch(digits);
}

HkMerchantCardDraft parseHkMerchantCardText(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return const HkMerchantCardDraft();

  String shopName = '';
  String contactName = '';
  String phone = '';
  String address = '';
  String brNumber = '';

  final bracketShop =
      RegExp(r'[【《\[]([^】》\]]{2,40})[】》\]]').firstMatch(text);
  final labeledShop = RegExp(
    r'(?:店名|商戶(?:名稱)?|店舖(?:名稱)?|品牌|餐廳|Shop(?:\s*Name)?)\s*[:：]\s*([^\n；;|｜]+)',
    caseSensitive: false,
  ).firstMatch(text);
  if (labeledShop != null) {
    shopName = labeledShop.group(1)!.trim();
  } else if (bracketShop != null) {
    shopName = bracketShop.group(1)!.trim();
  }

  final brMatch = RegExp(
    r'(?:商業登記(?:證|號碼)?|商登|BR(?:\s*No\.?|\s*Number)?)\s*[:：#]?\s*(\d{4}[\s-]?\d{4})(?:[\s-]?\d{3})?',
    caseSensitive: false,
  ).firstMatch(text);
  if (brMatch != null) {
    brNumber = brMatch.group(1)!.replaceAll(RegExp(r'\D'), '');
  }

  final phoneMatches =
      RegExp(r'(?:\+?852[\s-]*)?([2-9]\d{3}[\s-]?\d{4})').allMatches(text);
  for (final m in phoneMatches) {
    final candidate = m.group(1)!.replaceAll(RegExp(r'\D'), '');
    if (candidate != brNumber) {
      phone = candidate;
      break;
    }
  }

  final labeledContact = RegExp(
    r'(?:聯絡人|負責人|東主|店長|主理人|經理|Contact)\s*[:：]\s*([^\n，,；;|｜(（0-9]{2,20})',
    caseSensitive: false,
  ).firstMatch(text);
  if (labeledContact != null) {
    contactName = labeledContact.group(1)!.trim();
  } else {
    final honorific = RegExp(
      r'([\u4e00-\u9fff]{1,3}(?:先生|小姐|女士|師傅|老闆|店長|經理))',
    ).firstMatch(text);
    if (honorific != null) {
      contactName = honorific.group(1)!.trim();
    }
  }

  final labeledAddr = RegExp(
    r'(?:地址|舖址|門市(?:地址)?|Address)\s*[:：]\s*([^\n；;|｜]+)',
    caseSensitive: false,
  ).firstMatch(text);
  if (labeledAddr != null) {
    address = labeledAddr.group(1)!.trim();
  }

  final segments = text
      .split(RegExp(r'[\n；;|｜]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  if (address.isEmpty) {
    for (final seg in segments) {
      if (RegExp(r'(?:商業登記|商登|\bBR\b|聯絡人|負責人|電話|Tel|WhatsApp)',
              caseSensitive: false)
          .hasMatch(seg)) {
        continue;
      }
      if (RegExp(r'(?:道|街|路|坊|里|廣場|中心|大廈|商場|號舖|地下|樓|室)').hasMatch(seg) &&
          (detectHkDistrictFromText(seg).isNotEmpty ||
              RegExp(r'\d+\s*號').hasMatch(seg))) {
        address = seg.replaceFirst(RegExp(r'^地址[:：\s]*'), '').trim();
        break;
      }
    }
  }

  if (shopName.isEmpty && segments.isNotEmpty) {
    for (final seg in segments) {
      if (seg == address) continue;
      if (RegExp(
              r'^(?:聯絡人|負責人|電話|Tel|WhatsApp|地址|舖址|商業登記|商登|BR)',
              caseSensitive: false)
          .hasMatch(seg)) {
        continue;
      }
      final cleaned = seg
          .replaceAll(RegExp(r'(?:\+?852[\s-]*)?[2-9]\d{3}[\s-]?\d{4}'), '')
          .replaceAll(RegExp(r'[,，/／\-\s]+$'), '')
          .trim();
      if (cleaned.length >= 2 && cleaned.length <= 36) {
        shopName = cleaned;
        break;
      }
    }
  }

  return HkMerchantCardDraft(
    shopName: shopName,
    contactName: contactName,
    phone: phone,
    address: address,
    brNumber: brNumber,
    detectedDistrict: detectHkDistrictFromText('$address $shopName $text'),
  );
}

/// Applicant journey backed by the merchant-onboarding API.
class MerchantOnboardingScreen extends StatelessWidget {
  const MerchantOnboardingScreen({
    super.key,
    required this.api,
    this.openConnectUrl,
  });
  final ApiClient api;
  final Future<bool> Function(Uri)? openConnectUrl;

  @override
  Widget build(BuildContext context) => _trialMode
      ? _PresetApplication(api: api)
      : _MerchantApplication(api: api, openConnectUrl: openConnectUrl);
}

class _PresetApplication extends StatefulWidget {
  const _PresetApplication({required this.api});

  final ApiClient api;

  @override
  State<_PresetApplication> createState() => _PresetApplicationState();
}

class _PresetApplicationState extends State<_PresetApplication> {
  static const _choices = ['海港小店', '山邊小館'];
  String? _choice;
  String? _status;
  bool _loading = true;
  bool _submitting = false;
  bool _loadFailed = false;
  bool _submitFailed = false;
  late int _session;

  @override
  void initState() {
    super.initState();
    _session = widget.api.sessionRevision;
    widget.api.addListener(_sessionChanged);
    _refresh();
  }

  @override
  void dispose() {
    widget.api.removeListener(_sessionChanged);
    super.dispose();
  }

  bool get _current => mounted && _session == widget.api.sessionRevision;

  void _sessionChanged() {
    if (_current || !mounted) return;
    setState(() {
      _choice = _status = null;
      _loading = _submitting = false;
    });
  }

  Future<void> _refresh() async {
    if (!_current || !widget.api.isLoggedIn) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final response = await widget.api.myMerchantApplications();
      final rows = response['applications'] as List<dynamic>;
      if (_current) {
        setState(() {
          _status =
              rows.isEmpty ? null : (rows.first as Map)['status'] as String;
        });
      }
    } catch (_) {
      if (_current) setState(() => _loadFailed = true);
    } finally {
      if (_current) setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    final label = _choice;
    if (!_current ||
        _submitting ||
        _status != null ||
        !_choices.contains(label)) {
      return;
    }
    setState(() {
      _submitting = true;
      _submitFailed = false;
    });
    try {
      await widget.api.submitMerchantApplication({'shop_name': label});
      if (_current) await _refresh();
    } catch (_) {
      if (!_current) return;
      // An interrupted response may still have created the application.
      // Read its status before exposing another submit.
      await _refresh();
      if (_current) setState(() => _submitFailed = _status == null);
    } finally {
      if (_current) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    return Scaffold(
      appBar: AppBar(title: Text(t('商戶入駐申請', 'Merchant application'))),
      body: Center(
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: CgTheme.formMaxWidth),
              child: ListView(
                padding: const EdgeInsets.all(CgTheme.pageInset),
                children: [
                  if (!_current || !widget.api.isLoggedIn)
                    Text(t('請從企業服務重新開啟申請。',
                        'Open the application from Business again.'))
                  else if (_loading)
                    const LinearProgressIndicator()
                  else if (_loadFailed) ...[
                    Text(t('未能讀取申請進度。',
                        'Could not load your application status.')),
                    TextButton(
                        onPressed: _refresh, child: Text(t('重試', 'Try again'))),
                  ] else if (_status != null)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.receipt_long_outlined),
                      title: Text(t('申請進度', 'Application status')),
                      subtitle: Align(
                        alignment: Alignment.centerLeft,
                        child: MerchantStatusPill(
                          label: switch (_status) {
                            'pending' => t('待審核', 'Pending review'),
                            'approved' => t('已通過', 'Approved'),
                            'rejected' => t('未通過', 'Not approved'),
                            _ => t('待確認', 'Awaiting confirmation'),
                          },
                          active: _status == 'approved',
                        ),
                      ),
                    )
                  else ...[
                    Text(t('選擇要登記的店舖。此步驟不需提供聯絡資料或文件。',
                        'Choose a shop to register. No contact details or documents are required.')),
                    const SizedBox(height: CgTheme.space16),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('preset-merchant-shop'),
                      initialValue: _choice,
                      decoration: InputDecoration(labelText: t('店舖', 'Shop')),
                      items: [
                        DropdownMenuItem(
                            value: _choices[0],
                            child: Text(t(_choices[0], 'Harbour Shop'))),
                        DropdownMenuItem(
                            value: _choices[1],
                            child: Text(t(_choices[1], 'Hillside Kitchen'))),
                      ],
                      onChanged: _submitting
                          ? null
                          : (value) => setState(() => _choice = value),
                    ),
                    const SizedBox(height: CgTheme.space16),
                    if (_submitFailed)
                      Text(t('未能提交申請，請稍後重試。',
                          'Could not submit the application. Try again later.')),
                    FilledButton(
                      key: const ValueKey('preset-merchant-submit'),
                      onPressed:
                          _choice == null || _submitting ? null : _submit,
                      child: Text(_submitting
                          ? t('提交中…', 'Submitting…')
                          : t('提交申請', 'Submit application')),
                    ),
                  ],
                ],
              ))),
    );
  }
}

class _MerchantApplication extends StatefulWidget {
  const _MerchantApplication({required this.api, this.openConnectUrl});

  final ApiClient api;
  final Future<bool> Function(Uri)? openConnectUrl;

  @override
  State<_MerchantApplication> createState() => _MerchantOnboardingScreenState();
}

class _MerchantOnboardingScreenState extends State<_MerchantApplication>
    with WidgetsBindingObserver {
  final _form = GlobalKey<FormState>();
  final _shop = TextEditingController();
  final _contact = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _brNumber = TextEditingController();
  final _bdRawInput = TextEditingController();
  final Map<String, Map<String, dynamic>> _files = {};
  Map<String, dynamic>? _application;
  Map<String, dynamic>? _contract;
  bool _loading = true;
  bool _busy = false;
  bool _showForm = false;
  bool _showBdParser = false;
  bool _accepted = false;
  bool _uncertain = false;
  bool _dirty = false;
  bool _allowExit = false;
  bool _awaitingConnectReturn = false;
  String? _connectMessage;
  String? _error;
  String? _bdParseFeedback;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    for (final c in [_shop, _contact, _phone, _address, _brNumber]) {
      c.addListener(_markDirty);
    }
    _refresh();
  }

  void _markDirty() {
    if (!_dirty && mounted) {
      setState(() {
        _dirty = true;
      });
    }
  }

  Future<void> _confirmExit(bool didPop) async {
    if (didPop || _allowExit) return;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('放棄未提交的資料？', 'Discard unsent changes?')),
        content: Text(context.tr('離開後，尚未提交的資料及所選文件不會保留在此頁。',
            'Leaving will discard unsent information and selected files.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('繼續填寫', 'Keep editing')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('離開', 'Leave')),
          ),
        ],
      ),
    );
    if (leave == true && mounted) {
      setState(() {
        _allowExit = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final c in [
      _shop,
      _contact,
      _phone,
      _address,
      _brNumber,
      _bdRawInput,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _applyBdCardDraft(String raw) {
    final draft = parseHkMerchantCardText(raw);
    if (draft.shopName.isEmpty &&
        draft.contactName.isEmpty &&
        draft.phone.isEmpty &&
        draft.address.isEmpty &&
        draft.brNumber.isEmpty) {
      return;
    }
    setState(() {
      if (draft.shopName.isNotEmpty) _shop.text = draft.shopName;
      if (draft.contactName.isNotEmpty) _contact.text = draft.contactName;
      if (draft.phone.isNotEmpty) _phone.text = draft.phone;
      if (draft.address.isNotEmpty) _address.text = draft.address;
      if (draft.brNumber.isNotEmpty) _brNumber.text = draft.brNumber;
      _dirty = true;
      _showBdParser = false;
      _bdParseFeedback = context.tr(
        '已智能填入商戶名片資料${draft.detectedDistrict.isNotEmpty ? '（識別商圈：${draft.detectedDistrict}）' : ''}，核對後即可提交！',
        'Merchant card parsed${draft.detectedDistrict.isNotEmpty ? ' (${draft.detectedDistrict})' : ''}. Review and submit!',
      );
    });
    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _awaitingConnectReturn &&
        !_busy) {
      _awaitingConnectReturn = false;
      _syncConnect();
    }
  }

  Future<void> _startConnect() async {
    if (_busy || _application == null) return;
    final badLink = context.tr(
      '未能取得有效的收款設定連結',
      'Could not get a valid payment setup link',
    );
    final unableToOpen = context.tr(
      '無法開啟收款設定，請重試',
      'Could not open payment setup. Try again.',
    );
    setState(() {
      _busy = true;
      _error = null;
      _connectMessage = null;
    });
    try {
      final result = await widget.api.startApplicationConnect(
        _application!['id'] as int,
      );
      if (result['simulated'] == true) {
        if (mounted) {
          setState(() {
            _application = {
              ..._application!,
              'stripe_status_source': 'simulated'
            };
            _connectMessage = context.tr(
                '未有可開啟的正式收款頁面。', 'No live payments page is available.');
          });
        }
        return;
      }
      final uri = Uri.tryParse(result['onboarding_url'] as String? ?? '');
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
        throw ApiException(502, badLink);
      }
      _awaitingConnectReturn = true;
      final opened = widget.openConnectUrl != null
          ? await widget.openConnectUrl!(uri)
          : await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened) {
        _awaitingConnectReturn = false;
        throw ApiException(502, unableToOpen);
      }
      if (mounted) {
        setState(() {
          _application = {
            ..._application!,
            'stripe_status_source': 'stripe_test'
          };
          _connectMessage = context.tr('已開啟收款設定；返回後請刷新收款狀態。',
              'Payments setup opened. Refresh the status when you return.');
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _connectMessage = _message(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _syncConnect() async {
    if (_busy || _application == null) return;
    setState(() {
      _busy = true;
      _connectMessage = null;
    });
    try {
      final result = await widget.api.syncApplicationConnect(
        _application!['id'] as int,
      );
      final active = result['onboarding_status'] == 'active' &&
          result['charges_enabled'] == true &&
          result['payouts_enabled'] == true &&
          result['transfers_enabled'] == true;
      final simulated = result['simulated'] == true;
      if (mounted) {
        setState(() {
          _application = {
            ..._application!,
            'stripe_status_source': simulated ? 'simulated' : 'stripe_test'
          };
          _connectMessage = active
              ? context.tr('已完成收款設定，正式收款尚未開通。',
                  'Payments setup is complete. Live payments are not enabled.')
              : context.tr('收款設定尚未完成。', 'Payments setup is incomplete.');
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _connectMessage = _message(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  String _message(Object error) => error is ApiException
      ? error.message
      : context.tr('連線失敗，請稍後重試', 'Connection failed. Try again later.');

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.api.myMerchantApplications();
      final rows = result['applications'] as List<dynamic>;
      if (!mounted) return;
      setState(() {
        _application =
            rows.isEmpty ? null : Map<String, dynamic>.from(rows.first as Map);
        _showForm = rows.isEmpty || _application?['status'] == 'rejected';
        _uncertain = false;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = _message(e);
          _loading = false;
        });
      }
    }
  }

  Future<void> _upload(String kind) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.single;
      if (file.bytes == null) throw Exception('Cannot read file');
      setState(() {
        _busy = true;
        _error = null;
      });
      final response = await widget.api.uploadMerchantDocument(
        kind,
        file.name,
        file.bytes!,
      );
      if (mounted) {
        setState(() {
          _files[kind] = Map<String, dynamic>.from(response['file'] as Map);
          _dirty = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = _message(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate() || _busy || _uncertain) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.submitMerchantApplication({
        'shop_name': _shop.text.trim(),
        'contact_name': _contact.text.trim(),
        'phone': _phone.text.trim(),
        'address': _address.text.trim(),
        'br_number': _brNumber.text.trim(),
        if (_files['br'] != null) 'br_file_id': _files['br']!['id'],
        if (_files['ci'] != null) 'ci_file_id': _files['ci']!['id'],
        if (_files['director_id'] != null)
          'director_id_file_id': _files['director_id']!['id'],
        if (_files['shop_photo'] != null)
          'shop_photo_file_ids': [_files['shop_photo']!['id']],
      });
      if (mounted) {
        setState(() {
          _dirty = false;
        });
      }
      await _refresh();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _uncertain = true;
          _error = context.tr('提交結果未能確認，請先刷新申請進度。',
              'Submission unconfirmed. Refresh the application status first.');
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _loadContract() async {
    setState(() {
      _busy = true;
      _error = null;
      _accepted = false;
    });
    try {
      final contract = await widget.api.currentMerchantContract();
      if (mounted) {
        setState(() {
          _contract = contract;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = _message(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _sign() async {
    if (!_accepted || _busy || _contract == null || _application == null) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.signMerchantContract(
        _application!['id'] as int,
        _contract!['id'] as int,
      );
      if (!mounted) return;
      setState(() {
        _contract = null;
        _accepted = false;
      });
      await _refresh();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = _message(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _download() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.merchantContractPdf(
        _application!['id'] as int,
      );
      final uri = Uri.parse(
        widget.api.baseUrl,
      ).resolve(result['download_url'] as String);
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw Exception('Could not open PDF');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = _message(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = _application;
    final status = app?['status'];
    final signed = app?['contract'] as Map?;
    final source = app?['stripe_status_source'];
    final statusText = switch (status) {
      'pending' => context.tr('待審核', 'Pending review'),
      'approved' => context.tr('審核已通過', 'Approved'),
      'rejected' => context.tr('未獲批准', 'Not approved'),
      _ => context.tr('狀態待確認', 'Awaiting confirmation'),
    };
    return PopScope(
      canPop: !_dirty || _allowExit,
      onPopInvokedWithResult: (didPop, _) => _confirmExit(didPop),
      child: Scaffold(
        appBar: AppBar(title: Text(context.tr('商戶入駐', 'Merchant application'))),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: CgTheme.formMaxWidth),
                  child: ListView(
                    padding: const EdgeInsets.all(CgTheme.pageInset),
                    children: [
                      Text(context.tr('申請入駐', 'Apply to join'),
                          style: Theme.of(context).textTheme.titleLarge),
                      const SizedBox(height: CgTheme.space8),
                      Text(context.tr('填寫商店資料、提交文件並簽署當前合約，可在此查看申請進度。',
                          'Enter your shop details, submit documents and sign the current agreement. Track your application here.')),
                      const SizedBox(height: CgTheme.space20),
                      if (_error != null) ...[
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            _error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                        const SizedBox(height: CgTheme.space8),
                        TextButton(
                          onPressed: _busy ? null : _refresh,
                          child: Text(context.tr(
                              '刷新申請進度', 'Refresh application status')),
                        ),
                      ],
                      if (app != null) ...[
                        Row(children: [
                          Expanded(
                              child: Text(
                            '${app['shop_name']}',
                            style: Theme.of(context).textTheme.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )),
                          const SizedBox(width: CgTheme.space8),
                          MerchantStatusPill(
                              label: statusText, active: status == 'approved'),
                        ]),
                        if (status == 'rejected' &&
                            (app['reject_reason'] as String? ?? '').isNotEmpty)
                          Text(context.tr('原因：${app['reject_reason']}',
                              'Reason: ${app['reject_reason']}')),
                        const SizedBox(height: CgTheme.space8),
                        Text(
                          signed == null
                              ? context.tr('合約：尚未簽署', 'Agreement: not signed')
                              : context.tr('合約：已簽署版本 ${signed['version']}',
                                  'Agreement: signed version ${signed['version']}'),
                        ),
                        Text(switch (source) {
                          'simulated' || 'stripe_test' => context.tr(
                              '收款帳戶：未開通正式收款',
                              'Payments account: live payments not enabled'),
                          'unverified' => context.tr('收款帳戶：狀態尚未驗證',
                              'Payments account: status not verified'),
                          'not_started' => context.tr('收款帳戶：尚未開始',
                              'Payments account: setup not started'),
                          _ => context.tr('收款帳戶：狀態待確認',
                              'Payments account: status unconfirmed'),
                        }),
                        if (app['ai_precheck'] case final Map precheck) ...[
                          const SizedBox(height: CgTheme.space8),
                          Container(
                            key: const ValueKey('onboarding-server-precheck'),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFFBF4),
                              borderRadius: BorderRadius.circular(10),
                              border:
                                  Border.all(color: const Color(0xFFE5D4B3)),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  precheck['ready_to_approve'] == true
                                      ? Icons.verified_rounded
                                      : Icons.fact_check_outlined,
                                  size: 16,
                                  color: precheck['ready_to_approve'] == true
                                      ? const Color(0xFF176836)
                                      : const Color(0xFF8A5600),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    context.tr(
                                      '智能預審就緒度 ${precheck['readiness_score'] ?? 0}%'
                                      '${(precheck['detected_district'] as String? ?? '').isNotEmpty ? ' · ${precheck['detected_district']}商圈' : ''}'
                                      '${precheck['ready_to_approve'] == true ? ' · 已齊備審批條件' : ''}',
                                      'Pre-audit readiness ${precheck['readiness_score'] ?? 0}%',
                                    ),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF4A3310),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: CgTheme.space12),
                        if (status == 'pending') ...[
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton(
                              onPressed: _busy ? null : _startConnect,
                              child: Text(
                                  context.tr('開啟收款設定', 'Open payments setup')),
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: _busy ? null : _syncConnect,
                              child: Text(context.tr(
                                  '刷新收款狀態', 'Refresh payment status')),
                            ),
                          ),
                          if (_connectMessage != null)
                            Semantics(
                              liveRegion: true,
                              child: Text(_connectMessage!),
                            ),
                        ],
                        if (status == 'pending')
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton(
                              onPressed: _busy ? null : _loadContract,
                              child: Text(context.tr(
                                  '查看當前合約', 'View current agreement')),
                            ),
                          ),
                        if (signed != null)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: _busy ? null : _download,
                              icon: const Icon(Icons.download),
                              label: Text(context.tr(
                                  '下載已簽合約 PDF', 'Download signed agreement')),
                            ),
                          ),
                        const SizedBox(height: CgTheme.space8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: _busy ? null : _refresh,
                            child: Text(context.tr('刷新進度', 'Refresh status')),
                          ),
                        ),
                        const Divider(height: CgTheme.dividerHeight),
                      ],
                      if (_contract != null) ...[
                        Text(
                          context.tr(
                              '${_contract!['title']} · 版本 ${_contract!['version']}',
                              '${_contract!['title']} · Version ${_contract!['version']}'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (_contract!['test_only'] == true)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                                vertical: CgTheme.space8),
                            child: Text(
                              context.tr('合約內容尚待確認，未生效。',
                                  'This agreement is pending and is not in effect.'),
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ),
                        const SizedBox(height: CgTheme.space8),
                        SelectableText('${_contract!['body_text']}'),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _accepted,
                          onChanged: _busy
                              ? null
                              : (v) => setState(() {
                                    _accepted = v ?? false;
                                  }),
                          title: Text(context.tr('我已閱讀並同意以上當前版本合約',
                              'I have read and agree to the current version of the agreement above')),
                        ),
                        FilledButton(
                          onPressed: _accepted && !_busy ? _sign : null,
                          child: Text(context.tr('簽署此版本', 'Sign this version')),
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                    _contract = null;
                                    _accepted = false;
                                  }),
                          child: Text(context.tr('收起合約', 'Hide agreement')),
                        ),
                        const Divider(height: CgTheme.dividerHeight),
                      ],
                      if (_showForm)
                        Form(
                          key: _form,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Container(
                                key: const ValueKey('onboarding-bd-parser-card'),
                                margin: const EdgeInsets.only(
                                    bottom: CgTheme.space16),
                                padding: const EdgeInsets.all(13),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFFBF4),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                      color: const Color(0xFFEAD8BA)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    InkWell(
                                      key: const ValueKey(
                                          'onboarding-bd-parser-toggle'),
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: _busy
                                          ? null
                                          : () => setState(() =>
                                              _showBdParser = !_showBdParser),
                                      child: Row(
                                        children: [
                                          const Icon(
                                              Icons.bolt_rounded,
                                              size: 18,
                                              color: CgColors.primary),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              context.tr(
                                                  '3 分鐘極速建店 · 貼上名片或門頭文字自動填表',
                                                  '3-Min Express Setup · Paste business card to auto-fill'),
                                              style: const TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w800,
                                                color: CgColors.textPrimary,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            _showBdParser
                                                ? context.tr('收起', 'Hide')
                                                : context.tr('一鍵解析', 'Parse'),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: CgColors.primary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (_bdParseFeedback != null &&
                                        !_showBdParser) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        _bdParseFeedback!,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF176836),
                                        ),
                                      ),
                                    ],
                                    if (_showBdParser) ...[
                                      const SizedBox(height: 10),
                                      TextField(
                                        key: const ValueKey(
                                            'onboarding-bd-parser-input'),
                                        controller: _bdRawInput,
                                        enabled: !_busy,
                                        minLines: 2,
                                        maxLines: 4,
                                        decoration: InputDecoration(
                                          hintText: context.tr(
                                            '貼上 WhatsApp / 名片文字，例如：【深水埗劉森記竹昇麵】聯絡人：劉師傅 電話：+852 9345 6789 地址：深水埗桂林街48號地下 BR：65432198',
                                            'Paste shop card text (name, contact, +852 phone, HK address, 8-digit BR)',
                                          ),
                                          filled: true,
                                          fillColor: Colors.white,
                                          isDense: true,
                                          border: OutlineInputBorder(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: [
                                          for (final sample in const [
                                            (
                                              label: '示例：深水埗竹昇麵店',
                                              raw:
                                                  '【深水埗劉森記竹昇麵】聯絡人：劉師傅；電話：+852 9345 6789；地址：深水埗桂林街48號地下；商業登記：65432198',
                                            ),
                                            (
                                              label: '示例：觀塘普拉提館',
                                              raw:
                                                  '店名：觀塘呼吸空間普拉提｜負責人：陳小姐｜Tel: 6123-4567｜地址：觀塘成業街7號寧晉中心18樓B室｜BR: 38291047',
                                            ),
                                          ])
                                            InkWell(
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              onTap: _busy
                                                  ? null
                                                  : () {
                                                      _bdRawInput.text =
                                                          sample.raw;
                                                      _applyBdCardDraft(
                                                          sample.raw);
                                                    },
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 9,
                                                        vertical: 5),
                                                decoration: BoxDecoration(
                                                  color: Colors.white,
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                  border: Border.all(
                                                      color: const Color(
                                                          0xFFE3CEA8)),
                                                ),
                                                child: Text(
                                                  sample.label,
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: Color(0xFF4A3310),
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: FilledButton.icon(
                                          key: const ValueKey(
                                              'onboarding-bd-parser-apply'),
                                          onPressed: _busy
                                              ? null
                                              : () => _applyBdCardDraft(
                                                  _bdRawInput.text),
                                          icon: const Icon(
                                              Icons.auto_fix_high_rounded,
                                              size: 16),
                                          label: Text(context.tr(
                                              '智能解析並填表', 'Parse & auto-fill')),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              Text(context.tr('商店資料', 'Shop details'),
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              const SizedBox(height: CgTheme.space12),
                              TextFormField(
                                controller: _shop,
                                decoration: InputDecoration(
                                  labelText:
                                      context.tr('商店名稱 *', 'Shop name *'),
                                ),
                                validator: (v) => v == null || v.trim().isEmpty
                                    ? context.tr(
                                        '請填寫商店名稱', 'Enter the shop name')
                                    : null,
                              ),
                              const SizedBox(height: CgTheme.space12),
                              TextFormField(
                                controller: _contact,
                                decoration: InputDecoration(
                                  labelText:
                                      context.tr('聯絡人', 'Contact person'),
                                ),
                              ),
                              const SizedBox(height: CgTheme.space12),
                              TextFormField(
                                controller: _phone,
                                keyboardType: TextInputType.phone,
                                decoration: InputDecoration(
                                  labelText:
                                      context.tr('聯絡電話', 'Contact phone'),
                                ),
                              ),
                              const SizedBox(height: CgTheme.space12),
                              TextFormField(
                                controller: _address,
                                decoration: InputDecoration(
                                  labelText: context.tr('商店地址', 'Shop address'),
                                ),
                              ),
                              const SizedBox(height: CgTheme.space12),
                              TextFormField(
                                controller: _brNumber,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  labelText: context.tr('商業登記號碼（選填）',
                                      'Business registration number (optional)'),
                                ),
                                validator: (v) {
                                  final value = (v ?? '').replaceAll(
                                    RegExp(r'[\s-]'),
                                    '',
                                  );
                                  return value.isNotEmpty &&
                                          !RegExp(r'^\d{8}$').hasMatch(value)
                                      ? context.tr(
                                          '請輸入 8 位數字', 'Enter 8 digits')
                                      : null;
                                },
                              ),
                              const SizedBox(height: CgTheme.space24),
                              Text(context.tr('入駐文件', 'Application documents'),
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              Text(context.tr('支援 PDF、JPG 或 PNG。可先提交現有文件。',
                                  'PDF, JPG and PNG are accepted. Submit the documents you have.')),
                              for (final entry in {
                                'br': context.tr('商業登記證',
                                    'Business registration certificate'),
                                'ci': context.tr(
                                    '公司註冊證書', 'Certificate of incorporation'),
                                'director_id': context.tr(
                                    '董事身份證明', 'Director identification'),
                                'shop_photo': context.tr('店舖照片', 'Shop photos'),
                              }.entries)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(entry.value),
                                  subtitle: Text(
                                    _files[entry.key]?['original_filename']
                                            ?.toString() ??
                                        context.tr('尚未上傳', 'Not uploaded'),
                                  ),
                                  trailing: OutlinedButton(
                                    onPressed:
                                        _busy ? null : () => _upload(entry.key),
                                    child: Text(
                                      _files.containsKey(entry.key)
                                          ? context.tr('更換', 'Replace')
                                          : context.tr('上傳', 'Upload'),
                                    ),
                                  ),
                                ),
                              const SizedBox(height: CgTheme.space12),
                              ListenableBuilder(
                                listenable: Listenable.merge(
                                    [_shop, _contact, _phone, _address, _brNumber]),
                                builder: (context, _) {
                                  final hasName = _shop.text.trim().isNotEmpty;
                                  final phoneOk =
                                      isValidHkPhoneInput(_phone.text);
                                  final hasAddr =
                                      _address.text.trim().isNotEmpty;
                                  final district = detectHkDistrictFromText(
                                      '${_address.text} ${_shop.text}');
                                  final cleanBr = _brNumber.text
                                      .replaceAll(RegExp(r'[\s-]'), '');
                                  final brOk =
                                      RegExp(r'^\d{8}$').hasMatch(cleanBr);
                                  final docCount = _files.length;
                                  final score = (hasName ? 25 : 0) +
                                      (phoneOk ? 15 : 0) +
                                      (hasAddr ? 20 : 0) +
                                      (brOk ? 16 : 0) +
                                      (docCount * 6).clamp(0, 24);
                                  return Container(
                                    key: const ValueKey(
                                        'onboarding-readiness-card'),
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF9FAF8),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                          color: const Color(0xFFDCE4D8)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            const Icon(
                                                Icons.verified_user_outlined,
                                                size: 16,
                                                color: Color(0xFF176836)),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                context.tr(
                                                  'AI 入駐預審資料完整度 $score%${district.isNotEmpty ? ' · 識別商圈：$district' : ''}',
                                                  'Pre-audit completeness $score%${district.isNotEmpty ? ' · $district' : ''}',
                                                ),
                                                style: const TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: Color(0xFF174A2B),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 4,
                                          children: [
                                            _OnboardingCheckChip(
                                              label: context.tr(
                                                  '店名', 'Shop name'),
                                              ok: hasName,
                                            ),
                                            _OnboardingCheckChip(
                                              label: context.tr(
                                                  '香港電話', 'HK phone'),
                                              ok: phoneOk,
                                            ),
                                            _OnboardingCheckChip(
                                              label: context.tr(
                                                  '門市地址', 'Address'),
                                              ok: hasAddr,
                                            ),
                                            _OnboardingCheckChip(
                                              label:
                                                  context.tr('8位BR', '8-digit BR'),
                                              ok: brOk,
                                            ),
                                            _OnboardingCheckChip(
                                              label: context.tr(
                                                  '文件 $docCount/4',
                                                  'Docs $docCount/4'),
                                              ok: docCount > 0,
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                              const SizedBox(height: CgTheme.space16),
                              MerchantPrimaryAction(
                                onPressed: _busy || _uncertain ? null : _submit,
                                label: context.tr('提交申請', 'Submit application'),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

class _OnboardingCheckChip extends StatelessWidget {
  const _OnboardingCheckChip({required this.label, required this.ok});

  final String label;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: ok ? const Color(0xFFE8F5EC) : Colors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: ok ? const Color(0xFFB7DFC4) : const Color(0xFFDADCE0),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
            size: 12,
            color: ok ? const Color(0xFF176836) : CgColors.textSecondary,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: ok ? const Color(0xFF176836) : CgColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

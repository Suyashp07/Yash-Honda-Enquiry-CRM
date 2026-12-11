import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:url_launcher/url_launcher.dart';

import '../../../core/constants/api_constants.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/networking/api_client.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/file_download.dart';
import '../../../shared/widgets/app_components.dart';

class QuoteActionsScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic> enquiry;
  final Map<String, dynamic> quotation;

  const QuoteActionsScreen({
    super.key,
    required this.enquiry,
    required this.quotation,
  });

  @override
  ConsumerState<QuoteActionsScreen> createState() => _QuoteActionsScreenState();
}

class _QuoteActionsScreenState extends ConsumerState<QuoteActionsScreen> {
  bool _isSendingWA = false;
  bool _isSendingEmail = false;
  bool _isDownloadingPdf = false;
  bool _isPrinting = false;
  bool _waSent = false;
  bool _emailSent = false;
  String? _waStatus;
  String? _emailStatus;
  Map<String, dynamic>? _companySettings;
  bool _talkEnded = false;
  DateTime? _talkEndedAt;
  bool _isEndingTalk = false;
  int _remainingSeconds = 0;
  Timer? _talkTimer;

  @override
  void initState() {
    super.initState();
    final existingEnd = widget.enquiry['talkEndedAt']?.toString();
    if (existingEnd != null && existingEnd.isNotEmpty) {
      _talkEnded = true;
      _talkEndedAt = DateTime.tryParse(existingEnd)?.toLocal();
    }
    _loadCompanySettings();
  }

  @override
  void dispose() {
    _talkTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadCompanySettings() async {
    try {
      final res = await ref.read(dioProvider).get('/settings');
      if (res.data is Map && mounted) {
        final settings = Map<String, dynamic>.from(res.data as Map);
        setState(() {
          _companySettings = settings;
        });
        _startTalkCountdown(settings);
      }
    } catch (_) {}
  }

  void _startTalkCountdown(Map<String, dynamic> settings) {
    if (_talkEnded) return;
    final mins = int.tryParse(settings['defaultTalkMinutes']?.toString() ?? '') ?? 20;
    final createdAt =
        DateTime.tryParse(widget.enquiry['createdAt']?.toString() ?? '') ??
            DateTime.now();
    final deadline = createdAt.add(Duration(minutes: mins));
    final diff = deadline.difference(DateTime.now()).inSeconds;
    if (diff <= 0) {
      _endEnquiryTalk(autoClosed: true);
      return;
    }
    setState(() => _remainingSeconds = diff);
    _talkTimer?.cancel();
    _talkTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final left = deadline.difference(DateTime.now()).inSeconds;
      if (left <= 0) {
        t.cancel();
        _endEnquiryTalk(autoClosed: true);
      } else {
        setState(() => _remainingSeconds = left);
      }
    });
  }

  Future<void> _endEnquiryTalk({bool autoClosed = false}) async {
    if (_talkEnded || _isEndingTalk) return;
    final enqId = widget.enquiry['id']?.toString();
    if (enqId == null || enqId.isEmpty) return;

    setState(() => _isEndingTalk = true);
    try {
      final res = await ref.read(dioProvider).post('/enquiries/$enqId/end-talk');
      _talkTimer?.cancel();
      final endedStr = res.data is Map ? res.data['talkEndedAt']?.toString() : null;
      final endedDt = (endedStr != null ? DateTime.tryParse(endedStr) : null)?.toLocal() ??
          DateTime.now();
      if (mounted) {
        setState(() {
          _talkEnded = true;
          _talkEndedAt = endedDt;
          _remainingSeconds = 0;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF16A34A),
            content: Text(
              autoClosed
                  ? 'Enquiry talk timer completed — end time recorded (${DateFormat('hh:mm a').format(endedDt)}).'
                  : 'Enquiry talk ended at ${DateFormat('hh:mm a').format(endedDt)}.',
            ),
          ),
        );
      }
    } catch (e) {
      if (!autoClosed && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.danger,
            content: Text('Could not record end time: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isEndingTalk = false);
    }
  }

  String _formatCountdown(int secs) {
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _pdfRs(num amount) =>
      CurrencyFormatter.format(amount).replaceAll('₹', 'Rs. ');

  Future<String> _getSignedPrintUrl() async {
    final q = widget.quotation;
    final quoteIdOrNum = (q['id'] ?? q['quoteNumber'] ?? '').toString();
    final dio = ref.read(dioProvider);
    final res = await dio.get('/quotations/$quoteIdOrNum/signed-print-url');
    final relUrl = res.data?['url']?.toString() ?? '';
    final baseOrigin =
        ApiConstants.baseUrl.replaceFirst(RegExp(r'/api/?$'), '');
    return '$baseOrigin$relUrl';
  }

  Future<void> _sendWhatsApp() async {
    final customer = widget.enquiry['customer'] ?? {};
    final mobile = customer['mobile']?.toString() ?? '';
    final custName = customer['name']?.toString() ?? 'Customer';
    final q = widget.quotation;
    final quoteNumber = q['quoteNumber'] ?? 'QUOTE';
    final grandTotal = CurrencyFormatter.format(q['grandTotal']);
    final vName = q['vehicle']?['name']?.toString() ?? 'Honda Vehicle';

    final confirmed = await ConfirmationDialog.show(
      context,
      title: 'Confirm WhatsApp Dispatch',
      message:
          'Send Quotation #$quoteNumber ($grandTotal) for $vName to $custName (+91 $mobile)?',
      confirmLabel: 'Send WhatsApp',
    );
    if (!confirmed || !mounted) return;

    setState(() => _isSendingWA = true);
    try {
      final dio = ref.read(dioProvider);
      final res = await dio.post('/communications/whatsapp', data: {
        'enquiryId': widget.enquiry['id'],
        'templateName': 'quotation_send',
        'quotationId': widget.quotation['id'],
      });
      if (mounted) {
        final mode = res.data['mode']?.toString();
        final status = res.data['status']?.toString() ?? 'accepted';
        setState(() {
          _waSent = status != 'failed';
          _waStatus = status;
        });
        if (mode == 'live_meta' || mode == 'whatsapp_web_bridge') {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: mode == 'whatsapp_web_bridge'
                  ? const Color(0xFF16A34A)
                  : AppColors.info,
              content: Text(mode == 'whatsapp_web_bridge'
                  ? 'Quotation & Brochure PDF sent via WhatsApp!'
                  : 'Quotation accepted by Meta WhatsApp (awaiting delivery webhook).'),
            ),
          );
        } else {
          final signedUrl = await _getSignedPrintUrl();
          final brochureUrl =
              widget.quotation['vehicle']?['brochureUrl']?.toString() ?? '';
          final text = Uri.encodeComponent(
            'Namaste $custName, thank you for visiting Yash Honda! Here is your official quotation for $vName:\n\n'
            '• Quote No: $quoteNumber\n'
            '• Grand Total: $grandTotal\n'
            '• Quotation PDF / Print: $signedUrl\n'
            '${brochureUrl.isNotEmpty ? '• Official Vehicle Brochure (PDF): $brochureUrl\n' : ''}\n'
            'Our sales team will follow up with you shortly. Yash Honda Pune.',
          );
          final cleanMobile = mobile.replaceAll(RegExp(r'[^0-9]'), '');
          final waUrl = Uri.parse('https://wa.me/91$cleanMobile?text=$text');
          await launchUrl(waUrl, mode: LaunchMode.externalApplication);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                backgroundColor: AppColors.warning,
                content: Text(
                    'Simulated API send recorded; opening WhatsApp composer.'),
              ),
            );
          }
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _waStatus = 'failed');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.danger,
            content: Text('Could not send WhatsApp quotation: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSendingWA = false);
    }
  }

  Future<void> _sendEmail() async {
    final initialCustomerEmail =
        (widget.enquiry['customer']?['email']?.toString() ?? '').trim();
    final initialCompanyEmail =
        (_companySettings?['email']?.toString() ?? '').trim();

    final custCtrl = TextEditingController(text: initialCustomerEmail);
    final compCtrl = TextEditingController(text: initialCompanyEmail);
    String targetMode = initialCustomerEmail.contains('@')
        ? 'customer'
        : (initialCompanyEmail.contains('@') ? 'company' : 'customer');

    final recipients = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final custValid = custCtrl.text.trim().contains('@');
          final compValid = compCtrl.text.trim().contains('@');
          final canSend = (targetMode == 'customer' && custValid) ||
              (targetMode == 'company' && compValid) ||
              (targetMode == 'both' && custValid && compValid);

          Widget optionTile({
            required String value,
            required String title,
            required String subtitle,
            required IconData icon,
          }) {
            final selected = targetMode == value;
            return InkWell(
              onTap: () => setDialogState(() => targetMode = value),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color:
                      selected ? const Color(0xFFFEF2F2) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: selected
                        ? const Color(0xFFDC2626)
                        : const Color(0xFFE2E8F0),
                    width: selected ? 1.5 : 1,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      icon,
                      size: 18,
                      color: selected
                          ? const Color(0xFFDC2626)
                          : const Color(0xFF64748B),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? const Color(0xFF991B1B)
                                  : const Color(0xFF0F172A),
                            ),
                          ),
                          if (subtitle.isNotEmpty)
                            Text(
                              subtitle,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Color(0xFF64748B),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      size: 18,
                      color: selected
                          ? const Color(0xFFDC2626)
                          : const Color(0xFF94A3B8),
                    ),
                  ],
                ),
              ),
            );
          }

          return AlertDialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            title: const Text(
              'Send Quotation via Email',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  optionTile(
                    value: 'customer',
                    title: 'Customer Email',
                    subtitle: custValid ? custCtrl.text.trim() : 'Enter customer email below',
                    icon: Icons.person_outline,
                  ),
                  const SizedBox(height: 8),
                  optionTile(
                    value: 'company',
                    title: 'Company Email',
                    subtitle: compValid ? compCtrl.text.trim() : 'Enter company email below',
                    icon: Icons.business_outlined,
                  ),
                  const SizedBox(height: 8),
                  optionTile(
                    value: 'both',
                    title: 'Both (Customer & Company)',
                    subtitle: 'Send copy to customer and company',
                    icon: Icons.people_outline,
                  ),
                  const SizedBox(height: 14),
                  if (targetMode == 'customer' || targetMode == 'both') ...[
                    TextField(
                      controller: custCtrl,
                      keyboardType: TextInputType.emailAddress,
                      onChanged: (_) => setDialogState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Customer Email',
                        hintText: 'customer@example.com',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (targetMode == 'company' || targetMode == 'both') ...[
                    TextField(
                      controller: compCtrl,
                      keyboardType: TextInputType.emailAddress,
                      onChanged: (_) => setDialogState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Company Email',
                        hintText: 'dealer@yashhonda.com',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFDC2626),
                  foregroundColor: Colors.white,
                ),
                onPressed: canSend
                    ? () {
                        final list = <String>[];
                        if (targetMode == 'customer' || targetMode == 'both') {
                          list.add(custCtrl.text.trim());
                        }
                        if (targetMode == 'company' || targetMode == 'both') {
                          final ce = compCtrl.text.trim();
                          if (!list.contains(ce)) list.add(ce);
                        }
                        Navigator.pop(ctx, list);
                      }
                    : null,
                child: const Text('Send Email'),
              ),
            ],
          );
        },
      ),
    );

    if (recipients == null || recipients.isEmpty || !mounted) return;

    setState(() => _isSendingEmail = true);
    try {
      final dio = ref.read(dioProvider);
      bool allOk = true;
      String lastStatus = 'accepted';
      String lastMsg = 'Quotation accepted for email delivery.';

      for (final recipientEmail in recipients) {
        final isCompanyRecipient =
            recipientEmail.toLowerCase() == initialCompanyEmail.toLowerCase() &&
                initialCompanyEmail.isNotEmpty;
        final res = await dio.post('/communications/email', data: {
          'enquiryId': widget.enquiry['id'],
          'recipientEmail': recipientEmail,
          'subject':
              'Your Vehicle Quotation - ${widget.quotation['vehicle']?['name'] ?? 'Yash Honda'}',
          'quotationId': widget.quotation['id'],
          'includeBrochure': !isCompanyRecipient,
        });
        final ok = res.data is Map && res.data['success'] == true;
        if (!ok) allOk = false;
        lastStatus =
            (res.data is Map ? res.data['status']?.toString() : null) ??
                (ok ? 'accepted' : 'failed');
        lastMsg = res.data['message']?.toString() ?? lastMsg;
      }

      if (mounted) {
        setState(() {
          _emailSent = allOk;
          _emailStatus = lastStatus;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: !allOk
                ? AppColors.danger
                : (lastStatus == 'simulated'
                    ? AppColors.warning
                    : AppColors.info),
            content: Text(
              recipients.length > 1 && allOk
                  ? 'Quotation sent to ${recipients.join(' & ')}.'
                  : lastMsg,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        String msg = 'Email send error.';
        if (e is DioException && e.response?.data is Map) {
          final rawMsg = (e.response!.data as Map)['message'];
          msg =
              rawMsg is List ? rawMsg.join(', ') : (rawMsg?.toString() ?? msg);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: AppColors.danger, content: Text(msg)),
        );
      }
    } finally {
      if (mounted) setState(() => _isSendingEmail = false);
    }
  }

  Future<void> _printQuotation() async {
    if (_isPrinting) return;
    setState(() => _isPrinting = true);
    try {
      final signedUrl = await _getSignedPrintUrl();
      if (signedUrl.isEmpty) throw Exception('Empty print URL');
      final uri = Uri.parse(signedUrl);
      final launched =
          await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched) await launchUrl(uri);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.danger,
            content: Text('Could not open print window: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  Future<void> _downloadPdf() async {
    setState(() => _isDownloadingPdf = true);
    try {
      final q = widget.quotation;
      final e = widget.enquiry;
      final s = _companySettings ?? {};
      final customer = e['customer'] ?? {};
      final branch = e['branch'] ?? {};
      final vehicle = q['vehicle'] ?? {};
      final quoteNo = q['quoteNumber']?.toString() ?? 'QUOTE';
      final companyName = s['companyName']?.toString() ?? 'Yash Honda';
      final branchAddress =
          (branch['address'] ?? s['address'] ?? 'Pune, Maharashtra').toString();
      final gstin = (s['gstNumber'] ?? '').toString().trim().isNotEmpty
          ? s['gstNumber'].toString()
          : 'Not configured';
      final purchaseMode = (e['purchaseMode'] ?? 'Cash').toString();
      final createdAt =
          DateTime.tryParse(q['createdAt']?.toString() ?? '') ?? DateTime.now();
      final dateStr = DateFormat('dd MMM yyyy').format(createdAt);

      final bankName = (s['bankName'] ?? '-').toString();
      final accountNo = (s['accountNumber'] ?? '-').toString();
      final ifsc = (s['ifsc'] ?? '-').toString();
      final upiId = (s['upiId'] ?? '-').toString();
      final grandTotalNum =
          num.tryParse(q['grandTotal']?.toString() ?? '0') ?? 0;
      final upiUri = upiId != '-' && upiId.isNotEmpty
          ? 'upi://pay?pa=$upiId&pn=${Uri.encodeComponent(companyName)}&am=$grandTotalNum&cu=INR'
          : '';

      final hasExchange = (e['exchange'] != null &&
              e['exchange'].toString().toLowerCase() != 'no') ||
          (e['exchangeModel']?.toString().isNotEmpty ?? false) ||
          e['exchangeExpectedPrice'] != null ||
          e['exchangeOfferedPrice'] != null;

      final isFinance = purchaseMode.toLowerCase() == 'finance';
      num finVal(dynamic vVal, num fallback) {
        final p = num.tryParse(vVal?.toString() ?? '');
        return (p != null && p > 0) ? p : fallback;
      }

      final dpVal =
          finVal(vehicle['financeDownpayment'], (grandTotalNum * 0.20).round());
      final emi24Val = finVal(vehicle['financeEmi24'],
          ((grandTotalNum * 0.80 * 1.12) / 24).round());
      final emi36Val = finVal(vehicle['financeEmi36'],
          ((grandTotalNum * 0.80 * 1.18) / 36).round());
      final emi48Val = finVal(vehicle['financeEmi48'],
          ((grandTotalNum * 0.80 * 1.24) / 48).round());

      pw.MemoryImage? wingLogoImg;
      try {
        final byteData = await rootBundle.load('assets/honda_wing_logo.png');
        wingLogoImg = pw.MemoryImage(byteData.buffer.asUint8List());
      } catch (_) {}

      final items = (q['items'] as List? ?? []);
      final accs = (q['accessories'] as List? ?? []);
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(32),
          build: (ctx) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              // Official Yash Honda Header
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          companyName,
                          style: pw.TextStyle(
                            color: PdfColor.fromHex('#CC0000'),
                            fontSize: 20,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          branchAddress,
                          style: pw.TextStyle(
                            color: PdfColor.fromHex('#64748B'),
                            fontSize: 9,
                          ),
                        ),
                        pw.Text(
                          'GSTIN: $gstin',
                          style: pw.TextStyle(
                            color: PdfColor.fromHex('#64748B'),
                            fontSize: 9,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'Authorised Dealer · Pune',
                          style: pw.TextStyle(
                            color: PdfColor.fromHex('#CC0000'),
                            fontSize: 9.5,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (wingLogoImg != null)
                    pw.Image(
                      wingLogoImg,
                      width: 64,
                      height: 42,
                      fit: pw.BoxFit.contain,
                    ),
                ],
              ),
              pw.Divider(height: 18, color: PdfColor.fromHex('#E2E8F0')),

              // 2x2 Metadata Grid
              pw.Row(
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('Quote No.',
                            style: pw.TextStyle(
                                fontSize: 8.5,
                                color: PdfColor.fromHex('#64748B'))),
                        pw.Text(quoteNo,
                            style: const pw.TextStyle(
                                fontSize: 11, fontWeight: pw.FontWeight.bold)),
                      ],
                    ),
                  ),
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('Date',
                            style: pw.TextStyle(
                                fontSize: 8.5,
                                color: PdfColor.fromHex('#64748B'))),
                        pw.Text(dateStr,
                            style: const pw.TextStyle(
                                fontSize: 11, fontWeight: pw.FontWeight.bold)),
                      ],
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 8),
              pw.Row(
                children: [
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('Customer',
                            style: pw.TextStyle(
                                fontSize: 8.5,
                                color: PdfColor.fromHex('#64748B'))),
                        pw.Text((customer['name'] ?? '-').toString(),
                            style: const pw.TextStyle(
                                fontSize: 11, fontWeight: pw.FontWeight.bold)),
                      ],
                    ),
                  ),
                  pw.Expanded(
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('Mobile',
                            style: pw.TextStyle(
                                fontSize: 8.5,
                                color: PdfColor.fromHex('#64748B'))),
                        pw.Text((customer['mobile'] ?? '-').toString(),
                            style: const pw.TextStyle(
                                fontSize: 11, fontWeight: pw.FontWeight.bold)),
                      ],
                    ),
                  ),
                ],
              ),
              pw.Divider(height: 18, color: PdfColor.fromHex('#E2E8F0')),

              // Vehicle, Color & Mode
              pw.Row(
                children: [
                  pw.Text(
                    vehicle['name']?.toString() ?? '-',
                    style: const pw.TextStyle(
                        fontSize: 12.5, fontWeight: pw.FontWeight.bold),
                  ),
                  pw.SizedBox(width: 8),
                  pw.Text(
                    'Color: ${q['colourName'] ?? '-'}   Mode: $purchaseMode',
                    style: pw.TextStyle(
                        fontSize: 9.5, color: PdfColor.fromHex('#64748B')),
                  ),
                ],
              ),
              pw.SizedBox(height: 10),

              // Price Breakdown
              for (final it in items)
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 3),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(it['label']?.toString() ?? '',
                          style: pw.TextStyle(
                              fontSize: 10,
                              color: PdfColor.fromHex('#334155'))),
                      pw.Text(
                          _pdfRs(
                              num.tryParse(it['amount']?.toString() ?? '0') ??
                                  0),
                          style: const pw.TextStyle(
                              fontSize: 10, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                ),
              for (final a in accs)
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 3),
                  child: pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(a['accessory']?['name']?.toString() ?? 'Add-on',
                          style: pw.TextStyle(
                              fontSize: 10,
                              color: PdfColor.fromHex('#334155'))),
                      pw.Text(
                          _pdfRs(num.tryParse(a['amount']?.toString() ?? '0') ??
                              0),
                          style: const pw.TextStyle(
                              fontSize: 10, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                ),

              pw.Divider(height: 18, color: PdfColor.fromHex('#E2E8F0')),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('Grand Total',
                      style: pw.TextStyle(
                          fontSize: 13,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColor.fromHex('#CC0000'))),
                  pw.Text(
                    _pdfRs(grandTotalNum),
                    style: pw.TextStyle(
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColor.fromHex('#CC0000'),
                    ),
                  ),
                ],
              ),

              if (isFinance) ...[
                pw.Divider(height: 18, color: PdfColor.fromHex('#E2E8F0')),
                pw.Text('Finance Option',
                    style: const pw.TextStyle(
                        fontSize: 10, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 6),
                pw.Row(
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text('Down Payment',
                              style: pw.TextStyle(
                                  fontSize: 8.5,
                                  color: PdfColor.fromHex('#64748B'))),
                          pw.Text(_pdfRs(dpVal),
                              style: const pw.TextStyle(
                                  fontSize: 10,
                                  fontWeight: pw.FontWeight.bold)),
                        ],
                      ),
                    ),
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text('EMI · 24m',
                              style: pw.TextStyle(
                                  fontSize: 8.5,
                                  color: PdfColor.fromHex('#64748B'))),
                          pw.Text(_pdfRs(emi24Val),
                              style: const pw.TextStyle(
                                  fontSize: 10,
                                  fontWeight: pw.FontWeight.bold)),
                        ],
                      ),
                    ),
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text('EMI · 36m',
                              style: pw.TextStyle(
                                  fontSize: 8.5,
                                  color: PdfColor.fromHex('#64748B'))),
                          pw.Text(_pdfRs(emi36Val),
                              style: const pw.TextStyle(
                                  fontSize: 10,
                                  fontWeight: pw.FontWeight.bold)),
                        ],
                      ),
                    ),
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text('EMI · 48m',
                              style: pw.TextStyle(
                                  fontSize: 8.5,
                                  color: PdfColor.fromHex('#64748B'))),
                          pw.Text(_pdfRs(emi48Val),
                              style: const pw.TextStyle(
                                  fontSize: 10,
                                  fontWeight: pw.FontWeight.bold)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],

              if (hasExchange) ...[
                pw.SizedBox(height: 12),
                pw.Container(
                  padding: const pw.EdgeInsets.all(10),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#FFFBEB'),
                    border: pw.Border.all(color: PdfColor.fromHex('#FDE68A')),
                    borderRadius: pw.BorderRadius.circular(6),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('Vehicle Exchange Details',
                          style: pw.TextStyle(
                              fontSize: 9.5,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColor.fromHex('#92400E'))),
                      pw.SizedBox(height: 5),
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text('Old: ${e['exchangeModel'] ?? '-'}',
                              style: const pw.TextStyle(fontSize: 9.5)),
                          pw.Text(
                              'Year/Kms/Owners: ${e['exchangeYear'] ?? '-'} / ${e['exchangeKms'] ?? '-'} km / ${e['exchangeOwners'] ?? '-'}',
                              style: const pw.TextStyle(fontSize: 9.5)),
                          pw.Text(
                              'Expected: ${e['exchangeExpectedPrice'] != null ? _pdfRs(num.tryParse(e['exchangeExpectedPrice'].toString()) ?? 0) : '-'}',
                              style: const pw.TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: pw.FontWeight.bold)),
                          pw.Text(
                              'Offered: ${e['exchangeOfferedPrice'] != null ? _pdfRs(num.tryParse(e['exchangeOfferedPrice'].toString()) ?? 0) : '-'}',
                              style: const pw.TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: pw.FontWeight.bold)),
                        ],
                      ),
                    ],
                  ),
                ),
              ],

              pw.Divider(height: 20, color: PdfColor.fromHex('#E2E8F0')),

              // Payment & UPI QR
              pw.Text('Payment',
                  style: const pw.TextStyle(
                      fontSize: 10, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 6),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('Bank: $bankName',
                          style: const pw.TextStyle(fontSize: 9.5)),
                      pw.Text('Account: $accountNo',
                          style: const pw.TextStyle(fontSize: 9.5)),
                      pw.Text('IFSC: $ifsc',
                          style: const pw.TextStyle(fontSize: 9.5)),
                      pw.Text('UPI: $upiId',
                          style: const pw.TextStyle(fontSize: 9.5)),
                    ],
                  ),
                  if (upiUri.isNotEmpty)
                    pw.BarcodeWidget(
                      barcode: pw.Barcode.qrCode(),
                      data: upiUri,
                      width: 60,
                      height: 60,
                    ),
                ],
              ),
              pw.SizedBox(height: 14),
              pw.Text(
                'Prices indicative and subject to change. Insurance as applicable. Delivery subject to availability. Exchange value declared by customer and recorded for reference only. E&OE.',
                style: pw.TextStyle(
                    fontSize: 8, color: PdfColor.fromHex('#94A3B8')),
              ),
            ],
          ),
        ),
      );
      final bytes = await doc.save();
      downloadFileBytes(
          bytes, 'YashHonda_Enquiry_$quoteNo.pdf', 'application/pdf');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF16A34A),
            content: Text('Downloaded YashHonda_Enquiry_$quoteNo.pdf'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not download PDF: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloadingPdf = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.quotation.isEmpty || widget.quotation['id'] == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.receipt_long_outlined,
                  size: 48, color: AppColors.textMuted),
              const SizedBox(height: 16),
              const Text('No active quotation in session.',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () => context.go('/enquiries'),
                child: const Text('View All Enquiries'),
              ),
            ],
          ),
        ),
      );
    }

    final q = widget.quotation;
    final e = widget.enquiry;
    final customer = e['customer'] ?? {};
    final branch = e['branch'] ?? {};
    final quoteNumber = q['quoteNumber']?.toString() ?? 'QUOTE';

    final vehicleName = q['vehicle']?['name']?.toString() ??
        ((e['quotations'] as List?)
                ?.firstWhere(
                  (item) => item['id'] == q['id'],
                  orElse: () => null,
                )?['vehicle']?['name']
                ?.toString() ??
            'Honda Vehicle');
    final colourName = q['colourName']?.toString() ?? '-';
    final items = (q['items'] as List? ?? []);
    final accessories = (q['accessories'] as List? ?? []);
    final custName = customer['name']?.toString() ?? '-';
    final custMobile = customer['mobile']?.toString() ?? '-';
    final custEmail = customer['email']?.toString() ?? '';
    final branchName = branch['name']?.toString() ?? 'Showroom';
    final purchaseMode = e['purchaseMode']?.toString() ?? 'Cash';

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1020),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top Confirmation Banner
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x080F172A),
                        blurRadius: 16,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: const Color(0xFFDCFCE7),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.check_circle_rounded,
                            size: 26, color: Color(0xFF16A34A)),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Enquiry & Quotation Ready',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(height: 5),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '$custName · $vehicleName',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF475569),
                                  ),
                                ),
                                InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: () {
                                    Clipboard.setData(
                                        ClipboardData(text: quoteNumber));
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                          content: Text(
                                              'Copied $quoteNumber to clipboard')),
                                    );
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                          color: const Color(0xFFE2E8F0)),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          '#$quoteNumber',
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF334155),
                                          ),
                                        ),
                                        const SizedBox(width: 5),
                                        const Icon(Icons.copy_rounded,
                                            size: 12, color: Color(0xFF64748B)),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (_talkEnded)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFDCFCE7),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF86EFAC)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.check_circle_outline,
                                  size: 16, color: Color(0xFF15803D)),
                              const SizedBox(width: 6),
                              Text(
                                'Talk Ended · ${DateFormat('hh:mm a').format(_talkEndedAt ?? DateTime.now())}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF15803D),
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFDC2626),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 11),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: _isEndingTalk ? null : () => _endEnquiryTalk(),
                          icon: const Icon(Icons.stop_circle_outlined, size: 17),
                          label: Text(
                            _remainingSeconds > 0
                                ? 'End Talk (${_formatCountdown(_remainingSeconds)})'
                                : 'End Enquiry Talk',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF0F172A),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 11),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () => context.go('/enquiries'),
                        icon: const Icon(Icons.visibility_outlined, size: 17),
                        label: const Text('View Enquiry',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // 2-Column Content: Left Quotation Summary | Right Actions
                LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 740;
                    final s = _companySettings ?? {};
                    final compName =
                        (s['companyName'] ?? 'Yash Honda').toString();
                    final branchAddr = (e['branch']?['address'] ??
                            s['address'] ??
                            'Pune, Maharashtra')
                        .toString();
                    final gstinStr =
                        (s['gstNumber'] ?? '').toString().trim().isNotEmpty
                            ? s['gstNumber'].toString()
                            : 'Not configured';
                    final createdAtDt =
                        DateTime.tryParse(q['createdAt']?.toString() ?? '') ??
                            DateTime.now();
                    final quoteDateStr =
                        DateFormat('dd MMM yyyy').format(createdAtDt);
                    final hasExchange = (e['exchange'] != null &&
                            e['exchange'].toString().toLowerCase() != 'no') ||
                        (e['exchangeModel']?.toString().isNotEmpty ?? false) ||
                        e['exchangeExpectedPrice'] != null ||
                        e['exchangeOfferedPrice'] != null;
                    final bankName = (s['bankName'] ?? '-').toString();
                    final accountNo = (s['accountNumber'] ?? '-').toString();
                    final ifsc = (s['ifsc'] ?? '-').toString();
                    final upiId = (s['upiId'] ?? '-').toString();
                    final upiQrUrl = (s['upiQrUrl'] ?? '').toString().trim();
                    final grandTotalNum =
                        double.tryParse((q['grandTotal'] ?? 0).toString()) ?? 0;
                    final qrSrc = upiQrUrl.isNotEmpty
                        ? upiQrUrl
                        : (upiId != '-' && upiId.isNotEmpty
                            ? 'https://api.qrserver.com/v1/create-qr-code/?size=120x120&data=${Uri.encodeComponent('upi://pay?pa=$upiId&pn=Yash%20Honda&am=$grandTotalNum')}'
                            : '');

                    final breakdownCard = Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x060F172A),
                            blurRadius: 14,
                            offset: Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Official Header
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      compName,
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w900,
                                        color: Color(0xFFCC0000),
                                        letterSpacing: -0.5,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      branchAddr,
                                      style: const TextStyle(
                                          fontSize: 10,
                                          color: Color(0xFF64748B)),
                                    ),
                                    Text(
                                      'GSTIN: $gstinStr',
                                      style: const TextStyle(
                                          fontSize: 10,
                                          color: Color(0xFF64748B)),
                                    ),
                                    const SizedBox(height: 2),
                                    const Text(
                                      'Authorised Dealer · Pune',
                                      style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: Color(0xFFCC0000)),
                                    ),
                                  ],
                                ),
                              ),
                              Image.network(
                                'https://edge.sitecorecloud.io/hondamotorc388f-hmsi8ece-prodb777-e813/media/Project/HONDA2WI/logo/honda-new-redwing-logo.png',
                                height: 38,
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => const Icon(
                                    Icons.two_wheeler,
                                    color: Color(0xFFCC0000),
                                    size: 30),
                              ),
                            ],
                          ),
                          const Divider(height: 20, color: Color(0xFFE2E8F0)),

                          // Metadata Grid
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Quote No.',
                                        style: TextStyle(
                                            fontSize: 9.5,
                                            color: Color(0xFF64748B))),
                                    Text(quoteNumber,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F172A))),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Date',
                                        style: TextStyle(
                                            fontSize: 9.5,
                                            color: Color(0xFF64748B))),
                                    Text(quoteDateStr,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F172A))),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Customer',
                                        style: TextStyle(
                                            fontSize: 9.5,
                                            color: Color(0xFF64748B))),
                                    Text(custName.toUpperCase(),
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F172A))),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Mobile',
                                        style: TextStyle(
                                            fontSize: 9.5,
                                            color: Color(0xFF64748B))),
                                    Text(custMobile,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F172A))),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 20, color: Color(0xFFE2E8F0)),

                          // Model, Color, Mode
                          Row(
                            children: [
                              Text(
                                vehicleName,
                                style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A)),
                              ),
                              const SizedBox(width: 8),
                              Text('Color: $colourName',
                                  style: const TextStyle(
                                      fontSize: 10.5,
                                      color: Color(0xFF64748B))),
                              const SizedBox(width: 8),
                              Text('Mode: $purchaseMode',
                                  style: const TextStyle(
                                      fontSize: 10.5,
                                      color: Color(0xFF64748B))),
                            ],
                          ),
                          const SizedBox(height: 10),

                          for (final it in items)
                            _priceRow(
                              it['label']?.toString() ?? 'Item',
                              CurrencyFormatter.format(it['amount']),
                            ),
                          for (final a in accessories)
                            _priceRow(
                              a['accessory']?['name']?.toString() ?? 'Add-on',
                              CurrencyFormatter.format(a['amount']),
                            ),
                          const Divider(height: 20, color: Color(0xFFE2E8F0)),

                          // Grand Total
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Grand Total',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFFCC0000),
                                ),
                              ),
                              Text(
                                CurrencyFormatter.format(q['grandTotal']),
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFFCC0000),
                                ),
                              ),
                            ],
                          ),

                          if (purchaseMode.toLowerCase() == 'finance') ...[
                            const Divider(height: 20, color: Color(0xFFE2E8F0)),
                            const Text(
                              'Finance Option',
                              style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF1E293B)),
                            ),
                            const SizedBox(height: 6),
                            Builder(builder: (context) {
                              double fin(dynamic raw, double fb) {
                                final p =
                                    double.tryParse(raw?.toString() ?? '');
                                return (p != null && p > 0) ? p : fb;
                              }

                              final qVeh = (q['vehicle'] as Map?) ?? {};
                              final dp = fin(qVeh['financeDownpayment'],
                                  grandTotalNum * 0.20);
                              final e24 = fin(qVeh['financeEmi24'],
                                  (grandTotalNum * 0.80 * 1.12) / 24);
                              final e36 = fin(qVeh['financeEmi36'],
                                  (grandTotalNum * 0.80 * 1.18) / 36);
                              final e48 = fin(qVeh['financeEmi48'],
                                  (grandTotalNum * 0.80 * 1.24) / 48);
                              return Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text('Down Payment',
                                            style: TextStyle(
                                                fontSize: 9,
                                                color: Color(0xFF64748B))),
                                        Text(CurrencyFormatter.format(dp),
                                            style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700)),
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text('EMI · 24m',
                                            style: TextStyle(
                                                fontSize: 9,
                                                color: Color(0xFF64748B))),
                                        Text(CurrencyFormatter.format(e24),
                                            style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700)),
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text('EMI · 36m',
                                            style: TextStyle(
                                                fontSize: 9,
                                                color: Color(0xFF64748B))),
                                        Text(CurrencyFormatter.format(e36),
                                            style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700)),
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text('EMI · 48m',
                                            style: TextStyle(
                                                fontSize: 9,
                                                color: Color(0xFF64748B))),
                                        Text(CurrencyFormatter.format(e48),
                                            style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700)),
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            }),
                          ],

                          if (hasExchange) ...[
                            const Divider(height: 20, color: Color(0xFFE2E8F0)),
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFFBEB),
                                borderRadius: BorderRadius.circular(6),
                                border:
                                    Border.all(color: const Color(0xFFFDE68A)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Vehicle Exchange Details',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF92400E),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Expanded(
                                          child: Text(
                                              'Old: ${e['exchangeModel'] ?? '-'}',
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight:
                                                      FontWeight.w600))),
                                      Expanded(
                                          child: Text(
                                              '${e['exchangeYear'] ?? '-'} · ${e['exchangeKms'] ?? '-'} km · ${e['exchangeOwners'] ?? '-'}',
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight:
                                                      FontWeight.w600))),
                                      Expanded(
                                          child: Text(
                                              'Expected: ${e['exchangeExpectedPrice'] != null ? CurrencyFormatter.format(e['exchangeExpectedPrice']) : '-'}',
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight:
                                                      FontWeight.w700))),
                                      Expanded(
                                          child: Text(
                                              'Offered: ${e['exchangeOfferedPrice'] != null ? CurrencyFormatter.format(e['exchangeOfferedPrice']) : '-'}',
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight:
                                                      FontWeight.w700))),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],

                          const Divider(height: 20, color: Color(0xFFE2E8F0)),
                          const Text(
                            'Payment',
                            style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF1E293B)),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Bank: $bankName',
                                        style: const TextStyle(fontSize: 11)),
                                    Text('Account: $accountNo',
                                        style: const TextStyle(fontSize: 11)),
                                    Text('IFSC: $ifsc',
                                        style: const TextStyle(fontSize: 11)),
                                    Text('UPI: $upiId',
                                        style: const TextStyle(fontSize: 11)),
                                  ],
                                ),
                              ),
                              if (qrSrc.isNotEmpty)
                                Container(
                                  width: 58,
                                  height: 58,
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                        color: const Color(0xFFCBD5E1)),
                                  ),
                                  child: qrSrc.startsWith('data:image/')
                                      ? Image.memory(
                                          base64Decode(qrSrc.split(',').last),
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, __, ___) =>
                                              const Icon(
                                                  Icons.qr_code_2_rounded,
                                                  size: 32),
                                        )
                                      : Image.network(
                                          qrSrc,
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, __, ___) =>
                                              const Icon(
                                                  Icons.qr_code_2_rounded,
                                                  size: 32),
                                        ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Prices indicative and subject to change. Insurance as applicable. Delivery subject to availability. Exchange value declared by customer and recorded for reference only. E&OE.',
                            style: TextStyle(
                                fontSize: 8.5, color: Color(0xFF94A3B8)),
                          ),
                        ],
                      ),
                    );

                    final actionsCard = Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x060F172A),
                            blurRadius: 14,
                            offset: Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Document & Share',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 14),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFDC2626),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                            ),
                            onPressed: _isDownloadingPdf ? null : _downloadPdf,
                            icon: const Icon(Icons.download_rounded, size: 18),
                            label: Text(
                              _isDownloadingPdf
                                  ? 'Preparing PDF...'
                                  : 'Download PDF Quotation',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF0F172A),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                            ),
                            onPressed: _isPrinting ? null : _printQuotation,
                            icon: _isPrinting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Color(0xFF0F172A)),
                                  )
                                : const Icon(Icons.print_outlined, size: 18),
                            label: Text(
                              _isPrinting
                                  ? 'Opening Print...'
                                  : 'Print Official Quote',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          const SizedBox(height: 18),
                          const Text(
                            'QUICK SHARE',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.7,
                              color: Color(0xFF64748B),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF16A34A),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 13),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(10)),
                                  ),
                                  onPressed:
                                      _isSendingWA ? null : _sendWhatsApp,
                                  icon: Icon(
                                      _waSent
                                          ? Icons.check_circle_outline
                                          : Icons.chat_outlined,
                                      size: 17),
                                  label: Text(
                                    _isSendingWA
                                        ? 'Sending...'
                                        : _waSent
                                            ? 'Sent'
                                            : 'WhatsApp',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF0F172A),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 13),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(10)),
                                  ),
                                  onPressed:
                                      _isSendingEmail ? null : _sendEmail,
                                  icon: Icon(
                                      _emailSent
                                          ? Icons.mark_email_read_outlined
                                          : Icons.email_outlined,
                                      size: 17),
                                  label: Text(
                                    _isSendingEmail
                                        ? 'Sending...'
                                        : _emailSent
                                            ? 'Sent'
                                            : 'Email',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 28, color: Color(0xFFE2E8F0)),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: const Color(0xFF475569),
                              padding: const EdgeInsets.symmetric(vertical: 10),
                            ),
                            onPressed: () => context.go('/enquiries'),
                            icon:
                                const Icon(Icons.arrow_back_rounded, size: 17),
                            label: const Text(
                              'Back to All Enquiries',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    );

                    if (wide) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 7, child: breakdownCard),
                          const SizedBox(width: 20),
                          Expanded(flex: 5, child: actionsCard),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        breakdownCard,
                        const SizedBox(height: 16),
                        actionsCard,
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _metaBadge(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: Color(0xFF475569),
        ),
      ),
    );
  }

  Widget _detailTile({
    required String title,
    required String primary,
    required String secondary,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            primary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            secondary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              color: Color(0xFF64748B),
            ),
          ),
        ],
      ),
    );
  }

  Widget _priceRow(String label, String amount) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(label,
                style: const TextStyle(fontSize: 13, color: Color(0xFF475569))),
          ),
          Text(amount,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A))),
        ],
      ),
    );
  }
}

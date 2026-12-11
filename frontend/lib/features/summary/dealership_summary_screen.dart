import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:dio/dio.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../core/constants/app_colors.dart';
import '../../core/networking/api_client.dart';
import '../../core/providers/branch_provider.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/file_download.dart';
import '../auth/auth_notifier.dart';

class DealershipSummaryScreen extends ConsumerStatefulWidget {
  final bool isEmbedded;

  const DealershipSummaryScreen({super.key, this.isEmbedded = false});

  @override
  ConsumerState<DealershipSummaryScreen> createState() =>
      _DealershipSummaryScreenState();
}

class _DealershipSummaryScreenState
    extends ConsumerState<DealershipSummaryScreen> {
  String _activeView = 'matrix'; // 'matrix', 'summary2'
  String _selectedPeriod = 'today'; // 'today', 'week', 'mtd', 'ytd', 'custom'
  DateTime _selectedDate = DateTime.now();
  DateTime _fromDate = DateTime.now().subtract(const Duration(days: 6));
  DateTime _toDate = DateTime.now();
  String _selectedBranch = 'all';
  bool _swapRowsCols = false;
  String _transposedFilter = 'all';

  bool _isLoading = true;
  Map<String, dynamic>? _summaryData;

  @override
  void initState() {
    super.initState();
    _selectedBranch = ref.read(selectedBranchIdProvider);
    _loadSummary();
  }

  Future<void> _loadSummary() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final dio = ref.read(dioProvider);
      final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);
      _selectedBranch = ref.read(selectedBranchIdProvider);

      final queryParams = <String, dynamic>{
        'date': dateStr,
        'period': _selectedPeriod,
        'branchId': _selectedBranch,
      };
      if (_selectedPeriod == 'custom') {
        queryParams['from'] = DateFormat('yyyy-MM-dd').format(_fromDate);
        queryParams['to'] = DateFormat('yyyy-MM-dd').format(_toDate);
      }

      final res = await dio.get('/analytics/summary/dealership',
          queryParameters: queryParams);

      if (!mounted) return;
      ref.read(lastDataUpdatedProvider.notifier).state = DateTime.now();
      ref.read(dataFreshnessErrorProvider.notifier).state = false;
      setState(() {
        _summaryData = res.data?['data'];
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      ref.read(dataFreshnessErrorProvider.notifier).state = true;
      setState(() => _isLoading = false);
      String msg = 'Failed to load Dealership Summary';
      if (e is DioException) {
        if (e.response?.statusCode == 401) {
          ref.read(authStateProvider.notifier).logout();
          return;
        }
        msg = e.response?.data?['message'] ?? e.message ?? msg;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: Colors.red.shade700),
      );
    }
  }

  void _stepDate(int delta) {
    setState(() {
      if (_selectedPeriod == 'custom') {
        final spanDays = _toDate.difference(_fromDate).inDays + 1;
        _fromDate = _fromDate.add(Duration(days: delta * spanDays));
        _toDate = _toDate.add(Duration(days: delta * spanDays));
      } else if (_selectedPeriod == 'week') {
        _selectedDate = _selectedDate.add(Duration(days: delta * 7));
      } else if (_selectedPeriod == 'mtd') {
        _selectedDate = DateTime(
            _selectedDate.year, _selectedDate.month + delta, _selectedDate.day);
      } else if (_selectedPeriod == 'ytd') {
        _selectedDate = DateTime(
            _selectedDate.year + delta, _selectedDate.month, _selectedDate.day);
      } else {
        _selectedDate = _selectedDate.add(Duration(days: delta));
      }
    });
    _loadSummary();
  }

  Future<void> _pickCustomDateRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      initialDateRange: DateTimeRange(start: _fromDate, end: _toDate),
      helpText: 'Select Summary Date Range',
      saveText: 'Apply',
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedPeriod = 'custom';
        _fromDate = picked.start;
        _toDate = picked.end;
      });
      _loadSummary();
    }
  }

  Map<String, dynamic> _buildFullTabularMatrix() {
    final branches = (_summaryData?['branches'] as List?) ?? [];
    final asOnDate = _summaryData?['asOnDate'] ?? {};
    final totalLeads = asOnDate['totalLeads'] ?? {};
    final totalBk = asOnDate['totalBk'] ?? {};
    final conversion = asOnDate['conversion'] ?? {};

    final modeBreakup = (_summaryData?['modeBreakup'] as List?) ?? [];
    final sourceBreakup = (_summaryData?['sourceBreakup'] as List?) ?? [];
    final modelWiseLeads = (_summaryData?['modelWiseLeads'] as List?) ?? [];
    final modelWiseBk = (_summaryData?['modelWiseBk'] as List?) ?? [];
    final salesExWiseBk = (_summaryData?['salesExWiseBk'] as List?) ?? [];

    final mtdModelConv = (_summaryData?['mtdModelConv'] as List?) ?? [];
    final mtdSalesExConv = (_summaryData?['mtdSalesExConv'] as List?) ?? [];
    final mtdSourceConv = (_summaryData?['mtdSourceConv'] as List?) ?? [];
    final mtdModeConv = (_summaryData?['mtdModeConv'] as List?) ?? [];

    final date = _summaryData?['date'] ?? '';
    final monthStart = _summaryData?['monthStart'] ?? '';
    final branchIds = [...branches.map((b) => b['id'].toString()), 'all'];

    final headers = <String>[
      'METRIC / BREAKDOWN',
      ...List.generate(branches.length, (i) {
        final b = branches[i];
        return '${b['name'] ?? ''}';
      }),
      'CONSOLIDATED',
    ];

    final rows = <Map<String, dynamic>>[];

    void addSection(String title) {
      rows.add({'isSection': true, 'label': title, 'cells': <String>[]});
    }

    void addDataRow(String label, List<String> cells, {bool isBold = false}) {
      rows.add({
        'isSection': false,
        'isBold': isBold,
        'label': label,
        'cells': cells,
      });
    }

    void addMatrixRows(List<dynamic> list, {String fallback = '0'}) {
      for (final item in list) {
        final label = (item['label'] ?? '').toString();
        final vals = item['values'] ?? {};
        addDataRow(
          label,
          branchIds.map((id) => (vals[id] ?? fallback).toString()).toList(),
        );
      }
    }

    addSection('AS ON DATE ($date)');
    addDataRow(
      'TOTAL LEADS',
      branchIds.map((id) => (totalLeads[id] ?? 0).toString()).toList(),
      isBold: true,
    );
    addDataRow(
      'TOTAL BK',
      branchIds.map((id) => (totalBk[id] ?? 0).toString()).toList(),
      isBold: true,
    );
    addDataRow(
      'CONVERSION',
      branchIds.map((id) => (conversion[id] ?? '0.00%').toString()).toList(),
      isBold: true,
    );

    addSection('MODE BREAK UP');
    addMatrixRows(modeBreakup);

    addSection('SOURCE');
    addMatrixRows(sourceBreakup);

    addSection('MODEL WISE LEADS');
    addMatrixRows(modelWiseLeads);

    addSection('MODEL WISE BK');
    addMatrixRows(modelWiseBk);

    addSection('SALES EX WISE BK');
    addMatrixRows(salesExWiseBk);

    addSection('MTD LEADS TO CONVERSION ($monthStart TO $date)');
    addMatrixRows(mtdModelConv, fallback: '-');

    addSection('MTD SALES EX WISE CONV');
    addMatrixRows(mtdSalesExConv, fallback: '-');

    addSection('SOURCE WISE CONVERSION (MTD)');
    addMatrixRows(mtdSourceConv, fallback: '-');

    addSection('MODE WISE BREAKUP (MTD)');
    addMatrixRows(mtdModeConv, fallback: '-');

    return {'headers': headers, 'rows': rows};
  }

  Future<void> _handlePrint() async {
    if (_summaryData == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No summary data loaded to print.')),
      );
      return;
    }
    try {
      final matrix = _buildFullTabularMatrix();
      final headers = matrix['headers'] as List<String>;
      final rows = matrix['rows'] as List<Map<String, dynamic>>;
      final periodLabel = _selectedPeriod == 'custom'
          ? '${DateFormat('dd MMM yyyy').format(_fromDate)} to ${DateFormat('dd MMM yyyy').format(_toDate)}'
          : '${_selectedPeriod.toUpperCase()} (${DateFormat('dd MMM yyyy').format(_selectedDate)})';

      String esc(dynamic v) => (v ?? '')
          .toString()
          .replaceAll('&', '&amp;')
          .replaceAll('<', '&lt;')
          .replaceAll('>', '&gt;');

      final headerHtml =
          headers.map((h) => '<th>${esc(h)}</th>').join('');
      final bodyHtml = rows.map((r) {
        if (r['isSection'] == true) {
          return '<tr class="section"><td colspan="${headers.length}">${esc(r['label'])}</td></tr>';
        }
        final cells = r['cells'] as List<String>;
        final cls = r['isBold'] == true ? ' class="bold-row"' : '';
        final tds = [
          '<td>${esc(r['label'])}</td>',
          ...cells.asMap().entries.map((entry) {
            final isLast = entry.key == cells.length - 1;
            return '<td${isLast ? ' class="cons"' : ''}>${esc(entry.value)}</td>';
          }),
        ].join('');
        return '<tr$cls>$tds</tr>';
      }).join('');

      final htmlDoc = '''<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<title>Yash Honda - Dealership Summary</title>
<style>
  body { font-family: Arial, sans-serif; color: #0F172A; margin: 18px; }
  h1 { font-size: 16px; margin: 0 0 4px 0; color: #CC0000; }
  p { font-size: 11px; color: #475569; margin: 0 0 12px 0; }
  table { width: 100%; border-collapse: collapse; font-size: 10px; }
  th, td { border: 1px solid #CBD5E1; padding: 5px 7px; text-align: left; }
  th { background: #F1F5F9; font-weight: 700; }
  tr.section td { background: #FEF2F2; color: #CC0000; font-weight: 800; letter-spacing: 0.4px; }
  tr.bold-row td { font-weight: 700; }
  td.cons { background: #FFFBEB; font-weight: 700; }
  @page { size: A4 landscape; margin: 10mm; }
</style>
</head>
<body>
  <h1>Yash Honda — Dealership Summary</h1>
  <p>Period: ${esc(periodLabel)}</p>
  <table>
    <thead><tr>$headerHtml</tr></thead>
    <tbody>$bodyHtml</tbody>
  </table>
  <script>window.addEventListener('load', function(){ setTimeout(function(){ window.print(); }, 250); });</script>
</body>
</html>''';

      printHtmlDocument(htmlDoc);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Print failed: $e')),
        );
      }
    }
  }

  Future<void> _exportCsv() async {
    if (_summaryData == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No summary data loaded to export.')),
      );
      return;
    }
    try {
      String csvCell(dynamic val) {
        final s = (val ?? '').toString().replaceAll('"', '""');
        return '"$s"';
      }

      final matrix = _buildFullTabularMatrix();
      final headers = matrix['headers'] as List<String>;
      final rows = matrix['rows'] as List<Map<String, dynamic>>;

      final buffer = StringBuffer();
      buffer.writeln(headers.map(csvCell).join(','));
      for (final r in rows) {
        if (r['isSection'] == true) {
          buffer.writeln(csvCell('--- ${r['label']} ---'));
        } else {
          final cells = r['cells'] as List<String>;
          buffer.writeln([r['label'], ...cells].map(csvCell).join(','));
        }
      }

      final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);
      await downloadTextFile(
        buffer.toString(),
        'dealership_summary_${_selectedPeriod}_$dateStr.csv',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppColors.success,
            content: Text('Full dealership summary CSV exported.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('CSV export failed: $e')),
        );
      }
    }
  }

  Future<void> _exportPdf() async {
    if (_summaryData == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No summary data loaded to export.')),
      );
      return;
    }
    try {
      final matrix = _buildFullTabularMatrix();
      final headers = matrix['headers'] as List<String>;
      final rows = matrix['rows'] as List<Map<String, dynamic>>;
      final periodLabel = _selectedPeriod == 'custom'
          ? '${DateFormat('dd MMM yyyy').format(_fromDate)} to ${DateFormat('dd MMM yyyy').format(_toDate)}'
          : '${_selectedPeriod.toUpperCase()} (${DateFormat('dd MMM yyyy').format(_selectedDate)})';

      final doc = pw.Document();
      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          margin: const pw.EdgeInsets.all(20),
          header: (ctx) => pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 8),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Yash Honda — Dealership Summary',
                  style: pw.TextStyle(
                    fontSize: 13,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColor.fromHex('#CC0000'),
                  ),
                ),
                pw.Text(
                  'Period: $periodLabel',
                  style: pw.TextStyle(
                    fontSize: 9,
                    color: PdfColor.fromHex('#475569'),
                  ),
                ),
              ],
            ),
          ),
          build: (ctx) => [
            pw.Table(
              border: pw.TableBorder.all(
                color: PdfColor.fromHex('#CBD5E1'),
                width: 0.5,
              ),
              columnWidths: {
                0: const pw.FlexColumnWidth(2.4),
                for (var i = 1; i < headers.length; i++)
                  i: const pw.FlexColumnWidth(1.1),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromHex('#F1F5F9'),
                  ),
                  children: headers
                      .map((h) => pw.Padding(
                            padding: const pw.EdgeInsets.all(4),
                            child: pw.Text(
                              h,
                              style: pw.TextStyle(
                                fontSize: 7.5,
                                fontWeight: pw.FontWeight.bold,
                                color: PdfColor.fromHex('#0F172A'),
                              ),
                            ),
                          ))
                      .toList(),
                ),
                ...rows.map((r) {
                  if (r['isSection'] == true) {
                    return pw.TableRow(
                      decoration: pw.BoxDecoration(
                        color: PdfColor.fromHex('#FEF2F2'),
                      ),
                      children: [
                        pw.Padding(
                          padding: const pw.EdgeInsets.symmetric(
                              horizontal: 4, vertical: 3.5),
                          child: pw.Text(
                            r['label'].toString(),
                            style: pw.TextStyle(
                              fontSize: 7.5,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColor.fromHex('#CC0000'),
                            ),
                          ),
                        ),
                        ...List.generate(
                          headers.length - 1,
                          (_) => pw.SizedBox(),
                        ),
                      ],
                    );
                  }
                  final cells = r['cells'] as List<String>;
                  final isBold = r['isBold'] == true;
                  return pw.TableRow(
                    children: [
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(4),
                        child: pw.Text(
                          r['label'].toString(),
                          style: pw.TextStyle(
                            fontSize: 7.5,
                            fontWeight: isBold
                                ? pw.FontWeight.bold
                                : pw.FontWeight.normal,
                            color: PdfColor.fromHex('#0F172A'),
                          ),
                        ),
                      ),
                      ...cells.asMap().entries.map((entry) {
                        final isCons = entry.key == cells.length - 1;
                        return pw.Container(
                          color: isCons ? PdfColor.fromHex('#FFFBEB') : null,
                          padding: const pw.EdgeInsets.all(4),
                          child: pw.Text(
                            entry.value,
                            style: pw.TextStyle(
                              fontSize: 7.5,
                              fontWeight: (isBold || isCons)
                                  ? pw.FontWeight.bold
                                  : pw.FontWeight.normal,
                              color: PdfColor.fromHex('#1E293B'),
                            ),
                          ),
                        );
                      }),
                    ],
                  );
                }),
              ],
            ),
          ],
        ),
      );

      final bytes = await doc.save();
      final dateStr = DateFormat('yyyy-MM-dd').format(_selectedDate);
      downloadFileBytes(
        Uint8List.fromList(bytes),
        'dealership_summary_${_selectedPeriod}_$dateStr.pdf',
        'application/pdf',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppColors.success,
            content: Text('Full dealership summary PDF exported.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('PDF export failed: $e')),
        );
      }
    }
  }

  Widget _buildSquareIconButton(IconData icon, VoidCallback onTap,
      {String? tooltip}) {
    final btn = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 17, color: const Color(0xFF475569)),
      ),
    );

    if (tooltip != null) {
      return Tooltip(message: tooltip, child: btn);
    }
    return btn;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(selectedBranchIdProvider, (prev, next) {
      if (prev != next) {
        _selectedBranch = next;
        _loadSummary();
      }
    });
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Toolbar Controls
            _buildTopControls(),
            const SizedBox(height: 16),

            // Active View Content
            if (_isLoading)
              Container(
                height: 400,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(color: AppColors.primary),
                      SizedBox(height: 16),
                      Text('Calculating dealership analytics...',
                          style: TextStyle(color: Color(0xFF64748B))),
                    ],
                  ),
                ),
              )
            else if (_summaryData == null)
              Container(
                height: 300,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: const Center(
                    child: Text('No summary data available for this range.')),
              )
            else ...[
              if (_activeView == 'matrix') _buildMatrixView(),
              if (_activeView == 'summary2') _buildSummary2View(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTopControls() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 4,
              offset: const Offset(0, 2)),
        ],
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          // View Switcher: Matrix View | Summary 2 | Financial
          Container(
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildViewTab(
                    'matrix', 'Branch comparison', Icons.table_chart_outlined,
                    tooltip:
                        'Performance matrix comparing branches, walk-ins, bookings & conversion rates'),
                _buildViewTab(
                    'summary2', 'Executive overview', Icons.grid_view_outlined,
                    tooltip:
                        'Executive KPI cards and model contribution analytics'),
              ],
            ),
          ),

          // In Matrix View: Swap Rows / Cols Button
          if (_activeView == 'matrix')
            Tooltip(
              message:
                  'Transpose matrix dimensions (swap rows and columns between branches and metrics)',
              child: InkWell(
                onTap: () => setState(() => _swapRowsCols = !_swapRowsCols),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color:
                        _swapRowsCols ? const Color(0xFFFEE2E2) : Colors.white,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                        color: _swapRowsCols
                            ? AppColors.primary
                            : const Color(0xFFCBD5E1)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.swap_horiz,
                        size: 16,
                        color: _swapRowsCols
                            ? AppColors.primary
                            : const Color(0xFF334155),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Swap Rows / Cols',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _swapRowsCols
                              ? AppColors.primary
                              : const Color(0xFF334155),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Period Switcher: Today | Week | MTD | YTD
          Container(
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                {'id': 'today', 'label': 'TODAY', 'tip': 'Analytics for today'},
                {
                  'id': 'week',
                  'label': 'WEEK',
                  'tip': 'Analytics for this week'
                },
                {
                  'id': 'mtd',
                  'label': 'MTD',
                  'tip': 'Month-to-Date cumulative analytics'
                },
                {
                  'id': 'ytd',
                  'label': 'YTD',
                  'tip': 'Year-to-Date annual metrics'
                },
                {
                  'id': 'custom',
                  'label': 'CUSTOM',
                  'tip': 'Select custom from-to date range'
                },
              ].map((item) {
                final p = item['id']!;
                final isSel = _selectedPeriod == p;
                return Tooltip(
                  message: item['tip']!,
                  child: InkWell(
                    onTap: () {
                      if (p == 'custom') {
                        _pickCustomDateRange();
                      } else {
                        setState(() => _selectedPeriod = p);
                        _loadSummary();
                      }
                    },
                    borderRadius: BorderRadius.circular(5),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: isSel ? AppColors.primary : Colors.transparent,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        item['label']!,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: isSel ? Colors.white : const Color(0xFF475569),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),

          // Date Stepper: < | Date | >
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Tooltip(
                message: 'View previous period analytics',
                child: IconButton(
                  icon: const Icon(Icons.chevron_left, size: 20),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 36),
                  onPressed: () => _stepDate(-1),
                ),
              ),
              Tooltip(
                message: _selectedPeriod == 'custom'
                    ? 'Click to change custom date range'
                    : 'Selected date: ${DateFormat('EEEE, d MMMM yyyy').format(_selectedDate)}',
                child: InkWell(
                  onTap:
                      _selectedPeriod == 'custom' ? _pickCustomDateRange : null,
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: _selectedPeriod == 'custom'
                            ? AppColors.primary
                            : const Color(0xFFCBD5E1),
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_selectedPeriod == 'custom') ...[
                          const Icon(Icons.date_range,
                              size: 15, color: AppColors.primary),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          _selectedPeriod == 'custom'
                              ? '${DateFormat('dd MMM').format(_fromDate)} – ${DateFormat('dd MMM yyyy').format(_toDate)}'
                              : DateFormat('EEE, dd MMM yyyy')
                                  .format(_selectedDate),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Tooltip(
                message: 'View next period analytics',
                child: IconButton(
                  icon: const Icon(Icons.chevron_right, size: 20),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 36),
                  onPressed: () => _stepDate(1),
                ),
              ),
            ],
          ),

          // Download (CSV / PDF), Print & Refresh (matching Enquiries screen)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PopupMenuButton<String>(
                tooltip: 'Download summary (CSV or PDF)',
                offset: const Offset(0, 40),
                color: Colors.white,
                surfaceTintColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                onSelected: (fmt) {
                  if (fmt == 'csv') {
                    _exportCsv();
                  } else if (fmt == 'pdf') {
                    _exportPdf();
                  }
                },
                itemBuilder: (ctx) => const [
                  PopupMenuItem<String>(
                    value: 'csv',
                    child: Row(
                      children: [
                        Icon(Icons.table_chart_outlined,
                            size: 18, color: Color(0xFF16A34A)),
                        SizedBox(width: 10),
                        Text('Download CSV (.csv)',
                            style: TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'pdf',
                    child: Row(
                      children: [
                        Icon(Icons.picture_as_pdf_outlined,
                            size: 18, color: Color(0xFFDC2626)),
                        SizedBox(width: 10),
                        Text('Download PDF (.pdf)',
                            style: TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ],
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(Icons.file_download_outlined,
                      size: 18, color: Color(0xFF475569)),
                ),
              ),
              const SizedBox(width: 6),
              _buildSquareIconButton(
                Icons.print_outlined,
                _handlePrint,
                tooltip: 'Print dealership summary',
              ),
              const SizedBox(width: 6),
              _buildSquareIconButton(
                Icons.refresh,
                _loadSummary,
                tooltip: 'Reload latest dealership metrics from database',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildViewTab(String id, String label, IconData icon,
      {String? tooltip}) {
    final isSel = _activeView == id;
    final tab = InkWell(
      onTap: () => setState(() => _activeView = id),
      borderRadius: BorderRadius.circular(5),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSel ? AppColors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 14,
                color: isSel ? Colors.white : const Color(0xFF475569)),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isSel ? Colors.white : const Color(0xFF334155),
              ),
            ),
          ],
        ),
      ),
    );

    if (tooltip != null) {
      return Tooltip(message: tooltip, child: tab);
    }
    return tab;
  }

  // ==========================================
  // 1. MATRIX VIEW (Full Dealership Table)
  // ==========================================
  Widget _buildMatrixView() {
    final branches = (_summaryData?['branches'] as List?) ?? [];
    final asOnDate = _summaryData?['asOnDate'] ?? {};
    final totalLeads = asOnDate['totalLeads'] ?? {};
    final totalBk = asOnDate['totalBk'] ?? {};
    final conversion = asOnDate['conversion'] ?? {};

    final modeBreakup = (_summaryData?['modeBreakup'] as List?) ?? [];
    final sourceBreakup = (_summaryData?['sourceBreakup'] as List?) ?? [];
    final modelWiseLeads = (_summaryData?['modelWiseLeads'] as List?) ?? [];
    final modelWiseBk = (_summaryData?['modelWiseBk'] as List?) ?? [];
    final salesExWiseBk = (_summaryData?['salesExWiseBk'] as List?) ?? [];

    final mtdModelConv = (_summaryData?['mtdModelConv'] as List?) ?? [];
    final mtdSalesExConv = (_summaryData?['mtdSalesExConv'] as List?) ?? [];
    final mtdSourceConv = (_summaryData?['mtdSourceConv'] as List?) ?? [];
    final mtdModeConv = (_summaryData?['mtdModeConv'] as List?) ?? [];

    final date = _summaryData?['date'] ?? '';
    final monthStart = _summaryData?['monthStart'] ?? '';

    // Branch columns list
    final branchIds = [...branches.map((b) => b['id'].toString()), 'all'];

    if (_swapRowsCols) {
      return _buildTransposedMatrix(
        branches: branches,
        branchIds: branchIds,
        totalLeads: totalLeads,
        totalBk: totalBk,
        conversion: conversion,
        modeBreakup: modeBreakup,
        sourceBreakup: sourceBreakup,
        modelWiseLeads: modelWiseLeads,
        modelWiseBk: modelWiseBk,
        salesExWiseBk: salesExWiseBk,
        mtdModelConv: mtdModelConv,
        mtdSalesExConv: mtdSalesExConv,
        mtdSourceConv: mtdSourceConv,
        mtdModeConv: mtdModeConv,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final availWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 1100.0;
        final colCount = branches.length + 1;
        final double metricWidth = availWidth >= 820
            ? (availWidth * 0.21).clamp(165.0, 220.0)
            : 180.0;
        final double rawColWidth =
            (availWidth - metricWidth - 2) / (colCount < 1 ? 1 : colCount);
        final double colWidth = rawColWidth < 92.0 ? 96.0 : rawColWidth;
        final double consolidatedWidth = colWidth;
        final double totalWidth = metricWidth + (colWidth * colCount);

        return Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE2E8F0)),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.02),
                  blurRadius: 6,
                  offset: const Offset(0, 2)),
            ],
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Table Header Row: Metric / Breakdown + Branches + Consolidated
                Container(
                  height: 40,
                  decoration: const BoxDecoration(
                    color: Color(0xFFF1F5F9),
                    border: Border(
                        bottom:
                            BorderSide(color: Color(0xFFCBD5E1), width: 1.5)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: metricWidth,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        alignment: Alignment.centerLeft,
                        child: const Text(
                          'METRIC / BREAKDOWN',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF334155),
                              letterSpacing: 0.4),
                        ),
                      ),
                      ...branches.map((b) {
                        return Container(
                          width: colWidth,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          decoration: const BoxDecoration(
                            border: Border(
                                left: BorderSide(color: Color(0xFFE2E8F0))),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            b['name'] ?? '',
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 2,
                            style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A)),
                          ),
                        );
                      }),
                      // Consolidated Column
                      Container(
                        width: consolidatedWidth,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: const BoxDecoration(
                          color: Color(0xFFFEF3C7),
                          border: Border(
                              left: BorderSide(
                                  color: Color(0xFFFDE68A), width: 2)),
                        ),
                        child: const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text('TOTAL',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFFB45309))),
                            Text('All Branches',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 10, color: Color(0xFF92400E))),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Section 1: AS ON DATE
                _buildSectionHeader('AS ON DATE ($date)', width: totalWidth),
                _buildMatrixDataRow('TOTAL LEADS', branches, branchIds,
                    (id) => (totalLeads[id] ?? 0).toString(),
                    isBold: true,
                    highlightColor: const Color(0xFF2563EB),
                    metricWidth: metricWidth,
                    colWidth: colWidth,
                    consolidatedWidth: consolidatedWidth),
                _buildMatrixDataRow('TOTAL BK', branches, branchIds,
                    (id) => (totalBk[id] ?? 0).toString(),
                    isBold: true,
                    highlightColor: const Color(0xFF16A34A),
                    metricWidth: metricWidth,
                    colWidth: colWidth,
                    consolidatedWidth: consolidatedWidth),
                _buildMatrixDataRow('CONVERSION', branches, branchIds,
                    (id) => (conversion[id] ?? '0.00%').toString(),
                    isBold: true,
                    highlightColor: const Color(0xFFDC2626),
                    metricWidth: metricWidth,
                    colWidth: colWidth,
                    consolidatedWidth: consolidatedWidth),

                // Section 2: MODE BREAK UP
                _buildSectionHeader('MODE BREAK UP', width: totalWidth),
                ...modeBreakup.map((row) => _buildMatrixDataRow(
                    row['label'] ?? '',
                    branches,
                    branchIds,
                    (id) => (row['values']?[id] ?? 0).toString(),
                    metricWidth: metricWidth,
                    colWidth: colWidth,
                    consolidatedWidth: consolidatedWidth)),

                // Section 3: SOURCE
                _buildSectionHeader('SOURCE', width: totalWidth),
                ...sourceBreakup.map((row) => _buildMatrixDataRow(
                    row['label'] ?? '',
                    branches,
                    branchIds,
                    (id) => (row['values']?[id] ?? 0).toString(),
                    metricWidth: metricWidth,
                    colWidth: colWidth,
                    consolidatedWidth: consolidatedWidth)),

                // Section 4: MODEL WISE LEADS
                _buildSectionHeader('MODEL WISE LEADS', width: totalWidth),
                ...modelWiseLeads.map((row) => _buildMatrixDataRow(
                    row['label'] ?? '',
                    branches,
                    branchIds,
                    (id) => (row['values']?[id] ?? 0).toString(),
                    metricWidth: metricWidth,
                    colWidth: colWidth,
                    consolidatedWidth: consolidatedWidth)),

                // Section 5: MODEL WISE BK
                _buildSectionHeader('MODEL WISE BK', width: totalWidth),
                ...modelWiseBk.map((row) => _buildMatrixDataRow(
                    row['label'] ?? '',
                    branches,
                    branchIds,
                    (id) => (row['values']?[id] ?? 0).toString(),
                    highlightColor: const Color(0xFF16A34A),
                    metricWidth: metricWidth,
                    colWidth: colWidth,
                    consolidatedWidth: consolidatedWidth)),

                // Section 6: SALES EX WISE BK
                _buildSectionHeader('SALES EX WISE BK', width: totalWidth),
                ...salesExWiseBk.map((row) => _buildMatrixDataRow(
                    row['label'] ?? '',
                    branches,
                    branchIds,
                    (id) => (row['values']?[id] ?? 0).toString(),
                    metricWidth: metricWidth,
                    colWidth: colWidth,
                    consolidatedWidth: consolidatedWidth)),

                // Section 7: MTD LEADS TO CONVERSION
                _buildSectionHeader(
                    'MTD LEADS TO CONVERSION ($monthStart TO $date)',
                    width: totalWidth),
                ...mtdModelConv.map((row) => _buildMatrixDataRow(
                    row['label'] ?? '',
                    branches,
                    branchIds,
                    (id) => (row['values']?[id] ?? '-').toString(),
                    isConvFormat: true,
                    metricWidth: metricWidth,
                    colWidth: colWidth,
                    consolidatedWidth: consolidatedWidth)),

                // Section 8: MTD SALES EX WISE CONV
                _buildSectionHeader('MTD SALES EX WISE CONV', width: totalWidth),
                ...mtdSalesExConv.map((row) => _buildMatrixDataRow(
                    row['label'] ?? '',
                    branches,
                    branchIds,
                    (id) => (row['values']?[id] ?? '-').toString(),
                    isConvFormat: true,
                    metricWidth: metricWidth,
                    colWidth: colWidth,
                    consolidatedWidth: consolidatedWidth)),

                // Section 9: SOURCE WISE CONVERSION (MTD)
                _buildSectionHeader('SOURCE WISE CONVERSION (MTD)',
                    width: totalWidth),
                ...mtdSourceConv.map((row) => _buildMatrixDataRow(
                    row['label'] ?? '',
                    branches,
                    branchIds,
                    (id) => (row['values']?[id] ?? '-').toString(),
                    isConvFormat: true,
                    metricWidth: metricWidth,
                    colWidth: colWidth,
                    consolidatedWidth: consolidatedWidth)),

                // Section 10: MODE WISE BREAKUP (MTD)
                _buildSectionHeader('MODE WISE BREAKUP (MTD)',
                    width: totalWidth),
                ...mtdModeConv.map((row) => _buildMatrixDataRow(
                    row['label'] ?? '',
                    branches,
                    branchIds,
                    (id) => (row['values']?[id] ?? '-').toString(),
                    isConvFormat: true,
                    metricWidth: metricWidth,
                    colWidth: colWidth,
                    consolidatedWidth: consolidatedWidth)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTransposedMatrix({
    required List branches,
    required List<String> branchIds,
    required Map totalLeads,
    required Map totalBk,
    required Map conversion,
    required List modeBreakup,
    required List sourceBreakup,
    required List modelWiseLeads,
    required List modelWiseBk,
    required List salesExWiseBk,
    required List mtdModelConv,
    required List mtdSalesExConv,
    required List mtdSourceConv,
    required List mtdModeConv,
  }) {
    // Build list of all available transposed metric columns
    final List<Map<String, dynamic>> allColumns = [
      // 1. Core KPIs
      {
        'section': 'core',
        'sectionTitle': 'AS ON DATE',
        'label': 'TOTAL LEADS',
        'width': 120.0,
        'getValue': (String id) => (totalLeads[id] ?? 0).toString(),
        'color': const Color(0xFF2563EB),
        'isBold': true,
      },
      {
        'section': 'core',
        'sectionTitle': 'AS ON DATE',
        'label': 'TOTAL BK',
        'width': 110.0,
        'getValue': (String id) => (totalBk[id] ?? 0).toString(),
        'color': const Color(0xFF16A34A),
        'isBold': true,
      },
      {
        'section': 'core',
        'sectionTitle': 'AS ON DATE',
        'label': 'CONVERSION',
        'width': 120.0,
        'getValue': (String id) => (conversion[id] ?? '0.00%').toString(),
        'color': const Color(0xFFDC2626),
        'isBold': true,
      },

      // 2. Modes
      ...modeBreakup.map((row) => {
            'section': 'mode',
            'sectionTitle': 'MODE BREAK UP',
            'label': (row['label'] ?? '').toString(),
            'width': 110.0,
            'getValue': (String id) => (row['values']?[id] ?? 0).toString(),
            'color': const Color(0xFF0F172A),
            'isBold': false,
          }),

      // 3. Sources
      ...sourceBreakup.map((row) => {
            'section': 'source',
            'sectionTitle': 'SOURCE',
            'label': (row['label'] ?? '').toString(),
            'width': 150.0,
            'getValue': (String id) => (row['values']?[id] ?? 0).toString(),
            'color': const Color(0xFF0F172A),
            'isBold': false,
          }),

      // 4. Model Wise Leads
      ...modelWiseLeads.map((row) => {
            'section': 'model',
            'sectionTitle': 'MODEL LEADS',
            'label': (row['label'] ?? '').toString(),
            'width': 140.0,
            'getValue': (String id) => (row['values']?[id] ?? 0).toString(),
            'color': const Color(0xFF0F172A),
            'isBold': false,
          }),

      // 5. Model Wise Bookings
      ...modelWiseBk.map((row) => {
            'section': 'model',
            'sectionTitle': 'MODEL BK',
            'label': '${row['label'] ?? ''} (BK)',
            'width': 140.0,
            'getValue': (String id) => (row['values']?[id] ?? 0).toString(),
            'color': const Color(0xFF16A34A),
            'isBold': true,
          }),

      // 6. Sales Executive Wise Bookings
      ...salesExWiseBk.map((row) => {
            'section': 'sales',
            'sectionTitle': 'SALES EX BK',
            'label': (row['label'] ?? '').toString(),
            'width': 145.0,
            'getValue': (String id) => (row['values']?[id] ?? 0).toString(),
            'color': const Color(0xFF0F172A),
            'isBold': false,
          }),

      // 7. MTD Model Conversion
      ...mtdModelConv.map((row) => {
            'section': 'mtd',
            'sectionTitle': 'MTD MODEL CONV',
            'label': '${row['label'] ?? ''} (MTD)',
            'width': 155.0,
            'getValue': (String id) => (row['values']?[id] ?? '-').toString(),
            'color': const Color(0xFF0F172A),
            'isBold': false,
          }),

      // 8. MTD Sales Executive Conversion
      ...mtdSalesExConv.map((row) => {
            'section': 'mtd',
            'sectionTitle': 'MTD REP CONV',
            'label': '${row['label'] ?? ''} (MTD)',
            'width': 155.0,
            'getValue': (String id) => (row['values']?[id] ?? '-').toString(),
            'color': const Color(0xFF0F172A),
            'isBold': false,
          }),

      // 9. MTD Source Conversion
      ...mtdSourceConv.map((row) => {
            'section': 'mtd',
            'sectionTitle': 'MTD SOURCE CONV',
            'label': '${row['label'] ?? ''} (MTD)',
            'width': 160.0,
            'getValue': (String id) => (row['values']?[id] ?? '-').toString(),
            'color': const Color(0xFF0F172A),
            'isBold': false,
          }),

      // 10. MTD Mode Conversion
      ...mtdModeConv.map((row) => {
            'section': 'mtd',
            'sectionTitle': 'MTD MODE CONV',
            'label': '${row['label'] ?? ''} (MTD)',
            'width': 150.0,
            'getValue': (String id) => (row['values']?[id] ?? '-').toString(),
            'color': const Color(0xFF0F172A),
            'isBold': false,
          }),
    ];

    final filteredColumns = _transposedFilter == 'all'
        ? allColumns
        : allColumns
            .where((col) => col['section'] == _transposedFilter)
            .toList();

    final filterTabs = [
      {'id': 'all', 'label': 'All Details (${allColumns.length})'},
      {'id': 'core', 'label': 'Core KPIs (3)'},
      {'id': 'mode', 'label': 'Payment Modes (${modeBreakup.length})'},
      {'id': 'source', 'label': 'Lead Sources (${sourceBreakup.length})'},
      {
        'id': 'model',
        'label': 'Models (${modelWiseLeads.length + modelWiseBk.length})'
      },
      {'id': 'sales', 'label': 'Sales Reps (${salesExWiseBk.length})'},
      {
        'id': 'mtd',
        'label':
            'MTD Conversions (${mtdModelConv.length + mtdSalesExConv.length + mtdSourceConv.length + mtdModeConv.length})'
      },
    ];

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 6,
              offset: const Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Section Filter Bar above transposed matrix
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
              borderRadius: BorderRadius.vertical(top: Radius.circular(9)),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  const Text('FILTER METRICS: ',
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF64748B),
                          letterSpacing: 0.5)),
                  const SizedBox(width: 8),
                  ...filterTabs.map((tab) {
                    final isSelected = _transposedFilter == tab['id'];
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InkWell(
                        onTap: () => setState(
                            () => _transposedFilter = tab['id'] as String),
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? const Color(0xFFDC2626)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                                color: isSelected
                                    ? const Color(0xFFDC2626)
                                    : const Color(0xFFCBD5E1)),
                          ),
                          child: Text(
                            tab['label'] as String,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: isSelected
                                  ? Colors.white
                                  : const Color(0xFF334155),
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),

          // Transposed Matrix Table
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Transposed Header: LOCATION + All Filtered Columns
                Container(
                  height: 48,
                  decoration: const BoxDecoration(
                    color: Color(0xFFF1F5F9),
                    border: Border(
                        bottom:
                            BorderSide(color: Color(0xFFCBD5E1), width: 1.5)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 220,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        alignment: Alignment.centerLeft,
                        child: const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('LOCATION',
                                style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF1E293B))),
                            Text('Showroom Branch',
                                style: TextStyle(
                                    fontSize: 12, color: Color(0xFF64748B))),
                          ],
                        ),
                      ),
                      ...filteredColumns.map((col) {
                        return Container(
                          width: col['width'] as double,
                          decoration: const BoxDecoration(
                            border: Border(
                                left: BorderSide(color: Color(0xFFE2E8F0))),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          alignment: Alignment.center,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                (col['sectionTitle'] ?? '').toString(),
                                style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF64748B),
                                    letterSpacing: 0.3),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                (col['label'] ?? '').toString(),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: col['color'] as Color? ??
                                      const Color(0xFF0F172A),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),

                // Data Rows: 1 Row per Branch + Consolidated
                ...branchIds.map((bId) {
                  final isAll = bId == 'all';
                  final b = branches.firstWhere(
                    (element) => element['id'].toString() == bId,
                    orElse: () =>
                        {'name': 'Consolidated Dealerships', 'code': 'ALL'},
                  );
                  final bName = isAll
                      ? 'CONSOLIDATED (All Dealerships)'
                      : (b['name'] ?? '');
                  final bCode = isAll ? '' : (b['code'] ?? '');

                  return Container(
                    height: 42,
                    decoration: BoxDecoration(
                      color: isAll ? const Color(0xFFFEF3C7) : Colors.white,
                      border: const Border(
                          bottom: BorderSide(color: Color(0xFFF1F5F9))),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 220,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          alignment: Alignment.centerLeft,
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  bName,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isAll
                                        ? FontWeight.w900
                                        : FontWeight.w600,
                                    color: isAll
                                        ? const Color(0xFFB45309)
                                        : const Color(0xFF0F172A),
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (bCode.isNotEmpty)
                                Container(
                                  margin: const EdgeInsets.only(left: 6),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 5, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    bCode,
                                    style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF64748B)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        ...filteredColumns.map((col) {
                          final getter =
                              col['getValue'] as String Function(String);
                          final val = getter(bId);
                          final isBold =
                              isAll || (col['isBold'] as bool? ?? false);
                          final color = isAll
                              ? const Color(0xFFB45309)
                              : (col['color'] as Color? ??
                                  const Color(0xFF334155));

                          return Container(
                            width: col['width'] as double,
                            decoration: const BoxDecoration(
                              border: Border(
                                  left: BorderSide(color: Color(0xFFF1F5F9))),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            alignment: Alignment.center,
                            child: Text(
                              val,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight:
                                    isBold ? FontWeight.w800 : FontWeight.w500,
                                color: color,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  int _findBreakupVal(List list, String label, String bId) {
    final item = list.firstWhere(
        (e) =>
            (e['label'] ?? '').toString().toUpperCase() == label.toUpperCase(),
        orElse: () => null);
    if (item == null) return 0;
    return (item['values']?[bId] ?? 0) as int;
  }

  int _sumSourceBucket(List list, String bucket, String bId) {
    int total = 0;
    for (final raw in list) {
      final lbl = (raw['label'] ?? '').toString().toUpperCase();
      final val = (raw['values']?[bId] ?? 0) as int;
      bool matches = false;
      switch (bucket) {
        case 'WALK IN':
          matches = lbl.contains('WALK') || lbl.contains('SHOWROOM');
          break;
        case 'TELE':
          matches = lbl.contains('TELE') || lbl.contains('CALL');
          break;
        case 'REFERRAL':
          matches = lbl.contains('REFERRAL');
          break;
        case 'ONLINE':
          matches = lbl.contains('ONLINE') ||
              lbl.contains('WEB') ||
              lbl.contains('BIKE') ||
              lbl.contains('CAR') ||
              lbl.contains('GOOGLE') ||
              lbl.contains('META') ||
              lbl.contains('FACEBOOK') ||
              lbl.contains('INSTAGRAM') ||
              lbl.contains('ADS') ||
              lbl.contains('DIGITAL');
          break;
      }
      if (matches) total += val;
    }
    return total;
  }

  Widget _buildSectionHeader(String title, {double width = 1515}) {
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: const BoxDecoration(
        color: Color(0xFFF8FAFC),
        border: Border(
          top: BorderSide(color: Color(0xFFCBD5E1)),
          bottom: BorderSide(color: Color(0xFFE2E8F0)),
        ),
      ),
      child: Text(
        title,
        style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: Color(0xFF1E293B),
            letterSpacing: 0.4),
      ),
    );
  }

  Widget _buildMatrixDataRow(
    String label,
    List branches,
    List<String> branchIds,
    String Function(String) valueGetter, {
    bool isBold = false,
    Color? highlightColor,
    bool isConvFormat = false,
    double metricWidth = 240,
    double colWidth = 175,
    double consolidatedWidth = 185,
  }) {
    return Container(
      height: 28,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
      ),
      child: Row(
        children: [
          Container(
            width: metricWidth,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: isBold ? FontWeight.w800 : FontWeight.w500,
                color: const Color(0xFF334155),
              ),
            ),
          ),
          ...branchIds.map((bId) {
            final val = valueGetter(bId);
            final isAll = bId == 'all';
            final bName = isAll
                ? 'All Dealerships'
                : (branches.firstWhere((b) => b['id'].toString() == bId,
                        orElse: () => {'name': ''})['name'] ??
                    '');

            return Container(
              width: isAll ? consolidatedWidth : colWidth,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: isAll ? const Color(0xFFFFFBEB) : Colors.white,
                border:
                    const Border(left: BorderSide(color: Color(0xFFF1F5F9))),
              ),
              alignment: Alignment.center,
              child: isConvFormat
                  ? _buildConvPillCell(bName, label, val)
                  : Text(
                      val,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: isBold ? 12 : 11,
                        fontWeight:
                            isBold || isAll ? FontWeight.w800 : FontWeight.w600,
                        color: isAll
                            ? (highlightColor ?? const Color(0xFFB45309))
                            : (highlightColor ?? const Color(0xFF1E293B)),
                      ),
                    ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildConvPillCell(String branchName, String rowLabel, String val) {
    // Expected formats: "X LEADS / Y BK / Z% CONV" or "XL / YBK / Z%"
    final parts = val.split('/');
    if (parts.length >= 3) {
      final leadsStr = parts[0].replaceAll(RegExp(r'[^0-9]'), '');
      final bkStr = parts[1].replaceAll(RegExp(r'[^0-9]'), '');
      final convStr = parts[2].replaceAll(RegExp(r'[^0-9]'), '');

      final tooltipMsg = '$branchName • $rowLabel: $val';

      return Tooltip(
        message: tooltipMsg,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildBadge('${leadsStr.padLeft(2, '0')}L', const Color(0xFFEFF6FF),
                const Color(0xFF2563EB)),
            const SizedBox(width: 4),
            _buildBadge('${bkStr.padLeft(2, '0')}BK', const Color(0xFFF0FDF4),
                const Color(0xFF16A34A)),
            const SizedBox(width: 4),
            _buildBadge('${convStr.padLeft(2, '0')}%', const Color(0xFFFEF2F2),
                const Color(0xFFDC2626)),
          ],
        ),
      );
    }

    return Text(val,
        style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)));
  }

  Widget _buildBadge(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  // ==========================================
  // 2. SUMMARY 2 (Executive View & Funnel Grid)
  // ==========================================
  Widget _buildSummary2View() {
    final branches = (_summaryData?['branches'] as List?) ?? [];
    final asOnDate = _summaryData?['asOnDate'] ?? {};
    final totalLeads = asOnDate['totalLeads'] ?? {};
    final totalBk = asOnDate['totalBk'] ?? {};
    final conversion = asOnDate['conversion'] ?? {};

    final sourceBreakup = (_summaryData?['sourceBreakup'] as List?) ?? [];
    final modeBreakup = (_summaryData?['modeBreakup'] as List?) ?? [];
    final modelWiseLeads = (_summaryData?['modelWiseLeads'] as List?) ?? [];
    final modelWiseBk = (_summaryData?['modelWiseBk'] as List?) ?? [];
    final mtdModelConv = (_summaryData?['mtdModelConv'] as List?) ?? [];
    final salesExWiseBk = (_summaryData?['salesExWiseBk'] as List?) ?? [];
    final mtdSalesExConv = (_summaryData?['mtdSalesExConv'] as List?) ?? [];

    final leadsAll = (totalLeads['all'] ?? 0) as int;
    final bkAll = (totalBk['all'] ?? 0) as int;
    final convAll = (conversion['all'] ?? '0.00%').toString();

    // Calculate source breakdowns for today
    final walkIns = _sumSourceBucket(sourceBreakup, 'WALK IN', 'all');
    final calls = _sumSourceBucket(sourceBreakup, 'TELE', 'all');
    final online = _sumSourceBucket(sourceBreakup, 'ONLINE', 'all');
    final referrals = _sumSourceBucket(sourceBreakup, 'REFERRAL', 'all');
    final topSourceEntry = [
      MapEntry('WALK IN', walkIns),
      MapEntry('TELE', calls),
      MapEntry('ONLINE', online),
      MapEntry('REFERRAL', referrals),
    ].reduce((a, b) => a.value >= b.value ? a : b);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Consolidated Dealership Top Card (matching Screenshot 5)
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFFFEF2F2).withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFFCA5A5), width: 1.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'CONSOLIDATED · ALL ${branches.length} DEALERSHIPS (${_selectedPeriod.toUpperCase()})',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFFDC2626),
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        'Click any location card below to drill down, or click here for all locations',
                        style:
                            TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                  InkWell(
                    onTap: () => _openDrilldown(
                      title: 'Booked / Sold Conversion ($convAll)',
                      branchId: _selectedBranch,
                      bookedOnly: true,
                    ),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      child: Text(
                        '$convAll Conv',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFFDC2626),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              // Metrics Row: Total Leads | Walk-ins | Calls | Online | Referrals | Booked / Sold
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 24,
                  runSpacing: 14,
                  alignment: WrapAlignment.spaceAround,
                  children: [
                    _buildLargeKpi(
                        'Total Leads',
                        leadsAll.toString(),
                        const Color(0xFF0F172A),
                        onTap: () => _openDrilldown(
                              title: 'Total Leads',
                              branchId: _selectedBranch,
                            )),
                    _buildLargeKpi(
                        'Walk-ins',
                        walkIns.toString(),
                        const Color(0xFF2563EB),
                        onTap: () => _openDrilldown(
                              title: 'Walk-ins',
                              branchId: _selectedBranch,
                              sourceBucket: 'WALK IN',
                            )),
                    _buildLargeKpi(
                        'Calls',
                        calls.toString(),
                        const Color(0xFF0D9488),
                        onTap: () => _openDrilldown(
                              title: 'Calls (Tele)',
                              branchId: _selectedBranch,
                              sourceBucket: 'TELE',
                            )),
                    _buildLargeKpi(
                        'Online',
                        online.toString(),
                        const Color(0xFFF59E0B),
                        onTap: () => _openDrilldown(
                              title: 'Online Leads',
                              branchId: _selectedBranch,
                              sourceBucket: 'ONLINE',
                            )),
                    _buildLargeKpi(
                        'Referrals',
                        referrals.toString(),
                        const Color(0xFF8B5CF6),
                        onTap: () => _openDrilldown(
                              title: 'Referrals',
                              branchId: _selectedBranch,
                              sourceBucket: 'REFERRAL',
                            )),
                    _buildLargeKpi(
                        'Booked / Sold',
                        bkAll.toString(),
                        const Color(0xFF16A34A),
                        onTap: () => _openDrilldown(
                              title: 'Booked / Sold',
                              branchId: _selectedBranch,
                              bookedOnly: true,
                            )),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 2. 6 Location Cards Row (matching Screenshot 5)
        LayoutBuilder(
          builder: (context, constraints) {
            return Row(
              children: List.generate(branches.length, (i) {
                final b = branches[i];
                final bId = b['id'].toString();
                final isSel = _selectedBranch == bId;
                final leads = totalLeads[bId] ?? 0;
                final conv = conversion[bId] ?? '0.00%';
                final bWalk = _sumSourceBucket(sourceBreakup, 'WALK IN', bId);
                final bCalls = _sumSourceBucket(sourceBreakup, 'TELE', bId);
                final bRef = _sumSourceBucket(sourceBreakup, 'REFERRAL', bId);

                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                        right: i < branches.length - 1 ? 12 : 0),
                    child: InkWell(
                      onTap: () {
                        setState(() => _selectedBranch = isSel ? 'all' : bId);
                        _loadSummary();
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isSel ? const Color(0xFFFEF2F2) : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isSel
                                ? AppColors.primary
                                : const Color(0xFFE2E8F0),
                            width: isSel ? 1.5 : 1,
                          ),
                          boxShadow: [
                            BoxShadow(
                                color: Colors.black.withValues(alpha: 0.02),
                                blurRadius: 4,
                                offset: const Offset(0, 2)),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('LOCATION ${i + 1}',
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF64748B))),
                                InkWell(
                                  onTap: () => _openDrilldown(
                                    title: '${b['name'] ?? ''} · Booked ($conv)',
                                    branchId: bId,
                                    bookedOnly: true,
                                  ),
                                  borderRadius: BorderRadius.circular(4),
                                  child: Text(conv,
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFFDC2626))),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              b['name'] ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A)),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _buildMiniSubKpi('$leads', 'Total',
                                    onTap: () => _openDrilldown(
                                          title: '${b['name'] ?? ''} · Total Leads',
                                          branchId: bId,
                                        )),
                                _buildMiniSubKpi('$bWalk', 'Walk',
                                    onTap: () => _openDrilldown(
                                          title: '${b['name'] ?? ''} · Walk-ins',
                                          branchId: bId,
                                          sourceBucket: 'WALK IN',
                                        )),
                                _buildMiniSubKpi('$bCalls', 'Calls',
                                    onTap: () => _openDrilldown(
                                          title: '${b['name'] ?? ''} · Calls',
                                          branchId: bId,
                                          sourceBucket: 'TELE',
                                        )),
                                _buildMiniSubKpi('$bRef', 'Ref',
                                    onTap: () => _openDrilldown(
                                          title: '${b['name'] ?? ''} · Referrals',
                                          branchId: bId,
                                          sourceBucket: 'REFERRAL',
                                        )),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
            );
          },
        ),
        const SizedBox(height: 20),

        // 3. Middle Dual Charts Row: Leads vs Bookings & Source/Payment Mix
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Left Card: Dealership Leads vs Bookings
            Expanded(
              flex: 5,
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('DEALERSHIP LEADS VS BOOKINGS (TODAY)',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A))),
                        Row(
                          children: [
                            _buildLegendItem('Leads', const Color(0xFF2563EB)),
                            const SizedBox(width: 10),
                            _buildLegendItem('Booked', const Color(0xFF16A34A)),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    ...branches.map((b) {
                      final bId = b['id'].toString();
                      final index = branches.indexOf(b) + 1;
                      final l = (totalLeads[bId] ?? 0) as int;
                      final bk = (totalBk[bId] ?? 0) as int;
                      final c = conversion[bId] ?? '0.00%';
                      const maxVal = 12.0;

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('${b['name'] ?? ''}',
                                    style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF1E293B))),
                                InkWell(
                                  onTap: () => _openDrilldown(
                                    title: '${b['name'] ?? ''} · Leads & Bookings',
                                    branchId: bId,
                                  ),
                                  borderRadius: BorderRadius.circular(4),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 4, vertical: 2),
                                    child: Text('${l}L / ${bk}BK ($c)',
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFFDC2626))),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Stack(
                              children: [
                                Container(
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                                // Leads bar
                                FractionallySizedBox(
                                  widthFactor: (l / maxVal).clamp(0.05, 1.0),
                                  child: Container(
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF2563EB),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                ),
                                // Bookings bar
                                FractionallySizedBox(
                                  widthFactor: (bk / maxVal).clamp(0.02, 1.0),
                                  child: Container(
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF16A34A),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 20),

            // Right Card: Source & Payment Mix
            Expanded(
              flex: 5,
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('SOURCE & PAYMENT MIX (TODAY)',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A))),
                        Text('All Locations',
                            style: TextStyle(
                                fontSize: 12.5, color: Color(0xFF64748B))),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Enquiry Sources Bar
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Enquiry Sources',
                            style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF475569))),
                        Text('$leadsAll total leads',
                            style: const TextStyle(
                                fontSize: 12, color: Color(0xFF64748B))),
                      ],
                    ),
                    const SizedBox(height: 6),
                    _buildSegmentedBar([
                      {'val': walkIns, 'color': const Color(0xFF2563EB)},
                      {'val': calls, 'color': const Color(0xFF0D9488)},
                      {'val': online, 'color': const Color(0xFFF59E0B)},
                      {'val': referrals, 'color': const Color(0xFF8B5CF6)},
                    ], leadsAll),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      children: [
                        _buildLegendItem(
                            'WALK IN $walkIns (${leadsAll > 0 ? ((walkIns / leadsAll) * 100).round() : 0}%)',
                            const Color(0xFF2563EB),
                            onTap: () => _openDrilldown(
                                  title: 'Walk-in Leads',
                                  branchId: _selectedBranch,
                                  sourceBucket: 'WALK IN',
                                )),
                        _buildLegendItem(
                            'TELE $calls (${leadsAll > 0 ? ((calls / leadsAll) * 100).round() : 0}%)',
                            const Color(0xFF0D9488),
                            onTap: () => _openDrilldown(
                                  title: 'Tele / Call Leads',
                                  branchId: _selectedBranch,
                                  sourceBucket: 'TELE',
                                )),
                        _buildLegendItem(
                            'ONLINE $online (${leadsAll > 0 ? ((online / leadsAll) * 100).round() : 0}%)',
                            const Color(0xFFF59E0B),
                            onTap: () => _openDrilldown(
                                  title: 'Online Leads',
                                  branchId: _selectedBranch,
                                  sourceBucket: 'ONLINE',
                                )),
                        _buildLegendItem(
                            'REFERRAL $referrals (${leadsAll > 0 ? ((referrals / leadsAll) * 100).round() : 0}%)',
                            const Color(0xFF8B5CF6),
                            onTap: () => _openDrilldown(
                                  title: 'Referral Leads',
                                  branchId: _selectedBranch,
                                  sourceBucket: 'REFERRAL',
                                )),
                      ],
                    ),

                    const SizedBox(height: 18),

                    // Payment Modes Bar
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Payment Modes',
                            style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF475569))),
                        Text('$leadsAll total leads',
                            style: const TextStyle(
                                fontSize: 12, color: Color(0xFF64748B))),
                      ],
                    ),
                    const SizedBox(height: 6),
                    _buildSegmentedBar([
                      {
                        'val': _findBreakupVal(modeBreakup, 'CASH', 'all'),
                        'color': const Color(0xFF16A34A)
                      },
                      {
                        'val': _findBreakupVal(modeBreakup, 'FINANCE', 'all'),
                        'color': const Color(0xFF2563EB)
                      },
                      {
                        'val': _findBreakupVal(modeBreakup, 'EXCHANGE', 'all'),
                        'color': const Color(0xFFEA580C)
                      },
                    ], leadsAll),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      children: [
                        _buildLegendItem(
                            'CASH ${_findBreakupVal(modeBreakup, "CASH", "all")} (${leadsAll > 0 ? ((_findBreakupVal(modeBreakup, "CASH", "all") / leadsAll) * 100).round() : 0}%)',
                            const Color(0xFF16A34A),
                            onTap: () => _openDrilldown(
                                  title: 'Cash Enquiries',
                                  branchId: _selectedBranch,
                                  purchaseMode: 'Cash',
                                )),
                        _buildLegendItem(
                            'FINANCE ${_findBreakupVal(modeBreakup, "FINANCE", "all")} (${leadsAll > 0 ? ((_findBreakupVal(modeBreakup, "FINANCE", "all") / leadsAll) * 100).round() : 0}%)',
                            const Color(0xFF2563EB),
                            onTap: () => _openDrilldown(
                                  title: 'Finance Enquiries',
                                  branchId: _selectedBranch,
                                  purchaseMode: 'Finance',
                                )),
                        _buildLegendItem(
                            'EXCHANGE ${_findBreakupVal(modeBreakup, "EXCHANGE", "all")} (${leadsAll > 0 ? ((_findBreakupVal(modeBreakup, "EXCHANGE", "all") / leadsAll) * 100).round() : 0}%)',
                            const Color(0xFFEA580C),
                            onTap: () => _openDrilldown(
                                  title: 'Exchange Enquiries',
                                  branchId: _selectedBranch,
                                  exchangeOnly: true,
                                )),
                      ],
                    ),

                    const SizedBox(height: 22),

                    // 3 KPI Highlights at bottom of Card
                    Row(
                      children: [
                        Expanded(
                          child: _buildMixHighlightCard(
                            'TOP SOURCE',
                            '${topSourceEntry.key} (${leadsAll > 0 ? ((topSourceEntry.value / leadsAll) * 100).round() : 0}%)',
                            const Color(0xFFEFF6FF),
                            const Color(0xFF1D4ED8),
                            onTap: () => _openDrilldown(
                              title: 'Top Source: ${topSourceEntry.key}',
                              branchId: _selectedBranch,
                              sourceBucket: topSourceEntry.key,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildMixHighlightCard(
                            'FINANCE PENETRATION',
                            '${leadsAll > 0 ? ((_findBreakupVal(modeBreakup, "FINANCE", "all") / leadsAll) * 100).round() : 0}% (${_findBreakupVal(modeBreakup, "FINANCE", "all")})',
                            const Color(0xFFEFF6FF),
                            const Color(0xFF1D4ED8),
                            onTap: () => _openDrilldown(
                              title: 'Finance Enquiries',
                              branchId: _selectedBranch,
                              purchaseMode: 'Finance',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildMixHighlightCard(
                            'EXCHANGE RATE',
                            '${leadsAll > 0 ? ((_findBreakupVal(modeBreakup, "EXCHANGE", "all") / leadsAll) * 100).round() : 0}% (${_findBreakupVal(modeBreakup, "EXCHANGE", "all")})',
                            const Color(0xFFFFF7ED),
                            const Color(0xFFC2410C),
                            onTap: () => _openDrilldown(
                              title: 'Exchange Enquiries',
                              branchId: _selectedBranch,
                              exchangeOnly: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // 4. Bottom Dual Tables Row: Model Performance & Sales Exec Performance (Image 6)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Left Table: Model-Wise Performance
            Expanded(
              flex: 5,
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('MODEL-WISE PERFORMANCE',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A))),
                        Text('TODAY & MTD',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF94A3B8))),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Table(
                      columnWidths: const {
                        0: FlexColumnWidth(3),
                        1: FlexColumnWidth(1.5),
                        2: FlexColumnWidth(1.5),
                        3: FlexColumnWidth(2.2),
                      },
                      children: [
                        const TableRow(
                          decoration: BoxDecoration(
                              border: Border(
                                  bottom:
                                      BorderSide(color: Color(0xFFE2E8F0)))),
                          children: [
                            Padding(
                                padding: EdgeInsets.only(bottom: 8),
                                child: Text('MODEL',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF64748B)))),
                            Padding(
                                padding: EdgeInsets.only(bottom: 8),
                                child: Center(
                                    child: Text('TODAY LEADS',
                                        style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF64748B))))),
                            Padding(
                                padding: EdgeInsets.only(bottom: 8),
                                child: Center(
                                    child: Text('TODAY BK',
                                        style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF64748B))))),
                            Padding(
                                padding: EdgeInsets.only(bottom: 8),
                                child: Center(
                                    child: Text('MTD (L / BK / CONV)',
                                        style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF64748B))))),
                          ],
                        ),
                        ...modelWiseLeads.map((m) {
                          final label = m['label'] ?? '';
                          final tLeads = (m['values']?['all'] ?? 0) as int;
                          final bkItem = modelWiseBk.firstWhere(
                              (e) => e['label'] == label,
                              orElse: () => null);
                          final tBk = (bkItem?['values']?['all'] ?? 0) as int;

                          final mtdItem = mtdModelConv.firstWhere(
                              (e) => e['label'] == label,
                              orElse: () => null);
                          final mtdVal =
                              (mtdItem?['values']?['all'] ?? '-').toString();

                          return TableRow(
                            decoration: const BoxDecoration(
                                border: Border(
                                    bottom:
                                        BorderSide(color: Color(0xFFF1F5F9)))),
                            children: [
                              Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  child: Text(label,
                                      style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF1E293B)))),
                              Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  child: Center(
                                      child: InkWell(
                                    onTap: () => _openDrilldown(
                                      title: '$label · Leads',
                                      branchId: _selectedBranch,
                                      modelName: label,
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      child: Text('$tLeads',
                                          style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF2563EB))),
                                    ),
                                  ))),
                              Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  child: Center(
                                      child: InkWell(
                                    onTap: () => _openDrilldown(
                                      title: '$label · Booked',
                                      branchId: _selectedBranch,
                                      modelName: label,
                                      bookedOnly: true,
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      child: Text('$tBk',
                                          style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF16A34A))),
                                    ),
                                  ))),
                              Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  child: Center(
                                      child: InkWell(
                                    onTap: () => _openDrilldown(
                                      title: '$label · MTD',
                                      branchId: _selectedBranch,
                                      modelName: label,
                                      forceMtd: true,
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                    child: _buildMtdShortText(mtdVal),
                                  ))),
                            ],
                          );
                        }),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 20),

            // Right Table: Sales Executive Performance
            Expanded(
              flex: 5,
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('SALES EXECUTIVE PERFORMANCE',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A))),
                        Text('TODAY BK & MTD Conv',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF94A3B8))),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Table(
                      columnWidths: const {
                        0: FlexColumnWidth(2.5),
                        1: FlexColumnWidth(1.2),
                        2: FlexColumnWidth(1.4),
                        3: FlexColumnWidth(1.2),
                        4: FlexColumnWidth(1.2),
                      },
                      children: [
                        const TableRow(
                          decoration: BoxDecoration(
                              border: Border(
                                  bottom:
                                      BorderSide(color: Color(0xFFE2E8F0)))),
                          children: [
                            Padding(
                                padding: EdgeInsets.only(bottom: 8),
                                child: Text('SALES REP',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF64748B)))),
                            Padding(
                                padding: EdgeInsets.only(bottom: 8),
                                child: Center(
                                    child: Text('TODAY BK',
                                        style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF64748B))))),
                            Padding(
                                padding: EdgeInsets.only(bottom: 8),
                                child: Center(
                                    child: Text('MTD LEADS',
                                        style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF64748B))))),
                            Padding(
                                padding: EdgeInsets.only(bottom: 8),
                                child: Center(
                                    child: Text('MTD BK',
                                        style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF64748B))))),
                            Padding(
                                padding: EdgeInsets.only(bottom: 8),
                                child: Center(
                                    child: Text('CONV %',
                                        style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF64748B))))),
                          ],
                        ),
                        ...salesExWiseBk.map((rep) {
                          final label = rep['label'] ?? '';
                          final todayBk = (rep['values']?['all'] ?? 0) as int;

                          final mtdItem = mtdSalesExConv.firstWhere(
                              (e) => e['label'] == label,
                              orElse: () => null);
                          final mtdRaw =
                              (mtdItem?['values']?['all'] ?? '').toString();
                          final parts = mtdRaw.split('/');
                          final mtdL = parts.isNotEmpty
                              ? parts[0].replaceAll(RegExp(r'[^0-9]'), '')
                              : '0';
                          final mtdB = parts.length > 1
                              ? parts[1].replaceAll(RegExp(r'[^0-9]'), '')
                              : '0';
                          final mtdC = parts.length > 2
                              ? parts[2].replaceAll(RegExp(r'[^0-9]'), '')
                              : '0';

                          return TableRow(
                            decoration: const BoxDecoration(
                                border: Border(
                                    bottom:
                                        BorderSide(color: Color(0xFFF1F5F9)))),
                            children: [
                              Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  child: Text(label,
                                      style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF1E293B)))),
                              Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  child: Center(
                                      child: InkWell(
                                    onTap: () => _openDrilldown(
                                      title: '$label · Booked',
                                      branchId: _selectedBranch,
                                      salesExecName: label,
                                      bookedOnly: true,
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      child: Text('$todayBk',
                                          style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.bold,
                                              color: Color(0xFF16A34A))),
                                    ),
                                  ))),
                              Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  child: Center(
                                      child: InkWell(
                                    onTap: () => _openDrilldown(
                                      title: '$label · MTD Leads',
                                      branchId: _selectedBranch,
                                      salesExecName: label,
                                      forceMtd: true,
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      child: Text(mtdL,
                                          style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF2563EB))),
                                    ),
                                  ))),
                              Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  child: Center(
                                      child: InkWell(
                                    onTap: () => _openDrilldown(
                                      title: '$label · MTD Booked',
                                      branchId: _selectedBranch,
                                      salesExecName: label,
                                      bookedOnly: true,
                                      forceMtd: true,
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      child: Text(mtdB,
                                          style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF16A34A))),
                                    ),
                                  ))),
                              Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  child: Center(
                                      child: InkWell(
                                    onTap: () => _openDrilldown(
                                      title: '$label · MTD Booked ($mtdC%)',
                                      branchId: _selectedBranch,
                                      salesExecName: label,
                                      bookedOnly: true,
                                      forceMtd: true,
                                    ),
                                    borderRadius: BorderRadius.circular(4),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      child: Text('$mtdC%',
                                          style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFFDC2626))),
                                    ),
                                  ))),
                            ],
                          );
                        }),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMtdShortText(String raw) {
    final parts = raw.split('/');
    if (parts.length >= 3) {
      final l = parts[0].replaceAll(RegExp(r'[^0-9]'), '');
      final b = parts[1].replaceAll(RegExp(r'[^0-9]'), '');
      final c = parts[2].replaceAll(RegExp(r'[^0-9]'), '');
      return Text(
        '$l / $b  $c%',
        style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFFDC2626)),
      );
    }
    return Text(raw,
        style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)));
  }

  Widget _buildSegmentedBar(List<Map<String, dynamic>> segments, int total) {
    final safeTotal = total > 0 ? total : 1;
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Container(
        height: 10,
        color: const Color(0xFFF1F5F9),
        child: Row(
          children: segments.map((seg) {
            final val = (seg['val'] as int?) ?? 0;
            final flex = (val / safeTotal * 1000).round();
            if (flex <= 0) return const SizedBox.shrink();
            return Expanded(
              flex: flex,
              child: Container(color: seg['color'] as Color),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildMixHighlightCard(
      String title, String val, Color bg, Color fg,
      {VoidCallback? onTap}) {
    final card = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: fg.withValues(alpha: 0.8))),
          const SizedBox(height: 2),
          Text(val,
              style: TextStyle(
                  fontSize: 12.5, fontWeight: FontWeight.w900, color: fg)),
        ],
      ),
    );
    if (onTap == null) return card;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: card,
    );
  }

  Widget _buildLargeKpi(String label, String value, Color color,
      {VoidCallback? onTap}) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Column(
        children: [
          Text(value,
              style: TextStyle(
                  fontSize: 26, fontWeight: FontWeight.w900, color: color)),
          const SizedBox(height: 2),
          Text(label,
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF64748B))),
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: content,
    );
  }

  Widget _buildMiniSubKpi(String val, String label, {VoidCallback? onTap}) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Column(
        children: [
          Text(val,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0F172A))),
          Text(label,
              style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF94A3B8))),
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: content,
    );
  }

  Widget _buildLegendItem(String label, Color color, {VoidCallback? onTap}) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 4),
          Text(label,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF475569))),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: row,
    );
  }

  bool _matchesSourceBucket(Map<String, dynamic> e, String bucket) {
    final srcName =
        (e['leadSource']?['name'] ?? e['enquiryType'] ?? '').toString().toUpperCase();
    switch (bucket.toUpperCase()) {
      case 'WALK IN':
      case 'WALK-IN':
        return srcName.contains('WALK') || srcName.contains('SHOWROOM');
      case 'TELE':
      case 'CALL':
      case 'CALLS':
        return srcName.contains('TELE') || srcName.contains('CALL');
      case 'REFERRAL':
        return srcName.contains('REFERRAL');
      case 'ONLINE':
        return srcName.contains('ONLINE') ||
            srcName.contains('WEB') ||
            srcName.contains('BIKE') ||
            srcName.contains('CAR') ||
            srcName.contains('GOOGLE') ||
            srcName.contains('META') ||
            srcName.contains('FACEBOOK') ||
            srcName.contains('INSTAGRAM') ||
            srcName.contains('ADS') ||
            srcName.contains('DIGITAL');
      default:
        return srcName.contains(bucket.toUpperCase());
    }
  }

  Future<void> _openDrilldown({
    required String title,
    String branchId = 'all',
    String? sourceBucket,
    String? purchaseMode,
    bool bookedOnly = false,
    bool exchangeOnly = false,
    String? modelName,
    String? salesExecName,
    bool forceMtd = false,
  }) async {
    final period = forceMtd ? 'mtd' : _selectedPeriod;
    final refDate = _selectedDate;
    late final DateTime startDt;
    late final DateTime endDt;

    if (period == 'custom' && !forceMtd) {
      startDt = _fromDate;
      endDt = _toDate;
    } else if (period == 'week') {
      startDt = refDate.subtract(const Duration(days: 7));
      endDt = refDate;
    } else if (period == 'mtd') {
      startDt = DateTime(refDate.year, refDate.month, 1);
      endDt = refDate;
    } else if (period == 'ytd') {
      startDt = DateTime(refDate.year, 1, 1);
      endDt = refDate;
    } else {
      startDt = refDate;
      endDt = refDate;
    }

    final fromIso = '${DateFormat('yyyy-MM-dd').format(startDt)}T00:00:00.000Z';
    final toIso = '${DateFormat('yyyy-MM-dd').format(endDt)}T23:59:59.999Z';

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return FutureBuilder<List<Map<String, dynamic>>>(
          future: () async {
            final dio = ref.read(dioProvider);
            final params = <String, dynamic>{
              'from': fromIso,
              'to': toIso,
              if (branchId != 'all' && branchId.isNotEmpty) 'branchId': branchId,
            };
            final res = await dio.get('/enquiries', queryParameters: params);
            final rawList = (res.data is List ? res.data as List : <dynamic>[])
                .map((x) => Map<String, dynamic>.from(x as Map))
                .toList();

            return rawList.where((e) {
              if (bookedOnly) {
                final st = (e['status'] ?? '').toString().toUpperCase();
                if (st != 'BOOKED' && st != 'INVOICED') return false;
              }
              if (sourceBucket != null && sourceBucket.isNotEmpty) {
                if (!_matchesSourceBucket(e, sourceBucket)) return false;
              }
              if (purchaseMode != null && purchaseMode.isNotEmpty) {
                final pm = (e['purchaseMode'] ?? '').toString().toLowerCase();
                if (pm != purchaseMode.toLowerCase()) return false;
              }
              if (exchangeOnly) {
                final ex = (e['exchange'] ?? 'No').toString().toLowerCase();
                if (!ex.startsWith('yes')) return false;
              }
              if (modelName != null && modelName.isNotEmpty) {
                final quotes = (e['quotations'] as List?) ?? [];
                final vName = quotes.isNotEmpty
                    ? (quotes.first['vehicle']?['name'] ?? '').toString()
                    : '';
                if (!vName.toLowerCase().contains(modelName.toLowerCase())) {
                  return false;
                }
              }
              if (salesExecName != null && salesExecName.isNotEmpty) {
                final repName = (e['assignedTo']?['name'] ??
                        e['createdBy']?['name'] ??
                        '')
                    .toString();
                if (repName.toLowerCase() != salesExecName.toLowerCase()) {
                  return false;
                }
              }
              return true;
            }).toList();
          }(),
          builder: (ctx, snap) {
            final items = snap.data ?? [];
            return Dialog(
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              child: ConstrainedBox(
                constraints:
                    const BoxConstraints(maxWidth: 920, maxHeight: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 16),
                      decoration: const BoxDecoration(
                        border: Border(
                            bottom: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$title (${period.toUpperCase()})',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  snap.connectionState ==
                                          ConnectionState.waiting
                                      ? 'Loading matching enquiries...'
                                      : '${items.length} ${items.length == 1 ? 'record' : 'records'} found',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: snap.connectionState == ConnectionState.waiting
                          ? const Center(child: CircularProgressIndicator())
                          : snap.hasError
                              ? Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Text(
                                      'Could not load details: ${snap.error}',
                                      style: const TextStyle(
                                          color: Color(0xFFDC2626)),
                                    ),
                                  ),
                                )
                              : items.isEmpty
                                  ? const Center(
                                      child: Text(
                                        'No enquiries match this metric for the selected period.',
                                        style: TextStyle(
                                            fontSize: 13.5,
                                            color: Color(0xFF64748B)),
                                      ),
                                    )
                                  : ListView.separated(
                                      padding: const EdgeInsets.all(16),
                                      itemCount: items.length,
                                      separatorBuilder: (_, __) =>
                                          const SizedBox(height: 8),
                                      itemBuilder: (_, idx) {
                                        final e = items[idx];
                                        final cust =
                                            (e['customer'] as Map?) ?? {};
                                        final quotes =
                                            (e['quotations'] as List?) ?? [];
                                        final q = quotes.isNotEmpty
                                            ? quotes.first as Map
                                            : null;
                                        final vName =
                                            q?['vehicle']?['name']?.toString() ??
                                                '-';
                                        final colour =
                                            q?['colourName']?.toString() ?? '';
                                        final qNo =
                                            q?['quoteNumber']?.toString() ??
                                                '';
                                        final total = q?['grandTotal'];
                                        final status =
                                            (e['status'] ?? 'ACTIVE')
                                                .toString()
                                                .toUpperCase();
                                        final branchName =
                                            e['branch']?['name']?.toString() ??
                                                '-';
                                        final repName = (e['assignedTo']
                                                    ?['name'] ??
                                                e['createdBy']?['name'] ??
                                                '-')
                                            .toString();
                                        final sourceLabel = (e['leadSource']
                                                    ?['name'] ??
                                                e['enquiryType'] ??
                                                '-')
                                            .toString();
                                        final modeLabel =
                                            (e['purchaseMode'] ?? 'Cash')
                                                .toString();
                                        final dt = DateTime.tryParse(
                                            e['createdAt']?.toString() ?? '');
                                        final dtStr = dt != null
                                            ? DateFormat('dd MMM, hh:mm a')
                                                .format(dt.toLocal())
                                            : '';

                                        return InkWell(
                                          onTap: () {
                                            Navigator.pop(ctx);
                                            context.push('/enquiries/customize',
                                                extra: {'enquiry': e});
                                          },
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          child: Container(
                                            padding: const EdgeInsets.all(12),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF8FAFC),
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              border: Border.all(
                                                  color:
                                                      const Color(0xFFE2E8F0)),
                                            ),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  flex: 3,
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        cust['name']
                                                                ?.toString() ??
                                                            'Customer',
                                                        style: const TextStyle(
                                                          fontSize: 13.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color:
                                                              Color(0xFF0F172A),
                                                        ),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        '${cust['mobile'] ?? '-'} • $branchName • $repName',
                                                        style: const TextStyle(
                                                          fontSize: 12,
                                                          color:
                                                              Color(0xFF64748B),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                Expanded(
                                                  flex: 3,
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        colour.isNotEmpty
                                                            ? '$vName ($colour)'
                                                            : vName,
                                                        style: const TextStyle(
                                                          fontSize: 13,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color:
                                                              Color(0xFF1E293B),
                                                        ),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        '$sourceLabel · $modeLabel${qNo.isNotEmpty ? ' · #$qNo' : ''}',
                                                        style: const TextStyle(
                                                          fontSize: 11.5,
                                                          color:
                                                              Color(0xFF64748B),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.end,
                                                  children: [
                                                    if (total != null)
                                                      Text(
                                                        CurrencyFormatter
                                                            .format(total),
                                                        style: const TextStyle(
                                                          fontSize: 13.5,
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          color:
                                                              Color(0xFFDC2626),
                                                        ),
                                                      ),
                                                    const SizedBox(height: 3),
                                                    Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Container(
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                                  horizontal: 7,
                                                                  vertical: 2),
                                                          decoration:
                                                              BoxDecoration(
                                                            color: status ==
                                                                        'BOOKED' ||
                                                                    status ==
                                                                        'INVOICED'
                                                                ? const Color(
                                                                    0xFFDCFCE7)
                                                                : const Color(
                                                                    0xFFEFF6FF),
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        6),
                                                          ),
                                                          child: Text(
                                                            status,
                                                            style: TextStyle(
                                                              fontSize: 10.5,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                              color: status ==
                                                                          'BOOKED' ||
                                                                      status ==
                                                                          'INVOICED'
                                                                  ? const Color(
                                                                      0xFF15803D)
                                                                  : const Color(
                                                                      0xFF1D4ED8),
                                                            ),
                                                          ),
                                                        ),
                                                        if (dtStr
                                                            .isNotEmpty) ...[
                                                          const SizedBox(
                                                              width: 6),
                                                          Text(
                                                            dtStr,
                                                            style:
                                                                const TextStyle(
                                                              fontSize: 11,
                                                              color: Color(
                                                                  0xFF94A3B8),
                                                            ),
                                                          ),
                                                        ],
                                                      ],
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(width: 8),
                                                const Icon(
                                                  Icons.chevron_right,
                                                  size: 18,
                                                  color: Color(0xFF94A3B8),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

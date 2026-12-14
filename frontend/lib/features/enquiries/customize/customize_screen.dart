import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../core/constants/api_constants.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/cache/catalog_cache.dart';
import '../../../core/networking/api_client.dart';
import '../../../core/utils/colour_simplifier.dart';
import '../../../core/providers/branch_provider.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../auth/auth_notifier.dart';

class CustomizeScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic> vehicle;
  final String? initialRepId;
  final Map<String, dynamic>? initialEnquiry;
  final Map<String, dynamic>? wizardDraft;

  const CustomizeScreen({
    super.key,
    this.vehicle = const {},
    this.initialRepId,
    this.initialEnquiry,
    this.wizardDraft,
  });

  @override
  ConsumerState<CustomizeScreen> createState() => _CustomizeScreenState();
}

class _CustomizeScreenState extends ConsumerState<CustomizeScreen> {
  bool get _isEditMode =>
      widget.initialEnquiry != null && widget.initialEnquiry!['id'] != null;
  // Form Controllers
  final _nameController = TextEditingController();
  final _mobileController = TextEditingController();
  final _emailController = TextEditingController();
  final _remarksController = TextEditingController();

  // Exchange Controllers
  final _exchangeMakeModelController = TextEditingController();
  final _exchangeYearController = TextEditingController();
  final _exchangeKmsController = TextEditingController();
  final _exchangeExpectedController = TextEditingController();
  final _exchangeOfferedController = TextEditingController();
  String _exchangeOwners = '1st Owner';

  // RTO State
  String _rtoType = 'Individual'; // Individual | Company | BH Passing
  final _rtoAmountController = TextEditingController();
  Timer? _rtoDebounceTimer;
  final Map<String, TextEditingController> _accPriceControllers = {};
  Timer? _accDebounceTimer;

  num _resolveAccessoryPriceForVehicle(
      Map<String, dynamic>? vehicle, Map<String, dynamic> acc) {
    final name = (acc['name'] ?? '').toString().toLowerCase();
    if (vehicle != null) {
      dynamic vVal;
      if (name.contains('ceramic')) {
        vVal = vehicle['accCeramic'];
      } else if (name.contains('warranty') || name.contains('extended')) {
        vVal = vehicle['accExtendedWarranty'];
      } else if (name.contains('rsa') ||
          name.contains('road side') ||
          name.contains('roadside')) {
        vVal = vehicle['accRsa'];
      } else if (name.contains('helmet')) {
        vVal = vehicle['accHelmets'];
      } else if (name.contains('standard')) {
        vVal = vehicle['accStandard'];
      } else if (name.contains('optional')) {
        vVal = vehicle['accOptional'];
      }
      final parsedV = num.tryParse(vVal?.toString() ?? '');
      if (parsedV != null) return parsedV;
    }
    return num.tryParse(acc['defaultPrice']?.toString() ?? '') ?? 0;
  }

  void _syncAccessoryControllersForVehicle(
      Map<String, dynamic>? vehicle, List<dynamic> accList) {
    for (final rawAcc in accList) {
      if (rawAcc is! Map) continue;
      final acc = Map<String, dynamic>.from(rawAcc);
      final id = acc['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final resolved = _resolveAccessoryPriceForVehicle(vehicle, acc);
      final ctrl =
          _accPriceControllers.putIfAbsent(id, () => TextEditingController());
      ctrl.text = resolved.round().toString();
    }
    final hypo = num.tryParse(vehicle?['accHypothecation']?.toString() ?? '');
    if (hypo != null && hypo > 0) {
      _hypothecationController.text = hypo.round().toString();
    }

    String fmtNum(dynamic val) {
      final n = num.tryParse(val?.toString() ?? '');
      return (n != null && n > 0) ? n.round().toString() : '';
    }

    _downPaymentController.text = fmtNum(vehicle?['financeDownpayment']);
    _emi24Controller.text = fmtNum(vehicle?['financeEmi24']);
    _emi36Controller.text = fmtNum(vehicle?['financeEmi36']);
    _emi48Controller.text = fmtNum(vehicle?['financeEmi48']);
  }

  List<Map<String, dynamic>> _buildAccPayload() {
    return _selectedAccessoryIds.map((id) {
      final raw = _accPriceControllers[id]?.text.trim() ?? '';
      final amt = double.tryParse(raw);
      return {
        'accessoryId': id,
        if (amt != null) 'amount': amt,
      };
    }).toList();
  }

  void _prefillRtoForVehicle(Map<String, dynamic>? vehicle, String rtoType) {
    if (vehicle == null) {
      _rtoAmountController.clear();
      return;
    }
    dynamic raw;
    if (rtoType == 'Company') {
      raw = vehicle['rtoCompany'];
    } else if (rtoType == 'BH Passing') {
      raw = vehicle['rtoBhPassing'];
    } else {
      raw = vehicle['rtoIndividual'];
    }
    final parsed = num.tryParse(raw?.toString() ?? '');
    if (parsed != null && parsed > 0) {
      _rtoAmountController.text = parsed.round().toString();
    } else {
      _rtoAmountController.clear();
    }
  }

  // Master Data Lists
  List<dynamic> _vehicles = [];
  List<dynamic> _branches = [];
  List<dynamic> _accessories = [];

  bool _isCoreAccessoryName(String name) {
    final n = name.toLowerCase();
    return n.contains('standard accessories') ||
        n.contains('optional accessories') ||
        n.contains('ceramic') ||
        n.contains('warranty') ||
        n.contains('extended') ||
        n.contains('rsa') ||
        n.contains('road side') ||
        n.contains('roadside') ||
        n == 'helmet' ||
        n == 'helmets';
  }

  List<dynamic> get _visibleAccessories {
    final selVid = _selectedVehicleId ?? _selectedVehicle?['id']?.toString() ?? '';
    if (selVid.isEmpty) return _accessories.take(30).toList();
    final standardFirst = <dynamic>[];
    final coreAddOns = <dynamic>[];
    final specific = <dynamic>[];
    for (final raw in _accessories) {
      final acc = raw is Map ? raw : <String, dynamic>{};
      final id = acc['id']?.toString() ?? '';
      final nameLow = (acc['name']?.toString() ?? '').toLowerCase();
      final isStd = acc['isStandard'] == true || nameLow.contains('standard accessories');
      final isCore = _isCoreAccessoryName(nameLow);
      final vLinks = (acc['vehicles'] as List?) ?? const [];
      final isMapped = vLinks.any((v) => (v is Map ? v['vehicleId'] : null)?.toString() == selVid);
      if (isStd) {
        standardFirst.add(raw);
      } else if (isCore) {
        coreAddOns.add(raw);
      } else if (isMapped || _selectedAccessoryIds.contains(id)) {
        specific.add(raw);
      }
    }
    return [...standardFirst, ...coreAddOns, ...specific].take(30).toList();
  }
  List<dynamic> _financiers = [];
  List<dynamic> _leadSources = [];
  List<dynamic> _salesReps = [];
  Map<String, dynamic>? _settings;
  Timer? _sessionDebounceTimer;

  void _debouncedSyncSession() {
    setState(() {});
    _sessionDebounceTimer?.cancel();
    _sessionDebounceTimer = Timer(const Duration(milliseconds: 600), () {
      _syncLiveFloorSession();
    });
  }

  Future<void> _syncLiveFloorSession() async {
    if (_selectedRepId == null || _selectedVehicle == null) return;
    final name = _nameController.text.trim();
    final mobile = _mobileController.text.trim();
    final vehicle = _selectedVehicle?['name'] ?? 'Honda Model';
    final colour = _selectedColour;
    final grandTotal = _liveCalculation?['grandTotal'];

    final repObj = _salesReps.firstWhere(
      (r) => r['id']?.toString() == _selectedRepId,
      orElse: () => null,
    );
    final repName = repObj?['name']?.toString() ?? 'Sales Rep';

    final payload = {
      'salesExecId': _selectedRepId,
      'salesExecName': repName,
      'customerName': name.isNotEmpty ? name : 'Walk-in Guest',
      'customerMobile': mobile,
      'vehicleName': vehicle,
      'colourName': colour,
      'grandTotal': grandTotal,
      'branchId': _selectedBranchId ?? '',
      'status': 'IN_PROGRESS',
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };

    // 1. Sync instantly to browser storage for 0ms cross-tab visibility
    try {
      final storage = ref.read(secureStorageProvider);
      await storage.write(
        key: 'yash_live_session_$_selectedRepId',
        value: jsonEncode(payload),
      );
    } catch (_) {}

    // 2. Broadcast to backend server
    try {
      final dio = ref.read(dioProvider);
      await dio.post('/analytics/floor/session', data: payload);
    } catch (_) {}
  }

  Future<void> _endLiveFloorSession() async {
    if (_selectedRepId == null) return;
    try {
      final storage = ref.read(secureStorageProvider);
      await storage.delete(key: 'yash_live_session_$_selectedRepId');
    } catch (_) {}
    try {
      final dio = ref.read(dioProvider);
      await dio.delete('/analytics/floor/session/$_selectedRepId');
    } catch (_) {}
  }

  // Selected State
  String? _selectedVehicleId;
  Map<String, dynamic>? _selectedVehicle;
  String? _selectedColour;
  String? _selectedBranchId;
  String _selectedType = 'Walk-in';
  String? _selectedSourceId;
  String? _selectedAreaId;
  String? _selectedRepId;
  String _purchaseMode = 'Cash';
  String? _selectedFinancierId;
  String _buyingWhen = 'Immediate';
  String _exchange = 'no'; // 'no', 'yes', 'yes_print'

  final _downPaymentController = TextEditingController();
  final _emi24Controller = TextEditingController();
  final _emi36Controller = TextEditingController();
  final _emi48Controller = TextEditingController();
  final _hypothecationController = TextEditingController();
  String? _emiDefaultsVehicleId;

  void _populateEmiDefaults(double total, {bool force = false}) {
    if (total <= 0) return;
    if (!force &&
        _emiDefaultsVehicleId == _selectedVehicleId &&
        _downPaymentController.text.trim().isNotEmpty) {
      return;
    }
    _emiDefaultsVehicleId = _selectedVehicleId;
    _downPaymentController.text = (total * 0.20).round().toString();
    _emi24Controller.text = ((total * 0.80 * 1.12) / 24).round().toString();
    _emi36Controller.text = ((total * 0.80 * 1.18) / 36).round().toString();
    _emi48Controller.text = ((total * 0.80 * 1.24) / 48).round().toString();
    if (_hypothecationController.text.trim().isEmpty) {
      _hypothecationController.text = '500';
    }
  }

  final Set<String> _selectedAccessoryIds = {};
  bool _sendEmail = true;
  bool _sendWhatsApp = true;

  bool _isLoadingMasters = true;
  bool _isCalculating = false;
  bool _calculationError = false;
  Map<String, dynamic>? _liveCalculation;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();

    if (!_isEditMode &&
        ref.read(authStateProvider).user?.role == 'TELE_CALLER') {
      _selectedType = 'Telephonic';
    }

    // Listen to text changes for immediate dynamic update of the Quote Preview and Live Floor Session!
    _nameController.addListener(_debouncedSyncSession);
    _mobileController.addListener(_debouncedSyncSession);

    _loadAllMasters();
  }

  @override
  void dispose() {
    _sessionDebounceTimer?.cancel();
    _endLiveFloorSession();
    _nameController.dispose();
    _mobileController.dispose();
    _emailController.dispose();
    _remarksController.dispose();
    _exchangeMakeModelController.dispose();
    _exchangeYearController.dispose();
    _exchangeKmsController.dispose();
    _exchangeExpectedController.dispose();
    _rtoDebounceTimer?.cancel();
    _accDebounceTimer?.cancel();
    for (final c in _accPriceControllers.values) {
      c.dispose();
    }
    _rtoAmountController.dispose();
    _exchangeOfferedController.dispose();
    super.dispose();
  }

  Future<void> _loadAllMasters() async {
    setState(() => _isLoadingMasters = true);
    try {
      final dio = ref.read(dioProvider);
      final bundle = await CatalogCache.instance.getEnquiryMasterBundle(dio);
      final rawUsers = (bundle['users'] as List?) ?? [];

      final vehicles = ((bundle['vehicles'] as List?) ?? [])
          .where((x) => (x['status'] ?? 'Active') == 'Active')
          .toList();
      final branches = ((bundle['branches'] as List?) ?? [])
          .where((x) => (x['status'] ?? 'Active') == 'Active')
          .toList();
      final settings =
          Map<String, dynamic>.from((bundle['settings'] as Map?) ?? {});
      final accessories = ((bundle['accessories'] as List?) ?? [])
          .where((x) => (x['status'] ?? 'Active') == 'Active')
          .toList();
      final financiers = ((bundle['financiers'] as List?) ?? [])
          .where((x) => (x['status'] ?? 'Active') == 'Active')
          .toList();
      final areas = ((bundle['areas'] as List?) ?? [])
          .where((x) => (x['status'] ?? 'Active') == 'Active')
          .toList();
      final leadSources = ((bundle['leadSources'] as List?) ?? [])
          .where((x) => (x['status'] ?? 'Active') == 'Active')
          .toList();
      final users = rawUsers
          .where((x) => (x['status'] ?? 'Active') == 'Active')
          .toList();

      // Filter sales reps & CREs (telecallers)
      final reps = users
          .where((u) =>
              u['role'] == 'SALES_EXEC' ||
              u['role'] == 'BRANCH_MANAGER' ||
              u['role'] == 'TELE_CALLER')
          .toList();

      // Initial vehicle selection: edit enquiry's quotation vehicle -> widget.vehicle
      final editEnq = _isEditMode ? widget.initialEnquiry! : null;
      final editQuotes = (editEnq?['quotations'] as List?) ?? [];
      final editQuote = editQuotes.isNotEmpty
          ? Map<String, dynamic>.from(editQuotes.first as Map)
          : null;

      Map<String, dynamic>? initialVehicle;
      if (editQuote?['vehicle'] != null) {
        final qVid = editQuote!['vehicle']['id']?.toString();
        initialVehicle = vehicles.cast<Map<String, dynamic>?>().firstWhere(
              (v) => v?['id']?.toString() == qVid,
              orElse: () => Map<String, dynamic>.from(editQuote['vehicle']),
            );
      } else if (widget.vehicle.isNotEmpty && widget.vehicle['id'] != null) {
        final wVid = widget.vehicle['id']?.toString();
        initialVehicle = vehicles.cast<Map<String, dynamic>?>().firstWhere(
              (v) => v?['id']?.toString() == wVid,
              orElse: () => widget.vehicle,
            );
      }

      String? initialVehicleId = initialVehicle?['id']?.toString();
      String? initialColour = editQuote?['colourName']?.toString();
      if (initialColour != null && initialColour.isNotEmpty) {
        initialColour = ColourSimplifier.simplify(initialColour);
      } else {
        final vColours = (initialVehicle?['colours'] as List?) ?? [];
        if (vColours.isNotEmpty) {
          initialColour = ColourSimplifier.simplify(
              vColours.first['colour']?['name']?.toString() ?? 'Black');
        }
      }

      // Initial branch selection
      final user = ref.read(authStateProvider).user;
      final activeBranchId = ref.read(selectedBranchIdProvider);
      String? initialBranchId = editEnq?['branchId']?.toString();
      if (initialBranchId == null ||
          !branches.any((b) => b['id'].toString() == initialBranchId)) {
        if (activeBranchId != 'all' &&
            branches.any((b) => b['id'].toString() == activeBranchId)) {
          initialBranchId = activeBranchId;
        } else if (user != null && user.branches.isNotEmpty) {
          initialBranchId = user.branches.first.id;
        } else if (branches.isNotEmpty) {
          initialBranchId = branches.first['id'].toString();
        }
      }

      // Initial sales rep selection: if a Sales Executive opens Edit Enquiry, assign it to them while keeping Generated By (CRE)
      String? initialRepId =
          editEnq?['assignedToId']?.toString() ?? widget.initialRepId;
      if (_isEditMode && user != null && user.role == 'SALES_EXEC') {
        initialRepId = user.id;
      } else if (initialRepId == null ||
          !reps.any((r) => r['id'].toString() == initialRepId)) {
        if (user != null && reps.any((r) => r['id'].toString() == user.id)) {
          initialRepId = user.id;
        } else if (reps.isNotEmpty) {
          initialRepId = reps.first['id'].toString();
        }
      }

      if (!mounted) return;
      setState(() {
        _vehicles = vehicles;
        _branches = branches;
        _settings = settings;
        _accessories = accessories;
        _financiers = financiers;
        _leadSources = leadSources;

        _selectedVehicle = initialVehicle;
        _selectedVehicleId = initialVehicleId;
        _selectedColour = initialColour;
        _prefillRtoForVehicle(initialVehicle, _rtoType);
        _syncAccessoryControllersForVehicle(initialVehicle, accessories);
        _selectedBranchId = initialBranchId;
        _salesReps = reps;

        if (editEnq == null && widget.wizardDraft != null) {
          final wd = widget.wizardDraft!;
          final wdBranch = wd['branchId']?.toString();
          if (wdBranch != null &&
              branches.any((b) => b['id']?.toString() == wdBranch)) {
            _selectedBranchId = wdBranch;
          }
          final wdCol = wd['colourName']?.toString();
          if (wdCol != null && wdCol.isNotEmpty) {
            _selectedColour = ColourSimplifier.simplify(wdCol);
          }
          final wdRtoType = wd['rtoType']?.toString();
          if (wdRtoType != null && wdRtoType.isNotEmpty) {
            _rtoType = wdRtoType;
            _prefillRtoForVehicle(initialVehicle, _rtoType);
          }
          final wdRtoAmt = wd['rtoAmount']?.toString() ?? '';
          if (wdRtoAmt.isNotEmpty) {
            _rtoAmountController.text = wdRtoAmt;
          }
          final wdAccIds = (wd['accessoryIds'] as List?) ?? [];
          for (final id in wdAccIds) {
            _selectedAccessoryIds.add(id.toString());
          }
          final wdOver = wd['overriddenAccessoryPrices'] as Map?;
          if (wdOver != null) {
            wdOver.forEach((k, v) {
              final amt = num.tryParse(v.toString());
              if (amt != null) {
                final ctrl = _accPriceControllers.putIfAbsent(
                    k.toString(), () => TextEditingController());
                ctrl.text = amt.round().toString();
              }
            });
          }
          final wdMode = wd['purchaseMode']?.toString();
          if (wdMode == 'Finance' || wdMode == 'Cash') {
            _purchaseMode = wdMode!;
          }
          final wdFin = wd['financierId']?.toString();
          if (wdFin != null &&
              financiers.any((f) => f['id']?.toString() == wdFin)) {
            _selectedFinancierId = wdFin;
          }
          for (final entry in [
            ['downpayment', _downPaymentController],
            ['emi24', _emi24Controller],
            ['emi36', _emi36Controller],
            ['emi48', _emi48Controller],
            ['hypothecation', _hypothecationController],
          ]) {
            final key = entry[0] as String;
            final ctrl = entry[1] as TextEditingController;
            final val = wd[key]?.toString() ?? '';
            if (val.isNotEmpty) ctrl.text = val;
          }
          if (wd['wantExchange'] == true) {
            _exchange = 'yes';
            _exchangeMakeModelController.text =
                wd['exchangeModel']?.toString() ?? '';
            _exchangeYearController.text =
                wd['exchangeYear']?.toString() ?? '';
            _exchangeKmsController.text = wd['exchangeKms']?.toString() ?? '';
            _exchangeExpectedController.text =
                wd['exchangeExpectedPrice']?.toString() ?? '';
            _exchangeOfferedController.text =
                wd['exchangeOfferedPrice']?.toString() ?? '';
          }
          final cName = wd['customerName']?.toString() ?? '';
          if (cName.isNotEmpty) _nameController.text = cName;
          final cMob = wd['customerMobile']?.toString() ?? '';
          if (cMob.isNotEmpty) _mobileController.text = cMob;
          final cEm = wd['customerEmail']?.toString() ?? '';
          if (cEm.isNotEmpty) _emailController.text = cEm;
          final wdType = wd['enquiryType']?.toString();
          if (wdType != null &&
              ['Walk-in', 'Telephonic', 'Online'].contains(wdType)) {
            _selectedType = wdType;
          }
          final wdSrc = wd['leadSourceId']?.toString();
          if (wdSrc != null &&
              leadSources.any((s) => s['id']?.toString() == wdSrc)) {
            _selectedSourceId = wdSrc;
          }
        }

        if (editEnq != null) {
          final cust = (editEnq['customer'] as Map?) ?? {};
          _nameController.text = cust['name']?.toString() ?? '';
          _mobileController.text = cust['mobile']?.toString() ?? '';
          _emailController.text = cust['email']?.toString() ?? '';
          _remarksController.text = editEnq['remarks']?.toString() ?? '';

          final eType = editEnq['enquiryType']?.toString() ?? 'Walk-in';
          _selectedType =
              ['Walk-in', 'Tele', 'Online'].contains(eType) ? eType : 'Walk-in';
          final lSrc = editEnq['leadSourceId']?.toString();
          _selectedSourceId =
              leadSources.any((s) => s['id']?.toString() == lSrc) ? lSrc : null;
          _selectedAreaId = cust['areaId']?.toString();
          final bw = editEnq['buyingWhen']?.toString() ?? 'Immediate';
          _buyingWhen = [
            'Immediate',
            'Within 7 Days',
            'Within 15 Days',
            'This Month',
          ].contains(bw)
              ? bw
              : 'Immediate';

          final pm = editEnq['purchaseMode']?.toString() ?? 'Cash';
          _purchaseMode = ['Cash', 'Finance'].contains(pm) ? pm : 'Cash';
          final fId = editEnq['financierId']?.toString();
          _selectedFinancierId = _purchaseMode == 'Finance' &&
                  financiers.any((f) => f['id']?.toString() == fId)
              ? fId
              : null;

          final rawExch =
              (editEnq['exchange'] ?? 'No').toString().toLowerCase();
          _exchange = rawExch.contains('print')
              ? 'yes_print'
              : (rawExch == 'yes' ? 'yes' : 'no');
          _exchangeMakeModelController.text =
              editEnq['exchangeModel']?.toString() ?? '';
          _exchangeYearController.text =
              editEnq['exchangeYear']?.toString() ?? '';
          _exchangeKmsController.text =
              editEnq['exchangeKms']?.toString() ?? '';
          final own = editEnq['exchangeOwners']?.toString() ?? '1st Owner';
          _exchangeOwners = [
            '1st Owner',
            '2nd Owner',
            '3rd Owner',
            '4th+ Owner'
          ].contains(own)
              ? own
              : '1st Owner';
          _exchangeExpectedController.text =
              editEnq['exchangeExpectedPrice']?.toString() ?? '';
          _exchangeOfferedController.text =
              editEnq['exchangeOfferedPrice']?.toString() ?? '';

          // Restore RTO & Accessories from latest quotation if present
          if (editQuote != null) {
            final qItems = (editQuote['items'] as List?) ?? [];
            for (final it in qItems) {
              final lbl = (it['label'] ?? '').toString();
              if (lbl.startsWith('RTO Registration')) {
                if (lbl.contains('Company')) {
                  _rtoType = 'Company';
                } else if (lbl.contains('BH Passing')) {
                  _rtoType = 'BH Passing';
                } else {
                  _rtoType = 'Individual';
                }
                final amt = num.tryParse(it['amount']?.toString() ?? '');
                if (amt != null) {
                  _rtoAmountController.text = amt.round().toString();
                }
              } else if (lbl.toLowerCase().contains('hypothecation')) {
                final amt = num.tryParse(it['amount']?.toString() ?? '');
                if (amt != null) {
                  _hypothecationController.text = amt.round().toString();
                }
              }
            }
            if (editQuote['roadTax'] != null &&
                _rtoAmountController.text.trim().isEmpty) {
              final rt = num.tryParse(editQuote['roadTax'].toString());
              if (rt != null) {
                _rtoAmountController.text = rt.round().toString();
              }
            }

            final qAccs = (editQuote['accessories'] as List?) ?? [];
            _selectedAccessoryIds.clear();
            for (final qa in qAccs) {
              final aId =
                  (qa['accessoryId'] ?? qa['accessory']?['id'])?.toString();
              if (aId != null && aId.isNotEmpty) {
                _selectedAccessoryIds.add(aId);
                final amt = num.tryParse(qa['amount']?.toString() ?? '');
                if (amt != null) {
                  _accPriceControllers
                      .putIfAbsent(aId, () => TextEditingController())
                      .text = amt.round().toString();
                }
              }
            }
          }
        } else {
          // Start from scratch: leave source, area, financier unselected
          _selectedSourceId = null;
          _selectedAreaId = null;
          _selectedFinancierId = null;
        }
        _selectedRepId = initialRepId ??
            (reps.isNotEmpty ? reps.first['id'].toString() : null);
        _selectedFinancierId = null;

        _isLoadingMasters = false;
      });

      if (initialVehicleId != null) {
        _calculateQuote();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingMasters = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error loading master data: $e')),
        );
      }
    }
  }

  Future<void> _calculateQuote() async {
    if (_selectedVehicleId == null || _selectedBranchId == null) return;
    if (!mounted) return;
    setState(() {
      _isCalculating = true;
      _calculationError = false;
    });

    try {
      final dio = ref.read(dioProvider);
      final accList = _buildAccPayload();

      dynamic res;
      try {
        res = await dio.post('/quotations/calculate', data: {
          'vehicleId': _selectedVehicleId,
          'branchId': _selectedBranchId,
          'colourName': _selectedColour,
          'purchaseMode': _purchaseMode,
          'accessories': accList,
          'rtoType': _rtoType,
          if (double.tryParse(_rtoAmountController.text.trim()) != null)
            'rtoAmount': double.parse(_rtoAmountController.text.trim()),
          if (_purchaseMode == 'Finance')
            'hypothecationCharge':
                double.tryParse(_hypothecationController.text.trim()) ?? 0,
        });
      } catch (_) {
        // Fallback if backend hasn't deployed rtoType/rtoAmount DTO yet
        res = await dio.post('/quotations/calculate', data: {
          'vehicleId': _selectedVehicleId,
          'branchId': _selectedBranchId,
          'colourName': _selectedColour,
          'purchaseMode': _purchaseMode,
          'accessories': accList,
          if (_purchaseMode == 'Finance')
            'hypothecationCharge':
                double.tryParse(_hypothecationController.text.trim()) ?? 0,
        });
      }

      if (!mounted) return;
      setState(() {
        _liveCalculation = res?.data;
        _isCalculating = false;
        _calculationError = false;
      });
      _syncLiveFloorSession();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isCalculating = false;
        _calculationError = true;
        _liveCalculation = null;
      });
    }
  }

  void _onVehicleChanged(String? newVehicleId) {
    if (newVehicleId == null) {
      setState(() {
        _selectedVehicleId = null;
        _selectedVehicle = null;
        _selectedColour = null;
        _liveCalculation = null;
      });
      return;
    }
    final found = _vehicles.firstWhere(
        (v) => v['id'].toString() == newVehicleId,
        orElse: () => null);
    if (found != null) {
      String? newColour;
      final vColours = (found['colours'] as List?) ?? [];
      if (vColours.isNotEmpty) {
        newColour = ColourSimplifier.simplify(
            vColours.first['colour']?['name']?.toString() ?? 'Black');
      }

      setState(() {
        _selectedVehicleId = newVehicleId;
        _selectedVehicle = found;
        _selectedColour = newColour;
        _prefillRtoForVehicle(found, _rtoType);
        _syncAccessoryControllersForVehicle(found, _accessories);
      });
      _calculateQuote();
    }
  }

  Future<void> _saveEnquiry() async {
    final name = _nameController.text.trim();
    final mobile = _mobileController.text.trim();

    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter Customer Name')),
      );
      return;
    }

    if (mobile.isEmpty || mobile.length < 10) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Please enter a valid 10-digit Mobile Number')),
      );
      return;
    }

    if (_selectedVehicleId == null || _selectedBranchId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a Vehicle and Branch')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final dio = ref.read(dioProvider);
      final accList = _buildAccPayload();

      final baseRemarks = _remarksController.text.trim();
      final exchParts = <String>[];
      if (_exchange != 'no') {
        final mm = _exchangeMakeModelController.text.trim();
        final yr = _exchangeYearController.text.trim();
        final kms = _exchangeKmsController.text.trim();
        final exp = _exchangeExpectedController.text.trim();
        final off = _exchangeOfferedController.text.trim();
        if (mm.isNotEmpty) exchParts.add(mm);
        if (yr.isNotEmpty) exchParts.add('Year: $yr');
        if (kms.isNotEmpty) exchParts.add('Kms: $kms');
        exchParts.add('Owners: $_exchangeOwners');
        if (exp.isNotEmpty) exchParts.add('Expected: ₹$exp');
        if (off.isNotEmpty) exchParts.add('Offered: ₹$off');
      }
      final financeParts = <String>[];
      if (_purchaseMode == 'Finance') {
        final dp = _downPaymentController.text.trim();
        final e24 = _emi24Controller.text.trim();
        final e36 = _emi36Controller.text.trim();
        final e48 = _emi48Controller.text.trim();
        final hypo = _hypothecationController.text.trim();
        if (dp.isNotEmpty) financeParts.add('DP: ₹$dp');
        if (e24.isNotEmpty) financeParts.add('24m: ₹$e24');
        if (e36.isNotEmpty) financeParts.add('36m: ₹$e36');
        if (e48.isNotEmpty) financeParts.add('48m: ₹$e48');
        if (hypo.isNotEmpty) financeParts.add('Hypothecation: ₹$hypo');
      }
      final combinedRemarks = [
        if (financeParts.isNotEmpty) 'Financing (${financeParts.join(', ')})',
        if (exchParts.isNotEmpty) 'Exchange (${exchParts.join(', ')})',
        if (baseRemarks.isNotEmpty) baseRemarks,
      ].join(' • ');

      dynamic enquiry;
      dynamic quotation;

      if (_isEditMode) {
        final enqId = widget.initialEnquiry!['id'].toString();
        final patchRes = await dio.patch('/enquiries/$enqId', data: {
          'customerName': name,
          'customerMobile': mobile,
          'customerEmail': _emailController.text.trim().isEmpty
              ? null
              : _emailController.text.trim(),
          'enquiryType': _selectedType,
          'leadSourceId': _selectedSourceId,
          'assignedToId': _selectedRepId,
          'purchaseMode': _purchaseMode,
          'financierId':
              _purchaseMode == 'Finance' ? _selectedFinancierId : null,
          'exchange': _exchange == 'yes_print'
              ? 'Yes & Print'
              : (_exchange == 'yes' ? 'Yes' : 'No'),
          'exchangeModel': _exchange == 'no' ||
                  _exchangeMakeModelController.text.trim().isEmpty
              ? null
              : _exchangeMakeModelController.text.trim(),
          'exchangeYear':
              _exchange == 'no' || _exchangeYearController.text.trim().isEmpty
                  ? null
                  : _exchangeYearController.text.trim(),
          'exchangeKms':
              _exchange == 'no' || _exchangeKmsController.text.trim().isEmpty
                  ? null
                  : _exchangeKmsController.text.trim(),
          'exchangeOwners': _exchange == 'no' ? null : _exchangeOwners,
          'exchangeExpectedPrice': _exchange == 'no'
              ? null
              : double.tryParse(_exchangeExpectedController.text.trim()),
          'exchangeOfferedPrice': _exchange == 'no'
              ? null
              : double.tryParse(_exchangeOfferedController.text.trim()),
          'buyingWhen': _buyingWhen,
          'remarks': combinedRemarks.isEmpty ? null : combinedRemarks,
        });
        enquiry = patchRes.data;

        // Create updated quotation revision reflecting edited vehicle/RTO/accessories
        try {
          final qRes = await dio.post('/quotations', data: {
            'enquiryId': enqId,
            'branchId': _selectedBranchId,
            'vehicleId': _selectedVehicleId,
            'colourName': _selectedColour ?? 'Standard',
            'purchaseMode': _purchaseMode,
            'accessories': accList,
            'rtoType': _rtoType,
            if (double.tryParse(_rtoAmountController.text.trim()) != null)
              'rtoAmount': double.parse(_rtoAmountController.text.trim()),
            if (_purchaseMode == 'Finance')
              'hypothecationCharge':
                  double.tryParse(_hypothecationController.text.trim()) ?? 0,
          });
          quotation = qRes.data;
        } catch (_) {
          quotation = (enquiry['quotations'] as List?)?.first ?? {};
        }
      } else {
        final res = await dio.post('/enquiries', data: {
          'branchId': _selectedBranchId,
          'customer': {
            'name': name,
            'mobile': mobile,
            'email': _emailController.text.trim().isEmpty
                ? null
                : _emailController.text.trim(),
            'areaId': _selectedAreaId,
          },
          'enquiryType': _selectedType,
          'leadSourceId': _selectedSourceId,
          'assignedToId': _selectedRepId,
          'purchaseMode': _purchaseMode,
          'financierId':
              _purchaseMode == 'Finance' ? _selectedFinancierId : null,
          'exchange': _exchange == 'yes_print'
              ? 'Yes & Print'
              : (_exchange == 'yes' ? 'Yes' : 'No'),
          if (_exchange != 'no') ...{
            if (_exchangeMakeModelController.text.trim().isNotEmpty)
              'exchangeModel': _exchangeMakeModelController.text.trim(),
            if (_exchangeYearController.text.trim().isNotEmpty)
              'exchangeYear': _exchangeYearController.text.trim(),
            if (_exchangeKmsController.text.trim().isNotEmpty)
              'exchangeKms': _exchangeKmsController.text.trim(),
            'exchangeOwners': _exchangeOwners,
            if (double.tryParse(_exchangeExpectedController.text.trim()) !=
                null)
              'exchangeExpectedPrice':
                  double.parse(_exchangeExpectedController.text.trim()),
            if (double.tryParse(_exchangeOfferedController.text.trim()) != null)
              'exchangeOfferedPrice':
                  double.parse(_exchangeOfferedController.text.trim()),
          },
          'buyingWhen': _buyingWhen,
          'remarks': combinedRemarks.isEmpty ? null : combinedRemarks,
          'quotation': {
            'vehicleId': _selectedVehicleId,
            'colourName': _selectedColour,
            'accessories': accList,
            'rtoType': _rtoType,
            if (double.tryParse(_rtoAmountController.text.trim()) != null)
              'rtoAmount': double.parse(_rtoAmountController.text.trim()),
            if (_purchaseMode == 'Finance')
              'hypothecationCharge':
                  double.tryParse(_hypothecationController.text.trim()) ?? 0,
          },
        });

        enquiry = res.data;
        quotation = (enquiry['quotations'] as List?)?.first ?? {};
      }
      _endLiveFloorSession();

      // Auto-trigger Quote + Brochure to customer (Email & WhatsApp) and Quote-only to dealership email
      final custEmail = _emailController.text.trim();
      final custMobile = _mobileController.text.trim();
      final companyEmail = (_settings?['email']?.toString() ?? '').trim();
      if (quotation['id'] != null) {
        final dispatchFutures = <Future<dynamic>>[];
        if (_sendEmail && custEmail.contains('@')) {
          dispatchFutures.add(dio.post('/communications/email', data: {
            'enquiryId': enquiry['id'],
            'recipientEmail': custEmail,
            'subject': 'Your Official Quotation - Yash Honda Pune',
            'quotationId': quotation['id'],
            'includeBrochure': true,
          }));
        }
        if (companyEmail.contains('@')) {
          dispatchFutures.add(dio.post('/communications/email', data: {
            'enquiryId': enquiry['id'],
            'recipientEmail': companyEmail,
            'subject':
                'New Quotation Copy #${quotation['quoteNumber'] ?? ''} - ${_nameController.text.trim()}',
            'quotationId': quotation['id'],
            'includeBrochure': false,
          }));
        }
        if (_sendWhatsApp && custMobile.length >= 10) {
          dispatchFutures.add(dio.post('/communications/whatsapp', data: {
            'enquiryId': enquiry['id'],
            'templateName': 'quotation_send',
            'quotationId': quotation['id'],
          }));
        }
        if (dispatchFutures.isNotEmpty) {
          try {
            await Future.wait(dispatchFutures);
          } catch (_) {}
        }
      }

      if (mounted) {
        context.go('/enquiries/quote-actions', extra: {
          'enquiry': enquiry,
          'quotation': quotation,
        });
      }
    } catch (e) {
      setState(() => _isSaving = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save enquiry: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoadingMasters) {
      return const Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppColors.primary),
              SizedBox(height: 14),
              Text('Initializing Enquiry & Live Quotation Engine...',
                  style: TextStyle(fontSize: 13, color: Color(0xFF64748B))),
            ],
          ),
        ),
      );
    }

    final vehicleName = _selectedVehicle?['name'] ?? 'Select Vehicle';
    final grandTotal = _liveCalculation?['grandTotal'] ?? 0;
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 950;

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: SafeArea(
        child: Container(
          color: Colors.white,
          child: Column(
            children: [
              // Top Bar Header
              _buildTopHeader(vehicleName, grandTotal),
              const Divider(height: 1, color: Color(0xFFE2E8F0)),

              // Main Body Content: Form (Left) & Live Quote Preview (Right)
              Expanded(
                child: isDesktop
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Left Form (Flex 6)
                          Expanded(
                            flex: 6,
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 24, vertical: 16),
                              child: _buildEnquiryForm(),
                            ),
                          ),
                          // Subtle vertical divider line
                          Container(width: 1, color: const Color(0xFFE2E8F0)),
                          // Right Live Quote Preview (Flex 5)
                          Expanded(
                            flex: 5,
                            child: Container(
                              color: const Color(0xFFF8FAFC),
                              padding: const EdgeInsets.all(20),
                              child: _buildLiveQuotePreview(vehicleName),
                            ),
                          ),
                        ],
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          children: [
                            _buildEnquiryForm(),
                            const SizedBox(height: 24),
                            _buildLiveQuotePreview(vehicleName),
                          ],
                        ),
                      ),
              ),

              // Bottom Action Footer Bar
              const Divider(height: 1, color: Color(0xFFE2E8F0)),
              _buildBottomFooterBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopHeader(String vehicleName, dynamic grandTotal) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      color: Colors.white,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Left: New / Edit Enquiry Title + Telecaller / Sales Rep Attribution
          Builder(builder: (context) {
            final currentUser = ref.watch(authStateProvider).user;
            final createdByName = _isEditMode
                ? (widget.initialEnquiry?['createdBy']?['name']?.toString() ??
                    'Unknown')
                : (currentUser?.name ?? 'Current User');
            final assignedRep = _salesReps
                .cast<Map<String, dynamic>?>()
                .firstWhere(
                  (r) => r?['id']?.toString() == _selectedRepId,
                  orElse: () => null,
                );
            final assignedName = (_isEditMode && currentUser?.role == 'SALES_EXEC'
                    ? currentUser?.name
                    : null) ??
                assignedRep?['name']?.toString() ??
                widget.initialEnquiry?['assignedTo']?['name']?.toString() ??
                currentUser?.name ??
                'Unassigned';

            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _isEditMode ? 'Edit Enquiry' : 'New Enquiry',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.headset_mic_outlined,
                          size: 13, color: Color(0xFF0D9488)),
                      const SizedBox(width: 4),
                      Text(
                        'Generated By: $createdByName',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF334155),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Text('•',
                            style: TextStyle(color: Color(0xFFCBD5E1))),
                      ),
                      const Icon(Icons.badge_outlined,
                          size: 13, color: Color(0xFF2563EB)),
                      const SizedBox(width: 4),
                      Text(
                        'Sales Rep: $assignedName',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          }),

          // Center Top Pill Badge & Switcher
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_selectedVehicle != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$vehicleName + add-ons/charges',
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF475569)),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        CurrencyFormatter.format(grandTotal),
                        style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primary),
                      ),
                    ],
                  ),
                )
              else
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.two_wheeler_outlined,
                          size: 14, color: Color(0xFF94A3B8)),
                      SizedBox(width: 6),
                      Text(
                        'Select a vehicle to configure quotation',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFDC2626),
                  side: const BorderSide(color: Color(0xFFFCA5A5)),
                  backgroundColor: const Color(0xFFFEF2F2),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () {
                  final overriddenPrices = <String, double>{};
                  _accPriceControllers.forEach((id, ctrl) {
                    final parsed = double.tryParse(ctrl.text.trim());
                    if (parsed != null) {
                      overriddenPrices[id] = parsed;
                    }
                  });
                  final draft = <String, dynamic>{
                    if (_selectedVehicle != null) 'vehicle': _selectedVehicle,
                    if (_selectedVehicleId != null)
                      'vehicleId': _selectedVehicleId,
                    if (_selectedColour != null && _selectedColour!.isNotEmpty)
                      'colourName': _selectedColour,
                    'accessoryIds': _selectedAccessoryIds.toList(),
                    'overriddenAccessoryPrices': overriddenPrices,
                    'rtoType': _rtoType,
                    'rtoAmount': _rtoAmountController.text.trim(),
                    'purchaseMode': _purchaseMode,
                    if (_selectedFinancierId != null)
                      'financierId': _selectedFinancierId,
                    'downpayment': _downPaymentController.text.trim(),
                    'emi24': _emi24Controller.text.trim(),
                    'emi36': _emi36Controller.text.trim(),
                    'emi48': _emi48Controller.text.trim(),
                    'hypothecation': _hypothecationController.text.trim(),
                    'wantExchange': _exchange == 'yes',
                    'exchangeModel': _exchangeMakeModelController.text.trim(),
                    'exchangeYear': _exchangeYearController.text.trim(),
                    'exchangeKms': _exchangeKmsController.text.trim(),
                    'exchangeExpectedPrice':
                        _exchangeExpectedController.text.trim(),
                    'exchangeOfferedPrice':
                        _exchangeOfferedController.text.trim(),
                    'customerName': _nameController.text.trim(),
                    'customerMobile': _mobileController.text.trim(),
                    'customerEmail': _emailController.text.trim(),
                    'enquiryType': _selectedType,
                    if (_selectedSourceId != null)
                      'leadSourceId': _selectedSourceId,
                    if (_selectedBranchId != null)
                      'branchId': _selectedBranchId,
                  };
                  final repId = _selectedRepId ?? widget.initialRepId;
                  final target = (repId != null && repId.isNotEmpty)
                      ? '/build-my-honda?repId=$repId'
                      : '/build-my-honda';
                  context.go(target, extra: {'formDraft': draft});
                },
                icon: const Icon(Icons.two_wheeler_outlined, size: 14),
                label: const Text('Build My Honda Wizard',
                    style:
                        TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
            ],
          ),

          // Right: Close Button
          IconButton(
            icon: const Icon(Icons.close, size: 20, color: Color(0xFF64748B)),
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/dashboard');
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildEnquiryForm() {
    final vColours = (_selectedVehicle?['colours'] as List?) ?? [];
    final enq = widget.initialEnquiry;
    final assignedName = enq?['assignedTo']?['name']?.toString() ??
        _salesReps
            .cast<Map<String, dynamic>?>()
            .firstWhere(
              (r) => r?['id']?.toString() == _selectedRepId,
              orElse: () => null,
            )?['name']
            ?.toString() ??
        'Unassigned';
    final creObj = enq?['cre'] as Map?;
    final createdByObj = enq?['createdBy'] as Map?;
    final isCreCreator = createdByObj != null &&
        createdByObj['role']?.toString() == 'TELE_CALLER';
    final creName = creObj?['name']?.toString() ??
        (isCreCreator ? createdByObj['name']?.toString() : null) ??
        'Direct / Walk-in';
    final rawVisit = enq?['visitDate']?.toString();
    final visitDt = rawVisit != null ? DateTime.tryParse(rawVisit) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Non-editable Sales Rep & CRE Attribution Bar
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.badge_outlined,
                      size: 14, color: Color(0xFF475569)),
                  const SizedBox(width: 6),
                  const Text('Sales Rep: ',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B))),
                  Text(assignedName,
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A))),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.headset_mic_outlined,
                      size: 14, color: Color(0xFF475569)),
                  const SizedBox(width: 6),
                  const Text('CRE: ',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF64748B))),
                  Text(creName,
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A))),
                ],
              ),
              if (visitDt != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.event_outlined,
                        size: 14, color: Color(0xFF475569)),
                    const SizedBox(width: 6),
                    Text(
                      'Visit: ${DateFormat('dd MMM yyyy').format(visitDt.toLocal())}',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0369A1)),
                    ),
                  ],
                ),
            ],
          ),
        ),
        // Row 1: Customer Name, Mobile, Email (+ Send by email / WhatsApp under Email)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _buildInputField(
                label: 'Customer Name *',
                controller: _nameController,
                hint: 'e.g. Rahul Patil',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildInputField(
                label: 'Mobile Number *',
                controller: _mobileController,
                hint: '10-digit mobile',
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10),
                ],
                maxLength: 10,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildInputField(
                label: 'Email',
                controller: _emailController,
                hint: 'name@email.com',
                keyboardType: TextInputType.emailAddress,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Row 2: Type, Source, Buying When, Remarks
        Row(
          children: [
            Expanded(
              flex: 2,
              child: Builder(
                builder: (context) {
                  final isTeleCaller = !_isEditMode &&
                      ref.read(authStateProvider).user?.role == 'TELE_CALLER';
                  if (isTeleCaller) {
                    _selectedType = 'Telephonic';
                  }
                  return _buildDropdownField<String>(
                    label: 'Type',
                    value: isTeleCaller ? 'Telephonic' : _selectedType,
                    items: isTeleCaller
                        ? const [
                            DropdownMenuItem(
                                value: 'Telephonic', child: Text('Telephonic')),
                          ]
                        : const [
                            DropdownMenuItem(
                                value: 'Walk-in', child: Text('Walk-in')),
                            DropdownMenuItem(
                                value: 'Telephonic', child: Text('Telephonic')),
                            DropdownMenuItem(
                                value: 'Online', child: Text('Online / Web')),
                          ],
                    onChanged: isTeleCaller
                        ? null
                        : (val) =>
                            setState(() => _selectedType = val ?? 'Walk-in'),
                  );
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 3,
              child: _buildDropdownField<String>(
                label: 'Source',
                value: _selectedSourceId,
                hintText: 'Select source',
                items: _leadSources.map((ls) {
                  return DropdownMenuItem(
                      value: ls['id'].toString(), child: Text(ls['name']));
                }).toList(),
                onChanged: (val) => setState(() => _selectedSourceId = val),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: _buildDropdownField<String>(
                label: 'Buying When',
                value: _buyingWhen,
                hintText: 'Select timeline',
                items: const [
                  DropdownMenuItem(
                      value: 'Immediate', child: Text('Immediate')),
                  DropdownMenuItem(
                      value: 'Within 7 Days', child: Text('Within 7 Days')),
                  DropdownMenuItem(
                      value: 'Within 15 Days', child: Text('Within 15 Days')),
                  DropdownMenuItem(
                      value: 'This Month', child: Text('This Month')),
                ],
                onChanged: (val) =>
                    setState(() => _buyingWhen = val ?? 'Immediate'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 3,
              child: _buildInputField(
                label: 'Remarks',
                controller: _remarksController,
                hint: 'Notes about preferences...',
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Row 3: Vehicle *, Colour, Purchase Mode, Financier
        Row(
          children: [
            Expanded(
              flex: 4,
              child: _buildDropdownField<String>(
                label: 'Vehicle *',
                value: _selectedVehicleId,
                hintText: 'Select vehicle model',
                highlightBorder: _selectedVehicleId == null,
                items: _vehicles.map((v) {
                  return DropdownMenuItem(
                      value: v['id'].toString(), child: Text(v['name']));
                }).toList(),
                onChanged: _onVehicleChanged,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 3,
              child: _buildDropdownField<String>(
                label: 'Colour',
                value: _selectedColour,
                hintText: _selectedVehicle == null
                    ? 'Select vehicle first'
                    : 'Select colour',
                items: () {
                  final seen = <String>{};
                  final items = <DropdownMenuItem<String>>[];
                  for (final vc in vColours) {
                    final rawName =
                        vc['colour']?['name']?.toString() ?? 'Colour';
                    final simple = ColourSimplifier.simplify(rawName);
                    if (seen.add(simple)) {
                      items.add(DropdownMenuItem<String>(
                          value: simple, child: Text(simple)));
                    }
                  }
                  if (_selectedColour != null &&
                      _selectedColour!.isNotEmpty &&
                      !seen.contains(_selectedColour)) {
                    items.insert(
                      0,
                      DropdownMenuItem<String>(
                        value: _selectedColour,
                        child: Text(_selectedColour!),
                      ),
                    );
                  }
                  return items;
                }(),
                onChanged: _selectedVehicle == null
                    ? null
                    : (val) {
                        setState(() => _selectedColour = val);
                        _calculateQuote();
                      },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 3,
              child: _buildDropdownField<String>(
                label: 'Purchase Mode',
                value: _purchaseMode,
                items: const [
                  DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                  DropdownMenuItem(
                      value: 'Finance', child: Text('Finance (Loan)')),
                ],
                onChanged: (val) {
                  setState(() => _purchaseMode = val ?? 'Cash');
                  _calculateQuote();
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 3,
              child: _buildDropdownField<String>(
                label: 'Financier',
                value: _purchaseMode == 'Finance' ? _selectedFinancierId : null,
                hintText: _purchaseMode == 'Finance'
                    ? 'Select financier'
                    : 'N/A (Cash)',
                items: _financiers.map((f) {
                  return DropdownMenuItem(
                      value: f['id'].toString(), child: Text(f['name']));
                }).toList(),
                onChanged: _purchaseMode == 'Finance'
                    ? (val) => setState(() => _selectedFinancierId = val)
                    : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // RTO REGISTRATION Section
        const Text(
          'RTO REGISTRATION',
          style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Color(0xFF64748B),
              letterSpacing: 0.5),
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              flex: 3,
              child: Container(
                height: 48,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    for (final opt in [
                      ('Individual', 'Individual RTO'),
                      ('Company', 'Company Name'),
                      ('BH Passing', 'BH Passing'),
                    ])
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _rtoType = opt.$1;
                              _prefillRtoForVehicle(_selectedVehicle, _rtoType);
                            });
                            _calculateQuote();
                          },
                          borderRadius: BorderRadius.circular(6),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _rtoType == opt.$1
                                  ? Colors.white
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(6),
                              border: _rtoType == opt.$1
                                  ? Border.all(color: AppColors.primary)
                                  : null,
                              boxShadow: _rtoType == opt.$1
                                  ? const [
                                      BoxShadow(
                                        color: Color(0x0D000000),
                                        blurRadius: 4,
                                        offset: Offset(0, 1),
                                      ),
                                    ]
                                  : null,
                            ),
                            child: Text(
                              opt.$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: _rtoType == opt.$1
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: _rtoType == opt.$1
                                    ? AppColors.primary
                                    : const Color(0xFF475569),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: SizedBox(
                height: 48,
                child: TextField(
                  controller: _rtoAmountController,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600),
                  onChanged: (_) {
                    _rtoDebounceTimer?.cancel();
                    _rtoDebounceTimer = Timer(
                      const Duration(milliseconds: 400),
                      _calculateQuote,
                    );
                  },
                  decoration: InputDecoration(
                    prefixText: '₹ ',
                    prefixStyle: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF475569)),
                    hintText: 'Enter RTO amount',
                    hintStyle: const TextStyle(
                        fontSize: 13, color: AppColors.secondary),
                    filled: true,
                    fillColor: AppColors.background,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: AppColors.primary),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // FINANCING Section (when Finance selected)
        if (_purchaseMode == 'Finance') ...[
          const Text(
            'FINANCING',
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B),
                letterSpacing: 0.5),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildFinancingInput(
                  label: 'Down Payment',
                  controller: _downPaymentController,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildFinancingInput(
                  label: 'EMI · 24m',
                  controller: _emi24Controller,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildFinancingInput(
                  label: 'EMI · 36m',
                  controller: _emi36Controller,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildFinancingInput(
                  label: 'EMI · 48m',
                  controller: _emi48Controller,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildFinancingInput(
                  label: 'Hypothecation',
                  controller: _hypothecationController,
                  onChanged: (_) => _calculateQuote(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Down payment and each EMI tenure default from the vehicle\'s Model Master figures and are independently editable - changing one does not recalculate the others.',
            style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),
        ],

        // EXCHANGE Section (placed above Accessories)
        const Text(
          'EXCHANGE',
          style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Color(0xFF64748B),
              letterSpacing: 0.5),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            _buildExchangeSegment('no', 'No'),
            const SizedBox(width: 8),
            _buildExchangeSegment('yes', 'Yes'),
          ],
        ),
        if (_exchange != 'no') ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildInputField(
                  label: 'Make & Model',
                  controller: _exchangeMakeModelController,
                  hint: 'e.g. Hero Splendor',
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildInputField(
                  label: 'Year',
                  controller: _exchangeYearController,
                  hint: 'e.g. 2018',
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildInputField(
                  label: 'Kms Run',
                  controller: _exchangeKmsController,
                  hint: 'e.g. 18000',
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildDropdownField<String>(
                  label: 'Owners',
                  value: _exchangeOwners,
                  items: const [
                    DropdownMenuItem(
                        value: '1st Owner', child: Text('1st Owner')),
                    DropdownMenuItem(
                        value: '2nd Owner', child: Text('2nd Owner')),
                    DropdownMenuItem(
                        value: '3rd Owner', child: Text('3rd Owner')),
                    DropdownMenuItem(
                        value: '4th+ Owner', child: Text('4th+ Owner')),
                  ],
                  onChanged: (v) =>
                      setState(() => _exchangeOwners = v ?? '1st Owner'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildInputField(
                  label: 'Expected ₹',
                  controller: _exchangeExpectedController,
                  hint: 'e.g. 25000',
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildInputField(
                  label: 'Offered ₹',
                  controller: _exchangeOfferedController,
                  hint: 'e.g. 22000',
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),

        // ACCESSORIES Section
        Row(
          children: [
            const Text(
              'ACCESSORIES',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B),
                  letterSpacing: 0.6),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Text(
                '${_visibleAccessories.length} / 30',
                style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF475569)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Column(
          children: [
            for (int i = 0; i < _visibleAccessories.length; i += 2) ...[
              Row(
                children: [
                  for (int j = 0; j < 2; j++) ...[
                    if (j > 0) const SizedBox(width: 12),
                    if (i + j < _visibleAccessories.length)
                      Expanded(
                        child: Builder(
                          builder: (context) {
                            final acc = _visibleAccessories[i + j];
                            final id = acc['id'].toString();
                            final isChecked =
                                _selectedAccessoryIds.contains(id);
                            final priceCtrl = _accPriceControllers.putIfAbsent(
                              id,
                              () => TextEditingController(
                                text: _resolveAccessoryPriceForVehicle(
                                  _selectedVehicle,
                                  Map<String, dynamic>.from(acc as Map),
                                ).round().toString(),
                              ),
                            );

                            return AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              constraints: const BoxConstraints(minHeight: 62),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: isChecked
                                    ? const Color(0xFFFEF2F2)
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isChecked
                                      ? AppColors.primary
                                      : const Color(0xFFE2E8F0),
                                  width: isChecked ? 1.5 : 1.0,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: isChecked
                                        ? AppColors.primary
                                            .withValues(alpha: 0.08)
                                        : Colors.black.withValues(alpha: 0.02),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: InkWell(
                                      onTap: () {
                                        setState(() {
                                          if (isChecked) {
                                            _selectedAccessoryIds.remove(id);
                                          } else {
                                            _selectedAccessoryIds.add(id);
                                          }
                                        });
                                        _calculateQuote();
                                      },
                                      child: Row(
                                        children: [
                                          SizedBox(
                                            width: 22,
                                            height: 22,
                                            child: Transform.scale(
                                              scale: 1.1,
                                              child: Checkbox(
                                                value: isChecked,
                                                activeColor: AppColors.primary,
                                                shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            5)),
                                                onChanged: (val) {
                                                  setState(() {
                                                    if (val == true) {
                                                      _selectedAccessoryIds
                                                          .add(id);
                                                    } else {
                                                      _selectedAccessoryIds
                                                          .remove(id);
                                                    }
                                                  });
                                                  _calculateQuote();
                                                },
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Text(
                                              acc['name'] ?? '',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 14,
                                                height: 1.25,
                                                fontWeight: isChecked
                                                    ? FontWeight.w700
                                                    : FontWeight.w600,
                                                color: isChecked
                                                    ? AppColors.primary
                                                    : const Color(0xFF1E293B),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  SizedBox(
                                    width: 108,
                                    height: 38,
                                    child: TextField(
                                      controller: priceCtrl,
                                      keyboardType: TextInputType.number,
                                      textAlign: TextAlign.right,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: isChecked
                                            ? const Color(0xFF0F172A)
                                            : const Color(0xFF475569),
                                      ),
                                      onChanged: (_) {
                                        if (isChecked) {
                                          _accDebounceTimer?.cancel();
                                          _accDebounceTimer = Timer(
                                            const Duration(milliseconds: 400),
                                            _calculateQuote,
                                          );
                                        }
                                      },
                                      decoration: InputDecoration(
                                        prefixText: '₹ ',
                                        prefixStyle: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF64748B)),
                                        filled: true,
                                        fillColor: isChecked
                                            ? Colors.white
                                            : const Color(0xFFF8FAFC),
                                        isDense: true,
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                                horizontal: 10, vertical: 9),
                                        border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          borderSide: const BorderSide(
                                              color: Color(0xFFCBD5E1)),
                                        ),
                                        enabledBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          borderSide: BorderSide(
                                              color: isChecked
                                                  ? const Color(0xFFFCA5A5)
                                                  : const Color(0xFFE2E8F0)),
                                        ),
                                        focusedBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          borderSide: const BorderSide(
                                              color: AppColors.primary),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      )
                    else
                      const Expanded(child: SizedBox()),
                  ],
                ],
              ),
              if (i + 2 < _visibleAccessories.length) const SizedBox(height: 12),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildLiveQuotePreview(String vehicleName) {
    // Dynamic binding to customer & branch details
    final customerName = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim().toUpperCase()
        : '-';
    final customerMobile = _mobileController.text.trim().isNotEmpty
        ? _mobileController.text.trim()
        : '-';

    final selectedBranch = _branches.firstWhere(
      (b) => b['id'].toString() == _selectedBranchId,
      orElse: () => null,
    );
    final branchAddress = selectedBranch != null
        ? '${selectedBranch['name']} · ${selectedBranch['address']}'
        : (_settings?['address'] ?? 'Pune, Maharashtra');

    final gstin = _settings?['gstNumber']?.toString().isNotEmpty == true
        ? _settings!['gstNumber']
        : 'Not configured';
    final bankName = _settings?['bankName']?.toString().isNotEmpty == true
        ? _settings!['bankName']
        : 'Not configured';
    final accountNo = _settings?['accountNumber']?.toString().isNotEmpty == true
        ? _settings!['accountNumber']
        : 'Not configured';
    final ifsc = _settings?['ifsc']?.toString().isNotEmpty == true
        ? _settings!['ifsc']
        : 'Not configured';
    final upiId = _settings?['upiId']?.toString().isNotEmpty == true
        ? _settings!['upiId']
        : 'Not configured';

    final vEx = double.tryParse(
            _selectedVehicle?['exShowroomPrice']?.toString() ?? '') ??
        0.0;
    final vOnRoad =
        double.tryParse(_selectedVehicle?['onRoadPrice']?.toString() ?? '') ??
            0.0;
    final vDiff = (vOnRoad - vEx).clamp(0.0, double.infinity);
    final vDefaultTax = (vDiff * 0.613143).roundToDouble();
    final typedRto = double.tryParse(_rtoAmountController.text.trim());

    final rawEx = _liveCalculation?['exShowroom'];
    final exShowroom = _selectedVehicle != null
        ? (rawEx is num
            ? rawEx.toDouble()
            : (double.tryParse(rawEx?.toString() ?? '') ?? vEx))
        : 0.0;

    final rawTax = _liveCalculation?['roadTax'];
    final roadTax = _selectedVehicle != null
        ? (typedRto ??
            (rawTax is num
                ? rawTax.toDouble()
                : (double.tryParse(rawTax?.toString() ?? '') ?? vDefaultTax)))
        : 0.0;

    const insurance = 0.0;
    const stdAccessories = 0.0;

    final serverAccs = (_liveCalculation?['accessories'] as List?) ?? [];
    final List<Map<String, dynamic>> calcAccessories = serverAccs.isNotEmpty
        ? serverAccs.map((a) {
            final m = Map<String, dynamic>.from(a as Map);
            final id = m['accessoryId']?.toString() ?? '';
            final overrideAmt =
                double.tryParse(_accPriceControllers[id]?.text.trim() ?? '');
            if (overrideAmt != null) {
              m['amount'] = overrideAmt;
            }
            return m;
          }).toList()
        : _accessories
            .where((a) => _selectedAccessoryIds.contains(a['id'].toString()))
            .map((a) {
            final id = a['id'].toString();
            final amt =
                double.tryParse(_accPriceControllers[id]?.text.trim() ?? '') ??
                    _resolveAccessoryPriceForVehicle(
                      _selectedVehicle,
                      Map<String, dynamic>.from(a as Map),
                    ).toDouble();
            return {
              'accessoryId': id,
              'name': a['name'] ?? 'Accessory',
              'amount': amt,
            };
          }).toList();

    final accSum = calcAccessories.fold<double>(
      0.0,
      (sum, a) => sum + (double.tryParse(a['amount']?.toString() ?? '') ?? 0.0),
    );
    final hypoVal = _purchaseMode == 'Finance'
        ? (double.tryParse(_hypothecationController.text.trim()) ?? 500.0)
        : 0.0;

    final grandTotal = _selectedVehicle != null
        ? (exShowroom + roadTax + insurance + stdAccessories + accSum + hypoVal)
        : accSum;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header with Actions
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _calculationError
                      ? 'Quote preview — price not verified'
                      : 'Quote Preview (live)',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: _calculationError ? AppColors.danger : AppColors.ink,
                  ),
                ),
                Text(
                  _selectedVehicle != null
                      ? vehicleName
                      : 'No vehicle selected',
                  style:
                      const TextStyle(fontSize: 12, color: AppColors.secondary),
                ),
              ],
            ),
            Row(
              children: [
                _buildCheckboxOption('Send by email', _sendEmail,
                    (v) => setState(() => _sendEmail = v ?? false)),
                const SizedBox(width: 12),
                _buildCheckboxOption('Send by WhatsApp', _sendWhatsApp,
                    (v) => setState(() => _sendWhatsApp = v ?? false)),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_isCalculating)
          const Padding(
            padding: EdgeInsets.only(bottom: 6),
            child:
                LinearProgressIndicator(minHeight: 2, color: AppColors.primary),
          ),

        // The Official Yash Honda Quotation Paper Card
        Expanded(
          child: SingleChildScrollView(
            child: Builder(
              builder: (context) {
                final mg = _selectedVehicle?['modelGroup'];
                final mgName =
                    (mg is Map ? mg['name'] : mg ?? '').toString().toLowerCase();
                final catName = (_selectedVehicle?['category'] ?? '')
                    .toString()
                    .toLowerCase();
                final isBigWing =
                    mgName.contains('big') || catName.contains('big');
                final accentColor = isBigWing
                    ? const Color(0xFFD97706)
                    : const Color(0xFFCC0000);

                return Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.04),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Dealership Title & Official Honda Wing Header
                      Container(
                        padding: isBigWing
                            ? const EdgeInsets.all(14)
                            : EdgeInsets.zero,
                        decoration: isBigWing
                            ? BoxDecoration(
                                color: const Color(0xFF0B0D12),
                                borderRadius: BorderRadius.circular(6),
                              )
                            : null,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Yash Honda',
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w900,
                                      color: isBigWing
                                          ? const Color(0xFFFDE68A)
                                          : const Color(0xFFCC0000),
                                      letterSpacing: -0.5,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    branchAddress,
                                    style: TextStyle(
                                        fontSize: 9,
                                        color: isBigWing
                                            ? const Color(0xFFCBD5E1)
                                            : const Color(0xFF64748B)),
                                  ),
                                  Text(
                                    'GSTIN: $gstin',
                                    style: TextStyle(
                                        fontSize: 9,
                                        color: isBigWing
                                            ? const Color(0xFFCBD5E1)
                                            : const Color(0xFF64748B)),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    isBigWing
                                        ? 'Authorised BigWing Dealer · Pune'
                                        : 'Authorised Dealer · Pune',
                                    style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                        color: isBigWing
                                            ? const Color(0xFFF59E0B)
                                            : const Color(0xFFCC0000)),
                                  ),
                                ],
                              ),
                            ),
                            // Honda Wing Official Dealership Badge
                            _buildQuoteLogo(isBigWing: isBigWing),
                          ],
                        ),
                      ),
                      const Divider(height: 20, color: Color(0xFFE2E8F0)),

                      // Metadata Grid: Quote No, Date, Customer, Mobile
                      Row(
                        children: [
                          Expanded(child: _buildMetaCell('Quote No.', 'Draft')),
                          Expanded(
                              child: _buildMetaCell(
                                  'Date',
                                  DateFormat('dd MMM yyyy')
                                      .format(DateTime.now()))),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                              child: _buildMetaCell('Customer', customerName)),
                          Expanded(
                              child: _buildMetaCell('Mobile', customerMobile)),
                        ],
                      ),
                      const Divider(height: 20, color: Color(0xFFE2E8F0)),

                      // Model, Colour & Purchase Mode
                      Row(
                        children: [
                          Text(
                            _selectedVehicle != null ? vehicleName : '—',
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A)),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Color: ${_selectedColour ?? '—'}',
                            style: const TextStyle(
                                fontSize: 10, color: Color(0xFF64748B)),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Mode: $_purchaseMode',
                            style: const TextStyle(
                                fontSize: 10, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      if (_selectedVehicle == null) ...[
                        Container(
                          margin: const EdgeInsets.symmetric(vertical: 14),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.touch_app_outlined,
                                  size: 20, color: Color(0xFFDC2626)),
                              SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'No vehicle selected',
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF0F172A)),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'Choose a model from the left to calculate real-time on-road prices, road tax, and insurance.',
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: Color(0xFF64748B)),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        // Itemized Price List
                        _buildPriceRow('Ex-showroom',
                            CurrencyFormatter.format(exShowroom)),
                        _buildPriceRow(
                            'Road Tax', CurrencyFormatter.format(roadTax)),
                        if (insurance > 0)
                          _buildPriceRow(
                              'Insurance', CurrencyFormatter.format(insurance)),
                        if (stdAccessories > 0)
                          _buildPriceRow('Standard Accessories',
                              CurrencyFormatter.format(stdAccessories)),

                        // Hypothecation Charge if Finance
                        if (_purchaseMode == 'Finance')
                          _buildPriceRow(
                            'Hypothecation Charge',
                            CurrencyFormatter.format(
                              double.tryParse(
                                      _hypothecationController.text.trim()) ??
                                  500,
                            ),
                          ),
                      ],

                      // Selected Accessories List (always visible even before vehicle pick)
                      ...calcAccessories.map((acc) {
                        final rawAmt = acc['amount'];
                        final amt = rawAmt is num
                            ? rawAmt.toDouble()
                            : (double.tryParse(rawAmt?.toString() ?? '') ??
                                0.0);
                        return _buildPriceRow(acc['name'] ?? 'Accessory',
                            CurrencyFormatter.format(amt));
                      }),

                      const Divider(height: 20, color: Color(0xFFE2E8F0)),

                      // Grand Total
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Grand Total',
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: accentColor),
                          ),
                          Text(
                            CurrencyFormatter.format(grandTotal),
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                                color: accentColor),
                          ),
                        ],
                      ),

                      // Finance Options Box (If Finance selected)
                      if (_purchaseMode == 'Finance') ...[
                        const Divider(height: 20, color: Color(0xFFE2E8F0)),
                        const Text(
                          'Finance Option',
                          style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF1E293B)),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                                child: _buildEmiBox(
                                    'Down Payment',
                                    CurrencyFormatter.format(double.tryParse(
                                            _downPaymentController.text
                                                .trim()) ??
                                        (grandTotal * 0.20)))),
                            Expanded(
                                child: _buildEmiBox(
                                    'EMI · 24m',
                                    CurrencyFormatter.format(double.tryParse(
                                            _emi24Controller.text.trim()) ??
                                        ((grandTotal * 0.80 * 1.12) / 24)))),
                            Expanded(
                                child: _buildEmiBox(
                                    'EMI · 36m',
                                    CurrencyFormatter.format(double.tryParse(
                                            _emi36Controller.text.trim()) ??
                                        ((grandTotal * 0.80 * 1.18) / 36)))),
                            Expanded(
                                child: _buildEmiBox(
                                    'EMI · 48m',
                                    CurrencyFormatter.format(double.tryParse(
                                            _emi48Controller.text.trim()) ??
                                        ((grandTotal * 0.80 * 1.24) / 48)))),
                          ],
                        ),
                      ],

                      // Exchange Details Box (If Exchange selected)
                      if (_exchange != 'no') ...[
                        const Divider(height: 20, color: Color(0xFFE2E8F0)),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFFDE68A)),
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
                                    child: _buildEmiBox(
                                      'Old Vehicle',
                                      _exchangeMakeModelController.text
                                              .trim()
                                              .isEmpty
                                          ? '—'
                                          : _exchangeMakeModelController.text
                                              .trim(),
                                    ),
                                  ),
                                  Expanded(
                                    child: _buildEmiBox(
                                      'Year / Kms / Owners',
                                      '${_exchangeYearController.text.trim().isEmpty ? '—' : _exchangeYearController.text.trim()} · ${_exchangeKmsController.text.trim().isEmpty ? '—' : '${_exchangeKmsController.text.trim()} km'} · $_exchangeOwners',
                                    ),
                                  ),
                                  Expanded(
                                    child: _buildEmiBox(
                                      'Expected ₹',
                                      double.tryParse(
                                                  _exchangeExpectedController
                                                      .text
                                                      .trim()) !=
                                              null
                                          ? CurrencyFormatter.format(
                                              double.parse(
                                                  _exchangeExpectedController
                                                      .text
                                                      .trim()))
                                          : '—',
                                    ),
                                  ),
                                  Expanded(
                                    child: _buildEmiBox(
                                      'Offered ₹',
                                      double.tryParse(_exchangeOfferedController
                                                  .text
                                                  .trim()) !=
                                              null
                                          ? CurrencyFormatter.format(
                                              double.parse(
                                                  _exchangeOfferedController
                                                      .text
                                                      .trim()))
                                          : '—',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],

                      const Divider(height: 20, color: Color(0xFFE2E8F0)),

                      // Payment Section & QR Code
                      const Text(
                        'Payment',
                        style: TextStyle(
                            fontSize: 10,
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
                                _buildBankRow('Bank', bankName),
                                _buildBankRow('Account', accountNo),
                                _buildBankRow('IFSC', ifsc),
                                _buildBankRow('UPI', upiId),
                              ],
                            ),
                          ),
                          // UPI QR Code Card from Company Profile (or dynamic scan & pay QR)
                          _buildQuoteQrCode(upiId, grandTotal),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Prices indicative and subject to change. Insurance as applicable. Delivery subject to availability. Exchange value declared by customer and recorded for reference only. E&OE.',
                        style: TextStyle(
                            fontSize: 8, color: Color(0xFF94A3B8), height: 1.3),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  String _resolveImageUrl(String? path) {
    if (path == null || path.isEmpty) return '';
    if (path.startsWith('data:') ||
        path.startsWith('http://') ||
        path.startsWith('https://')) {
      return path;
    }
    final base = ApiConstants.baseUrl.endsWith('/api')
        ? ApiConstants.baseUrl.substring(0, ApiConstants.baseUrl.length - 4)
        : ApiConstants.baseUrl;
    return '$base${path.startsWith('/') ? '' : '/'}$path';
  }

  Widget _buildBrandingImage(String? url, {required Widget fallback}) {
    if (url == null || url.trim().isEmpty) return fallback;
    final clean = url.trim();
    if (clean.startsWith('data:image')) {
      try {
        final commaIdx = clean.indexOf(',');
        final base64Data =
            commaIdx != -1 ? clean.substring(commaIdx + 1) : clean;
        final bytes = base64Decode(base64Data);
        return Image.memory(
          bytes,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => fallback,
        );
      } catch (_) {
        return fallback;
      }
    }
    return Image.network(
      _resolveImageUrl(clean),
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => fallback,
    );
  }

  Widget _buildQuoteLogo({bool isBigWing = false}) {
    if (isBigWing) {
      return Container(
        constraints: const BoxConstraints(maxHeight: 68, maxWidth: 150),
        alignment: Alignment.centerRight,
        child: Image.asset(
          'assets/honda_bigwing_logo.webp',
          height: 58,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => const HondaWingLogo(),
        ),
      );
    }
    final logoUrl = _settings?['logoUrl']?.toString();
    if (logoUrl != null && logoUrl.isNotEmpty) {
      return Container(
        constraints: const BoxConstraints(maxHeight: 60, maxWidth: 140),
        alignment: Alignment.centerRight,
        child: _buildBrandingImage(logoUrl, fallback: const HondaWingLogo()),
      );
    }
    return const HondaWingLogo();
  }

  Widget _buildQuoteQrCode(String upiId, double grandTotal) {
    final upiQrUrl = _settings?['upiQrUrl']?.toString();
    if (upiQrUrl != null && upiQrUrl.isNotEmpty) {
      return Tooltip(
        message: 'Official dealership UPI QR code for advance payment',
        child: Container(
          width: 58,
          height: 58,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          clipBehavior: Clip.antiAlias,
          child: _buildBrandingImage(
            upiQrUrl,
            fallback: _buildDynamicUpiQr(upiId, grandTotal),
          ),
        ),
      );
    }
    return Tooltip(
      message: 'Scan & Pay via UPI ($upiId)',
      child: Container(
        width: 58,
        height: 58,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: const Color(0xFFCBD5E1)),
        ),
        clipBehavior: Clip.antiAlias,
        child: _buildDynamicUpiQr(upiId, grandTotal),
      ),
    );
  }

  Widget _buildDynamicUpiQr(String upiId, double grandTotal) {
    final qrApiUrl =
        'https://api.qrserver.com/v1/create-qr-code/?size=100x100&data=upi://pay?pa=${Uri.encodeComponent(upiId)}%26pn=Yash%20Honda%26am=$grandTotal';
    return Image.network(
      qrApiUrl,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => const Center(
        child:
            Icon(Icons.qr_code_2_rounded, size: 36, color: Color(0xFF0F172A)),
      ),
    );
  }

  Widget _buildMetaCell(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(fontSize: 9, color: Color(0xFF64748B))),
        const SizedBox(height: 1),
        Text(
          value,
          style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF0F172A)),
        ),
      ],
    );
  }

  Widget _buildPriceRow(String label, String amount) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: const TextStyle(fontSize: 10.5, color: Color(0xFF475569))),
          Text(amount,
              style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0F172A))),
        ],
      ),
    );
  }

  Widget _buildFinancingInput({
    required String label,
    required TextEditingController controller,
    ValueChanged<String>? onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 5),
        TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Color(0xFF0F172A),
          ),
          decoration: InputDecoration(
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            filled: true,
            fillColor: Colors.white,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide:
                  const BorderSide(color: AppColors.primary, width: 1.5),
            ),
          ),
          onChanged: (val) {
            setState(() {});
            onChanged?.call(val);
          },
        ),
      ],
    );
  }

  Widget _buildEmiBox(String label, String amount) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(fontSize: 8.5, color: Color(0xFF64748B))),
        Text(amount,
            style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F172A))),
      ],
    );
  }

  Widget _buildBankRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        children: [
          SizedBox(
              width: 50,
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 9.5, color: Color(0xFF64748B)))),
          Expanded(
              child: Text(value,
                  style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0F172A)))),
        ],
      ),
    );
  }

  Future<void> _showPriceLogsDialog() async {
    List<dynamic> serverLogs = [];
    bool loading = _isEditMode;
    String? errorMsg;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          if (loading) {
            loading = false;
            final enqId = widget.initialEnquiry?['id']?.toString();
            if (enqId != null) {
              ref.read(dioProvider).get('/enquiries/$enqId/price-logs').then((r) {
                if (ctx.mounted && r.data is List) {
                  setDlgState(() => serverLogs = r.data as List);
                }
              }).catchError((e) {
                if (ctx.mounted) {
                  setDlgState(() => errorMsg = 'Could not load price logs');
                }
              });
            }
          }

          // Compare against THIS enquiry's last saved quotation when editing (not global catalog defaults)
          final editQuotes = (widget.initialEnquiry?['quotations'] as List?) ?? [];
          final lastSavedQuote = editQuotes.isNotEmpty && editQuotes.first is Map
              ? Map<String, dynamic>.from(editQuotes.first as Map)
              : null;
          final savedAccPrices = <String, double>{};
          for (final qa in (lastSavedQuote?['accessories'] as List? ?? [])) {
            if (qa is Map) {
              final aid = (qa['accessoryId'] ?? qa['accessory']?['id'])?.toString();
              final amt = double.tryParse(qa['amount']?.toString() ?? '');
              if (aid != null && amt != null) savedAccPrices[aid] = amt;
            }
          }

          final currentUserName =
              ref.read(authStateProvider).user?.name ?? 'Current User';
          final localOverrides = <String>[];
          for (final accId in _selectedAccessoryIds) {
            final acc = _accessories.cast<Map<String, dynamic>?>().firstWhere(
                  (a) => a?['id']?.toString() == accId,
                  orElse: () => null,
                );
            if (acc != null) {
              final defP = _resolveAccessoryPriceForVehicle(
                _selectedVehicle,
                Map<String, dynamic>.from(acc),
              );
              final curP =
                  double.tryParse(_accPriceControllers[accId]?.text.trim() ?? '') ??
                      defP;
              if (_isEditMode && savedAccPrices.containsKey(accId)) {
                final prevSaved = savedAccPrices[accId]!;
                if (curP.round() != prevSaved.round()) {
                  localOverrides.add(
                    '$currentUserName: ${acc['name']} changed from ${CurrencyFormatter.format(prevSaved)} to ${CurrencyFormatter.format(curP)} (unsaved)',
                  );
                }
              } else if (!_isEditMode && defP > 0 && curP.round() != defP.round()) {
                localOverrides.add(
                  '$currentUserName: ${acc['name']} changed from ${CurrencyFormatter.format(defP)} to ${CurrencyFormatter.format(curP)} (unsaved)',
                );
              }
            }
          }

          final enqQuoteNo = lastSavedQuote?['quoteNumber']?.toString() ?? '';
          final enqCustName = _nameController.text.trim();

          final dlgW =
              (MediaQuery.of(ctx).size.width * 0.92).clamp(340.0, 680.0);

          Widget buildChangeRow(Map<String, dynamic> c) {
            final label = (c['label'] ?? 'Item').toString();
            final oldP = (c['oldPrice'] as num?)?.toDouble();
            final newP = (c['newPrice'] as num?)?.toDouble();
            final isGrandTotal = label.toLowerCase().contains('grand total');

            Widget priceBadge;
            if (oldP != null && newP != null) {
              final diff = newP - oldP;
              final isUp = diff > 0;
              final deltaColor = isUp
                  ? const Color(0xFFB45309)
                  : const Color(0xFF15803D);
              final deltaBg = isUp
                  ? const Color(0xFFFEF3C7)
                  : const Color(0xFFDCFCE7);
              priceBadge = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    CurrencyFormatter.format(oldP),
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF94A3B8),
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(Icons.arrow_forward_rounded,
                        size: 13, color: Color(0xFF64748B)),
                  ),
                  Text(
                    CurrencyFormatter.format(newP),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: isGrandTotal
                          ? const Color(0xFFDC2626)
                          : const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: deltaBg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${isUp ? '+' : '-'}${CurrencyFormatter.format(diff.abs())}',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: deltaColor,
                      ),
                    ),
                  ),
                ],
              );
            } else if (oldP == null && newP != null) {
              priceBadge = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDCFCE7),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text('Added',
                        style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF15803D))),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    CurrencyFormatter.format(newP),
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A)),
                  ),
                ],
              );
            } else {
              priceBadge = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text('Removed',
                        style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFDC2626))),
                  ),
                  if (oldP != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      CurrencyFormatter.format(oldP),
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF94A3B8),
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                  ],
                ],
              );
            }

            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              margin: const EdgeInsets.only(top: 6),
              decoration: BoxDecoration(
                color: isGrandTotal
                    ? const Color(0xFFFEF2F2)
                    : Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isGrandTotal
                      ? const Color(0xFFFECACA)
                      : const Color(0xFFE2E8F0),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    isGrandTotal
                        ? Icons.receipt_long_rounded
                        : Icons.tune_rounded,
                    size: 14,
                    color: isGrandTotal
                        ? const Color(0xFFDC2626)
                        : const Color(0xFF64748B),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight:
                            isGrandTotal ? FontWeight.w800 : FontWeight.w600,
                        color: isGrandTotal
                            ? const Color(0xFF991B1B)
                            : const Color(0xFF1E293B),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                  priceBadge,
                ],
              ),
            );
          }

          return Dialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: dlgW,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Dark Slate Header
                  Container(
                    padding: const EdgeInsets.fromLTRB(22, 16, 16, 16),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: const Color(0xFFDC2626),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.history_rounded,
                              color: Colors.white, size: 20),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Price Change Logs',
                                  style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white)),
                              const SizedBox(height: 2),
                              Text(
                                enqQuoteNo.isNotEmpty
                                    ? '${enqCustName.isNotEmpty ? enqCustName : 'Customer'} · #$enqQuoteNo'
                                    : 'Audit trail of accessory, RTO & total overrides',
                                style: const TextStyle(
                                    fontSize: 12, color: Color(0xFFCBD5E1)),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close_rounded,
                              color: Color(0xFF94A3B8), size: 20),
                        ),
                      ],
                    ),
                  ),

                  // Scrollable Body (auto-fits content up to 440px)
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: 140,
                      maxHeight: 440,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                      child: errorMsg != null
                          ? Center(
                              child: Text(errorMsg!,
                                  style: const TextStyle(
                                      color: Color(0xFFDC2626))))
                          : (serverLogs.isEmpty && localOverrides.isEmpty)
                              ? const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 36),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.verified_outlined,
                                          size: 36, color: Color(0xFF94A3B8)),
                                      SizedBox(height: 10),
                                      Text(
                                        'No price overrides recorded for this enquiry.',
                                        style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF475569)),
                                      ),
                                      SizedBox(height: 4),
                                      Text(
                                        'Any accessory, RTO, or quote price changes will appear here.',
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: Color(0xFF94A3B8)),
                                      ),
                                    ],
                                  ),
                                )
                              : ListView(
                                  shrinkWrap: true,
                                  children: [
                                    if (localOverrides.isNotEmpty) ...[
                                      Container(
                                        margin:
                                            const EdgeInsets.only(bottom: 12),
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFFFBEB),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          border: Border.all(
                                              color: const Color(0xFFFDE68A)),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            const Row(
                                              children: [
                                                Icon(Icons.edit_note_rounded,
                                                    size: 16,
                                                    color: Color(0xFFB45309)),
                                                SizedBox(width: 6),
                                                Text('UNSAVED DRAFT CHANGES',
                                                    style: TextStyle(
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color:
                                                            Color(0xFFB45309))),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            ...localOverrides.map((line) =>
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          top: 4),
                                                  child: Text('• $line',
                                                      style: const TextStyle(
                                                          fontSize: 12.5,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: Color(
                                                              0xFF92400E))),
                                                )),
                                          ],
                                        ),
                                      ),
                                    ],
                                    ...serverLogs.map((raw) {
                                      final log =
                                          Map<String, dynamic>.from(raw as Map);
                                      final meta = log['metadata'] is Map
                                          ? Map<String, dynamic>.from(
                                              log['metadata'] as Map)
                                          : <String, dynamic>{};
                                      final changes =
                                          (meta['changes'] as List? ?? const []);
                                      final dt = DateTime.tryParse(
                                              log['createdAt']?.toString() ??
                                                  '')
                                          ?.toLocal();
                                      final dtStr = dt != null
                                          ? DateFormat('dd MMM yyyy, hh:mm a')
                                              .format(dt)
                                          : '';
                                      final quoteNo =
                                          meta['quoteNumber']?.toString() ?? '';
                                      final actorName =
                                          (meta['actorName'] ?? 'Staff')
                                              .toString();
                                      final actorRole =
                                          (meta['actorRole'] ?? 'Rep')
                                              .toString();
                                      final initials = actorName
                                          .trim()
                                          .split(RegExp(r'\s+'))
                                          .where((w) => w.isNotEmpty)
                                          .take(2)
                                          .map((w) => w[0].toUpperCase())
                                          .join();

                                      return Container(
                                        margin:
                                            const EdgeInsets.only(bottom: 12),
                                        padding: const EdgeInsets.all(14),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF8FAFC),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          border: Border.all(
                                              color: const Color(0xFFE2E8F0)),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                CircleAvatar(
                                                  radius: 14,
                                                  backgroundColor:
                                                      const Color(0xFF0F172A),
                                                  child: Text(
                                                    initials.isEmpty
                                                        ? 'S'
                                                        : initials,
                                                    style: const TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: Colors.white),
                                                  ),
                                                ),
                                                const SizedBox(width: 9),
                                                Text(
                                                  actorName,
                                                  style: const TextStyle(
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Color(0xFF0F172A)),
                                                ),
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 7,
                                                      vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        const Color(0xFFEFF6FF),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            10),
                                                  ),
                                                  child: Text(
                                                    actorRole,
                                                    style: const TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color:
                                                            Color(0xFF1D4ED8)),
                                                  ),
                                                ),
                                                if (quoteNo.isNotEmpty) ...[
                                                  const SizedBox(width: 6),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 7,
                                                        vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: Colors.white,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              10),
                                                      border: Border.all(
                                                          color: const Color(
                                                              0xFFE2E8F0)),
                                                    ),
                                                    child: Text(
                                                      '#$quoteNo',
                                                      style: const TextStyle(
                                                          fontSize: 10.5,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: Color(
                                                              0xFF475569)),
                                                    ),
                                                  ),
                                                ],
                                                const Spacer(),
                                                Text(
                                                  dtStr,
                                                  style: const TextStyle(
                                                      fontSize: 11,
                                                      color: Color(0xFF64748B)),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            for (final c in changes)
                                              if (c is Map)
                                                buildChangeRow(
                                                    Map<String, dynamic>.from(
                                                        c)),
                                          ],
                                        ),
                                      );
                                    }),
                                  ],
                                ),
                    ),
                  ),

                  // Footer
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                    decoration: const BoxDecoration(
                      color: Color(0xFFF8FAFC),
                      border: Border(
                        top: BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                    ),
                    child: Row(
                      children: [
                        Text(
                          '${serverLogs.length} saved revision${serverLogs.length == 1 ? '' : 's'}',
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF64748B)),
                        ),
                        const Spacer(),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0F172A),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 10),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Close',
                              style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBottomFooterBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      color: Colors.white,
      child: Row(
        children: [
          OutlinedButton.icon(
            onPressed: _showPriceLogsDialog,
            icon: const Icon(Icons.history_rounded, size: 17),
            label: const Text('Price Logs',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF334155),
              side: const BorderSide(color: Color(0xFFCBD5E1)),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
          ),
          const Spacer(),
          OutlinedButton(
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/dashboard');
              }
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF475569),
              side: const BorderSide(color: Color(0xFFCBD5E1)),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            child: const Text('Cancel',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 12),
          ElevatedButton(
            onPressed: _isSaving ? null : _saveEnquiry,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              elevation: 0,
            ),
            child: _isSaving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        color: Colors.white, strokeWidth: 2))
                : Text(_isEditMode ? 'Save Changes' : '+ Create Enquiry',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Widget _buildInputField({
    required String label,
    required TextEditingController controller,
    required String hint,
    TextInputType keyboardType = TextInputType.text,
    List<TextInputFormatter>? inputFormatters,
    int? maxLength,
    ValueChanged<String>? onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
              fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.ink),
        ),
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: TextField(
            controller: controller,
            keyboardType: keyboardType,
            inputFormatters: inputFormatters,
            maxLength: maxLength,
            onChanged: onChanged,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            decoration: InputDecoration(
              counterText: '',
              hintText: hint,
              hintStyle: const TextStyle(
                  fontSize: 13,
                  color: AppColors.secondary,
                  fontWeight: FontWeight.normal),
              filled: true,
              fillColor: AppColors.background,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: const BorderSide(color: AppColors.primary),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDropdownField<T>({
    required String label,
    required T? value,
    required List<DropdownMenuItem<T>> items,
    required void Function(T?)? onChanged,
    String? hintText,
    bool highlightBorder = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
              fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.ink),
        ),
        const SizedBox(height: 4),
        Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: highlightBorder ? AppColors.brand : AppColors.border,
            ),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: value,
              isExpanded: true,
              hint: hintText != null
                  ? Text(hintText,
                      style: const TextStyle(
                          fontSize: 13, color: AppColors.secondary))
                  : null,
              style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: AppColors.ink),
              items: items,
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExchangeSegment(String id, String label) {
    final isSelected = _exchange == id;
    return InkWell(
      onTap: () => setState(() => _exchange = id),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primary : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSelected ? AppColors.primary : const Color(0xFFCBD5E1),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: isSelected ? Colors.white : const Color(0xFF475569),
          ),
        ),
      ),
    );
  }

  Widget _buildCheckboxOption(
      String label, bool value, void Function(bool?) onChanged) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 16,
          height: 16,
          child: Checkbox(
            value: value,
            activeColor: AppColors.primary,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
            onChanged: onChanged,
          ),
        ),
        const SizedBox(width: 6),
        Text(label,
            style: const TextStyle(
                fontSize: 11,
                color: Color(0xFF334155),
                fontWeight: FontWeight.w500)),
      ],
    );
  }
}

class HondaWingLogo extends StatelessWidget {
  const HondaWingLogo({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        CustomPaint(
          size: const Size(46, 22),
          painter: _HondaWingPainter(),
        ),
        const SizedBox(height: 2),
        const Text(
          'HONDA',
          style: TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w900,
            color: Color(0xFFCC0000),
            letterSpacing: 1.2,
          ),
        ),
      ],
    );
  }
}

class _HondaWingPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFCC0000)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // Feather 1 (Top / longest curved wing feather)
    final p1 = Path();
    p1.moveTo(size.width * 0.1, size.height * 0.95);
    p1.quadraticBezierTo(size.width * 0.5, size.height * 0.35,
        size.width * 0.98, size.height * 0.05);
    p1.quadraticBezierTo(size.width * 0.65, size.height * 0.25,
        size.width * 0.35, size.height * 0.65);
    p1.close();
    canvas.drawPath(p1, paint);

    // Feather 2 (Middle curved feather)
    final p2 = Path();
    p2.moveTo(size.width * 0.05, size.height * 0.95);
    p2.quadraticBezierTo(size.width * 0.45, size.height * 0.55,
        size.width * 0.85, size.height * 0.28);
    p2.quadraticBezierTo(size.width * 0.55, size.height * 0.45,
        size.width * 0.25, size.height * 0.78);
    p2.close();
    canvas.drawPath(p2, paint);

    // Feather 3 (Bottom curved feather)
    final p3 = Path();
    p3.moveTo(0, size.height * 0.95);
    p3.quadraticBezierTo(size.width * 0.35, size.height * 0.75,
        size.width * 0.70, size.height * 0.52);
    p3.quadraticBezierTo(size.width * 0.45, size.height * 0.65,
        size.width * 0.15, size.height * 0.90);
    p3.close();
    canvas.drawPath(p3, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

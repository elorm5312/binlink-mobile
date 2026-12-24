import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../../core/design_system/collector_design_system.dart';
import '../../../core/network/socket_service.dart';
import '../../../core/services/maps_launcher.dart';
import '../../../shared/components/binlink_map.dart';
import '../../../shared/components/refresh_action.dart';
import '../../../shared/components/slide_to_confirm.dart';
import '../../../shared/screens/call_screen.dart';
import '../../../shared/screens/chat_screen.dart';
import '../providers/collector_provider.dart';
import 'package:binlink_mobile/core/utils/json_num.dart';
import 'awaiting_payment_screen.dart';

class ActivePickupScreen extends StatefulWidget {
  const ActivePickupScreen({super.key, this.booking = const {}});
  final Map<String, dynamic> booking;

  @override
  State<ActivePickupScreen> createState() => _ActivePickupScreenState();
}

class _ActivePickupScreenState extends State<ActivePickupScreen> {
  late String _status = widget.booking['status'] as String? ?? 'ACCEPTED';
  // Weight capture removed — no weighing scale is used in the field.

  Timer? _poll;
  bool _closing = false;

  String? get _bookingId => widget.booking['id'] as String?;

  /// A job still on offer, opened from the Jobs tab to look at.
  bool get _isMine =>
      widget.booking['collectorId'] != null && !const ['PENDING', 'SEARCHING'].contains(_status);
  bool get _isOver => const ['COMPLETED', 'CANCELLED'].contains(_status);

  @override
  void initState() {
    super.initState();
    final id = _bookingId;
    if (id == null || !_isMine || _isOver) return;
    SocketService.joinBookingRoom(id);
    // Backup for the live feed: the price, a cancellation or a change made by
    // support shows here within 10 s even if the live update never arrives.
    _poll = Timer.periodic(const Duration(seconds: 10), (_) => _sync());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<bool> _sync() async {
    final id = _bookingId;
    if (id == null || !mounted || _isOver) return true;
    return context.read<CollectorProvider>().syncPickup(id);
  }

  Future<bool> _refresh() async {
    await SocketService.reconnect();
    return _sync();
  }

  /// The household or support ended this pickup: say so, then leave.
  Future<void> _closeCancelled() async {
    if (_closing) return;
    _closing = true;
    _poll?.cancel();
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: CollectorColors.charcoal,
        title: Text('Pickup cancelled', style: CollectorType.title),
        content: Text('This pickup is no longer yours. You can take a new job.', style: CollectorType.caption),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))],
      ),
    );
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  void _openAwaitingPayment({bool replace = false}) {
    final route = MaterialPageRoute<void>(
      builder: (_) => AwaitingPaymentScreen(
        bookingId: _bookingId!,
        amount: jsonDouble(
            context.read<CollectorProvider>().pickupById(_bookingId)?['totalAmount'] ?? widget.booking['totalAmount']),
      ),
    );
    if (replace) {
      Navigator.of(context).pushReplacement(route);
    } else {
      Navigator.of(context).push(route);
    }
  }

  Widget _negBanner(String text, Color color) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: color.withAlpha(28),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withAlpha(90)),
        ),
        child: Text(text, style: CollectorType.caption.copyWith(color: color, fontWeight: FontWeight.w700)),
      );
  final _picker = ImagePicker();
  final Set<String> _uploadedPhotos = {};
  String? _photoError;
  bool _photoLoading = false;
  bool _reportingException = false;

  bool get _isNegotiated => widget.booking['pricingMode'] == 'NEGOTIATED';

  /// All photos the household attached to the request (bulky-item photos and/or
  /// a general waste photo), so the collector can see the load before arriving.
  List<String> get _customerPhotos {
    final list = ((widget.booking['bulkyPhotos'] as List?) ?? const [])
        .whereType<String>()
        .toList();
    final waste = widget.booking['wastePhotoUrl'] as String?;
    if (waste != null && waste.isNotEmpty && !list.contains(waste)) list.add(waste);
    return list;
  }

  bool get _enRoute => const ['ACCEPTED', 'ASSIGNED', 'ON_THE_WAY', 'EN_ROUTE'].contains(_status);

  void _viewPhoto(String url) {
    showDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(12),
        child: InteractiveViewer(
          child: Image.network(url,
              errorBuilder: (_, __, ___) => Container(
                  height: 200, color: CollectorColors.charcoal,
                  child: Icon(PhosphorIcons.imageBroken(), color: CollectorColors.white))),
        ),
      ),
    );
  }

  /// Opens external Google Maps turn-by-turn navigation to the pickup.
  Future<void> _launchNavigation() async {
    final lat = jsonDouble(widget.booking['pickupLat']);
    final lng = jsonDouble(widget.booking['pickupLng']);
    if (lat == null || lng == null) return;
    final ok = await MapsLauncher.navigateTo(lat, lng,
        label: widget.booking['pickupAddress'] as String?);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open Google Maps. Is it installed?')),
      );
    }
  }

  /// Asks the collector for the price agreed with the household. Returns null
  /// if cancelled.
  void _openChat() {
    final bookingId = widget.booking['id'] as String?;
    if (bookingId == null) return;
    final household = widget.booking['household'] as Map<String, dynamic>?;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ChatScreen(
        bookingId: bookingId,
        peerName: household?['fullName'] as String? ?? 'Customer',
      ),
    ));
  }

  String? get _customerPhone {
    final household = widget.booking['household'] as Map<String, dynamic>?;
    final p = household?['phone'] as String?;
    return (p != null && p.trim().isNotEmpty) ? p : null;
  }

  String get _customerName =>
      (widget.booking['household'] as Map<String, dynamic>?)?['fullName'] as String? ?? 'Customer';

  Future<void> _callCustomer() => showCallOptions(
        context,
        bookingId: widget.booking['id'] as String?,
        peerName: _customerName,
        peerPhone: _customerPhone,
      );

  Future<void> _confirmNoShow(CollectorProvider provider) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: CollectorColors.charcoal,
        title: Text('Report no-show?', style: CollectorType.title),
        content: Text('Confirm the customer was not available. The pickup will be closed and nobody is charged.',
            style: CollectorType.caption),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: CollectorColors.warning),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Report'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final bookingId = _bookingId;
    if (bookingId == null) return;
    _closing = true; // our own cancellation needs no "was cancelled" message
    final ok = await provider.reportNoShow(bookingId);
    if (!ok) _closing = false;
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(ok ? 'No-show reported. The pickup is closed.' : (provider.error ?? 'Could not report the no-show.'))));
    if (ok) navigator.maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final lat = jsonDouble(widget.booking['pickupLat']);
    final lng = jsonDouble(widget.booking['pickupLng']);
    // Watch so the screen rebuilds when the customer sends a negotiated price.
    final provider = context.watch<CollectorProvider>();
    final bookingId = widget.booking['id'] as String?;
    // Live negotiation fields come from the provider's active pickup; fall back
    // to the static booking copy for everything else.
    final live = provider.pickupById(bookingId) ?? widget.booking;
    _status = live['status'] as String? ?? _status;
    if (_status == 'CANCELLED' && _isMine && !_closing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _closeCancelled();
      });
    }
    final negStatus = (live['negotiatedStatus'] ?? widget.booking['negotiatedStatus']) as String?;
    final negProposal = jsonDouble(live['negotiatedProposal'] ?? widget.booking['negotiatedProposal']);
    final negAgreed = jsonDouble(live['negotiatedAmount'] ?? widget.booking['negotiatedAmount']);
    final priceAgreed = !_isNegotiated || negStatus == 'CONFIRMED';
    return Scaffold(
      backgroundColor: CollectorColors.dark,
      body: Stack(children: [
        if (lat != null && lng != null)
          Positioned.fill(child: BinLinkMap(initialPosition: ll.LatLng(lat, lng), pickupPosition: ll.LatLng(lat, lng), isNavigating: true, myLocationEnabled: true))
        else
          Positioned.fill(
            child: Center(
              child: CPanel(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Image.asset('assets/collector_assets/errors/location_permission.png', height: 180, fit: BoxFit.contain),
                  const SizedBox(height: 12),
                  Text('Route unavailable', style: CollectorType.title),
                  const SizedBox(height: 8),
                  Text('Pickup coordinates are missing for this job.', textAlign: TextAlign.center, style: CollectorType.caption),
                ]),
              ),
            ),
          ),
        Positioned(
          top: MediaQuery.paddingOf(context).top + 14,
          left: 16,
          right: 16,
          child: CPanel(child: Row(children: [
            IconButton(onPressed: () => Navigator.maybePop(context), icon: CIcon('route', color: CollectorColors.white)),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_status.replaceAll('_', ' '), maxLines: 1, overflow: TextOverflow.ellipsis, style: CollectorType.title),
              Text(widget.booking['pickupAddress'] as String? ?? 'Active pickup route', maxLines: 1, overflow: TextOverflow.ellipsis, style: CollectorType.caption),
            ])),
            RefreshAction(onRefresh: _refresh, color: CollectorColors.white, size: 22),
            IconButton(
              onPressed: _launchNavigation,
              icon: Icon(PhosphorIcons.navigationArrow(), color: CollectorColors.white),
            ),
          ])),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 24,
          child: CPanel(
            // Scrolls on short screens instead of covering the bar at the top.
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height - MediaQuery.paddingOf(context).top - 190,
              ),
              child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
              SvgPicture.asset(_assetForStatus(_status), height: _isNegotiated ? 72 : 120),
              const SizedBox(height: 10),
              Text(_etaText, style: CollectorType.hero),
              Text('Navigation, proof capture, and completion', style: CollectorType.caption),
              const SizedBox(height: 12),
              // Who you're collecting from — with quick call + message.
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: CollectorColors.dark,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: CollectorColors.green.withAlpha(36),
                    child: Icon(PhosphorIcons.user(), color: CollectorColors.green, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_customerName, maxLines: 1, overflow: TextOverflow.ellipsis, style: CollectorType.section),
                    Text(_customerPhone ?? 'No phone provided', style: CollectorType.caption),
                  ])),
                  IconButton(
                    onPressed: _callCustomer,
                    icon: Icon(PhosphorIcons.phoneCall(PhosphorIconsStyle.fill),
                        color: _customerPhone == null ? CollectorColors.gray : CollectorColors.green),
                  ),
                  IconButton(
                    onPressed: _openChat,
                    icon: Icon(PhosphorIcons.chatCircleDots(PhosphorIconsStyle.fill), color: CollectorColors.white),
                  ),
                ]),
              ),
              if (_isNegotiated) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: CollectorColors.green.withAlpha(28),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(PhosphorIcons.handshake(), color: CollectorColors.green, size: 16),
                    const SizedBox(width: 8),
                    Flexible(child: Text('Negotiate the price with the customer on arrival',
                        style: CollectorType.caption.copyWith(color: CollectorColors.green, fontWeight: FontWeight.w700))),
                  ]),
                ),
              ],
              if (_customerPhotos.isNotEmpty) ...[
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text("Customer's photo${_customerPhotos.length > 1 ? 's' : ''} — tap to view",
                      style: CollectorType.caption.copyWith(fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 96,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _customerPhotos.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (_, i) => GestureDetector(
                      onTap: () => _viewPhoto(_customerPhotos[i]),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.network(_customerPhotos[i], width: 120, height: 96, fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(width: 120, height: 96, color: CollectorColors.charcoal,
                                child: Icon(PhosphorIcons.imageBroken(), color: CollectorColors.white, size: 22))),
                      ),
                    ),
                  ),
                ),
              ],
              if (_photoError != null) ...[
                const SizedBox(height: 10),
                Text(_photoError!, style: CollectorType.caption.copyWith(color: CollectorColors.red)),
              ],
              const SizedBox(height: 16),
              // Negotiated pricing: the customer enters the price you told them;
              // you APPROVE it here before collecting.
              if (_isNegotiated && (_status == 'ARRIVED' || _status == 'COLLECTING')) ...[
                Builder(builder: (_) {
                  if (negStatus == 'CONFIRMED' && negAgreed != null) {
                    return _negBanner('Price agreed: GHS ${negAgreed.toStringAsFixed(2)}', CollectorColors.green);
                  }
                  if (negStatus == 'PROPOSED' && negProposal != null) {
                    // Customer sent a price — approve or reject.
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _negBanner('Customer says GHS ${negProposal.toStringAsFixed(2)}', CollectorColors.warning),
                      const SizedBox(height: 8),
                      Row(children: [
                        Expanded(child: CButton(
                          label: 'APPROVE', icon: 'navigation',
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final cp = context.read<CollectorProvider>();
                            final ok = await cp.approveNegotiation(bookingId!, accept: true);
                            if (!ok) messenger.showSnackBar(SnackBar(content: Text(cp.error ?? 'Could not approve')));
                          },
                        )),
                        const SizedBox(width: 10),
                        Expanded(child: CButton(
                          label: 'REJECT', icon: 'help', secondary: true,
                          onPressed: () => context.read<CollectorProvider>().approveNegotiation(bookingId!, accept: false),
                        )),
                      ]),
                    ]);
                  }
                  // No price yet — ask the customer to enter the agreed amount.
                  return _negBanner('Tell the customer the price — they enter it in their app', CollectorColors.warning);
                }),
                const SizedBox(height: 10),
              ],
              // The two one-way on-site actions (Arrived, Collected) use a
              // slide-to-confirm; starting navigation stays a normal button.
              Builder(builder: (_) {
                if (!_isMine) {
                  return _negBanner('Go online on the Map tab to be offered this job', CollectorColors.gray);
                }
                if (_status == 'CANCELLED') return _negBanner('Pickup cancelled', CollectorColors.gray);
                if (_status == 'COMPLETED') return _negBanner('Pickup completed', CollectorColors.green);
                if (_status == 'COLLECTED') {
                  return CButton(label: 'WAITING FOR PAYMENT', icon: 'wallet', onPressed: _openAwaitingPayment);
                }
                final action = _nextAction(_status);
                // Negotiated pickup can't be collected until the price is agreed.
                if (action == 'collected' && !priceAgreed) {
                  return _negBanner('Approve the price above before you can collect', CollectorColors.gray);
                }
                if (action == 'arrived' || action == 'collected') {
                  // A new key per step: without it the finished "arrived" slider
                  // was reused for "collected" and could not be moved.
                  return SlideToConfirm(
                    key: ValueKey(action),
                    label: _nextLabel(_status),
                    icon: action == 'arrived' ? Icons.location_on : Icons.inventory_2,
                    onConfirmed: () => _advanceStatus(),
                  );
                }
                return CButton(
                  label: _nextLabel(_status),
                  icon: 'navigation',
                  onPressed: () => _advanceStatus(),
                );
              }),
              if (_enRoute) ...[
                const SizedBox(height: 10),
                CButton(label: 'OPEN GOOGLE MAPS', icon: 'navigation', secondary: true, onPressed: _launchNavigation),
              ],
              if (_status == 'ARRIVED') ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => _confirmNoShow(provider),
                  child: Text('Customer didn\'t show up?',
                      style: CollectorType.caption.copyWith(color: CollectorColors.warning, fontWeight: FontWeight.w700)),
                ),
              ],
              if (_isMine && !_isOver) ...[
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: CButton(label: _uploadedPhotos.contains('BEFORE') ? 'BEFORE SAVED' : 'BEFORE PHOTO', icon: 'before_photo', secondary: true, loading: _photoLoading, onPressed: () => _capturePhoto(provider, 'BEFORE'))),
                const SizedBox(width: 10),
                Expanded(child: CButton(label: _uploadedPhotos.contains('AFTER') ? 'AFTER SAVED' : 'AFTER PHOTO', icon: 'after_photo', secondary: true, loading: _photoLoading, onPressed: () => _capturePhoto(provider, 'AFTER'))),
              ]),
              const SizedBox(height: 10),
              CButton(label: 'REPORT ISSUE', icon: 'help', secondary: true, loading: _reportingException, onPressed: () => _reportException(provider)),
              ],
            ])),
            ),
          ),
        ),
      ]),
    );
  }

  String get _etaText {
    final raw = widget.booking['etaMinutes'] ?? widget.booking['eta'] ?? widget.booking['estimatedMinutes'];
    final minutes = raw is num ? raw.round() : int.tryParse(raw?.toString() ?? '');
    if (minutes == null || minutes <= 0) return 'ETA pending';
    return '$minutes min';
  }

  Future<void> _capturePhoto(CollectorProvider provider, String type) async {
    final bookingId = widget.booking['id'] as String?;
    if (bookingId == null) {
      setState(() => _photoError = 'Cannot upload photo without a booking id.');
      return;
    }
    setState(() {
      _photoLoading = true;
      _photoError = null;
    });
    try {
      final image = await _picker.pickImage(source: ImageSource.camera, imageQuality: 82, maxWidth: 1600);
      if (image == null) return;
      final url = await provider.uploadPhoto(bookingId, type, image.path);
      if (url == null) {
        setState(() => _photoError = 'Photo upload failed. Try again with a stronger connection.');
      } else {
        setState(() => _uploadedPhotos.add(type));
      }
    } catch (_) {
      setState(() => _photoError = 'Camera or upload failed. Check permissions and retry.');
    } finally {
      if (mounted) setState(() => _photoLoading = false);
    }
  }

  String _assetForStatus(String s) {
    if (s == 'ARRIVED') return 'assets/collector_assets/workflow/arrived.svg';
    if (s == 'COLLECTING') return 'assets/collector_assets/workflow/weight_capture.svg';
    if (s == 'COLLECTED') return 'assets/collector_assets/workflow/complete_job.svg';
    return 'assets/collector_assets/workflow/navigation.svg';
  }

  String _nextLabel(String s) {
    if (s == 'ACCEPTED' || s == 'ASSIGNED') return 'START NAVIGATION';
    if (s == 'ON_THE_WAY' || s == 'EN_ROUTE') return 'Slide to mark arrived';
    if (s == 'ARRIVED' || s == 'COLLECTING') return 'Slide — waste collected';
    return 'Waiting for payment';
  }

  String _nextAction(String s) {
    if (s == 'ACCEPTED' || s == 'ASSIGNED') return 'on-the-way';
    if (s == 'ON_THE_WAY' || s == 'EN_ROUTE') return 'arrived';
    // ARRIVED / COLLECTING → "collected". The household then pays, which
    // auto-closes the pickup; the collector never marks "complete" directly.
    return 'collected';
  }

  String _nextStatus(String s) {
    if (s == 'ACCEPTED' || s == 'ASSIGNED') return 'ON_THE_WAY';
    if (s == 'ON_THE_WAY' || s == 'EN_ROUTE') return 'ARRIVED';
    return 'COLLECTED';
  }

  /// Advance the pickup one step. Returns true on success (used by both the
  /// navigation button and the slide-to-confirm). After COLLECTED the collector
  /// waits on the AwaitingPaymentScreen for the household to pay.
  Future<bool> _advanceStatus() async {
    final provider = context.read<CollectorProvider>();
    final messenger = ScaffoldMessenger.of(context);
    // Worked out before the request: the screen rebuilds with the new status
    // while we wait for it.
    final action = _nextAction(_status);
    final nextStatus = _nextStatus(_status);
    final bookingId = widget.booking['id'] as String?;
    if (bookingId == null) return false;

    final ok = await provider.updateStatus(bookingId, action);
    if (!mounted) return ok;
    if (!ok) {
      messenger.showSnackBar(
        SnackBar(content: Text(provider.error ?? 'Could not update status. Try again.')),
      );
      final serverStatus = provider.statusForBooking(bookingId);
      if (serverStatus != null && serverStatus != _status) {
        setState(() => _status = serverStatus);
      }
      return false;
    }

    setState(() => _status = nextStatus);
    if (action == 'on-the-way' || action == 'en-route') {
      await _launchNavigation();
    }
    if (nextStatus == 'COLLECTED') {
      // Waste collected — wait on site until the household pays (which completes it).
      _openAwaitingPayment(replace: true);
    }
    return true;
  }

  Future<void> _reportException(CollectorProvider provider) async {
    final bookingId = widget.booking['id'] as String?;
    if (bookingId == null) {
      setState(() => _photoError = 'Cannot report an exception without a booking id.');
      return;
    }

    final note = TextEditingController();
    String reason = 'GATE_LOCKED';
    String? photoUrl;
    String? validationError;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (_, setDialogState) => AlertDialog(
          backgroundColor: CollectorColors.charcoal,
          title: Text('Report exception', style: CollectorType.title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: reason,
                dropdownColor: CollectorColors.charcoal,
                items: const [
                  DropdownMenuItem(value: 'GATE_LOCKED', child: Text('Gate Locked')),
                  DropdownMenuItem(value: 'HAZARDOUS_WASTE', child: Text('Hazardous Waste')),
                  DropdownMenuItem(value: 'CUSTOMER_NOT_HOME', child: Text('Customer Not Home')),
                  DropdownMenuItem(value: 'OVERFILLED_LOAD', child: Text('Overfilled Load')),
                ],
                onChanged: (value) {
                  if (value != null) setDialogState(() => reason = value);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: note,
                minLines: 3,
                maxLines: 5,
                onChanged: (_) {
                  if (validationError != null && note.text.trim().isNotEmpty) {
                    setDialogState(() => validationError = null);
                  }
                },
                decoration: const InputDecoration(labelText: 'Note'),
              ),
              const SizedBox(height: 12),
              CButton(
                label: photoUrl == null ? 'CAPTURE EXCEPTION PHOTO' : 'PHOTO CAPTURED',
                icon: 'camera',
                secondary: true,
                onPressed: () async {
                  final image = await _picker.pickImage(source: ImageSource.camera, imageQuality: 82, maxWidth: 1600);
                  if (image == null) return;
                  final uploaded = await provider.uploadPhoto(bookingId, 'EXCEPTION', image.path);
                  if (uploaded != null) {
                    setDialogState(() {
                      photoUrl = uploaded;
                      validationError = null;
                    });
                  }
                },
              ),
              if (validationError != null) ...[
                const SizedBox(height: 12),
                Text(
                  validationError!,
                  style: CollectorType.caption.copyWith(color: CollectorColors.red),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            TextButton(
              onPressed: () {
                if (note.text.trim().isEmpty) {
                  setDialogState(() => validationError = 'Please enter a note.');
                  return;
                }
                if (photoUrl == null) {
                  setDialogState(() => validationError = 'Please attach a photo.');
                  return;
                }
                setDialogState(() => validationError = null);
                Navigator.pop(dialogContext, true);
              },
              child: const Text('Submit'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || photoUrl == null) return;

    setState(() {
      _reportingException = true;
      _photoError = null;
    });
    try {
      final ok = await provider.reportException(bookingId, reason, note.text.trim(), photoUrl: photoUrl);
      if (ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Exception reported to the household.')),
        );
      } else if (!ok && mounted) {
        setState(() => _photoError = 'Exception report failed. Please retry.');
      }
    } catch (_) {
      if (mounted) setState(() => _photoError = 'Exception report failed. Please retry.');
    } finally {
      if (mounted) setState(() => _reportingException = false);
    }
  }
}

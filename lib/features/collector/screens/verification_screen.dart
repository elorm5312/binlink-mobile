import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../../core/design_system/collector_design_system.dart';
import '../../../shared/components/refresh_action.dart';
import '../../auth/providers/auth_provider.dart';
import '../providers/collector_provider.dart';

/// Shows whether the collector's account is approved. The BinLink team checks
/// documents in person; nothing is uploaded here.
class VerificationScreen extends StatefulWidget {
  const VerificationScreen({super.key});

  @override
  State<VerificationScreen> createState() => _VerificationScreenState();
}

class _VerificationScreenState extends State<VerificationScreen> {
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<bool> _load() async {
    final auth = context.read<AuthProvider>();
    await context.read<CollectorProvider>().loadKyc();
    await auth.refreshProfile();
    if (mounted) setState(() => _loading = false);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final approved = context.watch<AuthProvider>().user?.status == 'ACTIVE';
    return Scaffold(
      backgroundColor: CollectorColors.dark,
      appBar: AppBar(
        backgroundColor: CollectorColors.dark,
        foregroundColor: CollectorColors.white,
        elevation: 0,
        title: Text('Verification', style: CollectorType.title),
        actions: [RefreshAction(onRefresh: _load, color: CollectorColors.white)],
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: CollectorColors.green))
          : ListView(padding: const EdgeInsets.all(20), children: [
              CPanel(
                child: Column(children: [
                  const SizedBox(height: 10),
                  Icon(
                    approved
                        ? PhosphorIcons.checkCircle(PhosphorIconsStyle.fill)
                        : PhosphorIcons.identificationCard(PhosphorIconsStyle.fill),
                    size: 64,
                    color: approved ? CollectorColors.success : CollectorColors.warning,
                  ),
                  const SizedBox(height: 16),
                  Text(approved ? 'You\'re verified' : 'Waiting for approval',
                      style: CollectorType.title, textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  Text(
                    approved
                        ? 'Your account is approved. Head back and tap GO ONLINE to start receiving pickups.'
                        : 'The BinLink team verifies every collector in person before their first pickup. '
                            'Contact support from your Profile to arrange it. '
                            'Once you are approved, tap refresh here.',
                    style: CollectorType.caption,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                ]),
              ),
            ]),
    );
  }
}

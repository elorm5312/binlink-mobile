import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The refresh button used across both apps: reconnects the live feed and
/// reloads everything, so nobody has to close and reopen the app.
///
/// [onRefresh] returns false when the reload failed (no internet, server down).
class RefreshAction extends StatefulWidget {
  const RefreshAction({
    super.key,
    required this.onRefresh,
    required this.color,
    this.size = 24,
  });

  final Future<bool> Function() onRefresh;
  final Color color;
  final double size;

  @override
  State<RefreshAction> createState() => _RefreshActionState();
}

class _RefreshActionState extends State<RefreshAction> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy) return;
    setState(() => _busy = true);
    HapticFeedback.selectionClick();
    final messenger = ScaffoldMessenger.maybeOf(context);
    bool ok;
    try {
      ok = await widget.onRefresh();
    } catch (_) {
      ok = false;
    }
    if (mounted) setState(() => _busy = false);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(ok ? 'Up to date' : 'Could not refresh. Check your internet and try again.'),
        duration: Duration(seconds: ok ? 1 : 3),
      ));
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Refresh',
      onPressed: _busy ? null : _run,
      icon: _busy
          ? SizedBox(
              width: widget.size - 4,
              height: widget.size - 4,
              child: CircularProgressIndicator(strokeWidth: 2, color: widget.color),
            )
          : Icon(Icons.refresh_rounded, color: widget.color, size: widget.size),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';

import 'theme.dart';

/// A floating, slide-in toast that appears just below the status bar.
///
/// Shows with a smooth `easeOutCubic` animation starting from 8dp below the
/// padding top inset. Dismisses automatically after 2.5 s or via tap on an
/// optional action button. One overlay entry per call; duplicates simply start
/// their own timer (for simplicity this is not queued).
void showToast(BuildContext context, String message, {SnackBarAction? action}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();

  messenger.showSnackBar(
    SnackBar(
      content: Row(
        children: [
          Expanded(
            child: Text(message,
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
          ),
          if (action != null) ...[
            const SizedBox(width: 8),
            ActionButton(action: action),
          ],
        ],
      ),
      backgroundColor: Colors.grey[900]!,
      duration: const Duration(milliseconds: 2500),
      // The toast is the same width as a task card and keeps 10dp off the bottom
      // edge instead of sitting flush against it.
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.card),
      // No shadow: the toast sits on a flat page, a drop shadow only makes it
      // look like it belongs to another layer.
      elevation: 0,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
  );
}

class ActionButton extends StatelessWidget {
  final SnackBarAction action;

  const ActionButton({required this.action});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        action.onPressed.call();
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
      },
      borderRadius: AppRadius.card,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Text(
          action.label,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: Color(0xFFBB86FC),
          ),
        ),
      ),
    );
  }
}

/// Show a floating toast centered near the top of the screen with smooth slide-in/out animation.
///
/// Positioned at `MediaQuery.padding.top + 8` so it sits just below the status bar.
void showToastOverlay(BuildContext context, String message,
    {SnackBarAction? action}) {
  final overlayState = Overlay.of(context);
  late OverlayEntry entry;
  var disposed = false;

  entry = OverlayEntry(
    builder: (_) => _ToastWidget(
      message: message,
      action: action,
      onDismissed: () {
        if (!disposed) {
          disposed = true;
          entry.remove();
        }
      },
    ),
  );

  overlayState.insert(entry);

  // 有撤回按钮时多留一点时间：两秒半根本来不及反应，撤回就等于没有。
  Timer(Duration(milliseconds: action == null ? 2500 : 5000), () {
    if (!disposed) {
      disposed = true;
      try {
        entry.remove();
      } catch (_) {}
    }
  });
}

/// The animated widget rendered inside the overlay.
class _ToastWidget extends StatefulWidget {
  final String message;
  final SnackBarAction? action;
  final VoidCallback onDismissed;

  const _ToastWidget({
    required this.message,
    this.action,
    required this.onDismissed,
  });

  @override
  State<_ToastWidget> createState() => _ToastWidgetState();
}

class _ToastWidgetState extends State<_ToastWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _slideAnimation;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 400),
    );

    _slideAnimation = Tween<double>(begin: -1, end: 0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
    );

    _fadeAnimation = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
    );

    // Animate in immediately
    _controller.forward();

    // Schedule hide after timeout — handled by external timer, but we still want the dismiss animation
    // The outer Timer will call entry.remove() which triggers dispose
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 16,
      right: 16,
      top: MediaQuery.of(context).padding.top + 8,
      child: FadeTransition(
        opacity: _fadeAnimation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, -1),
            end: Offset.zero,
          ).animate(_slideAnimation),
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                // 用应用自己的配色：深色模式下是浅底深字、浅色模式下是深底
                // 浅字，两种模式都看得清（以前写死白字，浅色底上几乎看不见）。
                color: AppColors.ink,
                borderRadius: AppRadius.card,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Expanded(
                    child: Text(
                      widget.message,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: AppColors.page,
                      ),
                    ),
                  ),
                  if (widget.action != null)
                    InkWell(
                      onTap: () {
                        widget.action!.onPressed();
                        ScaffoldMessenger.of(context).hideCurrentSnackBar();
                      },
                      borderRadius: AppRadius.card,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 4),
                        child: Text(
                          widget.action!.label,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: AppColors.page,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Extension method for easier usage from any BuildContext
extension BuildContextExtension on BuildContext {
  /// Convenience method to show toast from any BuildContext
  void showToast(String message, {SnackBarAction? action}) {
    showToastOverlay(this, message, action: action);
  }
}

import 'package:flutter/material.dart';

/// Guarantees that only one task card is swiped open at a time.
///
/// A card claims the slot when a horizontal drag starts. Any other card holding
/// the slot is told through [active] and closes itself, so the list can never end
/// up with two rows peeled back — which used to happen when a finger slid across
/// two cards in one gesture.
///
/// A `ValueNotifier` rather than a provider: the cards only rebuild when the
/// owner actually changes, and there is exactly one piece of state.
class SwipeCoordinator {
  SwipeCoordinator._();

  /// Id of the task whose card currently owns the swipe, or null.
  static final ValueNotifier<Object?> active = ValueNotifier<Object?>(null);

  /// Claim the swipe for [id]. The previous owner closes on its own.
  static void claim(Object? id) {
    if (active.value != id) active.value = id;
  }

  /// Give the slot back, but only if [id] still holds it — a card that was
  /// already replaced must not clear the new owner.
  static void release(Object? id) {
    if (active.value == id) active.value = null;
  }
}

/// Puts every swiped-open card back as soon as the list starts moving.
///
/// Without this a revealed row stays peeled back while the user scrolls away from
/// it, leaving a card that looks stuck when it comes back into view.
class SwipeResetOnScroll extends StatelessWidget {
  const SwipeResetOnScroll({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollStartNotification>(
      onNotification: (_) {
        SwipeCoordinator.active.value = null;
        return false;
      },
      child: child,
    );
  }
}

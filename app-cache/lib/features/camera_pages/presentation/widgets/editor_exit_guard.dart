import 'package:century_ai/core/constants/colors.dart';
import 'package:flutter/material.dart';

class EditorExitGuard extends StatelessWidget {
  const EditorExitGuard({
    super.key,
    required this.hasActivity,
    required this.child,
  });

  final bool hasActivity;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    return PopScope<Object?>(
      canPop: !hasActivity,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || !hasActivity || route?.isCurrent != true) return;
        final exit = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            backgroundColor: TColors.pureWhite,
            surfaceTintColor: Colors.transparent,
            title: const Text('Exit image editor?'),
            content: const Text('Unsaved changes will be lost.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text(
                  'Exit',
                  style: TextStyle(color: TColors.vividRed),
                ),
              ),
            ],
          ),
        );
        if (exit == true && context.mounted && route?.isCurrent == true) {
          Navigator.of(context).pop(result);
        }
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          // iOS disables the edge swipe when PopScope blocks navigation.
          const PositionedDirectional(
            top: 8,
            start: 8,
            child: Material(
              color: Colors.black45,
              shape: CircleBorder(),
              child: BackButton(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

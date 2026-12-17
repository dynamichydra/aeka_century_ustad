import 'package:century_ai/core/constants/colors.dart';
import 'package:century_ai/core/constants/final_save_credits.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';

class CreditUsageButton extends StatelessWidget {
  const CreditUsageButton({
    super.key,
    required this.used,
    required this.size,
    this.total,
    this.resetsOn,
  });

  final int? used;
  final int? total;
  final DateTime? resetsOn;
  final double size;

  @override
  Widget build(BuildContext context) {
    final limit = (total != null && total! > 0)
        ? total!
        : FinalSaveCredits.limit;
    final usedCoins = used?.clamp(0, limit);
    final remaining = usedCoins == null ? null : limit - usedCoins;
    final description = remaining == null
        ? 'Monthly credits'
        : '$remaining of $limit monthly credits remaining';

    return Tooltip(
      message: description,
      child: ElevatedButton(
        onPressed: () => showCreditUsageDialog(
          context,
          used,
          total: total,
          resetsOn: resetsOn,
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: TColors.pureBlack,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.black12,
          elevation: 2,
          side: const BorderSide(color: Colors.black12),
          shape: const StadiumBorder(),
          padding: const EdgeInsetsDirectional.only(start: 4, end: 8),
          minimumSize: Size(68, size),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: ExcludeSemantics(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: size * 0.84,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: RotatedBox(
                        quarterTurns: 2,
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(end: (usedCoins ?? 0) / limit),
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 260),
                          builder: (context, value, _) =>
                              CircularProgressIndicator(
                                value: value,
                                strokeWidth: size * 0.065,
                                strokeAlign:
                                    CircularProgressIndicator.strokeAlignInside,
                                strokeCap: StrokeCap.butt,
                                trackGap: 0,
                                backgroundColor: const Color(0xFFD6D6D6),
                                color: const Color(0xFFF01826),
                              ),
                        ),
                      ),
                    ),
                    SvgPicture.asset(
                      'assets/icons/app_icons/coins.svg',
                      width: size * 0.39,
                      height: size * 0.39,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Text(
                remaining?.toString() ?? '…',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showCreditWarningAfterApply(
  BuildContext context,
  int used, {
  int? total,
  DateTime? resetsOn,
}) async {
  final limit = (total != null && total > 0) ? total : FinalSaveCredits.limit;
  if (used / limit <= 0.70) return;
  await WidgetsBinding.instance.endOfFrame;
  if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
  await showCreditUsageDialog(context, used, total: total, resetsOn: resetsOn);
}

Future<void> showCreditUsageDialog(
  BuildContext context,
  int? used, {
  int? total,
  DateTime? resetsOn,
}) => showDialog<void>(
  context: context,
  barrierColor: const Color(0x4D000000),
  builder: (_) =>
      _CreditUsageDialog(used: used, total: total, resetsOn: resetsOn),
);

Future<void> showMonthlyTokenLimitDialog(
  BuildContext context,
  DateTime resetsOn,
) {
  final formattedReset = DateFormat('MMM d').format(resetsOn.toLocal());
  return showDialog<void>(
    context: context,
    barrierColor: const Color(0x4D000000),
    builder: (dialogContext) => Dialog(
      backgroundColor: TColors.pureWhite,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      constraints: const BoxConstraints(maxWidth: 420),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.warning_rounded,
              color: TColors.vividRed,
              size: 36,
            ),
            const SizedBox(height: 12),
            const Text(
              'Monthly Limit Reached',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: TColors.pureBlack,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'You have used all your monthly AI Try-On credits.\nResets on $formattedReset.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                height: 1.4,
                fontWeight: FontWeight.w500,
                color: Color(0xFF444444),
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext),
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(84, 44),
                backgroundColor: TColors.vividRed,
                foregroundColor: TColors.pureWhite,
                shape: const StadiumBorder(),
                elevation: 3,
              ),
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CreditUsageDialog extends StatelessWidget {
  const _CreditUsageDialog({
    required this.used,
    this.total,
    this.resetsOn,
  });

  final int? used;
  final int? total;
  final DateTime? resetsOn;

  @override
  Widget build(BuildContext context) {
    final limit = (total != null && total! > 0)
        ? total!
        : FinalSaveCredits.limit;
    final usedCoins = used?.clamp(0, limit);
    final fraction = (usedCoins ?? 0) / limit;
    final percentage = (fraction * 100).round();
    final showWarning = fraction > 0.70;
    const bodyStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: TColors.pureBlack,
    );

    return Dialog(
      backgroundColor: TColors.pureWhite,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      constraints: const BoxConstraints(maxWidth: 420),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Coin Usage',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  color: TColors.pureBlack,
                ),
              ),
              if (usedCoins == null) ...[
                const SizedBox(height: 24),
                const Text(
                  'Your coin balance is unavailable.',
                  textAlign: TextAlign.center,
                  style: bodyStyle,
                ),
              ] else ...[
                const SizedBox(height: 12),
                SizedBox(
                  height: 24,
                  child: showWarning
                      ? const Icon(
                          Icons.warning_rounded,
                          color: TColors.vividRed,
                          size: 24,
                          semanticLabel: 'Coin usage is above 70 percent',
                        )
                      : null,
                ),
                const SizedBox(height: 8),
                const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '1 coin is used each time you click Apply',
                    maxLines: 1,
                    style: bodyStyle,
                  ),
                ),
                const SizedBox(height: 22),
                Semantics(
                  label: '$percentage percent of coins used',
                  excludeSemantics: true,
                  child: SizedBox.square(
                    dimension: 124,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned.fill(
                          child: RotatedBox(
                            quarterTurns: 2,
                            child: TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0, end: fraction),
                              duration: MediaQuery.disableAnimationsOf(context)
                                  ? Duration.zero
                                  : const Duration(milliseconds: 350),
                              curve: Curves.easeOutCubic,
                              builder: (context, value, child) =>
                                  CircularProgressIndicator(
                                    value: value,
                                    strokeWidth: 3.5,
                                    strokeCap: StrokeCap.butt,
                                    backgroundColor: TColors.lightGray,
                                    color: TColors.vividRed,
                                  ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '$percentage%',
                              style: bodyStyle.copyWith(
                                fontSize: 30,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Total: $limit coins | Used: $usedCoins coins | '
                    'Remaining: ${limit - usedCoins} coins',
                    maxLines: 1,
                    style: bodyStyle,
                  ),
                ),
                if (resetsOn != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Resets on ${DateFormat('MMM d').format(resetsOn!.toLocal())}',
                    style: bodyStyle.copyWith(
                      color: const Color(0xFF666666),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 18),
              ElevatedButton(
                onPressed: () => Navigator.pop(context),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(84, 44),
                  backgroundColor: TColors.vividRed,
                  foregroundColor: TColors.pureWhite,
                  shape: const StadiumBorder(),
                  elevation: 3,
                ),
                child: const Text('OK'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

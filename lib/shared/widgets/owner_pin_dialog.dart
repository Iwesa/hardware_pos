import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/errors/domain_exceptions.dart';
import '../../core/errors/error_messages.dart';
import '../../data/providers.dart';
import '../../features/auth/owner_approval.dart';
import 'pin_pad.dart';

extension OwnerActionLabel on OwnerAction {
  String get label => switch (this) {
    OwnerAction.changePrice => AppStrings.actionChangePrice,
    OwnerAction.negativeAdjustment => AppStrings.actionNegativeAdjustment,
    OwnerAction.priceOverride => AppStrings.actionPriceOverride,
    OwnerAction.cancelSale => AppStrings.actionCancelSale,
    OwnerAction.refundDeposit => AppStrings.actionRefundDeposit,
    OwnerAction.restoreBackup => AppStrings.actionRestoreBackup,
    OwnerAction.resetStaffPin => AppStrings.actionResetStaffPin,
    OwnerAction.regenerateRecoveryCode => AppStrings.actionRegenerateRecoveryCode,
    OwnerAction.addExpenseCategory => AppStrings.actionAddExpenseCategory,
    OwnerAction.editExpense => AppStrings.actionEditExpense,
    OwnerAction.voidExpense => AppStrings.actionVoidExpense,
  };
}

/// Asks for the Owner PIN, even when the Owner is signed in (R2.2).
/// Resolves to a single-use [OwnerApproval], or null if cancelled (R2.7).
class OwnerPinDialog extends ConsumerWidget {
  const OwnerPinDialog({super.key, required this.action});

  final OwnerAction action;

  static Future<OwnerApproval?> show(BuildContext context, OwnerAction action) {
    return showDialog<OwnerApproval>(
      context: context,
      barrierDismissible: false,
      builder: (_) => OwnerPinDialog(action: action),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AlertDialog(
      title: const Text(AppStrings.ownerApprovalTitle),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(AppStrings.ownerApprovalMessage(action.label)),
              const SizedBox(height: 8),
              PinPad(
                submitLabel: AppStrings.approve,
                onSubmit: (pin) async {
                  try {
                    final approval = await ref
                        .read(authRepositoryProvider)
                        .verifyOwnerPin(pin, action);
                    if (context.mounted) Navigator.of(context).pop(approval);
                    return null;
                  } on UnauthorizedPinException catch (e) {
                    return e.reason == UnauthorizedReason.wrongPin
                        ? AppStrings.incorrectOwnerPin
                        : describeError(e);
                  }
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(AppStrings.cancel),
        ),
      ],
    );
  }
}

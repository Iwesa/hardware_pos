import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/stock_qty.dart';
import '../../data/database/app_database.dart';
import '../../data/providers.dart';
import '../../shared/widgets/owner_pin_dialog.dart';
import '../../shared/widgets/qty_field.dart';
import '../auth/owner_approval.dart';
import '../auth/session.dart';

/// Opens the restock bottom sheet. Returns true when stock was added.
Future<bool> showRestockSheet(BuildContext context, Product product) async {
  // A floating snack bar would cover the sheet's Save button.
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  final done = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _StockSheet(product: product, isAdjustment: false),
  );
  return done ?? false;
}

/// Opens the adjustment bottom sheet. Returns true when stock was adjusted.
Future<bool> showAdjustmentSheet(BuildContext context, Product product) async {
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  final done = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _StockSheet(product: product, isAdjustment: true),
  );
  return done ?? false;
}

class _StockSheet extends ConsumerStatefulWidget {
  const _StockSheet({required this.product, required this.isAdjustment});

  final Product product;
  final bool isAdjustment;

  @override
  ConsumerState<_StockSheet> createState() => _StockSheetState();
}

class _StockSheetState extends ConsumerState<_StockSheet> {
  final _formKey = GlobalKey<FormState>();
  final _qty = TextEditingController();
  final _reason = TextEditingController();
  bool _remove = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _qty.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final session = ref.read(sessionProvider);
    final user = session.user;
    if (user == null) return;
    final qty = StockQty.tryParse(_qty.text)!;
    final repo = ref.read(inventoryRepositoryProvider);

    OwnerApproval? approval;
    if (widget.isAdjustment && _remove) {
      approval = await OwnerPinDialog.show(context, OwnerAction.negativeAdjustment);
      if (approval == null || !mounted) return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.isAdjustment) {
        await repo.recordAdjustment(
          widget.product.id,
          _remove ? -qty : qty,
          reason: _reason.text,
          approval: approval,
          recordedBy: user.id,
        );
      } else {
        await repo.recordRestock(
          widget.product.id,
          qty,
          reason: _reason.text,
          recordedBy: user.id,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = describeError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    final title = widget.isAdjustment ? AppStrings.adjustStock : AppStrings.restock;
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              Text(product.name),
              const SizedBox(height: 12),
              if (widget.isAdjustment) ...[
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text(AppStrings.addStock)),
                    ButtonSegment(value: true, label: Text(AppStrings.removeStock)),
                  ],
                  selected: {_remove},
                  onSelectionChanged: (s) => setState(() => _remove = s.first),
                ),
                if (_remove)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(AppStrings.removeStockNote),
                  ),
                const SizedBox(height: 12),
              ],
              QtyField(controller: _qty, unit: product.unit, autofocus: true),
              const SizedBox(height: 12),
              TextFormField(
                controller: _reason,
                maxLength: 200,
                decoration: InputDecoration(
                  labelText: widget.isAdjustment
                      ? AppStrings.reasonLabel
                      : AppStrings.reasonOptionalLabel,
                ),
                validator: (v) => widget.isAdjustment && (v ?? '').trim().isEmpty
                    ? AppStrings.reasonRule
                    : null,
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              FilledButton(
                key: const ValueKey('stock-save'),
                onPressed: _busy ? null : _save,
                child: const Text(AppStrings.save),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

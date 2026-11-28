import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/units.dart';
import '../../core/constants/validation.dart';
import '../../core/errors/error_messages.dart';
import '../../core/utils/stock_qty.dart';
import '../../data/database/app_database.dart';
import '../../data/providers.dart';
import '../../data/repositories/inventory_repository.dart';
import '../../shared/widgets/kes_widgets.dart';
import '../../shared/widgets/owner_pin_dialog.dart';
import '../../shared/widgets/qty_field.dart';
import '../auth/owner_approval.dart';
import '../auth/session.dart';
import 'inventory_providers.dart';

/// Create (productId null) or edit a product.
class ProductFormScreen extends ConsumerWidget {
  const ProductFormScreen({super.key, this.productId});

  final int? productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = productId;
    if (id == null) return const _ProductForm();
    final product = ref.watch(productProvider(id));
    return product.when(
      loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (_, _) => const Scaffold(body: Center(child: Text(AppStrings.somethingWentWrong))),
      data: (p) => p == null
          ? const Scaffold(body: Center(child: Text(AppStrings.noProducts)))
          : _ProductForm(product: p),
    );
  }
}

class _ProductForm extends ConsumerStatefulWidget {
  const _ProductForm({this.product});

  final Product? product;

  @override
  ConsumerState<_ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends ConsumerState<_ProductForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _category;
  late final TextEditingController _cost;
  late final TextEditingController _selling;
  late final TextEditingController _opening;
  late final TextEditingController _min;
  late final TextEditingController _notes;
  late UnitOfMeasure _unit;
  late bool _active;
  bool _busy = false;
  String? _error;

  bool get _isEdit => widget.product != null;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _name = TextEditingController(text: p?.name ?? '');
    _category = TextEditingController(text: p?.category ?? '');
    _cost = TextEditingController(text: p?.costPrice.toString() ?? '');
    _selling = TextEditingController(text: p?.sellingPrice.toString() ?? '');
    _opening = TextEditingController(text: '0');
    _min = TextEditingController(text: p?.minStockLevel.format() ?? '0');
    _notes = TextEditingController(text: p?.notes ?? '');
    _unit = p?.unit ?? UnitOfMeasure.pcs;
    _active = p?.isActive ?? true;
  }

  @override
  void dispose() {
    for (final c in [_name, _category, _cost, _selling, _opening, _min, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final user = ref.read(sessionProvider).user;
    if (user == null) return;
    final repo = ref.read(inventoryRepositoryProvider);
    final cost = KesField.parse(_cost.text)!;
    final selling = KesField.parse(_selling.text, allowZero: false)!;
    final existing = widget.product;

    // Price edits on an existing product need the Owner PIN (R4.5).
    OwnerApproval? approval;
    final pricesChanged =
        existing != null && (cost != existing.costPrice || selling != existing.sellingPrice);
    if (pricesChanged) {
      approval = await OwnerPinDialog.show(context, OwnerAction.changePrice);
      if (approval == null || !mounted) return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (existing == null) {
        await repo.createProduct(
          NewProduct(
            name: _name.text,
            category: _category.text,
            unit: _unit,
            costPrice: cost,
            sellingPrice: selling,
            openingStock: StockQty.tryParse(_opening.text)!,
            minStockLevel: StockQty.tryParse(_min.text)!,
            notes: _notes.text,
          ),
          recordedBy: user.id,
        );
      } else {
        await repo.updateProductDetails(
          existing.id,
          ProductDetails(
            name: _name.text,
            category: _category.text,
            unit: _unit,
            minStockLevel: StockQty.tryParse(_min.text)!,
            notes: _notes.text,
            isActive: _active,
          ),
        );
        if (pricesChanged) {
          await repo.updateProductPrices(
            existing.id,
            costPrice: cost,
            sellingPrice: selling,
            approval: approval!,
          );
        }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(AppStrings.saved)));
      context.pop();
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
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? AppStrings.editProductTitle : AppStrings.newProductTitle),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      key: const ValueKey('field-name'),
                      controller: _name,
                      decoration: const InputDecoration(labelText: AppStrings.nameLabel),
                      textCapitalization: TextCapitalization.sentences,
                      validator: (v) {
                        final name = (v ?? '').trim();
                        return name.isEmpty || name.length > Validation.productNameMaxLength
                            ? AppStrings.productNameRule
                            : null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _category,
                      decoration: const InputDecoration(labelText: AppStrings.categoryLabel),
                      textCapitalization: TextCapitalization.words,
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<UnitOfMeasure>(
                      key: const ValueKey('field-unit'),
                      initialValue: _unit,
                      decoration: const InputDecoration(labelText: AppStrings.unitLabel),
                      items: [
                        for (final u in UnitOfMeasure.values)
                          DropdownMenuItem(value: u, child: Text(u.label)),
                      ],
                      onChanged: (u) => setState(() => _unit = u ?? _unit),
                    ),
                    const SizedBox(height: 12),
                    KesField(
                      key: const ValueKey('field-cost'),
                      controller: _cost,
                      label: AppStrings.costPriceLabel,
                    ),
                    const SizedBox(height: 12),
                    KesField(
                      key: const ValueKey('field-selling'),
                      controller: _selling,
                      label: AppStrings.sellingPriceLabel,
                      allowZero: false,
                    ),
                    if (_isEdit)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(AppStrings.priceChangeNote),
                      ),
                    if (!_isEdit) ...[
                      const SizedBox(height: 12),
                      QtyField(
                        key: const ValueKey('field-opening'),
                        controller: _opening,
                        unit: _unit,
                        label: AppStrings.openingStockLabel,
                        allowZero: true,
                      ),
                    ],
                    const SizedBox(height: 12),
                    QtyField(
                      key: const ValueKey('field-min'),
                      controller: _min,
                      unit: _unit,
                      label: AppStrings.minStockLabel,
                      allowZero: true,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _notes,
                      decoration: const InputDecoration(labelText: AppStrings.notesLabel),
                      maxLines: 3,
                    ),
                    if (_isEdit)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(AppStrings.activeLabel),
                        value: _active,
                        onChanged: (v) => setState(() => _active = v),
                      ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          _error!,
                          style: TextStyle(color: Theme.of(context).colorScheme.error),
                        ),
                      ),
                    const SizedBox(height: 16),
                    FilledButton(
                      key: const ValueKey('product-save'),
                      onPressed: _busy ? null : _save,
                      child: const Text(AppStrings.save),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

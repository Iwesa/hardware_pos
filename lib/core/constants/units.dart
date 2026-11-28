/// Units of measure. Persisted by enum name.
enum UnitOfMeasure {
  pcs('pcs', allowsFraction: false),
  kg('kg', allowsFraction: true),
  bag('bag', allowsFraction: true),
  m('m', allowsFraction: true),
  litre('litre', allowsFraction: true),
  pair('pair', allowsFraction: false);

  const UnitOfMeasure(this.label, {required this.allowsFraction});

  final String label;

  /// `pcs` and `pair` are sold in whole quantities only.
  final bool allowsFraction;
}

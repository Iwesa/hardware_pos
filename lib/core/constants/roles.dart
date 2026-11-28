/// The two local shop profiles.
enum Role {
  owner('Owner'),
  staff('Staff');

  const Role(this.label);

  final String label;
}

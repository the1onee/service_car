part of 'technician_home.dart';

class _AccountPage extends StatelessWidget {
  const _AccountPage({
    required this.me,
    required this.onOpenOrders,
    required this.onOpenWallet,
    this.city,
    this.isActive = true,
  });

  final AppUser me;
  final VoidCallback onOpenOrders;
  final VoidCallback onOpenWallet;
  final String? city;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    return ProviderAccountView(
      me: me,
      city: city,
      isActive: isActive,
      caption: 'حسابي',
      roleBadge: me.isPaintShop ? 'ورشة دهان' : 'فني',
      allowManualAddress: !me.usesLiveLocation,
      onOpenOrders: onOpenOrders,
      onOpenWallet: onOpenWallet,
      midMenuTiles: [
        AccountTile(
          icon: Icons.verified_user_outlined,
          title: 'الضمان',
          subtitle: 'مطالبات العملاء — توجّه للفحص والحل',
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ProviderWarrantyClaimsScreen(profile: me),
              ),
            );
          },
        ),
        const Divider(height: 1),
        ProviderServicesTile(me: me),
        const Divider(height: 1),
        ProviderVehiclesTile(me: me),
      ],
    );
  }
}

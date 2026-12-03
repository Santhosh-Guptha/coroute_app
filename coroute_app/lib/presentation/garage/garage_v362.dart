part of 'garage_screen.dart';

// v3.62 wave 6 Profile_Garage ("Your garage"), behind `redesignV362`. A light re-skin: the hero with how many bikes
// are parked and one "Add bike" button take the place of the app bar; every bike is the same [_BikeCard] with the
// same actions (set active, record service, edit, fuel type, remove with its confirm), and the add / edit sheet is the
// same [_AddBikeSheet]. The board's "Bike type" list and colour picker are the existing sheet's own fields.
extension _GarageV362 on _GarageScreenState {
  Widget _buildV362(BuildContext context) {
    return Scaffold(
      key: const Key('garage_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ValueListenableBuilder<List<BikeProfile>>(
          valueListenable: _garageService.bikesNotifier,
          builder: (context, bikes, _) => ValueListenableBuilder<BikeProfile?>(
            valueListenable: _garageService.activeBikeNotifier,
            builder: (context, activeBike, _) => ContentWidth(
              maxWidth: 680,
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + MediaQuery.paddingOf(context).bottom),
                children: [
                  DsScreenHeader(title: osT('v362.pf.garage.title'), onBack: () => Navigator.maybePop(context)),
                  const SizedBox(height: Space.s12),
                  OsHero(
                    title: bikes.isEmpty
                        ? osT('v362.pf.garage.none')
                        : (bikes.length == 1 ? osT('v362.pf.garage.one') : osT('v362.pf.garage.many', {'n': bikes.length})),
                    icon: Icons.two_wheeler_rounded,
                  ),
                  const SizedBox(height: Space.s12),
                  DsButton(key: const Key('garage_v362_add'), label: 'Add bike', icon: Icons.add_rounded, tone: DsButtonTone.outline, height: 48, fontSize: 15, onPressed: _showAddBikeModal),
                  const SizedBox(height: Space.s16),
                  if (bikes.isEmpty)
                    Text('Add your bike to track service and fuel range.', style: AppText.label)
                  else
                    for (final bike in bikes) ...[
                      _BikeCard(
                        bike: bike,
                        isActive: bike.id == activeBike?.id,
                        onSelectActive: () => _garageService.setActiveBike(bike.id),
                        onRecordService: () => _showRecordServiceDialog(bike),
                        onEdit: () => _showBikeSheet(editing: bike),
                        onFuelType: (t) => _garageService.saveBike(bike.copyWith(fuelType: t)),
                        // Confirm first, as before: one stray gloved tap used to delete a bike.
                        onDelete: bikes.length > 1
                            ? () async {
                                final ok = await confirmAction(
                                  context,
                                  title: 'Remove ${bike.name}?',
                                  message: 'Its service history and fuel settings will be removed.',
                                  confirmLabel: 'Remove',
                                  destructive: true,
                                );
                                if (ok) await _garageService.deleteBike(bike.id);
                              }
                            : null,
                      ),
                      const SizedBox(height: 16),
                    ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

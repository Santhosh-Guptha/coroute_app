part of 'account_screen.dart';

// v3.62 wave 6 Profile_Main (and Profile_Dark): the profile as a rider card, behind `redesignV362`. Layout only: every
// row opens the same screen and runs the same code as the v3.58 profile; sign-out and account deletion are the same
// rows (same keys, [SignOutFlow.run] and [AccountScreen._confirmDelete]). The emergency row keeps its title, its
// subtitle and its amber colour while no contact is set. Road cred shows only through [ProfileRoadCredStrip] (it hides
// itself unless `roadCred` is on). The board's card number, home base and "about you" have no gateway field.
extension _AccountV362 on _AccountScreenState {
  Widget _buildV362(BuildContext context) {
    final auth = context.watch<AuthService>();
    final meta = context.watch<MetaService>().meta;
    final social = context.watch<FriendsService?>();
    final profile = social?.profile;
    final support = meta?.supportEmail ?? '';
    final name = (auth.currentUserName ?? '').trim().isNotEmpty ? auth.currentUserName!.trim() : (profile?.name ?? '').trim();
    final username = auth.username.isNotEmpty ? auth.username : (profile?.username ?? '');
    final handle = AccountScreen.handleOf(username);
    final photosOn = context.featureOn(FriendsService.photosFlag);
    final contactName = (auth.emergencyContactName ?? '').trim();
    final contactPhone = (auth.emergencyContact ?? '').trim();
    final contactSet = contactPhone.length >= 7;
    final medicalSet = auth.bloodGroup.isNotEmpty || auth.medicalNotes.isNotEmpty;
    final garage = Provider.of<GarageService?>(context, listen: false) ?? GarageService.shared;
    final checklist = RidingChecklist.of(ProfileFacts(
      hasEmergencyContact: contactSet,
      hasMedicalId: medicalSet,
      hasBike: garage.bikesNotifier.value.isNotEmpty,
      pillion: auth.isPillion,
      nearbyDevicesOk: _facts.nearbyOk,
      preRideCheckDone: !_facts.preRideDue,
      hasAvatar: profile?.avatarUrl != null,
      hasInterests: _interests.isNotEmpty,
      photosOn: photosOn && social != null,
    ));
    final since = RidingChecklist.ridingSince(profile?.memberSince ?? 0);
    final trips = [...context.watch<TripStorageService?>()?.trips ?? const <TripHistoryModel>[]]..sort((a, b) => b.startTimeEpochMs.compareTo(a.startTimeEpochMs));
    final invites = context.watch<RideInvitesService?>()?.pending ?? const [];
    final stats = social?.stats;
    final ridesAs = auth.isPillion ? 'Pillion' : (auth.vehicleType ?? '').trim();
    final peopleOn = context.featureOn(FriendsService.friendsFlag) || context.featureOn('crews');

    void openCard() => social != null ? MyProfileScreen.open(context) : _push(const EditProfileScreen());

    return Scaffold(
      key: const Key('profile_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        bottom: false,
        child: ContentWidth(
          maxWidth: 640,
          child: ListView(
            physics: AppScrollBehavior.physics,
            padding: EdgeInsets.fromLTRB(20, 12, 20, 96 + MediaQuery.paddingOf(context).bottom),
            children: [
              DsScreenHeader(
                title: osT('v362.pf.main.title'),
                onBack: _back,
                trailing: DsRoundButton(key: const Key('profile_settings'), icon: Icons.settings_rounded, label: 'Settings', size: 48, onTap: () => SettingsScreen.open(context)),
              ),
              const SizedBox(height: Space.s12),
              ValueListenableBuilder(
                valueListenable: garage.activeBikeNotifier,
                builder: (context, bike, _) => RiderCardV362(
                  key: const Key('pf_rider_card'),
                  name: name.isEmpty ? 'Your name' : name,
                  handle: handle,
                  since: since,
                  avatarLabel: username.isNotEmpty ? username : name,
                  avatarUrl: photosOn ? profile?.avatarUrl : null,
                  facts: [
                    if (!auth.isPillion) RiderCardFact(osT('v362.pf.card.ironHorse'), bike?.name ?? osT('v362.pf.card.noBike')),
                    if (ridesAs.isNotEmpty) RiderCardFact(osT('v362.pf.card.ridesAs'), ridesAs),
                  ],
                  action: Align(
                    alignment: Alignment.centerLeft,
                    child: DsButton(
                      key: const Key('pf_edit_card'),
                      label: osT('v362.pf.card.edit'),
                      icon: Icons.edit_rounded,
                      tone: DsButtonTone.onHero,
                      height: 48,
                      fontSize: 15,
                      onPressed: openCard,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: Space.s16),
              // v3.62 wave 1 strip (level ring, Road points, pinned patches, "All patches" = Profile_Badges). Nothing at
              // all unless `roadCred` is on.
              const ProfileRoadCredStrip(),
              if (!checklist.complete) ...[
                _ChecklistCard(result: checklist, onTap: _actOn),
                const SizedBox(height: Space.s8),
              ],
              if (stats != null) ...[
                Semantics(header: true, child: DsSectionHeader(osT('v362.pf.miles.title'))),
                const SizedBox(height: Space.s8),
                ProfileMilesV362(cells: [
                  (pfThousands(stats.totalKm), osT('v362.pf.miles.km')),
                  ('${stats.trips}', osT('v362.pf.miles.trips')),
                  (pfHours(stats.ridingHours), osT('v362.pf.miles.hours')),
                ]),
                const SizedBox(height: Space.s8),
              ],
              // 3.55 rider score card (hides itself when the riderScore switch is off).
              const RiderScoreCard(),
              if (peopleOn)
                OsSection(title: osT('v362.pf.packs.title'), children: [
                  OsRow(
                    key: const Key('pf_people'),
                    icon: Icons.people_alt_rounded,
                    title: osT('v362.pf.packs.row'),
                    sub: osT('v362.pf.packs.sub'),
                    onTap: () => PeopleScreen.open(context),
                  ),
                ]),
              OsSection(
                title: osT('v362.pf.rides.title'),
                action: TextButton(
                  key: const Key('pf_ride_log'),
                  onPressed: () => _push(const TripHistoryScreen()),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(osT('v362.pf.rides.all')),
                ),
                children: [
                  if (trips.isEmpty && invites.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text(osT('v362.pf.rides.empty'), style: AppText.label),
                        const SizedBox(height: Space.s8),
                        DsButton(label: osT('v362.pf.rides.explore'), icon: Icons.explore_outlined, tone: DsButtonTone.outline, height: 48, fontSize: 15, onPressed: () => RiderHomeScreen.selectTab(context, HomeTab.explore)),
                      ]),
                    )
                  else ...[
                    for (final i in invites.take(2))
                      OsRow(icon: Icons.mail_outline_rounded, title: i.rideName.isNotEmpty ? i.rideName : 'Ride with ${i.crewName}', sub: 'Invite', onTap: () => RideInviteScreen.open(context, i.inviteId)),
                    for (final t in trips.take(3))
                      OsRow(
                        icon: Icons.route_outlined,
                        title: t.tripName.trim().isNotEmpty ? t.tripName.trim() : 'Ride',
                        sub: '${t.totalDistanceKm.toStringAsFixed(0)} km${t.riderCount > 1 ? ' · ${t.riderCount} riders' : ''}',
                        onTap: () => _push(t.hasReport ? TripReportScreen(trip: t) : TripReplayDetailScreen(trip: t)),
                      ),
                  ],
                ]),
              // Safety: the same row, words and screen as before (amber until a contact is set).
              OsSection(title: 'Safety', children: [
                OsRow(
                  key: const Key('profile_emergency'),
                  icon: contactSet ? Icons.contact_emergency_rounded : Icons.person_add_alt_1_rounded,
                  iconColor: contactSet ? null : AppTheme.warnText,
                  title: AccountScreen.emergencyTitle,
                  sub: '${contactSet ? (contactName.isNotEmpty ? contactName : contactPhone) : 'Add a contact'} · '
                      '${medicalSet ? 'Medical ID set' : 'No Medical ID'}',
                  subColor: contactSet ? null : AppTheme.warnText,
                  onTap: () => _push(const EditProfileScreen()),
                ),
              ]),
              OsSection(title: osT('v362.pf.garage.title'), children: [
                ValueListenableBuilder(
                  valueListenable: garage.bikesNotifier,
                  builder: (context, bikes, _) => OsRow(
                    key: const Key('profile_garage'),
                    icon: auth.isPillion ? Icons.airline_seat_recline_normal_rounded : Icons.two_wheeler_rounded,
                    title: AccountScreen.garageTitle,
                    sub: bikes.isEmpty
                        ? osT('v362.pf.garage.none')
                        : (bikes.length == 1 ? osT('v362.pf.garage.one') : osT('v362.pf.garage.many', {'n': bikes.length})),
                    onTap: () => _push(const GarageScreen()),
                  ),
                ),
                OsRow(
                  key: const Key('profile_prefs_edit'),
                  icon: Icons.favorite_border_rounded,
                  title: 'My preferences',
                  sub: [if (_style.isNotEmpty) _style, ..._interests].join(' · '),
                  onTap: _editPreferences,
                ),
              ]),
              OsSection(title: osT('v362.pf.privacy.title'), children: [
                OsRow(key: const Key('pf_privacy'), icon: Icons.visibility_rounded, title: osT('v362.pf.privacy.row'), onTap: () => ProfilePrivacyV362Screen.open(context)),
                OsRow(key: const Key('profile_privacy_zones'), icon: Icons.shield_moon_outlined, title: PrivacyZonesScreen.title, sub: PrivacyZonesScreen.rowSubtitle, onTap: () => PrivacyZonesScreen.open(context)),
                if (context.featureOn('exploreRoutes'))
                  OsRow(key: const Key('profile_shared_routes'), icon: Icons.alt_route_rounded, title: 'My shared routes', onTap: () => MySharedRoutesScreen.open(context)),
              ]),
              OsSection(title: osT('v362.pf.settings.title'), children: [
                OsRow(key: const Key('profile_advanced'), icon: Icons.tune_rounded, title: osT('v362.pf.settings.row'), onTap: () => SettingsScreen.open(context)),
                OsRow(
                  key: const Key('profile_account'),
                  icon: Icons.account_circle_outlined,
                  title: AccountScreen.accountTitle,
                  sub: context.featureOn('declutterMerge') && contactSet && medicalSet ? 'Name, phone, bike, emergency & medical ID' : 'Name, phone and vehicle',
                  onTap: () => _push(const EditProfileScreen()),
                ),
                if (context.featureOn('operators'))
                  OsRow(key: const Key('profile_operator'), icon: Icons.storefront_outlined, title: OperatorApplyScreen.rowTitle, onTap: () => OperatorApplyScreen.open(context)),
                OsRow(key: Key(AccountScreen.helpRowKeys[0]), icon: Icons.help_outline_rounded, title: RateAndFeedback.feedbackTitle, sub: 'Help, report a problem, rate CoRoute', onTap: () => RateAndFeedback.openFeedback(context)),
                OsRow(key: Key(AccountScreen.helpRowKeys[1]), icon: Icons.privacy_tip_outlined, title: PrivacyTermsSheet.title, onTap: () => PrivacyTermsSheet.show(context, meta)),
              ]),
              const SizedBox(height: Space.s16),
              // Sign out and Delete account: the same rows, keys and flows as the v3.58 profile.
              DsCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Column(children: [
                  _SettingsRow(
                    key: Key(AccountScreen.accountRowKeys[0]),
                    icon: Icons.logout_rounded,
                    title: AccountScreen.signOutTitle,
                    color: AppTheme.danger,
                    chevron: false,
                    onTap: () => SignOutFlow.run(context, auth, welcome: (_) => const WelcomeScreen()),
                  ),
                  _SettingsRow(
                    key: Key(AccountScreen.accountRowKeys[1]),
                    icon: Icons.delete_forever_rounded,
                    title: AccountScreen.deleteTitle,
                    color: AppTheme.sos,
                    chevron: false,
                    divider: false,
                    onTap: () => widget._confirmDelete(context),
                  ),
                ]),
              ),
              const SizedBox(height: Space.s24),
              Text(
                'CoRoute ${MetaService.currentVersion} (build ${MetaService.currentBuild})${support.isNotEmpty ? ', $support' : ''}',
                style: AppText.caption,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text('Ride together. Stay safe.', style: AppText.caption, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}

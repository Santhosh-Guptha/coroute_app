part of 'profile_screen.dart';

// v3.62 wave 6 Profile_EditInPlace ("Edit card"), behind `redesignV362`: the rider card being edited. Layout only:
// the picture runs the same [_pickPhoto] (adjust, take, choose, remove, through the same cropper), the username the
// same [_editUsername] (once per 30 days), and the name, phone and bike details open the same [EditProfileScreen]. The
// board's "Home base", "About you" and the per-field "Show on my card" switches have no gateway field and are not
// drawn; who sees ride totals and Road cred is set in Profile_Privacy.
extension _MyProfileV362 on _MyProfileScreenState {
  Widget _buildV362(BuildContext context) {
    final svc = context.watch<FriendsService>();
    final p = svc.profile;
    final photosOn = context.featureOn(FriendsService.photosFlag);
    return Scaffold(
      key: const Key('pf_edit_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 640,
          child: RefreshIndicator(
            onRefresh: svc.refreshAll,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              children: [
                TopProgressLine(active: svc.loading && p != null),
                DsScreenHeader(title: osT('v362.pf.edit.title'), onBack: () => Navigator.maybePop(context)),
                const SizedBox(height: 14),
                if (p == null && svc.loading)
                  const SkeletonProfile(cards: 2)
                else if (p == null)
                  DsCard(child: Text('Your profile could not be loaded. Pull down to try again.', style: AppText.body))
                else ...[
                  const PendingChangesNote(prefix: '/me'),
                  RiderCardV362(
                    key: const Key('pf_edit_card_preview'),
                    kicker: osT('v362.pf.edit.kicker'),
                    name: p.name.isNotEmpty ? p.name : p.username,
                    handle: '@${p.username}',
                    avatarLabel: p.username,
                    avatarUrl: photosOn ? p.avatarUrl : null,
                    action: photosOn
                        ? Align(
                            alignment: Alignment.centerLeft,
                            child: DsButton(
                              key: const Key('pf_edit_picture'),
                              label: osT('v362.pf.edit.picture'),
                              icon: _busyPhoto ? Icons.hourglass_top_rounded : Icons.photo_camera_rounded,
                              tone: DsButtonTone.onHero,
                              height: 48,
                              fontSize: 15,
                              onPressed: _busyPhoto ? null : () => _pickPhoto(svc),
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(height: Space.s8),
                  Text('Other riders see your username and picture, never your phone or e-mail.', style: AppText.caption.copyWith(color: AppTheme.text2)),
                  OsSection(title: osT('v362.pf.edit.username'), children: [
                    OsRow(
                      key: const Key('pf_edit_username'),
                      icon: Icons.alternate_email_rounded,
                      title: '@${p.username}',
                      sub: osT('v362.pf.edit.changeUsername'),
                      onTap: () => _editUsername(svc),
                    ),
                  ]),
                  OsSection(children: [
                    OsRow(
                      key: const Key('profile_edit_details'),
                      icon: Icons.edit_rounded,
                      title: osT('v362.pf.edit.name'),
                      onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const EditProfileScreen())),
                    ),
                    ValueListenableBuilder(
                      valueListenable: GarageService.shared.activeBikeNotifier,
                      builder: (context, bike, _) => OsRow(
                        key: const Key('pf_edit_iron_horse'),
                        icon: Icons.two_wheeler_rounded,
                        title: osT('v362.pf.edit.ironHorse'),
                        sub: bike?.name ?? osT('v362.pf.card.noBike'),
                        onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const GarageScreen())),
                      ),
                    ),
                    OsRow(
                      key: const Key('profile_change_password'),
                      icon: Icons.password_rounded,
                      title: 'Change password',
                      onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ChangePasswordScreen())),
                    ),
                    OsRow(
                      key: const Key('pf_edit_privacy'),
                      icon: Icons.visibility_rounded,
                      title: osT('v362.pf.privacy.row'),
                      sub: osT('v362.pf.edit.who'),
                      onTap: () => ProfilePrivacyV362Screen.open(context),
                    ),
                  ]),
                ],
                if (context.featureOn('placeReviews') && context.read<PlaceReviewService?>() != null) ...[
                  const SizedBox(height: Space.s24),
                  ReviewPointsCard(service: context.read<PlaceReviewService>()),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

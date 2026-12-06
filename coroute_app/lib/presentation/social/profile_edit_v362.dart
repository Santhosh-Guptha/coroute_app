part of 'profile_screen.dart';

// v3.62 Edit profile (owner, 4 Dec 2026; canvas docs/design/v3.62_redesign/Profile_Edit_v2.dc.html), behind
// `redesignV362`. Replaces the wave 6 teal rider-card preview. Matches the Instagram-style profile:
//  * the picture with "Change photo" (the same [_pickPhoto]: adjust, take, choose, remove, through the same cropper);
//  * name, @handle (the same [_editUsername], once per 30 days; read only with the next date while it waits), city
//    (a town name, a pin) and bio (160 characters, a live counter TalkBack reads), checked by the same rules as the
//    gateway (domain/profile/profile_about_v362.dart) before Save, and by the gateway again (its message is shown);
//  * shortcuts: bike (garage), Emergency contact & Medical ID (safety: amber while missing), phone and vehicle,
//    password, "Who sees what";
//  * Cancel / Save on top; leaving with unsaved changes asks first. Every target is 48 dp; text grows (x2.0).
extension _MyProfileV362 on _MyProfileScreenState {
  Widget _buildV362(BuildContext context) {
    final svc = context.watch<FriendsService>();
    final p = svc.profile;
    if (p == null) {
      return Scaffold(
        key: const Key('pf_edit_v362'),
        backgroundColor: AppTheme.bg,
        body: SafeArea(
          child: ContentWidth(
            maxWidth: 640,
            child: RefreshIndicator(
              onRefresh: svc.refreshAll,
              child: ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 28), children: [
                DsScreenHeader(title: ProfileEditV362.title, onBack: () => Navigator.maybePop(context)),
                const SizedBox(height: 14),
                if (svc.loading)
                  const SkeletonProfile(cards: 2)
                else
                  DsCard(child: Text('Your profile could not be loaded. Pull down to try again.', style: AppText.body)),
              ]),
            ),
          ),
        ),
      );
    }
    return ProfileEditV362(
      key: const Key('pf_edit_v362'),
      profile: p,
      busyPhoto: _busyPhoto,
      onPhoto: context.featureOn(FriendsService.photosFlag) ? () => _pickPhoto(svc) : null,
      onUsername: () => _editUsername(svc),
    );
  }
}

/// The Edit profile form. Its own state (the text being typed); the picture and username flows stay on
/// [MyProfileScreen] and come in as callbacks.
class ProfileEditV362 extends StatefulWidget {
  const ProfileEditV362({super.key, required this.profile, required this.busyPhoto, required this.onUsername, this.onPhoto});
  final MyProfile profile;
  final bool busyPhoto;
  final VoidCallback? onPhoto;
  final VoidCallback onUsername;

  static const String title = 'Edit profile';

  @override
  State<ProfileEditV362> createState() => _ProfileEditV362State();
}

class _ProfileEditV362State extends State<ProfileEditV362> {
  late final TextEditingController _name;
  late final TextEditingController _city;
  late final TextEditingController _bio;
  late String _name0;
  late String _city0;
  late String _bio0;
  Map<String, String> _serverErrors = const {};
  bool _tried = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final auth = context.read<AuthService?>();
    final p = widget.profile;
    _name0 = ((auth?.currentUserName ?? '').trim().isNotEmpty ? auth!.currentUserName! : p.name).trim();
    _city0 = p.city.isNotEmpty ? p.city : (auth?.city ?? '');
    _bio0 = p.bio.isNotEmpty ? p.bio : (auth?.bio ?? '');
    _name = TextEditingController(text: _name0)..addListener(_changed);
    _city = TextEditingController(text: _city0)..addListener(_changed);
    _bio = TextEditingController(text: _bio0)..addListener(_changed);
  }

  @override
  void dispose() {
    _name.dispose();
    _city.dispose();
    _bio.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() => _serverErrors = const {});
  }

  /// v3.62 closes the page past the PopScope guard. maybePop would ask the guard again before the rebuild that clears
  /// `canPop`, and the guard would call maybePop again: a loop that never yields.
  void _close() {
    final nav = Navigator.of(context);
    if (nav.canPop()) nav.pop();
  }

  bool get _dirty =>
      _name.text.trim() != _name0 || ProfileAbout.clean(_city.text) != ProfileAbout.clean(_city0) || ProfileAbout.clean(_bio.text) != ProfileAbout.clean(_bio0);

  String? get _nameError => _serverErrors['name'] ?? (_tried || _name.text.trim() != _name0 ? ProfileAbout.nameError(_name.text) : null);
  String? get _cityError => _serverErrors['city'] ?? ProfileAbout.cityError(_city.text);
  String? get _bioError => _serverErrors['bio'] ?? ProfileAbout.bioError(_bio.text);

  void _say(String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _save() async {
    setState(() => _tried = true);
    if (!_dirty) {
      _close();
      return;
    }
    if (_nameError != null || _cityError != null || _bioError != null) {
      _say('Check the fields marked in red.');
      return;
    }
    final auth = context.read<AuthService?>();
    final svc = context.read<FriendsService>();
    if (auth == null) return;
    setState(() => _saving = true);
    final name = _name.text.trim();
    final city = ProfileAbout.clean(_city.text);
    final bio = ProfileAbout.clean(_bio.text);
    final out = await auth.updateAbout(
      name: name != _name0 ? name : null,
      city: city != ProfileAbout.clean(_city0) ? city : null,
      bio: bio != ProfileAbout.clean(_bio0) ? bio : null,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (!out.ok) {
      setState(() => _serverErrors = out.fields);
      _say(out.message ?? 'Could not save. Check your connection and try again.');
      return;
    }
    _name0 = name;
    _city0 = city;
    _bio0 = bio;
    svc.refreshProfile().ignore();
    _say(out.queued ? 'Saved on this phone. It is sent when you are back online.' : 'Profile saved');
    _close();
  }

  /// Unsaved changes: ask before leaving (Keep editing / Discard).
  Future<void> _leave() async {
    if (!_dirty) {
      _close();
      return;
    }
    final discard = await showAppSheet<bool>(
      context,
      title: 'Discard your changes?',
      builder: (ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
        DsListRow(key: const Key('pf_edit_keep'), icon: Icons.edit_rounded, label: 'Keep editing', onTap: () => Navigator.pop(ctx, false)),
        DsListRow(key: const Key('pf_edit_discard'), icon: Icons.delete_outline_rounded, label: 'Discard changes', divider: false, onTap: () => Navigator.pop(ctx, true)),
      ]),
    );
    if (discard == true && mounted) {
      _name.text = _name0;
      _city.text = _city0;
      _bio.text = _bio0;
      _close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final auth = context.watch<AuthService?>();
    final contactPhone = (auth?.emergencyContact ?? '').trim();
    final contactName = (auth?.emergencyContactName ?? '').trim();
    final contactSet = contactPhone.length >= 7;
    final medicalSet = (auth?.bloodGroup ?? '').isNotEmpty || (auth?.medicalNotes ?? '').isNotEmpty;
    final next = p.nextUsernameChange;
    final waits = next != null && next.isAfter(DateTime.now());
    final bioLen = ProfileAbout.length(_bio.text);
    final bioOver = bioLen > ProfileAbout.bioMax;
    final photosOn = widget.onPhoto != null;

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: AppTheme.bg,
        body: SafeArea(
          child: ContentWidth(
            maxWidth: 640,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                // Cancel · Edit profile · Save
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 56),
                  // v3.62 the buttons may wrap their words at x2.0 on a 360 dp phone; the title gives way first.
                  // v3.62 QA: each button holds its edge (Save at the right edge, Cancel at the left); they were bunched
                  // to the left because the loose Flexibles left their share empty.
                  child: Row(children: [
                    Flexible(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          key: const Key('pf_edit_cancel'),
                          onPressed: _saving ? null : _leave,
                          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                          child: const Text('Cancel', textAlign: TextAlign.center),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(ProfileEditV362.title, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.title),
                      ),
                    ),
                    Flexible(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton(
                          key: const Key('pf_edit_save'),
                          onPressed: _saving || !_dirty ? null : _save,
                          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                          child: Text(_saving ? 'Saving' : 'Save', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      ),
                    ),
                  ]),
                ),
                const PendingChangesNote(prefix: '/me'),
                const SizedBox(height: Space.s12),
                // The picture and "Change photo".
                Center(
                  child: ProfileAvatarRingV362(
                    key: const Key('pf_edit_avatar'),
                    label: p.username,
                    avatarUrl: photosOn ? p.avatarUrl : null,
                    size: 96,
                    semanticLabel: photosOn ? 'Your profile picture. Change photo' : 'Your profile picture',
                    onTap: widget.busyPhoto ? null : widget.onPhoto,
                  ),
                ),
                if (photosOn)
                  Center(
                    // v3.62 the label wraps at x2.0 on a 360 dp phone instead of overflowing.
                    child: TextButton(
                      key: const Key('pf_edit_picture'),
                      onPressed: widget.busyPhoto ? null : widget.onPhoto,
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(widget.busyPhoto ? Icons.hourglass_top_rounded : Icons.photo_camera_rounded, size: 20),
                        const SizedBox(width: Space.s8),
                        const Flexible(child: Text('Change photo', textAlign: TextAlign.center)),
                      ]),
                    ),
                  ),
                const SizedBox(height: Space.s12),
                TextField(
                  key: const Key('pf_edit_name'),
                  controller: _name,
                  textInputAction: TextInputAction.next,
                  textCapitalization: TextCapitalization.words,
                  maxLength: 40,
                  maxLengthEnforcement: MaxLengthEnforcement.enforced,
                  style: AppText.body,
                  decoration: InputDecoration(labelText: 'Name', errorText: _nameError, counterText: '', errorMaxLines: 3),
                ),
                const SizedBox(height: Space.s8),
                // @handle: changeable once per 30 days; read only (with the date) while it waits.
                OsRow(
                  key: const Key('pf_edit_username'),
                  icon: waits ? Icons.lock_clock_outlined : Icons.alternate_email_rounded,
                  title: '@${p.username}',
                  sub: waits ? 'You can change your username on ${DateFormat.yMMMd().format(next)}' : 'Change username',
                  onTap: waits ? null : widget.onUsername,
                ),
                const SizedBox(height: Space.s8),
                TextField(
                  key: const Key('pf_edit_city'),
                  controller: _city,
                  textInputAction: TextInputAction.next,
                  textCapitalization: TextCapitalization.words,
                  maxLength: ProfileAbout.cityMax,
                  style: AppText.body,
                  decoration: InputDecoration(
                    labelText: 'City',
                    hintText: ProfileAbout.cityHint,
                    helperText: 'Everyone sees it. A town name only, never your address.',
                    helperMaxLines: 3,
                    errorText: _cityError,
                    errorMaxLines: 3,
                    counterText: '',
                    prefixIcon: Icon(Icons.place_outlined, color: AppTheme.accentText, size: 22),
                  ),
                ),
                const SizedBox(height: Space.s12),
                TextField(
                  key: const Key('pf_edit_bio'),
                  controller: _bio,
                  minLines: 2,
                  maxLines: 5,
                  keyboardType: TextInputType.text,
                  textCapitalization: TextCapitalization.sentences,
                  style: AppText.body,
                  decoration: InputDecoration(
                    labelText: 'Bio',
                    hintText: 'Weekend rider, chai stops, the long way home',
                    helperText: 'No phone numbers, e-mails or links.',
                    helperMaxLines: 3,
                    errorText: _bioError,
                    errorMaxLines: 3,
                    counterText: '',
                  ),
                ),
                // The live counter: TalkBack reads it as it changes (a live region), never only a colour.
                Align(
                  alignment: Alignment.centerRight,
                  child: Semantics(
                    liveRegion: true,
                    label: '$bioLen of ${ProfileAbout.bioMax} characters${bioOver ? ', too long' : ''}',
                    excludeSemantics: true,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        ProfileAbout.bioCounter(_bio.text),
                        key: const Key('pf_edit_bio_count'),
                        style: AppText.caption.copyWith(color: bioOver ? AppTheme.danger : AppTheme.text2, fontWeight: bioOver ? FontWeight.w800 : null),
                      ),
                    ),
                  ),
                ),
                OsSection(title: 'Riding', children: [
                  ValueListenableBuilder(
                    valueListenable: GarageService.shared.activeBikeNotifier,
                    builder: (context, bike, _) => OsRow(
                      key: const Key('pf_edit_iron_horse'),
                      icon: Icons.two_wheeler_rounded,
                      title: 'Bike',
                      sub: bike?.name ?? osT('v362.pf.card.noBike'),
                      onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const GarageScreen())),
                    ),
                  ),
                ]),
                // Safety: the same title and screen as on Profile; amber until a contact is set.
                OsSection(title: 'Safety', children: [
                  OsRow(
                    key: const Key('pf_edit_safety'),
                    icon: contactSet ? Icons.contact_emergency_rounded : Icons.person_add_alt_1_rounded,
                    iconColor: contactSet ? null : AppTheme.warnText,
                    title: 'Emergency contact & Medical ID',
                    sub: '${contactSet ? (contactName.isNotEmpty ? contactName : contactPhone) : 'Add a contact'} · ${medicalSet ? 'Medical ID set' : 'No Medical ID'}',
                    subColor: contactSet ? null : AppTheme.warnText,
                    onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const EditProfileScreen())),
                  ),
                ]),
                OsSection(title: 'Account', children: [
                  OsRow(
                    key: const Key('profile_edit_details'),
                    icon: Icons.badge_outlined,
                    title: 'Phone and vehicle number',
                    sub: 'Never shown to other riders',
                    onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const EditProfileScreen())),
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
                    title: ProfilePrivacyV362Screen.title,
                    sub: 'Everyone sees your ride summary; you choose what friends see',
                    onTap: () => ProfilePrivacyV362Screen.open(context),
                  ),
                ]),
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

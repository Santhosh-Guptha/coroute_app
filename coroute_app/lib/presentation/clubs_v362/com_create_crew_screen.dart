import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/friends_service.dart';
import '../../domain/social/crew_rules.dart';
import '../road_cred/road_cred_widgets.dart';
import '../social/crew_create_flow.dart';
import 'club_admin_screens.dart';
import 'club_widgets_v362.dart';

/// v3.62 wave 2 Com_CreateCrew ("Start a crew"), behind `redesignV362`: step 1 the name with a live stamp and
/// public / private, step 2 friends to invite, then "Create crew". The same calls as the v3.60 create sheet
/// (POST /crews, then the invites). After it is made, "Ink your club stamp" (Club_CreateClub) offers the picture
/// and who can join; Skip goes straight to the new crew. Pops with the new crewId, or null.
class ComCreateCrewScreen extends StatefulWidget {
  const ComCreateCrewScreen({super.key});

  static Future<String?> open(BuildContext context) => Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const ComCreateCrewScreen()));

  @override
  State<ComCreateCrewScreen> createState() => _ComCreateCrewScreenState();
}

class _ComCreateCrewScreenState extends State<ComCreateCrewScreen> {
  final _name = TextEditingController();
  int _step = 0;
  Set<String> _picked = {};
  bool _public = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _next() {
    final err = CrewRules.checkName(_name.text);
    if (err != null) return setState(() => _error = err);
    setState(() {
      _error = null;
      _step = 1;
    });
  }

  Future<void> _create() async {
    final crews = context.read<CrewsService>();
    setState(() {
      _busy = true;
      _error = null;
    });
    final (crewId, err) = await crews.create(_name.text, '', isPublic: _public);
    if (!mounted) return;
    if (err != null || crewId == null) {
      setState(() {
        _busy = false;
        _error = err ?? 'Could not create the community. Try again.';
      });
      return;
    }
    if (_picked.isNotEmpty) await crews.invite(crewId, _picked.toList());
    if (!mounted) return;
    showAppToast(context, _picked.isEmpty ? rcT('v362.com.create.live') : '${rcT('v362.com.create.live')} ${_picked.length} ${_picked.length == 1 ? 'invite' : 'invites'} sent.');
    await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ClubCreateLookScreen(crewId: crewId, name: CrewRules.clean(_name.text))));
    if (mounted) Navigator.pop(context, crewId);
  }

  @override
  Widget build(BuildContext context) {
    final friends = context.watch<FriendsService?>()?.friends ?? const [];
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 640,
          child: Padding(
            padding: dsScreenPadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DsScreenHeader(
                  title: _step == 0 ? rcT('v362.com.create.title') : rcT('v362.com.create.title2'),
                  subtitle: _step == 0 ? rcT('v362.com.create.step1') : rcT('v362.com.create.step2'),
                  backLabel: _step == 0 ? 'Close' : 'Back',
                  onBack: _busy ? null : () => _step == 0 ? Navigator.maybePop(context) : setState(() => _step = 0),
                ),
                const SizedBox(height: Space.s16),
                if (_step == 0)
                  Expanded(
                    child: ListView(children: [
                      Center(
                        child: ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _name,
                          builder: (_, v, _) => ClubStamp(key: const Key('com_create_stamp'), name: v.text, size: 104),
                        ),
                      ),
                      const SizedBox(height: Space.s12),
                      TextField(
                        key: const Key('com_create_name'),
                        controller: _name,
                        maxLength: CrewLimits.nameMax,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(labelText: 'Community name', errorText: _error),
                        onSubmitted: (_) => _next(),
                      ),
                      RadioGroup<bool>(
                        groupValue: _public,
                        onChanged: (v) => setState(() => _public = v ?? false),
                        child: Column(children: [
                          RadioListTile<bool>(
                            key: const Key('com_create_public'),
                            value: true,
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Public'),
                            subtitle: const Text('Anyone can find it, see members and rides, and join.'),
                          ),
                          RadioListTile<bool>(
                            key: const Key('com_create_private'),
                            value: false,
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Private'),
                            subtitle: const Text('Anyone can find it; riders ask to join and you approve.'),
                          ),
                        ]),
                      ),
                      const SizedBox(height: Space.s8),
                      Text(rcT('v362.com.create.later'), style: AppText.caption),
                    ]),
                  )
                else ...[
                  Expanded(
                    child: friends.isEmpty
                        ? Text(rcT('v362.com.create.noFriends'), style: AppText.body.copyWith(color: AppTheme.text2))
                        : FriendPickerList(
                            friends: [for (final f in friends) PickableFriend(username: f.username, avatarUrl: f.avatarUrl)],
                            picked: _picked,
                            cap: CrewLimits.maxMembers - 1,
                            onChanged: (s) => setState(() => _picked = s),
                          ),
                  ),
                  if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: AppText.body.copyWith(color: AppTheme.sos))),
                ],
                const SizedBox(height: Space.s12),
                if (_step == 0)
                  DsButton(key: const Key('com_create_next'), label: 'Next', onPressed: _next)
                else
                  DsButton(
                    key: const Key('com_create_go'),
                    label: _busy ? 'Creating...' : (_picked.isEmpty ? 'Create crew' : 'Create and invite ${_picked.length}'),
                    onPressed: _busy ? null : _create,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

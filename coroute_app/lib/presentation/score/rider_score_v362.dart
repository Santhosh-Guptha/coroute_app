part of 'rider_score_screen.dart';

// v3.62 wave 6 Profile_Score: the rider score as a hero, behind `redesignV362`. Layout only: the same service, the
// same components ([ScoreComponentRow]), tips, the fixed "uses your ride safety report" line (no switch: it is always
// on since Nov 11, so the board's toggle is not drawn), the leaderboard and the privacy line word for word. Loading,
// error and "turned off" states are the old ones.
extension _RiderScoreV362 on _RiderScoreScreenState {
  Widget _buildV362(BuildContext context) {
    final leaderboardOn = context.featureOn('leaderboard');
    return Scaffold(
      key: const Key('score_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        bottom: false,
        child: ContentWidth(
          maxWidth: 640,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: DsScreenHeader(
                title: RiderScoreScreen.title,
                onBack: () => Navigator.maybePop(context),
                trailing: leaderboardOn
                    ? DsRoundButton(key: const Key('score_open_leaderboard'), icon: Icons.emoji_events_rounded, label: 'Leaderboard', onTap: () => LeaderboardScreen.open(context), size: 48)
                    : null,
              ),
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: _svc,
                builder: (context, _) => RefreshIndicator(color: AppTheme.accentText, onRefresh: _svc.refresh, child: _bodyV362(leaderboardOn)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _bodyV362(bool leaderboardOn) {
    final s = _svc.score;
    if (s == null || !s.enabled) return _body(leaderboardOn);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        OsHero(
          key: const Key('score_v362_hero'),
          kicker: osT('v362.pf.score.kicker'),
          title: s.ready ? (s.level ?? '') : 'Not ready yet',
          sub: s.ready ? levelDescription(s.level) : (s.progressLine ?? ''),
          trailing: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(color: AppTheme.card, shape: BoxShape.circle),
            child: ScoreRing(score: s.score, size: 84, stroke: 8),
          ),
          child: Text('${s.ridesCounted} ${s.ridesCounted == 1 ? 'ride' : 'rides'} counted', style: AppText.caption.copyWith(color: DsHeroCard.secondary)),
        ),
        OsSection(
          title: 'What makes your score',
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          children: [
            Column(children: [
              for (final c in ScoreComponent.values) ScoreComponentRow(component: c, value: s.component(c), divider: c != ScoreComponent.values.last),
            ]),
          ],
        ),
        if (s.tips.isNotEmpty) ...[
          const SizedBox(height: Space.s16),
          const DsSectionHeader('Tips'),
          const SizedBox(height: Space.s8),
          DsCard(
            tinted: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final t in s.tips)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.lightbulb_outline_rounded, size: 20, color: AppTheme.accentText),
                    const SizedBox(width: Space.s8),
                    Expanded(child: Text(t, style: AppText.body)),
                  ]),
                ),
            ]),
          ),
        ],
        // The full line, never cut (an explanation of what the score reads).
        OsSection(children: [
          Padding(
            key: const Key('score_use_safety_report'),
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.insights_rounded, size: 22, color: AppTheme.accentText),
              const SizedBox(width: Space.s12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(RiderScoreScreen.useReportLabel, style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
                  Text(RiderScoreScreen.useReportSubtitle, style: AppText.caption),
                ]),
              ),
            ]),
          ),
        ]),
        if (leaderboardOn) ...[
          const SizedBox(height: Space.s16),
          DsButton(key: const Key('score_leaderboard_button'), label: 'See the leaderboard', icon: Icons.emoji_events_rounded, onPressed: () => LeaderboardScreen.open(context)),
        ],
        const SizedBox(height: Space.s16),
        Text(
          '${RiderScoreScreen.privacyLine} Speed is never rewarded, and using SOS never lowers your score.',
          textAlign: TextAlign.center,
          style: AppText.caption,
        ),
      ],
    );
  }
}

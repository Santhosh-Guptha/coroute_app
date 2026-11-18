import 'package:flutter/material.dart';

import '../../../core/ui/confirm.dart';
import '../../../data/services/focus_mode_service.dart';
import '../../../data/services/turn_voice_service.dart';
import '../../../domain/focus/focus_mode_machine.dart';
import '../hud/hud_controls.dart';

/// v3.64 the two small switches in the cockpit's map control pill (glove sized, never near SOS):
///  * turn-by-turn voice on / off (only turn lines; safety alerts always speak);
///  * Focus mode on / off (other apps' notifications silent; calls still ring).
class TurnVoiceToggleButton extends StatelessWidget {
  const TurnVoiceToggleButton({super.key});

  @override
  Widget build(BuildContext context) {
    final prefs = TurnVoicePrefs.instance;
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) => HudControlButton(
        key: const Key('hud_turn_voice'),
        icon: prefs.on ? Icons.volume_up_rounded : Icons.volume_off_rounded,
        tooltip: prefs.on ? 'Turn-by-turn voice on. Tap to mute turns' : 'Turn-by-turn voice off. Tap to hear turns',
        active: prefs.on,
        onTap: () {
          final next = !prefs.on;
          prefs.set(next);
          ScaffoldMessenger.maybeOf(context)
            ?..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(next ? 'Turn-by-turn voice on' : 'Turn-by-turn voice off. Safety alerts still speak.'),
            ));
        },
      ),
    );
  }
}

class FocusModeToggleButton extends StatelessWidget {
  const FocusModeToggleButton({super.key});

  @override
  Widget build(BuildContext context) {
    final focus = FocusModeService.instance;
    return ListenableBuilder(
      listenable: focus,
      builder: (context, _) {
        if (!focus.supported) return const SizedBox.shrink();
        return HudControlButton(
          key: const Key('hud_focus_mode'),
          icon: focus.on ? Icons.do_not_disturb_on_rounded : Icons.do_not_disturb_off_outlined,
          tooltip: focus.on ? 'Focus on: other apps silent. Tap to turn off' : 'Focus off. Tap to silence other apps',
          active: focus.on,
          onTap: () => toggleFocusMode(context),
        );
      },
    );
  }
}

/// Shared by the cockpit button and the Settings switch.
Future<void> toggleFocusMode(BuildContext context, {bool? wantOn}) async {
  final focus = FocusModeService.instance;
  final next = wantOn ?? !focus.on;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final cmd = await focus.setOn(next);
  if (!context.mounted) return;
  switch (cmd) {
    case FocusCommand.askAccess:
      final ok = await confirmAction(
        context,
        title: 'Allow Focus mode',
        message: 'Focus mode silences other apps\' notifications while you ride. Calls still ring, and '
            'CoRoute\'s SOS and safety alerts still sound.\n\nOn the next screen, turn on Do Not Disturb '
            'access for CoRoute, then come back.',
        confirmLabel: 'Open settings',
      );
      if (ok) {
        await focus.openAccessSettings();
      } else {
        focus.cancelAccessRequest();
      }
    case FocusCommand.unsupported:
      messenger?.showSnackBar(const SnackBar(content: Text('Focus mode is not available on this phone.')));
    case FocusCommand.enable:
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          duration: const Duration(seconds: 3),
          content: Text(focus.on
              ? 'Focus on. Other apps are silent; calls still ring. Turns off when the ride ends.'
              : 'Focus mode could not be turned on.'),
        ));
    case FocusCommand.disable:
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(duration: Duration(seconds: 2), content: Text('Focus off. Notifications are back to normal.')));
    case FocusCommand.none || FocusCommand.restoreLeftover:
      break;
  }
}

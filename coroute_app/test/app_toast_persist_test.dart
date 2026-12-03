// v3.62 QA: Flutter 3.47 keeps a SnackBar with an action on screen until it is closed (`persist` defaults to
// true when `action` is set). The "Bike status hidden · Undo" toast then stayed over every later screen and
// covered bottom buttons such as "Start ride". Toasts with Undo / Retry must still go away by themselves.
import 'package:coroute_app/core/ui/pressable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a toast with an action goes away by itself', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppToast(context, 'Bike status hidden', actionLabel: 'Undo', onAction: () {}),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Bike status hidden'), findsOneWidget);
    final bar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(bar.persist, isFalse);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Bike status hidden'), findsNothing);
  });
}

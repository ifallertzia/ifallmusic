import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ifallmusic/ui/onboarding/mesh_aurora.dart';
import 'package:ifallmusic/ui/onboarding/welcome_page.dart';

/// The welcome, in the order a new listener meets it: the mesh and the name,
/// then the second page that ends the welcome — and the future the caller
/// waits on stays pending until that second page is done with it.
void main() {
  Future<void> mount(
    WidgetTester tester, {
    Future<void> Function(String name)? onNameSaved,
    VoidCallback? onFinished,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: WelcomePage(
          onNameSaved: onNameSaved ?? (String _) async {},
          onFinished: onFinished ?? () {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('name page shows the mesh, the title and the field',
      (WidgetTester tester) async {
    await mount(tester);
    expect(find.byType(MeshAurora), findsOneWidget);
    expect(
      find.text('Millions of songs,\nstream on Sidify'),
      findsOneWidget,
    );
    expect(find.text('What should we call you?'), findsOneWidget);
    expect(find.text('Your name'), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Next with no name does nothing', (WidgetTester tester) async {
    int calls = 0;
    await mount(tester, onNameSaved: (String _) async => calls++);
    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(calls, 0);
    expect(find.text('What should we call you?'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Next saves the name, shows the welcome page, and Start '
      'listening ends it', (WidgetTester tester) async {
    String? saved;
    int finished = 0;
    await mount(
      tester,
      onNameSaved: (String name) async => saved = name,
      onFinished: () => finished++,
    );

    await tester.enterText(find.byType(TextField), '  Aarav  ');
    await tester.pump();
    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 500));

    expect(saved, 'Aarav');
    expect(find.text('Welcome, Aarav'), findsOneWidget);
    expect(find.text('Start listening'), findsOneWidget);
    expect(finished, 0);

    await tester.tap(find.text('Start listening'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(finished, 1);
    await tester.pumpWidget(const SizedBox());
  });
}

/*
 * FLauncher
 * Copyright (C) 2021  Étienne Fesser
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'dart:async';

import 'package:flauncher/database.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/models/category.dart';
import 'package:flauncher/models/app.dart';
import 'package:flauncher/widgets/application_info_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flauncher/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';

import '../mocks.dart';
import '../mocks.mocks.dart';

void main() {
  setUpAll(() async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.window.physicalSizeTestValue = Size(1280, 720);
    binding.window.devicePixelRatioTestValue = 1.0;
    // Scale-down the font size because the font 'Ahem' used when running tests is much wider than Roboto
    binding.platformDispatcher.textScaleFactorTestValue = 0.8;
  });

  testWidgets("'Open' calls launchApp on AppsService", (tester) async {
    final appsService = MockAppsService();
    final app = fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    );
    when(appsService.applications).thenReturn([app]);
    await _pumpWidgetWithProviders(tester, appsService, null, app);

    final finder = find.text("Open");
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
    verify(appsService.launchApp(app));
  });

  testWidgets("'Hide' calls AppsService", (tester) async {
    final appsService = MockAppsService();
    final category = fakeCategory(name: "Category 1", order: 0);
    final app = fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    );
    category.applications.add(app);
    when(appsService.launcherSections).thenReturn([category]);
    when(appsService.applications).thenReturn([]);
    await _pumpWidgetWithProviders(tester, appsService, category, app);

    final finder = find.text("Hide");
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
    verify(appsService.hideApplication(app));
  });

  testWidgets("'Remove from...' calls AppsService", (tester) async {
    final appsService = MockAppsService();
    final category = fakeCategory(name: "Category 1", order: 0);
    final app = fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    );
    category.applications.add(app);
    when(appsService.launcherSections).thenReturn([category]);
    when(appsService.applications).thenReturn([]);
    await _pumpWidgetWithProviders(tester, appsService, category, app);

    final finder = find.text("Remove from Category 1");
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
    verify(appsService.removeFromCategory(app, category));
  });

  testWidgets("'App info' calls AppsService", (tester) async {
    final appsService = MockAppsService();
    final category = fakeCategory(name: "Category 1", order: 0);
    final app = fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    );
    category.applications.add(app);
    when(appsService.launcherSections).thenReturn([category]);
    when(appsService.applications).thenReturn([]);
    await _pumpWidgetWithProviders(tester, appsService, category, app);

    final finder = find.text("Application info");
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
    verify(appsService.openAppInfo(app));
  });

  testWidgets("'Uninstall' calls AppsService", (tester) async {
    final appsService = MockAppsService();
    final category = fakeCategory(name: "Category 1", order: 0);
    final app = fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    );
    category.applications.add(app);
    when(appsService.launcherSections).thenReturn([category]);
    when(appsService.applications).thenReturn([]);
    await _pumpWidgetWithProviders(tester, appsService, category, app);

    final finder = find.text("Uninstall");
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
    verify(appsService.uninstallApp(app));
  });
  testWidgets("'Force close' asks AppsService to force close the app", (tester) async {
    final appsService = MockAppsService();
    final app = fakeApp(packageName: "com.example.video", name: "Video", version: "1.0.0");
    when(appsService.applications).thenReturn([app]);
    when(appsService.forceStopApplication(app)).thenAnswer((_) async => {'ok': true, 'message': ''});
    await _pumpWidgetWithProviders(tester, appsService, null, app);

    final finder = find.text("Force close");
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    // Not pumpAndSettle: that would wait out the whole 2 second message.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    verify(appsService.forceStopApplication(app)).called(1);
    verifyNever(appsService.launchOptimized(any));
    expect(find.text("Closed: Video"), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text("Closed: Video"), findsNothing);
  });

  testWidgets("'Optimize mode' closes the other apps and opens this one", (tester) async {
    final appsService = MockAppsService();
    final app = fakeApp(packageName: "com.example.video", name: "Video", version: "1.0.0");
    when(appsService.applications).thenReturn([app]);
    when(appsService.launchOptimized(app)).thenAnswer((_) async => {'ok': true, 'message': '', 'closed': ['a.b', 'c.d']});
    await _pumpWidgetWithProviders(tester, appsService, null, app);

    final finder = find.textContaining("Optimize mode");
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    verify(appsService.launchOptimized(app)).called(1);
    verifyNever(appsService.forceStopApplication(any));
    expect(find.text("Other apps closed: 2"), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
  });

  testWidgets("Pressing a button twice runs it once and closes only the panel", (tester) async {
    final appsService = MockAppsService();
    final app = fakeApp(packageName: "me.efesser.flauncher", name: "FLauncher", version: "1.0.0");
    when(appsService.isAppInFavorites(app)).thenReturn(false);
    when(appsService.hasCustomBanner(app.packageName)).thenAnswer((_) async => false);
    when(appsService.getAppIcon(app.packageName)).thenAnswer((_) async => Uint8List(0));
    when(appsService.getAppBanner(app.packageName)).thenAnswer((_) async => Uint8List(0));
    final hiding = Completer<void>();
    when(appsService.hideApplication(app)).thenAnswer((_) => hiding.future);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppsService>.value(
        value: appsService,
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              child: const Text("Home screen"),
              onPressed: () => showDialog(
                  context: context, builder: (_) => ApplicationInfoPanel(category: null, application: app)),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text("Home screen"));
    await tester.pumpAndSettle();

    final hide = find.text("Hide");
    await tester.ensureVisible(hide);
    await tester.tap(hide);
    await tester.pump();
    await tester.tap(hide);
    await tester.pump();
    hiding.complete();
    await tester.pumpAndSettle();

    verify(appsService.hideApplication(app)).called(1);
    expect(find.byType(ApplicationInfoPanel), findsNothing);
    expect(find.text("Home screen"), findsOneWidget);
  });
}

Future<void> _pumpWidgetWithProviders(
  WidgetTester tester,
  AppsService appsService,
  Category? category,
  App application,
) async {
  when(appsService.isAppInFavorites(application)).thenReturn(false);
  when(appsService.hasCustomBanner(application.packageName)).thenAnswer((_) async => false);
  when(appsService.getAppIcon(application.packageName)).thenAnswer((_) async => Uint8List(0));
  when(appsService.getAppBanner(application.packageName)).thenAnswer((_) async => Uint8List(0));

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppsService>.value(value: appsService),
      ],
      builder: (_, __) => MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: ApplicationInfoPanel(
          category: category,
          application: application,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

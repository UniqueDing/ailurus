import 'package:ailurus/app/theme/app_theme.dart';
import 'package:ailurus/core/calendar/calendar_type.dart';
import 'package:ailurus/features/events/application/providers.dart';
import 'package:ailurus/features/events/domain/event_models.dart';
import 'package:ailurus/features/events/domain/occurrence_calculator.dart';
import 'package:ailurus/features/events/presentation/event_editor_page.dart';
import 'package:ailurus/features/events/presentation/home_page.dart';
import 'package:ailurus/features/settings/application/sync_settings_controller.dart';
import 'package:ailurus/features/settings/presentation/settings_page.dart';
import 'package:ailurus/generated/l10n/app_localizations.dart';
import 'package:ailurus/l10n/app_texts.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:package_info_plus/package_info_plus.dart';

class _MemorySettings extends SyncSettingsNotifier {
  @override
  SyncUiState build() => const SyncUiState(
    settings: SyncSettings(languageCode: 'en', themeMode: AppThemeMode.light),
    isSyncing: false,
    statusMessage: null,
  );
}

EventRecord _event() => EventRecord(
  id: 'responsive-event',
  type: EventType.birthday,
  title: 'Responsive Birthday',
  personName: 'Responsive Birthday',
  calendarType: CalendarType.gregorian,
  sourceYear: 2000,
  sourceMonth: 6,
  sourceDay: 15,
  isLeapMonth: false,
  timezone: 'local',
  note: '',
  reminderPolicy: const ReminderPolicy(),
  feb29Policy: Feb29Policy.feb28,
  createdAt: DateTime(2020),
  updatedAt: DateTime(2020),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  PackageInfo.setMockInitialValues(
    appName: 'Ailurus',
    packageName: 'test.ailurus',
    version: '1.0',
    buildNumber: '1',
    buildSignature: '',
  );

  final cases = <({String name, Size size, double scale})>[
    (name: 'phone', size: const Size(360, 800), scale: 1),
    (name: 'desktop', size: const Size(1280, 800), scale: 1),
    (name: 'large text phone', size: const Size(360, 800), scale: 1.5),
  ];

  Future<GoRouter> pumpPage(
    WidgetTester tester, {
    required Size size,
    required double scale,
    required String location,
    List<EventRecord>? events,
    TargetPlatform? platform,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = GoRouter(
      initialLocation: location,
      routes: [
        GoRoute(path: '/', builder: (_, _) => const HomePage()),
        GoRoute(path: '/event/new', builder: (_, _) => const EventEditorPage()),
        GoRoute(path: '/settings', builder: (_, _) => const SettingsPage()),
      ],
    );
    addTearDown(router.dispose);
    final occurrences = (events ?? [_event()])
        .map(
          (event) => const OccurrenceCalculator().describe(
            event,
            DateTime(2025, 1, 1),
          ),
        )
        .toList();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syncSettingsProvider.overrideWith(_MemorySettings.new),
          sortedOccurrencesProvider.overrideWith(
            (ref) => AsyncData<List<EventOccurrence>>(occurrences),
          ),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          theme: AppTheme.light(AppColorPalette.material)
              .copyWith(platform: platform),
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    return router;
  }

  void expectWithinViewport(WidgetTester tester, Finder finder, Size viewport) {
    expect(finder, findsOneWidget);
    final rect = tester.getRect(finder);
    expect(rect.width, greaterThan(0));
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(viewport.width));
  }

  testWidgets('desktop sidebar filters and toolbar operate on real rows', (
    tester,
  ) async {
    EventRecord sample(
      String name, {
      EventType type = EventType.birthday,
      bool favorite = false,
      bool pinned = false,
    }) => _event().copyWith(
      id: name,
      title: name,
      personName: name,
      type: type,
      isFavorite: favorite,
      isPinned: pinned,
    );

    final events = [
      sample('Alice birthday', favorite: true),
      sample('Bob birthday', pinned: true),
      sample('Cora birthday'),
      sample('Dawn anniversary', type: EventType.anniversary, favorite: true),
      sample('Eden anniversary', type: EventType.anniversary),
    ];
    await pumpPage(
      tester,
      size: const Size(961, 690),
      scale: 1,
      location: '/',
      events: events,
    );

    void expectRows(Set<String> expected) {
      for (final event in events) {
        expect(
          find.text(event.displayTitle),
          expected.contains(event.displayTitle) ? findsOneWidget : findsNothing,
          reason: 'Unexpected row for ${event.displayTitle}',
        );
      }
      expect(tester.takeException(), isNull);
    }

    Future<void> tapControl(String key) async {
      final control = find.byKey(ValueKey(key));
      expect(
        control.hitTestable(),
        findsOneWidget,
        reason: '$key is reachable',
      );
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    const all = {
      'Alice birthday',
      'Bob birthday',
      'Cora birthday',
      'Dawn anniversary',
      'Eden anniversary',
    };
    final homeContext = tester.element(find.byType(HomePage));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('home-filter-upcoming')),
        matching: find.text(AppTexts.homeAll(homeContext)),
      ),
      findsOneWidget,
    );
    expectRows(all);
    await tapControl('home-filter-favorites');
    expectRows({'Alice birthday', 'Dawn anniversary'});
    await tapControl('home-filter-pinned');
    expectRows({'Bob birthday'});
    await tapControl('home-filter-birthday');
    expectRows({'Alice birthday', 'Bob birthday', 'Cora birthday'});
    await tapControl('home-filter-anniversary');
    expectRows({'Dawn anniversary', 'Eden anniversary'});
    await tapControl('home-filter-upcoming');
    expectRows(all);

    await tapControl('home-toolbar-search');
    final searchField = find.byKey(const ValueKey('home-desktop-search-field'));
    expect(searchField, findsOneWidget);
    expect(searchField.hitTestable(), findsOneWidget);
    final editable = find.descendant(
      of: searchField,
      matching: find.byType(EditableText),
    );
    expect(editable, findsOneWidget);
    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
    final searchBounds = tester.getRect(searchField);
    final toolbarSearch = find.byKey(const ValueKey('home-toolbar-search'));
    final toolbarAdd = find.byKey(const ValueKey('home-toolbar-add'));
    expect(toolbarSearch.hitTestable(), findsOneWidget);
    expect(toolbarAdd.hitTestable(), findsOneWidget);
    expect(
      searchBounds.right,
      lessThanOrEqualTo(tester.getRect(toolbarSearch).left),
    );
    expect(
      searchBounds.right,
      lessThanOrEqualTo(tester.getRect(find.text('Alice birthday')).left),
    );
    await tester.enterText(searchField, 'dAwN');
    await tester.pumpAndSettle();
    expectRows({'Dawn anniversary'});
    await tester.enterText(searchField, '');
    await tester.pumpAndSettle();
    expectRows(all);

    await tapControl('home-toolbar-add');
    expect(find.byType(EventEditorPage), findsOneWidget);
  });

  testWidgets('narrow large-text home supports search, filters and add', (
    tester,
  ) async {
    const favoriteName = 'Alexandra Catherine Montgomery birthday';
    const otherName = 'Our long-awaited anniversary celebration';
    const pinnedName = 'Victoria Elizabeth family gathering';
    final favorite = _event().copyWith(
      id: 'mobile-favorite',
      title: favoriteName,
      personName: favoriteName,
      isFavorite: true,
      isPinned: false,
    );
    final other = _event().copyWith(
      id: 'mobile-anniversary',
      title: otherName,
      personName: otherName,
      type: EventType.anniversary,
      isFavorite: false,
      isPinned: false,
    );
    final pinned = _event().copyWith(
      id: 'mobile-pinned',
      title: pinnedName,
      personName: pinnedName,
      isFavorite: false,
      isPinned: true,
    );
    await pumpPage(
      tester,
      size: const Size(331, 800),
      scale: 1.5,
      location: '/',
      events: [favorite, other, pinned],
    );
    final pageView = find.byKey(const ValueKey('home-mobile-tab-view'));
    final names = [favoriteName, otherName, pinnedName];

    // PageView may build neighbouring pages. Only count rows whose horizontal
    // center lies in the active page's viewport, even if vertically scrolled.
    void expectActiveRows(Set<String> expected) {
      expect(pageView, findsOneWidget);
      final viewport = tester.getRect(pageView);
      for (final name in names) {
        final rows = find.descendant(of: pageView, matching: find.text(name));
        final active = rows.evaluate().where((element) {
          final rect = tester.getRect(
            find.byElementPredicate(
              (candidate) => identical(candidate, element),
            ),
          );
          return rect.center.dx >= viewport.left &&
              rect.center.dx < viewport.right;
        });
        expect(
          active.isNotEmpty,
          expected.contains(name),
          reason: 'Active page row: $name',
        );
      }
      expect(tester.takeException(), isNull);
    }

    const all = {favoriteName, otherName, pinnedName};
    expectActiveRows(all);

    final context = tester.element(find.byType(HomePage));
    final search = find.byTooltip(
      MaterialLocalizations.of(context).searchFieldLabel,
    );
    final add = find.byKey(const ValueKey('home-mobile-add'));
    expect(search.hitTestable(), findsOneWidget);
    expect(add.hitTestable(), findsOneWidget);
    expect(
      tester.getRect(search).right,
      lessThanOrEqualTo(tester.getRect(add).left),
    );
    expect(find.byTooltip(AppTexts.syncNow(context)), findsNothing);
    await tester.tap(search);
    await tester.pumpAndSettle();
    final searchField = find.byType(TextField);
    expect(searchField.hitTestable(), findsOneWidget);
    await tester.enterText(searchField, 'celebration');
    await tester.pumpAndSettle();
    expectActiveRows({otherName});

    await tester.enterText(searchField, '');
    await tester.pumpAndSettle();
    expectActiveRows(all);
    final closeSearch = find.byTooltip(
      MaterialLocalizations.of(context).closeButtonTooltip,
    );
    expect(closeSearch.hitTestable(), findsOneWidget);
    await tester.tap(closeSearch);
    await tester.pumpAndSettle();

    final favorites = find.byKey(const ValueKey('home-mobile-favorites'));
    expect(favorites, findsOneWidget);
    await tester.ensureVisible(favorites);
    await tester.pumpAndSettle();
    expect(favorites.hitTestable(), findsOneWidget);
    await tester.tap(favorites);
    await tester.pumpAndSettle();
    expectActiveRows({favoriteName});

    final upcoming = find.byKey(const ValueKey('home-mobile-upcoming'));
    await tester.ensureVisible(upcoming);
    await tester.pumpAndSettle();
    expect(upcoming.hitTestable(), findsOneWidget);
    await tester.tap(upcoming);
    await tester.pumpAndSettle();
    expectActiveRows(all);

    final pinnedFilter = find.byKey(const ValueKey('home-mobile-pinned'));
    expect(pinnedFilter, findsOneWidget);
    await tester.ensureVisible(pinnedFilter);
    await tester.pumpAndSettle();
    expect(pinnedFilter.hitTestable(), findsOneWidget);
    await tester.tap(pinnedFilter);
    await tester.pumpAndSettle();
    expectActiveRows({pinnedName});

    await tester.ensureVisible(upcoming);
    await tester.pumpAndSettle();
    expect(upcoming.hitTestable(), findsOneWidget);
    await tester.tap(upcoming);
    await tester.pumpAndSettle();
    expectActiveRows(all);

    Future<void> tapTab(String name) async {
      final item = find.byKey(ValueKey('home-mobile-tab-$name'));
      expect(item, findsOneWidget);
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      expect(item.hitTestable(), findsOneWidget);
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    Future<void> tapScope(Finder scope) async {
      await tester.ensureVisible(scope);
      await tester.pumpAndSettle();
      expect(scope.hitTestable(), findsOneWidget);
      await tester.tap(scope);
      await tester.pumpAndSettle();
    }

    await tapTab('birthday');
    expectActiveRows({favoriteName, pinnedName});
    await tapScope(favorites);
    expectActiveRows({favoriteName});
    await tapTab('anniversary');
    expectActiveRows({});
    await tapTab('all');
    expectActiveRows({favoriteName});
    await tapScope(pinnedFilter);
    expectActiveRows({pinnedName});
    await tapTab('anniversary');
    expectActiveRows({});
    await tapTab('all');
    expectActiveRows({pinnedName});
    await tapScope(upcoming);
    expectActiveRows(all);

    Future<void> swipePage(double delta) async {
      await tester.ensureVisible(pageView);
      await tester.pumpAndSettle();
      final visible = tester
          .getRect(pageView)
          .intersect(const Rect.fromLTWH(0, 0, 331, 800));
      expect(visible.width, greaterThan(0));
      expect(visible.height, greaterThan(0));
      await tester.dragFrom(visible.center, Offset(delta, 0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await swipePage(-250);
    expectActiveRows({favoriteName, pinnedName});
    await swipePage(-250);
    expectActiveRows({otherName});
    await swipePage(-250);
    expectActiveRows({otherName});
    expect(find.byType(SettingsPage), findsNothing);
    await swipePage(250);
    expectActiveRows({favoriteName, pinnedName});
    await swipePage(250);
    expectActiveRows(all);

    expect(add.hitTestable(), findsOneWidget);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.byType(EventEditorPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('mobile navigation uses ${platform.name} controls', (
      tester,
    ) async {
      const birthdayName = 'Harper birthday';
      const anniversaryName = 'Harper anniversary';
      final birthday = _event().copyWith(
        id: 'platform-birthday',
        title: birthdayName,
        personName: birthdayName,
      );
      final anniversary = _event().copyWith(
        id: 'platform-anniversary',
        title: anniversaryName,
        personName: anniversaryName,
        type: EventType.anniversary,
      );
      await pumpPage(
        tester,
        size: const Size(331, 800),
        scale: 1.5,
        location: '/',
        events: [birthday, anniversary],
        platform: platform,
      );
      final isAndroid = platform == TargetPlatform.android;
      expect(
        find.byType(NavigationBar),
        isAndroid ? findsOneWidget : findsNothing,
      );
      expect(
        find.byType(CupertinoTabBar),
        isAndroid ? findsNothing : findsOneWidget,
      );

      final context = tester.element(find.byType(HomePage));
      final quickUpcoming = find.byKey(const ValueKey('home-mobile-upcoming'));
      expect(quickUpcoming, findsOneWidget);
      expect(
        find.descendant(
          of: quickUpcoming,
          matching: find.text(AppTexts.homeViewAll(context)),
        ),
        findsOneWidget,
      );
      // The event-list section keeps its existing Upcoming label.
      expect(find.text(AppTexts.homeUpcoming(context)), findsOneWidget);
      await tester.ensureVisible(quickUpcoming);
      await tester.pumpAndSettle();
      expect(quickUpcoming.hitTestable(), findsOneWidget);

      final view = find.byKey(const ValueKey('home-mobile-tab-view'));
      void expectPageRows(Set<String> expected) {
        final viewport = tester.getRect(view);
        for (final name in [birthdayName, anniversaryName]) {
          final rows = find.descendant(of: view, matching: find.text(name));
          final active = rows.evaluate().where((element) {
            final rect = tester.getRect(
              find.byElementPredicate(
                (candidate) => identical(candidate, element),
              ),
            );
            return rect.center.dx >= viewport.left &&
                rect.center.dx < viewport.right;
          });
          expect(active.isNotEmpty, expected.contains(name), reason: name);
        }
        expect(tester.takeException(), isNull);
      }

      Future<void> tapTab(String name) async {
        final tab = find.byKey(ValueKey('home-mobile-tab-$name'));
        expect(tab.hitTestable(), findsOneWidget);
        await tester.tap(tab);
        await tester.pumpAndSettle();
      }

      expectPageRows({birthdayName, anniversaryName});
      await tapTab('birthday');
      expectPageRows({birthdayName});
      await tapTab('anniversary');
      expectPageRows({anniversaryName});
      final settings = find.byKey(const ValueKey('home-mobile-tab-settings'));
      expect(settings.hitTestable(), findsOneWidget);
      await tester.tap(settings);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(HomePage), findsOneWidget);
      expectPageRows({anniversaryName});
      await tapTab('all');
      expectPageRows({birthdayName, anniversaryName});
    });
  }

  for (final variant in [
    ...cases,
    (name: 'design mock desktop', size: const Size(961, 690), scale: 1.0),
  ]) {
    testWidgets('home is usable on ${variant.name}', (tester) async {
      await pumpPage(
        tester,
        size: variant.size,
        scale: variant.scale,
        location: '/',
      );
      expect(find.text('Responsive Birthday'), findsWidgets);
      final isDesktop = variant.size.width >= 961;
      final context = tester.element(find.byType(HomePage));
      final add = isDesktop
          ? find.byTooltip(AppTexts.createDate(context))
          : find.byKey(const ValueKey('home-mobile-add'));
      expect(add, findsOneWidget);
      expect(add.hitTestable(), findsOneWidget);
      if (isDesktop) {
        expectWithinViewport(
          tester,
          find.byKey(const ValueKey('journal-home-wide')),
          variant.size,
        );
      } else {
        expect(find.byKey(const ValueKey('journal-home-wide')), findsNothing);
      }
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.byType(EventEditorPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final variant in cases) {
    testWidgets('editor fields and save are reachable on ${variant.name}', (
      tester,
    ) async {
      await pumpPage(
        tester,
        size: variant.size,
        scale: variant.scale,
        location: '/event/new',
      );
      final fields = find.byType(TextFormField);
      expect(fields, findsWidgets);
      await tester.ensureVisible(fields.first);
      expect(fields.first.hitTestable(), findsOneWidget);
      await tester.enterText(fields.first, 'Journal entry');
      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(EventEditorPage));
      final save = find.byTooltip(AppTexts.createDate(context));
      expect(save, findsOneWidget);
      expect(save.hitTestable(), findsOneWidget);
      if (variant.size.width == 1280) {
        expectWithinViewport(
          tester,
          find.byKey(const ValueKey('journal-editor-wide')),
          variant.size,
        );
      } else {
        expect(find.byKey(const ValueKey('journal-editor-wide')), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('settings controls are reachable on ${variant.name}', (
      tester,
    ) async {
      await pumpPage(
        tester,
        size: variant.size,
        scale: variant.scale,
        location: '/settings',
      );
      final context = tester.element(find.byType(SettingsPage));
      final appearance = find.text(AppTexts.appearance(context));
      expect(appearance, findsOneWidget);
      final save = find.text(AppTexts.saveSyncSettings(context));
      await tester.scrollUntilVisible(
        save,
        250,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      await tester.pumpAndSettle();
      expect(save.hitTestable(), findsOneWidget);
      if (variant.size.width == 1280) {
        final content = find.byKey(const ValueKey('journal-settings-content'));
        expectWithinViewport(tester, content, variant.size);
        expect(tester.getSize(content).width, lessThan(variant.size.width));
      }
      expect(tester.takeException(), isNull);
    });
  }
}

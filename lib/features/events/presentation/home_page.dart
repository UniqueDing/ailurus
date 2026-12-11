import 'dart:math';

import 'package:ailurus/app/theme/app_theme.dart';
import 'package:ailurus/core/calendar/calendar_type.dart';
import 'package:ailurus/features/events/application/android_calendar.dart';
import 'package:ailurus/features/events/application/providers.dart';
import 'package:ailurus/features/events/domain/event_models.dart';
import 'package:ailurus/features/settings/application/sync_settings_controller.dart';
import 'package:ailurus/l10n/app_texts.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lunar/lunar.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

enum _HomeFilter { upcoming, favorites, pinned, birthday, anniversary }

String _filterLabel(BuildContext context, _HomeFilter filter) =>
    switch (filter) {
      _HomeFilter.upcoming => AppTexts.homeUpcoming(context),
      _HomeFilter.favorites => AppTexts.favorite(context),
      _HomeFilter.pinned => AppTexts.pinned(context),
      _HomeFilter.birthday => AppTexts.birthday(context),
      _HomeFilter.anniversary => AppTexts.anniversary(context),
    };

String _desktopFilterLabel(BuildContext context, _HomeFilter filter) =>
    filter == _HomeFilter.upcoming
    ? AppTexts.homeAll(context)
    : _filterLabel(context, filter);

bool _matchesFilter(EventOccurrence item, _HomeFilter filter) =>
    switch (filter) {
      _HomeFilter.upcoming => true,
      _HomeFilter.favorites => item.record.isFavorite,
      _HomeFilter.pinned => item.record.isPinned,
      _HomeFilter.birthday => item.record.type == EventType.birthday,
      _HomeFilter.anniversary => item.record.type == EventType.anniversary,
    };

class _HomePageState extends ConsumerState<HomePage> {
  late final int _sloganIndex;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _desktopSearchFocusNode = FocusNode();
  _HomeFilter _filter = _HomeFilter.upcoming;
  _HomeFilter _mobileScope = _HomeFilter.upcoming;
  int _mobileCategoryIndex = 0;
  final PageController _mobilePages = PageController();
  bool _searchExpanded = false;

  @override
  void initState() {
    super.initState();
    _sloganIndex = Random().nextInt(10000);
    _searchController.addListener(() {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _mobilePages.dispose();
    _searchFocusNode.dispose();
    _desktopSearchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    final bool next = !_searchExpanded;
    if (!next) {
      _searchFocusNode.unfocus();
      _searchController.clear();
    }
    setState(() => _searchExpanded = next);
    if (_searchExpanded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _searchFocusNode.requestFocus();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<EventOccurrence>> occurrences = ref.watch(
      sortedOccurrencesProvider,
    );
    final SyncUiState syncUiState = ref.watch(syncSettingsProvider);
    final ThemeData theme = Theme.of(context);
    final bool defaultLight =
        theme.brightness == Brightness.light &&
        syncUiState.settings.colorPalette == AppColorPalette.material;
    final ColorScheme colorScheme = defaultLight
        ? theme.colorScheme.copyWith(
            primary: const Color(0xFF0068D9),
            onPrimary: Colors.white,
            primaryContainer: const Color(0xFFDCEBFF),
            onPrimaryContainer: const Color(0xFF123E74),
            surface: Colors.white,
            onSurface: const Color(0xFF1D1D1F),
          )
        : theme.colorScheme;
    final ThemeData homeTheme = theme.copyWith(
      colorScheme: colorScheme,
      textTheme: ThemeData(brightness: theme.brightness).textTheme.apply(
        bodyColor: colorScheme.onSurface,
        displayColor: colorScheme.onSurface,
      ),
      scaffoldBackgroundColor: defaultLight
          ? const Color(0xFFF2F2F7)
          : theme.scaffoldBackgroundColor,
      cardTheme: defaultLight
          ? theme.cardTheme.copyWith(color: Colors.white)
          : theme.cardTheme,
      floatingActionButtonTheme: defaultLight
          ? theme.floatingActionButtonTheme.copyWith(
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
            )
          : theme.floatingActionButtonTheme,
    );

    final bool wide =
        MediaQuery.sizeOf(context).width >= 900 &&
        MediaQuery.textScalerOf(context).scale(1) <= 1.2;
    final actionStyle = IconButton.styleFrom(
      foregroundColor: colorScheme.onSurface,
      iconSize: 20,
      side: BorderSide(color: colorScheme.onSurface.withValues(alpha: .22)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
    final Widget searchAction = IconButton.outlined(
      key: const ValueKey('home-toolbar-search'),
      style: actionStyle,
      tooltip: !wide && _searchExpanded
          ? MaterialLocalizations.of(context).closeButtonTooltip
          : MaterialLocalizations.of(context).searchFieldLabel,
      onPressed: wide ? _desktopSearchFocusNode.requestFocus : _toggleSearch,
      icon: Icon(
        !wide && _searchExpanded ? Icons.close_rounded : Icons.search_rounded,
      ),
    );
    final AppBar toolbar = AppBar(
      automaticallyImplyLeading: false,
      leading: wide ? null : searchAction,
      title: !wide && _searchExpanded
          ? TextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: AppTexts.searchHint(context),
                border: InputBorder.none,
                isDense: true,
              ),
            )
          : wide
          ? Text(
              '${AppTexts.appTitle(context)}  /  ${_desktopFilterLabel(context, _filter)}',
              style: homeTheme.textTheme.labelMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: .6),
              ),
              overflow: TextOverflow.ellipsis,
            )
          : Text(
              AppTexts.appTitle(context),
              style: homeTheme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      actions: <Widget>[
        if (wide) searchAction,
        if (wide)
          IconButton.outlined(
            style: actionStyle,
            tooltip: AppTexts.syncNow(context),
            onPressed: syncUiState.isSyncing
                ? null
                : () async {
                    await ref.read(syncSettingsProvider.notifier).syncNow();
                    if (!context.mounted) {
                      return;
                    }
                    final SyncUiState latest = ref.read(syncSettingsProvider);
                    final String message =
                        latest.statusMessage ??
                        (AppTexts.isZh(context) ? '同步已完成。' : 'Sync finished.');
                    final bool hasError =
                        latest.settings.lastSyncError?.isNotEmpty == true;
                    final ScaffoldMessengerState messenger =
                        ScaffoldMessenger.of(context);
                    messenger.hideCurrentSnackBar();
                    messenger.showSnackBar(
                      SnackBar(
                        content: Row(
                          children: <Widget>[
                            Icon(
                              hasError
                                  ? Icons.error_outline_rounded
                                  : Icons.check_circle_outline_rounded,
                              size: 18,
                              color: hasError
                                  ? colorScheme.onErrorContainer
                                  : colorScheme.onPrimaryContainer,
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: Text(message)),
                          ],
                        ),
                        behavior: SnackBarBehavior.floating,
                        margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        backgroundColor: hasError
                            ? colorScheme.errorContainer
                            : colorScheme.primaryContainer,
                        showCloseIcon: true,
                        closeIconColor: hasError
                            ? colorScheme.onErrorContainer
                            : colorScheme.onPrimaryContainer,
                        duration: const Duration(seconds: 3),
                      ),
                    );
                  },
            icon: syncUiState.isSyncing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_rounded),
          ),
        if (wide)
          IconButton.outlined(
            style: actionStyle,
            tooltip: AppTexts.settings(context),
            onPressed: () => context.push('/settings'),
            icon: const Icon(Icons.tune_rounded),
          ),
        IconButton.filled(
          key: ValueKey(wide ? 'home-toolbar-add' : 'home-mobile-add'),
          style: IconButton.styleFrom(
            backgroundColor: colorScheme.primary,
            foregroundColor: colorScheme.onPrimary,
            iconSize: 20,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          tooltip: AppTexts.createDate(context),
          onPressed: () => context.push('/event/new'),
          icon: const Icon(Icons.add),
        ),
      ],
    );

    return Theme(
      data: homeTheme,
      child: Scaffold(
        appBar: wide ? null : toolbar,
        bottomNavigationBar: wide
            ? null
            : _MobileCategoryTabs(
                selected: _mobileCategoryIndex,
                onSelected: (index) {
                  if (index == 3) {
                    context.push('/settings');
                  } else {
                    _mobilePages.animateToPage(
                      index,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                    );
                  }
                },
              ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, viewport) {
              if (!wide) {
                const categories = <_HomeFilter>[
                  _HomeFilter.upcoming,
                  _HomeFilter.birthday,
                  _HomeFilter.anniversary,
                ];
                final category = categories[_mobileCategoryIndex];
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _todayLabel(context),
                            style: homeTheme.textTheme.labelLarge?.copyWith(
                              color: colorScheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 12),
                          occurrences.maybeWhen(
                            data: (items) => _MobileOverview(
                              items: items
                                  .where(
                                    (item) => _matchesFilter(item, category),
                                  )
                                  .toList(),
                              filter: _mobileScope,
                              onFilterChanged: (value) =>
                                  setState(() => _mobileScope = value),
                            ),
                            orElse: () => const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: PageView(
                        key: const ValueKey('home-mobile-tab-view'),
                        controller: _mobilePages,
                        onPageChanged: (index) =>
                            setState(() => _mobileCategoryIndex = index),
                        children: [
                          for (final category in categories)
                            SingleChildScrollView(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                12,
                                16,
                                104,
                              ),
                              child: _EventsPanel(
                                wide: false,
                                occurrences: occurrences,
                                filter: _mobileScope,
                                category: category,
                                searchQuery: _searchController.text,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              }
              return SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  wide ? 28 : 16,
                  12,
                  wide ? 28 : 16,
                  104,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1160),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: ColoredBox(
                        color: colorScheme.surface,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  width: 224,
                                  height: double.infinity,
                                  color: Color.alphaBlend(
                                    colorScheme.onSurface.withValues(
                                      alpha: theme.brightness == Brightness.dark
                                          ? 0.07
                                          : 0.06,
                                    ),
                                    colorScheme.surface,
                                  ),
                                ),
                              ),
                            ),
                            Row(
                              key: const ValueKey('journal-home-wide'),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                SizedBox(
                                  width: 224,
                                  child: _HomeSidebar(
                                    selected: _filter,
                                    onSelected: (value) =>
                                        setState(() => _filter = value),
                                    occurrences: occurrences,
                                    searchController: _searchController,
                                    searchFocusNode: _desktopSearchFocusNode,
                                    sloganIndex: _sloganIndex,
                                    minHeight: max(
                                      440.0,
                                      viewport.maxHeight - 24,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      SizedBox(
                                        height: kToolbarHeight,
                                        child: toolbar,
                                      ),
                                      const Divider(height: 1),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          34,
                                          32,
                                          34,
                                          32,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            _HeroPanel(
                                              dateLabel: _todayLabel(context),
                                              title: _desktopFilterLabel(
                                                context,
                                                _filter,
                                              ),
                                            ),
                                            const SizedBox(height: 24),
                                            _DesktopEventsPanel(
                                              occurrences: occurrences,
                                              filter: _filter,
                                              searchQuery:
                                                  _searchController.text,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  String _todayLabel(BuildContext context) {
    final String locale = Localizations.localeOf(context).toString();
    return DateFormat.yMMMMEEEEd(locale).format(DateTime.now());
  }
}

class _OverviewTile extends StatelessWidget {
  const _OverviewTile({
    required this.label,
    required this.count,
    required this.icon,
    required this.tone,
    required this.onTap,
    this.controlKey,
    this.selected,
  });
  final String label;
  final int count;
  final IconData icon;
  final Color tone;
  final VoidCallback onTap;
  final Key? controlKey;
  final bool? selected;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: selected == true
          ? colors.primaryContainer
          : colors.onSurface.withValues(
              alpha: theme.brightness == Brightness.dark ? .08 : .045,
            ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: selected == true
            ? BorderSide(color: colors.primary.withValues(alpha: .65))
            : BorderSide.none,
      ),
      child: Semantics(
        selected: selected,
        child: InkWell(
          key: controlKey,
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: tone,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        icon,
                        size: 15,
                        color:
                            ThemeData.estimateBrightnessForColor(tone) ==
                                Brightness.light
                            ? Colors.black
                            : Colors.white,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      NumberFormat.decimalPattern(
                        Localizations.localeOf(context).toString(),
                      ).format(count),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: selected == true
                            ? colors.onPrimaryContainer
                            : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: selected == true ? colors.onPrimaryContainer : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopEventsPanel extends StatelessWidget {
  const _DesktopEventsPanel({
    required this.occurrences,
    required this.filter,
    required this.searchQuery,
  });
  final AsyncValue<List<EventOccurrence>> occurrences;
  final _HomeFilter filter;
  final String searchQuery;

  @override
  Widget build(BuildContext context) => occurrences.when(
    data: (items) {
      if (items.isEmpty) {
        return _EmptyState(onAdd: () => context.push('/event/new'));
      }
      final query = searchQuery.trim().toLowerCase();
      final visible = items.where((item) {
        final record = item.record;
        final haystack = [
          record.displayTitle,
          record.title,
          record.personName ?? '',
          record.note ?? '',
        ].join(' ').toLowerCase();
        return _matchesFilter(item, filter) &&
            (query.isEmpty || haystack.contains(query));
      }).toList()..sort((a, b) => a.nextDate.compareTo(b.nextDate));
      if (visible.isEmpty) return Text(AppTexts.noSearchResult(context));
      final pinned = visible.where((item) => item.record.isPinned).toList();
      final groups = <String, List<EventOccurrence>>{};
      final now = DateTime.now();
      final locale = Localizations.localeOf(context).toString();
      for (final item in visible.where((item) => !item.record.isPinned)) {
        final date = item.nextDate;
        final label = date.year == now.year && date.month == now.month
            ? AppTexts.homeThisMonth(context)
            : date.year == now.year + 1
            ? '${AppTexts.homeNextYear(context)} · ${DateFormat.MMM(locale).format(date)}'
            : DateFormat.yMMMM(locale).format(date);
        groups.putIfAbsent(label, () => []).add(item);
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (pinned.isNotEmpty) ...[
            _Section(
              title: AppTexts.pinned(context),
              items: pinned,
              wide: true,
            ),
            const SizedBox(height: 12),
          ],
          for (final entry in groups.entries) ...[
            _Section(title: entry.key, items: entry.value, wide: true),
            const SizedBox(height: 12),
          ],
        ],
      );
    },
    loading: () => const Center(child: CircularProgressIndicator()),
    error: (error, _) => Text(AppTexts.unableLoadDates(context, error)),
  );
}

class _MobileCategoryTabs extends StatelessWidget {
  const _MobileCategoryTabs({required this.selected, required this.onSelected});
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final labels = [
      AppTexts.homeAll(context),
      AppTexts.birthday(context),
      AppTexts.anniversary(context),
      AppTexts.settings(context),
    ];
    const keys = ['all', 'birthday', 'anniversary', 'settings'];
    const icons = [
      Icons.calendar_today_outlined,
      Icons.cake_outlined,
      Icons.favorite_border_rounded,
      Icons.settings_outlined,
    ];
    const selectedIcons = [
      Icons.calendar_today_rounded,
      Icons.cake_rounded,
      Icons.favorite_rounded,
      Icons.settings_rounded,
    ];
    final bool cupertino =
        theme.platform == TargetPlatform.iOS ||
        theme.platform == TargetPlatform.macOS;
    if (cupertino) {
      return CupertinoTabBar(
        currentIndex: selected,
        onTap: onSelected,
        backgroundColor: theme.colorScheme.surface,
        activeColor: theme.colorScheme.primary,
        inactiveColor: theme.colorScheme.onSurface.withValues(alpha: .7),
        items: [
          for (var index = 0; index < labels.length; index++)
            BottomNavigationBarItem(
              icon: Icon(
                selected == index ? selectedIcons[index] : icons[index],
                size: 24,
                key: ValueKey('home-mobile-tab-${keys[index]}'),
              ),
              label: labels[index],
            ),
        ],
      );
    }
    return NavigationBar(
      selectedIndex: selected,
      onDestinationSelected: onSelected,
      backgroundColor: theme.colorScheme.surface,
      indicatorColor: theme.colorScheme.primaryContainer,
      destinations: [
        for (var index = 0; index < labels.length; index++)
          NavigationDestination(
            icon: Icon(
              selected == index ? selectedIcons[index] : icons[index],
              size: 24,
              key: ValueKey('home-mobile-tab-${keys[index]}'),
            ),
            label: labels[index],
          ),
      ],
    );
  }
}

class _MobileOverview extends StatelessWidget {
  const _MobileOverview({
    required this.items,
    required this.filter,
    required this.onFilterChanged,
  });
  final List<EventOccurrence> items;
  final _HomeFilter filter;
  final ValueChanged<_HomeFilter> onFilterChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final filters = [
      _HomeFilter.upcoming,
      _HomeFilter.favorites,
      _HomeFilter.pinned,
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final bool threeAcross =
            constraints.maxWidth >= 360 &&
            MediaQuery.textScalerOf(context).scale(1) <= 1.2;
        final double tileWidth =
            (constraints.maxWidth - (threeAcross ? 20 : 10)) /
            (threeAcross ? 3 : 2);
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final option in filters)
              SizedBox(
                width: tileWidth,
                child: _OverviewTile(
                  controlKey: ValueKey('home-mobile-${option.name}'),
                  selected: option == filter,
                  label: option == _HomeFilter.upcoming
                      ? AppTexts.homeViewAll(context)
                      : _filterLabel(context, option),
                  count: items
                      .where((item) => _matchesFilter(item, option))
                      .length,
                  icon: switch (option) {
                    _HomeFilter.upcoming => Icons.calendar_today_rounded,
                    _HomeFilter.favorites => Icons.star_rounded,
                    _ => Icons.push_pin_rounded,
                  },
                  tone: switch (option) {
                    _HomeFilter.upcoming => colors.primary,
                    _HomeFilter.favorites => const Color(0xFFAD6700),
                    _ => colors.onSurface.withValues(alpha: .65),
                  },
                  onTap: () => onFilterChanged(option),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _EventsPanel extends StatelessWidget {
  const _EventsPanel({
    required this.occurrences,
    required this.filter,
    required this.category,
    required this.searchQuery,
    required this.wide,
  });

  final AsyncValue<List<EventOccurrence>> occurrences;
  final _HomeFilter filter;
  final _HomeFilter category;
  final String searchQuery;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return occurrences.when(
      data: (List<EventOccurrence> items) {
        if (items.isEmpty) {
          return _EmptyState(onAdd: () => context.push('/event/new'));
        }

        final String query = searchQuery.trim().toLowerCase();
        List<EventOccurrence> filteredAll = List<EventOccurrence>.from(items);

        if (query.isNotEmpty) {
          filteredAll = filteredAll.where((EventOccurrence occurrence) {
            final EventRecord record = occurrence.record;
            final String haystack = <String>[
              record.displayTitle,
              record.title,
              record.personName ?? '',
              record.note ?? '',
            ].join(' ').toLowerCase();
            return haystack.contains(query);
          }).toList();
        }
        filteredAll = filteredAll
            .where(
              (item) =>
                  _matchesFilter(item, filter) &&
                  _matchesFilter(item, category),
            )
            .toList();

        final List<EventOccurrence> pinned = filteredAll
            .where((item) => item.record.isPinned)
            .toList();
        final List<EventOccurrence> recentBase = filteredAll
            .where((item) => !item.record.isPinned)
            .toList();
        final List<EventOccurrence> recent = recentBase;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (pinned.isNotEmpty) ...<Widget>[
              _Section(
                title: AppTexts.pinned(context),
                items: pinned,
                wide: wide,
              ),
              const SizedBox(height: 8),
            ],
            if (filter != _HomeFilter.pinned)
              Text(
                _filterLabel(context, filter),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (filter != _HomeFilter.pinned) const SizedBox(height: 10),
            if (recent.isNotEmpty) _EventGroup(items: recent, wide: wide),
            if (recent.isNotEmpty) const SizedBox(height: 12),
            if (pinned.isEmpty && recent.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  AppTexts.noSearchResult(context),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
          ],
        );
      },
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: CircularProgressIndicator(),
        ),
      ),
      error: (Object error, StackTrace _) => Text(
        AppTexts.unableLoadDates(context, error),
        style: theme.textTheme.bodyMedium,
      ),
    );
  }
}

class _HomeSidebar extends StatelessWidget {
  const _HomeSidebar({
    required this.selected,
    required this.onSelected,
    required this.occurrences,
    required this.sloganIndex,
    required this.minHeight,
    required this.searchController,
    required this.searchFocusNode,
  });
  final _HomeFilter selected;
  final ValueChanged<_HomeFilter> onSelected;
  final AsyncValue<List<EventOccurrence>> occurrences;
  final int sloganIndex;
  final double minHeight;
  final TextEditingController searchController;
  final FocusNode searchFocusNode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      constraints: BoxConstraints(minHeight: minHeight),
      padding: const EdgeInsets.fromLTRB(12, 20, 12, 22),
      child: Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 14),
              child: Text(
                AppTexts.appTitle(context),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextField(
              key: const ValueKey('home-desktop-search-field'),
              controller: searchController,
              focusNode: searchFocusNode,
              textInputAction: TextInputAction.search,
              style: theme.textTheme.bodyMedium,
              decoration: InputDecoration(
                hintText: AppTexts.searchHint(context),
                isDense: true,
                filled: true,
                fillColor: colors.onSurface.withValues(alpha: .08),
                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                suffixIcon: searchController.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: MaterialLocalizations.of(context)
                            .clearButtonTooltip,
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: searchController.clear,
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(7),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 18),
            for (final filter in _HomeFilter.values) ...[
              if (filter == _HomeFilter.birthday)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 20, 10, 6),
                  child: Text(
                    AppTexts.homeEventTypes(context),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurface.withValues(alpha: .65),
                    ),
                  ),
                ),
              _SidebarFilterRow(
                filter: filter,
                selected: selected == filter,
                count: occurrences.maybeWhen(
                  data: (items) => items
                      .where((item) => _matchesFilter(item, filter))
                      .length,
                  orElse: () => null,
                ),
                onTap: () => onSelected(filter),
              ),
            ],
            const SizedBox(height: 24),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 16, 10, 0),
              child: Text(
                AppTexts.heroSloganByIndex(context, sloganIndex),
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarFilterRow extends StatelessWidget {
  const _SidebarFilterRow({
    required this.filter,
    required this.selected,
    required this.count,
    required this.onTap,
  });
  final _HomeFilter filter;
  final bool selected;
  final int? count;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final icon = switch (filter) {
      _HomeFilter.upcoming => Icons.calendar_month_outlined,
      _HomeFilter.favorites => Icons.star_rounded,
      _HomeFilter.pinned => Icons.push_pin_rounded,
      _HomeFilter.birthday => Icons.cake_outlined,
      _HomeFilter.anniversary => Icons.favorite_border_rounded,
    };
    final tone = switch (filter) {
      _HomeFilter.upcoming => colors.primary,
      _HomeFilter.favorites => const Color(0xFFAD6700),
      _HomeFilter.pinned => colors.onSurface.withValues(alpha: .65),
      _HomeFilter.birthday =>
        theme.brightness == Brightness.dark
            ? const Color(0xFFFF817B)
            : const Color(0xFFC53632),
      _HomeFilter.anniversary =>
        theme.brightness == Brightness.dark
            ? const Color(0xFFC698F1)
            : const Color(0xFF8154AB),
    };
    return Semantics(
      selected: selected,
      child: Tooltip(
        message: _desktopFilterLabel(context, filter),
        excludeFromSemantics: true,
        child: Material(
          color: selected ? colors.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            key: ValueKey('home-filter-${filter.name}'),
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                child: Row(
                  children: [
                    Icon(icon, size: 18, color: tone),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _desktopFilterLabel(context, filter),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (count != null)
                      Text(
                        NumberFormat.decimalPattern(
                          Localizations.localeOf(context).toString(),
                        ).format(count),
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroPanel extends StatelessWidget {
  const _HeroPanel({required this.dateLabel, this.title});
  final String dateLabel;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          dateLabel,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Semantics(
          header: true,
          child: Text(
            title ?? AppTexts.appTitle(context),
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
            ),
          ),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.items,
    required this.wide,
  });

  final String title;
  final List<EventOccurrence> items;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 10),
          _EventGroup(items: items, wide: wide),
        ],
      ),
    );
  }
}

class _EventGroup extends StatelessWidget {
  const _EventGroup({required this.items, required this.wide});
  final List<EventOccurrence> items;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide) const Divider(height: 1),
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) Divider(height: 1, indent: wide ? 0 : 72),
          _EventCard(item: items[i]),
        ],
        if (wide) const Divider(height: 1),
      ],
    );
    if (wide) return Material(color: Colors.transparent, child: content);
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: content,
    );
  }
}

class _EventCard extends ConsumerWidget {
  const _EventCard({required this.item});

  final EventOccurrence item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    return GestureDetector(
      onLongPressStart: (details) =>
          _showActionsMenu(context, ref, details.globalPosition),
      onSecondaryTapDown: (details) =>
          _showActionsMenu(context, ref, details.globalPosition),
      child: InkWell(
        onTap: () => context.push('/event/${item.record.id}'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final bool sideBySide =
                  constraints.maxWidth >= 240 &&
                  MediaQuery.textScalerOf(context).scale(1) <= 1.2;
              final metadata = <Widget>[
                if (item.record.isPinned)
                  Text(
                    AppTexts.pinned(context),
                    style: theme.textTheme.bodySmall,
                  ),
                if (_lunarNextDateText(context) case final String lunarText)
                  Text(lunarText, style: theme.textTheme.bodySmall),
                if (_ageWidget(context, theme) case final Widget ageWidget)
                  ageWidget,
              ];
              final Widget identity = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Flexible(child: _nameWidget(theme)),
                      const SizedBox(width: 4),
                      Tooltip(
                        message: item.record.type == EventType.birthday
                            ? AppTexts.birthday(context)
                            : AppTexts.anniversary(context),
                        child: Icon(
                          item.record.type == EventType.birthday
                              ? Icons.cake_outlined
                              : Icons.favorite_border_rounded,
                          size: 16,
                          color: colorScheme.onSurface.withValues(alpha: .75),
                        ),
                      ),
                    ],
                  ),
                  if (metadata.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 2),
                    Wrap(spacing: 6, runSpacing: 2, children: metadata),
                  ],
                  if (_noteText.isNotEmpty)
                    Text(
                      _noteText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                ],
              );
              final Widget countdown = Text(
                _countdownLabel(context),
                textAlign: sideBySide ? TextAlign.end : TextAlign.start,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.75),
                  fontWeight: FontWeight.w600,
                ),
              );
              final Widget menu = Builder(
                builder: (buttonContext) => IconButton(
                  tooltip: MaterialLocalizations.of(context).showMenuTooltip,
                  icon: const Icon(Icons.more_vert_rounded),
                  onPressed: () {
                    final box = buttonContext.findRenderObject()! as RenderBox;
                    _showActionsMenu(
                      context,
                      ref,
                      box.localToGlobal(
                        Offset(box.size.width / 2, box.size.height),
                      ),
                    );
                  },
                ),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Semantics(
                        label: DateFormat.yMMMMd(
                          Localizations.localeOf(context).toString(),
                        ).format(item.nextDate),
                        child: ExcludeSemantics(
                          child: SizedBox(
                            width:
                                (44 * MediaQuery.textScalerOf(context).scale(1))
                                    .clamp(44, 72)
                                    .toDouble(),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  DateFormat.MMM(
                                    Localizations.localeOf(context).toString(),
                                  ).format(item.nextDate),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colorScheme.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                                Text(
                                  NumberFormat.decimalPattern(
                                    Localizations.localeOf(context).toString(),
                                  ).format(item.nextDate.day),
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: identity),
                      if (item.record.isFavorite)
                        Icon(
                          Icons.star_rounded,
                          size: 18,
                          color: colorScheme.secondary,
                        ),
                      if (sideBySide) ...<Widget>[
                        const SizedBox(width: 8),
                        SizedBox(
                          width: constraints.maxWidth >= 480 ? 130 : 72,
                          child: countdown,
                        ),
                      ],
                      menu,
                    ],
                  ),
                  if (!sideBySide) ...<Widget>[
                    const SizedBox(height: 8),
                    countdown,
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _showActionsMenu(
    BuildContext context,
    WidgetRef ref,
    Offset globalPosition,
  ) async {
    final RenderBox overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final String? action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'pin',
          child: Text(
            item.record.isPinned
                ? AppTexts.unpin(context)
                : AppTexts.pin(context),
          ),
        ),
        PopupMenuItem<String>(
          value: 'favorite',
          child: Text(
            item.record.isFavorite
                ? AppTexts.unfavorite(context)
                : AppTexts.favorite(context),
          ),
        ),
        PopupMenuItem<String>(
          value: 'delete',
          child: Text(AppTexts.delete(context)),
        ),
      ],
    );

    if (action == null) {
      return;
    }
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final calendar = ref.read(androidCalendarProvider);
    final calendarWarning = AppTexts.androidCalendarDeleteWarning(context);
    final calendarOffWarning = AppTexts.androidCalendarDeleteOff(context);
    final settingsLabel = AppTexts.settings(context);
    final router = GoRouter.of(context);
    final deleteFailed = AppTexts.eventDeleteFailed(context);
    final saveFailed = AppTexts.eventSaveFailed(context);

    try {
      if (action == 'pin') {
        await _togglePinned(ref);
      } else if (action == 'favorite') {
        await _toggleFavorite(ref);
      } else if (action == 'delete') {
        await ref.read(eventRepositoryProvider).delete(item.record.id);
        try {
          final removed = await calendar.remove(item.record.id);
          if (!removed && calendar.isSupported) {
            try {
              final status = await calendar.status();
              if (status.calendarId == null && messenger.mounted) {
                messenger.showSnackBar(
                  SnackBar(content: Text(calendarOffWarning)),
                );
              }
            } catch (_) {
              // The delete succeeded locally; status is only used for guidance.
            }
          }
        } catch (_) {
          if (messenger.mounted) {
            messenger.showSnackBar(
              SnackBar(
                content: Text(calendarWarning),
                duration: const Duration(seconds: 9),
                action: SnackBarAction(
                  label: settingsLabel,
                  onPressed: () => router.push('/settings'),
                ),
              ),
            );
          }
        }
      }
    } catch (_) {
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(action == 'delete' ? deleteFailed : saveFailed),
          ),
        );
      }
    }
  }

  String _countdownLabel(BuildContext context) {
    if (item.isToday) {
      return AppTexts.today(context);
    }
    if (item.daysUntil == 1) {
      return AppTexts.tomorrow(context);
    }
    return AppTexts.inDays(context, item.daysUntil);
  }

  String get _noteText => item.record.note?.trim() ?? '';

  Future<void> _togglePinned(WidgetRef ref) {
    final EventRecord updated = item.record.copyWith(
      isPinned: !item.record.isPinned,
      updatedAt: DateTime.now(),
    );
    return ref.read(eventRepositoryProvider).save(updated);
  }

  Future<void> _toggleFavorite(WidgetRef ref) {
    final EventRecord updated = item.record.copyWith(
      isFavorite: !item.record.isFavorite,
      updatedAt: DateTime.now(),
    );
    return ref.read(eventRepositoryProvider).save(updated);
  }

  Widget _nameWidget(ThemeData theme) {
    return Text(
      item.record.displayTitle,
      style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w700),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget? _ageWidget(BuildContext context, ThemeData theme) {
    if (item.record.type != EventType.birthday ||
        item.occurrenceNumber == null) {
      return null;
    }
    return Text(
      AppTexts.ageYears(context, item.occurrenceNumber!),
      style: theme.textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurface,
        fontWeight: FontWeight.w800,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  String? _lunarNextDateText(BuildContext context) {
    if (item.record.calendarType != CalendarType.chineseLunar) {
      return null;
    }
    final Lunar lunar = Solar.fromDate(item.nextDate).getLunar();
    final bool isLeap = lunar.getMonth() < 0;
    if (AppTexts.isZh(context)) {
      return '农历 ${LunarCn.month(lunar.getMonth().abs(), leap: isLeap)}${LunarCn.day(lunar.getDay())}';
    }
    final int month = lunar.getMonth().abs();
    final int day = lunar.getDay();
    final String leap = isLeap ? ' (Leap)' : '';
    return 'Lunar M$month D$day$leap';
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: colorScheme.secondaryContainer.withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Icon(
              Icons.auto_awesome_rounded,
              size: 36,
              color: colorScheme.onSecondaryContainer,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            AppTexts.startHint(context),
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: Text(AppTexts.addFirst(context)),
          ),
        ],
      ),
    );
  }
}

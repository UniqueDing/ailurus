import 'package:ailurus/app/theme/app_theme.dart';
import 'package:ailurus/features/events/application/android_calendar.dart';
import 'package:ailurus/features/settings/application/sync_settings_controller.dart';
import 'package:ailurus/generated/l10n/app_localizations.dart';
import 'package:ailurus/l10n/app_texts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  late final TextEditingController _serverController;
  late final TextEditingController _userController;
  late final TextEditingController _passwordController;
  late final TextEditingController _calendarController;
  late bool _allowInsecureTls;
  late AppThemeMode _themeMode;
  late AppColorPalette _colorPalette;
  String _appVersionLabel = 'Ailurus';
  bool _hasLocalEdits = false;
  bool _isSyncingFromState = false;

  @override
  void initState() {
    super.initState();
    final SyncSettings settings = ref.read(syncSettingsProvider).settings;
    _serverController = TextEditingController(text: settings.serverUrl);
    _userController = TextEditingController(text: settings.username);
    _passwordController = TextEditingController(text: settings.password);
    _calendarController = TextEditingController(text: settings.calendarPath);
    _allowInsecureTls = settings.allowInsecureTls;
    _themeMode = settings.themeMode;
    _colorPalette = settings.colorPalette;
    _serverController.addListener(_markLocalEdit);
    _userController.addListener(_markLocalEdit);
    _passwordController.addListener(_markLocalEdit);
    _calendarController.addListener(_markLocalEdit);
    _loadAppVersion();
  }

  Future<void> _loadAppVersion() async {
    final PackageInfo packageInfo = await PackageInfo.fromPlatform();
    final String buildSuffix = packageInfo.buildNumber.isEmpty
        ? ''
        : '+${packageInfo.buildNumber}';
    final String nextLabel =
        '${packageInfo.appName} ${packageInfo.version}$buildSuffix';
    if (!mounted) {
      return;
    }
    setState(() {
      _appVersionLabel = nextLabel;
    });
  }

  void _markLocalEdit() {
    if (_isSyncingFromState) {
      return;
    }
    _hasLocalEdits = true;
  }

  void _syncFormFromState(SyncSettings settings) {
    if (_hasLocalEdits) {
      return;
    }

    _isSyncingFromState = true;
    if (_serverController.text != settings.serverUrl) {
      _serverController.text = settings.serverUrl;
    }
    if (_userController.text != settings.username) {
      _userController.text = settings.username;
    }
    if (_passwordController.text != settings.password) {
      _passwordController.text = settings.password;
    }
    if (_calendarController.text != settings.calendarPath) {
      _calendarController.text = settings.calendarPath;
    }
    _allowInsecureTls = settings.allowInsecureTls;
    _themeMode = settings.themeMode;
    _colorPalette = settings.colorPalette;
    _isSyncingFromState = false;
  }

  @override
  void dispose() {
    _serverController.dispose();
    _userController.dispose();
    _passwordController.dispose();
    _calendarController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final SyncUiState uiState = ref.watch(syncSettingsProvider);
    final SyncSettings settings = uiState.settings;
    _syncFormFromState(settings);

    return Scaffold(
      appBar: AppBar(title: Text(AppTexts.settings(context))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            key: const ValueKey('journal-settings-content'),
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: <Widget>[
                Text(
                  AppTexts.settingsOverview(context),
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 16),

                Text(
                  AppTexts.appearance(context),
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          AppTexts.themeMode(context),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 10),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SegmentedButton<AppThemeMode>(
                            segments: <ButtonSegment<AppThemeMode>>[
                              ButtonSegment<AppThemeMode>(
                                value: AppThemeMode.system,
                                label: Text(AppTexts.themeSystem(context)),
                              ),
                              ButtonSegment<AppThemeMode>(
                                value: AppThemeMode.light,
                                label: Text(AppTexts.themeLight(context)),
                              ),
                              ButtonSegment<AppThemeMode>(
                                value: AppThemeMode.dark,
                                label: Text(AppTexts.themeDark(context)),
                              ),
                            ],
                            selected: <AppThemeMode>{_themeMode},
                            onSelectionChanged:
                                (Set<AppThemeMode> values) async {
                                  final AppThemeMode next = values.first;
                                  setState(() {
                                    _themeMode = next;
                                  });
                                  await ref
                                      .read(syncSettingsProvider.notifier)
                                      .setThemeMode(next);
                                },
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          AppTexts.colorPalette(context),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: DropdownButtonFormField<AppColorPalette>(
                            initialValue: _colorPalette,
                            isExpanded: true,
                            menuMaxHeight: 320,
                            borderRadius: BorderRadius.circular(18),
                            items: AppColorPalette.values
                                .map(
                                  (palette) =>
                                      DropdownMenuItem<AppColorPalette>(
                                        value: palette,
                                        child: Text(
                                          AppTexts.paletteName(
                                            context,
                                            palette,
                                          ),
                                        ),
                                      ),
                                )
                                .toList(growable: false),
                            onChanged: (AppColorPalette? value) async {
                              if (value == null) {
                                return;
                              }
                              setState(() {
                                _colorPalette = value;
                              });
                              await ref
                                  .read(syncSettingsProvider.notifier)
                                  .setColorPalette(value);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),
                Text(
                  AppTexts.general(context),
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          AppTexts.language(context),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: DropdownButtonFormField<String>(
                            initialValue: settings.languageCode,
                            isExpanded: true,
                            menuMaxHeight: 320,
                            borderRadius: BorderRadius.circular(18),
                            items: const <DropdownMenuItem<String>>[
                              DropdownMenuItem<String>(
                                value: 'zh',
                                child: Text('中文'),
                              ),
                              DropdownMenuItem<String>(
                                value: 'en',
                                child: Text('English'),
                              ),
                              DropdownMenuItem<String>(
                                value: 'ja',
                                child: Text('日本語'),
                              ),
                              DropdownMenuItem<String>(
                                value: 'ko',
                                child: Text('한국어'),
                              ),
                            ],
                            onChanged: (String? value) async {
                              if (value == null) {
                                return;
                              }
                              await ref
                                  .read(syncSettingsProvider.notifier)
                                  .setLanguageCode(value);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                if (ref.watch(androidCalendarProvider).isSupported) ...<Widget>[
                  const SizedBox(height: 14),
                  const _AndroidCalendarSettings(),
                ],
                const SizedBox(height: 14),
                Text(
                  AppTexts.caldav(context),
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: <Widget>[
                        TextField(
                          controller: _serverController,
                          decoration: InputDecoration(
                            labelText: AppTexts.serverUrl(context),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _userController,
                          decoration: InputDecoration(
                            labelText: AppTexts.username(context),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _passwordController,
                          obscureText: true,
                          decoration: InputDecoration(
                            labelText: AppTexts.password(context),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _calendarController,
                          decoration: InputDecoration(
                            labelText: AppTexts.calendarPath(context),
                          ),
                        ),
                        const SizedBox(height: 6),
                        SwitchListTile.adaptive(
                          value: _allowInsecureTls,
                          contentPadding: EdgeInsets.zero,
                          title: Text(AppTexts.allowInsecureTls(context)),
                          subtitle: Text(
                            AppTexts.allowInsecureTlsHint(context),
                          ),
                          onChanged: (bool value) {
                            setState(() {
                              _allowInsecureTls = value;
                              _hasLocalEdits = true;
                            });
                          },
                        ),
                        const SizedBox(height: 12),
                        OverflowBar(
                          spacing: 10,
                          overflowSpacing: 8,
                          alignment: MainAxisAlignment.start,
                          children: <Widget>[
                            FilledButton.icon(
                              onPressed: _saveSettings,
                              icon: const Icon(Icons.save_outlined),
                              label: Text(AppTexts.saveSyncSettings(context)),
                            ),
                            FilledButton.icon(
                              onPressed: uiState.isSyncing
                                  ? null
                                  : () async {
                                      await ref
                                          .read(syncSettingsProvider.notifier)
                                          .syncNow();
                                    },
                              icon: uiState.isSyncing
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.sync),
                              label: Text(
                                uiState.isSyncing
                                    ? AppTexts.syncing(context)
                                    : AppTexts.syncNow(context),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Divider(height: 1),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(AppTexts.currentConnection(context)),
                          subtitle: Text(
                            settings.serverUrl.isEmpty
                                ? AppTexts.noConfig(context)
                                : '${settings.serverUrl}\n${settings.username}\n${settings.calendarPath}\n${AppTexts.syncedIds(context)}: ${settings.syncedEventIds.length}',
                          ),
                        ),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(AppTexts.syncStatus(context)),
                          subtitle: Text(
                            [
                              if (settings.lastSyncAtIso != null)
                                '${AppTexts.lastSync(context)}: ${settings.lastSyncAtIso}',
                              if (settings.lastSyncError != null &&
                                  settings.lastSyncError!.isNotEmpty)
                                '${AppTexts.lastError(context)}: ${settings.lastSyncError}',
                              if (uiState.statusMessage != null)
                                uiState.statusMessage!,
                              if (settings.lastSyncAtIso == null &&
                                  uiState.statusMessage == null)
                                AppTexts.noSyncYet(context),
                            ].join('\n'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),
                Text(
                  AppTexts.about(context),
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Card(
                  child: Column(
                    children: <Widget>[
                      ListTile(
                        leading: const Icon(Icons.info_outline_rounded),
                        title: Text(AppTexts.aboutApp(context)),
                        subtitle: Text(_appVersionLabel),
                        onTap: () => showDialog<void>(
                          context: context,
                          builder: (BuildContext context) {
                            return AlertDialog(
                              title: Text(_appVersionLabel),
                              content: Text(
                                AppTexts.aboutAppDescription(context),
                              ),
                              actions: <Widget>[
                                TextButton(
                                  onPressed: () => Navigator.of(context).pop(),
                                  child: Text(
                                    MaterialLocalizations.of(context)
                                        .okButtonLabel,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _saveSettings() async {
    await ref
        .read(syncSettingsProvider.notifier)
        .save(
          serverUrl: _serverController.text.trim(),
          username: _userController.text.trim(),
          password: _passwordController.text.trimRight(),
          calendarPath: _calendarController.text.trim(),
          allowInsecureTls: _allowInsecureTls,
          themeMode: _themeMode,
          colorPalette: _colorPalette,
        );
    _hasLocalEdits = false;
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(AppTexts.saveOk(context))));
  }
}

class _AndroidCalendarSettings extends ConsumerStatefulWidget {
  const _AndroidCalendarSettings();

  @override
  ConsumerState<_AndroidCalendarSettings> createState() =>
      _AndroidCalendarSettingsState();
}

class _AndroidCalendarSettingsState
    extends ConsumerState<_AndroidCalendarSettings> {
  int? _calendarId;
  bool _hasPermission = false;
  bool _loading = true;
  bool _statusKnown = false;
  int _pendingCount = 0;
  String? _retryOutcome;
  String? _error;
  String? _selectedLabel;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final status = await ref.read(androidCalendarProvider).status();
      String? label;
      if (status.hasPermission && status.calendarId != null) {
        try {
          final choices = await ref
              .read(androidCalendarProvider)
              .listCalendars();
          for (final choice in choices) {
            if (choice.id == status.calendarId) {
              label = '${choice.name} · ${choice.account}';
              break;
            }
          }
        } catch (_) {} // The status is still valid if the label is unavailable.
      }
      if (!mounted) return;
      setState(() {
        _calendarId = status.calendarId;
        _hasPermission = status.hasPermission;
        _selectedLabel = label;
        _pendingCount = status.pendingCount;
        _statusKnown = true;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _statusKnown = false;
      });
    }
  }

  Future<void> _choose() async {
    setState(() {
      _loading = true;
      _error = null;
      _retryOutcome = null;
    });
    try {
      final calendar = ref.read(androidCalendarProvider);
      final choices = await calendar.listCalendars();
      final status = await calendar.status();
      if (!mounted) return;
      setState(() {
        _hasPermission = status.hasPermission;
        _calendarId = status.calendarId;
        _pendingCount = status.pendingCount;
        _statusKnown = true;
      });
      if (!status.hasPermission) {
        setState(() {
          _error = AppTexts.androidCalendarPermission(context);
        });
        return;
      }
      if (choices.isEmpty) {
        setState(() {
          _error = AppTexts.androidCalendarEmpty(context);
        });
        return;
      }
      final selected = await showDialog<int>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(AppTexts.androidCalendarChoose(context)),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(AppTexts.androidCalendarSharing(context)),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: choices
                        .map(
                          (choice) => ListTile(
                            title: Text(choice.name),
                            subtitle: Text(choice.account),
                            onTap: () => Navigator.of(context).pop(choice.id),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
          ],
        ),
      );
      if (selected == null || !mounted) return;
      await calendar.setCalendar(selected);
      if (!mounted) return;
      final choice = choices.firstWhere((choice) => choice.id == selected);
      setState(() {
        _calendarId = selected;
        _selectedLabel = '${choice.name} · ${choice.account}';
      });
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.code == 'calendar_in_use'
              ? AppTexts.androidCalendarInUse(context)
              : error.code == 'permission_denied'
              ? AppTexts.androidCalendarPermission(context)
              : AppTexts.androidCalendarSettingsError(context);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = AppTexts.androidCalendarSettingsError(context);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _retryPending() async {
    setState(() {
      _loading = true;
      _error = null;
      _retryOutcome = null;
    });
    try {
      final remaining = await ref.read(androidCalendarProvider).retryPending();
      if (!mounted) return;
      setState(() {
        _pendingCount = remaining;
        _retryOutcome = remaining == 0
            ? AppTexts.androidCalendarRetryDone(context)
            : AppTexts.androidCalendarRetryRemaining(context);
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = AppTexts.androidCalendarRetryFailed(context);
        });
        await _refresh();
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _disable() async {
    setState(() {
      _loading = true;
      _error = null;
      _retryOutcome = null;
    });
    try {
      await ref.read(androidCalendarProvider).setCalendar(null);
      if (mounted) {
        setState(() {
          _calendarId = null;
          _selectedLabel = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = AppTexts.androidCalendarSettingsError(context);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _forgetExports() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final texts = AppLocalizations.of(context)!;
        return AlertDialog(
          title: Text(texts.androidCalendarForgetTitle),
          content: Text(texts.androidCalendarForgetConfirm),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(texts.androidCalendarForgetAction),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _loading = true;
      _error = null;
      _retryOutcome = null;
    });
    try {
      await ref.read(androidCalendarProvider).forgetExports();
      if (!mounted) return;
      setState(() {
        _calendarId = null;
        _selectedLabel = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)!.androidCalendarForgetDone,
          ),
        ),
      );
      await _refresh();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = AppLocalizations.of(context)!.androidCalendarForgetFailed;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          AppTexts.androidCalendarTitle(context),
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(AppTexts.androidCalendarDescription(context)),
                const SizedBox(height: 12),
                Text(
                  !_statusKnown
                      ? AppTexts.androidCalendarStatusUnknown(context)
                      : _calendarId == null
                      ? AppTexts.androidCalendarOff(context)
                      : '${AppTexts.androidCalendarSelected(context)}: ${_selectedLabel ?? '#$_calendarId'}',
                ),
                if (!_statusKnown && !_loading)
                  TextButton(
                    onPressed: _refresh,
                    child: Text(AppTexts.androidCalendarRetryStatus(context)),
                  ),
                if (_statusKnown && _calendarId != null && !_hasPermission) ...[
                  const SizedBox(height: 8),
                  Text(AppTexts.androidCalendarPermission(context)),
                  TextButton(
                    onPressed: _loading ? null : _refresh,
                    child: Text(AppTexts.androidCalendarRetryStatus(context)),
                  ),
                ],
                if (_statusKnown) ...[
                  const SizedBox(height: 8),
                  Text(AppTexts.androidCalendarPending(context, _pendingCount)),
                  if (_pendingCount > 0) ...[
                    Text(AppTexts.androidCalendarPendingSafe(context)),
                    if (_calendarId == null)
                      Text(AppTexts.androidCalendarPendingSelect(context)),
                    TextButton(
                      onPressed:
                          _loading || _calendarId == null || !_hasPermission
                          ? null
                          : _retryPending,
                      child: Text(
                        AppTexts.androidCalendarRetryPending(context),
                      ),
                    ),
                  ],
                  if (_retryOutcome != null) Text(_retryOutcome!),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed: _loading ? null : _choose,
                      child: Text(AppTexts.androidCalendarChoose(context)),
                    ),
                    if (_calendarId != null)
                      TextButton(
                        onPressed: _loading ? null : _disable,
                        child: Text(AppTexts.androidCalendarDisable(context)),
                      ),
                    TextButton(
                      onPressed: _loading ? null : _forgetExports,
                      child: Text(
                        AppLocalizations.of(context)!
                            .androidCalendarForgetAction,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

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


import 'package:flauncher/actions.dart';
import 'package:flauncher/flauncher_channel.dart';
import 'package:flauncher/custom_traversal_policy.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/providers/launcher_state.dart';
import 'package:flauncher/providers/wallpaper_service.dart';
import 'package:flauncher/widgets/app_card_keys.dart';
import 'package:flauncher/widgets/apps_grid.dart';
import 'package:flauncher/widgets/category_row.dart';
import 'package:flauncher/widgets/launcher_alternative_view.dart';
import 'package:flauncher/widgets/focus_aware_app_bar.dart';
import 'package:flauncher/widgets/input_shortcuts.dart';
import 'package:flauncher/widgets/onboarding_page.dart';
import 'package:flauncher/widgets/update_banner.dart';
import 'package:flauncher/providers/update_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:flauncher/widgets/continue_watching_row.dart';
import 'package:flauncher/providers/watch_next_service.dart';
import 'package:flauncher/providers/settings_service.dart';
import 'package:flauncher/l10n/app_localizations.dart';

import 'models/category.dart';

class FLauncher extends StatefulWidget {
  const FLauncher({super.key});

  @override
  State<FLauncher> createState() => _FLauncherState();
}

class _FLauncherState extends State<FLauncher> with WidgetsBindingObserver {
  final GlobalKey<FocusAwareAppBarState> _appBarKey = GlobalKey();
  bool _lastMinimalist = false;
  // Kept from initState: looking things up through the context is not allowed in dispose().
  late final SettingsService _settings;
  late final LauncherState _launcherState;
  // One tear-off for both register and clear: two tear-offs of a method are equal but not identical.
  late final void Function() _homeHandler = _onHomePressed;

  /// True while no panel or dialog is open over the home screen. Asks the navigator, because
  /// ModalRoute.of would rebuild the whole home screen each time a panel opens or closes.
  bool get _nothingOnTop => !(Navigator.maybeOf(context)?.canPop() ?? false);

  /// Around the rows of apps, to find the first card in [_focusFirstCard].
  final FocusNode _contentNode = FocusNode(debugLabel: 'home content', canRequestFocus: false, skipTraversal: true);
  bool _lastAllAppsOpen = false;

  void _onLauncherStateChanged() {
    if (_launcherState.allAppsOpen == _lastAllAppsOpen) return;
    _lastAllAppsOpen = _launcherState.allAppsOpen;
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusFirstCard());
  }

  /// Opening or closing the full apps view replaces every card. Focus would fall back to the top bar when
  /// that was visited before, where Select can switch the HDMI input, so put it on the first card.
  void _focusFirstCard() {
    if (!mounted || !_nothingOnTop || _contentNode.hasFocus) return;
    if (context.read<AppsService>().onboardingActive || context.read<UpdateService>().bannerVisible) return;
    FocusNode? first;
    for (final node in _contentNode.traversalDescendants) {
      if (first == null ||
          node.rect.top < first.rect.top ||
          (node.rect.top == first.rect.top && node.rect.left < first.rect.left)) {
        first = node;
      }
    }
    first?.requestFocus();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addEarlyKeyEventHandler(_onEarlyKey);
    _settings = context.read<SettingsService>();
    _launcherState = context.read<LauncherState>();
    _settings.addListener(_syncMinimalist);
    _launcherState.addListener(_onLauncherStateChanged);
    FLauncherChannel().setHomePressedHandler(_homeHandler);
    // The controls only hide while nothing (a panel, a dialog) is open on top of the home screen,
    // and not while an app is being moved: hiding closes the full apps view and would drop the move.
    _launcherState.minimalistCanHide = () =>
        mounted && _nothingOnTop && !_launcherState.reorderInProgress;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncMinimalist(force: true);
      // Look for a newer version (at most once a day, silently).
      context.read<UpdateService>().autoCheck();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeEarlyKeyEventHandler(_onEarlyKey);
    _settings.removeListener(_syncMinimalist);
    _launcherState.removeListener(_onLauncherStateChanged);
    _contentNode.dispose();
    FLauncherChannel().clearHomePressedHandler(_homeHandler);
    _launcherState.minimalistCanHide = () => true;
    super.dispose();
  }

  void _syncMinimalist({bool force = false}) {
    if (!mounted) return;
    final enabled = context.read<SettingsService>().minimalistMode;
    if (force || enabled != _lastMinimalist) {
      _lastMinimalist = enabled;
      context.read<LauncherState>().setMinimalistActive(enabled);
    }
  }

  /// Set when the launcher really goes to the background (another app or an HDMI input on top).
  /// A system overlay such as the Assistant only takes focus (inactive), which must not reset.
  bool _wasInBackground = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _wasInBackground = true;
      return;
    }
    if (state == AppLifecycleState.resumed && mounted) {
      final fromBackground = _wasInBackground;
      _wasInBackground = false;
      // Back from another app, an HDMI input, the screensaver or standby: show the clean home
      // screen again, but only when nothing is open on top. A panel (settings with its folder
      // picker, an app's options over the full apps view) also leaves and returns, and still
      // needs what is underneath it.
      if (fromBackground && _nothingOnTop && !_launcherState.reorderInProgress) {
        _launcherState.showHome();
        if (!_launcherState.launcherVisible) _launcherState.toggleLauncherVisibility(); // leave the clock view
        _hideMinimalistControls();
      }
      context.read<UpdateService>().autoCheck();
    }
  }

  /// Home pressed while the launcher is on screen: close panels and dialogs, the full apps view
  /// and the clock view, and in minimalist mode hide the controls again, the way Home works
  /// everywhere else.
  /// The first-run app picker and the update banner are left alone, and so is everything while an
  /// app is being moved: closing the view would drop the move unsaved.
  void _onHomePressed() {
    if (!mounted || _launcherState.reorderInProgress) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _launcherState.showHome();
    if (!_launcherState.launcherVisible) _launcherState.toggleLauncherVisibility(); // leave the clock view
    _hideMinimalistControls();
  }

  /// In minimalist mode, back to the bare wallpaper; not while the first-run app picker or the
  /// update banner needs the screen and the keys.
  void _hideMinimalistControls() {
    if (!_settings.minimalistMode) return;
    if (context.read<AppsService>().onboardingActive) return;
    if (context.read<UpdateService>().bannerVisible) return;
    _launcherState.setMinimalistActive(true);
  }

  /// Every key a card reacts to, so none of them can reach a card that is not visible.
  static final _wakeKeys = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    ...AppCardKeys.validationKeys,
    ...AppCardKeys.longPressableKeys,
    ...AppCardKeys.menuKeys,
  };

  /// Runs before the buttons see a key. In minimalist mode the first press of any of [_wakeKeys] only brings
  /// the controls back, so nothing is moved, opened or launched while it is invisible.
  KeyEventResult _onEarlyKey(KeyEvent event) {
    if (!mounted) return KeyEventResult.ignored;
    _keyHeld = event is KeyRepeatEvent;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (!context.read<SettingsService>().minimalistMode) return KeyEventResult.ignored;
    if (!_nothingOnTop) return KeyEventResult.ignored;

    final launcher = context.read<LauncherState>();
    if (launcher.minimalistHidden) {
      if (_wakeKeys.contains(event.logicalKey)) {
        launcher.revealMinimalist();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    launcher.bumpMinimalistActivity();
    return KeyEventResult.ignored;
  }

  /// True while the key being handled is a repeat of a held button, not a new press.
  bool _keyHeld = false;

  /// Up on the top row of apps: the full apps view closes, like with Back; anywhere else the focus goes to
  /// the settings icons. With the showcase home screen only a new press counts, so holding Up to scroll
  /// stops at the top of the list and does not run on through the home screen into the settings icons.
  void _onUpFromTopRow() {
    final hasShowcase = _settings.showcaseLayout && _findShowcaseFavorites(context.read<AppsService>()) != null;
    if (hasShowcase && _keyHeld) return;
    if (hasShowcase && _launcherState.allAppsOpen) {
      _launcherState.setAllAppsOpen(false);
    } else {
      _appBarKey.currentState?.focusSettings();
    }
  }

  @override
  Widget build(BuildContext context) => Actions(
    actions: <Type, Action<Intent>>{
      UpFromTopRowIntent: CallbackAction<UpFromTopRowIntent>(
        onInvoke: (_) => _onUpFromTopRow(),
      ),
      MoveFocusToSettingsIntent: CallbackAction<MoveFocusToSettingsIntent>(
        onInvoke: (_) => _appBarKey.currentState?.focusSettings(),
      ),
    },
    child: FocusTraversalGroup(
      policy: RowByRowTraversalPolicy(),
      child: Stack(
        children: [
          RepaintBoundary(
            child: Consumer<WallpaperService>(
              builder: (ctx, wallpaperService, __) => _wallpaper(ctx, wallpaperService,
                  showcase: _showcaseActive(ctx),
                  bare: ctx.select<LauncherState, bool>((state) => state.minimalistHidden))
            ),
          ),
          Consumer<LauncherState>(
            builder: (_, state, child) => Visibility(
              child: child!,
              replacement: const Center(
                child: AlternativeLauncherView()
              ),
              visible: state.launcherVisible
            ),
            child: _MinimalistFade(child: Scaffold(
              backgroundColor: Colors.transparent,
              appBar: FocusAwareAppBar(key: _appBarKey),
              body: Column(
                children: [
                  const InputShortcuts(),
                  Expanded(
                    child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Focus(focusNode: _contentNode, canRequestFocus: false, skipTraversal: true, child: Consumer<AppsService>(
                  builder: (context, appsService, _) {
                    if (appsService.initialized) {
                      final showcaseFavorites = _showcaseFavorites(context, appsService);
                      if (showcaseFavorites != null) {
                        return _showcase(context, showcaseFavorites);
                      }
                      return Selector<WatchNextService, bool>(
                        selector: (_, watchNext) => watchNext.programs.isNotEmpty,
                        builder: (context, hasContinuingPrograms, _) =>
                            Selector<SettingsService, ({bool show, int order})>(
                              selector: (_, settings) => (
                                show: settings.showContinueWatching,
                                order: settings.continueWatchingOrder,
                              ),
                              builder: (context, cwSettings, _) =>
                                  CustomScrollView(
                                    physics: const ClampingScrollPhysics(),
                                    // Cards just outside the screen are ready before the focus gets there.
                                    cacheExtent: 300,
                                    slivers: _sections(
                                        appsService.launcherSections,
                                        continueWatchingActive:
                                            cwSettings.show &&
                                            hasContinuingPrograms,
                                        continueWatchingOrder:
                                            cwSettings.order),
                                  ),
                            ),
                    );
                    }
                    else {
                      return _emptyState(context);
                    }
                  }
                ))
              )
                  ),
                ],
              )
            ))
          ),
          // A newer version is available: Update, Ignore or Never show updates.
          const _UpdateBannerHost(),
          // First run (or "Choose favorite apps" in the settings): pick the apps for the home screen.
          Consumer<AppsService>(
            builder: (_, apps, __) => apps.initialized && apps.onboardingActive
                ? const OnboardingPage()
                : const SizedBox.shrink(),
          ),
        ]
      )
    ),
  );

  /// The Favorites row when the showcase home screen should be shown, otherwise null.
  Category? _showcaseFavorites(BuildContext context, AppsService appsService) {
    final enabled = context.select<SettingsService, bool>((settings) => settings.showcaseLayout);
    final allAppsOpen = context.select<LauncherState, bool>((state) => state.allAppsOpen);
    if (!enabled || allAppsOpen) return null;
    return _findShowcaseFavorites(appsService);
  }

  /// The Favorites section, if it has apps to show.
  static Category? _findShowcaseFavorites(AppsService appsService) {
    for (final section in appsService.launcherSections) {
      if (section is Category && section.name.toLowerCase() == 'favorites' && section.applications.isNotEmpty) {
        return section;
      }
    }
    return null;
  }

  bool _showcaseActive(BuildContext context) =>
      _showcaseFavorites(context, context.watch<AppsService>()) != null;

  /// Wallpaper on show, one row of favorites along the bottom. Down opens the full apps view; Back, or Up
  /// from its top row, returns.
  Widget _showcase(BuildContext context, Category favorites) {
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.arrowDown) {
          context.read<LauncherState>().setAllAppsOpen(true);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Column(
        children: [
          const Spacer(),
          CategoryRow(
            key: Key("showcase_${favorites.id}"),
            category: favorites,
            applications: favorites.applications,
            isFirstSection: true,
            showTitle: false,
          ),
          const SizedBox(height: 28),
        ],
      ),
    );
  }

  List<Widget> _sections(
    List<LauncherSection> sections, {
    bool continueWatchingActive = false,
    int continueWatchingOrder = 0,
  }) {
    List<Widget> children = [];
    bool firstCategoryFound = false;
    bool cwInserted = false;

    int sectionIdx = 0;
    for (var section in sections) {
      if (continueWatchingActive && !cwInserted && sectionIdx == continueWatchingOrder) {
        final bool isFirstSection = !firstCategoryFound;
        children.add(SliverToBoxAdapter(child: ContinueWatchingRow(isFirstSection: isFirstSection)));
        cwInserted = true;
        firstCategoryFound = true;
      }

      // Categories and spacers are numbered separately, so both can have the same id.
      final Key sectionKey = Key(section is LauncherSpacer ? "spacer_${section.id}" : "category_${section.id}");

      if (section is LauncherSpacer) {
        children.add(SliverToBoxAdapter(key: sectionKey, child: SizedBox(height: section.height.toDouble())));
        sectionIdx++;
        continue;
      }

      Category category = section as Category;

      // Pass isFirstSection only to the first category found
      bool isFirstSection = !firstCategoryFound;
      if (isFirstSection) firstCategoryFound = true;

      switch (category.type) {
        case CategoryType.row:
          children.add(SliverToBoxAdapter(
              key: sectionKey,
              child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: CategoryRow(
                      category: category,
                      applications: category.applications,
                      isFirstSection: isFirstSection
                  )
              )
          ));
          break;
        case CategoryType.grid:
          children.add(SliverPadding(
              key: Key("title_${section.id}"),
              padding: const EdgeInsets.only(top: 8),
              sliver: SliverToBoxAdapter(
                  child: AppsGridTitle(category: category, applications: category.applications)
              )
          ));
          children.add(SliverPadding(
              key: sectionKey,
              padding: const EdgeInsets.only(bottom: 8),
              sliver: AppsGrid(
                  category: category,
                  applications: category.applications,
                  isFirstSection: isFirstSection
              )
          ));
          break;
      }

      sectionIdx++;
    }

    if (continueWatchingActive && !cwInserted) {
      final bool isFirstSection = !firstCategoryFound;
      children.add(SliverToBoxAdapter(child: ContinueWatchingRow(isFirstSection: isFirstSection)));
      cwInserted = true;
      firstCategoryFound = true;
    }

    return children;
  }

  Widget _wallpaper(BuildContext context, WallpaperService wallpaperService, {bool showcase = false, bool bare = false}) {
    Widget gradient() => Container(key: const Key("background"), decoration: BoxDecoration(gradient: wallpaperService.gradient.gradient));
    Widget background;
    if (wallpaperService.wallpaper != null) {
      final physicalSize = MediaQuery.sizeOf(context);
      background = AnimatedSwitcher(
        duration: const Duration(milliseconds: 700),
        child: Image(
          image: wallpaperService.wallpaper!,
          key: Key("background_${wallpaperService.version}"),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          height: physicalSize.height,
          width: physicalSize.width,
          errorBuilder: (_, __, ___) => gradient(), // a damaged picture would leave the screen black
        ),
      );
    }
    else {
      background = gradient();
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        background,
        // In minimalist mode, with the controls hidden, the picture is shown as it is, without the dimming.
        AnimatedOpacity(
          duration: const Duration(milliseconds: 400),
          opacity: bare ? 0.0 : 1.0,
          child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              // Showcase keeps the picture bright and only darkens the bottom where the apps sit.
              colors: showcase
                  ? [
                      Colors.black.withOpacity(0.10),
                      Colors.black.withOpacity(0.0),
                      Colors.black.withOpacity(0.0),
                      Colors.black.withOpacity(0.70),
                    ]
                  : [
                      Colors.black.withOpacity(0.35),
                      Colors.black.withOpacity(0.15),
                      Colors.black.withOpacity(0.45),
                    ],
              stops: showcase ? const [0.0, 0.25, 0.60, 1.0] : null,
            ),
          ),
        ),
        ),
      ],
    );
  }

  Widget _emptyState(BuildContext context) {
    AppLocalizations localizations = AppLocalizations.of(context)!;

    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(localizations.loading, style: Theme.of(context).textTheme.titleLarge),
        ],
      ),
    );
  }
}

/// Shows the update banner only while the home screen itself is in use. The banner takes the remote, so it
/// waits behind a panel, a dialog, the first-run app picker and hidden minimalist controls.
class _UpdateBannerHost extends StatelessWidget {
  const _UpdateBannerHost();

  @override
  Widget build(BuildContext context) {
    final offered = context.select<UpdateService, bool>((update) => update.bannerVisible);
    if (!offered) return const SizedBox.shrink();
    final hidden = context.select<LauncherState, bool>((state) => state.minimalistHidden);
    final choosingApps = context.select<AppsService, bool>((apps) => apps.onboardingActive);
    final onTop = ModalRoute.of(context)?.isCurrent ?? true;
    return onTop && !hidden && !choosingApps ? const UpdateBanner() : const SizedBox.shrink();
  }
}

/// Fades the controls out (and stops them taking touches) while minimalist mode has them hidden.
class _MinimalistFade extends StatelessWidget {
  final Widget child;

  const _MinimalistFade({required this.child});

  @override
  Widget build(BuildContext context) {
    final hidden = context.select<LauncherState, bool>((state) => state.minimalistHidden);
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 400),
      opacity: hidden ? 0.0 : 1.0,
      child: IgnorePointer(ignoring: hidden, child: child),
    );
  }
}

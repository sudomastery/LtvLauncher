# Changes from the original

### Features
* Allow users to customize the date widget format, making it possible to display the [date, time](https://pub.dev/documentation/intl/latest/intl/DateFormat-class.html), and any arbitrary text, or to hide it completely.
* Choose what the back button does while being in the launcher: Nothing, Show a fullscreen clock, Show screensaver (a.k.a Ambient Mode).
* Show the active network status next to the date widget.
* Allow users to hide the application category titles.
* Clicking or tapping on an application card now opens it.
* Ability to disable the navigation keys sound.
* The app bar can now hide automatically while not focused.
* Map "Escape" key to the "Back" action.
* Translate to Spanish.

* Wallpaper slideshow: pictures in `Android/data/<app id>/files/wallpapers` rotate every 1 minute to 24 hours (default 15 minutes), only while the launcher is on screen. Wallpapers are decoded at the screen width, so a 4K picture does not cost 4K of RAM.
* Showcase home screen (default): the wallpaper fills the screen with one row of Favorites along the bottom. Down opens the full apps view. Back, or Up from its top row, returns.
* Default Favorites: TizenTube, Plex, Prime Video, Netflix, Spotify and Twitch appear in that order when installed, and are added later if installed later.
* Glow is the default card theme.
* First-run setup: a new install asks the user to pick at least 3 favorite apps (re-runnable from Settings, Choose favorite apps).
* Minimalist mode (Settings, Interface, Miscellaneous): only the wallpaper until an arrow key is pressed; the controls hide again after a minute.
* Four built-in wallpapers are used until the user adds pictures or picks a gradient, so a fresh install is not black.
* Results of Force close and Optimize mode show in a small themed pill in the top right.
* Updates: the launcher checks GitHub once a day and offers a banner (Update, Ignore, Never show updates); Settings, Updates checks and installs by hand. Releases are built and signed by a tag-triggered GitHub Actions workflow or by `scripts/release.sh`.
* HDMI input shortcuts under the settings icons, an Optimizations menu (keep the Play Store off), and Force close and Optimize mode in the app options menu. These use the TV's own network debugging through a small allow-listed helper (`SelfAdb.java`).
* Import a backup from any place the TV's file manager can open (Settings, System, Backup & Restore, Import, Choose a file). Android 11 and newer hide backups made by an earlier install or by another TV from the list.

### Removals
* The brightness scheduler: its settings page was already gone, but it could still change the brightness.
* Firebase analytics and crashlytics services.
* Unsplash integration.

### Fixes
* Holding OK while a panel closes no longer launches the app behind it, and pressing OK twice no longer closes the home screen too.
* Minimalist mode: every key a card reacts to only wakes the controls first.
* Force close, Optimize mode and the Play Store switch work on Android 7 and older instead of crashing. Optimize mode leaves VPN apps running.
* Apps on a USB drive that is mounted late, and switched off apps whose section was deleted, keep a place on the home screen.
* The wallpaper slideshow skips pictures it cannot read, and a picture or gradient chosen by hand stays.
* HDMI inputs that the TV reports after the launcher has started show up.
* Weather warnings name the right day.
* Data usage says that it is not available on Ethernet instead of showing 0 B.
* Dates in Hindi, Thai, Arabic and Hebrew are drawn correctly in the screensaver.

### Misc
* Upgrade Flutter version from 3.7.5 to 3.24.5.
* Replace Kotlin code with Java.
* Set new language versions: Java (17), Dart (greater than or equal to 3.4.3).
* Change versioning scheme to \<year>.\<month>.\<monthly release number>

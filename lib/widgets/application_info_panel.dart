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

import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:flauncher/flauncher_channel.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/widgets/add_to_category_dialog.dart';
import 'package:flauncher/widgets/close_after_action.dart';
import 'package:flauncher/widgets/side_panel_dialog.dart';
import 'package:flauncher/widgets/toast_pill.dart';
import 'package:provider/provider.dart';
import 'package:flauncher/l10n/app_localizations.dart';
import 'package:flauncher/l10n/app_localizations_en.dart';

import '../models/app.dart';
import '../models/category.dart';

class ApplicationInfoPanel extends StatefulWidget
{
  final Category? category;
  final App application;
  final ImageProvider? applicationIcon;

  const ApplicationInfoPanel({
    required this.category,
    required this.application,
    this.applicationIcon
  });

  @override
  State<ApplicationInfoPanel> createState() => _ApplicationInfoPanelState();
}

class _ApplicationInfoPanelState extends State<ApplicationInfoPanel> with CloseAfterAction
{
  late final Future<bool> _hasCustomBannerFuture;

  @override
  void initState() {
    super.initState();
    _hasCustomBannerFuture = context.read<AppsService>()
        .hasCustomBanner(widget.application.packageName);
  }

  Future<void> _runAndClose(Future<void> Function(AppsService) action) =>
      closeAfter(() => action(context.read<AppsService>()), result: ApplicationInfoPanelResult.none);

  Future<void> _pickBanner(AppsService appsService) async {
    final localizations = AppLocalizations.of(context) ?? AppLocalizationsEn();
    try {
      // Without an app to pick with, the picker would fail and then refuse every later request too.
      if (!await FLauncherChannel().checkForGetContentAvailability()) {
        _showMessage(localizations.dialogTextNoFileExplorer);
        return;
      }
      final pickedFile = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        // More than a card ever shows; keeps a photo from filling the memory.
        maxWidth: 640,
        maxHeight: 360,
      );
      if (pickedFile == null) return;
      final docDir = await getApplicationDocumentsDirectory();
      // Sanitize package name for filename
      final safePackageName = widget.application.packageName
          .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final savedImage = File('${docDir.path}/custom_banner_$safePackageName.png');
      await File(pickedFile.path).copy(savedImage.path);
      // Clean up temp file from ImagePicker
      await File(pickedFile.path).delete();
      await appsService.setCustomAppBanner(widget.application.packageName, savedImage.path);
    } catch (e) {
      _showMessage('Failed to set banner: $e');
    }
  }

  Future<void> _clearBanner(AppsService appsService) async {
    try {
      await appsService.removeCustomAppBanner(widget.application.packageName);
    } catch (e) {
      _showMessage('Failed to clear banner: $e');
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Force close (optimize: false) or Optimize mode (optimize: true: close every other app, then open this one).
  Future<void> _closeApps({required bool optimize}) async {
    final appsService = context.read<AppsService>();
    // Captured before anything is awaited, so they stay valid after this panel closes.
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    final accent = Theme.of(context).colorScheme.primary;
    final localizations = AppLocalizations.of(context) ?? AppLocalizationsEn();
    final app = widget.application;
    Navigator.of(context).pop(ApplicationInfoPanelResult.none);

    final result = optimize
        ? await appsService.launchOptimized(app)
        : await appsService.forceStopApplication(app);

    final ok = result['ok'] == true;
    String text;
    if (ok) {
      final closed = (result['closed'] as List?)?.length;
      text = optimize ? "${localizations.appOptimizeDone}: ${closed ?? 0}" : "${localizations.appClosed}: ${app.name}";
    } else {
      final reason = (result['message'] as String?)?.trim() ?? "";
      text = "${localizations.appCloseFailed}${reason.isEmpty ? "" : ": $reason"}";
    }
    if (overlay == null) return;
    showPillToast(
      overlay,
      text,
      accent: accent,
      icon: ok ? (optimize ? Icons.bolt : Icons.check_circle_outline) : Icons.error_outline,
      iconColor: ok ? accent : Colors.redAccent,
      // A failure message is longer, so give it a moment more to be read.
      duration: ok ? const Duration(seconds: 2) : const Duration(milliseconds: 3500),
    );
  }

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context) ?? AppLocalizationsEn();

    return SidePanelDialog(
        width: 300,
        isRightSide: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (widget.applicationIcon != null)
                  Image(image: widget.applicationIcon!, width: 50)
                else
                  const Icon(Icons.image_not_supported_outlined),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    widget.application.name,
                    style: Theme.of(context).textTheme.titleLarge,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              widget.application.packageName,
              style: Theme.of(context).textTheme.bodySmall,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              "v${widget.application.version}",
              style: Theme.of(context).textTheme.bodySmall,
              overflow: TextOverflow.ellipsis,
            ),
            const Divider(),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                 children: [
                   // Add to Category button (First as requested)
                   TextButton(
                     child: Row(
                       children: [
                         const Icon(Icons.add_box_outlined),
                         Container(width: 8),
                         Text('Add to Category', style: Theme.of(context).textTheme.bodyMedium),
                       ],
                     ),
                     onPressed: () async {
                       Navigator.of(context).pop(ApplicationInfoPanelResult.none);
                       await showDialog(
                         context: context,
                         builder: (context) => AddToCategoryDialog(widget.application),
                       );
                     },
                   ),
                   // Reorder button (Second as requested)
                   if (widget.category?.sort == CategorySort.manual)
                     TextButton(
                       child: Row(
                         children: [
                           const Icon(Icons.open_with),
                           Container(width: 8),
                           Text(localizations.reorder, style: Theme.of(context).textTheme.bodyMedium),
                         ],
                       ),
                       onPressed: () => Navigator.of(context).pop(ApplicationInfoPanelResult.reorderApp),
                     ),
                   TextButton(
                     child: Row(
                       children: [
                         const Icon(Icons.open_in_new),
                         Container(width: 8),
                         Text(localizations.open, style: Theme.of(context).textTheme.bodyMedium),
                       ],
                     ),
                     onPressed: () => _runAndClose((apps) => apps.launchApp(widget.application)),
                   ),
                   TextButton(
                     child: Row(
                       children: [
                         const Icon(Icons.bolt),
                         Container(width: 8),
                         Flexible(
                           child: Text(
                             localizations.appOptimizeMode,
                             style: Theme.of(context).textTheme.bodyMedium,
                             maxLines: 2,
                             overflow: TextOverflow.ellipsis,
                           ),
                         ),
                       ],
                     ),
                     onPressed: () => _closeApps(optimize: true),
                   ),
                   TextButton(
                     child: Row(
                       children: [
                         const Icon(Icons.cancel_presentation_outlined),
                         Container(width: 8),
                         Text(localizations.appForceClose, style: Theme.of(context).textTheme.bodyMedium),
                       ],
                     ),
                     onPressed: () => _closeApps(optimize: false),
                   ),
                   // Favorites toggle button
                   Builder(
                     builder: (context) {
                       final appsService = context.watch<AppsService>();
                       final isInFavorites = appsService.isAppInFavorites(widget.application);
                       return TextButton(
                         child: Row(
                           children: [
                             Icon(isInFavorites ? Icons.star : Icons.star_border),
                             Container(width: 8),
                             Flexible(
                               child: Text(
                                 isInFavorites ? 'Remove from Fav' : 'Add to Fav',
                                 style: Theme.of(context).textTheme.bodyMedium,
                                 overflow: TextOverflow.ellipsis,
                               ),
                             ),
                           ],
                         ),
                         onPressed: () => _runAndClose((apps) => apps.toggleFavorite(widget.application)),
                       );
                     },
                   ),
                   TextButton(
                     child: Row(
                       children: [
                         Icon(widget.application.hidden ? Icons.visibility : Icons.visibility_off_outlined),
                         Container(width: 8),
                         Text(widget.application.hidden ? localizations.show : localizations.hide, style: Theme.of(context).textTheme.bodyMedium),
                       ],
                     ),
                     onPressed: () => _runAndClose((apps) => widget.application.hidden
                         ? apps.showApplication(widget.application)
                         : apps.hideApplication(widget.application)),
                   ),
                   if (widget.category != null)
                     TextButton(
                       child: Row(
                         children: [
                           const Icon(Icons.delete_sweep_outlined),
                           Container(width: 8),
                           Flexible(
                             child: Text(
                               localizations.removeFrom(widget.category?.name ?? ''),
                               style: Theme.of(context).textTheme.bodyMedium,
                               maxLines: 2,
                               overflow: TextOverflow.ellipsis,
                             ),
                           ),
                         ],
                       ),
                       onPressed: () => _runAndClose(
                           (apps) => apps.removeFromCategory(widget.application, widget.category!)),
                     ),
                   const Divider(),
                   FutureBuilder<bool>(
                     future: _hasCustomBannerFuture,
                     builder: (context, snapshot) {
                       final hasCustom = snapshot.data ?? false;
                       return Column(
                         crossAxisAlignment: CrossAxisAlignment.stretch,
                         children: [
                           TextButton(
                             child: Row(
                               children: [
                                 const Icon(Icons.image_search),
                                 Container(width: 8),
                                 Text('Set Custom Banner', style: Theme.of(context).textTheme.bodyMedium),
                               ],
                             ),
                             onPressed: () => _runAndClose(_pickBanner),
                           ),
                           if (hasCustom)
                             TextButton(
                               child: Row(
                                 children: [
                                   const Icon(Icons.hide_image_outlined),
                                   Container(width: 8),
                                   Text('Clear Custom Banner', style: Theme.of(context).textTheme.bodyMedium),
                                 ],
                               ),
                               onPressed: () => _runAndClose(_clearBanner),
                             ),
                         ],
                       );
                     }
                   ),
                   const Divider(),
                   TextButton(
                     child: Row(
                       children: [
                         const Icon(Icons.info_outlined),
                         Container(width: 8),
                         Text(localizations.appInfo, style: Theme.of(context).textTheme.bodyMedium),
                       ],
                     ),
                     onPressed: () => context.read<AppsService>().openAppInfo(widget.application),
                   ),
                   TextButton(
                     child: Row(
                       children: [
                         const Icon(Icons.delete_outlined),
                         Container(width: 8),
                         Text(localizations.uninstall, style: Theme.of(context).textTheme.bodyMedium),
                       ],
                     ),
                     onPressed: () => _runAndClose((apps) => apps.uninstallApp(widget.application)),
                   )
                 ]
                )
              )
            )
          ]
        )
      );
  }
}

enum ApplicationInfoPanelResult { none, reorderApp }

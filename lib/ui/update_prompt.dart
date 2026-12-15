/// The optional-update prompt: a dismissible card on the dashboard, and the
/// shared way to open a release page.
///
/// Never modal and never repeated for a release the user closed — the app
/// keeps working on the version it is, and updating is their call.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../platform/open_url.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

/// Opens [url] in the browser, or copies it when there is nothing to open it
/// with — a desktop without a handler should still get the user there.
Future<void> openReleasePage(BuildContext context, String url) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final copied = L10n.of(context).noticeLinkCopied;
  if (await openExternalUrl(url)) return;
  await Clipboard.setData(ClipboardData(text: url));
  messenger?.showSnackBar(SnackBar(content: Text(copied)));
}

class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final release = state.availableUpdate;
    if (release == null || !state.showUpdatePrompt) {
      return const SizedBox.shrink();
    }
    final l10n = L10n.of(context);
    final palette = context.palette;

    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.md),
      child: Panel(
        accent: palette.violetSoft,
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            Icon(Icons.system_update_alt_rounded,
                size: 18, color: palette.violetSoft),
            const SizedBox(width: Gap.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.updateBannerTitle(release.tag),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    l10n.updateBannerBody,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: state.dismissUpdate,
              style: TextButton.styleFrom(
                foregroundColor: palette.muted,
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: Text(l10n.actionLater),
            ),
            const SizedBox(width: 2),
            FilledButton(
              onPressed: () => openReleasePage(context, release.url),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: const StadiumBorder(),
              ),
              child: Text(l10n.actionView),
            ),
          ],
        ),
      ),
    );
  }
}

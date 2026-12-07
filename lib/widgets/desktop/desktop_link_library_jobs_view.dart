import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mornye_neo/l10n/l10n.dart';
import 'package:mornye_neo/services/link/desktop/link_desktop_host.dart';
import 'package:mornye_neo/services/link/link_library_jobs.dart';
import 'package:mornye_neo/theme/app_tokens.dart';
import 'package:mornye_neo/theme/mornye_neo_theme.dart';
import 'package:mornye_neo/utils/desktop_platform.dart';
import 'package:mornye_neo/widgets/app_bottom_sheet.dart';
import 'package:mornye_neo/widgets/desktop/network_desktop_list.dart'
    show NetworkDesktopNote;
import 'package:mornye_neo/widgets/error_card.dart';
import 'package:mornye_neo/widgets/link/link_library_actions.dart';
import 'package:mornye_neo/widgets/settings_group.dart';

Future<void> showDesktopLinkLibraryJobs(BuildContext context) =>
    showAppScrollableBottomSheet<void>(
      context: context,
      title: context.l10n.linkFileJobs,
      builder: (context, scroll) =>
          DesktopLinkLibraryJobsView(scrollController: scroll),
    );

/// All phones' file changes on this computer, including completed work from
/// a phone that has disconnected. No phone connection is needed to read them.
class DesktopLinkLibraryJobsView extends ConsumerWidget {
  const DesktopLinkLibraryJobsView({super.key, this.scrollController});

  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(linkDesktopHostProvider);
    final host = ref.read(linkDesktopHostProvider.notifier);
    final jobs = state.libraryJobs.reversed
        .where(
          (entry) =>
              entry.job.action != LinkLibraryAction.readMetadata &&
              entry.job.action != LinkLibraryAction.reEnrichPreview,
        )
        .toList();
    final tokens = context.tokens;
    // Mornye Neo on a computer: plain rows with hairlines, and a gray line
    // while there are none.
    if (context.isMornye && isDesktopPlatform) {
      return ListView(
        controller: scrollController,
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 14),
        children: [
          if (jobs.isEmpty)
            NetworkDesktopNote(
              message: context.l10n.linkFileJobsEmpty,
              detail: context.l10n.linkDesktopFileJobsEmptyMessage,
            )
          else
            for (final (i, entry) in jobs.indexed)
              LinkLibraryJobRow(
                key: ValueKey('${entry.deviceId}:${entry.job.id}'),
                job: entry.job,
                deviceName: host.deviceName(entry.deviceId),
                showDivider: i < jobs.length - 1,
                onCancel: () =>
                    host.cancelLibraryJob(entry.deviceId, entry.job.id),
              ),
        ],
      );
    }
    return ListView(
      controller: scrollController,
      shrinkWrap: true,
      padding: EdgeInsets.fromLTRB(tokens.gapMd, 0, tokens.gapMd, tokens.gapLg),
      children: [
        if (jobs.isEmpty)
          EmptyState(
            icon: Icons.history,
            title: context.l10n.linkFileJobsEmpty,
            message: context.l10n.linkDesktopFileJobsEmptyMessage,
          )
        else
          SettingsGroup(
            children: [
              for (final (i, entry) in jobs.indexed)
                LinkLibraryJobRow(
                  key: ValueKey('${entry.deviceId}:${entry.job.id}'),
                  job: entry.job,
                  deviceName: host.deviceName(entry.deviceId),
                  showDivider: i < jobs.length - 1,
                  onCancel: () =>
                      host.cancelLibraryJob(entry.deviceId, entry.job.id),
                ),
            ],
          ),
      ],
    );
  }
}

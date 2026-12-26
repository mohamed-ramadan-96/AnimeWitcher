import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/domain/entity/multimedia_item.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/storage/library_category.dart';
import '../../../../core/storage/witanime_library_service.dart'
    show WitanimePermanentRejectionException;
import '../../../../core/utils/catalog_title.dart';
import '../../../../core/utils/localized_text.dart';
import '../../../../shared/widgets/taskbar_visibility.dart';
import '../../../details/presentation/widgets/details_hero_library_actions.dart';
import '../../../library/presentation/library_auth.dart';
import '../../../library/presentation/library_provider.dart';

/// TV quick actions for a focused catalogue card, opened with a long
/// press on OK (the existing [CardsWrapper] long-press path).
///
/// Long-press was chosen over "Down into an action row": Down already
/// means "next home row" in the deterministic home sequence, and an
/// extra action stop under every card would break both that and
/// Left/Right card walking. A modal sheet leaves traversal untouched;
/// Back closes it and focus returns to the card.
///
/// Play reuses the hero's existing route (`openDetails(autoPlay: true)`,
/// which opens Details and starts playback there — there is no direct
/// play-from-catalogue route for a title with no saved episode).
/// Add-to-library reuses the same category assignment the Details page
/// performs (`Library.addItem` with `LibraryCategory.assignmentValuesFor`),
/// including its sign-in requirement, which is reported, not bypassed.
Future<void> showTvCardQuickActions(
  BuildContext context,
  MultimediaItem item,
) async {
  final title = catalogDisplayTitle(context, item);
  final isManga = item.contentType == MultimediaContentType.manga;
  final presentation = isManga
      ? DetailsLibraryMenuPresentation.manga
      : DetailsLibraryMenuPresentation.anime;
  final categories = LibraryCategory.assignmentValuesFor(item);

  final action = await showModalOverTaskbar<Object>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => Consumer(
      builder: (context, ref, _) {
        final currentCategory = ref
            .read(libraryProvider.notifier)
            .itemCategory(
              item.url,
              providerId: item.provider,
              manga: isManga,
            );
        return SafeArea(
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                const SizedBox(height: 8),
                if (!isManga)
                  ListTile(
                    autofocus: true,
                    leading: const Icon(Icons.play_arrow_rounded),
                    title: Text(
                      appText(context, english: 'Play', arabic: 'تشغيل'),
                    ),
                    onTap: () => Navigator.pop(sheetContext, _playAction),
                  ),
                for (final category in categories)
                  ListTile(
                    autofocus: isManga && category == categories.first,
                    leading: Icon(
                      category == currentCategory
                          ? Icons.check_circle_rounded
                          : Icons.add_circle_outline_rounded,
                    ),
                    title: Text(presentation.labelFor(context, category)),
                    onTap: () => Navigator.pop(sheetContext, category),
                  ),
                ListTile(
                  leading: const Icon(Icons.close),
                  title: Text(
                    appText(context, english: 'Cancel', arabic: 'إلغاء'),
                  ),
                  onTap: () => Navigator.pop(sheetContext),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  if (action == null || !context.mounted) return;
  if (action == _playAction) {
    unawaited(item.openDetails(context, autoPlay: true));
    return;
  }
  if (action is! LibraryCategory) return;
  // The sheet's Consumer is gone; read the keep-alive providers through
  // the card's own context, which is still mounted under the sheet route.
  final container = ProviderScope.containerOf(context);
  final notifications = container.read(notificationServiceProvider);
  try {
    await container
        .read(libraryProvider.notifier)
        .addItem(item, category: action);
    if (!context.mounted) return;
    notifications.showSuccess(
      appText(
        context,
        english: 'Added to ${presentation.labelFor(context, action)}',
        arabic: 'أُضيف إلى «${presentation.labelFor(context, action)}»',
      ),
    );
  } on LibrarySignInRequiredException {
    if (!context.mounted) return;
    notifications.showInfo(
      librarySignInRequiredMessage(english: appUsesEnglish(context)),
      icon: Icons.lock_outline_rounded,
    );
  } on WitanimePermanentRejectionException catch (error) {
    notifications.showError(error.message);
  } catch (_) {
    if (!context.mounted) return;
    notifications.showError(
      appText(
        context,
        english: 'Could not update your list. Try again.',
        arabic: 'تعذّر تحديث القائمة. حاول مجددًا.',
      ),
    );
  }
}

const Object _playAction = Object();

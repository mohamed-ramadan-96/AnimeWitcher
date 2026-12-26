import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/account/animewitcher_comment_models.dart'
    show animeWitcherNativeProviderId;
import '../../core/account/animewitcher_sync_ids.dart';
import '../../core/domain/entity/multimedia_item.dart';
import '../../core/storage/history_repository.dart' show HistoryItem;
import '../../core/utils/episode_label.dart' show episodeNumberFromGenericLabel;
import '../../core/utils/localized_text.dart';
import '../../core/utils/responsive_breakpoints.dart';
import '../../features/library/presentation/history_provider.dart';

/// What a TV card may honestly claim about new episodes for one title.
///
/// There is no stored "episodes since last visit" counter and the watched
/// set is keyed by hashed episode URLs, so it cannot be enumerated per
/// title. The only real inputs are the episode a latest-episodes row
/// represents ([MultimediaItem.catalogEpisodeNumber], or the number parsed
/// from its episode badge) and the last episode in the user's history for
/// the same title. [count] is therefore "episodes after the last one
/// played", shown only when both numbers are known integers; [isNew] is
/// the weaker marker for a followed title that just appeared in the
/// latest-episodes rail without a usable history entry. Anything else
/// renders nothing rather than inventing a number.
typedef NewEpisodesState = ({int? count, bool isNew});

const NewEpisodesState _none = (count: null, isNew: false);

Object _identity(MultimediaItem item) {
  final url = item.url.trim();
  final nativeId = item.provider == animeWitcherNativeProviderId
      ? AnimeWitcherSyncIds.animeIdFromUrl(url)
      : null;
  return (
    item.contentType,
    item.isDubbed,
    nativeId == null ? url : AnimeWitcherSyncIds.mainUrl(nativeId),
  );
}

bool _sameWork(MultimediaItem item, MultimediaItem historyItem) {
  final provider = item.provider?.trim() ?? '';
  final historyProvider = historyItem.provider?.trim() ?? '';
  if (provider.isNotEmpty &&
      historyProvider.isNotEmpty &&
      provider != historyProvider) {
    return false;
  }
  return _identity(item) == _identity(historyItem);
}

/// Highest episode number in [history] for [item]'s title, or null when
/// history has no usable entry. [seasonMismatch] flags a per-season
/// history number that cannot be subtracted from a catalog number whose
/// season basis is unknown.
({int? episode, bool seasonMismatch}) lastPlayedEpisodeFor(
  MultimediaItem item,
  Iterable<HistoryItem> history,
) {
  int? lastPlayed;
  var seasonMismatch = false;
  for (final entry in history) {
    final episode = entry.episode;
    if (episode == null || episode <= 0) continue;
    if (!_sameWork(item, entry.item)) continue;
    if ((entry.season ?? 1) > 1) seasonMismatch = true;
    if (lastPlayed == null || episode > lastPlayed) lastPlayed = episode;
  }
  return (episode: lastPlayed, seasonMismatch: seasonMismatch);
}

/// Pure form of the badge decision, so it can be unit-tested without
/// providers. [followed] means the title is in the user's watching list;
/// [recentlyAdded] means this card comes from a latest-episodes rail.
NewEpisodesState newEpisodesStateFor(
  MultimediaItem item, {
  required int? lastPlayedEpisode,
  required bool seasonMismatch,
  required bool followed,
  required bool recentlyAdded,
}) {
  if (!recentlyAdded) return _none;
  if (item.contentType != MultimediaContentType.anime &&
      item.contentType != MultimediaContentType.series) {
    return _none;
  }
  final latest =
      item.catalogEpisodeNumber ??
      episodeNumberFromGenericLabel(item.episodeBadge);
  if (latest == null ||
      latest <= 0 ||
      latest != latest.roundToDouble() ||
      lastPlayedEpisode == null ||
      seasonMismatch) {
    // Fractional specials, unnumbered rows and titles with no usable
    // history have no countable gap; a followed title in this rail still
    // honestly earns the plain new marker. A title already watched up to
    // the latest episode earns neither (handled below).
    if (lastPlayedEpisode != null &&
        latest != null &&
        latest > 0 &&
        latest == latest.roundToDouble() &&
        !seasonMismatch &&
        latest.toInt() <= lastPlayedEpisode) {
      return _none;
    }
    return followed ? (count: null, isNew: true) : _none;
  }
  final count = latest.toInt() - lastPlayedEpisode;
  if (count <= 0) return _none;
  return (count: count, isNew: true);
}

/// TV-only new-episode badge for a catalog card. Overlay it on the card's
/// poster corner; it sizes itself and ignores pointers. Renders nothing
/// off TV and nothing when the data cannot support a claim.
class NewEpisodesBadge extends ConsumerWidget {
  final MultimediaItem item;

  /// The title is in the user's watching/followed list.
  final bool followed;

  /// This card sits in a latest-episodes / recently-added rail.
  final bool recentlyAdded;

  const NewEpisodesBadge({
    super.key,
    required this.item,
    this.followed = false,
    this.recentlyAdded = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!context.isTv || !recentlyAdded) return const SizedBox.shrink();
    // Select only this title's last-played episode from each history so
    // unrelated history writes do not rebuild the badge. Continue
    // Watching and full history can disagree; the further episode wins.
    final fromContinue = ref.watch(
      continueWatchingProvider.select(
        (items) => lastPlayedEpisodeFor(item, items),
      ),
    );
    final fromHistory = ref.watch(
      watchHistoryProvider.select(
        (items) => lastPlayedEpisodeFor(item, items),
      ),
    );
    final episodes = [fromContinue.episode, fromHistory.episode]
        .whereType<int>();
    final state = newEpisodesStateFor(
      item,
      lastPlayedEpisode: episodes.isEmpty
          ? null
          : episodes.reduce((a, b) => a > b ? a : b),
      seasonMismatch:
          fromContinue.seasonMismatch || fromHistory.seasonMismatch,
      followed: followed,
      recentlyAdded: recentlyAdded,
    );
    final count = state.count;
    if (count == null && !state.isNew) return const SizedBox.shrink();

    final colors = Theme.of(context).colorScheme;
    final label = count == null
        ? appText(context, english: 'New', arabic: 'جديد')
        : '+$count';
    final semantics = count == null
        ? appText(
            context,
            english: 'New episode available',
            arabic: 'توجد حلقة جديدة',
          )
        : appText(
            context,
            english: '$count new unwatched episodes',
            arabic: '$count حلقة جديدة لم تُشاهد بعد',
          );
    return IgnorePointer(
      child: Semantics(
        label: semantics,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: colors.primary,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: colors.onPrimary,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  color: colors.onPrimary,
                  fontSize: 11,
                  height: 1.1,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

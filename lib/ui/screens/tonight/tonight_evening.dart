part of 'tonight_screen.dart';

/// The time as the viewer's clock shows it.
String tonightClock(DateTime time) {
  final prefs = GetIt.instance;
  return formatClockTime(
    time,
    use24Hour:
        !prefs.isRegistered<UserPreferences>() ||
        prefs<UserPreferences>().get(UserPreferences.use24HourClock),
  );
}

/// The next time the clock shows [hour]:[minute], tonight or past midnight.
DateTime tonightNextTime(DateTime now, int hour, int minute) {
  final today = DateTime(now.year, now.month, now.day, hour, minute);
  return today.isAfter(now)
      ? today
      : DateTime(now.year, now.month, now.day + 1, hour, minute);
}

/// A first bedtime to adjust from: half past eleven, or two hours from now
/// once that is too close or far off.
DateTime tonightDefaultBedtime(DateTime now) {
  final usual = tonightNextTime(now, 23, 30);
  final left = usual.difference(now).inMinutes;
  if (left >= 60 && left <= TonightAnswers.maxExactMinutes) return usual;
  final later = now.add(const Duration(hours: 2));
  return DateTime(
    later.year,
    later.month,
    later.day,
    later.hour,
    later.minute - later.minute % 5,
  );
}

/// When [c] ends if it is started at [now], for what can be started: a
/// title still to request has no start to count from.
String? tonightEndText(
  AppLocalizations l10n,
  TonightCandidate c,
  DateTime now, {
  bool ready = false,
}) {
  final left = c.minutesLeft;
  if (left == null) return null;
  if (!ready &&
      c.availability != TonightAvailability.inLibrary &&
      c.availability != TonightAvailability.iptv) {
    return null;
  }
  final time = tonightClock(now.add(Duration(minutes: left)));
  return c.isMovie
      ? l10n.tonightEndsAround(time)
      : l10n.tonightEpisodeEndsAround(time);
}

/// Where the IPTV's copy of [c] plays, null without one.
String? tonightIptvRoute(TonightCandidate c) {
  final copy = c.iptv;
  final catalog = currentProviderCatalog();
  if (copy == null || catalog == null) return null;
  final quality = defaultQuality(copy.qualities, MaTvDevice.maxHeight);
  return Destinations.providerPlayer(
    url: catalog.movieUrl(copy, quality: quality),
    title: providerPlayerTitle(copy, quality: quality),
    watch: IptvWatch.movie(copy),
  );
}

/// Sets the evening's exact length, or the bedtime, by steps a remote
/// reaches as easily as a thumb.
class TonightLimitPicker extends StatelessWidget {
  final TonightAnswers answers;
  final DateTime now;
  final ValueChanged<TonightAnswers> onChanged;

  const TonightLimitPicker({
    super.key,
    required this.answers,
    required this.now,
    required this.onChanged,
  });

  void _move(int minutes) {
    final bed = answers.bedtime;
    onChanged(
      bed != null
          ? answers.withBedtime(bed.add(Duration(minutes: minutes)), now: now)
          : answers.withExactMinutes(answers.exactMinutes! + minutes),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final onBg = AppColorScheme.onBackground;
    final bed = answers.bedtime;
    final left = answers.budgetAt(now) ?? 0;
    Widget step(int minutes) => Semantics(
      button: true,
      label: minutes < 0
          ? l10n.tonightLess(-minutes)
          : l10n.tonightMore(minutes),
      excludeSemantics: true,
      child: _Choice(
        label: minutes < 0 ? '\u2212${-minutes}' : '+$minutes',
        selected: false,
        onTap: () => _move(minutes),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              text: bed != null
                  ? tonightClock(bed)
                  : tonightRuntimeText(l10n, answers.exactMinutes!),
              style: TextStyle(
                color: onBg,
                fontSize: 26,
                fontWeight: FontWeight.w800,
              ),
              children: [
                TextSpan(
                  text: bed != null
                      ? '   ${l10n.tonightTimeLeft(tonightRuntimeText(l10n, left))}'
                      : '   ${l10n.tonightExactEnd(tonightClock(now.add(Duration(minutes: left))))}',
                  style: TextStyle(
                    color: onBg.withValues(alpha: 0.7),
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final m in const [-30, -5, 5, 30]) step(m)],
          ),
        ],
      ),
    );
  }
}

/// Two titles in a row that fill the evening, with when each one runs.
class TonightPlanCard extends StatelessWidget {
  final TonightPlan plan;
  final DateTime now;

  /// Minutes the evening leaves.
  final int budgetMinutes;
  final bool busy;
  final bool failed;
  final VoidCallback onPlay;

  /// Null when there is no other evening to offer.
  final VoidCallback? onAnother;

  const TonightPlanCard({
    super.key,
    required this.plan,
    required this.now,
    required this.budgetMinutes,
    required this.onPlay,
    this.onAnother,
    this.busy = false,
    this.failed = false,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final onBg = AppColorScheme.onBackground;
    final schedule = plan.scheduleFrom(now);

    Widget step(TonightPick pick, DateTime start, DateTime end) {
      final c = pick.candidate;
      final url = c.posterUrl;
      final empty = ColoredBox(color: onBg.withValues(alpha: 0.08));
      return Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 48,
              height: 72,
              child: url == null
                  ? empty
                  : BoundedNetworkImage(
                      imageUrl: url,
                      fit: BoxFit.cover,
                      maxWidth: 200,
                      errorBuilder: (_, _, _) => empty,
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${tonightClock(start)} \u2013 ${tonightClock(end)}',
                  style: TextStyle(
                    color: AppColorScheme.accent,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  c.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: onBg,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  [
                    if ((c.nextEpisodeLabel ?? '').isNotEmpty)
                      c.nextEpisodeLabel!,
                    tonightRuntimeText(l10n, c.minutesLeft!),
                    if (c.iptv != null) VjodHeroSource.iptv.label,
                  ].join('  \u00b7  '),
                  style: TextStyle(
                    color: onBg.withValues(alpha: 0.7),
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 720),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: onBg.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.tonightPlanTitle,
            style: TextStyle(
              color: onBg,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            [
              l10n.tonightExactEnd(tonightClock(schedule.last.end)),
              l10n.tonightPlanFits(
                tonightRuntimeText(l10n, plan.minutes),
                tonightRuntimeText(l10n, budgetMinutes),
              ),
            ].join('  \u00b7  '),
            style: TextStyle(color: onBg.withValues(alpha: 0.7), fontSize: 14),
          ),
          for (final (i, pick) in plan.steps.indexed) ...[
            const SizedBox(height: 12),
            step(pick, schedule[i].start, schedule[i].end),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _ActionButton(
                label: l10n.tonightPlanGo,
                icon: Icons.playlist_play_rounded,
                primary: true,
                busy: busy,
                onTap: onPlay,
              ),
              if (onAnother case final another?)
                _ActionButton(
                  label: l10n.tonightPlanAnother,
                  icon: Icons.shuffle_rounded,
                  onTap: another,
                ),
            ],
          ),
          if (failed) ...[
            const SizedBox(height: 10),
            Text(
              l10n.tonightPlanFailed,
              style: const TextStyle(color: Color(0xFFFF8A80)),
            ),
          ],
        ],
      ),
    );
  }
}

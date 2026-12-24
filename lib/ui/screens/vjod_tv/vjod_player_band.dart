// VJOD 5.44 : l'écran de lecture du direct au style de VJOD (maquette validée
// par Jon le 15/12). Le bandeau du bas reprend la Une des autres écrans : le
// programme en grand (Anton), sa progression, l'heure, et une rangée de
// boutons qui se pressent au doigt comme à la télécommande (le cadre blanc
// suit ◀ ▶, OK valide). Sur un téléphone tenu droit, la vidéo est en haut et
// le panneau en dessous.
import 'package:flutter/material.dart';

import '../../../data/services/vjod/ma_tv.dart';
import '../../widgets/vjod/vjod_widgets.dart';
import 'ma_tv_widgets.dart';

/// Un bouton du bandeau.
class VjodPlayerAction {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Rouge (Enregistrer) ou mis en avant (Revenir au direct).
  final bool accent;

  /// Ce que fait le bouton, quel que soit son dessin du moment : le cadre de
  /// la télécommande suit le bouton, pas sa place dans la rangée.
  final String id;

  const VjodPlayerAction(this.icon, this.label, this.onTap, {this.accent = false, this.id = ''});
}

/// La place du bouton [id] dans [actions] ; « Chaînes » quand il n'y est plus.
int vjodBandIndex(List<VjodPlayerAction> actions, String id) {
  final at = actions.indexWhere((a) => a.id == id);
  if (at >= 0) return at;
  final list = actions.indexWhere((a) => a.id == 'list');
  return list < 0 ? 0 : list;
}

const _ink = Color(0xFFF2F2F2);
const _mute = Color(0xFFC9C9CC);
const _faint = Color(0xFF8D8D92);
const _page = Color(0xFF0D0D0E);
const _button = Color(0xEB1B1B1D);
const _red = Color(0xFFE5303A);
const _gold = Color(0xFFF2C14E);

/// « fin dans 1 h 09 », « fin dans 12 min ».
String vjodEndsIn(MaTvProgram p, DateTime now) {
  final left = p.end.difference(now);
  if (left.isNegative) return '';
  final h = left.inHours, m = left.inMinutes % 60;
  if (h == 0) return 'fin dans ${m < 1 ? 1 : m} min';
  return 'fin dans $h h ${m.toString().padLeft(2, '0')}';
}

/// Une pastille du bandeau, au style des filtres de VJOD : sombre, ivoire
/// quand le cadre de la télécommande est dessus.
class VjodPlayerPill extends StatelessWidget {
  final VjodPlayerAction action;
  final bool focused;
  final double scale;

  const VjodPlayerPill({super.key, required this.action, required this.focused, this.scale = 1});

  @override
  Widget build(BuildContext context) {
    final s = scale;
    final fg = focused ? const Color(0xFF141414) : (action.accent ? _red : _ink);
    return Semantics(
      button: true,
      label: action.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: action.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          constraints: BoxConstraints(minHeight: 44 * s.clamp(1.0, 2.0)),
          padding: EdgeInsets.symmetric(horizontal: 20 * s, vertical: 12 * s),
          decoration: BoxDecoration(
            color: focused ? _ink : _button,
            borderRadius: BorderRadius.circular(999),
            boxShadow: focused
                ? const [
                    BoxShadow(color: _page, spreadRadius: 3),
                    BoxShadow(color: _ink, spreadRadius: 6),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(action.icon, size: 20 * s, color: fg),
              SizedBox(width: 8 * s),
              Text(
                action.label,
                style: TextStyle(color: fg, fontSize: 17 * s, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Le bandeau du bas (TV, Fold ouvert, ordinateur, téléphone couché).
class VjodPlayerBand extends StatelessWidget {
  final MaTvChannel channel;
  final DateTime now;
  final bool favorite;
  final String? status;
  final String? sourceLine;
  final String? replayLabel;

  /// Les chiffres tapés à la télécommande, en attente.
  final String typedNumber;
  final List<VjodPlayerAction> actions;

  /// La pastille sous le cadre de la télécommande, -1 au doigt.
  final int focused;
  final List<GlobalKey> actionKeys;
  final bool showRemoteHint;

  const VjodPlayerBand({
    super.key,
    required this.channel,
    required this.now,
    required this.actions,
    required this.actionKeys,
    this.favorite = false,
    this.status,
    this.sourceLine,
    this.replayLabel,
    this.typedNumber = '',
    this.focused = -1,
    this.showRemoteHint = false,
  });

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // La maquette est dessinée sur 1280 de large ; un téléphone couché est
    // bas : on se règle aussi sur la hauteur.
    final s = (size.width / 1280).clamp(0.62, 1.3) * (size.height < 500 ? 0.86 : 1.0);
    final cur = channel.programAt(now);
    final next = channel.programAfter(now);
    final title = replayLabel ?? cur?.title ?? channel.name;
    final line = [
      if (status != null && status!.isNotEmpty) status!,
      if (sourceLine != null && sourceLine!.isNotEmpty) sourceLine!,
    ].join('  ·  ');
    final pad = MediaQuery.paddingOf(context);
    return Container(
      padding: EdgeInsets.fromLTRB(
        44 * s + pad.left,
        96 * s,
        44 * s + pad.right,
        26 * s + pad.bottom,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x000D0D0E), Color(0xEB0D0D0E), _page],
          stops: [0, 0.38, 1],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (size.height >= 500) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(12 * s),
                  child: Container(
                    color: const Color(0xFF1B1B1D),
                    padding: EdgeInsets.all(8 * s),
                    child: MaTvLogo(url: channel.logo, name: channel.name, size: 72 * s),
                  ),
                ),
                SizedBox(width: 20 * s),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10 * s,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          typedNumber.isNotEmpty ? typedNumber : '${channel.number}',
                          style: TextStyle(
                            color: typedNumber.isNotEmpty ? _gold : _ink,
                            fontSize: 16 * s,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(channel.name, style: TextStyle(color: _mute, fontSize: 16 * s, fontWeight: FontWeight.w600)),
                        if (favorite) Text('★ Favori', style: TextStyle(color: _gold, fontSize: 16 * s, fontWeight: FontWeight.w600)),
                        if (line.isNotEmpty)
                          Text('·  $line', style: TextStyle(color: _mute, fontSize: 15 * s, fontWeight: FontWeight.w500)),
                      ],
                    ),
                    SizedBox(height: 4 * s),
                    Text(
                      title.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: vjodDisplay(52 * s, color: _ink, height: 1.08),
                    ),
                    if (cur != null && replayLabel == null) ...[
                      SizedBox(height: 10 * s),
                      Row(
                        children: [
                          Text(maTvTime(cur.start), style: TextStyle(color: _mute, fontSize: 15 * s, fontWeight: FontWeight.w600)),
                          SizedBox(width: 12 * s),
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(
                                value: cur.progressAt(now),
                                minHeight: 5 * s,
                                backgroundColor: const Color(0xFF2A2A2D),
                                valueColor: const AlwaysStoppedAnimation(_ink),
                              ),
                            ),
                          ),
                          SizedBox(width: 12 * s),
                          Text(maTvTime(cur.end), style: TextStyle(color: _mute, fontSize: 15 * s, fontWeight: FontWeight.w600)),
                          if (next != null) ...[
                            SizedBox(width: 14 * s),
                            Flexible(
                              child: Text(
                                'Ensuite · ${next.title}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: _faint, fontSize: 15 * s),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: 24 * s),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(maTvTime(now), style: vjodDisplay(44 * s, color: _ink)),
                  if (cur != null && replayLabel == null)
                    Text(vjodEndsIn(cur, now), style: TextStyle(color: _faint, fontSize: 14 * s)),
                ],
              ),
            ],
          ),
          SizedBox(height: 20 * s),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 8 * s),
              child: Row(
                children: [
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0) SizedBox(width: 12 * s),
                    VjodPlayerPill(
                      key: i < actionKeys.length ? actionKeys[i] : null,
                      action: actions[i],
                      focused: i == focused,
                      scale: s,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (showRemoteHint) ...[
            SizedBox(height: 8 * s),
            Text(
              '▲▼ chaînes  ·  ◀▶ choisir  ·  OK valider  ·  Retour chaîne précédente  ·  OK long ou Menu : options',
              style: TextStyle(color: _faint, fontSize: 13 * s),
            ),
          ],
        ],
      ),
    );
  }
}

/// Le téléphone tenu droit : sous la vidéo, le programme, huit gros boutons,
/// puis les chaînes voisines de la liste.
class VjodPlayerPortraitPanel extends StatelessWidget {
  final MaTvChannel channel;
  final DateTime now;
  final bool favorite;
  final String? status;
  final String? replayLabel;
  final List<VjodPlayerAction> actions;
  final List<MaTvChannel> nextChannels;
  final ValueChanged<MaTvChannel> onChannel;
  final String nextTitle;

  const VjodPlayerPortraitPanel({
    super.key,
    required this.channel,
    required this.now,
    required this.actions,
    required this.nextChannels,
    required this.onChannel,
    this.favorite = false,
    this.status,
    this.replayLabel,
    this.nextTitle = 'À CÔTÉ',
  });

  @override
  Widget build(BuildContext context) {
    final cur = channel.programAt(now);
    final title = replayLabel ?? cur?.title ?? channel.name;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ColoredBox(
      color: _page,
      child: ListView(
        padding: EdgeInsets.fromLTRB(18, 16, 18, 24 + bottom),
        children: [
          Text(
            [
              '${channel.number} · ${channel.name}',
              if (favorite) '★',
              if (status != null && status!.isNotEmpty) status!,
            ].join(' · '),
            style: const TextStyle(color: Color(0xFFA9A9AE), fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(title.toUpperCase(), maxLines: 2, overflow: TextOverflow.ellipsis, style: vjodDisplay(34, color: _ink, height: 1.1)),
          if (cur != null && replayLabel == null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Text(maTvTime(cur.start), style: const TextStyle(color: Color(0xFFA9A9AE), fontSize: 13)),
                const SizedBox(width: 10),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: cur.progressAt(now),
                      minHeight: 5,
                      backgroundColor: const Color(0xFF2A2A2D),
                      valueColor: const AlwaysStoppedAnimation(_ink),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(maTvTime(cur.end), style: const TextStyle(color: Color(0xFFA9A9AE), fontSize: 13)),
              ],
            ),
          ],
          const SizedBox(height: 16),
          GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 1.05,
            children: [
              for (final a in actions)
                Semantics(
                  button: true,
                  label: a.label,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: a.onTap,
                    child: Container(
                      decoration: BoxDecoration(color: const Color(0xFF1B1B1D), borderRadius: BorderRadius.circular(14)),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(a.icon, color: a.accent ? _red : _ink, size: 24),
                          const SizedBox(height: 6),
                          Text(
                            a.label,
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: _ink, fontSize: 12, fontWeight: FontWeight.w700, height: 1.15),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (nextChannels.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(nextTitle, style: vjodDisplay(22, color: _ink)),
            const SizedBox(height: 10),
            for (final c in nextChannels)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChannel(c),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: const Color(0xFF161618), borderRadius: BorderRadius.circular(12)),
                    child: Row(
                      children: [
                        MaTvLogo(url: c.logo, name: c.name, size: 44),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${c.number}  ${c.name}', style: const TextStyle(color: Color(0xFFA9A9AE), fontSize: 12, fontWeight: FontWeight.w700)),
                              Text(
                                c.programAt(now)?.title ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: _ink, fontSize: 15, fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Un rond du haut de l'écran (Fermer, Chaînes, Plus…).
class VjodPlayerRoundButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final double size;

  const VjodPlayerRoundButton({super.key, required this.icon, required this.label, required this.onTap, this.size = 48});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: size,
            height: size,
            decoration: const BoxDecoration(color: _button, shape: BoxShape.circle),
            child: Icon(icon, color: _ink, size: size * 0.46),
          ),
        ),
      ),
    );
  }
}

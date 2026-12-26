import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/contacts/contacts_repository.dart';
import '../../core/recorder/recording_playback.dart';
import '../../core/recorder/recordings_repository.dart';
import '../../core/contacts/shown_number.dart';
import '../../core/haptics/haptics.dart';
import '../../core/telecom/call_info.dart';
import '../../l10n/l10n.dart';
import '../../theme/one_ui_theme.dart';
import '../../widgets/cos_dialog.dart';
import '../../widgets/letter_avatar.dart';
import '../../widgets/one_ui_floating_action_bar.dart';
import '../../widgets/one_ui_floating_menu.dart';
import '../../widgets/one_ui_group_card.dart';
import '../../widgets/one_ui_subpage.dart';
import '../../widgets/one_ui_toast.dart';
import '../../widgets/round_header_controls.dart';
import '../../widgets/search_bar_row.dart';
import '../../widgets/select_mark.dart';
import '../recents/call_log.dart' show dayLabel, timeLabel;

enum RecordingFilter { all, starred, contacts, unknown }

/// Who a recording is with: the contact's name, else the number, else Unknown.
String recordingName(AppLocalizations l10n, CallRecording r) =>
    (r.number == null ? null : ContactsRepository.instance.nameFor(r.number!) ?? shownNumber(r.number!)) ??
    l10n.unknown;

/// What the search and filter keep, newest first as the companion lists them.
List<CallRecording> filterRecordings(
  List<CallRecording> all,
  RecordingFilter filter,
  String query, {
  required String? Function(String number) nameFor,
}) {
  final q = query.trim().toLowerCase();
  final digits = q.replaceAll(RegExp(r'[^0-9+]'), '');
  return all.where((r) {
    final name = r.number == null ? null : nameFor(r.number!);
    final keep = switch (filter) {
      RecordingFilter.all => true,
      RecordingFilter.starred => r.starred,
      RecordingFilter.contacts => name != null,
      RecordingFilter.unknown => name == null,
    };
    if (!keep || q.isEmpty) return keep;
    return (name ?? '').toLowerCase().contains(q) ||
        (r.title ?? '').toLowerCase().contains(q) ||
        (digits.isNotEmpty && (r.number ?? '').contains(digits));
  }).toList();
}

/// All recordings from One Recorder: searchable, filtered, grouped by day, with
/// play, star, rename, share, save to phone and delete (one at a time or selected).
class RecordingsScreen extends StatefulWidget {
  const RecordingsScreen({super.key});

  @override
  State<RecordingsScreen> createState() => _RecordingsScreenState();
}

class _RecordingsScreenState extends State<RecordingsScreen> {
  final _query = TextEditingController();
  final _all = ValueNotifier<List<CallRecording>>(const []);
  final _filter = ValueNotifier(RecordingFilter.all);

  /// Null while not selecting.
  final _selected = ValueNotifier<Set<String>?>(null);

  /// The rows on screen are [CallRecording]s, but the files are ours; this is the join between them.
  Map<String, PrismRecording> _files = const {};
  int _unreadable = 0;

  /// Attempts that produced no file: said out loud instead of leaving an empty list.
  List<FailedAttempt> _failures = const [];
  String? _playing;
  final _menuKeys = <String, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _query.dispose();
    _all.dispose();
    _filter.dispose();
    _selected.dispose();
    super.dispose();
  }

  /// Our files, mapped onto the row model the list already draws. Nothing here asks the old
  /// companion for anything.
  Future<void> _refresh() async {
    final repo = RecordingsRepository.instance;
    final files = await repo.list();
    final list = [
      for (final f in files)
        CallRecording(
          name: f.name,
          number: f.number,
          start: f.startedAt,
          duration: Duration(seconds: f.seconds),
          bytes: f.bytes,
          starred: f.starred,
          title: f.title,
        ),
    ];
    await spaceNumbers([for (final r in list) ?r.number]);
    if (!mounted) return;
    setState(() {
      _files = {for (final f in files) f.name: f};
      _unreadable = repo.unreadable;
      _failures = repo.failures;
      _all.value = list;
    });
  }

  /// The file behind a row, for the actions that touch the disk.
  PrismRecording? _fileFor(CallRecording r) => _files[r.name];

  String _fileNameFor(AppLocalizations l10n, CallRecording r) =>
      '${r.title ?? ContactsRepository.instance.nameFor(r.number ?? '') ?? r.number ?? l10n.unknown}'
      ' · ${timeLabel(l10n, r.start)}.wav';

  /// Shares the recording file itself (the sheet also saves it to Files/Drive, which is what
  /// "Save to phone" used to do through the companion).
  Future<void> _share(List<CallRecording> list, {required bool saving}) async {
    final l10n = context.l10n;
    final files = [for (final r in list) ?_fileFor(r)];
    if (files.isEmpty) {
      OneUIToast.show(context, l10n.recordingMissing);
      return;
    }
    await SharePlus.instance.share(
      ShareParams(
        files: [for (final r in list) XFile(_fileFor(r)!.file.path, name: _fileNameFor(l10n, r))],
        fileNameOverrides: [for (final r in list) _fileNameFor(l10n, r)],
      ),
    );
    if (saving && mounted) OneUIToast.show(context, l10n.recordingsSaved(list.length));
  }

  List<CallRecording> get _shown =>
      filterRecordings(_all.value, _filter.value, _query.text, nameFor: ContactsRepository.instance.nameFor);

  void _toggle(CallRecording r) {
    final set = {...?_selected.value};
    set.contains(r.name) ? set.remove(r.name) : set.add(r.name);
    _selected.value = set.isEmpty ? null : set;
  }

  Future<void> _rename(CallRecording r) async {
    final l10n = context.l10n;
    final title = await showCosTextInput(
      context,
      title: l10n.renameRecording,
      initialValue: r.title ?? '',
      confirmLabel: l10n.save,
    );
    if (title == null || !mounted) return;
    final file = _fileFor(r);
    if (file == null) {
      OneUIToast.show(context, l10n.recordingMissing);
      return;
    }
    await RecordingsRepository.instance.rename(file, title);
    if (mounted) _refresh();
  }

  Future<void> _save(List<CallRecording> list) => _share(list, saving: true);

  Future<void> _delete(List<CallRecording> list) async {
    final l10n = context.l10n;
    final ok = await showCosConfirm(
      context,
      title: l10n.deleteRecordings(list.length),
      message: l10n.deleteAllRecordingsMessage,
      confirmLabel: l10n.delete,
      destructive: true,
    );
    if (!ok) return;
    for (final r in list) {
      final file = _fileFor(r);
      if (file != null) await RecordingsRepository.instance.delete(file);
    }
    _selected.value = null;
    _refresh();
  }

  /// Tap plays, tap again stops. A file that will not play says why.
  Future<void> _play(CallRecording r) async {
    final l10n = context.l10n;
    final file = _fileFor(r);
    if (file == null) {
      OneUIToast.show(context, l10n.recordingMissing);
      return;
    }
    if (!file.playable) {
      OneUIToast.show(context, l10n.recordingProblem(file.problem!));
      return;
    }
    if (_playing == r.name) {
      await RecordingPlayback.stop();
      if (mounted) setState(() => _playing = null);
      return;
    }
    try {
      await RecordingPlayback.play(file.file.path);
      if (mounted) setState(() => _playing = r.name);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _playing = null);
      OneUIToast.show(context, l10n.recordingPlayFailed('$e'));
    }
  }

  void _more(CallRecording r) {
    final l10n = context.l10n;
    OneUIFloatingMenu.show(
      context: context,
      anchorKey: _menuKeys[r.name]!,
      items: [
        OneUIFloatingMenuItem(
          label: r.starred ? l10n.unstar : l10n.star,
          icon: r.starred ? Icons.star_rounded : Icons.star_outline_rounded,
          onTap: () {
            final file = _fileFor(r);
            if (file == null) {
              OneUIToast.show(context, l10n.recordingMissing);
              return;
            }
            RecordingsRepository.instance.star(file, !r.starred).then((_) => _refresh());
          },
        ),
        OneUIFloatingMenuItem(label: l10n.rename, icon: Icons.edit_outlined, onTap: () => _rename(r)),
        OneUIFloatingMenuItem(
          label: l10n.share,
          icon: Icons.share_outlined,
          onTap: () => _share([r], saving: false),
        ),
        OneUIFloatingMenuItem(label: l10n.saveToPhone, icon: Icons.download_rounded, onTap: () => _share([r], saving: true)),
        OneUIFloatingMenuItem(label: l10n.delete, icon: Icons.delete_outline_rounded, onTap: () => _delete([r])),
      ],
    );
  }

  OneUIGroupItem _row(CallRecording r, Set<String>? selected) {
    final l10n = context.l10n;
    final name = recordingName(l10n, r);
    final contact = r.number == null ? null : ContactsRepository.instance.contactFor(r.number!);
    final minutes = r.duration.inSeconds ~/ 60;
    final length = '$minutes:${(r.duration.inSeconds % 60).toString().padLeft(2, '0')}';
    final file = _fileFor(r);
    final problem = file?.problem;
    final problemText = problem == null ? null : l10n.recordingProblem(problem);
    final warningText = file?.warning;
    // The title is the row's own title when it has one; repeating it here cost the width the
    // source label needs, and that label is how we know which tier recorded the call.
    final line = [
      timeLabel(l10n, r.start),
      length,
      ?file?.size,
      ?file?.sourceLabel,
      ?problemText,
      ?warningText,
    ].join(' · ');
    return OneUIGroupItem(
      leading: LetterAvatar(name: contact?.name ?? name, size: 40),
      title: name,
      customSubtitle: Row(
        children: [
          if (r.incoming != null) ...[
            Icon(
              r.incoming! ? Icons.call_received_rounded : Icons.call_made_rounded,
              size: 14,
              color: context.palette.textSecondary,
            ),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: context.palette.textSecondary),
            ),
          ),
        ],
      ),
      onTap: selected != null ? () => _toggle(r) : () => _play(r),
      onLongPress: selected != null
          ? null
          : () {
              Haptics.longPress();
              _selected.value = {r.name};
            },
      // The tick takes the ⋮'s place at the row's end (ColorOS), springing in.
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (selected == null) ...[
            if (r.starred) Icon(Icons.star_rounded, size: 18, color: context.palette.yellow),
            IconButton(
              key: _menuKeys.putIfAbsent(r.name, GlobalKey.new),
              tooltip: l10n.moreOptions,
              icon: Icon(Icons.more_vert_rounded, color: context.palette.textSecondary),
              onPressed: () => _more(r),
            ),
          ],
          SelectMark(selected: selected?.contains(r.name), end: 4),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) {
    final l10n = context.l10n;
    final selected = _selected.value;
    final shown = _shown;
    return ExpandableSearchHeader(
      controller: _query,
      hint: l10n.searchRecordings,
      forceIdle: selected != null,
      idle: (openSearch) => SubpageHeader(
        selecting: selected != null,
        title: l10n.recordings,
        selectionTitle: l10n.selectedCount(selected?.length ?? 0),
        allSelected: selected != null && selected.length == shown.length,
        onCancel: () => _selected.value = null,
        onToggleSelectAll: () =>
            _selected.value = selected?.length == shown.length ? null : shown.map((r) => r.name).toSet(),
        trailingIcon: Icons.search_rounded,
        trailingTooltip: l10n.search,
        onTrailing: openSearch,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: _selected,
      builder: (context, _) {
        final selected = _selected.value;
        final picked = _all.value.where((r) => selected?.contains(r.name) ?? false).toList();
        return PopScope(
          canPop: selected == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _selected.value = null;
          },
          child: OneUISubpage(
            title: l10n.recordings,
            header: _header(context),
            listenable: Listenable.merge([_all, _filter, _query, ContactsRepository.instance.contacts]),
            bottomPill: selected == null
                ? null
                : OneUISubpage.actionBar([
                    OneUIFloatingActionBarItem(
                      icon: Icons.share_outlined,
                      label: l10n.share,
                      onTap: () => _share(picked, saving: false),
                    ),
                    OneUIFloatingActionBarItem(
                      icon: Icons.download_rounded,
                      label: l10n.saveToPhone,
                      onTap: () => _save(picked),
                    ),
                    OneUIFloatingActionBarItem(
                      icon: CupertinoIcons.trash,
                      label: l10n.delete,
                      onTap: () => _delete(picked),
                    ),
                  ]),
            slivers: (context) {
              final shown = _shown;
              // Day groups, like Recents.
              final days = <(String, List<CallRecording>)>[];
              final now = DateTime.now();
              for (final r in shown) {
                final label = dayLabel(l10n, r.start, now);
                if (days.isEmpty || days.last.$1 != label) days.add((label, []));
                days.last.$2.add(r);
              }
              return [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Center(
                      child: FilterTabs(
                        labels: [l10n.all, l10n.filterStarred, l10n.navContacts, l10n.filterUnknown],
                        index: _filter.value.index,
                        onChanged: (i) => _filter.value = RecordingFilter.values[i],
                        // On the plain page under the header: a blur here shows nothing.
                        blur: false,
                      ),
                    ),
                  ),
                ),
                if (_failures.isNotEmpty)
                  SliverToBoxAdapter(
                    child: OneUIGroupCard(
                      headerTitle: l10n.recordingNoAudioTitle,
                      items: [
                        for (final f in _failures)
                          OneUIGroupItem(
                            title: timeLabel(l10n, f.startedAt),
                            subtitle: l10n.recordingNoAudioBody(f.tried),
                          ),
                      ],
                    ),
                  ),
                if (_unreadable > 0)
                  SliverToBoxAdapter(
                    child: OneUIGroupCard(
                      items: [OneUIGroupItem(title: l10n.recordingsUnreadable(_unreadable))],
                    ),
                  ),
                if (shown.isEmpty)
                  SliverToBoxAdapter(
                    child: OneUIGroupCard(
                      items: [
                        OneUIGroupItem(
                          title: _all.value.isEmpty ? l10n.noRecordings : l10n.noMatchingRecordings,
                          subtitle: _all.value.isEmpty ? l10n.noRecordingsSubtitle : null,
                        ),
                      ],
                    ),
                  ),
                for (final (label, items) in days)
                  OneUIGroupCardSliver(
                    headerTitle: label,
                    itemCount: items.length,
                    itemBuilder: (context, i) => _row(items[i], selected),
                  ),
              ];
            },
          ),
        );
      },
    );
  }
}

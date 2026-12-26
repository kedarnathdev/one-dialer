import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/recorder/recorder_bridge.dart';
import '../../core/recorder/recorder_state.dart';
import '../../l10n/l10n.dart';
import '../../theme/one_ui_theme.dart';
import '../../widgets/one_ui_group_card.dart';

/// The recorder's setup, on one card: whether it can record right now, and the exact command that
/// arms it.
///
/// The command is rendered complete — folder and token already substituted — because the token is
/// what makes the helper accept our control files, and a person should never have to assemble or
/// retype it. Copy is one tap; both forms (computer over USB, and a terminal app on the phone) are
/// printed, so whichever he has in front of him works.
class RecorderArmCard extends StatefulWidget {
  const RecorderArmCard({super.key});

  @override
  State<RecorderArmCard> createState() => _RecorderArmCardState();
}

class _RecorderArmCardState extends State<RecorderArmCard> {
  RecorderStatus _status = const RecorderStatus(state: RecorderState.notArmed);
  String _command = '';
  String _phone = '';
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final bridge = RecorderBridge.instance;
    // Before anything is shown: a folder to write into, or a card that says it has none.
    await bridge.ensureFolder();
    final status = await bridge.status();
    final command = await bridge.armingCommand();
    final phone = await bridge.phoneCommand();
    if (!mounted) return;
    setState(() {
      _status = status;
      _command = command;
      _phone = phone;
    });
  }

  Future<void> _copy() async {
    if (_command.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _command));
    if (!mounted) return;
    setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ready = _status.state == RecorderState.armed;
    final recording = _status.state == RecorderState.recording;
    final statusText = ready || recording
        ? l10n.recorderArmedStatus
        : (_status.reason ?? l10n.recorderNotArmedStatus);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OneUIGroupCard(
          items: [
            OneUIGroupItem(
              title: l10n.recorderArmTitle,
              subtitle: statusText,
              subtitleColor: ready || recording ? null : context.palette.error,
              value: ready || recording ? l10n.recorderArmedTag : null,
              onTap: _refresh,
            ),
          ],
        ),
        if (!ready && !recording) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
            child: Text(
              l10n.recorderArmHowto,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.palette.textSecondary),
            ),
          ),
          _CommandBox(
            label: l10n.recorderArmComputerLabel,
            command: _command,
            trailing: TextButton.icon(
              onPressed: _command.isEmpty ? null : _copy,
              icon: Icon(_copied ? Icons.check : Icons.copy_all_outlined, size: 16),
              label: Text(_copied ? l10n.copied : l10n.copy),
            ),
          ),
          _CommandBox(label: l10n.recorderArmPhoneLabel, command: _phone),
          if (_status.detail case final detail?)
            _CommandBox(label: l10n.recorderHelperSaid, command: detail),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.recorderArmEphemeral,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.palette.textSecondary),
                  ),
                ),
                TextButton(onPressed: _refresh, child: Text(l10n.recorderArmRecheck)),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _CommandBox extends StatelessWidget {
  const _CommandBox({required this.label, required this.command, this.trailing});

  final String label;
  final String command;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: palette.textSecondary)),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.pill,
              borderRadius: BorderRadius.circular(14),
            ),
            child: SelectableText(
              command.isEmpty ? '…' : command,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

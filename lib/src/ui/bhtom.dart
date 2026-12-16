// The BHTOM telescope network: whether the optical transient was sent there for
// follow-up, the button to send it (with the user's own BHTOM token), and the
// photometry BHTOM gave back. That photometry is reported, not applied: it
// enters the transient only when accepted on the server.

import 'package:flutter/material.dart';

import 'common.dart';

class BhtomTab extends StatefulWidget {
  const BhtomTab(this.name, this.rec, {this.advice, super.key});
  final String name;

  /// Whether the server advises to send it, check by check (`bhtom_advice`); null: a server that gives none.
  final Map<String, dynamic>? advice;

  /// The record of the server (`bhtom` of the transient), null: never sent.
  final Map<String, dynamic>? rec;

  @override
  State<BhtomTab> createState() => _BhtomTabState();
}

class _BhtomTabState extends State<BhtomTab> {
  bool sending = false;
  String? message;

  Future<void> _send(BuildContext context) async {
    final state = AppScope.of(context);
    final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('Send to BHTOM'),
              content: SingleChildScrollView(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text('${widget.name} becomes a target of the BHTOM network, under your BHTOM account: its name, position, '
                    'date of first detection and the message below. This is public to the BHTOM community '
                    'and is not undone from here.'),
                if (widget.advice?['message'] != null) ...[
                  const SizedBox(height: 12),
                  Text('Message to the observers', style: Theme.of(ctx).textTheme.titleSmall),
                  const SizedBox(height: 4),
                  SelectableText('${widget.advice!['message']}', style: Theme.of(ctx).textTheme.bodySmall),
                ],
              ])),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send')),
              ],
            ));
    if (ok != true || !mounted) return;
    setState(() {
      sending = true;
      message = null;
    });
    final err = await state.sendToBhtom(widget.name);
    if (!mounted) return;
    setState(() {
      sending = false;
      message = err == null ? 'Sent.' : 'Not sent: $err';
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final pal = Palette.of(context);
    final small = Theme.of(context).textTheme.bodySmall;
    final rec = widget.rec;
    final status = rec?['status'] as String?;
    final sent = status == 'created' || status == 'adopted';
    final all = ((rec?['photometry'] as List?) ?? const []).cast<Map<String, dynamic>>();
    // BHTOM also gives what the survey archives hold at the position, years back: not a follow-up
    final points = all.where((p) => p['archival'] != true).toList();
    final archival = all.length - points.length;
    final server = state.bhtomServer;
    String when(String k) => fmtTime(DateTime.tryParse(rec?[k] as String? ?? ''), seconds: false);
    return ListView(padding: const EdgeInsets.only(bottom: 24), children: [
      Card(
          margin: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Follow-up by the BHTOM network', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 6),
                if (sent) ...[
                  Text(
                      status == 'created'
                          ? 'Sent as the target ${rec!['target']}'
                          : 'Already followed by BHTOM as the target ${rec!['target']}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(
                      rec['by'] == 'found'
                          ? 'Found there on ${when('time')} UTC, at the position of the transient: somebody else asked for it. '
                              'Nothing was sent from here, and nothing needs to be.'
                          : '${when('time')} UTC, ${rec['by'] == 'automatic' ? 'by the server (automatic)' : 'by a person'}'
                              '${rec['importance'] != null ? '  ·  importance ${fmtNum(rec['importance'] as num?)}, cadence ${fmtNum(rec['cadence'] as num?)}' : ''}',
                      style: small?.copyWith(color: pal.ink2)),
                  if (rec['url'] != null) Text('${rec['url']}', style: small?.copyWith(color: pal.ink2)),
                  if (rec['by'] != 'found' && rec['description'] != null) ...[
                    const SizedBox(height: 8),
                    Text('Message sent to the observers', style: small?.copyWith(fontWeight: FontWeight.w600)),
                    Text('${rec['description']}', style: small),
                  ],
                ] else ...[
                  Text(
                      status == 'error'
                          ? 'A sending failed on ${when('time')} UTC: ${rec?['note'] ?? 'no reason given'}. It can be sent again.'
                          : rec?['looked'] != null
                              ? 'Not sent to BHTOM, and BHTOM follows nothing at this position (asked ${when('looked')} UTC).'
                              : 'Not sent to BHTOM. Whether BHTOM already follows it has not been asked yet '
                                  '(the server asks for every transient, every 6 hours).',
                      style: small),
                  const SizedBox(height: 8),
                  if (widget.advice != null) _Advice(widget.advice!),
                  if (widget.advice?['message'] != null)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Message that goes with it, to the observers', style: small?.copyWith(fontWeight: FontWeight.w600)),
                          Text('${widget.advice!['message']}', style: small),
                        ])),
                  if (state.bhtomToken.isEmpty)
                    Text('Sending needs your own BHTOM token (Settings).', style: small)
                  else
                    FilledButton.icon(
                        icon: const Icon(Icons.send, size: 18),
                        label: Text(sending ? 'Sending...' : 'Send to BHTOM'),
                        onPressed: sending ? null : () => _send(context)),
                ],
                if (message != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(message!, style: const TextStyle(fontWeight: FontWeight.w600))),
                const SizedBox(height: 8),
                Text(
                    server == null
                        ? 'This server does not know BHTOM (older version).'
                        : server['configured'] != true
                            ? 'The server has no BHTOM token of its own: it does not read back what BHTOM observes.'
                            : server['automatic'] == true
                                ? 'The server sends by itself every follow-up that becomes a candidate, and reads back what BHTOM observes.'
                                : 'The server reads back what BHTOM observes; it sends nothing by itself.',
                    style: small?.copyWith(color: pal.ink2)),
              ]))),
      if (sent)
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Text(
                all.isEmpty
                    ? (rec?['photometry_time'] == null
                        ? 'The photometry of BHTOM has not been read yet.'
                        : 'BHTOM has no photometry of this target (read ${when('photometry_time')} UTC).')
                    : (points.isEmpty
                            ? 'BHTOM has no observation of it since its first detection (read ${when('photometry_time')} UTC). '
                            : '${points.length} point${points.length == 1 ? '' : 's'} from BHTOM since its first detection, read ${when('photometry_time')} UTC. '
                                'They are not in the photometry of the transient until accepted on the server. ') +
                        (archival > 0
                            ? '$archival earlier point${archival == 1 ? '' : 's'} from the survey archives at this position (not a follow-up) '
                                '${archival == 1 ? 'is' : 'are'} not shown.'
                            : ''),
                style: small?.copyWith(color: pal.ink2))),
      if (rec?['photometry_note'] != null)
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text('Last reading failed: ${rec!['photometry_note']}', style: small?.copyWith(color: Palette.serious))),
      for (final p in points.reversed)
        ListTile(
            dense: true,
            title: Text('${p['band']}  ${fmtNum(p['mag'] as num?, sig: 4)}${p['mag_err'] != null ? ' ± ${fmtNum(p['mag_err'] as num?, sig: 2)}' : ''}'),
            subtitle: Text('${fmtTime(DateTime.tryParse(p['time'] as String? ?? ''), seconds: false)} UTC  ·  ${p['facility']} (${p['filter']})'
                '${p['accepted'] == true ? '  ·  accepted' : ''}')),
    ]);
  }
}

/// The advice of the server on sending, above the button: the verdict, then each
/// condition with what it rests on. Advice only: the button works whatever it says.
class _Advice extends StatelessWidget {
  const _Advice(this.advice);
  final Map<String, dynamic> advice;

  @override
  Widget build(BuildContext context) {
    final pal = Palette.of(context);
    final small = Theme.of(context).textTheme.bodySmall;
    final send = advice['send'] == true;
    final checks = ((advice['checks'] as List?) ?? const []).cast<Map<String, dynamic>>();
    return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(send ? Icons.check_circle_outline : Icons.do_not_disturb_alt, size: 18, color: send ? StatusStyle.of('done', context).color : Palette.serious),
            const SizedBox(width: 6),
            Expanded(child: Text('${advice['summary'] ?? (send ? 'Worth sending.' : 'Not advised.')}', style: const TextStyle(fontWeight: FontWeight.w600))),
          ]),
          const SizedBox(height: 4),
          for (final c in checks)
            Padding(
                padding: const EdgeInsets.only(left: 2, top: 2),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(c['ok'] == true ? Icons.check : Icons.close, size: 15, color: c['ok'] == true ? pal.ink2 : Palette.serious),
                  const SizedBox(width: 6),
                  Expanded(child: Text('${c['label']}: ${c['detail']}', style: small)),
                ])),
          const SizedBox(height: 4),
          Text(
              'If sent: importance ${fmtNum(advice['importance'] as num?)} of 10, cadence ${fmtNum(advice['cadence'] as num?)}. '
              'This is advice from the rules of the server; you decide.',
              style: small?.copyWith(color: pal.ink2)),
        ]));
  }
}

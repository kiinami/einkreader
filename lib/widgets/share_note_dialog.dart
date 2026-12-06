import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/app_database.dart';
import '../models.dart';
import '../services/outbox_service.dart';
import '../services/share_actions.dart';
import '../services/sync_service.dart';
import '../services/twitter_service.dart';
import 'notice.dart';
import 'reconnect_twitter.dart';

/// Note-taking and sharing merged into one overlay: the quote, a roomy note
/// field, the share channels, and the immediate hand-offs — the only
/// difference between "Add note" and "Share…" is what's checked by default
/// (a note stays private unless a channel is picked). An overlay rather
/// than a full screen on purpose: the article stays visible behind it.
///
/// With several highlights ([ShareNoteDialog.openAll]) the same overlay
/// shares them combined: one tweet / email with every quote. The optional
/// note is then about the highlights together: it leads the tweet / email.
///
/// When sharing, the channels start as they were last time (remembered).
///
/// The note is kept as a draft while it's typed ([NoteDrafts]): closing the
/// overlay by mistake loses nothing — reopening "Add note" or "Share…" on
/// the same highlight(s) brings the text back. Save / Share clears it.
class ShareNoteDialog extends StatefulWidget {
  final Article article;

  /// The highlights being shared, in reading order. A single entry is the
  /// classic note/share flow; several entries share them combined.
  final List<Highlight> highlights;

  /// True when entered via "Share…": the Twitter channel starts checked when
  /// connected. Via "Add note" nothing is checked — saving keeps the note
  /// private.
  final bool shareByDefault;

  const ShareNoteDialog({
    super.key,
    required this.article,
    required this.highlights,
    required this.shareByDefault,
  }) : assert(highlights.length > 0);

  static Future<void> open(
    BuildContext context, {
    required Article article,
    required Highlight highlight,
    required bool shareByDefault,
  }) => showDialog(
    context: context,
    builder:
        (_) => ShareNoteDialog(
          article: article,
          highlights: [highlight],
          shareByDefault: shareByDefault,
        ),
  );

  /// Shares all of an article's [highlights] combined (always share mode).
  static Future<void> openAll(
    BuildContext context, {
    required Article article,
    required List<Highlight> highlights,
  }) => showDialog(
    context: context,
    builder:
        (_) => ShareNoteDialog(
          article: article,
          highlights: highlights,
          shareByDefault: true,
        ),
  );

  @override
  State<ShareNoteDialog> createState() => _ShareNoteDialogState();
}

class _ShareNoteDialogState extends State<ShareNoteDialog> {
  final _db = AppDatabase.instance;
  late final TextEditingController _comment = TextEditingController(
    text: _single?.comment ?? '',
  );

  bool _loaded = false;
  bool _twitterConnected = false;

  bool _toTwitter = false;
  bool _sharing = false;

  /// True when the note field was prefilled from an unsaved draft.
  bool _draftRestored = false;

  String get _draftKey => NoteDrafts.keyFor(widget.article, widget.highlights);

  /// What the field holds when there's no draft: the saved note.
  String get _savedText => _single?.comment ?? '';

  /// The one highlight of the classic flow; null when sharing several.
  Highlight? get _single =>
      widget.highlights.length == 1 ? widget.highlights.first : null;

  @override
  void initState() {
    super.initState();
    _comment.addListener(_keepDraft);
    _load();
  }

  String? _lastDraft;

  /// Writes the draft on every edit; an unchanged note is no draft.
  void _keepDraft() {
    if (!_loaded || _sharing) return;
    final text = _comment.text;
    if (text == _lastDraft) return;
    _lastDraft = text;
    unawaited(
      text.trim() == _savedText.trim()
          ? NoteDrafts.clear(_draftKey)
          : NoteDrafts.save(_draftKey, text),
    );
  }

  void _discardDraft() {
    _comment.text = _savedText;
    unawaited(NoteDrafts.clear(_draftKey));
    setState(() => _draftRestored = false);
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  static const _kLastTwitter = 'share_last_twitter';

  Future<void> _load() async {
    final twitterConnected = await ShareActions.twitterConnected();
    final prefs = await SharedPreferences.getInstance();
    final draft = await NoteDrafts.load(_draftKey);
    if (!mounted) return;
    if (!_loaded && draft != null && draft.trim() != _savedText.trim()) {
      _lastDraft = draft;
      _comment.text = draft;
      _comment.selection = TextSelection.collapsed(offset: draft.length);
      _draftRestored = true;
    }
    setState(() {
      _twitterConnected = twitterConnected;
      // Sharing starts from last time's channels; a private note starts
      // with none.
      _toTwitter = widget.shareByDefault &&
          twitterConnected &&
          (prefs.getBool(_kLastTwitter) ?? false);
      _loaded = true;
    });
  }

  Future<void> _remember({required bool twitter}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kLastTwitter, twitter);
  }

  /// The note about several highlights together (null when empty, or when
  /// sharing a single highlight: that note is the highlight's comment).
  String? get _groupNote {
    if (_single != null) return null;
    final note = _comment.text.trim();
    return note.isEmpty ? null : note;
  }

  bool get _anyChannel => _toTwitter && _twitterConnected;

  /// The single highlight with the dialog's note attached (multi-share
  /// leaves comments untouched — notes belong to one highlight).
  Future<List<Highlight>> _withComment() async {
    final single = _single;
    if (single == null) return widget.highlights;
    final comment = _comment.text.trim();
    if (comment != (single.comment ?? '')) {
      await _db.updateHighlightComment(
        single.id!,
        comment.isEmpty ? null : comment,
      );
    }
    return [
      Highlight(
        id: single.id,
        articleId: single.articleId,
        text: single.text,
        comment: comment.isEmpty ? null : comment,
        createdAt: single.createdAt,
      ),
    ];
  }

  /// Copy link is immediate: the article URL is copied, so it always
  /// resolves.
  Future<void> _copyLink() async {
    final url = widget.article.shareUrl;
    if (url == null) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    showNotice(context, 'Article link copied');
  }

  /// Opens the mail app pre-filled — an immediate hand-off, not a channel.
  Future<void> _composeEmail() async {
    final highlights = await _withComment();
    if (!mounted) return;
    await ShareActions.byEmail(
      context,
      subject: ShareActions.highlightsSubject(
        widget.article,
        highlights.length,
      ),
      body: ShareActions.highlightsBody(widget.article, highlights,
          note: _groupNote),
    );
  }

  /// Save (private note only) or Share (checked channels). Sharing is
  /// instant for the user: the note is persisted, the dialog closes right
  /// away, and the actual publishing runs in the background — offline or
  /// slow networks never block, anything unsendable waits in the outbox.
  Future<void> _save() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    final highlights = await _withComment();
    // Saved for real (the share itself queues in the outbox if offline).
    await NoteDrafts.clear(_draftKey);
    final toTwitter = _toTwitter && _twitterConnected;
    final note = _groupNote;
    // Sharing remembers the channel even when Tweet is unchecked, so the
    // next share starts from that choice. A private note leaves it alone,
    // and a disconnected user keeps their previous choice.
    if (_twitterConnected && (widget.shareByDefault || _anyChannel)) {
      await _remember(twitter: toTwitter);
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    // The root navigator outlives this dialog: needed if the share ends
    // up offering to reconnect Twitter.
    final navigator = Navigator.of(context, rootNavigator: true);
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    if (!toTwitter) {
      messenger.showNotice('Note saved');
      return;
    }
    messenger.showNotice('Sharing…');
    unawaited(
      _shareInBackground(
        highlights: highlights,
        note: note,
        toTwitter: toTwitter,
        messenger: messenger,
        navigator: navigator,
      ),
    );
  }

  /// The slow part of sharing, detached from the (already closed) dialog.
  /// Touches no widget state — only services, the db and the app-level
  /// messenger it was handed.
  Future<void> _shareInBackground({
    required List<Highlight> highlights,
    required String? note,
    required bool toTwitter,
    required ScaffoldMessengerState messenger,
    required NavigatorState navigator,
  }) async {
    final article = widget.article;
    var reconnect = false;
    final done = <String>[];
    final failed = <String>[];

    if (toTwitter) {
      final quoted = ShareActions.quotedTweetOf(article);
      final text = ShareActions.highlightsBody(
        article,
        highlights,
        withAttribution: quoted == null,
        note: note,
      );
      try {
        await SyncService.instance.twitter.postTweet(text, quoted: quoted);
        done.add('twitter');
      } catch (e) {
        if (e is TwitterPostRefused && e.permanent) {
          // Resending would be refused the same way: report, queue nothing.
          failed.add(e.message);
        } else {
          reconnect = needsTwitterReconnect(e);
          await OutboxService.instance.enqueueTweet(
            text,
            quoted: quoted,
            error: '$e',
          );
          done.add(
            reconnect
                ? 'twitter (queued — reconnect Twitter to send)'
                : 'twitter (queued)',
          );
        }
      }
    }

    // Report the outcome via the app-level messenger — the dialog is long
    // gone. "queued" entries go out with the outbox on the next sync.
    final message =
        failed.isEmpty
            ? 'Shared: ${done.join(', ')}'
            : done.isEmpty
            ? failed.join('; ')
            : 'Shared: ${done.join(', ')} — failed: ${failed.join('; ')}';
    messenger.showNotice(
      message,
      action:
          reconnect
              ? reconnectTwitterAction(
                messenger: messenger,
                navigator: navigator,
              )
              : null,
    );
  }

  Widget _actionRow({
    required IconData icon,
    required String label,
    required IconData trailing,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 22),
            const SizedBox(width: 10),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
            Icon(trailing, size: 16, color: Colors.grey),
          ],
        ),
      ),
    );
  }

  Widget _checkRow({
    required bool value,
    required ValueChanged<bool> onChanged,
    required String label,
    String? trailing,
    bool enabled = true,
  }) {
    return InkWell(
      onTap: enabled ? () => onChanged(!value) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(
              value && enabled
                  ? Icons.check_box_outlined
                  : Icons.check_box_outline_blank,
              size: 22,
              color: enabled ? Colors.black : Colors.grey,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  color: enabled ? Colors.black : Colors.grey,
                ),
              ),
            ),
            if (trailing != null)
              Text(
                trailing,
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    final single = _single;
    return Dialog(
      shape: const RoundedRectangleBorder(side: BorderSide(width: 1.5)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The quote(s) this note/share is about.
              Container(
                padding: const EdgeInsets.only(left: 12),
                decoration: const BoxDecoration(
                  border: Border(left: BorderSide(width: 3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.highlights.map((h) => h.text).join('\n\n'),
                      maxLines: single == null ? 8 : 5,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, height: 1.4),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      single == null
                          ? '${widget.highlights.length} highlights · '
                              '${widget.article.displayTitle}'
                          : widget.article.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              // Roomy on purpose: notes are written here, not in a slit.
              // For several highlights, the note is about them together.
              TextField(
                controller: _comment,
                autofocus: !widget.shareByDefault,
                minLines: single == null ? 3 : 6,
                maxLines: 14,
                style: const TextStyle(fontSize: 15, height: 1.4),
                decoration: InputDecoration(
                  labelText: 'Your note (optional)',
                  helperText: _draftRestored
                      ? 'Draft restored — not saved yet'
                      : single == null
                      ? 'Shared with these highlights'
                      : 'Stays private unless you share it',
                  border: const OutlineInputBorder(),
                  alignLabelWithHint: true,
                ),
              ),
              if (_draftRestored)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _discardDraft,
                    child: const Text('Discard draft'),
                  ),
                ),
              const SizedBox(height: 14),
              _checkRow(
                value: _toTwitter,
                onChanged: (v) => setState(() => _toTwitter = v),
                label: 'Tweet it',
                enabled: _twitterConnected,
                trailing:
                    _twitterConnected
                        ? (TwitterService.tweetIdFromUrl(widget.article.shareUrl) !=
                                null
                            ? 'quote-tweet'
                            : null)
                        : 'connect Twitter in Settings',
              ),
              const SizedBox(height: 14),
              OutlinedButton(
                // Several highlights: nothing to save privately, so the
                // button needs a channel.
                onPressed:
                    _sharing || (single == null && !_anyChannel) ? null : _save,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  side: const BorderSide(width: 2),
                ),
                child: Text(
                  _sharing
                      ? 'Sharing…'
                      : (_anyChannel || single == null ? 'Share' : 'Save'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              // Not channels — immediate hand-offs, below the button.
              const Divider(height: 28),
              _actionRow(
                icon: Icons.link,
                label: 'Copy article link',
                trailing: Icons.copy,
                onTap: _copyLink,
              ),
              _actionRow(
                icon: Icons.email_outlined,
                label: 'Compose an email…',
                trailing: Icons.open_in_new,
                onTap: _composeEmail,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Unsaved notes, kept while typing so an overlay closed by mistake loses
/// nothing. One draft per highlight (or per combined share of an article's
/// highlights), per reading profile.
class NoteDrafts {
  NoteDrafts._();

  static const _prefix = 'note_draft:';

  static String keyFor(Article article, List<Highlight> highlights) {
    final profile = AppDatabase.instance.activeProfile;
    return highlights.length == 1
        ? '$_prefix$profile:h${highlights.first.id}'
        : '$_prefix$profile:a${article.id}';
  }

  static Future<String?> load(String key) async =>
      (await SharedPreferences.getInstance()).getString(key);

  static Future<void> save(String key, String text) async =>
      (await SharedPreferences.getInstance()).setString(key, text);

  static Future<void> clear(String key) async =>
      (await SharedPreferences.getInstance()).remove(key);
}

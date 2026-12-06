import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../db/app_database.dart';
import '../models.dart';
import 'app_log.dart';
import 'sync_service.dart';
import 'tweet_card.dart';
import 'twitter_service.dart';

/// Queue for every outgoing tweet that couldn't be sent (offline, expired
/// token, API error). Nothing is ever dropped silently: a failed send lands
/// here, the home screen shows an outbox icon while anything is pending, and
/// items are retried on each sync or on demand.
class OutboxService {
  OutboxService._();
  static final OutboxService instance = OutboxService._();

  final _db = AppDatabase.instance;

  /// Test seams; default to the app's real clients.
  @visibleForTesting
  TwitterService? debugTwitter;

  TwitterService get _twitter =>
      debugTwitter ?? SyncService.instance.twitter;

  /// Number of queued items, for the home screen's outbox badge.
  final ValueNotifier<int> pending = ValueNotifier(0);

  Future<List<OutboxItem>> items() => _db.outboxItems();

  Future<void> refreshCount() async {
    try {
      pending.value = (await _db.outboxItems()).length;
    } catch (_) {
      // Database unavailable; keep the previous count.
    }
  }

  /// Queues a tweet whose post just failed. [quoted] keeps what the quoted
  /// post says, so a quote X refuses can go out as a screenshot.
  Future<void> enqueueTweet(String text,
      {String? quoteTweetId,
      QuotedTweet? quoted,
      required String error}) async {
    await _db.insertOutboxItem(OutboxItem(
      text: text,
      quoteTweetId: quoteTweetId ?? quoted?.id,
      payload: quoted == null ? null : jsonEncode(quoted.toJson()),
      createdAt: DateTime.now().millisecondsSinceEpoch,
      attempts: 1,
      lastError: error,
    ));
    await AppLogService.instance
        .info('Twitter: tweet saved to outbox after failure: $error');
    await refreshCount();
  }

  Future<void> delete(int id) async {
    await _db.deleteOutboxItem(id);
    await refreshCount();
  }

  /// Tries to send everything queued, except items refused for good (held:
  /// retrying would fail the same way; they wait to be discarded). Returns
  /// (sent, stillPending), where stillPending counts every row in the outbox
  /// — including kinds this flush can't deliver — to match the home badge.
  Future<(int, int)> flush() async {
    // Only tweets can be delivered now: a stray legacy Nostr/email row must
    // never be posted as if its description were tweet text.
    final queued = (await _db.outboxItems())
        .where((item) => !item.held && item.kind == 'tweet')
        .toList();
    var sent = 0;
    for (final item in queued) {
      try {
        await _twitter.postTweet(item.text,
            quoteTweetId: item.quoteTweetId,
            quoted: QuotedTweet.tryParse(item.payload));
        await _db.deleteOutboxItem(item.id!);
        sent++;
      } catch (e) {
        final hold = e is TwitterPostRefused && e.permanent;
        await _db.recordOutboxAttempt(item.id!, '$e', hold: hold);
        await AppLogService.instance.warn(
            'Outbox: retry failed for ${item.kind} #${item.id}: $e'
            '${hold ? ' (refused for good: no more retries)' : ''}');
      }
    }
    await refreshCount();
    if (queued.isNotEmpty) {
      await AppLogService.instance
          .info('Outbox: flush sent $sent of ${queued.length}');
    }
    return (sent, (await _db.outboxItems()).length);
  }
}

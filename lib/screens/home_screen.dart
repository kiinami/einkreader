import 'dart:async';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/app_database.dart';
import '../models.dart';
import '../services/app_log.dart';
import '../services/archive_store.dart';
import '../services/outbox_service.dart';
import '../services/river.dart';
import '../services/river_session.dart';
import '../services/share_service.dart';
import '../services/sync_service.dart';
import '../widgets/article_feed.dart';
import '../widgets/clipboard_link_prompt.dart';
import '../widgets/highlight_list.dart';
import '../widgets/notice.dart';
import '../widgets/resume_reading.dart';
import '../widgets/reconnect_twitter.dart';
import 'add_source_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'suggested_sources_screen.dart';

enum _HomeTab {
  feed('Feed'),
  toRead('To Read'),
  read('Read'),
  highlights('Highlights'),
  debug('Debug');

  final String label;
  const _HomeTab(this.label);
}

/// Main screen: a date-grouped feed of the latest articles across all
/// sources, with tabs for To Read, Highlights and Favorites.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _db = AppDatabase.instance;
  _HomeTab _tab = _HomeTab.feed;

  /// Selected source on the Feed tab; null means "All" (or a folder, when
  /// [_feedFolderId] is set — the two are mutually exclusive).
  int? _feedSourceId;

  /// Selected folder on the Feed tab: filters to all its sources.
  int? _feedFolderId;

  /// Within a Twitter source (which behaves like a folder of accounts):
  /// the selected author, or null for all.
  String? _feedAuthor;

  /// Sentinel for the collapsed "Others" author chip.
  static const _othersAuthor = '__others__';

  List<Article> _articles = [];
  List<Highlight> _highlights = [];

  /// The river: what the Feed tab shows — `River.filter` of [_articles],
  /// with read/saved/favorite/highlighted and expired articles removed.
  List<Article> _river = [];

  /// New arrivals since the last visit, whose row has come on screen this
  /// visit. Once every one is shown, the waterline gives way to the closure.
  final Set<int> _shownThisSession = {};

  /// The new ids of the currently filtered feed, cached from the last build
  /// so [_onArticleShown] does not have to recompute them from the whole
  /// river (a filter only shows, and closes, its own new articles).
  Set<int> _visibleNewIds = {};

  /// ★ filter on the Read tab (Favorites folded in as a chip).
  bool _readFavoritesOnly = false;

  /// Source filters on the Read and Highlights tabs (null = all sources).
  int? _readSourceId;
  int? _highlightsSourceId;
  List<Source> _sources = [];
  List<Folder> _folders = [];

  /// Where the finger is while a source chip is being dragged (null when
  /// none is): the top chip row scrolls when it nears an edge, so folders
  /// scrolled out of view can still be reached.
  final _chipDragPointer = ValueNotifier<Offset?>(null);

  /// Whether a sync has anything to do: a source to refresh. Without one the
  /// sync icon is hidden.
  bool _hasSomethingToSync = false;
  Map<int, String> _sourceTitles = {};

  /// Sources currently being synced, shown with a spinner in the feed strip.
  /// Several refresh concurrently, so this is a set rather than a single id.
  final Set<int> _syncingSourceIds = {};

  /// Articles whose row came on screen in the feed during this visit. They
  /// are recorded as seen when the reader leaves the app, so a later look at
  /// the Read tab or search can tell new arrivals from ones already surfaced.
  final Set<int> _shownIds = {};
  bool _developerMode = false;
  StreamSubscription<SyncProgress>? _progressSub;
  StreamSubscription<void>? _logSub;
  StreamSubscription<String>? _shareSub;

  /// Anchors the waterline (and the visit): created from [SharedPreferences]
  /// once the first frame is up.
  RiverSession? _session;
  int? _riverAnchorAt;

  /// The ambient closure phrase, picked once per visit by time of day.
  String? _closureMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _progressSub = SyncService.instance.progress.stream.listen((p) {
      if (!mounted) return;
      setState(() {
        if (!p.running) {
          _syncingSourceIds.clear();
        } else if (p.sourceId != null) {
          if (p.done) {
            _syncingSourceIds.remove(p.sourceId);
          } else {
            _syncingSourceIds.add(p.sourceId!);
          }
        }
      });
      // Refresh the feed mid-sync as sources and downloads land, and once more
      // when the sync finishes.
      if (p.reload || !p.running) _load();
    });
    _logSub = AppLogService.instance.changes.stream.listen((_) {
      if (mounted) _loadDeveloperMode();
    });
    // Text shared into the app ("Share → einkreader") queues its link to
    // To Read; a shared browser selection also becomes a highlight.
    _shareSub = ShareLinkService.instance.texts.stream.listen(_onSharedText);
    ShareLinkService.instance.init();
    OutboxService.instance.refreshCount();
    // Refresh everything on launch so content is ready for offline reading.
    if (SyncService.instance.autoSyncOnLaunch) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final purged = await SyncService.instance.discardExpiredArticles();
        if (purged > 0 && mounted) _load();
        _sync(silent: true);
      });
    } else {
      // No auto-sync: still pick up highlights edited into highlights.md by
      // other apps (a no-op when the file hasn't changed).
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final imported =
            await SyncService.instance.importHighlightsFromArchive();
        if (imported > 0 && mounted) _load();
      });
    }
    // The visit's anchor comes from disk, so it needs the same async pass as
    // everything else; reading it in a post-frame callback keeps the first
    // build free of an awaited future.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final prefs = await SharedPreferences.getInstance();
      final session = RiverSession(prefs);
      _session = session;
      final visit = await session.beginVisit(DateTime.now().millisecondsSinceEpoch);
      if (!mounted) return;
      setState(() {
        _riverAnchorAt = visit.anchorAt;
        _closureMessage = _timeOfDayClosure();
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _progressSub?.cancel();
    _logSub?.cancel();
    _shareSub?.cancel();
    _chipDragPointer.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final now = DateTime.now().millisecondsSinceEpoch;
    // Leaving the app (or the screen going to sleep) ends the visit.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _session?.pause(now);
      _recordShown();
    } else if (state == AppLifecycleState.resumed) {
      _resumeVisit(now);
    }
  }

  /// Reopens the river visit after the app comes back: a new anchor after a
  /// long absence, and the closure re-arms once a fresh batch arrives.
  Future<void> _resumeVisit(int now) async {
    final session = _session;
    if (session == null) return;
    final visit = await session.beginVisit(now);
    if (!mounted) return;
    setState(() {
      _riverAnchorAt = visit.anchorAt;
      if (visit.newSession) {
        _shownThisSession.clear();
        // A new session may start at another time of day: re-pick the phrase
        // instead of keeping the one from when the app was launched.
        _closureMessage = _timeOfDayClosure();
      }
    });
    await _load();
  }

  /// The ambient closure line for the current time of day.
  String _timeOfDayClosure() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'A quiet morning.';
    if (hour < 18) return 'The current is still.';
    return 'A peaceful evening.';
  }

  /// Records the articles shown on screen this visit as seen.
  Future<void> _recordShown() async {
    if (_shownIds.isEmpty) return;
    final ids = _shownIds.toList();
    _shownIds.clear();
    await _db.markArticlesSeen(ids);
    await _load();
  }

  Future<void> _onSharedText(String text) async {
    final link = ShareLinkService.parse(text);
    if (link == null) {
      // The share sheet lists us for any text; without a URL there is
      // nothing to queue — say so instead of silently dropping it.
      if (!mounted) return;
      showNotice(context, 'No link in the shared text — nothing to save');
      return;
    }
    final saved = await _db.saveLinkForLater(url: link.url, title: link.title);
    // A shared selection becomes a highlight: painted inline once the
    // article's content is downloaded, and listed under Highlights.
    if (link.quote != null) {
      await _db.insertHighlightIfNew(
        Highlight(
          articleId: saved.id!,
          text: link.quote!,
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      try {
        await ArchiveStore.instance.writeHighlights(await _db.getHighlights());
      } catch (_) {
        // Archive not available (e.g. storage not mounted); the highlight is
        // still in the database and exported on the next rewrite.
      }
    }
    await _startDownload(saved);
  }

  /// Post-save handling shared by the share sheet and the clipboard prompt:
  /// kick off the download right away when online (otherwise the next sync
  /// picks it up), refresh the feed, and confirm.
  Future<void> _startDownload(Article saved) async {
    final online = await SyncService.instance.isOnline();
    if (online && saved.fetched == 0) {
      unawaited(SyncService.instance.downloadArticle(saved.id!));
    }
    await _load();
    if (!mounted) return;
    showNotice(
      context,
      online
          ? 'Saved to To Read — downloading'
          : 'Saved to To Read — will download when back online',
    );
  }

  bool _loading = false;
  bool _loadAgain = false;

  /// Reloads all home data. Frequent mid-sync reloads are coalesced: a request
  /// arriving while a load is in flight schedules exactly one more load after
  /// it, so the final state is always up to date without overlapping queries.
  /// False until the first load completes — the data is all local, so
  /// this flips within a frame or two; until then the feed renders blank
  /// rather than flashing the "add a source" call-to-action.
  bool _everLoaded = false;

  Future<void> _load() async {
    if (_loading) {
      _loadAgain = true;
      return;
    }
    _loading = true;
    try {
      final articles = await _db.getArticles(withContent: false, limit: null);
      final highlights = await _db.getHighlights();
      final sources = await _db.getSources();
      final folders = await _db.getFolders();
      final developerMode =
          await AppLogService.instance.isDeveloperModeEnabled();
      await AppLogService.instance.debug(
        'Loaded home data: ${articles.length} articles, '
        '${highlights.length} highlights, ${sources.length} sources',
      );
      if (!mounted) return;
      setState(() {
        _articles = articles;
        _highlights = highlights;
        _sources = sources;
        _folders = folders;
        _hasSomethingToSync =
            sources.any((s) => s.type != SourceType.savedLinks);
        _sourceTitles = {for (final s in sources) s.id!: s.title};
        _developerMode = developerMode;
        _everLoaded = true;
        _river = River.filter(
          articles,
          {for (final s in sources) s.id!: s},
          nowMs: DateTime.now().millisecondsSinceEpoch,
          highlightedIds: {for (final h in highlights) h.articleId},
        );
        if (!_developerMode && _tab == _HomeTab.debug) {
          _tab = _HomeTab.feed;
        }
      });
    } finally {
      _loading = false;
      if (_loadAgain) {
        _loadAgain = false;
        _load();
      }
    }
  }

  Future<void> _loadDeveloperMode() async {
    final developerMode = await AppLogService.instance.isDeveloperModeEnabled();
    if (!mounted) return;
    setState(() {
      _developerMode = developerMode;
      if (!_developerMode && _tab == _HomeTab.debug) {
        _tab = _HomeTab.feed;
      }
    });
  }

  Future<void> _sync({bool silent = false}) async {
    if (SyncService.instance.isSyncing) return;
    final summary = await SyncService.instance.syncAll();
    await _load();
    if (!silent && mounted) {
      showNotice(context, summary);
    }
  }

  @override
  Widget build(BuildContext context) {
    final syncing = SyncService.instance.isSyncing;
    final tabs =
        _developerMode
            ? _HomeTab.values
            : _HomeTab.values.where((tab) => tab != _HomeTab.debug);
    return Scaffold(
      appBar: AppBar(
        title: const Text('eInk Reader'),
        actions: [
          // Universal search across sources, authors, titles, content and
          // highlights — first in the row so it is always at hand.
          IconButton(
            tooltip: 'Search',
            icon: const Icon(Icons.search),
            onPressed: () async {
              await Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const SearchScreen()));
              _load();
            },
          ),
          // Visible only while something couldn't be sent (e.g. a tweet
          // posted offline): a clear signal that work is waiting, with retry.
          ValueListenableBuilder<int>(
            valueListenable: OutboxService.instance.pending,
            builder:
                (context, pending, _) =>
                    pending == 0
                        ? const SizedBox.shrink()
                        : IconButton(
                          tooltip: 'Outbox ($pending waiting)',
                          icon: Badge(
                            label: Text('$pending'),
                            backgroundColor: Colors.black,
                            child: const Icon(Icons.outbox_outlined),
                          ),
                          onPressed: _showOutbox,
                        ),
          ),
          // Hidden when there is nothing to sync (no source yet).
          if (_hasSomethingToSync || syncing)
            IconButton(
              tooltip: 'Update all sources',
              icon:
                  syncing
                      ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                      : const Icon(Icons.sync),
              onPressed: syncing ? null : _sync,
            ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () async {
              await Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
              _load();
            },
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TabBar(
            active: _tab,
            tabs: tabs.toList(),
            onSelected: (tab) => setState(() => _tab = tab),
          ),
          Expanded(child: _body()),
        ],
      ),
      // Slim, dismissible offer to save a URL sitting in the clipboard.
      bottomNavigationBar: ClipboardLinkPrompt(onSaved: _startDownload),
    );
  }

  Widget _body() {
    switch (_tab) {
      case _HomeTab.feed:
        return _buildFeed();
      case _HomeTab.toRead:
        // Once read, a saved article is done: it moves to the Read tab (and
        // comes back here if marked unread).
        return ArticleFeed(
          articles:
              _articles.where((a) => a.readLater == 1 && a.read == 0).toList(),
          sourceTitles: _sourceTitles,
          emptyMessage:
              'Nothing saved to read later.\n\nTap the bookmark '
              'icon on any article in the feed.',
          onChanged: _load,
        );
      case _HomeTab.read:
        // Most recently read first. Articles read before reading times
        // were recorded fall back to their publication date.
        int readTime(Article a) => a.readAt ?? a.publishedAt ?? a.createdAt;
        // ★ Favorites folds unread favorites in: a starred-but-unread article
        // has no other home. That mixed list sorts by when each was read,
        // falling back to when it arrived.
        int favoriteTime(Article a) => a.readAt ?? a.listedAt;
        final readAll = _readFavoritesOnly
            ? (_articles.where((a) => a.favorite == 1).toList()
                  ..sort((a, b) => favoriteTime(b).compareTo(favoriteTime(a))))
            : (_articles.where((a) => a.read == 1).toList()
                  ..sort((a, b) => readTime(b).compareTo(readTime(a))));
        final readCounts = <int, int>{};
        for (final a in readAll) {
          readCounts[a.sourceId] = (readCounts[a.sourceId] ?? 0) + 1;
        }
        final readSourceId =
            readCounts.containsKey(_readSourceId) ? _readSourceId : null;
        final read =
            readSourceId == null
                ? readAll
                : readAll.where((a) => a.sourceId == readSourceId).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(width: 1)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  _ReadFilterChip(
                    label: 'All',
                    selected: !_readFavoritesOnly,
                    onTap: () => setState(() => _readFavoritesOnly = false),
                  ),
                  const SizedBox(width: 8),
                  _ReadFilterChip(
                    label: '★ Favorites',
                    selected: _readFavoritesOnly,
                    onTap: () => setState(() => _readFavoritesOnly = true),
                  ),
                ],
              ),
            ),
            ..._sourceFacetRow(
              counts: readCounts,
              selectedId: readSourceId,
              onSelected: (id) => setState(() => _readSourceId = id),
            ),
            Expanded(
              child: ArticleFeed(
                articles: read,
                dateOf: _readFavoritesOnly ? favoriteTime : readTime,
                // Everything here is read: no need to say so on each row.
                showReadMark: false,
                sourceTitles: _sourceTitles,
                emptyMessage:
                    _readFavoritesOnly
                        ? 'No favorites yet.\n\nUse the favorite button at '
                            'the end of an article.'
                        : 'Nothing finished yet.\n\nArticles land here when '
                            'you reach the bottom — or swipe one right in the '
                            'feed to mark it read.',
                rowAction:
                    _readFavoritesOnly
                        ? FeedRowAction.unfavorite
                        : FeedRowAction.readLater,
                onChanged: _load,
              ),
            ),
          ],
        );
      case _HomeTab.highlights:
        // Highlights belong to articles; group them per source so they can
        // be filtered the same way as search results.
        final articleSource = {for (final a in _articles) a.id!: a.sourceId};
        final highlightCounts = <int, int>{};
        for (final h in _highlights) {
          final sourceId = articleSource[h.articleId];
          if (sourceId == null) continue;
          highlightCounts[sourceId] = (highlightCounts[sourceId] ?? 0) + 1;
        }
        final highlightsSourceId =
            highlightCounts.containsKey(_highlightsSourceId)
                ? _highlightsSourceId
                : null;
        final highlights =
            highlightsSourceId == null
                ? _highlights
                : _highlights
                    .where(
                      (h) => articleSource[h.articleId] == highlightsSourceId,
                    )
                    .toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ..._sourceFacetRow(
              counts: highlightCounts,
              selectedId: highlightsSourceId,
              onSelected: (id) => setState(() => _highlightsSourceId = id),
            ),
            Expanded(
              child: HighlightList(highlights: highlights, onChanged: _load),
            ),
          ],
        );
      case _HomeTab.debug:
        return const _DebugLogView();
    }
  }

  /// Lists what's waiting in the outbox with per-item delete and retry-all.
  Future<void> _showOutbox() async {
    final items = await OutboxService.instance.items();
    if (!mounted) return;
    // A tweet refused for auth reasons says "reconnect Twitter": offer the
    // button right here rather than sending the reader to find it.
    final offerReconnect =
        items.any((item) => needsTwitterReconnect(item.lastError));
    final choice = await showDialog<String>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            shape: const RoundedRectangleBorder(side: BorderSide(width: 1.5)),
            title: Text('Outbox — ${items.length} waiting'),
            content: SizedBox(
              width: 480,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final item in items)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.alternate_email),
                      title: Text(
                        item.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle:
                          item.lastError == null
                              ? null
                              : Text(
                                // Held items were refused for good: retrying
                                // can't help, discarding is the only way out.
                                '${item.held ? 'Not retried' : '${item.attempts} attempt'
                                        '${item.attempts == 1 ? '' : 's'}'} · '
                                '${item.lastError!.replaceFirst(RegExp(r'^Exception:\s*'), '')}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                      trailing: IconButton(
                        tooltip: 'Discard',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          await OutboxService.instance.delete(item.id!);
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext);
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Close'),
              ),
              if (offerReconnect)
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, 'reconnect'),
                  child: const Text('Reconnect Twitter'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, 'retry'),
                child: const Text('Retry now'),
              ),
            ],
          ),
    );
    if (!mounted) return;
    if (choice == 'reconnect') {
      // Reconnecting sends the outbox itself once connected.
      await reconnectTwitter(
        messenger: ScaffoldMessenger.of(context),
        navigator: Navigator.of(context),
      );
      return;
    }
    if (choice != 'retry') return;
    final (sent, remaining) = await OutboxService.instance.flush();
    if (!mounted) return;
    showNotice(
      context,
      remaining == 0
          ? 'Outbox sent ($sent item${sent == 1 ? '' : 's'})'
          : 'Sent $sent — $remaining still waiting',
    );
  }

  /// Per-source breakdown chips for the Read and Highlights tabs (mirrors
  /// the search facets): "All" first, then every source with items —
  /// alphabetical, counts shown, zero-count sources absent. Returns an empty
  /// list (no row at all) when everything comes from a single source.
  List<Widget> _sourceFacetRow({
    required Map<int, int> counts,
    required int? selectedId,
    required ValueChanged<int?> onSelected,
  }) {
    if (counts.length < 2) return const [];
    final entries = [
      for (final e in counts.entries)
        (id: e.key, title: _sourceTitles[e.key] ?? 'Unknown', count: e.value),
    ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final total = counts.values.fold(0, (sum, value) => sum + value);
    return [
      Container(
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(width: 1)),
        ),
        height: 52,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          children: [
            _SourceChip(
              label: 'All',
              count: total,
              selected: selectedId == null,
              syncing: false,
              onTap: () => onSelected(null),
            ),
            for (final entry in entries) ...[
              const SizedBox(width: 8),
              _SourceChip(
                label: entry.title,
                count: entry.count,
                selected: selectedId == entry.id,
                syncing: false,
                onTap: () => onSelected(entry.id),
              ),
            ],
          ],
        ),
      ),
    ];
  }

  /// A source chip dropped on a folder chip (or on "All", [folderId] null:
  /// back to the top level).
  Future<void> _moveSource(int sourceId, int? folderId) async {
    await _db.setSourceFolder(sourceId, folderId);
    await _load();
  }

  /// A source chip held and let go without dragging it anywhere: an
  /// options menu anchored under the chip (Rename, then every folder it can
  /// move to), so filing or renaming a source doesn't need Settings.
  Future<void> _showSourceChipMenu(int sourceId, Rect chip) async {
    final source = _sources.where((s) => s.id == sourceId).firstOrNull;
    if (source == null) return;
    final folders = [..._folders]
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      shape: const RoundedRectangleBorder(side: BorderSide(width: 1.5)),
      position: RelativeRect.fromRect(
        Rect.fromLTWH(chip.left, chip.bottom, chip.width, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        const PopupMenuItem(value: 'rename', child: Text('Rename')),
        // Plain text items: fixed-width Rows overflow while the menu's
        // open/close animation is mid-width.
        for (final folder in folders)
          if (folder.id != source.folderId)
            PopupMenuItem(
              value: '${folder.id}',
              child: Text(
                'Move to "${folder.title}"',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        if (source.folderId != null)
          const PopupMenuItem(value: 'top', child: Text('Move to top level')),
      ],
    );
    if (choice == null || !mounted) return;
    if (choice == 'rename') return _renameSource(sourceId);
    await _moveSource(sourceId, choice == 'top' ? null : int.parse(choice));
  }

  /// Double-tap on a source chip (or Rename in its menu): edit its name in
  /// place. Feeds keep a custom name: refreshing only fills a missing title.
  Future<void> _renameSource(int sourceId) async {
    final source = _sources.where((s) => s.id == sourceId).firstOrNull;
    if (source == null) return;
    final controller = TextEditingController(text: source.title);
    final title = await showDialog<String>(
      context: context,
      builder:
          (context) => AlertDialog(
            shape: const RoundedRectangleBorder(side: BorderSide(width: 1.5)),
            title: const Text('Rename source'),
            content: TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(hintText: 'Source name'),
              onSubmitted: (value) => Navigator.pop(context, value.trim()),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, controller.text.trim()),
                child: const Text('Save'),
              ),
            ],
          ),
    );
    // Not disposed here: the dialog's closing animation still uses it.
    if (title == null || title.isEmpty || title == source.title || !mounted) {
      return;
    }
    await _db.updateSourceTitle(sourceId, title);
    await _load();
  }

  /// The Add source screen covers every kind (RSS, Twitter, Nostr).
  Future<void> _openAddSource() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const AddSourceScreen()));
    _load();
  }

  /// The suggested-reads picker, for readers who'd like to see the app
  /// with something in it before adding their own sources.
  Future<void> _addSuggestedSources() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const SuggestedSourcesScreen()));
    await _load();
    // The feeds land over the next seconds; refresh as they do.
    Future.delayed(const Duration(seconds: 8), () {
      if (mounted) _load();
    });
  }

  bool _reconnectingTwitter = false;

  /// Re-runs the Twitter OAuth flow right from the feed's error banner (the
  /// client id from the original connection is remembered), then refreshes
  /// the source. Falls back to the Add source screen when no client id is
  /// stored on this install.
  Future<void> _reconnectTwitter(Source source) async {
    if (_reconnectingTwitter) return;
    setState(() => _reconnectingTwitter = true);
    try {
      final connected = await reconnectTwitter(
        messenger: ScaffoldMessenger.of(context),
        navigator: Navigator.of(context),
      );
      if (!connected) return;
      SyncService.instance.sourceErrors.remove(source.id);
      if (mounted) setState(() {});
      await SyncService.instance.syncSources([source]);
      await _load();
    } finally {
      if (mounted) setState(() => _reconnectingTwitter = false);
    }
  }

  /// Feed tab: a swipable filter strip above the article list — "All" first,
  /// then folders, then top-level sources, each group alphabetical. A stable
  /// order preserves the reader's spatial memory of where each chip lives.
  /// Tapping a source filters the feed to it; tapping a folder opens a menu
  /// with the whole folder and its sources. With no sources configured yet, a
  /// centered call-to-action replaces the feed.
  Widget _buildFeed() {
    if (!_everLoaded) return const SizedBox.shrink();
    if (_sourceTitles.isEmpty) {
      return _EmptySourcesView(
        onAdd: _openAddSource,
        onSuggested: _addSuggestedSources,
      );
    }
    int compareFilters(_SourceFilter a, _SourceFilter b) =>
        a.title.toLowerCase().compareTo(b.title.toLowerCase());

    _SourceFilter filterFor(int id) => _SourceFilter(
      id: id,
      title: _sourceTitles[id] ?? 'Unknown',
    );

    final folderOf = {for (final s in _sources) s.id!: s.folderId};

    // Structural chips: every configured top-level source keeps its chip
    // whether or not its river currently has anything in it.
    final topSources =
        _sources
            .where((s) => folderOf[s.id] == null)
            .map((s) => filterFor(s.id!))
            .toList()
          ..sort(compareFilters);

    // A non-empty folder (one with any member source) keeps its chip too.
    final folders = <_FolderFilter>[];
    for (final folder in _folders) {
      final members =
          _sources
              .where((s) => folderOf[s.id] == folder.id)
              .map((s) => filterFor(s.id!))
              .toList()
            ..sort(compareFilters);
      if (members.isEmpty) continue;
      folders.add(
        _FolderFilter(id: folder.id!, title: folder.title, members: members),
      );
    }
    folders.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );

    // The selection survives while the source (or folder) still exists — an
    // emptied river does not fall back to "All".
    final selectedId =
        _sources.any((s) => s.id == _feedSourceId) ? _feedSourceId : null;
    final selectedFolderId =
        folders.any((f) => f.id == _feedFolderId) ? _feedFolderId : null;
    var river =
        selectedFolderId != null
            ? _river
                  .where((a) => folderOf[a.sourceId] == selectedFolderId)
                  .toList()
            : selectedId == null
            ? _river
            : _river.where((a) => a.sourceId == selectedId).toList();

    // A Twitter source is a folder of accounts: selecting it reveals a
    // second chip row with every bookmarked author, alphabetical. The
    // authors come from the river, not from every article ever seen.
    List<_AuthorFilter>? authorRow;
    final selectedSource =
        selectedId == null
            ? null
            : _sources.where((s) => s.id == selectedId).firstOrNull;
    if (selectedSource?.type == SourceType.twitterBookmarks) {
      final byAuthor = <String, int>{};
      for (final article in river) {
        final author = article.author;
        if (author == null || author.isEmpty) continue;
        byAuthor[author] = (byAuthor[author] ?? 0) + 1;
      }
      // With many one-off accounts the strip gets noisy: past 10 authors,
      // only those with 2+ bookmarks keep a chip; the rest collapse into
      // a trailing "Others".
      var entries = byAuthor.entries.toList();
      var othersSet = <String>{};
      if (entries.length > 10) {
        othersSet = {
          for (final e in entries.where((e) => e.value < 2)) e.key,
        };
        entries = entries.where((e) => e.value >= 2).toList();
      }
      // Twitter accounts are alphabetical.
      entries.sort(
        (a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()),
      );
      authorRow = [
        for (final entry in entries)
          _AuthorFilter(name: entry.key, label: entry.key),
      ];
      if (othersSet.isNotEmpty) {
        authorRow.add(
          const _AuthorFilter(name: _othersAuthor, label: 'Others'),
        );
      }
      final selectedAuthor = _feedAuthor;
      if (selectedAuthor == _othersAuthor && othersSet.isNotEmpty) {
        river = river.where((a) => othersSet.contains(a.author)).toList();
      } else if (selectedAuthor != null &&
          authorRow.any((a) => a.name == selectedAuthor)) {
        river = river.where((a) => a.author == selectedAuthor).toList();
      } else if (selectedAuthor != null) {
        // The selected author left the river: forget the filter instead of
        // applying it invisibly (the chip row no longer shows it).
        _feedAuthor = null;
      }
    }

    // The waterline (or, once every new article has been shown this visit,
    // the closure) is driven by the current filter's slice: a filter with no
    // new articles closes at its top even while another filter has arrivals.
    final newIds = River.newIds(river, _riverAnchorAt);
    _visibleNewIds = newIds;
    final showClosure = _riverAnchorAt != null &&
        (newIds.isEmpty || newIds.every(_shownThisSession.contains));

    // Resume reading obeys the chip filters: computed from the filtered
    // river, so selecting a source/folder/author narrows it too.
    final currentReads = ResumeReadingSection.currentReads(river);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SourceFilterBar(
          folders: folders,
          sources: topSources,
          selectedId: selectedId,
          selectedFolderId: selectedFolderId,
          syncingSourceIds: _syncingSourceIds,
          errorSourceIds: SyncService.instance.sourceErrors.keys.toSet(),
          authors: authorRow,
          selectedAuthor: _feedAuthor,
          onAuthorSelected: (author) => setState(() => _feedAuthor = author),
          onSelected:
              (id) => setState(() {
                _feedSourceId = id;
                _feedFolderId = null;
                _feedAuthor = null;
              }),
          onFolderTap:
              (folder) => setState(() {
                _feedFolderId = folder.id;
                _feedSourceId = null;
                _feedAuthor = null;
              }),
          onSourceHeld: _showSourceChipMenu,
          onSourceDoubleTap: _renameSource,
          onSourceMoved: _moveSource,
          dragPointer: _chipDragPointer,
        ),
        // The selected source's last refresh failed: say why above its feed,
        // and — when the error is an auth problem that reconnecting actually
        // fixes (not, say, depleted API credits) — offer to reconnect the
        // Twitter account right here.
        if (selectedSource != null &&
            SyncService.instance.sourceErrors.containsKey(selectedSource.id))
          _SourceErrorBanner(
            message: SyncService.instance.sourceErrors[selectedSource.id]!,
            busy: _reconnectingTwitter,
            onReconnect:
                selectedSource.type == SourceType.twitterBookmarks &&
                        needsTwitterReconnect(
                          SyncService.instance.sourceErrors[selectedSource.id],
                        )
                    ? () => _reconnectTwitter(selectedSource)
                    : null,
          ),
        if (currentReads.isNotEmpty)
          ResumeReadingSection(
            articles: currentReads,
            sourceTitles: _sourceTitles,
            onChanged: _load,
          ),
        Expanded(
          child: ArticleFeed(
            articles: river,
            sourceTitles: _sourceTitles,
            emptyMessage: 'No articles yet.\n\nPull to sync, or manage sources '
                'in Settings.',
            waterlineAnchorAt: _riverAnchorAt,
            closureMessage: showClosure ? _closureMessage : null,
            onChanged: _load,
            onShown: _onArticleShown,
          ),
        ),
      ],
    );
  }

  /// Called for every article row that comes on screen in the feed: record
  /// it as seen, remember it as shown this visit, and — once the last new
  /// arrival is on screen — flip to the closure after this frame.
  void _onArticleShown(Article article) {
    final id = article.id!;
    _shownIds.add(id);
    final alreadyShown = _shownThisSession.contains(id);
    _shownThisSession.add(id);
    if (alreadyShown) return;
    final newIds = _visibleNewIds;
    // Only the last *new* row of the current filter flips to the closure: an
    // older row coming on screen after it must not schedule another rebuild.
    if (!newIds.contains(id) || !newIds.every(_shownThisSession.contains)) {
      return;
    }
    // The closure condition just became true: schedule exactly one rebuild
    // once the current build (which triggered this callback) is done.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }
}

/// Centered call-to-action shown on the Feed tab when no sources exist yet.
class _EmptySourcesView extends StatelessWidget {
  final VoidCallback onAdd;
  final VoidCallback onSuggested;

  const _EmptySourcesView({required this.onAdd, required this.onSuggested});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'No sources yet',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            const Text(
              'Add a source to start filling your reader.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15),
            ),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              icon: const Icon(Icons.add),
              label: const Text(
                'Add your first source',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 16,
                ),
                side: const BorderSide(width: 1.5),
              ),
              onPressed: onAdd,
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: onSuggested,
              child: const Text(
                'Or start with suggested reads',
                style: TextStyle(
                  fontSize: 16,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One selectable source in the Feed filter strip.
class _SourceFilter {
  final int id;
  final String title;

  const _SourceFilter({required this.id, required this.title});
}

/// A folder chip in the Feed filter strip: its contextual menu lists its
/// member sources.
class _FolderFilter {
  final int id;
  final String title;
  final List<_SourceFilter> members;

  const _FolderFilter({
    required this.id,
    required this.title,
    required this.members,
  });
}

/// One author inside a Twitter source's second-row strip. [name] is the
/// filter key (a sentinel for "Others"); [label] is what the chip shows.
class _AuthorFilter {
  final String name;
  final String label;
  const _AuthorFilter({required this.name, required this.label});
}

/// Horizontally swipable strip of filter chips shown above the feed: "All"
/// first, then folders, then top-level sources (both supplied ordered).
/// Tapping a folder selects it and reveals a second row below with the
/// folder's sources; a Twitter source likewise reveals a row of the
/// bookmarked accounts.
///
/// Source chips can be picked up with a long press and dropped on a folder
/// chip to move them there, or on "All" to take them out of their folder;
/// a chip that would take the drop is drawn inverted with a thick border.
class _SourceFilterBar extends StatelessWidget {
  final List<_FolderFilter> folders;
  final List<_SourceFilter> sources;
  final int? selectedId;
  final int? selectedFolderId;
  final Set<int> syncingSourceIds;

  /// Sources whose last refresh failed — their chips carry a warning icon.
  final Set<int> errorSourceIds;
  final ValueChanged<int?> onSelected;
  final ValueChanged<_FolderFilter> onFolderTap;

  /// A source chip held and let go where it was (no drag): given the
  /// chip's global rect to anchor an options menu under it.
  final void Function(int sourceId, Rect chip)? onSourceHeld;

  /// Double-tap on a source chip: rename it.
  final ValueChanged<int>? onSourceDoubleTap;

  /// A source chip dropped on a folder chip, or on "All" (folder null).
  /// Null turns dragging off.
  final void Function(int sourceId, int? folderId)? onSourceMoved;

  /// Fed with the finger's global position while a chip is dragged, so the
  /// top row can scroll towards folders out of view.
  final ValueNotifier<Offset?>? dragPointer;

  /// Author strip for a selected Twitter source (null = no second row).
  final List<_AuthorFilter>? authors;
  final String? selectedAuthor;
  final ValueChanged<String?> onAuthorSelected;

  const _SourceFilterBar({
    required this.folders,
    required this.sources,
    required this.selectedId,
    required this.selectedFolderId,
    required this.syncingSourceIds,
    required this.errorSourceIds,
    required this.onSelected,
    required this.onFolderTap,
    this.onSourceHeld,
    this.onSourceDoubleTap,
    this.onSourceMoved,
    this.dragPointer,
    this.authors,
    this.selectedAuthor,
    required this.onAuthorSelected,
  });

  /// The folder whose sources show in the second row: the selected one, or
  /// the one containing the selected source (which has no top-row chip).
  _FolderFilter? get _activeFolder {
    for (final folder in folders) {
      if (selectedFolderId == folder.id ||
          folder.members.any((m) => m.id == selectedId)) {
        return folder;
      }
    }
    return null;
  }

  bool _inAFolder(int sourceId) =>
      folders.any((f) => f.members.any((m) => m.id == sourceId));

  Widget _sourceChip(_SourceFilter source) {
    final chip = _SourceChip(
      label: source.title,
      selected: selectedId == source.id,
      syncing: syncingSourceIds.contains(source.id),
      error: errorSourceIds.contains(source.id),
      onTap: () => onSelected(source.id),
      onDoubleTap:
          onSourceDoubleTap == null
              ? null
              : () => onSourceDoubleTap!(source.id),
    );
    if (onSourceMoved == null) return chip;
    return _DraggableSourceChip(
      sourceId: source.id,
      chip: chip,
      onHeld:
          onSourceHeld == null
              ? null
              : (rect) => onSourceHeld!(source.id, rect),
      dragPointer: dragPointer,
    );
  }

  /// [chip] built with `highlighted` true while a source it would take is
  /// dragged over it; [accepts] says which sources it takes.
  Widget _dropTarget({
    required bool Function(int sourceId) accepts,
    required ValueChanged<int> onDrop,
    required Widget Function(bool highlighted) chip,
  }) {
    if (onSourceMoved == null) return chip(false);
    return DragTarget<int>(
      onWillAcceptWithDetails: (details) => accepts(details.data),
      onAcceptWithDetails: (details) => onDrop(details.data),
      builder: (context, candidates, _) => chip(candidates.isNotEmpty),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeFolder = _activeFolder;
    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(width: 1)),
      ),
      child: Column(
        children: [
          _ChipRow(
            dragPointer: dragPointer,
            chips: [
              _dropTarget(
                accepts: _inAFolder,
                onDrop: (id) => onSourceMoved!(id, null),
                chip:
                    (highlighted) => _SourceChip(
                      label: 'All',
                      selected: selectedId == null && selectedFolderId == null,
                      highlighted: highlighted,
                      syncing: false,
                      onTap: () => onSelected(null),
                    ),
              ),
              for (final folder in folders)
                _dropTarget(
                  accepts: (id) => !folder.members.any((m) => m.id == id),
                  onDrop: (id) => onSourceMoved!(id, folder.id),
                  chip:
                      (highlighted) => _SourceChip(
                        label: folder.title,
                        icon:
                            highlighted
                                ? Icons.folder_open
                                : Icons.folder_outlined,
                        // Selected for the folder itself or a source inside it,
                        // whose chip lives in the second row.
                        selected:
                            selectedFolderId == folder.id ||
                            folder.members.any((m) => m.id == selectedId),
                        highlighted: highlighted,
                        syncing: folder.members.any(
                          (m) => syncingSourceIds.contains(m.id),
                        ),
                        error: folder.members.any(
                          (m) => errorSourceIds.contains(m.id),
                        ),
                        onTap: () => onFolderTap(folder),
                      ),
                ),
              for (final source in sources) _sourceChip(source),
            ],
          ),
          if (activeFolder != null) ...[
            const Divider(height: 1),
            _ChipRow(
              chips: [
                for (final member in activeFolder.members) _sourceChip(member),
              ],
            ),
          ],
          if (authors != null && authors!.isNotEmpty) ...[
            const Divider(height: 1),
            _ChipRow(
              chips: [
                _SourceChip(
                  label: 'All',
                  selected: selectedAuthor == null,
                  syncing: false,
                  onTap: () => onAuthorSelected(null),
                ),
                for (final author in authors!)
                  _SourceChip(
                    label: author.label,
                    selected: selectedAuthor == author.name,
                    syncing: false,
                    onTap: () => onAuthorSelected(author.name),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// One horizontally scrolling row of chips. Given a [dragPointer], it
/// steps sideways while a dragged chip is held near its left or right end,
/// to bring folders scrolled out of view under the finger. It jumps rather
/// than glides: smooth scrolling smears on e-ink.
class _ChipRow extends StatefulWidget {
  final List<Widget> chips;
  final ValueNotifier<Offset?>? dragPointer;

  const _ChipRow({required this.chips, this.dragPointer});

  @override
  State<_ChipRow> createState() => _ChipRowState();
}

class _ChipRowState extends State<_ChipRow> {
  static const _edge = 48.0;
  static const _step = 72.0;

  final _scroll = ScrollController();
  Timer? _autoScroll;
  int _direction = 0;

  @override
  void initState() {
    super.initState();
    widget.dragPointer?.addListener(_onPointer);
  }

  @override
  void didUpdateWidget(_ChipRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dragPointer != widget.dragPointer) {
      oldWidget.dragPointer?.removeListener(_onPointer);
      widget.dragPointer?.addListener(_onPointer);
    }
  }

  @override
  void dispose() {
    widget.dragPointer?.removeListener(_onPointer);
    _autoScroll?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _onPointer() {
    final pointer = widget.dragPointer?.value;
    final box = context.findRenderObject() as RenderBox?;
    var direction = 0;
    if (pointer != null && box != null && box.hasSize) {
      final rect = box.localToGlobal(Offset.zero) & box.size;
      // Only near this row, not anywhere down the screen's sides.
      if ((pointer.dy - rect.center.dy).abs() < rect.height) {
        if (pointer.dx < rect.left + _edge) direction = -1;
        if (pointer.dx > rect.right - _edge) direction = 1;
      }
    }
    if (direction == _direction) return;
    _direction = direction;
    _autoScroll?.cancel();
    _autoScroll = null;
    if (direction == 0) return;
    void step() {
      if (!_scroll.hasClients) return;
      final position = _scroll.position;
      _scroll.jumpTo(
        (position.pixels + _direction * _step).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }

    step();
    _autoScroll = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => step(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chips = widget.chips;
    return SizedBox(
      height: 52,
      child: ListView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        children: [
          for (var i = 0; i < chips.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            chips[i],
          ],
        ],
      ),
    );
  }
}

/// A source chip that lifts off the strip on a long press and follows the
/// finger, leaving a faint outline in its place, until dropped on a folder
/// chip (see [_SourceFilterBar]). Let go without moving it, and [onHeld]
/// opens its options menu instead.
class _DraggableSourceChip extends StatefulWidget {
  final int sourceId;
  final _SourceChip chip;
  final ValueChanged<Rect>? onHeld;
  final ValueNotifier<Offset?>? dragPointer;

  const _DraggableSourceChip({
    required this.sourceId,
    required this.chip,
    this.onHeld,
    this.dragPointer,
  });

  @override
  State<_DraggableSourceChip> createState() => _DraggableSourceChipState();
}

class _DraggableSourceChipState extends State<_DraggableSourceChip> {
  /// How far the finger may travel and still count as "not dragged".
  static const _stillSlop = 24.0;

  /// The lifted chip floats this far below the finger, so the folder
  /// under the finger, and its highlight, stay in sight.
  static const _below = 28.0;

  /// The chip's global rect and the finger's position when it was picked
  /// up (kept in state: the strip may rebuild while the chip is held).
  Rect? _origin;
  Offset? _startPointer;
  Offset _anchor = Offset.zero;

  Offset _anchorBelowFinger(
    Draggable<Object> draggable,
    BuildContext context,
    Offset position,
  ) {
    final box = context.findRenderObject() as RenderBox;
    _origin = box.localToGlobal(Offset.zero) & box.size;
    _startPointer = position;
    // The point of the lifted chip that sits under the finger: its middle,
    // a little above its top edge.
    return _anchor = Offset(box.size.width / 2, -_below);
  }

  @override
  Widget build(BuildContext context) {
    final chip = widget.chip;
    final dragPointer = widget.dragPointer;
    return LongPressDraggable<int>(
      data: widget.sourceId,
      dragAnchorStrategy: _anchorBelowFinger,
      onDragUpdate: (details) => dragPointer?.value = details.globalPosition,
      onDragEnd: (_) => dragPointer?.value = null,
      onDraggableCanceled: (_, offset) {
        final origin = _origin;
        final start = _startPointer;
        final onHeld = widget.onHeld;
        if (origin == null || start == null || onHeld == null || !mounted) {
          return;
        }
        // offset is where the lifted chip ended up; the finger is at its
        // anchor.
        if ((offset + _anchor - start).distance < _stillSlop) onHeld(origin);
      },
      feedback: Material(
        type: MaterialType.transparency,
        child: chip.copyWith(lifted: true),
      ),
      childWhenDragging: Opacity(opacity: 0.25, child: chip),
      child: chip,
    );
  }
}

/// Flat, e-ink friendly pill: solid black when selected, outlined otherwise.
/// The Read and Highlights facet rows still pass a trailing [count]; the
/// Feed's filter strip never does.
class _SourceChip extends StatefulWidget {
  final String label;
  final int count;
  final bool selected;

  /// Optional leading icon (folders show a folder glyph).
  final IconData? icon;

  /// While true, a spinner replaces the unread count to show this source is
  /// being updated.
  final bool syncing;

  /// True when the source's last refresh failed: a warning icon tells the
  /// reader to tap the chip and see (and fix) the error above the feed.
  final bool error;
  final VoidCallback onTap;

  final VoidCallback? onDoubleTap;

  /// A dragged source hovers over this chip and would drop here: drawn
  /// inverted with a thick border, readable at a glance on e-ink.
  final bool highlighted;

  /// The copy following the finger while the chip is dragged.
  final bool lifted;

  const _SourceChip({
    required this.label,
    this.count = 0,
    required this.selected,
    required this.syncing,
    required this.onTap,
    this.error = false,
    this.icon,
    this.onDoubleTap,
    this.highlighted = false,
    this.lifted = false,
  });

  _SourceChip copyWith({bool? lifted}) => _SourceChip(
    label: label,
    count: count,
    selected: selected,
    syncing: syncing,
    onTap: onTap,
    error: error,
    icon: icon,
    onDoubleTap: onDoubleTap,
    highlighted: highlighted,
    lifted: lifted ?? this.lifted,
  );

  @override
  State<_SourceChip> createState() => _SourceChipState();
}

class _SourceChipState extends State<_SourceChip> {
  /// Running while a second tap would count as a double-tap. A plain
  /// onDoubleTap would hold every single tap back ~300 ms to rule one out;
  /// here the first tap selects at once and a quick second one renames.
  Timer? _doubleTapWindow;

  @override
  void dispose() {
    _doubleTapWindow?.cancel();
    super.dispose();
  }

  void _handleTap() {
    final onDoubleTap = widget.onDoubleTap;
    if (onDoubleTap != null && (_doubleTapWindow?.isActive ?? false)) {
      _doubleTapWindow!.cancel();
      onDoubleTap();
      return;
    }
    if (onDoubleTap != null) {
      _doubleTapWindow = Timer(kDoubleTapTimeout, () {});
    }
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final icon = widget.icon;
    final label = widget.label;
    final count = widget.count;
    final highlighted = widget.highlighted;
    final dark = selected || highlighted;
    final foreground = dark ? Colors.white : Colors.black;
    // A drop target under a dragged chip: a black pill inside a ring, so it
    // can't be mistaken for a selected chip. Same outer size either way:
    // nothing shifts under the finger as the hover comes and goes.
    return InkWell(
      onTap: _handleTap,
      child: Container(
        height: 36,
        padding:
            highlighted
                ? const EdgeInsets.all(2)
                : EdgeInsets.symmetric(horizontal: widget.lifted ? 12.5 : 14),
        decoration: BoxDecoration(
          color:
              highlighted
                  ? Colors.white
                  : dark
                  ? Colors.black
                  : Colors.white,
          border: Border.all(
            width:
                widget.lifted
                    ? 3
                    : highlighted
                    ? 2
                    : 1.5,
          ),
          borderRadius: BorderRadius.circular(18),
        ),
        child: _inner(highlighted, foreground, icon, label, count),
      ),
    );
  }

  Widget _inner(
    bool highlighted,
    Color foreground,
    IconData? icon,
    String label,
    int count,
  ) {
    final row = _row(foreground, icon, label, count);
    if (!highlighted) return row;
    return Container(
      // Ring (2) + gap (2) + this = the plain chip's border + padding.
      padding: const EdgeInsets.symmetric(horizontal: 11.5),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(14),
      ),
      child: row,
    );
  }

  Widget _row(Color foreground, IconData? icon, String label, int count) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.error) ...[
          Icon(Icons.warning_amber_rounded, size: 16, color: foreground),
          const SizedBox(width: 6),
        ],
        if (icon != null) ...[
          Icon(icon, size: 16, color: foreground),
          const SizedBox(width: 6),
        ],
        Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: foreground,
          ),
        ),
        if (widget.syncing) ...[
          const SizedBox(width: 8),
          SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(strokeWidth: 2, color: foreground),
          ),
        ] else if (count > 0) ...[
          const SizedBox(width: 6),
          Text(
            '$count',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: foreground,
            ),
          ),
        ],
      ],
    );
  }
}

/// Shown above a source's feed when its last refresh failed: what went
/// wrong, and — for a Twitter source — a button that reconnects the account
/// on the spot instead of sending the reader hunting through Settings.
class _SourceErrorBanner extends StatelessWidget {
  final String message;
  final bool busy;

  /// Null for sources with no in-place fix (the message alone still helps).
  final VoidCallback? onReconnect;

  const _SourceErrorBanner({
    required this.message,
    required this.busy,
    this.onReconnect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(width: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(Icons.warning_amber_rounded, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'This source could not refresh: $message',
                  style: const TextStyle(fontSize: 14, height: 1.35),
                ),
              ),
            ],
          ),
          if (onReconnect != null) ...[
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: busy ? null : onReconnect,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(width: 1.5),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
              ),
              child: Text(
                busy ? 'Reconnecting…' : 'Reconnect Twitter',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Flat, e-ink friendly tab strip: the active tab is solid black.
class _TabBar extends StatelessWidget {
  final _HomeTab active;
  final List<_HomeTab> tabs;
  final ValueChanged<_HomeTab> onSelected;

  const _TabBar({
    required this.active,
    required this.tabs,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(width: 1.5)),
      ),
      child: Row(
        children: [
          for (final tab in tabs)
            Expanded(
              child: InkWell(
                onTap: () => onSelected(tab),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  color: tab == active ? Colors.black : Colors.white,
                  child: Text(
                    tab.label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: tab == active ? Colors.white : Colors.black,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DebugLogView extends StatefulWidget {
  const _DebugLogView();

  @override
  State<_DebugLogView> createState() => _DebugLogViewState();
}

class _DebugLogViewState extends State<_DebugLogView> {
  List<AppLogEntry> _entries = [];
  StreamSubscription<void>? _sub;
  final _searchController = TextEditingController();
  String _query = '';

  /// Warnings and errors only: the entries worth reading when something
  /// failed, without the routine sync chatter around them.
  bool _problemsOnly = false;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = AppLogService.instance.changes.stream.listen((_) => _load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final entries = await AppLogService.instance.entries();
    if (!mounted) return;
    setState(() => _entries = entries.reversed.toList());
  }

  @override
  Widget build(BuildContext context) {
    if (_entries.isEmpty) {
      return const Center(
        child: Text('No logs yet.', style: TextStyle(fontSize: 16)),
      );
    }
    // Case-insensitive substring filter, e.g. "twitter" for the whole story
    // of a post attempt.
    final query = _query.trim().toLowerCase();
    final visible =
        _entries
            .where(
              (e) =>
                  (!_problemsOnly || e.level == 'warn' || e.level == 'error') &&
                  (query.isEmpty || e.message.toLowerCase().contains(query)),
            )
            .toList();
    final filtered = query.isNotEmpty || _problemsOnly;
    return Column(
      children: [
        Container(
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(width: 1)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              _ReadFilterChip(
                label: 'Problems',
                selected: _problemsOnly,
                onTap: () => setState(() => _problemsOnly = !_problemsOnly),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: 'Search logs… (e.g. twitter)',
                    isDense: true,
                    border: const OutlineInputBorder(),
                    suffixIcon:
                        _query.isEmpty
                            ? const Icon(Icons.search)
                            : IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _query = '');
                              },
                            ),
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                !filtered
                    ? '${_entries.length}'
                    : '${visible.length}/${_entries.length}',
                style: const TextStyle(
                  fontSize: 13,
                  fontStyle: FontStyle.italic,
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () async {
                  await AppLogService.instance.clear();
                  await _load();
                },
                child: const Text('Clear'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            itemCount: visible.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final entry = visible[index];
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Text(
                  '${_time(entry.time)} ${entry.level.toUpperCase()}\n'
                  '${entry.message}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontFamily: 'monospace',
                    height: 1.35,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  String _time(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
  }
}

/// Flat pill used by the Read tab's All / ★ Favorites filter.
class _ReadFilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ReadFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? Colors.black : Colors.white,
          border: Border.all(width: 1.5),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : Colors.black,
          ),
        ),
      ),
    );
  }
}

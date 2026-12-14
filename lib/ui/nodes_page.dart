/// Node list: search, filter, per-subscription grouping, and selection.
library;

import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../models/node.dart';
import '../models/node_sort.dart';
import '../models/subscription.dart';
import '../state/app_state.dart';
import 'clock.dart';
import 'import_sheet.dart';
import 'notice_text.dart';
import 'subscription_sheet.dart';
import 'theme.dart';
import 'widgets.dart';

enum _NodeFilter { all, fast, favorites }

String _filterLabel(L10n l10n, _NodeFilter filter) => switch (filter) {
      _NodeFilter.all => l10n.nodesFilterAll,
      _NodeFilter.fast => l10n.nodesFilterFast,
      _NodeFilter.favorites => l10n.nodesFilterFavorites,
    };

/// The manually-added group, as a source id. Its nodes carry no
/// `subscriptionId`, and `null` is already taken to mean every source.
const _manualSource = '';

class NodesPage extends StatefulWidget {
  const NodesPage({
    super.key,
    required this.state,
    this.onClose,
    this.onHoverNode,
  });

  final AppState state;
  final VoidCallback? onClose;
  final ValueChanged<String?>? onHoverNode;

  @override
  State<NodesPage> createState() => _NodesPageState();
}

class _NodesPageState extends State<NodesPage> {
  final _searchController = TextEditingController();
  final _contextCollapsedSources = <String>{};
  var _query = '';
  var _filter = _NodeFilter.all;

  /// Selected source, or null for all of them.
  String? _source;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// A search or source filter temporarily reveals a folded section so a match
  /// cannot look missing. If the user taps that section's header while it is
  /// revealed, remember the explicit close locally; otherwise the forced-open
  /// condition would immediately undo the tap on the next build.
  void _toggleSource(String sourceId) {
    final contextual = _query.trim().isNotEmpty || _source == sourceId;
    if (contextual) {
      // This is a temporary reveal caused by the active search/source filter;
      // do not overwrite the user's persisted fold preference just because the
      // filter is on.
      setState(() {
        if (!_contextCollapsedSources.add(sourceId)) {
          _contextCollapsedSources.remove(sourceId);
        }
      });
    } else {
      widget.state.toggleSourceCollapsed(sourceId);
    }
  }

  void _setQuery(String query) {
    if (_query == query) return;
    setState(() {
      _query = query;
      _contextCollapsedSources.clear();
    });
  }

  void _setSource(String? source) {
    if (_source == source) return;
    setState(() {
      _source = source;
      _contextCollapsedSources.clear();
    });
  }

  List<ProxyNode> _visible(String? source) {
    final query = _query.trim().toLowerCase();
    return widget.state.nodes.where((node) {
      if (source != null && (node.subscriptionId ?? _manualSource) != source) {
        return false;
      }
      if (query.isNotEmpty && !node.name.toLowerCase().contains(query)) {
        return false;
      }
      return switch (_filter) {
        _NodeFilter.all => true,
        // "Fast" means measured and under the amber threshold.
        _NodeFilter.fast => node.latencyMs != null &&
            node.latencyMs! >= 0 &&
            node.latencyMs! < 260,
        _NodeFilter.favorites => node.favorite,
      };
    }).toList();
  }

  @override
  Widget build(BuildContext context) =>
      PageBody(state: widget.state, builder: _build);

  Widget _build(BuildContext context) {
    final l10n = L10n.of(context);
    final palette = context.palette;
    final state = widget.state;

    // Every source that exists, in the order its section renders — from all of
    // the nodes, not the filtered ones, so the row does not reshuffle under the
    // finger while a search narrows the list.
    final sources = <String?>[
      for (final subscription in state.subscriptions) subscription.id,
      if (state.nodes.any((node) => node.subscriptionId == null)) _manualSource,
    ];
    // A source can be removed while it is the selected one.
    final source = sources.contains(_source) ? _source : null;

    final nodes = _visible(source);
    final grouped = <String?, List<ProxyNode>>{};
    for (final node in nodes) {
      grouped.putIfAbsent(node.subscriptionId, () => []).add(node);
    }
    // Within a source, never across them: the sections are the user's own
    // grouping, and a global order would have to dissolve them to mean anything.
    for (final key in grouped.keys.toList()) {
      grouped[key] = sortNodes(grouped[key]!, state.nodeSort);
    }

    // A folded source still shows what a search turned up inside it: a match
    // hidden behind a chevron reads as "no results", not as folded. Picking a
    // source from the row above is the same kind of request, so it unfolds too —
    // in both cases without touching what the user folded.
    // An explicit close wins over the temporary reveal, including sources
    // whose persisted preference was already open before the filter changed.
    bool expanded(String sourceId) =>
        _query.trim().isNotEmpty || source == sourceId
            ? !_contextCollapsedSources.contains(sourceId)
            : !state.isSourceCollapsed(sourceId);

    return PageFrame(
      title: l10n.nodesTitle,
      subtitle: state.nodes.isEmpty
          ? l10n.nodesNothingImported
          : l10n.nodesSubtitle(state.nodes.length, state.subscriptions.length),
      onClose: widget.onClose,
      trailing: Row(
        children: [
          // Left of the probe button, because it reads the figures that one
          // writes. Tinted while latency order is on, so a list the user asked
          // to be reordered says so without scrolling to check.
          IconButton(
            onPressed: state.nodes.isEmpty
                ? null
                : () => state.setNodeSort(
                      state.nodeSort == NodeSort.latency
                          ? NodeSort.source
                          : NodeSort.latency,
                    ),
            tooltip: state.nodeSort == NodeSort.latency
                ? l10n.nodesSortSource
                : l10n.nodesSortLatency,
            // One glyph, two colours: `sort` has no distinct outlined and filled
            // forms to lean on, so the tint carries the state on its own.
            icon: Icon(
              Icons.sort_rounded,
              color: state.nodeSort == NodeSort.latency
                  ? palette.violetSoft
                  : palette.muted,
            ),
          ),
          IconButton(
            onPressed: state.nodes.isEmpty || state.isTestingLatency
                ? null
                : state.testLatency,
            tooltip: l10n.actionTestLatency,
            icon: state.isTestingLatency
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(Icons.speed_outlined, color: palette.muted),
          ),
          IconButton(
            onPressed: () => showImportSheet(context, state),
            tooltip: l10n.actionImport,
            icon: Icon(Icons.add, color: palette.muted),
          ),
        ],
      ),
      // The sources as slivers, so their rows are built as they scroll into
      // view. A subscription routinely carries two or three hundred nodes, and
      // building every row up front made opening this page — and every latency
      // sort, which rebuilds it — the slowest thing in the app.
      slivers: [
        if (state.nodes.isNotEmpty) ...[
          for (final subscription in state.subscriptions)
            if (source == null || source == subscription.id)
              _SubscriptionSection(
                state: state,
                subscription: subscription,
                nodes: grouped[subscription.id] ?? const [],
                collapsed: !expanded(subscription.id),
                onToggle: () => _toggleSource(subscription.id),
                onHoverNode: widget.onHoverNode,
              ),
          if (grouped.containsKey(null) &&
              (source == null || source == _manualSource)) ...[
            // A section label is one small line high, which is too thin a
            // target on a phone, so the fold takes a little padding of its own.
            SliverToBoxAdapter(
              child: InkWell(
                onTap: () => _toggleSource(_manualSource),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Gap.sm),
                  child: SectionLabel(
                    l10n.nodesGroupManual,
                    trailing: _FoldChevron(collapsed: !expanded(_manualSource)),
                  ),
                ),
              ),
            ),
            if (expanded(_manualSource))
              _NodeGroup(
                rows: _nodeRows(
                  state,
                  grouped[null]!,
                  onHoverNode: widget.onHoverNode,
                ).toList(),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 22)),
          ],
          if (nodes.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: Gap.sm),
                child: EmptyState(
                  icon: Icons.search_off_outlined,
                  title: l10n.nodesNoMatches,
                  message: l10n.nodesNoMatchesBody,
                ),
              ),
            ),
        ],
      ],
      children: [
        if (state.nodes.isEmpty)
          EmptyState(
            icon: Icons.hub_outlined,
            title: l10n.homeNoNodesYet,
            message: l10n.nodesImportBody,
            action: FilledButton.icon(
              onPressed: () => showImportSheet(context, state),
              icon: const Icon(Icons.add, size: 18),
              label: Text(l10n.nodesImportTitle),
            ),
          )
        else ...[
          TextField(
            controller: _searchController,
            onChanged: _setQuery,
            decoration: InputDecoration(
              hintText: l10n.nodesSearch,
              prefixIcon: Icon(Icons.search, size: 20, color: palette.faint),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        _setQuery('');
                      },
                    ),
            ),
          ),
          const SizedBox(height: Gap.md),
          // One row for both axes: what kind of node, then which source. Two
          // stacked rows cost a phone a full chip height of list for a choice
          // most people make once. The source half only appears when there is
          // more than one source to pick between.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final filter in _NodeFilter.values)
                  _ChoiceChipCell(
                    label: _filterLabel(l10n, filter),
                    selected: _filter == filter,
                    onSelected: () => setState(() => _filter = filter),
                  ),
                if (sources.length > 1) ...[
                  Container(
                    width: 1,
                    height: 20,
                    margin: const EdgeInsets.only(right: Gap.sm),
                    color: palette.borderStrong,
                  ),
                  _ChoiceChipCell(
                    label: l10n.nodesSourceAll,
                    selected: source == null,
                    onSelected: () => _setSource(null),
                  ),
                  for (final id in sources)
                    _ChoiceChipCell(
                      label: id == _manualSource
                          ? l10n.nodesGroupManual
                          : state.subscriptions
                              .firstWhere((item) => item.id == id)
                              .name,
                      selected: source == id,
                      onSelected: () => _setSource(id),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          // Above every source, because it belongs to none of them: the engine
          // chooses across all the nodes at once. That is also why it goes away
          // as soon as the list is narrowed — by a search, a filter, or one
          // source — since anything left standing at the top of those results
          // reads as part of them.
          if (_query.trim().isEmpty &&
              _filter == _NodeFilter.all &&
              source == null) ...[
            _AutoRow(state: state),
            const SizedBox(height: 18),
          ],
        ],
      ],
    );
  }
}

/// One chip in the filter or source row.
///
/// Extracted so the two rows cannot drift apart: they are the same control at
/// the same size, and only the axis they select on differs.
class _ChoiceChipCell extends StatelessWidget {
  const _ChoiceChipCell({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(right: Gap.sm),
      child: ChoiceChip(
        // A source is named by the user or by the panel, so it can be long.
        label: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 148),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        selected: selected,
        onSelected: (_) => onSelected(),
        backgroundColor: palette.surface,
        selectedColor: palette.text,
        side: BorderSide(
          color: selected ? palette.text : palette.border,
        ),
        shape: const StadiumBorder(),
        labelStyle: TextStyle(
          color: selected ? palette.bg : palette.muted,
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        ),
        showCheckmark: false,
      ),
    );
  }
}

class _SubscriptionSection extends StatelessWidget {
  const _SubscriptionSection({
    required this.state,
    required this.subscription,
    required this.nodes,
    required this.collapsed,
    required this.onToggle,
    this.onHoverNode,
  });

  final AppState state;
  final Subscription subscription;
  final List<ProxyNode> nodes;

  /// Folded away: the header stays, its rows do not.
  final bool collapsed;
  final VoidCallback onToggle;
  final ValueChanged<String?>? onHoverNode;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final palette = context.palette;
    final refreshing = state.isRefreshing(subscription.id);
    final failure = subscription.lastFailure;

    final header = _RowSurface(
      onTap: onToggle,
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.surface2,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(color: palette.border),
            ),
            child: Icon(
              switch (subscription.kind) {
                SubscriptionKind.remote => Icons.cloud_outlined,
                SubscriptionKind.config => Icons.description_outlined,
                SubscriptionKind.manual => Icons.link,
              },
              size: 16,
              color: palette.muted,
            ),
          ),
          const SizedBox(width: Gap.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  subscription.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  failure == null
                      ? _subtitle(l10n, subscription)
                      : subscriptionFailureText(
                          l10n,
                          failure,
                          status: subscription.lastFailureStatus,
                        ),
                  // Three facts joined by separators do not fit one mobile
                  // line, and clipping mid-number ("· 123 …") loses the one
                  // part a reader is checking. Wrapping keeps all three.
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: failure != null ? palette.amber : palette.muted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          if (subscription.isRemote)
            IconButton(
              onPressed: refreshing
                  ? null
                  : () => state.refreshSubscription(subscription.id),
              tooltip: l10n.actionUpdate,
              icon: refreshing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh, size: 18),
            ),
          IconButton(
            onPressed: () => editSubscription(context, state, subscription),
            tooltip: l10n.actionEdit,
            icon: const Icon(Icons.edit_outlined, size: 18),
            color: palette.faint,
          ),
          IconButton(
            onPressed: () => _confirmRemove(context),
            tooltip: l10n.actionRemove,
            icon: const Icon(Icons.delete_outline, size: 18),
            color: palette.faint,
          ),
          // No hit area of its own: the buttons beside it already take
          // theirs out of the panel, and a third would push the name in
          // further for something the whole header does.
          _FoldChevron(collapsed: collapsed),
        ],
      ),
    );

    // Header and rows share one card, so a source reads as one thing that
    // folds rather than a header card floating above a stack of others.
    return SliverPadding(
      padding: const EdgeInsets.only(bottom: Gap.lg),
      sliver: _NodeGroup(
        header: header,
        accent: failure != null ? palette.amber : null,
        rows: collapsed
            ? const []
            : _nodeRows(state, nodes, onHoverNode: onHoverNode).toList(),
      ),
    );
  }

  static String _subtitle(L10n l10n, Subscription subscription) {
    final parts = <String>[l10n.nodesCountLabel(subscription.nodeCount)];
    if (subscription.updatedAt != null) {
      parts.add(
          l10n.nodesUpdatedAgo(relativeTime(l10n, subscription.updatedAt!)));
    }
    if (subscription.expiresAt != null) {
      final days = subscription.expiresAt!.difference(clockNow()).inDays;
      parts.add(days >= 0 ? l10n.nodesDaysLeft(days) : l10n.nodesExpired);
    }
    return parts.join(' · ');
  }

  Future<void> _confirmRemove(BuildContext context) async {
    final l10n = L10n.of(context);
    final danger = context.palette.danger;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.nodesRemoveSource),
        content: Text(
          l10n.nodesRemoveSourceBody(subscription.name, subscription.nodeCount),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.actionCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: danger),
            child: Text(l10n.actionRemove),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await state.removeSubscription(subscription.id);
    }
  }
}

/// The fold affordance on a source header: down when open, left when folded.
class _FoldChevron extends StatelessWidget {
  const _FoldChevron({required this.collapsed});

  final bool collapsed;

  @override
  Widget build(BuildContext context) {
    return AnimatedRotation(
      // Right when folded, down when open: the disclosure convention, and the
      // quarter turn is what makes the two states read as one control.
      turns: collapsed ? -0.25 : 0,
      duration: Motion.fast,
      child: Icon(
        Icons.expand_more,
        size: 18,
        color: context.palette.faint,
      ),
    );
  }
}

/// The `urltest` group as a row: the engine measures and picks, not the user.
///
/// Shaped like a [_NodeRow] and selected the same way, because it competes with
/// the nodes for the same choice. It carries no latency figure — which node the
/// group settled on is inside the engine, and printing this device's TCP handshake
/// beside it would be a number for something else.
class _AutoRow extends StatelessWidget {
  const _AutoRow({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final palette = context.palette;
    final selected = state.isAutoSelected;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        onTap: state.selectAuto,
        selected: selected,
        accent: selected ? palette.violet : null,
        glowing: selected,
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? palette.surface3 : palette.surface2,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(
                  color: selected
                      ? palette.violetSoft.withValues(alpha: .5)
                      : palette.border,
                ),
              ),
              child: Icon(
                Icons.bolt_rounded,
                color: palette.violetSoft,
                size: 22,
              ),
            ),
            const SizedBox(width: Gap.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        l10n.nodesAuto,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(width: Gap.xs),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: palette.surface2,
                          borderRadius: BorderRadius.circular(AppRadius.xs),
                          border: Border.all(color: palette.border),
                        ),
                        child: Text(
                          'URL-TEST',
                          style: monoStyle(
                            size: 9,
                            weight: FontWeight.w700,
                            color: palette.violetSoft,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.nodesAutoBody,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            if (selected) ...[
              const SizedBox(width: Gap.sm),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: palette.violetSoft.withValues(alpha: .2),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.check_rounded,
                  size: 16,
                  color: palette.violetSoft,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Endpoint IDs are stable across refreshes, but a source can publish the same
/// endpoint under multiple names, or repeat an entry verbatim. Each row needs
/// its own key: duplicate keys can orphan painted rows when a section folds.
/// Include the name to keep aliases stable when sorting/filtering, then count
/// identical copies so even repeated names remain distinct. The endpoint ID
/// used for proxy selection and persisted data stays untouched.
Iterable<Widget> _nodeRows(
  AppState state,
  List<ProxyNode> nodes, {
  ValueChanged<String?>? onHoverNode,
}) sync* {
  final occurrences = <(String?, String, String), int>{};
  for (final node in nodes) {
    final identity = (node.subscriptionId, node.id, node.name);
    final occurrence =
        occurrences.update(identity, (n) => n + 1, ifAbsent: () => 0);
    yield _NodeRow(
      key: ValueKey((identity, occurrence)),
      state: state,
      node: node,
      onHoverNode: onHoverNode,
    );
  }
}

const _rowAction = BoxConstraints.tightFor(width: 36, height: 36);

class _NodeRow extends StatelessWidget {
  const _NodeRow({
    super.key,
    required this.state,
    required this.node,
    this.onHoverNode,
  });

  final AppState state;
  final ProxyNode node;
  final ValueChanged<String?>? onHoverNode;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final palette = context.palette;
    final selected = state.selectedNodeId == node.id;
    final color = latencyColor(palette, node.latencyMs);
    final region = node.regionCode;
    final compact = MediaQuery.sizeOf(context).width < 600;
    final chained = node.detourNodeId != null;

    return ReorderSlide(
      child: MouseRegion(
        onEnter: onHoverNode == null ? null : (_) => onHoverNode!(node.id),
        onExit: onHoverNode == null ? null : (_) => onHoverNode!(null),
        child: _RowSurface(
          onTap: () => state.selectNode(node),
          onLongPress: () => _showNodeActions(context, state, node),
          selected: selected,
          child: Row(
            children: [
              // Circular flat vector flag badge without redundant square tile.
              SizedBox(
                width: 34,
                height: 34,
                child: Center(
                  child: region == null
                      ? Container(
                          width: 30,
                          height: 30,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: selected
                                ? palette.surface3
                                : palette.surface2,
                            shape: BoxShape.circle,
                            border: Border.all(color: palette.border),
                          ),
                          child: Icon(
                            Icons.dns_outlined,
                            color: palette.muted,
                            size: 15,
                          ),
                        )
                      : RegionFlag(
                          code: region,
                          size: 24,
                          fallbackStyle: monoStyle(
                            size: 11,
                            color: selected ? palette.text : palette.muted,
                            weight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
            const SizedBox(width: Gap.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          node.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      if (node.raw['tls'] is Map &&
                          (node.raw['tls'] as Map)['insecure'] == true) ...[
                        const SizedBox(width: 4),
                        Tooltip(
                            message: l10n.insecureTlsWarning,
                            child: Icon(Icons.gpp_bad_outlined,
                                size: 16,
                                color: palette.amber,
                                semanticLabel: l10n.insecureTlsWarning)),
                      ],
                      if (compact && node.favorite) ...[
                        const SizedBox(width: 4),
                        Icon(Icons.star_rounded,
                            size: 14, color: palette.amber),
                      ],
                      if (compact && chained) ...[
                        const SizedBox(width: 4),
                        Icon(Icons.link_rounded,
                            size: 14, color: palette.violetSoft),
                      ],
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      _ProtocolTag(label: node.protocol.label),
                      const SizedBox(width: Gap.sm),
                      Expanded(
                        child: Text(
                          node.server,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: monoStyle(size: 10, color: palette.faint),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: Gap.sm),
            Container(
              width: 6,
              height: 6,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            // A sweep turns every reading at once. Fading the colour instead of
            // cutting it keeps a screen of rows from flickering as a block.
            AnimatedDefaultTextStyle(
              duration: motionOf(context, Motion.normal),
              curve: Motion.curve,
              // Merged onto the ambient style, not handed over whole: this
              // widget replaces the subtree's default where a style passed to a
              // Text merges into it, and dropping the inherited line height
              // moves the reading a couple of pixels.
              style: DefaultTextStyle.of(context).style.merge(
                    monoStyle(color: color, weight: FontWeight.w600),
                  ),
              child: Text(
                switch (node.latencyMs) {
                  null => l10n.latencyUnknown,
                  < 0 => l10n.latencyFail,
                  final value => '$value',
                },
              ),
            ),
            if (node.isTested && !node.isUnreachable)
              AnimatedDefaultTextStyle(
                duration: motionOf(context, Motion.normal),
                curve: Motion.curve,
                style: DefaultTextStyle.of(context)
                    .style
                    .merge(monoStyle(size: 9, color: color)),
                child: const Text(' ms'),
              ),
            const SizedBox(width: Gap.xs),
            if (compact)
              IconButton(
                tooltip: l10n.actionMore,
                onPressed: () => _showNodeActions(context, state, node),
                visualDensity: VisualDensity.compact,
                constraints: _rowAction,
                padding: EdgeInsets.zero,
                icon: Icon(Icons.more_vert, size: 19, color: palette.faint),
              )
            else ...[
              IconButton(
                onPressed: () => state.toggleFavorite(node.id),
                visualDensity: VisualDensity.compact,
                constraints: _rowAction,
                padding: EdgeInsets.zero,
                icon: Icon(
                  node.favorite
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  size: 19,
                  color: node.favorite ? palette.amber : palette.faint,
                ),
              ),
              IconButton(
                tooltip: l10n.nodesChain,
                onPressed: () => _showChainSheet(context, state, node),
                visualDensity: VisualDensity.compact,
                constraints: _rowAction,
                padding: EdgeInsets.zero,
                icon: Icon(
                  node.detourNodeId == null
                      ? Icons.link_outlined
                      : Icons.link_rounded,
                  size: 19,
                  color: node.detourNodeId == null
                      ? palette.faint
                      : palette.violetSoft,
                ),
              ),
            ],
            // Eases the width open instead of reserving a slot on every row:
            // at rest this is exactly the old layout — the mark on the selected
            // row, nothing on the others — and only the change is animated.
            AnimatedSize(
              duration: motionOf(context, Motion.fast),
              curve: Motion.curve,
              child: selected
                  ? Icon(
                      Icons.check_circle,
                      color: palette.violetSoft,
                      size: 18,
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

/// A source's card: an optional header, then its node rows, ruled apart.
///
/// One surface per source instead of one per row. Separate cards put a border,
/// a gap and a corner radius between every pair of nodes, and on a list of
/// forty that is most of what the eye sees.
///
/// A sliver, so only the rows on screen are built. The card is painted behind
/// the list by [DecoratedSliver], which cannot clip, so the first and last
/// child clip themselves to the rounded corners — that is where a selected
/// row's fill or the header's press ripple would otherwise show square.
class _NodeGroup extends StatelessWidget {
  const _NodeGroup({this.header, required this.rows, this.accent});

  final Widget? header;
  final List<Widget> rows;

  /// Tints the edge, as [Panel.accent] does — amber for a failed refresh.
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final offset = header == null ? 0 : 1;
    final count = rows.length + offset;
    const radius = Radius.circular(AppRadius.lg);
    // Rows keep their state across a re-sort — the slide animation needs the
    // row that moved, not a fresh one built at the new index.
    final indexOfKey = <Key, int>{
      for (var i = 0; i < rows.length; i++)
        if (rows[i].key != null) rows[i].key!: i + offset,
    };

    // Every row gets the clip, switched off in the middle, rather than only
    // the ends getting one: a row that moves to or from an end would otherwise
    // change shape, lose its element, and with it the slide it was making.
    Widget rounded(int index, Widget child) {
      final top = index == 0;
      final bottom = index == count - 1;
      return ClipRRect(
        clipBehavior: top || bottom ? Clip.antiAlias : Clip.none,
        borderRadius: BorderRadius.vertical(
          top: top ? radius : Radius.zero,
          bottom: bottom ? radius : Radius.zero,
        ),
        child: child,
      );
    }

    return DecoratedSliver(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: const BorderRadius.all(radius),
        border: Border.all(
          color: accent?.withValues(alpha: .40) ?? palette.border,
        ),
      ),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            if (index == 0 && header != null) return rounded(0, header!);
            final row = rows[index - offset];
            return KeyedSubtree(
              key: row.key,
              // A rule painted over the row's top edge rather than a Divider
              // between rows: a wrapper around the row would become the
              // parent the slide animation measures against, and it never
              // moves. Inset past the region tile, so the rule separates
              // names rather than cutting through the column of tiles.
              child: CustomPaint(
                foregroundPainter: index == 0
                    ? null
                    : _RuleAbove(
                        indent: index == offset ? 0 : 64,
                        color: palette.border,
                      ),
                child: rounded(index, row),
              ),
            );
          },
          childCount: count,
          findChildIndexCallback: (key) => indexOfKey[key],
        ),
      ),
    );
  }
}

class _RuleAbove extends CustomPainter {
  const _RuleAbove({required this.indent, required this.color});

  final double indent;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawLine(
      Offset(indent, .5),
      Offset(size.width, .5),
      Paint()
        ..color = color
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _RuleAbove old) =>
      old.indent != indent || old.color != color;
}

/// One tappable line inside a [_NodeGroup]: hover tint, and for the chosen
/// node a violet wash with an edge bar.
class _RowSurface extends StatelessWidget {
  const _RowSurface({
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
  });

  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: selected
          ? Color.alphaBlend(
              palette.violet.withValues(alpha: .08),
              palette.surface,
            )
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        hoverColor: palette.text.withValues(alpha: .03),
        highlightColor: palette.violet.withValues(alpha: .06),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: child,
            ),
            // The chosen node's edge, in the river's colour.
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: AnimatedOpacity(
                opacity: selected ? 1 : 0,
                duration: motionOf(context, Motion.fast),
                curve: Motion.curve,
                child: const AccentBar(width: 3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A node's actions: favourite, and its chain. The phone's way to both, and a
/// long press anywhere.
Future<void> _showNodeActions(
  BuildContext context,
  AppState state,
  ProxyNode node,
) async {
  final l10n = L10n.of(context);
  final palette = context.palette;
  String? upstream;
  for (final candidate in state.nodes) {
    if (candidate.id == node.detourNodeId) upstream = candidate.name;
  }
  final action = await showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
            child: Text(
              node.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
          ListTile(
            leading: Icon(
              node.favorite ? Icons.star_rounded : Icons.star_border_rounded,
              color: node.favorite ? palette.amber : palette.muted,
            ),
            title:
                Text(node.favorite ? l10n.nodesUnfavorite : l10n.nodesFavorite),
            onTap: () => Navigator.pop(context, 'favorite'),
          ),
          ListTile(
            leading: Icon(
              upstream == null ? Icons.link_outlined : Icons.link_rounded,
              color: upstream == null ? palette.muted : palette.violetSoft,
            ),
            title: Text(l10n.nodesChain),
            subtitle: Text(
              upstream == null
                  ? l10n.nodesChainDirect
                  : l10n.nodesChainVia(upstream),
            ),
            onTap: () => Navigator.pop(context, 'chain'),
          ),
          const SizedBox(height: Gap.sm),
        ],
      ),
    ),
  );
  if (!context.mounted) return;
  switch (action) {
    case 'favorite':
      await state.toggleFavorite(node.id);
    case 'chain':
      await _showChainSheet(context, state, node);
  }
}

Future<void> _showChainSheet(
  BuildContext context,
  AppState state,
  ProxyNode node,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .72,
      minChildSize: .45,
      maxChildSize: .92,
      builder: (context, scrollController) => _ChainSheet(
        state: state,
        node: node,
        scrollController: scrollController,
      ),
    ),
  );
}

class _ChainSheet extends StatefulWidget {
  const _ChainSheet({
    required this.state,
    required this.node,
    required this.scrollController,
  });

  final AppState state;
  final ProxyNode node;
  final ScrollController scrollController;

  @override
  State<_ChainSheet> createState() => _ChainSheetState();
}

class _ChainSheetState extends State<_ChainSheet> {
  late String? _detourNodeId = widget.node.detourNodeId;
  var _saving = false;

  List<ProxyNode> get _candidates => [
        for (final candidate in widget.state.nodes)
          if (candidate.id != widget.node.id &&
              !wouldCreateDetourCycle(
                widget.state.nodes,
                widget.node.id,
                candidate.id,
              ))
            candidate,
      ];

  Future<void> _save() async {
    setState(() => _saving = true);
    await widget.state.setNodeDetour(widget.node.id, _detourNodeId);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final palette = context.palette;
    final candidates = _candidates;

    return SafeArea(
      top: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.sm, 0),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.nodesChain,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: Gap.xs),
                      Text(
                        l10n.nodesChainBody,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: l10n.actionCancel,
                  onPressed: _saving ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.lg, Gap.xl, Gap.sm),
            child: Panel(
              selected: _detourNodeId == null,
              accent: _detourNodeId == null ? palette.violet : null,
              onTap:
                  _saving ? null : () => setState(() => _detourNodeId = null),
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(Icons.link_off_rounded, color: palette.muted),
                  const SizedBox(width: Gap.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.nodesChainDirect,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          l10n.nodesChainDirectBody,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (_detourNodeId == null)
                    Icon(Icons.check_rounded, color: palette.violetSoft),
                ],
              ),
            ),
          ),
          Expanded(
            child: candidates.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Gap.xl),
                      child: Text(
                        l10n.nodesChainNoCandidates,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.separated(
                    controller: widget.scrollController,
                    padding: const EdgeInsets.fromLTRB(
                        Gap.xl, Gap.sm, Gap.xl, Gap.xl),
                    itemCount: candidates.length,
                    separatorBuilder: (_, _) => const SizedBox(height: Gap.sm),
                    itemBuilder: (context, index) {
                      final candidate = candidates[index];
                      final selected = _detourNodeId == candidate.id;
                      return Panel(
                        selected: selected,
                        accent: selected ? palette.violet : null,
                        onTap: _saving
                            ? null
                            : () => setState(
                                  () => _detourNodeId = candidate.id,
                                ),
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Icon(Icons.dns_outlined, color: palette.violetSoft),
                            const SizedBox(width: Gap.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    candidate.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${candidate.protocol.label} · ${candidate.server}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: monoStyle(
                                      size: 10,
                                      color: palette.faint,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (selected)
                              Icon(Icons.check_rounded,
                                  color: palette.violetSoft),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.sm, Gap.xl, Gap.md),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(l10n.actionSave),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Protocol name as a small outlined tag.
///
/// Neutral on purpose: the row already spends colour on latency, and giving each
/// protocol its own hue would compete with the reading that actually guides a
/// choice between nodes.
class _ProtocolTag extends StatelessWidget {
  const _ProtocolTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xs),
        border: Border.all(color: palette.borderStrong),
      ),
      child: Text(
        label.toUpperCase(),
        style: monoStyle(
          size: 9,
          color: palette.muted,
          weight: FontWeight.w500,
        ),
      ),
    );
  }
}

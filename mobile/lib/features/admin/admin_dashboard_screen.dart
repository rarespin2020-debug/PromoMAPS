import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config.dart';
import '../../core/providers.dart';
import '../../data/repositories/admin_repository.dart';

class AdminDashboardScreen extends ConsumerStatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  ConsumerState<AdminDashboardScreen> createState() =>
      _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends ConsumerState<AdminDashboardScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  bool _loading = true;
  bool _busy = false;
  String _search = '';
  String _statusFilter = 'all';

  Map<String, int> _stats = const {};
  List<Map<String, dynamic>> _promotions = const [];
  List<Map<String, dynamic>> _chains = const [];
  List<Map<String, dynamic>> _admins = const [];
  List<Map<String, dynamic>> _auditLog = const [];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 5, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAll());
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final status = await ref.read(adminStatusProvider.future);
    if (!status.isAdmin) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    try {
      final repo = ref.read(adminRepositoryProvider);
      final results = await Future.wait([
        repo.getDashboardStats(),
        repo.listPromotions(search: _search, status: _statusFilter),
        repo.listChains(),
        repo.listAdmins(),
        repo.listAuditLog(),
      ]);
      if (!mounted) return;
      setState(() {
        _stats = results[0] as Map<String, int>;
        _promotions = results[1] as List<Map<String, dynamic>>;
        _chains = results[2] as List<Map<String, dynamic>>;
        _admins = results[3] as List<Map<String, dynamic>>;
        _auditLog = results[4] as List<Map<String, dynamic>>;
        _loading = false;
      });
    } on Exception {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('[ADMIN-001] Could not load admin data. Try again.');
    }
  }

  Future<void> _reloadPromotions() async {
    try {
      final repo = ref.read(adminRepositoryProvider);
      final rows = await repo.listPromotions(
        search: _search,
        status: _statusFilter,
      );
      if (!mounted) return;
      setState(() => _promotions = rows);
    } on Exception {
      _toast('Could not refresh deals list.');
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _runAction(Future<void> Function() action, String okMsg) async {
    setState(() => _busy = true);
    try {
      await action();
      await _loadAll();
      _toast(okMsg);
    } on FormatException catch (e) {
      _toast(e.message);
    } on Exception {
      _toast('[ADMIN-002] Action could not be completed. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editPromotionAffiliate(Map<String, dynamic> promo) async {
    final urlCtrl = TextEditingController(
      text: (promo['affiliate_url'] as String?) ?? '',
    );
    final netCtrl = TextEditingController(
      text: (promo['affiliate_network'] as String?) ?? '',
    );
    const presets = ['2Performant', 'Awin', 'TradeDoubler', 'Amazon', 'Direct'];
    try {
      final saved = await showDialog<Map<String, String>>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Affiliate link (Admin only)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (promo['title'] as String?) ?? 'Promotion',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Affiliate HTTPS URL',
                    hintText: 'https://partner.example/click?...',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: netCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Affiliate network',
                    hintText: '2Performant, Awin, Amazon…',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final network in presets)
                      ActionChip(
                        label: Text(network),
                        onPressed: () => netCtrl.text = network,
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, {'url': '', 'net': ''}),
              child: const Text('Clear link'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, {
                'url': urlCtrl.text.trim(),
                'net': netCtrl.text.trim(),
              }),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (saved == null) return;
      await _runAction(
        () => ref.read(adminRepositoryProvider).setPromotionAffiliate(
              promotionId: promo['id'] as String,
              affiliateUrl: saved['url'],
              affiliateNetwork: saved['net'],
            ),
        saved['url']!.isEmpty
            ? 'Affiliate link cleared.'
            : 'Affiliate link saved.',
      );
    } finally {
      urlCtrl.dispose();
      netCtrl.dispose();
    }
  }

  Future<void> _editChainAffiliate(Map<String, dynamic> chain) async {
    final tplCtrl = TextEditingController(
      text: (chain['affiliate_url_template'] as String?) ?? '',
    );
    final netCtrl = TextEditingController(
      text: (chain['affiliate_network'] as String?) ?? '',
    );
    try {
      final saved = await showDialog<Map<String, String>>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Affiliate template · ${chain['name']}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Use {url} as a placeholder for each promotion source URL.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: tplCtrl,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Template HTTPS URL',
                    hintText: 'https://event.2performant.com/...&redirect_to={url}',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: netCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Network name',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, {
                'tpl': tplCtrl.text.trim(),
                'net': netCtrl.text.trim(),
              }),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (saved == null) return;
      await _runAction(
        () => ref.read(adminRepositoryProvider).updateChain(
              chainId: chain['id'] as String,
              affiliateUrlTemplate: saved['tpl'],
              affiliateNetwork: saved['net'],
            ),
        'Chain affiliate template updated.',
      );
    } finally {
      tplCtrl.dispose();
      netCtrl.dispose();
    }
  }

  Future<void> _addAdminDialog() async {
    final emailCtrl = TextEditingController();
    try {
      final email = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Grant admin access'),
          content: TextField(
            controller: emailCtrl,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Admin Gmail / email address',
              hintText: 'teammate@gmail.com',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, emailCtrl.text.trim()),
              child: const Text('Add admin'),
            ),
          ],
        ),
      );
      if (email == null || email.isEmpty) return;
      await _runAction(
        () => ref.read(adminRepositoryProvider).addAdmin(email),
        'Admin access granted to $email.',
      );
    } finally {
      emailCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final adminAsync = ref.watch(adminStatusProvider);
    final status = adminAsync.valueOrNull ?? AdminStatus.none;

    if (!adminAsync.isLoading && !status.isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('Admin Control Center')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.admin_panel_settings_outlined, size: 56),
                const SizedBox(height: 12),
                Text(
                  'Administrator access required',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Sign in with an authorized administrator email in Account settings to access this panel.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: () async {
                      await context.push('/account');
                      ref.invalidate(adminStatusProvider);
                      await _loadAll();
                    },
                    child: const Text('Sign in with email'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin Control Center'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading || _busy ? null : _loadAll,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabs: const [
            Tab(icon: Icon(Icons.dashboard_outlined), text: 'Overview'),
            Tab(icon: Icon(Icons.visibility_outlined), text: 'Deals'),
            Tab(icon: Icon(Icons.store_outlined), text: 'Chains'),
            Tab(icon: Icon(Icons.shield_outlined), text: 'Admins'),
            Tab(icon: Icon(Icons.history), text: 'Audit'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabs,
              children: [
                _buildOverviewTab(status),
                _buildDealsTab(),
                _buildChainsTab(),
                _buildAdminsTab(status),
                _buildAuditTab(),
              ],
            ),
    );
  }

  Widget _buildOverviewTab(AdminStatus status) {
    final kpis = [
      ('Active deals', _stats['active_promotions'] ?? 0, Icons.local_offer_outlined),
      ('Hidden deals', _stats['hidden_promotions'] ?? 0, Icons.visibility_off_outlined),
      ('Featured', _stats['featured_promotions'] ?? 0, Icons.star_outline),
      ('Affiliate links', _stats['affiliate_promotions'] ?? 0, Icons.link),
      ('Review queue', _stats['review_queue'] ?? 0, Icons.fact_check_outlined),
      ('Enabled chains', _stats['enabled_chains'] ?? 0, Icons.storefront_outlined),
      ('Open reports', _stats['open_reports'] ?? 0, Icons.flag_outlined),
      ('Admins', _stats['admin_count'] ?? 0, Icons.admin_panel_settings_outlined),
    ];
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const CircleAvatar(
                child: Icon(Icons.verified_user_outlined),
              ),
              title: Text(
                status.isPrimaryAdmin ? 'Primary Administrator' : 'Administrator',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(status.email ?? 'Signed in'),
            ),
          ),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: kpis.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.9,
            ),
            itemBuilder: (context, index) {
              final (label, count, icon) = kpis[index];
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Icon(icon, size: 18),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '$count',
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 50,
            child: FilledButton.icon(
              onPressed: () => context.push('/merchant-review'),
              icon: const Icon(Icons.fact_check_outlined),
              label: const Text('Open moderation & review queue'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDealsTab() {
    const filters = [
      ('all', 'All'),
      ('active', 'Active'),
      ('hidden', 'Hidden'),
      ('featured', 'Featured'),
      ('affiliate', 'Affiliate'),
      ('review', 'Review'),
    ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            decoration: const InputDecoration(
              hintText: 'Search deals, products, or stores…',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
            onChanged: (value) {
              _search = value;
              _reloadPromotions();
            },
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (final (value, label) in filters)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: _statusFilter == value,
                    onSelected: (_) {
                      setState(() => _statusFilter = value);
                      _reloadPromotions();
                    },
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _promotions.isEmpty
              ? const Center(child: Text('No matching promotions found.'))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: _promotions.length,
                  itemBuilder: (context, index) {
                    final item = _promotions[index];
                    final isHidden = (item['is_hidden'] as bool?) ?? false;
                    final isFeatured = (item['is_featured'] as bool?) ?? false;
                    final affUrl = item['affiliate_url'] as String?;
                    final affNet = item['affiliate_network'] as String?;
                    final hasAffiliate = affUrl != null && affUrl.isNotEmpty;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    (item['title'] as String?) ?? 'Promotion',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                ),
                                IconButton(
                                  tooltip: isFeatured
                                      ? 'Remove featured'
                                      : 'Feature deal',
                                  onPressed: _busy
                                      ? null
                                      : () => _runAction(
                                            () => ref
                                                .read(adminRepositoryProvider)
                                                .setPromotionVisibility(
                                                  promotionId:
                                                      item['id'] as String,
                                                  isFeatured: !isFeatured,
                                                ),
                                            !isFeatured
                                                ? 'Marked as featured.'
                                                : 'Removed from featured.',
                                          ),
                                  icon: Icon(
                                    isFeatured
                                        ? Icons.star_rounded
                                        : Icons.star_outline_rounded,
                                    color: isFeatured ? Colors.amber : null,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              '${item['chain_name'] ?? 'Retailer'} · ${item['store_name'] ?? ''} · '
                              '${item['currency'] ?? ''} ${item['promo_price'] ?? '—'}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                Chip(
                                  label: Text(
                                    isHidden
                                        ? 'Hidden'
                                        : (item['status'] as String?) ?? 'active',
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                                if (hasAffiliate)
                                  Chip(
                                    avatar: const Icon(Icons.link, size: 16),
                                    label: Text(affNet?.isNotEmpty == true
                                        ? 'Affiliate: $affNet'
                                        : 'Affiliate link'),
                                    visualDensity: VisualDensity.compact,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    dense: true,
                                    title: Text(isHidden ? 'Hidden' : 'Visible'),
                                    value: !isHidden,
                                    onChanged: _busy
                                        ? null
                                        : (visible) => _runAction(
                                              () => ref
                                                  .read(adminRepositoryProvider)
                                                  .setPromotionVisibility(
                                                    promotionId:
                                                        item['id'] as String,
                                                    isHidden: !visible,
                                                  ),
                                              visible
                                                  ? 'Promotion is now visible.'
                                                  : 'Promotion hidden from shoppers.',
                                            ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                OutlinedButton.icon(
                                  onPressed: _busy
                                      ? null
                                      : () => _editPromotionAffiliate(item),
                                  icon: const Icon(Icons.link, size: 18),
                                  label: Text(
                                    hasAffiliate ? 'Edit link' : 'Add affiliate',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildChainsTab() {
    if (_chains.isEmpty) {
      return const Center(child: Text('No store chains found yet.'));
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _chains.length,
      itemBuilder: (context, index) {
        final chain = _chains[index];
        final enabled = (chain['enabled'] as bool?) ?? true;
        final tpl = chain['affiliate_url_template'] as String?;
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    (chain['name'] as String?) ?? 'Chain',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    enabled
                        ? 'Visible · ${chain['active_promo_count'] ?? 0} active deals'
                        : 'Kill switch active (hidden from app)',
                  ),
                  value: enabled,
                  onChanged: _busy
                      ? null
                      : (next) => _runAction(
                            () => ref
                                .read(adminRepositoryProvider)
                                .updateChain(
                                  chainId: chain['id'] as String,
                                  enabled: next,
                                ),
                            next
                                ? '${chain['name']} enabled.'
                                : '${chain['name']} hidden via kill switch.',
                          ),
                ),
                if (tpl != null && tpl.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Affiliate template (${chain['affiliate_network'] ?? 'Partner'}): $tpl',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed:
                        _busy ? null : () => _editChainAffiliate(chain),
                    icon: const Icon(Icons.link, size: 18),
                    label: Text(
                      tpl != null && tpl.isNotEmpty
                          ? 'Edit affiliate template'
                          : 'Set chain affiliate template',
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAdminsTab(AdminStatus status) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (status.isPrimaryAdmin) ...[
          SizedBox(
            height: 50,
            child: FilledButton.icon(
              onPressed: _busy ? null : _addAdminDialog,
              icon: const Icon(Icons.person_add_outlined),
              label: const Text('Add admin by email'),
            ),
          ),
          const SizedBox(height: 14),
        ],
        for (final admin in _admins)
          Card(
            child: ListTile(
              leading: Icon(
                admin['role'] == 'primary_admin'
                    ? Icons.verified_user
                    : Icons.admin_panel_settings_outlined,
              ),
              title: Text((admin['email'] as String?) ?? ''),
              subtitle: Text(
                admin['role'] == 'primary_admin'
                    ? 'Primary Admin (protected)'
                    : 'Admin · added by ${admin['added_by'] ?? 'primary'}',
              ),
              trailing: status.isPrimaryAdmin && admin['role'] != 'primary_admin'
                  ? IconButton(
                      tooltip: 'Revoke admin access',
                      onPressed: _busy
                          ? null
                          : () => _runAction(
                                () => ref
                                    .read(adminRepositoryProvider)
                                    .removeAdmin(admin['email'] as String),
                                'Revoked admin access for ${admin['email']}.',
                              ),
                      icon: const Icon(Icons.delete_outline),
                    )
                  : null,
            ),
          ),
      ],
    );
  }

  Future<void> _exportModerationLog() async {
    setState(() => _busy = true);
    try {
      final Object? rows;
      if (AppConfig.hasRemoteBackend) {
        rows = await ref
            .read(supabaseProvider)
            .rpc('export_moderation_log', params: {'p_limit': 200});
      } else {
        rows = await ref.read(adminRepositoryProvider).listAuditLog();
      }
      final pretty = const JsonEncoder.withIndent('  ').convert(rows);
      await Clipboard.setData(ClipboardData(text: pretty));
      _toast('Copied moderation log JSON to clipboard.');
    } on Exception {
      _toast('Could not export moderation log.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildAuditTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        OutlinedButton.icon(
          onPressed: _busy ? null : _exportModerationLog,
          icon: const Icon(Icons.download_outlined),
          label: const Text('Export moderation log (JSON)'),
        ),
        const SizedBox(height: 12),
        if (_auditLog.isEmpty)
          const Center(child: Text('No admin actions recorded yet.')),
        for (final log in _auditLog)
          Card(
            child: ListTile(
              leading: const Icon(Icons.history),
              title: Text('${log['action']} · ${log['target_type']}'),
              subtitle: Text(
                'By ${log['actor_email'] ?? 'admin'} · ${log['target_id'] ?? ''}\n'
                '${log['created_at'] ?? ''}',
              ),
            ),
          ),
      ],
    );
  }
}

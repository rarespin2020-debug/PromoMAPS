import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config.dart';
import '../../core/providers.dart';
import '../promotions/promotion_card.dart';

class MerchantReviewScreen extends ConsumerStatefulWidget {
  const MerchantReviewScreen({super.key});

  @override
  ConsumerState<MerchantReviewScreen> createState() =>
      _MerchantReviewScreenState();
}

class _MerchantReviewScreenState extends ConsumerState<MerchantReviewScreen> {
  List<Map<String, dynamic>> _applications = const [];
  List<Map<String, dynamic>> _offers = const [];
  List<Map<String, dynamic>> _retailerOffers = const [];
  List<Map<String, dynamic>> _ingestedReviews = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  bool _isAdmin = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final status = await ref.read(adminStatusProvider.future);
    _isAdmin = status.isAdmin;
    if (!_isAdmin) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (!AppConfig.hasRemoteBackend) {
      if (mounted) {
        setState(() {
          _applications = const [];
          _offers = const [];
          _retailerOffers = const [];
          _ingestedReviews = const [];
          _loading = false;
          _error = null;
        });
      }
      return;
    }
    try {
      final client = ref.read(supabaseProvider);
      final applications = await client
          .from('merchant_applications')
          .select(
            'id, business_name, contact_name, contact_email, website_url, '
            'store_name, store_address, latitude, longitude, category, '
            'chain_name, created_at',
          )
          .eq('status', 'pending')
          .order('created_at');
      final offers = await client
          .from('merchant_offer_submissions')
          .select(
            'id, application_id, title, product_name, brand, description, '
            'category, promo_price, regular_price, currency, discount_pct, '
            'valid_from, valid_to, source_type, source_url, created_at, '
            'merchant_applications(business_name, store_name, store_address)',
          )
          .eq('status', 'pending')
          .order('created_at');
      final retailerOffers = await client
          .from('retailer_offer_candidates')
          .select(
            'id, title, product_name, brand, description, category, '
            'promo_price, regular_price, currency, discount_pct, valid_from, '
            'valid_to, source_url, imported_at, chains(name), stores(name), '
            'retailer_offer_sources(website_url, page_url)',
          )
          .eq('status', 'pending')
          .order('imported_at');
      final ingested = await client.rpc(
        'list_review_promotions',
        params: {'p_limit': 50},
      ) as List<dynamic>;
      if (!mounted) return;
      setState(() {
        _applications = applications.cast<Map<String, dynamic>>();
        _offers = offers.cast<Map<String, dynamic>>();
        _retailerOffers = retailerOffers.cast<Map<String, dynamic>>();
        _ingestedReviews = ingested
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList(growable: false);
        _loading = false;
        _error = null;
      });
    } on Exception {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '[MERCHANT-006] Review queue could not be loaded.';
        });
      }
    }
  }

  Future<void> _reviewApplication(Map<String, dynamic> item) async {
    var verifyWebsite = false;
    final hasWebsite = item['website_url'] != null;
    final decision = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Review store application'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Check the business and address before approving. Only mark '
                'the website verified after confirming the business controls it.',
              ),
              if (hasWebsite)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('I verified this website domain'),
                  value: verifyWebsite,
                  onChanged: (value) => setDialogState(
                    () => verifyWebsite = value ?? false,
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'cancel'),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'rejected'),
              child: const Text('Reject'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'approved'),
              child: const Text('Approve store'),
            ),
          ],
        ),
      ),
    );
    if (decision == null || decision == 'cancel') return;
    await _runReview(() async {
      await ref.read(supabaseProvider).rpc(
        'review_merchant_application',
        params: {
          'p_application_id': item['id'],
          'p_decision': decision,
          'p_review_note': null,
          'p_website_verified': decision == 'approved' && verifyWebsite,
        },
      );
    });
  }

  Future<void> _reviewOffer(
    Map<String, dynamic> item,
    String decision,
  ) async {
    await _runReview(() async {
      await ref.read(supabaseProvider).rpc(
        'review_merchant_offer_submission',
        params: {
          'p_submission_id': item['id'],
          'p_decision': decision,
          'p_review_note': null,
        },
      );
    });
  }

  Future<void> _reviewRetailerOffer(
    Map<String, dynamic> item,
    String decision,
  ) async {
    await _runReview(() async {
      await ref.read(supabaseProvider).rpc(
        'review_retailer_offer_candidate',
        params: {
          'p_candidate_id': item['id'],
          'p_decision': decision,
          'p_review_note': null,
        },
      );
    });
  }

  Future<void> _reviewIngestedPromotion(
    Map<String, dynamic> item,
    String decision, {
    Map<String, dynamic> edits = const {},
  }) async {
    await _runReview(() async {
      await ref.read(supabaseProvider).rpc(
        'review_ingested_promotion',
        params: {
          'p_promotion_id': item['id'],
          'p_decision': decision,
          'p_edits': edits,
        },
      );
    });
  }

  Future<void> _editAndApproveIngested(Map<String, dynamic> item) async {
    final titleController =
        TextEditingController(text: (item['title'] as String?) ?? '');
    final productController =
        TextEditingController(text: (item['product_name'] as String?) ?? '');
    final priceController = TextEditingController(
      text: item['promo_price']?.toString() ?? '',
    );
    final regularController = TextEditingController(
      text: item['regular_price']?.toString() ?? '',
    );
    final validToController = TextEditingController(
      text: (item['valid_to'] as String?) ?? '',
    );
    try {
      final edits = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Edit & approve ingested offer'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(labelText: 'Title'),
                ),
                TextField(
                  controller: productController,
                  decoration: const InputDecoration(labelText: 'Product'),
                ),
                TextField(
                  controller: priceController,
                  decoration: const InputDecoration(labelText: 'Promo price'),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                ),
                TextField(
                  controller: regularController,
                  decoration: const InputDecoration(labelText: 'Regular price'),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                ),
                TextField(
                  controller: validToController,
                  decoration: const InputDecoration(
                    labelText: 'Valid until (YYYY-MM-DD)',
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
                'title': titleController.text.trim(),
                'product_name': productController.text.trim(),
                if (double.tryParse(priceController.text.trim()) != null)
                  'promo_price': double.parse(priceController.text.trim()),
                if (double.tryParse(regularController.text.trim()) != null)
                  'regular_price': double.parse(regularController.text.trim()),
                if (validToController.text.trim().isNotEmpty)
                  'valid_to': validToController.text.trim(),
              }),
              child: const Text('Save & approve'),
            ),
          ],
        ),
      );
      if (edits == null) return;
      await _reviewIngestedPromotion(item, 'approved', edits: edits);
    } finally {
      titleController.dispose();
      productController.dispose();
      priceController.dispose();
      regularController.dispose();
      validToController.dispose();
    }
  }

  Future<void> _runReview(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      await _load();
      if (mounted) _message('Review decision saved.');
    } on Exception {
      if (mounted) {
        _message('[MERCHANT-007] Could not save the review decision.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Merchant review'),
          actions: [
            IconButton(
              tooltip: 'Refresh review queue',
              onPressed: _loading || _busy ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: !_isAdmin
            ? const Center(
                child: Text('Administrator access is required.'),
              )
            : _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_error!, textAlign: TextAlign.center),
                            TextButton(
                              onPressed: _load,
                              child: const Text('Try again'),
                            ),
                          ],
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            Text(
                              'Store applications',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            if (_applications.isEmpty)
                              const ListTile(
                                title: Text('No store applications to review.'),
                              ),
                            for (final item in _applications)
                              Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item['business_name'] as String,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                      Text(
                                        '${item['store_name']}\n'
                                        'Chain: ${item['chain_name'] ?? 'Independent'}\n'
                                        '${item['store_address']}\n'
                                        '${item['latitude']}, ${item['longitude']}\n'
                                        '${item['contact_name']} · '
                                        '${item['contact_email']}',
                                      ),
                                      if (item['website_url'] != null)
                                        SelectableText(
                                          item['website_url'] as String,
                                        ),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: Wrap(
                                          spacing: 8,
                                          children: [
                                            TextButton(
                                              onPressed: _busy
                                                  ? null
                                                  : () => _reviewApplication(
                                                        item,
                                                      ),
                                              child: const Text('Review'),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            const SizedBox(height: 20),
                            Text(
                              'Promotion submissions',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            if (_offers.isEmpty)
                              const ListTile(
                                title: Text('No promotions to review.'),
                              ),
                            for (final item in _offers)
                              _OfferReviewCard(
                                item: item,
                                enabled: !_busy,
                                onDecision: (decision) =>
                                    _reviewOffer(item, decision),
                              ),
                            const SizedBox(height: 20),
                            Text(
                              'Retailer website offers',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const Text(
                              'These structured offers stay private until approved.',
                            ),
                            if (_retailerOffers.isEmpty)
                              const ListTile(
                                title: Text('No website offers to review.'),
                              ),
                            for (final item in _retailerOffers)
                              _RetailerOfferReviewCard(
                                item: item,
                                enabled: !_busy,
                                onDecision: (decision) =>
                                    _reviewRetailerOffer(item, decision),
                              ),
                            const SizedBox(height: 20),
                            Text(
                              'Ingested promotions review queue',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const Text(
                              'Low-confidence, missing-field, or user-reported offers pending moderation.',
                            ),
                            if (_ingestedReviews.isEmpty)
                              const ListTile(
                                title:
                                    Text('No ingested promotions to review.'),
                              ),
                            for (final item in _ingestedReviews)
                              _IngestedOfferReviewCard(
                                item: item,
                                enabled: !_busy,
                                onEditAndApprove: () =>
                                    _editAndApproveIngested(item),
                                onDecision: (decision) =>
                                    _reviewIngestedPromotion(item, decision),
                              ),
                          ],
                        ),
                      ),
      );
}

class _RetailerOfferReviewCard extends StatelessWidget {
  const _RetailerOfferReviewCard({
    required this.item,
    required this.enabled,
    required this.onDecision,
  });

  final Map<String, dynamic> item;
  final bool enabled;
  final ValueChanged<String> onDecision;

  @override
  Widget build(BuildContext context) {
    final chain = item['chains'] as Map<String, dynamic>? ?? const {};
    final store = item['stores'] as Map<String, dynamic>? ?? const {};
    final source = item['retailer_offer_sources'] as Map<String, dynamic>? ??
        const {};
    final currency = item['currency'] as String? ?? 'RON';
    final regularPrice = item['regular_price'];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item['title'] as String,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              '${item['product_name']} · ${item['category']} · '
              '${chain['name'] ?? 'Unknown retailer'}',
            ),
            Text('Store: ${store['name'] ?? 'All stores in this chain'}'),
            Text(
              'Price: $currency ${item['promo_price']}'
              '${regularPrice == null ? '' : ' (regular $currency $regularPrice)'}',
            ),
            if (item['discount_pct'] != null)
              Text('Discount: ${item['discount_pct']}%'),
            if (item['valid_to'] != null)
              Text('Valid until ${item['valid_to']}'),
            if (item['description'] != null)
              Text(item['description'] as String),
            SelectableText(item['source_url'] as String),
            if (source['website_url'] != null)
              Text('Verified retailer: ${source['website_url']}'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: enabled ? () => onDecision('rejected') : null,
                  child: const Text('Reject'),
                ),
                FilledButton(
                  onPressed: enabled ? () => onDecision('approved') : null,
                  child: const Text('Approve and publish'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _OfferReviewCard extends StatelessWidget {
  const _OfferReviewCard({
    required this.item,
    required this.enabled,
    required this.onDecision,
  });

  final Map<String, dynamic> item;
  final bool enabled;
  final ValueChanged<String> onDecision;

  @override
  Widget build(BuildContext context) {
    final merchant =
        item['merchant_applications'] as Map<String, dynamic>? ?? const {};
    final currency = item['currency'] as String? ?? 'RON';
    final price = item['promo_price'];
    final regularPrice = item['regular_price'];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item['title'] as String,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              '${item['product_name']} · ${item['category']} · '
              '${item['source_type']}',
            ),
            Text(
              'Store: ${merchant['store_name'] ?? merchant['business_name'] ?? 'Unknown'}',
            ),
            if (price != null)
              Text(
                'Price: $currency $price'
                '${regularPrice == null ? '' : ' (regular $currency $regularPrice)'}',
              ),
            if (item['valid_to'] != null)
              Text('Valid until ${item['valid_to']}'),
            if (item['description'] != null)
              Text(item['description'] as String),
            if (item['source_url'] != null)
              SelectableText(item['source_url'] as String),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: enabled ? () => onDecision('rejected') : null,
                  child: const Text('Reject'),
                ),
                FilledButton(
                  onPressed: enabled ? () => onDecision('approved') : null,
                  child: const Text('Approve and publish'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _IngestedOfferReviewCard extends StatelessWidget {
  const _IngestedOfferReviewCard({
    required this.item,
    required this.enabled,
    required this.onEditAndApprove,
    required this.onDecision,
  });

  final Map<String, dynamic> item;
  final bool enabled;
  final VoidCallback onEditAndApprove;
  final ValueChanged<String> onDecision;

  @override
  Widget build(BuildContext context) {
    final currency = item['currency'] as String? ?? 'RON';
    final regularPrice = item['regular_price'];
    final imageUrl = item['image_url'] as String?;
    final sourceUrl = item['source_url'] as String?;
    final confidence = item['confidence'];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (imageUrl != null && imageUrl.isNotEmpty) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.network(
                  PromotionCard.cdnThumbnailUrl(
                    imageUrl,
                    width: 480,
                    height: 280,
                  ),
                  height: 140,
                  width: double.infinity,
                  cacheWidth: 480,
                  filterQuality: FilterQuality.low,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) =>
                      const SizedBox.shrink(),
                ),
              ),
              const SizedBox(height: 10),
            ],
            Text(
              (item['title'] as String?) ?? 'Untitled promotion',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              '${item['product_name'] ?? ''} · '
              '${item['chain_name'] ?? 'Retailer'} · '
              '${item['source_type'] ?? 'flyer'}'
              '${confidence == null ? '' : ' (${((confidence as num) * 100).round()}% confidence)'}',
            ),
            if (item['promo_price'] != null)
              Text(
                'Price: $currency ${item['promo_price']}'
                '${regularPrice == null ? '' : ' (regular $currency $regularPrice)'}',
              ),
            if (item['valid_from'] != null || item['valid_to'] != null)
              Text(
                'Valid: ${item['valid_from'] ?? '—'} to ${item['valid_to'] ?? '—'}',
              ),
            if (sourceUrl != null && sourceUrl.isNotEmpty)
              SelectableText(sourceUrl),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: enabled ? () => onDecision('rejected') : null,
                  child: const Text('Reject'),
                ),
                OutlinedButton(
                  onPressed: enabled ? onEditAndApprove : null,
                  child: const Text('Edit & approve'),
                ),
                FilledButton(
                  onPressed: enabled ? () => onDecision('approved') : null,
                  child: const Text('Approve'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

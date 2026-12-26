import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth_session.dart';
import '../../core/config.dart';
import '../../core/providers.dart';
import '../../core/security.dart';
import 'open_street_map_address_lookup.dart';

const _categories = <String, String>{
  'groceries': 'Groceries',
  'pharmacy': 'Pharmacy',
  'electronics': 'Electronics',
  'home_diy': 'Home and DIY',
  'clothing': 'Clothing',
  'other': 'Other',
};

class MerchantScreen extends ConsumerStatefulWidget {
  const MerchantScreen({super.key});

  @override
  ConsumerState<MerchantScreen> createState() => _MerchantScreenState();
}

class _MerchantScreenState extends ConsumerState<MerchantScreen> {
  final _business = TextEditingController();
  final _contact = TextEditingController();
  final _email = TextEditingController();
  final _chainName = TextEditingController(text: 'Independent');
  final _website = TextEditingController();
  final _store = TextEditingController();
  final _address = TextEditingController();
  final _addressQuery = TextEditingController();
  final _latitude = TextEditingController();
  final _longitude = TextEditingController();
  final _title = TextEditingController();
  final _product = TextEditingController();
  final _brand = TextEditingController();
  final _description = TextEditingController();
  final _promoPrice = TextEditingController();
  final _regularPrice = TextEditingController();
  final _validTo = TextEditingController();
  final _sourceUrl = TextEditingController();
  String _storeCategory = 'groceries';
  String _offerCategory = 'groceries';
  String _offerSource = 'merchant';
  bool _busy = false;
  bool _loading = true;
  String? _loadError;
  Map<String, dynamic>? _application;
  List<Map<String, dynamic>> _submissions = const [];
  final _addressLookup = OpenStreetMapAddressLookup();
  List<StoreAddressCandidate> _addressCandidates = const [];
  bool _findingAddress = false;

  @override
  void initState() {
    super.initState();
    _email.text = ref.read(supabaseProvider).auth.currentUser?.email ?? '';
    _loadApplication();
  }

  @override
  void dispose() {
    for (final controller in [
      _business,
      _contact,
      _email,
      _chainName,
      _website,
      _store,
      _address,
      _addressQuery,
      _latitude,
      _longitude,
      _title,
      _product,
      _brand,
      _description,
      _promoPrice,
      _regularPrice,
      _validTo,
      _sourceUrl,
    ]) {
      controller.dispose();
    }
    _addressLookup.close();
    super.dispose();
  }

  Future<void> _searchStoreAddress() async {
    if (_addressQuery.text.trim().isEmpty) {
      _message('Enter a street address or city first.');
      return;
    }
    setState(() {
      _findingAddress = true;
      _addressCandidates = const [];
    });
    try {
      final candidates = await _addressLookup.search(_addressQuery.text);
      if (!mounted) return;
      setState(() => _addressCandidates = candidates);
      if (candidates.isEmpty) {
        _message('No matching address found. Enter the address manually.');
      }
    } on Exception {
      if (!mounted) return;
      _message(
        '[MERCHANT-008] Address lookup failed. Enter the address manually.',
      );
    } finally {
      if (mounted) setState(() => _findingAddress = false);
    }
  }

  void _selectStoreAddress(StoreAddressCandidate candidate) {
    _address.text = candidate.address;
    _latitude.text = candidate.latitude.toStringAsFixed(6);
    _longitude.text = candidate.longitude.toStringAsFixed(6);
    setState(() => _addressCandidates = const []);
  }

  Future<void> _loadApplication() async {
    final user = await ref.read(authSessionServiceProvider).currentUser();
    if (user == null || user.isAnonymous) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (_email.text.trim().isEmpty && (user.email?.isNotEmpty ?? false)) {
      _email.text = user.email!;
    }
    if (!user.isRemote) {
      try {
        final db = ref.read(appDatabaseProvider);
        final appRaw = await db.readPreference(
          '${AuthSessionService.localMerchantAppPrefix}${user.id}',
        );
        final offersRaw = await db.readPreference(
          '${AuthSessionService.localMerchantOffersPrefix}${user.id}',
        );
        Map<String, dynamic>? application;
        if (appRaw != null && appRaw.isNotEmpty) {
          application = Map<String, dynamic>.from(jsonDecode(appRaw) as Map);
        }
        final submissions = offersRaw == null || offersRaw.isEmpty
            ? <Map<String, dynamic>>[]
            : (jsonDecode(offersRaw) as List<dynamic>)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
        if (!mounted) return;
        setState(() {
          _application = application;
          _submissions = submissions;
          _loading = false;
          _loadError = null;
          if (application != null) {
            _business.text = (application['business_name'] as String?) ?? '';
            _contact.text = (application['contact_name'] as String?) ?? '';
            _email.text = (application['contact_email'] as String?) ?? '';
            _chainName.text =
                (application['chain_name'] as String?) ?? 'Independent';
            _website.text = (application['website_url'] as String?) ?? '';
            _store.text = (application['store_name'] as String?) ?? '';
            _address.text = (application['store_address'] as String?) ?? '';
            _latitude.text = (application['latitude'] as num?)?.toString() ?? '';
            _longitude.text =
                (application['longitude'] as num?)?.toString() ?? '';
            _storeCategory =
                (application['category'] as String?) ?? 'groceries';
            _offerCategory = _storeCategory;
          }
        });
      } on Exception {
        if (mounted) setState(() => _loading = false);
      }
      return;
    }
    try {
      final client = ref.read(supabaseProvider);
      final application = await client
          .from('merchant_applications')
          .select(
            'id, business_name, contact_name, contact_email, website_url, '
            'website_verified_at, store_name, store_address, category, status, '
            'store_id, review_note, latitude, longitude, chain_name',
          )
          .eq('owner_id', user.id)
          .maybeSingle();
      final submissions = application == null
          ? <Map<String, dynamic>>[]
          : await client
              .from('merchant_offer_submissions')
              .select(
                'id, title, product_name, source_type, status, review_note, '
                'created_at, promotion_id',
              )
              .eq('owner_id', user.id)
              .order('created_at', ascending: false)
              .limit(30);
      if (!mounted) return;
      setState(() {
        _application = application;
        _submissions = submissions.cast<Map<String, dynamic>>();
        _loading = false;
        _loadError = null;
        if (application != null) {
          _business.text = application['business_name'] as String;
          _contact.text = application['contact_name'] as String;
          _email.text = application['contact_email'] as String;
          _chainName.text = application['chain_name'] as String;
          _website.text = application['website_url'] as String? ?? '';
          _store.text = application['store_name'] as String;
          _address.text = application['store_address'] as String;
          _latitude.text = (application['latitude'] as num).toString();
          _longitude.text = (application['longitude'] as num).toString();
          _storeCategory = application['category'] as String;
          _offerCategory = _storeCategory;
        }
      });
    } on Exception {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError =
              '[MERCHANT-001] Merchant information could not be loaded.';
        });
      }
    }
  }

  bool _validHttpsUrl(String value) =>
      SafeUrl.parseExternalHttpsUri(value) != null;

  Future<void> _sendApplicationByEmail(Map<String, dynamic> application) async {
    final subject =
        'PromoMAPS Store Registration: ${application['store_name'] ?? application['business_name']}';
    final body = [
      'Business: ${application['business_name']}',
      'Store: ${application['store_name']}',
      'Chain: ${application['chain_name'] ?? 'Independent'}',
      'Category: ${application['category']}',
      'Address: ${application['store_address']}',
      'Coordinates: ${application['latitude']}, ${application['longitude']}',
      'Contact: ${application['contact_name']} (${application['contact_email']})',
      if ((application['website_url'] as String?)?.isNotEmpty == true)
        'Website: ${application['website_url']}',
    ].join('\n');
    final mailtoUri = Uri(
      scheme: 'mailto',
      path: AppConfig.supportEmail,
      queryParameters: {'subject': subject, 'body': body},
    );
    try {
      final opened =
          await launchUrl(mailtoUri, mode: LaunchMode.externalApplication);
      if (!opened) {
        await Clipboard.setData(ClipboardData(text: body));
        _message(
          'No email app found. Store details copied — email them to ${AppConfig.supportEmail}.',
        );
      }
    } on Exception {
      await Clipboard.setData(ClipboardData(text: body));
      _message(
        'Store details copied — email them to ${AppConfig.supportEmail}.',
      );
    }
  }

  Future<void> _useStoreLocation() async {
    setState(() => _busy = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _message('Turn on device location and try again.');
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _message(
            'Location permission is needed to place your store accurately.');
        return;
      }
      final position = await Geolocator.getCurrentPosition()
          .timeout(const Duration(seconds: 12));
      _latitude.text = position.latitude.toStringAsFixed(6);
      _longitude.text = position.longitude.toStringAsFixed(6);
    } on Exception {
      _message('[MERCHANT-002] Store location could not be read.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitApplication() async {
    final user = await ref.read(authSessionServiceProvider).currentUser();
    if (user == null || user.isAnonymous) {
      _message('Sign in with email before registering a store.');
      return;
    }
    final latitude = double.tryParse(_latitude.text.trim());
    final longitude = double.tryParse(_longitude.text.trim());
    final website = _website.text.trim();
    if (_business.text.trim().isEmpty ||
        _contact.text.trim().isEmpty ||
        !_email.text.trim().contains('@') ||
        _chainName.text.trim().isEmpty ||
        _chainName.text.trim().length > 200 ||
        _store.text.trim().isEmpty ||
        _address.text.trim().length < 5 ||
        latitude == null ||
        longitude == null ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180 ||
        (website.isNotEmpty && !_validHttpsUrl(website))) {
      _message(
        'Check the business details, full street address, coordinates, and HTTPS website.',
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final values = {
        'owner_id': user.id,
        'business_name': _business.text.trim(),
        'contact_name': _contact.text.trim(),
        'contact_email': _email.text.trim(),
        'chain_name': _chainName.text.trim(),
        'website_url': website.isEmpty ? null : website,
        'store_name': _store.text.trim(),
        'store_address': _address.text.trim(),
        'latitude': latitude,
        'longitude': longitude,
        'category': _storeCategory,
      };
      if (!user.isRemote) {
        final localApplication = <String, dynamic>{
          ...values,
          'id': 'local-app-${user.id}',
          'status': 'pending',
          'review_note':
              'Saved on your device. Tap "Send via email" below to verify and publish on PromoMAPS.',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        };
        await ref.read(appDatabaseProvider).writePreference(
              '${AuthSessionService.localMerchantAppPrefix}${user.id}',
              jsonEncode(localApplication),
            );
        if (!mounted) return;
        setState(() => _application = localApplication);
        _message(
          'Store application saved! Tap "Send via email" to submit it to PromoMAPS.',
        );
        return;
      }
      final result = await (_application?['status'] == 'rejected'
              ? ref
                  .read(supabaseProvider)
                  .from('merchant_applications')
                  .update({...values, 'status': 'pending'})
                  .eq('owner_id', user.id)
                  .eq('status', 'rejected')
              : ref
                  .read(supabaseProvider)
                  .from('merchant_applications')
                  .insert(values))
          .select(
            'id, business_name, contact_name, contact_email, website_url, '
            'website_verified_at, store_name, store_address, category, status, '
            'store_id, review_note, latitude, longitude, chain_name',
          )
          .single();
      if (!mounted) return;
      setState(() => _application = result);
      _message('Store application sent for review.');
    } on Exception {
      _message(
        '[MERCHANT-003] Store application could not be submitted. '
        'If you already applied, refresh this page.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitOffer() async {
    final application = _application;
    final user = await ref.read(authSessionServiceProvider).currentUser();
    if (application == null ||
        application['status'] != 'approved' ||
        user == null) {
      _message('Your store must be approved before submitting offers.');
      return;
    }
    final sourceUrl = _sourceUrl.text.trim();
    final promoPrice = double.tryParse(_promoPrice.text.trim());
    final regularPrice = double.tryParse(_regularPrice.text.trim());
    final validTo = _validTo.text.trim();
    final parsedValidTo = validTo.isEmpty ? null : DateTime.tryParse(validTo);
    if (_title.text.trim().isEmpty ||
        _product.text.trim().isEmpty ||
        _title.text.trim().length > 300 ||
        _product.text.trim().length > 300 ||
        (promoPrice != null && (!promoPrice.isFinite || promoPrice < 0)) ||
        (regularPrice != null &&
            (!regularPrice.isFinite || regularPrice < 0)) ||
        (promoPrice != null &&
            regularPrice != null &&
            promoPrice > regularPrice) ||
        (validTo.isNotEmpty &&
            (parsedValidTo == null ||
                parsedValidTo.toIso8601String().substring(0, 10) != validTo)) ||
        (_offerSource == 'website' && !_validHttpsUrl(sourceUrl)) ||
        (sourceUrl.isNotEmpty && !_validHttpsUrl(sourceUrl))) {
      _message(
          'Check the offer name, price, end date (YYYY-MM-DD), and source URL.');
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(supabaseProvider)
          .from('merchant_offer_submissions')
          .insert({
        'application_id': application['id'],
        'owner_id': user.id,
        'title': _title.text.trim(),
        'product_name': _product.text.trim(),
        'brand': _brand.text.trim().isEmpty ? null : _brand.text.trim(),
        'description':
            _description.text.trim().isEmpty ? null : _description.text.trim(),
        'category': _offerCategory,
        'promo_price': promoPrice,
        'regular_price': regularPrice,
        'currency': 'RON',
        'valid_to': validTo.isEmpty ? null : validTo,
        'source_type': _offerSource,
        'source_url': sourceUrl.isEmpty ? null : sourceUrl,
      });
      if (!mounted) return;
      _title.clear();
      _product.clear();
      _brand.clear();
      _description.clear();
      _promoPrice.clear();
      _regularPrice.clear();
      _validTo.clear();
      _sourceUrl.clear();
      await _loadApplication();
      _message('Offer sent for review. It will go live after approval.');
    } on Exception {
      _message('[MERCHANT-004] Offer could not be submitted.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importWebsiteOffers() async {
    final application = _application;
    final pageUrl = _sourceUrl.text.trim();
    if (application?['website_verified_at'] == null ||
        !_validHttpsUrl(pageUrl)) {
      _message('Enter a page on your verified website using HTTPS.');
      return;
    }
    final pageHost = Uri.parse(pageUrl).host.toLowerCase();
    final siteHost =
        Uri.parse(application!['website_url'] as String).host.toLowerCase();
    if (pageHost != siteHost) {
      _message('The page must use your verified website domain.');
      return;
    }
    setState(() => _busy = true);
    try {
      final response = await ref.read(supabaseProvider).functions.invoke(
        'import-merchant-offers',
        body: {'url': pageUrl},
      );
      if (!mounted) return;
      final data = response.data;
      final imported = data is Map ? data['imported'] : null;
      _sourceUrl.clear();
      await _loadApplication();
      _message(
        imported is int
            ? '$imported website offer(s) queued for review.'
            : data is Map
                ? data['message'] as String? ?? 'No offers were imported.'
                : 'No offers were imported.',
      );
    } on FunctionException catch (error) {
      _message(
        '[MERCHANT-005] Website import failed (${error.status}). '
        'Check the page and try again.',
      );
    } on Exception {
      _message('[MERCHANT-005] Website import failed. Try again later.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    TextInputType? keyboardType,
    int maxLines = 1,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: controller,
          keyboardType: keyboardType,
          maxLines: maxLines,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  Widget _categoryPicker({
    required String value,
    required String label,
    required ValueChanged<String> onChanged,
  }) =>
      DropdownButtonFormField<String>(
        initialValue: value,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        items: _categories.entries
            .map((entry) => DropdownMenuItem(
                  value: entry.key,
                  child: Text(entry.value),
                ))
            .toList(),
        onChanged: (next) {
          if (next != null) onChanged(next);
        },
      );

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(appUserProvider).valueOrNull;
    if (user == null || user.isAnonymous) {
      return Scaffold(
        appBar: AppBar(title: const Text('For local stores')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.storefront_outlined, size: 48),
                const SizedBox(height: 12),
                const Text(
                  'Sign in with email to register your store and submit promotions.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () async {
                    await context.push('/account');
                    await _loadApplication();
                  },
                  child: const Text('Sign in with email'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Merchant offers')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_loadError!, textAlign: TextAlign.center),
                      TextButton(
                        onPressed: _loadApplication,
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    const Text(
                      'Submit store promotions for review. Approved offers '
                      'appear on the map with your store address and directions.',
                    ),
                    const SizedBox(height: 16),
                    if (_application == null ||
                        _application!['status'] == 'rejected') ...[
                      Text(
                        _application == null
                            ? 'Register your store'
                            : 'Update your store application',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 12),
                      _field(_business, 'Business name'),
                      _field(_contact, 'Contact name'),
                      _field(
                        _email,
                        'Contact email',
                        keyboardType: TextInputType.emailAddress,
                      ),
                      _field(
                        _chainName,
                        'Store chain or brand',
                        hint: 'Independent for an independent store',
                      ),
                      _field(
                        _website,
                        'Business website (optional)',
                        hint: 'https://example.com',
                        keyboardType: TextInputType.url,
                      ),
                      _field(_store, 'Store name'),
                      _field(
                        _address,
                        'Full street address',
                        hint: 'Number, street, city, postcode, country',
                      ),
                      _field(
                        _addressQuery,
                        'Find address (OpenStreetMap)',
                        hint: 'Search for a street address',
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy || _findingAddress
                            ? null
                            : _searchStoreAddress,
                        icon: _findingAddress
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.search),
                        label: Text(
                          _findingAddress ? 'Searching…' : 'Find address',
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.only(top: 4, bottom: 8),
                        child: Text(
                          'Address results © OpenStreetMap contributors. '
                          'Choose a result, then verify the pin at the store.',
                        ),
                      ),
                      for (final candidate in _addressCandidates)
                        Card(
                          child: ListTile(
                            title: Text(candidate.address),
                            subtitle: Text(
                              '${candidate.latitude.toStringAsFixed(6)}, '
                              '${candidate.longitude.toStringAsFixed(6)}',
                            ),
                            onTap: () => _selectStoreAddress(candidate),
                          ),
                        ),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _useStoreLocation,
                        icon: const Icon(Icons.my_location),
                        label: const Text('Use current location at the store'),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _field(
                              _latitude,
                              'Latitude',
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                                signed: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _field(
                              _longitude,
                              'Longitude',
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                                signed: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      _categoryPicker(
                        value: _storeCategory,
                        label: 'Store category',
                        onChanged: (value) =>
                            setState(() => _storeCategory = value),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _busy ? null : _submitApplication,
                        child: Text(
                          _busy ? 'Submitting…' : 'Submit store for review',
                        ),
                      ),
                      if (_application?['review_note'] != null)
                        Text('Review note: ${_application!['review_note']}'),
                    ] else ...[
                      Card(
                        child: ListTile(
                          leading: Icon(
                            _application!['status'] == 'approved'
                                ? Icons.verified_outlined
                                : Icons.hourglass_top,
                          ),
                          title: Text(
                            _application!['status'] == 'approved'
                                ? _application!['store_name'] as String
                                : 'Store application under review',
                          ),
                          subtitle: Text(
                            '${_application!['store_address']}'
                            '${_application!['review_note'] == null ? '' : '\n${_application!['review_note']}'}',
                          ),
                        ),
                      ),
                      if (!user.isRemote &&
                          _application!['status'] == 'pending') ...[
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _sendApplicationByEmail(_application!),
                          icon: const Icon(Icons.email_outlined),
                          label: const Text('Send via email to PromoMAPS'),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                    _application = {
                                      ..._application!,
                                      'status': 'rejected',
                                    };
                                  }),
                          child: const Text('Edit application details'),
                        ),
                      ],
                      if (_application!['status'] == 'approved') ...[
                        const SizedBox(height: 20),
                        Text(
                          'Submit a promotion',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 12),
                        _field(_title, 'Offer headline'),
                        _field(_product, 'Product or service'),
                        _field(_brand, 'Brand (optional)'),
                        _field(
                          _description,
                          'Offer details (optional)',
                          maxLines: 3,
                        ),
                        _categoryPicker(
                          value: _offerCategory,
                          label: 'Offer category',
                          onChanged: (value) =>
                              setState(() => _offerCategory = value),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _field(
                                _promoPrice,
                                'Promo price (RON)',
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _field(
                                _regularPrice,
                                'Regular price (optional)',
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        _field(
                          _validTo,
                          'Valid until (optional)',
                          hint: 'YYYY-MM-DD',
                        ),
                        DropdownButtonFormField<String>(
                          initialValue: _offerSource,
                          decoration: const InputDecoration(
                            labelText: 'Offer source',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'merchant',
                              child: Text('Submitted by my store'),
                            ),
                            DropdownMenuItem(
                              value: 'website',
                              child: Text('Offer on my website'),
                            ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _offerSource = value);
                            }
                          },
                        ),
                        const SizedBox(height: 12),
                        _field(
                          _sourceUrl,
                          _offerSource == 'website'
                              ? 'Offer page URL (HTTPS)'
                              : 'Offer source URL (optional)',
                          keyboardType: TextInputType.url,
                        ),
                        if (_offerSource == 'website') ...[
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _importWebsiteOffers,
                            icon: const Icon(Icons.travel_explore_outlined),
                            label: const Text(
                              'Import offers from this website page',
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                              'Imports Product/Offer structured data only from '
                              'your staff-verified website. Imported offers '
                              'remain private until reviewed.',
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _busy ? null : _submitOffer,
                          child: Text(
                            _busy ? 'Submitting…' : 'Submit offer for review',
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          'Your submissions',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        for (final item in _submissions)
                          Card(
                            child: ListTile(
                              leading: Icon(
                                item['status'] == 'approved'
                                    ? Icons.check_circle_outline
                                    : item['status'] == 'rejected'
                                        ? Icons.cancel_outlined
                                        : Icons.hourglass_top,
                              ),
                              title: Text(item['title'] as String),
                              subtitle: Text(
                                '${item['product_name']} · '
                                '${item['source_type']} · ${item['status']}'
                                '${item['review_note'] == null ? '' : '\n${item['review_note']}'}',
                              ),
                            ),
                          ),
                      ],
                    ],
                  ],
                ),
    );
  }
}

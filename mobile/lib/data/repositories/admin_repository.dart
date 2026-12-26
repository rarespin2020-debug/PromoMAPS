import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config.dart';
import '../../core/security.dart';
import '../local/app_database.dart';
import '../models/promotion.dart';

class AdminStatus {
  const AdminStatus({
    required this.isAdmin,
    required this.isPrimaryAdmin,
    this.email,
  });

  final bool isAdmin;
  final bool isPrimaryAdmin;
  final String? email;

  static const none = AdminStatus(isAdmin: false, isPrimaryAdmin: false);
}

class AdminRepository {
  AdminRepository(this._client, this._database);

  final SupabaseClient _client;
  final AppDatabase _database;

  static const _localAdminsKey = 'admin_extra_emails_json';
  static const _localAuditKey = 'admin_local_audit_json';
  static const _localDisabledChainsKey = 'admin_disabled_chains_json';
  static const _localChainAffiliatesKey = 'admin_chain_affiliates_json';

  String? get currentUserEmail {
    final email = _client.auth.currentUser?.email?.trim().toLowerCase();
    if (email != null && email.isNotEmpty) return email;
    return null;
  }

  String get _primaryEmail => AppConfig.primaryAdminEmail.trim().toLowerCase();

  Future<AdminStatus> checkAdminStatus() async {
    final user = _client.auth.currentUser;
    final email = currentUserEmail;
    final hasJwtAdmin = user?.appMetadata['role'] == 'admin';

    if (AppConfig.hasRemoteBackend) {
      try {
        final raw = await _client.rpc('my_admin_status');
        if (raw is Map) {
          final isAdmin = (raw['is_admin'] as bool?) ?? false;
          final isPrimary = (raw['is_primary_admin'] as bool?) ?? false;
          final rpcEmail = (raw['email'] as String?) ?? email;
          if (isAdmin || isPrimary) {
            return AdminStatus(
              isAdmin: true,
              isPrimaryAdmin: isPrimary,
              email: rpcEmail,
            );
          }
        }
      } on Exception {
        // Offline or unconfigured Supabase: evaluate against primary + local admin emails.
      }
    }

    if (email != null && _primaryEmail.isNotEmpty && email == _primaryEmail) {
      return AdminStatus(
        isAdmin: true,
        isPrimaryAdmin: true,
        email: email,
      );
    }

    if (email != null) {
      final localAdmins = await _readLocalExtraAdmins();
      if (localAdmins.contains(email)) {
        return AdminStatus(
          isAdmin: true,
          isPrimaryAdmin: false,
          email: email,
        );
      }
    }

    if (hasJwtAdmin) {
      return AdminStatus(
        isAdmin: true,
        isPrimaryAdmin: false,
        email: email,
      );
    }

    return AdminStatus(isAdmin: false, isPrimaryAdmin: false, email: email);
  }

  Future<Map<String, int>> getDashboardStats() async {
    if (AppConfig.hasRemoteBackend) {
      try {
        final raw = await _client.rpc('admin_get_dashboard_stats');
        if (raw is Map) {
          return raw.map(
            (key, value) => MapEntry(key.toString(), (value as num?)?.toInt() ?? 0),
          );
        }
      } on Exception {
        // Fall back to local Drift cache stats.
      }
    }

    final cached = (await _database.readCachedPromotions())
        .map(Promotion.fromCache)
        .toList();
    final disabledChains = await _readLocalDisabledChains();
    final chainIds = cached.map((p) => p.chainId).whereType<String>().toSet();
    final extraAdmins = await _readLocalExtraAdmins();
    return {
      'active_promotions': cached.where((p) => !p.isHidden).length,
      'hidden_promotions': cached.where((p) => p.isHidden).length,
      'featured_promotions':
          cached.where((p) => p.isFeatured && !p.isHidden).length,
      'review_queue': 0,
      'affiliate_promotions': cached.where((p) => p.hasAffiliateLink).length,
      'enabled_chains':
          chainIds.where((id) => !disabledChains.contains(id)).length,
      'disabled_chains':
          chainIds.where((id) => disabledChains.contains(id)).length,
      'open_reports': 0,
      'demand_areas': 0,
      'admin_count': (_primaryEmail.isNotEmpty ? 1 : 0) + extraAdmins.length,
    };
  }

  Future<List<Map<String, dynamic>>> listPromotions({
    String search = '',
    String? status,
  }) async {
    if (AppConfig.hasRemoteBackend) {
      try {
        final rows = await _client.rpc(
          'admin_list_promotions',
          params: {
            'p_search': search.trim().isEmpty ? null : search.trim(),
            'p_status': (status == null || status == 'all') ? null : status,
            'p_limit': 80,
          },
        ) as List<dynamic>;
        return rows
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList(growable: false);
      } on Exception {
        // Fall back to local Drift cache.
      }
    }
    final cached = (await _database.readCachedPromotions())
        .map(Promotion.fromCache)
        .toList();
    final query = search.trim().toLowerCase();
    return cached
        .where((p) {
          if (status == 'hidden' && !p.isHidden) return false;
          if (status == 'active' && p.isHidden) return false;
          if (status == 'featured' && !p.isFeatured) return false;
          if (status == 'affiliate' && !p.hasAffiliateLink) return false;
          if (query.isNotEmpty) {
            final hay =
                '${p.title} ${p.product ?? ''} ${p.chainName ?? ''} ${p.storeName ?? ''}'
                    .toLowerCase();
            if (!hay.contains(query)) return false;
          }
          return true;
        })
        .map((p) => {
              'id': p.id,
              'title': p.title,
              'product_name': p.product ?? p.title,
              'chain_id': p.chainId,
              'chain_name': p.chainName ?? 'Retailer',
              'store_name': p.storeName ?? p.chainName ?? 'Store',
              'promo_price': p.promoPrice,
              'regular_price': p.regularPrice,
              'currency': p.currency ?? 'RON',
              'discount_pct': p.discountPercent,
              'status': p.isHidden ? 'hidden' : 'active',
              'is_hidden': p.isHidden,
              'is_featured': p.isFeatured,
              'source_url': p.sourceUrl,
              'affiliate_url': p.affiliateUrl,
              'affiliate_network': p.affiliateNetwork,
              'valid_to': p.validTo?.toIso8601String().split('T').first,
            })
        .toList(growable: false);
  }

  Future<void> setPromotionVisibility({
    required String promotionId,
    bool? isHidden,
    String? status,
    bool? isFeatured,
    String? adminNote,
  }) async {
    if (AppConfig.hasRemoteBackend) {
      try {
        await _client.rpc(
          'admin_set_promotion_visibility',
          params: {
            'p_promotion_id': promotionId,
            'p_is_hidden': isHidden,
            'p_status': status,
            'p_is_featured': isFeatured,
            'p_admin_note': adminNote,
          },
        );
      } on Exception {
        // Apply locally to Drift cache so offline testing reflects visibility changes immediately.
      }
    }
    await _updateLocalPromotion(
      promotionId,
      isHidden: isHidden,
      isFeatured: isFeatured,
    );
    await _appendLocalAudit(
      action: isHidden == true
          ? 'hide_promotion'
          : isHidden == false
              ? 'show_promotion'
              : 'update_promotion',
      targetType: 'promotion',
      targetId: promotionId,
      details: {
        if (isHidden != null) 'is_hidden': isHidden,
        if (isFeatured != null) 'is_featured': isFeatured,
        if (status != null) 'status': status,
      },
    );
  }

  Future<void> setPromotionAffiliate({
    required String promotionId,
    String? affiliateUrl,
    String? affiliateNetwork,
  }) async {
    final cleanedUrl = affiliateUrl?.trim();
    if (cleanedUrl != null &&
        cleanedUrl.isNotEmpty &&
        SafeUrl.parseExternalHttpsUri(cleanedUrl) == null) {
      throw const FormatException(
        'Affiliate URL must be a valid public https:// link.',
      );
    }
    final cleanedNetwork = affiliateNetwork?.trim();
    if (AppConfig.hasRemoteBackend) {
      try {
        await _client.rpc(
          'admin_set_promotion_affiliate',
          params: {
            'p_promotion_id': promotionId,
            'p_affiliate_url': (cleanedUrl == null || cleanedUrl.isEmpty)
                ? null
                : cleanedUrl,
            'p_affiliate_network':
                (cleanedNetwork == null || cleanedNetwork.isEmpty)
                    ? null
                    : cleanedNetwork,
          },
        );
      } on Exception {
        // Fall back to local Drift cache update.
      }
    }
    await _updateLocalPromotion(
      promotionId,
      affiliateUrl: cleanedUrl ?? '',
      affiliateNetwork: cleanedNetwork ?? '',
    );
    await _appendLocalAudit(
      action: 'set_promotion_affiliate',
      targetType: 'promotion',
      targetId: promotionId,
      details: {
        'affiliate_url': cleanedUrl,
        'affiliate_network': cleanedNetwork,
      },
    );
  }

  Future<List<Map<String, dynamic>>> listChains() async {
    if (AppConfig.hasRemoteBackend) {
      try {
        final rows = await _client.rpc('admin_list_chains') as List<dynamic>;
        return rows
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList(growable: false);
      } on Exception {
        // Fall through to local cache.
      }
    }
    final cached = (await _database.readCachedPromotions())
        .map(Promotion.fromCache)
        .toList();
    final disabled = await _readLocalDisabledChains();
    final affiliates = await _readLocalChainAffiliates();
    final byId = <String, Map<String, dynamic>>{};
    for (final p in cached) {
      final id = p.chainId;
      final name = p.chainName;
      if (id == null || name == null) continue;
      final existing = byId.putIfAbsent(
        id,
        () => {
          'id': id,
          'name': name,
          'enabled': !disabled.contains(id),
          'affiliate_url_template': affiliates[id]?['template'],
          'affiliate_network': affiliates[id]?['network'],
          'store_count': 0,
          'active_promo_count': 0,
        },
      );
      if (!p.isHidden) {
        existing['active_promo_count'] =
            (existing['active_promo_count'] as int) + 1;
      }
    }
    final list = byId.values.toList();
    list.sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
    return list;
  }

  Future<void> updateChain({
    required String chainId,
    bool? enabled,
    String? affiliateUrlTemplate,
    String? affiliateNetwork,
  }) async {
    final cleanedTpl = affiliateUrlTemplate?.trim();
    if (cleanedTpl != null &&
        cleanedTpl.isNotEmpty &&
        SafeUrl.parseExternalHttpsUri(
              cleanedTpl.replaceAll('{url}', 'https%3A%2F%2Fexample.com'),
            ) ==
            null) {
      throw const FormatException(
        'Affiliate URL template must be a valid public https:// link.',
      );
    }
    if (AppConfig.hasRemoteBackend) {
      try {
        await _client.rpc(
          'admin_update_chain',
          params: {
            'p_chain_id': chainId,
            'p_enabled': enabled,
            'p_affiliate_url_template': affiliateUrlTemplate,
            'p_affiliate_network': affiliateNetwork,
          },
        );
      } on Exception {
        // Update local fallback state.
      }
    }

    if (enabled != null) {
      final disabled = await _readLocalDisabledChains();
      if (enabled) {
        disabled.remove(chainId);
      } else {
        disabled.add(chainId);
      }
      await _database.writePreference(
        _localDisabledChainsKey,
        jsonEncode(disabled.toList()),
      );
      // Hide/unhide local cached promotions for this chain.
      final rows = await _database.readCachedPromotions();
      final updated = rows.map((row) {
        final p = Promotion.fromCache(row);
        if (p.chainId != chainId) return row;
        return Promotion(
          id: p.id,
          title: p.title,
          createdAt: p.createdAt,
          description: p.description,
          product: p.product,
          discount: p.discount,
          validFrom: p.validFrom,
          validTo: p.validTo,
          terms: p.terms,
          latitude: p.latitude,
          longitude: p.longitude,
          sourceUrl: p.sourceUrl,
          brand: p.brand,
          category: p.category,
          imageUrl: p.imageUrl,
          promoPrice: p.promoPrice,
          regularPrice: p.regularPrice,
          currency: p.currency,
          discountPercent: p.discountPercent,
          sourceType: p.sourceType,
          lastVerifiedAt: p.lastVerifiedAt,
          chainId: p.chainId,
          chainName: p.chainName,
          storeId: p.storeId,
          storeName: p.storeName,
          storeAddress: p.storeAddress,
          openingHours: p.openingHours,
          channel: p.channel,
          scope: p.scope,
          checkStoreAvailability: p.checkStoreAvailability,
          distanceMeters: p.distanceMeters,
          score: p.score,
          affiliateUrl: p.affiliateUrl,
          affiliateNetwork: p.affiliateNetwork,
          isFeatured: p.isFeatured,
          isHidden: !enabled,
        ).toCacheRow();
      }).toList(growable: false);
      await _database.cachePromotions(updated);
    }

    if (affiliateUrlTemplate != null || affiliateNetwork != null) {
      final map = await _readLocalChainAffiliates();
      map[chainId] = {
        'template': (cleanedTpl == null || cleanedTpl.isEmpty) ? null : cleanedTpl,
        'network': affiliateNetwork?.trim(),
      };
      await _database.writePreference(_localChainAffiliatesKey, jsonEncode(map));
    }

    await _appendLocalAudit(
      action: 'update_chain',
      targetType: 'chain',
      targetId: chainId,
      details: {
        if (enabled != null) 'enabled': enabled,
        if (cleanedTpl != null) 'affiliate_url_template': cleanedTpl,
      },
    );
  }

  Future<List<Map<String, dynamic>>> listAdmins() async {
    if (AppConfig.hasRemoteBackend) {
      try {
        final rows = await _client.rpc('admin_list_admins') as List<dynamic>;
        return rows
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList(growable: false);
      } on Exception {
        // Fall through to local admin list.
      }
    }
    final extra = await _readLocalExtraAdmins();
    return [
      if (_primaryEmail.isNotEmpty)
        {
          'email': _primaryEmail,
          'role': 'primary_admin',
          'added_by': 'system',
        },
      for (final email in extra)
        {
          'email': email,
          'role': 'admin',
          'added_by': _primaryEmail.isNotEmpty ? _primaryEmail : 'admin',
        },
    ];
  }

  Future<void> addAdmin(String email) async {
    final normalized = email.trim().toLowerCase();
    if (!normalized.contains('@') || normalized.length > 254) {
      throw const FormatException('Enter a valid email address.');
    }
    var updatedRemotely = false;
    if (AppConfig.hasRemoteBackend) {
      try {
        await _client.rpc('admin_add_admin', params: {'p_email': normalized});
        updatedRemotely = true;
      } on Exception {
        // Fall through to local persistence.
      }
    }
    if (!updatedRemotely) {
      final extra = await _readLocalExtraAdmins();
      if (normalized != _primaryEmail) {
        extra.add(normalized);
        await _database.writePreference(
          _localAdminsKey,
          jsonEncode(extra.toList()),
        );
      }
    }
    await _appendLocalAudit(
      action: 'add_admin',
      targetType: 'admin_user',
      targetId: normalized,
      details: const {},
    );
  }

  Future<void> removeAdmin(String email) async {
    final normalized = email.trim().toLowerCase();
    if (normalized == _primaryEmail) {
      throw const FormatException('Primary administrator cannot be removed.');
    }
    var updatedRemotely = false;
    if (AppConfig.hasRemoteBackend) {
      try {
        await _client.rpc('admin_remove_admin', params: {'p_email': normalized});
        updatedRemotely = true;
      } on Exception {
        // Fall through to local persistence.
      }
    }
    if (!updatedRemotely) {
      final extra = await _readLocalExtraAdmins();
      extra.remove(normalized);
      await _database.writePreference(
        _localAdminsKey,
        jsonEncode(extra.toList()),
      );
    }
    await _appendLocalAudit(
      action: 'remove_admin',
      targetType: 'admin_user',
      targetId: normalized,
      details: const {},
    );
  }

  Future<List<Map<String, dynamic>>> listAuditLog() async {
    if (AppConfig.hasRemoteBackend) {
      try {
        final rows = await _client.rpc(
          'admin_list_audit_log',
          params: {'p_limit': 50},
        ) as List<dynamic>;
        return rows
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList(growable: false);
      } on Exception {
        // Fall through to local audit log.
      }
    }
    final raw = await _database.readPreference(_localAuditKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(growable: false);
    } on Exception {
      return const [];
    }
  }

  Future<void> _updateLocalPromotion(
    String promotionId, {
    bool? isHidden,
    bool? isFeatured,
    String? affiliateUrl,
    String? affiliateNetwork,
  }) async {
    final rows = await _database.readCachedPromotions();
    var changed = false;
    final updated = rows.map((row) {
      final p = Promotion.fromCache(row);
      if (p.id != promotionId) return row;
      changed = true;
      return Promotion(
        id: p.id,
        title: p.title,
        createdAt: p.createdAt,
        description: p.description,
        product: p.product,
        discount: p.discount,
        validFrom: p.validFrom,
        validTo: p.validTo,
        terms: p.terms,
        latitude: p.latitude,
        longitude: p.longitude,
        sourceUrl: p.sourceUrl,
        brand: p.brand,
        category: p.category,
        imageUrl: p.imageUrl,
        promoPrice: p.promoPrice,
        regularPrice: p.regularPrice,
        currency: p.currency,
        discountPercent: p.discountPercent,
        sourceType: p.sourceType,
        lastVerifiedAt: p.lastVerifiedAt,
        chainId: p.chainId,
        chainName: p.chainName,
        storeId: p.storeId,
        storeName: p.storeName,
        storeAddress: p.storeAddress,
        openingHours: p.openingHours,
        channel: p.channel,
        scope: p.scope,
        checkStoreAvailability: p.checkStoreAvailability,
        distanceMeters: p.distanceMeters,
        score: p.score,
        affiliateUrl: affiliateUrl == null
            ? p.affiliateUrl
            : (affiliateUrl.isEmpty ? null : affiliateUrl),
        affiliateNetwork: affiliateNetwork == null
            ? p.affiliateNetwork
            : (affiliateNetwork.isEmpty ? null : affiliateNetwork),
        isFeatured: isFeatured ?? p.isFeatured,
        isHidden: isHidden ?? p.isHidden,
      ).toCacheRow();
    }).toList(growable: false);
    if (changed) {
      await _database.cachePromotions(updated);
    }
  }

  Future<Set<String>> _readLocalExtraAdmins() async {
    final raw = await _database.readPreference(_localAdminsKey);
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toSet();
    } on Exception {
      return <String>{};
    }
  }

  Future<Set<String>> _readLocalDisabledChains() async {
    final raw = await _database.readPreference(_localDisabledChainsKey);
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => e.toString())
          .toSet();
    } on Exception {
      return <String>{};
    }
  }

  Future<Map<String, Map<String, dynamic>>> _readLocalChainAffiliates() async {
    final raw = await _database.readPreference(_localChainAffiliatesKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map(
        (key, value) => MapEntry(key, Map<String, dynamic>.from(value as Map)),
      );
    } on Exception {
      return {};
    }
  }

  Future<void> _appendLocalAudit({
    required String action,
    required String targetType,
    required String targetId,
    required Map<String, dynamic> details,
  }) async {
    final existing = await listAuditLog();
    final entry = <String, dynamic>{
      'actor_email': currentUserEmail ?? _primaryEmail,
      'action': action,
      'target_type': targetType,
      'target_id': targetId,
      'details': details,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    final next = [entry, ...existing.take(49)];
    await _database.writePreference(_localAuditKey, jsonEncode(next));
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config.dart';

/// Displays required third-party map, imagery, font, and store data attribution.
class AboutAttributionScreen extends StatelessWidget {
  const AboutAttributionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('About & data attribution')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.asset(
                      'assets/promomap_logo.png',
                      width: 56,
                      height: 56,
                      fit: BoxFit.cover,
                      semanticLabel: 'PromoMAPS official logo',
                      errorBuilder: (_, __, ___) => const Icon(
                        Icons.local_offer_outlined,
                        size: 40,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('PromoMAPS', style: textTheme.titleLarge),
                        const SizedBox(height: 2),
                        Text(
                          'v${AppConfig.appVersion} · Verified local store discounts',
                          style: textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          _CreditCard(
            title: 'OpenStreetMap Contributors',
            licence: 'Open Database License (ODbL 1.0)',
            body: 'PromoMAPS uses store POIs, addresses, opening hours, and base '
                'map vector features derived from OpenStreetMap.',
            linkLabel: 'View OpenStreetMap copyright',
            linkUri: Uri.https('www.openstreetmap.org', '/copyright'),
            textTheme: textTheme,
          ),
          _CreditCard(
            title: 'OpenFreeMap & MapLibre GL',
            licence: 'OpenFreeMap Positron/Dark · BSD-3-Clause (MapLibre)',
            body: 'Street vector map tiles and styling are served via '
                'OpenFreeMap and rendered natively using MapLibre GL.',
            linkLabel: 'OpenFreeMap documentation',
            linkUri: Uri.https('openfreemap.org', '/'),
            textTheme: textTheme,
          ),
          _CreditCard(
            title: 'Esri World Imagery (Satellite View)',
            licence: 'Esri, Vantor, Earthstar Geographics, GIS User Community',
            body: 'Optional aerial satellite imagery layer when toggled to '
                'Satellite map mode.',
            linkLabel: 'Esri attribution guidelines',
            linkUri: Uri.https(
              'www.esri.com',
              '/en-us/legal/terms/full-master-agreement',
            ),
            textTheme: textTheme,
          ),
          _CreditCard(
            title: 'Public Retailer Catalog & Offer Sources',
            licence: 'Independent informational aggregation · Non-affiliated',
            body: 'Promotional prices and validity windows are indexed from '
                'publicly accessible offer pages of Kaufland, Lidl, Auchan, '
                'Carrefour (Hypermarket & Market), and Penny in Romania in '
                'compliance with robots.txt, with direct links back to each '
                'retailer. All trademarks belong to their respective owners.',
            textTheme: textTheme,
          ),
          _CreditCard(
            title: 'Fonts & Icons',
            licence: 'Material Symbols & Platform System UI Fonts (Apache-2.0)',
            body: 'PromoMAPS uses standard Flutter Material Icons, Cupertino '
                'Icons (MIT), and platform system typography with no external '
                'tracking font CDNs.',
            textTheme: textTheme,
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.policy_outlined),
              title: const Text('Third-party dependency licences'),
              subtitle: const Text(
                'Inspect packages and review flagged copyleft licences',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/licences'),
            ),
          ),
        ],
      ),
    );
  }
}

class _CreditCard extends StatelessWidget {
  const _CreditCard({
    required this.title,
    required this.licence,
    required this.body,
    required this.textTheme,
    this.linkLabel,
    this.linkUri,
  });

  final String title;
  final String licence;
  final String body;
  final TextTheme textTheme;
  final String? linkLabel;
  final Uri? linkUri;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: textTheme.titleMedium),
              const SizedBox(height: 2),
              Text(
                licence,
                style: textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const SizedBox(height: 8),
              Text(body, style: textTheme.bodyMedium),
              if (linkUri != null && linkLabel != null) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () async {
                    try {
                      final opened = await launchUrl(
                        linkUri!,
                        mode: LaunchMode.externalApplication,
                      );
                      if (!opened && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              '[APP-010] Could not open the attribution link.',
                            ),
                          ),
                        );
                      }
                    } on Exception {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              '[APP-010] Could not open the attribution link.',
                            ),
                          ),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: Text(linkLabel!),
                ),
              ],
            ],
          ),
        ),
      );
}

class _PackageLicenceGroup {
  _PackageLicenceGroup({
    required this.packageName,
    required this.isRestrictiveCopyleft,
    required this.matchedKeyword,
    required this.texts,
  });

  final String packageName;
  final bool isRestrictiveCopyleft;
  final String? matchedKeyword;
  final List<String> texts;
}

/// Evaluates licence text for strong/weak copyleft licences needing legal review.
String? detectRestrictiveLicenceKeyword(String text) {
  final lower = text.toLowerCase();
  if (RegExp(r'\baffero\s+general\s+public|\bagpl\b').hasMatch(lower)) {
    return 'AGPL';
  }
  if (RegExp(r'\bgnu\s+general\s+public\s+license|\bgplv?[23]?\b')
          .hasMatch(lower) &&
      !lower.contains('classpath exception') &&
      !lower.contains('lesser')) {
    return 'GPL';
  }
  if (RegExp(r'\bgnu\s+lesser\s+general\s+public|\blgpl\b').hasMatch(lower)) {
    return 'LGPL';
  }
  if (RegExp(r'\bmozilla\s+public\s+license|\bmpl[-\s]?2\.0\b')
      .hasMatch(lower)) {
    return 'MPL-2.0';
  }
  if (RegExp(r'\beupl\b').hasMatch(lower)) {
    return 'EUPL';
  }
  return null;
}

/// Scans [LicenseRegistry] dependencies, summarizes packages, and pins any
/// restrictive/copyleft licences at the top for counsel review.
class ThirdPartyLicencesScreen extends StatefulWidget {
  const ThirdPartyLicencesScreen({super.key});

  @override
  State<ThirdPartyLicencesScreen> createState() =>
      _ThirdPartyLicencesScreenState();
}

class _ThirdPartyLicencesScreenState extends State<ThirdPartyLicencesScreen> {
  late final Future<List<_PackageLicenceGroup>> _groupsFuture = _loadGroups();

  Future<List<_PackageLicenceGroup>> _loadGroups() async {
    final byPackage = <String, List<String>>{};
    await for (final entry in LicenseRegistry.licenses) {
      final text = entry.paragraphs.map((p) => p.text).join('\n\n').trim();
      if (text.isEmpty) continue;
      for (final pkg in entry.packages) {
        byPackage.putIfAbsent(pkg, () => <String>[]).add(text);
      }
    }
    final groups = <_PackageLicenceGroup>[];
    for (final entry in byPackage.entries) {
      final combined = entry.value.join('\n');
      final keyword = detectRestrictiveLicenceKeyword(combined);
      groups.add(
        _PackageLicenceGroup(
          packageName: entry.key,
          isRestrictiveCopyleft: keyword != null,
          matchedKeyword: keyword,
          texts: entry.value,
        ),
      );
    }
    groups.sort((a, b) {
      if (a.isRestrictiveCopyleft != b.isRestrictiveCopyleft) {
        return a.isRestrictiveCopyleft ? -1 : 1;
      }
      return a.packageName.toLowerCase().compareTo(b.packageName.toLowerCase());
    });
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Third-party licences'),
        actions: [
          IconButton(
            tooltip: 'Open full Flutter licence notice',
            icon: const Icon(Icons.list_alt_outlined),
            onPressed: () => showLicensePage(
              context: context,
              applicationName: 'PromoMAPS',
              applicationLegalese: '© OpenStreetMap contributors (ODbL 1.0)',
            ),
          ),
        ],
      ),
      body: FutureBuilder<List<_PackageLicenceGroup>>(
        future: _groupsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final groups = snapshot.data ?? const <_PackageLicenceGroup>[];
          final flaggedCount =
              groups.where((g) => g.isRestrictiveCopyleft).length;
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            itemCount: groups.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Card(
                  color: flaggedCount > 0
                      ? Theme.of(context).colorScheme.errorContainer
                      : Theme.of(context).colorScheme.secondaryContainer,
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      flaggedCount > 0
                          ? '$flaggedCount package(s) matched restrictive/copyleft keywords (review with legal counsel before store release). Total packages detected: ${groups.length}.'
                          : 'No strong copyleft packages detected among ${groups.length} registered dependencies. Verify full LICENSE texts with counsel prior to store release.',
                    ),
                  ),
                );
              }
              final group = groups[index - 1];
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ExpansionTile(
                  title: Row(
                    children: [
                      Expanded(child: Text(group.packageName)),
                      if (group.isRestrictiveCopyleft)
                        Chip(
                          label: Text(
                            'Flag: ${group.matchedKeyword}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                  subtitle: Text('${group.texts.length} licence notice(s)'),
                  children: [
                    for (final text in group.texts.take(3))
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Text(
                          text,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
